import Foundation

/// The result of resolving a wallet's secrets to an address (+ signing key when available).
struct ResolvedWallet {
    let config: WalletConfig
    let address: String
    let btcType: BTCAddressType?
    let btcHash160: [UInt8]?
    let btcCompressed: Bool
    let ethAddress: [UInt8]? // 20 bytes (eth/erc20)
    let tronRaw: [UInt8]?    // 21 bytes, 0x41 prefix (tron/trc20)
    let privateKey: U256?
    let publicKey: Secp256k1.PublicKey?
    let error: String?

    var canSweep: Bool { error == nil && privateKey != nil }
    var symbol: String {
        switch config.chain {
        case .btc: return "BTC"
        case .eth: return "ETH"
        case .erc20: return config.token?.symbol ?? "TOKEN"
        case .tron: return "TRX"
        case .trc20: return config.token?.symbol ?? "TOKEN"
        }
    }
}

enum WalletResolver {
    // MARK: - Public API

    static func resolve(_ config: WalletConfig, testnet: Bool) -> ResolvedWallet {
        switch config.chain {
        case .btc:
            return resolveBTC(config, testnet: testnet)
        case .eth, .erc20:
            return resolveETH(config)
        case .tron, .trc20:
            return resolveTRON(config)
        }
    }

    /// Validation used by the wallet editor before saving. Returns an error
    /// message or nil when the config is usable.
    static func validate(_ config: WalletConfig, testnet: Bool = false) -> String? {
        switch config.chain {
        case .btc:
            if config.btcAddressType.isEmpty == false,
               BTCAddressType(rawValue: config.btcAddressType) == nil {
                return L("resolve.btc_type_invalid")
            }
            if config.isQueryOnly {
                guard !trimmed(config.addressOverride).isEmpty else {
                    return L("resolve.btc_need_secret_or_addr")
                }
                guard BTCAddress.parseRecipient(config.addressOverride, testnet: testnet) != nil else {
                    return testnet ? L("resolve.btc_testnet_addr_invalid") : L("resolve.btc_addr_invalid")
                }
            } else if !trimmed(config.mnemonic).isEmpty {
                guard BIP39.validate(config.mnemonic) else { return L("resolve.mnemonic_invalid_checksum") }
            } else if !trimmed(config.xprv).isEmpty {
                guard let parsed = ExtendedKey.parse(trimmed(config.xprv)), parsed.privateKey != nil else {
                    return L("resolve.xprv_invalid_no_priv")
                }
                if parsed.isTestnetVersion != testnet {
                    return parsed.isTestnetVersion
                        ? L("resolve.tprv_need_testnet")
                        : L("resolve.xprv_testnet_mismatch")
                }
            } else if !trimmed(config.privateKey).isEmpty {
                guard let info = BTCAddress.parsePrivateKeyInfo(config.privateKey) else {
                    return L("resolve.priv_invalid_btc")
                }
                if let wifTestnet = info.isTestnetWIF, wifTestnet != testnet {
                    return wifTestnet
                        ? L("resolve.wif_need_testnet")
                        : L("resolve.wif_testnet_mismatch")
                }
                let explicitType = config.btcAddressType.isEmpty ? nil : BTCAddressType(rawValue: config.btcAddressType)
                let inferredType = explicitType ?? BTCAddressType.fromDerivationPath(trimmed(config.derivationPath)) ?? .p2pkh
                if !info.compressed && inferredType != .p2pkh {
                    return L("resolve.wif_uncompressed_p2pkh_only")
                }
            }
        case .eth, .erc20:
            if config.isQueryOnly {
                guard !trimmed(config.addressOverride).isEmpty else {
                    return L("resolve.eth_need_secret_or_addr")
                }
                guard ETHAddress.parse(config.addressOverride) != nil else { return L("resolve.eth_addr_invalid") }
            } else if let err = validateHexOrHD(config) {
                return err
            }
            if config.chain == .erc20 {
                guard let token = config.token, !trimmed(token.contract).isEmpty else {
                    return L("resolve.erc20_need_contract")
                }
                guard ETHAddress.parse(token.contract) != nil else { return L("resolve.contract_invalid") }
                guard token.decimals >= 0 && token.decimals <= 18 else { return L("resolve.decimals_range") }
            }
        case .tron, .trc20:
            if config.isQueryOnly {
                guard !trimmed(config.addressOverride).isEmpty else {
                    return L("resolve.tron_need_secret_or_addr")
                }
                guard TRONAddress.parse(config.addressOverride) != nil else { return L("resolve.tron_addr_invalid") }
            } else if let err = validateHexOrHD(config) {
                return err
            }
            if config.chain == .trc20 {
                guard let token = config.token, !trimmed(token.contract).isEmpty else {
                    return L("resolve.trc20_need_contract")
                }
                guard TRONAddress.parse(token.contract) != nil else { return L("resolve.contract_invalid") }
                guard token.decimals >= 0 && token.decimals <= 18 else { return L("resolve.decimals_range") }
            }
        }
        let resolvedSource = resolve(config, testnet: testnet)
        if let err = resolvedSource.error {
            return err
        }
        let target = trimmed(config.targetAddress)
        if !target.isEmpty {
            let targetCheck = MonitorEngine.validateRecipient(
                target,
                baseChain: WalletGenerator.baseChain(for: config.chain),
                sourceAddress: resolvedSource.address,
                testnet: testnet
            )
            guard targetCheck.isValid else { return targetCheck.message }
            guard !targetCheck.isSelfTransfer else { return L("resolve.target_self") }
        }
        guard config.threshold.isFinite && config.threshold >= 0 else { return L("resolve.threshold_invalid") }
        guard config.nativeGasReserve.isFinite && config.nativeGasReserve >= 0 else { return L("resolve.reserve_invalid") }
        let primaryDecimals: Int = {
            switch config.chain {
            case .btc: return 8
            case .eth: return 18
            case .tron: return 6
            case .erc20: return config.token?.decimals ?? 18
            case .trc20: return config.token?.decimals ?? 6
            }
        }()
        let parsedThresholdRaw: U256?
        if config.threshold > 0 {
            guard let tRaw = U256.fromDisplay(config.threshold, decimals: primaryDecimals) else {
                return L("resolve.threshold_out_of_range")
            }
            parsedThresholdRaw = tRaw
        } else {
            parsedThresholdRaw = nil
        }
        var parsedReserveRaw: U256 = .zero
        if config.nativeGasReserve > 0 && (config.chain == .eth || config.chain == .tron) {
            let nativeDecimals = (config.chain == .eth) ? 18 : 6
            guard let rRaw = U256.fromDisplay(config.nativeGasReserve, decimals: nativeDecimals) else {
                return L("resolve.reserve_out_of_range")
            }
            parsedReserveRaw = rRaw
        }
        if config.sweepEnabled {
            guard !config.isVault else {
                return L("resolve.vault_no_auto")
            }
            guard !config.isQueryOnly else { return L("resolve.query_only_no_auto") }
            guard let threshRaw = parsedThresholdRaw, !threshRaw.isZero else {
                return L("resolve.auto_need_threshold")
            }
            guard !target.isEmpty else {
                return L("resolve.auto_need_target")
            }
            if config.chain == .btc && config.sweepMode == .excess && threshRaw < U256(TxService.btcDustSats) {
                return L("resolve.btc_excess_dust")
            }
            if (config.chain == .eth || config.chain == .tron) && (config.nativeGasReserve >= config.threshold || parsedReserveRaw >= threshRaw) {
                return L("resolve.reserve_lt_threshold")
            }
        }
        return nil
    }

    // MARK: - Shared secret derivation

    private static func validateHexOrHD(_ config: WalletConfig) -> String? {
        if !trimmed(config.mnemonic).isEmpty {
            guard BIP39.validate(config.mnemonic) else { return L("resolve.mnemonic_invalid_checksum") }
        } else if !trimmed(config.xprv).isEmpty {
            guard let parsed = ExtendedKey.parse(trimmed(config.xprv)), parsed.privateKey != nil else {
                return L("resolve.xprv_invalid_no_priv")
            }
        } else if !trimmed(config.privateKey).isEmpty {
            guard let bytes = Hex.decode(config.privateKey), bytes.count == 32 else {
                return L("resolve.priv_need_64_hex")
            }
            guard let d = U256(bytes32BE: bytes), Secp256k1.isValidPrivateKey(d) else { return L("resolve.priv_value_invalid") }
        }
        return nil
    }

    private static func deriveAccountKey(_ config: WalletConfig, defaultMnemonicPath: String) -> Result<U256, ResolverError> {
        let mnemonic = trimmed(config.mnemonic)
        let xprv = trimmed(config.xprv)
        let privateKey = trimmed(config.privateKey)
        let path = trimmed(config.derivationPath)

        if !mnemonic.isEmpty {
            guard let seed = BIP39.seed(mnemonic: mnemonic, passphrase: config.mnemonicPassphrase) else {
                return .failure(ResolverError(L("resolve.mnemonic_invalid")))
            }
            guard let master = ExtendedKey.master(fromSeed: seed) else {
                return .failure(ResolverError(L("resolve.bip32_master_failed")))
            }
            let derivation = path.isEmpty ? defaultMnemonicPath : path
            guard let derived = master.derive(path: derivation), let priv = derived.privateKey else {
                return .failure(ResolverError(L("resolve.path_derive_failed", derivation)))
            }
            return .success(priv)
        } else if !xprv.isEmpty {
            guard let parsed = ExtendedKey.parse(xprv), let priv = parsed.privateKey else {
                return .failure(ResolverError(L("resolve.xprv_parse_no_priv")))
            }
            if path.isEmpty { return .success(priv) }
            guard let derived = parsed.derive(path: path), let p = derived.privateKey else {
                return .failure(ResolverError(L("resolve.xprv_derive_failed", path)))
            }
            return .success(p)
        } else {
            guard let bytes = Hex.decode(privateKey), bytes.count == 32,
                  let d = U256(bytes32BE: bytes), Secp256k1.isValidPrivateKey(d) else {
                return .failure(ResolverError(L("resolve.priv_need_valid_64_hex")))
            }
            return .success(d)
        }
    }

    private struct ResolverError: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    // MARK: - BTC

    private static func resolveBTC(_ config: WalletConfig, testnet: Bool) -> ResolvedWallet {
        let explicitType: BTCAddressType?
        if config.btcAddressType.isEmpty {
            explicitType = nil
        } else if let parsedType = BTCAddressType(rawValue: config.btcAddressType) {
            explicitType = parsedType
        } else {
            return failed(config, L("resolve.btc_type_invalid_val", config.btcAddressType))
        }

        if !config.isQueryOnly {
            var privKey: U256?
            var pubKey: Secp256k1.PublicKey?
            var addressType: BTCAddressType?
            var isCompressed = true

            let mnemonic = trimmed(config.mnemonic)
            let xprv = trimmed(config.xprv)
            let privateKey = trimmed(config.privateKey)
            let path = trimmed(config.derivationPath)

            if !mnemonic.isEmpty {
                guard let seed = BIP39.seed(mnemonic: mnemonic, passphrase: config.mnemonicPassphrase) else {
                    return failed(config, L("resolve.mnemonic_invalid"))
                }
                guard let master = ExtendedKey.master(fromSeed: seed) else {
                    return failed(config, L("resolve.bip32_master_failed"))
                }
                let type = explicitType
                    ?? (path.isEmpty ? nil : BTCAddressType.fromDerivationPath(path))
                    ?? .p2wpkh
                let derivation = path.isEmpty ? defaultBTCPath(for: type, testnet: testnet) : path
                guard let derived = master.derive(path: derivation) else {
                    return failed(config, L("resolve.path_derive_failed", derivation))
                }
                privKey = derived.privateKey
                pubKey = derived.publicKey
                addressType = type
            } else if !xprv.isEmpty {
                guard let parsed = ExtendedKey.parse(xprv) else {
                    return failed(config, L("resolve.xprv_parse_failed"))
                }
                guard parsed.privateKey != nil else {
                    return failed(config, L("resolve.xprv_not_xpub"))
                }
                if parsed.isTestnetVersion != testnet {
                    return failed(config, parsed.isTestnetVersion
                        ? L("resolve.tprv_mainnet_mismatch")
                        : L("resolve.xprv_testnet_mismatch"))
                }
                let derived: ExtendedKey
                if path.isEmpty {
                    derived = parsed
                } else {
                    guard let d = parsed.derive(path: path) else {
                        return failed(config, L("resolve.xprv_derive_failed", path))
                    }
                    derived = d
                }
                let type = explicitType
                    ?? (path.isEmpty ? nil : BTCAddressType.fromDerivationPath(path))
                    ?? .p2wpkh
                privKey = derived.privateKey
                pubKey = derived.publicKey
                addressType = type
            } else if !privateKey.isEmpty {
                guard let info = BTCAddress.parsePrivateKeyInfo(privateKey) else {
                    return failed(config, L("resolve.priv_invalid_btc"))
                }
                if let wifTestnet = info.isTestnetWIF, wifTestnet != testnet {
                    return failed(config, wifTestnet
                        ? L("resolve.wif_mainnet_mismatch")
                        : L("resolve.wif_testnet_mismatch"))
                }
                guard let pub = Secp256k1.publicKey(fromPrivate: info.key) else {
                    return failed(config, L("resolve.pubkey_derive_failed"))
                }
                let type = explicitType
                    ?? BTCAddressType.fromDerivationPath(path)
                    ?? .p2pkh
                if !info.compressed && type != .p2pkh {
                    return failed(config, L("resolve.wif_uncompressed_short"))
                }
                privKey = info.key
                pubKey = pub
                addressType = type
                isCompressed = info.compressed
            }

            if let type = addressType, let pub = pubKey {
                let hash160 = BTCAddress.hash160(forPublicKey: pub, type: type, compressed: isCompressed)
                guard let address = BTCAddress.encode(hash160: hash160, type: type, testnet: testnet) else {
                    return failed(config, L("resolve.addr_encode_failed"))
                }
                return ResolvedWallet(config: config, address: address, btcType: type, btcHash160: hash160,
                                      btcCompressed: isCompressed, ethAddress: nil, tronRaw: nil,
                                      privateKey: privKey, publicKey: pub, error: nil)
            }
        }

        // Query-only (or fallback): parse the provided address (including P2WSH / Taproot P2TR).
        let override = trimmed(config.addressOverride)
        if !override.isEmpty, let parsed = BTCAddress.parse(override, testnet: testnet) {
            return ResolvedWallet(config: config, address: parsed.canonicalAddress, btcType: parsed.type, btcHash160: parsed.hash160,
                                  btcCompressed: true, ethAddress: nil, tronRaw: nil,
                                  privateKey: nil, publicKey: nil, error: nil)
        }
        if !override.isEmpty, let recipient = BTCAddress.parseRecipient(override, testnet: testnet) {
            return ResolvedWallet(config: config, address: recipient.canonicalAddress, btcType: nil, btcHash160: nil,
                                  btcCompressed: true, ethAddress: nil, tronRaw: nil,
                                  privateKey: nil, publicKey: nil, error: nil)
        }
        return failed(config, L("resolve.no_priv_or_addr_network"))
    }

    private static func defaultBTCPath(for type: BTCAddressType, testnet: Bool) -> String {
        let coin = testnet ? "1'" : "0'"
        switch type {
        case .p2pkh: return "m/44'/\(coin)/0'/0/0"
        case .p2shP2wpkh: return "m/49'/\(coin)/0'/0/0"
        case .p2wpkh: return "m/84'/\(coin)/0'/0/0"
        }
    }

    // MARK: - ETH / ERC20

    private static func resolveETH(_ config: WalletConfig) -> ResolvedWallet {
        if !config.isQueryOnly {
            switch deriveAccountKey(config, defaultMnemonicPath: "m/44'/60'/0'/0/0") {
            case .success(let priv):
                guard let pub = Secp256k1.publicKey(fromPrivate: priv) else {
                    return failed(config, L("resolve.pubkey_derive_failed"))
                }
                let address = ETHAddress.fromPublicKey(pub)
                return ResolvedWallet(config: config, address: ETHAddress.toChecksumHex(address),
                                      btcType: nil, btcHash160: nil, btcCompressed: true,
                                      ethAddress: address, tronRaw: nil,
                                      privateKey: priv, publicKey: pub, error: nil)
            case .failure(let err):
                return failed(config, err.message)
            }
        }

        let override = trimmed(config.addressOverride)
        guard !override.isEmpty, let address = ETHAddress.parse(override) else {
            return failed(config, L("resolve.no_priv_or_addr"))
        }
        return ResolvedWallet(config: config, address: ETHAddress.toChecksumHex(address), btcType: nil, btcHash160: nil,
                              btcCompressed: true, ethAddress: address, tronRaw: nil,
                              privateKey: nil, publicKey: nil, error: nil)
    }

    // MARK: - TRON / TRC20

    private static func resolveTRON(_ config: WalletConfig) -> ResolvedWallet {
        if !config.isQueryOnly {
            switch deriveAccountKey(config, defaultMnemonicPath: "m/44'/195'/0'/0/0") {
            case .success(let priv):
                guard let pub = Secp256k1.publicKey(fromPrivate: priv) else {
                    return failed(config, L("resolve.pubkey_derive_failed"))
                }
                let raw21 = TRONAddress.rawAddress21(fromPublicKey: pub)
                guard let address = TRONAddress.toBase58Check(raw21) else {
                    return failed(config, L("resolve.tron_encode_failed"))
                }
                return ResolvedWallet(config: config, address: address, btcType: nil, btcHash160: nil,
                                      btcCompressed: true, ethAddress: nil, tronRaw: raw21,
                                      privateKey: priv, publicKey: pub, error: nil)
            case .failure(let err):
                return failed(config, err.message)
            }
        }

        let override = trimmed(config.addressOverride)
        guard !override.isEmpty, let raw21 = TRONAddress.parse(override),
              let canonical = TRONAddress.toBase58Check(raw21) else {
            return failed(config, L("resolve.no_priv_or_addr"))
        }
        return ResolvedWallet(config: config, address: canonical, btcType: nil, btcHash160: nil,
                              btcCompressed: true, ethAddress: nil, tronRaw: raw21,
                              privateKey: nil, publicKey: nil, error: nil)
    }

    // MARK: - Helpers

    private static func trimmed(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func failed(_ config: WalletConfig, _ message: String) -> ResolvedWallet {
        ResolvedWallet(config: config, address: "", btcType: nil, btcHash160: nil,
                       btcCompressed: true, ethAddress: nil, tronRaw: nil,
                       privateKey: nil, publicKey: nil, error: message)
    }
}