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
                return "BTC 地址类型无效"
            }
            if config.isQueryOnly {
                guard !trimmed(config.addressOverride).isEmpty else {
                    return "BTC 钱包需要助记词 / xprv / 私钥之一，或填写仅查询地址"
                }
                guard BTCAddress.parseRecipient(config.addressOverride, testnet: testnet) != nil else {
                    return testnet ? "BTC 测试网地址格式无效" : "BTC 地址格式无效（如为测试网请在设置中开启测试网）"
                }
            } else if !trimmed(config.mnemonic).isEmpty {
                guard BIP39.validate(config.mnemonic) else { return "助记词无效（校验未通过）" }
            } else if !trimmed(config.xprv).isEmpty {
                guard let parsed = ExtendedKey.parse(trimmed(config.xprv)), parsed.privateKey != nil else {
                    return "xprv 格式无效或不包含私钥"
                }
                if parsed.isTestnetVersion != testnet {
                    return parsed.isTestnetVersion
                        ? "该 tprv 为测试网扩展私钥，请在设置中开启测试网或更换主网 xprv"
                        : "该 xprv 为主网扩展私钥，与当前测试网模式不匹配"
                }
            } else if !trimmed(config.privateKey).isEmpty {
                guard let info = BTCAddress.parsePrivateKeyInfo(config.privateKey) else {
                    return "私钥格式无效（支持 WIF 或 64 位 hex）"
                }
                if let wifTestnet = info.isTestnetWIF, wifTestnet != testnet {
                    return wifTestnet
                        ? "该 WIF 为测试网私钥，请在设置中开启测试网或更换主网私钥"
                        : "该 WIF 为主网私钥，与当前测试网模式不匹配"
                }
                let explicitType = config.btcAddressType.isEmpty ? nil : BTCAddressType(rawValue: config.btcAddressType)
                let inferredType = explicitType ?? BTCAddressType.fromDerivationPath(trimmed(config.derivationPath)) ?? .p2pkh
                if !info.compressed && inferredType != .p2pkh {
                    return "非压缩 WIF 私钥仅支持 P2PKH（1…/m…/n…）地址，不支持 SegWit"
                }
            }
        case .eth, .erc20:
            if config.isQueryOnly {
                guard !trimmed(config.addressOverride).isEmpty else {
                    return "ETH 钱包需要助记词 / xprv / 私钥之一，或填写仅查询地址"
                }
                guard ETHAddress.parse(config.addressOverride) != nil else { return "ETH 地址格式无效" }
            } else if let err = validateHexOrHD(config) {
                return err
            }
            if config.chain == .erc20 {
                guard let token = config.token, !trimmed(token.contract).isEmpty else {
                    return "ERC20 钱包需要填写合约地址"
                }
                guard ETHAddress.parse(token.contract) != nil else { return "合约地址格式无效" }
                guard token.decimals >= 0 && token.decimals <= 18 else { return "decimals 应在 0-18 之间" }
            }
        case .tron, .trc20:
            if config.isQueryOnly {
                guard !trimmed(config.addressOverride).isEmpty else {
                    return "TRON 钱包需要助记词 / xprv / 私钥之一，或填写仅查询地址"
                }
                guard TRONAddress.parse(config.addressOverride) != nil else { return "TRON 地址格式无效" }
            } else if let err = validateHexOrHD(config) {
                return err
            }
            if config.chain == .trc20 {
                guard let token = config.token, !trimmed(token.contract).isEmpty else {
                    return "TRC20 钱包需要填写合约地址"
                }
                guard TRONAddress.parse(token.contract) != nil else { return "合约地址格式无效" }
                guard token.decimals >= 0 && token.decimals <= 18 else { return "decimals 应在 0-18 之间" }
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
            guard !targetCheck.isSelfTransfer else { return "收款目标地址不能与当前源钱包相同" }
        }
        guard config.threshold.isFinite && config.threshold >= 0 else { return "阈值不能为负或无效数字" }
        guard config.nativeGasReserve.isFinite && config.nativeGasReserve >= 0 else { return "原生币保底留存不能为负或无效数字" }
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
                return "阈值数值过小（低于最小精度单位）或超出范围"
            }
            parsedThresholdRaw = tRaw
        } else {
            parsedThresholdRaw = nil
        }
        var parsedReserveRaw: U256 = .zero
        if config.nativeGasReserve > 0 && (config.chain == .eth || config.chain == .tron) {
            let nativeDecimals = (config.chain == .eth) ? 18 : 6
            guard let rRaw = U256.fromDisplay(config.nativeGasReserve, decimals: nativeDecimals) else {
                return "原生币保底留存过小（低于最小精度单位）或超出范围"
            }
            parsedReserveRaw = rRaw
        }
        if config.sweepEnabled {
            guard !config.isVault else {
                return "收款冷钱包默认禁止自动转出（防止循环互转）"
            }
            guard !config.isQueryOnly else { return "仅查询钱包无法自动转出（需要私钥）" }
            guard let threshRaw = parsedThresholdRaw, !threshRaw.isZero else {
                return "开启自动转账需要设置大于 0 的触发阈值"
            }
            guard !target.isEmpty else {
                return "开启自动转账需要先绑定收款目标钱包（可选择已有钱包或新建并验证冷钱包）"
            }
            if config.chain == .btc && config.sweepMode == .excess && threshRaw < U256(TxService.btcDustSats) {
                return "BTC 保留阈值模式要求触发阈值 ≥ 0.00000546 BTC（546 sat 粉尘下限）"
            }
            if (config.chain == .eth || config.chain == .tron) && (config.nativeGasReserve >= config.threshold || parsedReserveRaw >= threshRaw) {
                return "原生币保底 Gas 留存必须严格小于触发阈值（按链上最小单位计），否则触发时可转余额为 0"
            }
        }
        return nil
    }

    // MARK: - Shared secret derivation

    private static func validateHexOrHD(_ config: WalletConfig) -> String? {
        if !trimmed(config.mnemonic).isEmpty {
            guard BIP39.validate(config.mnemonic) else { return "助记词无效（校验未通过）" }
        } else if !trimmed(config.xprv).isEmpty {
            guard let parsed = ExtendedKey.parse(trimmed(config.xprv)), parsed.privateKey != nil else {
                return "xprv 格式无效或不包含私钥"
            }
        } else if !trimmed(config.privateKey).isEmpty {
            guard let bytes = Hex.decode(config.privateKey), bytes.count == 32 else {
                return "私钥需要 64 位 hex"
            }
            guard let d = U256(bytes32BE: bytes), Secp256k1.isValidPrivateKey(d) else { return "私钥数值无效" }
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
                return .failure(ResolverError("助记词无效"))
            }
            guard let master = ExtendedKey.master(fromSeed: seed) else {
                return .failure(ResolverError("BIP32 主密钥派生失败"))
            }
            let derivation = path.isEmpty ? defaultMnemonicPath : path
            guard let derived = master.derive(path: derivation), let priv = derived.privateKey else {
                return .failure(ResolverError("派生路径失败: \(derivation)"))
            }
            return .success(priv)
        } else if !xprv.isEmpty {
            guard let parsed = ExtendedKey.parse(xprv), let priv = parsed.privateKey else {
                return .failure(ResolverError("xprv 解析失败或不包含私钥"))
            }
            if path.isEmpty { return .success(priv) }
            guard let derived = parsed.derive(path: path), let p = derived.privateKey else {
                return .failure(ResolverError("xprv 派生失败: \(path)"))
            }
            return .success(p)
        } else {
            guard let bytes = Hex.decode(privateKey), bytes.count == 32,
                  let d = U256(bytes32BE: bytes), Secp256k1.isValidPrivateKey(d) else {
                return .failure(ResolverError("私钥需要有效的 64 位 hex"))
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
            return failed(config, "BTC 地址类型无效: \(config.btcAddressType)")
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
                    return failed(config, "助记词无效")
                }
                guard let master = ExtendedKey.master(fromSeed: seed) else {
                    return failed(config, "BIP32 主密钥派生失败")
                }
                let type = explicitType
                    ?? (path.isEmpty ? nil : BTCAddressType.fromDerivationPath(path))
                    ?? .p2wpkh
                let derivation = path.isEmpty ? defaultBTCPath(for: type, testnet: testnet) : path
                guard let derived = master.derive(path: derivation) else {
                    return failed(config, "派生路径失败: \(derivation)")
                }
                privKey = derived.privateKey
                pubKey = derived.publicKey
                addressType = type
            } else if !xprv.isEmpty {
                guard let parsed = ExtendedKey.parse(xprv) else {
                    return failed(config, "xprv 解析失败")
                }
                guard parsed.privateKey != nil else {
                    return failed(config, "xprv 不包含私钥（需要 xprv 而非 xpub）")
                }
                if parsed.isTestnetVersion != testnet {
                    return failed(config, parsed.isTestnetVersion
                        ? "该 tprv 为测试网扩展私钥，与当前主网模式不匹配"
                        : "该 xprv 为主网扩展私钥，与当前测试网模式不匹配")
                }
                let derived: ExtendedKey
                if path.isEmpty {
                    derived = parsed
                } else {
                    guard let d = parsed.derive(path: path) else {
                        return failed(config, "xprv 派生失败: \(path)")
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
                    return failed(config, "私钥格式无效（支持 WIF 或 64 位 hex）")
                }
                if let wifTestnet = info.isTestnetWIF, wifTestnet != testnet {
                    return failed(config, wifTestnet
                        ? "该 WIF 为测试网私钥，与当前主网模式不匹配"
                        : "该 WIF 为主网私钥，与当前测试网模式不匹配")
                }
                guard let pub = Secp256k1.publicKey(fromPrivate: info.key) else {
                    return failed(config, "公钥派生失败")
                }
                let type = explicitType
                    ?? BTCAddressType.fromDerivationPath(path)
                    ?? .p2pkh
                if !info.compressed && type != .p2pkh {
                    return failed(config, "非压缩 WIF 私钥仅支持 P2PKH 地址，不支持 SegWit")
                }
                privKey = info.key
                pubKey = pub
                addressType = type
                isCompressed = info.compressed
            }

            if let type = addressType, let pub = pubKey {
                let hash160 = BTCAddress.hash160(forPublicKey: pub, type: type, compressed: isCompressed)
                guard let address = BTCAddress.encode(hash160: hash160, type: type, testnet: testnet) else {
                    return failed(config, "地址编码失败")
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
        return failed(config, "未提供有效私钥，且地址无法解析或与网络模式不匹配")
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
                    return failed(config, "公钥派生失败")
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
            return failed(config, "未提供有效私钥，且地址无法解析")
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
                    return failed(config, "公钥派生失败")
                }
                let raw21 = TRONAddress.rawAddress21(fromPublicKey: pub)
                guard let address = TRONAddress.toBase58Check(raw21) else {
                    return failed(config, "TRON 地址编码失败")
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
            return failed(config, "未提供有效私钥，且地址无法解析")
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