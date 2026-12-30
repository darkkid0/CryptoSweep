import Foundation

/// Pure Foundation wallet input kind (mirrors UI secret modes).
enum WalletInputMode: Equatable {
    case mnemonic
    case xprv
    case privateKey
    case addressOnly
}

/// One selectable wallet/chain option derived from a pasted secret or address.
struct WalletCandidate: Identifiable, Equatable {
    let id: String
    let chain: Chain
    let btcAddressType: BTCAddressType?
    var token: TokenConfig?
    let address: String
    let derivationPath: String
    let title: String
    let subtitle: String
    var detectedBalance: String? = nil
    var hasBalance: Bool = false
    var estimatedCNY: Double? = nil
    var isActivated: Bool = false
}

/// Result of offline auto-detection of a user-pasted private key, mnemonic, xprv, or address.
struct WalletDetectionResult: Equatable {
    enum SourceKind: Equatable {
        case empty
        case mnemonic(wordCount: Int)
        case xprv
        case btcWIF(compressed: Bool, isTestnetPrefix: Bool)
        case hexPrivateKey
        case btcAddress(isTestnetPrefix: Bool)
        case ethAddress
        case tronAddress
        case unknown(reason: String)
    }

    let sourceKind: SourceKind
    let inputMode: WalletInputMode?
    let normalizedInput: String
    let candidates: [WalletCandidate]
    let badgeText: String
    let hintText: String?

    var isRecognized: Bool { inputMode != nil && !candidates.isEmpty }
    var supportsDerivationPath: Bool {
        inputMode == .mnemonic || inputMode == .xprv
    }
    var isMnemonic: Bool {
        inputMode == .mnemonic
    }
}

/// Automatically infers wallet source format, candidate chains, and derived addresses
/// offline from a single pasted string (no need to pick chain or secret type first).
enum WalletAutoDetector {
    static func detect(
        input: String,
        passphrase: String = "",
        customDerivationPath: String = "",
        testnet: Bool = false
    ) -> WalletDetectionResult {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return WalletDetectionResult(
                sourceKind: .empty,
                inputMode: nil,
                normalizedInput: "",
                candidates: [],
                badgeText: L("detect.empty_badge"),
                hintText: nil
            )
        }

        let trimmedPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)

        // 1) BIP-39 mnemonic (contains whitespace).
        if trimmed.contains(where: { $0.isWhitespace }) {
            let normalized = BIP39.normalize(trimmed)
            let words = normalized.split(separator: " ")
            if [12, 15, 18, 21, 24].contains(words.count),
               BIP39.validate(normalized),
               let seed = BIP39.seed(mnemonic: normalized, passphrase: passphrase),
               let master = ExtendedKey.master(fromSeed: seed) {
                let candidates = candidatesFromMaster(master, customPath: trimmedPath, testnet: testnet)
                if !candidates.isEmpty {
                    return WalletDetectionResult(
                        sourceKind: .mnemonic(wordCount: words.count),
                        inputMode: .mnemonic,
                        normalizedInput: normalized,
                        candidates: candidates,
                        badgeText: L("detect.mnemonic_badge", words.count),
                        hintText: trimmedPath.isEmpty
                            ? L("detect.mnemonic_hint_default")
                            : L("detect.mnemonic_hint_custom_path", trimmedPath)
                    )
                }
                return WalletDetectionResult(
                    sourceKind: .unknown(reason: L("detect.reason_invalid_path")),
                    inputMode: .mnemonic,
                    normalizedInput: normalized,
                    candidates: [],
                    badgeText: L("detect.bad_path_badge", trimmedPath),
                    hintText: L("detect.bad_path_hint")
                )
            }
            return WalletDetectionResult(
                sourceKind: .unknown(reason: L("detect.mnemonic_invalid")),
                inputMode: nil,
                normalizedInput: normalized,
                candidates: [],
                badgeText: L("detect.mnemonic_invalid"),
                hintText: L("detect.mnemonic_invalid_hint")
            )
        }

        // 2) Extended key (xprv / tprv, or warn on xpub / tpub).
        if trimmed.hasPrefix("xprv") || trimmed.hasPrefix("tprv") {
            guard let parsed = ExtendedKey.parse(trimmed), parsed.privateKey != nil else {
                return WalletDetectionResult(
                    sourceKind: .unknown(reason: L("detect.xprv_invalid")),
                    inputMode: nil,
                    normalizedInput: trimmed,
                    candidates: [],
                    badgeText: L("detect.xprv_invalid"),
                    hintText: nil
                )
            }
            let derived: ExtendedKey
            if trimmedPath.isEmpty {
                derived = parsed
            } else {
                guard let d = parsed.derive(path: trimmedPath), d.privateKey != nil else {
                    return WalletDetectionResult(
                        sourceKind: .unknown(reason: L("detect.xprv_bad_path_reason")),
                        inputMode: .xprv,
                        normalizedInput: trimmed,
                        candidates: [],
                        badgeText: L("detect.xprv_bad_path_badge", trimmedPath),
                        hintText: L("detect.xprv_bad_path_hint")
                    )
                }
                derived = d
            }
            let candidates = candidatesFromPublicKey(derived.publicKey, compressed: true, path: trimmedPath, testnet: testnet)
            let isTestnetKey = parsed.isTestnetVersion
            let hint: String
            if isTestnetKey != testnet {
                hint = isTestnetKey
                    ? L("detect.tprv_testnet_hint")
                    : L("detect.xprv_mainnet_hint")
            } else {
                hint = L("detect.select_type_hint")
            }
            return WalletDetectionResult(
                sourceKind: .xprv,
                inputMode: .xprv,
                normalizedInput: trimmed,
                candidates: candidates,
                badgeText: isTestnetKey ? L("detect.tprv_badge") : L("detect.xprv_badge"),
                hintText: hint
            )
        }
        if trimmed.hasPrefix("xpub") || trimmed.hasPrefix("tpub") {
            return WalletDetectionResult(
                sourceKind: .unknown(reason: L("detect.xpub_reason")),
                inputMode: nil,
                normalizedInput: trimmed,
                candidates: [],
                badgeText: L("detect.xpub_badge"),
                hintText: L("detect.xpub_hint")
            )
        }

        // 3) Query-only wallet addresses (BTC / ETH / TRON — including P2WSH, Taproot, uppercase Bech32).
        if let recipientBTC = BTCAddress.parseRecipient(trimmed, testnet: nil) {
            let parsedBTC = BTCAddress.parse(trimmed, testnet: nil)
            let isTestnetAddr = recipientBTC.isTestnet
            let label: String
            let idSuffix: String
            switch recipientBTC.kind {
            case .p2pkh: label = "P2PKH"; idSuffix = "p2pkh"
            case .p2sh: label = "P2SH-P2WPKH"; idSuffix = "p2shP2wpkh"
            case .p2wpkh: label = "P2WPKH"; idSuffix = "p2wpkh"
            case .p2wsh: label = "P2WSH"; idSuffix = "p2wsh"
            case .p2tr: label = "Taproot (P2TR)"; idSuffix = "p2tr"
            }
            let candidate = WalletCandidate(
                id: "btc-\(idSuffix)",
                chain: .btc,
                btcAddressType: parsedBTC?.type,
                token: nil,
                address: recipientBTC.canonicalAddress,
                derivationPath: "",
                title: "Bitcoin · \(label)",
                subtitle: L("detect.query_only_sub")
            )
            let mismatchHint: String? = (isTestnetAddr != testnet)
                ? (isTestnetAddr ? L("detect.btc_addr_testnet_hint") : L("detect.btc_addr_mainnet_hint"))
                : nil
            return WalletDetectionResult(
                sourceKind: .btcAddress(isTestnetPrefix: isTestnetAddr),
                inputMode: .addressOnly,
                normalizedInput: recipientBTC.canonicalAddress,
                candidates: [candidate],
                badgeText: L("detect.btc_addr_badge", label),
                hintText: mismatchHint
            )
        }

        if let ethBytes = ETHAddress.parse(trimmed) {
            let checksum = ETHAddress.toChecksumHex(ethBytes)
            let candidates = [
                WalletCandidate(
                    id: "eth",
                    chain: .eth,
                    btcAddressType: nil,
                    token: nil,
                    address: checksum,
                    derivationPath: "",
                    title: "Ethereum (ETH)",
                    subtitle: L("detect.eth_native_query_sub")
                ),
                WalletCandidate(
                    id: "erc20",
                    chain: .erc20,
                    btcAddressType: nil,
                    token: .usdt,
                    address: checksum,
                    derivationPath: "",
                    title: L("detect.erc20_title"),
                    subtitle: L("detect.erc20_query_sub")
                ),
            ]
            return WalletDetectionResult(
                sourceKind: .ethAddress,
                inputMode: .addressOnly,
                normalizedInput: checksum,
                candidates: candidates,
                badgeText: L("detect.eth_addr_badge"),
                hintText: L("detect.eth_addr_hint")
            )
        }

        if let tronRaw = TRONAddress.parse(trimmed) {
            let base58 = TRONAddress.toBase58Check(tronRaw) ?? trimmed
            let candidates = [
                WalletCandidate(
                    id: "tron",
                    chain: .tron,
                    btcAddressType: nil,
                    token: nil,
                    address: base58,
                    derivationPath: "",
                    title: "TRON (TRX)",
                    subtitle: L("detect.tron_native_query_sub")
                ),
                WalletCandidate(
                    id: "trc20",
                    chain: .trc20,
                    btcAddressType: nil,
                    token: .tronUsdt,
                    address: base58,
                    derivationPath: "",
                    title: L("detect.trc20_title"),
                    subtitle: L("detect.trc20_query_sub")
                ),
            ]
            return WalletDetectionResult(
                sourceKind: .tronAddress,
                inputMode: .addressOnly,
                normalizedInput: base58,
                candidates: candidates,
                badgeText: L("detect.tron_addr_badge"),
                hintText: L("detect.tron_addr_hint")
            )
        }

        // 4) BTC WIF private key (uniquely identifies Bitcoin).
        if let payload = Base58.decodeCheck(trimmed) {
            let isCompressed = payload.count == 34 && payload[33] == 0x01
            let isUncompressed = payload.count == 33
            if (isCompressed || isUncompressed) && (payload[0] == 0x80 || payload[0] == 0xef),
               let key = U256(bytes32BE: Array(payload[1..<33])),
               Secp256k1.isValidPrivateKey(key),
               let pub = Secp256k1.publicKey(fromPrivate: key) {
                let isTestnetPrefix = payload[0] == 0xef
                let candidates = btcCandidates(from: pub, compressed: isCompressed, path: "", testnet: testnet)
                let compLabel = isCompressed ? L("detect.wif_compressed") : L("detect.wif_uncompressed")
                let mismatchHint: String? = (isTestnetPrefix != testnet)
                    ? (isTestnetPrefix ? L("detect.wif_testnet_hint") : L("detect.wif_mainnet_hint"))
                    : nil
                return WalletDetectionResult(
                    sourceKind: .btcWIF(compressed: isCompressed, isTestnetPrefix: isTestnetPrefix),
                    inputMode: .privateKey,
                    normalizedInput: trimmed,
                    candidates: candidates,
                    badgeText: L("detect.wif_badge", compLabel),
                    hintText: mismatchHint ?? (isCompressed ? L("detect.wif_hint_compressed") : L("detect.wif_hint_uncompressed"))
                )
            }
        }

        // 5) 64-char hex secp256k1 private key (optional 0x prefix).
        var strippedHex = trimmed
        if strippedHex.hasPrefix("0x") || strippedHex.hasPrefix("0X") {
            strippedHex.removeFirst(2)
        }
        if strippedHex.count == 64,
           let bytes = Hex.decode(strippedHex),
           bytes.count == 32,
           let priv = U256(bytes32BE: bytes),
           Secp256k1.isValidPrivateKey(priv),
           let pub = Secp256k1.publicKey(fromPrivate: priv) {
            let candidates = candidatesFromPublicKey(pub, compressed: true, path: "", testnet: testnet)
            return WalletDetectionResult(
                sourceKind: .hexPrivateKey,
                inputMode: .privateKey,
                normalizedInput: strippedHex.lowercased(),
                candidates: candidates,
                badgeText: L("detect.hex_priv_badge"),
                hintText: L("detect.hex_priv_hint")
            )
        }

        return WalletDetectionResult(
            sourceKind: .unknown(reason: L("detect.unknown_reason")),
            inputMode: nil,
            normalizedInput: trimmed,
            candidates: [],
            badgeText: L("detect.unknown_badge"),
            hintText: L("detect.unknown_hint")
        )
    }

    /// Probes public on-chain balances for every candidate address (never transmits secrets).
    /// Returns candidates sorted with funded/activated ones first, the best candidate id (only
    /// when a chain actually has balance or activation), optional token overrides, and a summary.
    static func probeBalances(
        candidates: [WalletCandidate],
        providers: ProviderConfig,
        testnet: Bool = false
    ) async -> (
        candidates: [WalletCandidate],
        bestCandidateID: String?,
        tokenOverrideForERC20: TokenConfig?,
        tokenOverrideForTRC20: TokenConfig?,
        summaryHint: String
    ) {
        let btcApi = BtcApi(base: providers.btcApiBase, testnet: testnet)
        let ethApi = EthApi(rpc: providers.ethRpc, chainIdOverride: providers.ethChainId)
        let explorerApi = ExplorerApi(explorerApiKey: providers.explorerApiKey)
        let tronApi = TronApi(base: providers.tronApiBase, apiKey: providers.tronApiKey, testnet: testnet)
        let priceService = PriceService(providers: providers)

        var updated = candidates
        var btcAddresses: [String] = []
        var ethAddrBytes: [UInt8]?
        var tronAddrStr: String?

        for c in candidates {
            switch c.chain {
            case .btc:
                if !btcAddresses.contains(c.address) { btcAddresses.append(c.address) }
            case .eth, .erc20:
                if ethAddrBytes == nil { ethAddrBytes = ETHAddress.parse(c.address) }
            case .tron, .trc20:
                if tronAddrStr == nil { tronAddrStr = c.address }
            }
        }

        // Launch BTC, ETH/ERC20, TRON/TRC20, and price probes concurrently.
        var btcBalances: [String: UInt64] = [:]
        var ethNativeBal: U256?
        var ethChainMeta: EVMNetworkPreset.ChainMetadata?
        var ethBestToken: (entry: TokenCatalog.Entry, raw: U256, usdRate: Double?)?
        var ethTokensQueried = false
        var tronOverview: TronApi.AccountOverview?

        let pricesTask = Task {
            await priceService.pricesCNY(ids: ["bitcoin", "ethereum", "tron", "tether", "usd-coin", "binancecoin", "polygon-ecosystem-token"])
        }

        await withTaskGroup(of: (String, UInt64?).self) { group in
            for addr in btcAddresses {
                group.addTask {
                    let utxos = try? await btcApi.utxos(address: addr)
                    let total = utxos?.reduce(UInt64(0)) { $0 &+ $1.valueSats }
                    return (addr, total)
                }
            }
            for await (addr, total) in group {
                if let total { btcBalances[addr] = total }
            }
        }

        if let owner = ethAddrBytes {
            async let native = try? ethApi.balance(address: owner)
            async let chainIdTask = try? ethApi.chainId()
            ethNativeBal = await native
            let resolvedChainId = (await chainIdTask) ?? providers.ethChainId
            if let resolvedChainId {
                ethChainMeta = EVMNetworkPreset.metadata(for: resolvedChainId)
            }
            if resolvedChainId == 1 {
                if let bsTokens = try? await explorerApi.ethTokenBalances(address20: owner) {
                    ethTokensQueried = true
                    for t in bsTokens {
                        if let known = TokenCatalog.lookupEth(contract: t.contract) {
                            if known.symbol == "USDT" || ethBestToken == nil {
                                ethBestToken = (known, t.balanceRaw, t.exchangeRateUSD)
                                if known.symbol == "USDT" { break }
                            }
                        } else if let rate = t.exchangeRateUSD, rate > 0, ethBestToken == nil {
                            ethBestToken = (TokenCatalog.Entry(symbol: t.symbol, contract: t.contract, decimals: t.decimals, priceId: ""), t.balanceRaw, rate)
                        }
                    }
                } else {
                    let usdtContract = ETHAddress.parse(TokenConfig.usdt.contract)
                    let usdcContract = ETHAddress.parse(TokenConfig.usdc.contract)
                    let u: U256? = if let c = usdtContract { try? await ethApi.erc20Balance(contract: c, owner: owner) } else { nil }
                    let cBal: U256? = if let c = usdcContract { try? await ethApi.erc20Balance(contract: c, owner: owner) } else { nil }
                    if u != nil || cBal != nil { ethTokensQueried = true }
                    if let u, !u.isZero {
                        ethBestToken = (TokenCatalog.lookupEth(contract: TokenConfig.usdt.contract)!, u, nil)
                    } else if let cBal, !cBal.isZero {
                        ethBestToken = (TokenCatalog.lookupEth(contract: TokenConfig.usdc.contract)!, cBal, nil)
                    }
                }
            } else if resolvedChainId != nil {
                // Non-mainnet EVM chain: do NOT probe Ethereum L1 USDT/USDC contracts.
                ethTokensQueried = true
            }
        }

        if let addr = tronAddrStr {
            tronOverview = try? await tronApi.accountOverview(address: addr)
        }

        var prices = await pricesTask.value
        if let ethTok = ethBestToken, !ethTok.entry.priceId.isEmpty, prices[ethTok.entry.priceId] == nil {
            let extra = await priceService.pricesCNY(ids: [ethTok.entry.priceId])
            for (k, v) in extra { prices[k] = v }
        }
        var trcBestToken: (entry: TokenCatalog.Entry, raw: U256)?
        if let overview = tronOverview {
            if overview.isActivated {
                for item in overview.trc20Balances {
                    if let known = TokenCatalog.lookupTron(contract: item.contract) {
                        if known.symbol == "USDT" || trcBestToken == nil {
                            trcBestToken = (known, item.raw)
                            if known.symbol == "USDT" { break }
                        }
                    }
                }
            } else if !testnet, let addr = tronAddrStr, let raw21 = TRONAddress.parse(addr) {
                // Unactivated mainnet TRON addresses return `data: []` from `/v1/accounts` even when
                // holding USDT/USDC, so probe USDT & USDC directly via contract call.
                let ownerTvm20 = Array(raw21[1...])
                for fallbackToken in [TokenConfig.tronUsdt, TokenConfig.tronUsdc] {
                    guard let c21 = TRONAddress.parse(fallbackToken.contract),
                          let raw = try? await tronApi.trc20Balance(contract21: c21, ownerTvm20: ownerTvm20),
                          !raw.isZero,
                          let known = TokenCatalog.lookupTron(contract: fallbackToken.contract) else {
                        continue
                    }
                    trcBestToken = (known, raw)
                    if known.symbol == "USDT" { break }
                }
            }
            if !testnet, let trcTok = trcBestToken, prices[trcTok.entry.priceId] == nil {
                let extra = await priceService.pricesCNY(ids: [trcTok.entry.priceId])
                for (k, v) in extra { prices[k] = v }
            }
        }

        var tokenOverrideERC20: TokenConfig?
        var tokenOverrideTRC20: TokenConfig?
        let tetherCNY = prices["tether"]

        for i in updated.indices {
            let c = updated[i]
            switch c.chain {
            case .btc:
                if let sats = btcBalances[c.address] {
                    let display = Double(sats) / 1e8
                    updated[i].hasBalance = sats > 0
                    updated[i].detectedBalance = sats > 0 ? String(format: "%.6g BTC", display) : "0 BTC"
                    if !testnet, sats > 0, let p = prices["bitcoin"] {
                        updated[i].estimatedCNY = display * p
                    }
                } else {
                    updated[i].detectedBalance = L("detect.probe_failed")
                }
            case .eth:
                if let wei = ethNativeBal {
                    let display = wei.toDouble(decimals: 18)
                    let sym = ethChainMeta?.nativeSymbol ?? "ETH"
                    updated[i].hasBalance = !wei.isZero
                    updated[i].detectedBalance = !wei.isZero ? String(format: "%.6g %@", display, sym) : "0 \(sym)"
                    if !wei.isZero, let meta = ethChainMeta, !meta.isTestnet,
                       let pid = meta.nativePriceId, let p = prices[pid] {
                        updated[i].estimatedCNY = display * p
                    }
                } else {
                    updated[i].detectedBalance = L("detect.probe_failed")
                }
            case .erc20:
                if let tok = ethBestToken {
                    let display = tok.raw.toDouble(decimals: tok.entry.decimals)
                    updated[i].hasBalance = true
                    updated[i].detectedBalance = String(format: "%.6g %@", display, tok.entry.symbol)
                    if let p = (!tok.entry.priceId.isEmpty ? prices[tok.entry.priceId] : nil) {
                        updated[i].estimatedCNY = display * p
                    } else if let usd = tok.usdRate, let fx = tetherCNY {
                        updated[i].estimatedCNY = display * usd * fx
                    }
                    let tokConfig = TokenConfig(
                        symbol: tok.entry.symbol,
                        contract: tok.entry.contract,
                        decimals: tok.entry.decimals,
                        priceId: tok.entry.priceId
                    )
                    updated[i].token = tokConfig
                    tokenOverrideERC20 = tokConfig
                } else if ethTokensQueried {
                    updated[i].detectedBalance = (ethChainMeta?.chainId ?? 1) == 1 ? "0 ERC20" : L("detect.probe_need_contract")
                } else {
                    updated[i].detectedBalance = L("detect.probe_failed")
                }
            case .tron:
                if let overview = tronOverview {
                    let display = Double(overview.trxSun) / 1e6
                    updated[i].hasBalance = overview.trxSun > 0
                    updated[i].isActivated = overview.isActivated
                    updated[i].detectedBalance = overview.trxSun > 0
                        ? String(format: "%.6g TRX", display)
                        : (overview.isActivated ? L("detect.probe_zero_trx_activated") : "0 TRX")
                    if !testnet, overview.trxSun > 0, let p = prices["tron"] {
                        updated[i].estimatedCNY = display * p
                    }
                } else {
                    updated[i].detectedBalance = L("detect.probe_failed")
                }
            case .trc20:
                if let tok = trcBestToken {
                    let display = tok.raw.toDouble(decimals: tok.entry.decimals)
                    updated[i].hasBalance = true
                    updated[i].isActivated = tronOverview?.isActivated ?? false
                    updated[i].detectedBalance = String(format: "%.6g %@", display, tok.entry.symbol)
                    if !testnet, let p = prices[tok.entry.priceId] {
                        updated[i].estimatedCNY = display * p
                    }
                    let tokConfig = TokenConfig(
                        symbol: tok.entry.symbol,
                        contract: tok.entry.contract,
                        decimals: tok.entry.decimals,
                        priceId: tok.entry.priceId
                    )
                    updated[i].token = tokConfig
                    tokenOverrideTRC20 = tokConfig
                } else if let overview = tronOverview {
                    updated[i].isActivated = overview.isActivated
                    updated[i].detectedBalance = "0 TRC20"
                } else {
                    updated[i].detectedBalance = L("detect.probe_failed")
                }
            }
        }

        // Float funded candidates to the top (highest CNY value first), then activated accounts.
        let indexed = updated.enumerated().map { ($0.offset, $0.element) }
        let sorted = indexed.sorted { lhs, rhs in
            if lhs.1.hasBalance != rhs.1.hasBalance { return lhs.1.hasBalance }
            if lhs.1.hasBalance && rhs.1.hasBalance {
                let lv = lhs.1.estimatedCNY ?? -1
                let rv = rhs.1.estimatedCNY ?? -1
                if lv != rv { return lv > rv }
            }
            if lhs.1.isActivated != rhs.1.isActivated { return lhs.1.isActivated }
            return lhs.0 < rhs.0
        }.map(\.1)

        let funded = sorted.filter(\.hasBalance)
        let activated = sorted.filter { !$0.hasBalance && $0.isActivated }
        let best = funded.first ?? activated.first
        let summaryHint: String
        if let best, !funded.isEmpty {
            let extra = funded.count > 1 ? L("detect.probe_multi_funded_extra", funded.count) : ""
            summaryHint = L("detect.probe_auto_selected", best.title, extra)
        } else if let best {
            summaryHint = L("detect.probe_auto_activated", best.title)
        } else {
            summaryHint = L("detect.probe_none_found")
        }
        return (sorted, best?.id, tokenOverrideERC20, tokenOverrideTRC20, summaryHint)
    }

    // MARK: - Helpers

    private static func candidatesFromMaster(_ master: ExtendedKey, customPath: String, testnet: Bool) -> [WalletCandidate] {
        var out: [WalletCandidate] = []
        let coin = testnet ? "1'" : "0'"
        if customPath.isEmpty {
            let btcSpecs: [(BTCAddressType, String, String)] = [
                (.p2wpkh, "m/84'/\(coin)/0'/0/0", L("detect.btc_native_segwit")),
                (.p2shP2wpkh, "m/49'/\(coin)/0'/0/0", L("detect.btc_nested_segwit")),
                (.p2pkh, "m/44'/\(coin)/0'/0/0", L("detect.btc_legacy")),
            ]
            for (type, path, desc) in btcSpecs {
                if let d = master.derive(path: path),
                   let addr = BTCAddress.encode(hash160: BTCAddress.hash160(forPublicKey: d.publicKey, type: type, compressed: true),
                                                type: type, testnet: testnet) {
                    out.append(WalletCandidate(
                        id: "btc-\(type.rawValue)",
                        chain: .btc,
                        btcAddressType: type,
                        token: nil,
                        address: addr,
                        derivationPath: path,
                        title: "Bitcoin · \(btcTypeLabel(type))",
                        subtitle: "\(desc) · \(path)"
                    ))
                }
            }
            if let ethD = master.derive(path: "m/44'/60'/0'/0/0") {
                let addr = ETHAddress.toChecksumHex(ETHAddress.fromPublicKey(ethD.publicKey))
                out.append(WalletCandidate(
                    id: "eth", chain: .eth, btcAddressType: nil, token: nil,
                    address: addr, derivationPath: "m/44'/60'/0'/0/0",
                    title: "Ethereum (ETH)", subtitle: "\(L("detect.native_coin")) · m/44'/60'/0'/0/0"
                ))
                out.append(WalletCandidate(
                    id: "erc20", chain: .erc20, btcAddressType: nil, token: .usdt,
                    address: addr, derivationPath: "m/44'/60'/0'/0/0",
                    title: L("detect.erc20_title"), subtitle: "\(L("detect.eth_token")) · m/44'/60'/0'/0/0"
                ))
            }
            if let tronD = master.derive(path: "m/44'/195'/0'/0/0"),
               let addr = TRONAddress.toBase58Check(TRONAddress.rawAddress21(fromPublicKey: tronD.publicKey)) {
                out.append(WalletCandidate(
                    id: "tron", chain: .tron, btcAddressType: nil, token: nil,
                    address: addr, derivationPath: "m/44'/195'/0'/0/0",
                    title: "TRON (TRX)", subtitle: "\(L("detect.native_coin")) · m/44'/195'/0'/0/0"
                ))
                out.append(WalletCandidate(
                    id: "trc20", chain: .trc20, btcAddressType: nil, token: .tronUsdt,
                    address: addr, derivationPath: "m/44'/195'/0'/0/0",
                    title: L("detect.trc20_title"), subtitle: "\(L("detect.tron_token")) · m/44'/195'/0'/0/0"
                ))
            }
            return out
        }

        guard let derived = master.derive(path: customPath), derived.privateKey != nil else {
            return []
        }
        return candidatesFromPublicKey(derived.publicKey, compressed: true, path: customPath, testnet: testnet)
    }

    private static func candidatesFromPublicKey(
        _ pub: Secp256k1.PublicKey,
        compressed: Bool,
        path: String,
        testnet: Bool
    ) -> [WalletCandidate] {
        var out = btcCandidates(from: pub, compressed: compressed, path: path, testnet: testnet)
        let ethAddr = ETHAddress.toChecksumHex(ETHAddress.fromPublicKey(pub))
        let pathSuffix = path.isEmpty ? "" : " · \(path)"
        out.append(WalletCandidate(
            id: "eth", chain: .eth, btcAddressType: nil, token: nil,
            address: ethAddr, derivationPath: path,
            title: "Ethereum (ETH)", subtitle: "\(L("detect.eth_native_coin"))\(pathSuffix)"
        ))
        out.append(WalletCandidate(
            id: "erc20", chain: .erc20, btcAddressType: nil, token: .usdt,
            address: ethAddr, derivationPath: path,
            title: L("detect.erc20_title"), subtitle: "\(L("detect.eth_token"))\(pathSuffix)"
        ))
        if let tronAddr = TRONAddress.toBase58Check(TRONAddress.rawAddress21(fromPublicKey: pub)) {
            out.append(WalletCandidate(
                id: "tron", chain: .tron, btcAddressType: nil, token: nil,
                address: tronAddr, derivationPath: path,
                title: "TRON (TRX)", subtitle: "\(L("detect.tron_native_coin"))\(pathSuffix)"
            ))
            out.append(WalletCandidate(
                id: "trc20", chain: .trc20, btcAddressType: nil, token: .tronUsdt,
                address: tronAddr, derivationPath: path,
                title: L("detect.trc20_title"), subtitle: "\(L("detect.tron_token"))\(pathSuffix)"
            ))
        }
        return out
    }

    private static func btcCandidates(
        from pub: Secp256k1.PublicKey,
        compressed: Bool,
        path: String,
        testnet: Bool
    ) -> [WalletCandidate] {
        let types: [(BTCAddressType, String)] = compressed
            ? [(.p2wpkh, L("detect.btc_native_segwit")), (.p2shP2wpkh, L("detect.btc_nested_segwit")), (.p2pkh, L("detect.btc_legacy"))]
            : [(.p2pkh, L("detect.btc_uncompressed_legacy"))]
        let suffix = path.isEmpty ? "" : " · \(path)"
        return types.compactMap { (type, desc) in
            let hash = BTCAddress.hash160(forPublicKey: pub, type: type, compressed: compressed)
            guard let addr = BTCAddress.encode(hash160: hash, type: type, testnet: testnet) else { return nil }
            return WalletCandidate(
                id: "btc-\(type.rawValue)",
                chain: .btc,
                btcAddressType: type,
                token: nil,
                address: addr,
                derivationPath: path,
                title: "Bitcoin · \(btcTypeLabel(type))",
                subtitle: "\(desc)\(suffix)"
            )
        }
    }

    static func btcTypeLabel(_ type: BTCAddressType) -> String {
        switch type {
        case .p2wpkh: return "P2WPKH"
        case .p2shP2wpkh: return "P2SH-P2WPKH"
        case .p2pkh: return "P2PKH"
        }
    }
}
