import Foundation

/// Unverified or unpriced token balance shown for transparency without affecting `totalCNY`.
struct UnpricedTokenItem: Identifiable, Equatable {
    let id: String
    let contract: String
    let symbol: String?
    let amountText: String
}

/// Complete balance snapshot returned by a direct public-address lookup.
struct AddressLookupResult: Equatable {
    let address: String
    let baseChain: Chain
    let chainLabel: String
    let chainId: Int?
    let isTestnet: Bool
    let isActivated: Bool?
    let fiat: FiatCurrency
    let holdings: [TokenHolding]
    let unpricedItems: [UnpricedTokenItem]
    let totalCNY: Double // total in `fiat` currency
    let priceWarning: String?
    let note: String?
    let queriedAt: Date

    init(
        address: String,
        baseChain: Chain,
        chainLabel: String,
        chainId: Int? = nil,
        isTestnet: Bool,
        isActivated: Bool?,
        fiat: FiatCurrency,
        holdings: [TokenHolding],
        unpricedItems: [UnpricedTokenItem],
        totalCNY: Double,
        priceWarning: String?,
        note: String?,
        queriedAt: Date
    ) {
        self.address = address
        self.baseChain = baseChain
        self.chainLabel = chainLabel
        self.chainId = chainId
        self.isTestnet = isTestnet
        self.isActivated = isActivated
        self.fiat = fiat
        self.holdings = holdings
        self.unpricedItems = unpricedItems
        self.totalCNY = totalCNY
        self.priceWarning = priceWarning
        self.note = note
        self.queriedAt = queriedAt
    }

    /// Pre-filled query-only wallet config for one-click "加入监测".
    var suggestedMonitorWallet: WalletConfig {
        var wc = WalletConfig()
        wc.chain = baseChain
        wc.addressOverride = address
        wc.enabled = true
        return wc
    }
}

/// One-shot direct lookup for any BTC / ETH / TRON public address:
/// discovers all supported coin/token balances and estimates RMB (CNY) value.
enum AddressLookupService {
    enum ParsedTarget: Equatable {
        case btc(address: String, typeLabel: String, isTestnet: Bool)
        case eth(bytes20: [UInt8], checksum: String)
        case tron(raw21: [UInt8], base58: String)
    }

    enum ParseOutcome: Equatable {
        case empty
        case valid(ParsedTarget)
        case rejectedSecret(String)
        case invalid(String)
    }

    /// Parses and validates a raw user string as a public blockchain address.
    /// Explicitly rejects private keys, mnemonics, and xprv strings so secrets are not
    /// pasted into the lookup tool by mistake.
    static func parseAddress(_ raw: String) -> ParseOutcome {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        // Detect accidental mnemonic / extended key input first.
        if trimmed.contains(where: { $0.isWhitespace }) {
            let normalized = BIP39.normalize(trimmed)
            if BIP39.validate(normalized) {
                return .rejectedSecret(L("lookup.svc.err_mnemonic"))
            }
            return .invalid(L("lookup.svc.err_whitespace"))
        }
        if trimmed.hasPrefix("xprv") || trimmed.hasPrefix("tprv") {
            return .rejectedSecret(L("lookup.svc.err_xprv"))
        }
        if trimmed.hasPrefix("xpub") || trimmed.hasPrefix("tpub") {
            return .invalid(L("lookup.svc.err_xpub"))
        }

        // Valid public addresses (including BTC P2WSH, Taproot bc1p…, and uppercase Bech32).
        if let recipientBTC = BTCAddress.parseRecipient(trimmed, testnet: nil) {
            let label: String
            switch recipientBTC.kind {
            case .p2pkh: label = "P2PKH"
            case .p2sh: label = "P2SH"
            case .p2wpkh: label = "P2WPKH"
            case .p2wsh: label = "P2WSH"
            case .p2tr: label = "Taproot (P2TR)"
            }
            return .valid(.btc(address: recipientBTC.canonicalAddress, typeLabel: label, isTestnet: recipientBTC.isTestnet))
        }
        if let ethBytes = ETHAddress.parse(trimmed) {
            return .valid(.eth(bytes20: ethBytes, checksum: ETHAddress.toChecksumHex(ethBytes)))
        }
        if let tronRaw = TRONAddress.parse(trimmed),
           let base58 = TRONAddress.toBase58Check(tronRaw) {
            return .valid(.tron(raw21: tronRaw, base58: base58))
        }

        // Detect accidental WIF / 64-char hex private key input.
        if BTCAddress.parsePrivateKeyInfo(trimmed) != nil {
            return .rejectedSecret(L("lookup.svc.err_privkey"))
        }

        return .invalid(L("lookup.svc.err_unrecognized"))
    }

    static func lookupError(_ message: String) -> NSError {
        NSError(domain: "AddressLookup", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    struct PrimaryTokenHint: Equatable {
        let chain: Chain
        let token: TokenConfig
        let priceIdOverride: String
    }

    /// Queries all discovered balances and fiat values for any BTC / ETH / TRON address.
    /// When `primaryToken` is provided (from WalletDetailView / TransferWizardView requery),
    /// directly queries that configured ERC-20 / TRC-20 contract so 0 balances, custom tokens,
    /// and non-mainnet EVM tokens are reflected authoritatively in the live snapshot.
    static func lookup(
        rawAddress: String,
        providers: ProviderConfig,
        priceService: PriceService? = nil,
        fiat: FiatCurrency = .cny,
        testnet: Bool = false,
        primaryToken: PrimaryTokenHint? = nil
    ) async throws -> AddressLookupResult {
        let target: ParsedTarget
        switch parseAddress(rawAddress) {
        case .empty:
            throw lookupError(L("lookup.svc.err_empty"))
        case .rejectedSecret(let msg), .invalid(let msg):
            throw lookupError(msg)
        case .valid(let t):
            target = t
        }

        let ps = priceService ?? PriceService(providers: providers)

        switch target {
        case .btc(let address, let typeLabel, let isTestnet):
            let btcApi = BtcApi(base: providers.btcApiBase, testnet: isTestnet)
            let utxos = try await btcApi.utxos(address: address)
            let totalSats = utxos.reduce(U256.zero) { $0.adding(U256($1.valueSats)) }
            let btcDisplay = totalSats.toDouble(decimals: 8)
            var holding = TokenHolding(
                id: "native",
                contract: "",
                symbol: "BTC",
                decimals: 8,
                balanceRaw: totalSats,
                balanceDisplay: btcDisplay,
                priceId: isTestnet ? nil : "bitcoin",
                usdPrice: nil,
                isKnown: true
            )
            var priceWarning: String?
            if !isTestnet {
                let prices = await ps.prices(ids: ["bitcoin"], fiat: fiat)
                if let p = prices["bitcoin"] {
                    holding.priceCNY = p
                    holding.valueCNY = btcDisplay * p
                } else {
                    priceWarning = L("lookup.svc.btc_price_warn", fiat.rawValue)
                }
            }
            let label = isTestnet ? L("lookup.svc.chain_btc_testnet", typeLabel) : "Bitcoin · \(typeLabel)"
            let note = isTestnet
                ? L("lookup.svc.note_btc_testnet")
                : (utxos.isEmpty ? L("lookup.svc.note_btc_no_utxo") : L("lookup.svc.note_btc_utxo_count", utxos.count))
            return AddressLookupResult(
                address: address,
                baseChain: .btc,
                chainLabel: label,
                chainId: nil,
                isTestnet: isTestnet,
                isActivated: nil,
                fiat: fiat,
                holdings: [holding],
                unpricedItems: [],
                totalCNY: holding.valueCNY ?? 0,
                priceWarning: priceWarning,
                note: note,
                queriedAt: Date()
            )

        case .eth(let bytes20, let checksum):
            let ethApi = EthApi(rpc: providers.ethRpc, chainIdOverride: providers.ethChainId)
            let explorerApi = ExplorerApi(explorerApiKey: providers.explorerApiKey)
            async let nativeTask = ethApi.balance(address: bytes20)
            async let chainIdTask = ethApi.chainId()
            let nativeWei = try await nativeTask
            let chainId = try await chainIdTask
            let chainMeta = EVMNetworkPreset.metadata(for: chainId)
            let isEvmTestnet = chainMeta.isTestnet || (testnet && chainId != 1 && EVMNetworkPreset.byChainId(chainId) == nil)

            var holdings: [TokenHolding] = [
                TokenHolding(
                    id: "native",
                    contract: "",
                    symbol: chainMeta.nativeSymbol,
                    decimals: 18,
                    balanceRaw: nativeWei,
                    balanceDisplay: nativeWei.toDouble(decimals: 18),
                    priceId: isEvmTestnet ? nil : chainMeta.nativePriceId,
                    usdPrice: nil,
                    isKnown: true
                ),
            ]
            var unpricedItems: [UnpricedTokenItem] = []
            var note: String?

            if chainId == 1 {
                if let bsTokens = try? await explorerApi.ethTokenBalances(address20: bytes20) {
                    for item in bsTokens {
                        let key = TokenCatalog.canonicalContract(item.contract, baseChain: .eth)
                        if let known = TokenCatalog.lookupEth(contract: item.contract) {
                            holdings.append(TokenHolding(
                                id: key,
                                contract: known.contract,
                                symbol: known.symbol,
                                decimals: known.decimals,
                                balanceRaw: item.balanceRaw,
                                balanceDisplay: item.balanceRaw.toDouble(decimals: known.decimals),
                                priceId: known.priceId,
                                usdPrice: item.exchangeRateUSD,
                                isKnown: true
                            ))
                        } else if let usd = item.exchangeRateUSD, usd > 0 {
                            holdings.append(TokenHolding(
                                id: key,
                                contract: item.contract,
                                symbol: item.symbol,
                                decimals: item.decimals,
                                balanceRaw: item.balanceRaw,
                                balanceDisplay: item.balanceRaw.toDouble(decimals: item.decimals),
                                priceId: nil,
                                usdPrice: usd,
                                isKnown: true
                            ))
                        } else {
                            let amt = String(format: "%.8g", item.balanceRaw.toDouble(decimals: item.decimals)) + " " + item.symbol
                            unpricedItems.append(UnpricedTokenItem(
                                id: key,
                                contract: item.contract,
                                symbol: item.symbol,
                                amountText: amt
                            ))
                        }
                    }
                } else {
                    // Fallback to direct RPC Multicall3 for verified Ethereum mainnet tokens when Blockscout is unavailable.
                    let fallbackTokens = TokenCatalog.ethTokens
                    note = L("lookup.svc.note_multicall_fallback", fallbackTokens.map(\.symbol).joined(separator: " / "))
                    let contractPairs: [(TokenCatalog.Entry, [UInt8])] = fallbackTokens.compactMap { entry in
                        guard let cBytes = ETHAddress.parse(entry.contract) else { return nil }
                        return (entry, cBytes)
                    }
                    if let batch = try? await ethApi.multicall3ERC20Balances(contracts: contractPairs.map(\.1), owner: bytes20),
                       batch.count == contractPairs.count {
                        for (pair, maybeRaw) in zip(contractPairs, batch) {
                            guard let raw = maybeRaw, !raw.isZero else { continue }
                            let entry = pair.0
                            holdings.append(TokenHolding(
                                id: TokenCatalog.canonicalContract(entry.contract, baseChain: .eth),
                                contract: entry.contract,
                                symbol: entry.symbol,
                                decimals: entry.decimals,
                                balanceRaw: raw,
                                balanceDisplay: raw.toDouble(decimals: entry.decimals),
                                priceId: entry.priceId,
                                usdPrice: nil,
                                isKnown: true
                            ))
                        }
                    } else {
                        let probed: [TokenHolding] = await withTaskGroup(of: TokenHolding?.self) { group in
                            for (entry, cBytes) in contractPairs {
                                group.addTask {
                                    guard let raw = try? await ethApi.erc20Balance(contract: cBytes, owner: bytes20),
                                          !raw.isZero else {
                                        return nil
                                    }
                                    return TokenHolding(
                                        id: TokenCatalog.canonicalContract(entry.contract, baseChain: .eth),
                                        contract: entry.contract,
                                        symbol: entry.symbol,
                                        decimals: entry.decimals,
                                        balanceRaw: raw,
                                        balanceDisplay: raw.toDouble(decimals: entry.decimals),
                                        priceId: entry.priceId,
                                        usdPrice: nil,
                                        isKnown: true
                                    )
                                }
                            }
                            var found: [TokenHolding] = []
                            for await h in group {
                                if let h { found.append(h) }
                            }
                            return found
                        }
                        holdings += probed
                    }
                }
            } else {
                // Non-mainnet EVM chain: do NOT probe Ethereum L1 USDT/USDC contracts!
                note = isEvmTestnet
                    ? L("lookup.svc.note_evm_testnet_native", chainMeta.name, chainId)
                    : L("lookup.svc.note_evm_nonmainnet_native", chainMeta.name, chainId, chainMeta.nativeSymbol)
            }

            if let hint = primaryToken,
               hint.chain == .erc20,
               let contractBytes = ETHAddress.parse(hint.token.contract) {
                let livePrimaryRaw = try await ethApi.erc20Balance(contract: contractBytes, owner: bytes20)
                let key = TokenCatalog.canonicalContract(hint.token.contract, baseChain: .eth)
                let existingUsd = holdings.first(where: { $0.id == key })?.usdPrice
                holdings.removeAll { $0.id == key }
                unpricedItems.removeAll { TokenCatalog.canonicalContract($0.contract, baseChain: .eth) == key }
                let explicitOverride = hint.priceIdOverride.trimmingCharacters(in: .whitespacesAndNewlines)
                let primaryPriceId: String?
                if !explicitOverride.isEmpty {
                    primaryPriceId = explicitOverride
                } else if isEvmTestnet {
                    primaryPriceId = nil
                } else {
                    let tokOverride = hint.token.priceId.trimmingCharacters(in: .whitespacesAndNewlines)
                    primaryPriceId = PriceService.coingeckoID(
                        symbol: hint.token.symbol,
                        priceIdOverride: tokOverride.isEmpty ? nil : tokOverride
                    )
                }
                let sym = hint.token.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
                let resolvedSym = sym.isEmpty ? "ERC20" : sym
                holdings.append(TokenHolding(
                    id: key,
                    contract: hint.token.contract,
                    symbol: resolvedSym,
                    decimals: hint.token.decimals,
                    balanceRaw: livePrimaryRaw,
                    balanceDisplay: livePrimaryRaw.toDouble(decimals: hint.token.decimals),
                    priceId: primaryPriceId,
                    usdPrice: (primaryPriceId == nil && !isEvmTestnet) ? existingUsd : nil,
                    isKnown: true
                ))
                if chainId != 1 {
                    note = isEvmTestnet
                        ? L("lookup.svc.note_evm_testnet_assets", chainMeta.name, chainId)
                        : L("lookup.svc.note_evm_nonmainnet_primary", chainMeta.name, chainId, chainMeta.nativeSymbol, resolvedSym)
                }
            }

            let priced = await applyPrices(to: holdings, priceService: ps, fiat: fiat)
            return AddressLookupResult(
                address: checksum,
                baseChain: .eth,
                chainLabel: chainMeta.name,
                chainId: chainId,
                isTestnet: isEvmTestnet,
                isActivated: nil,
                fiat: fiat,
                holdings: priced.holdings,
                unpricedItems: unpricedItems,
                totalCNY: isEvmTestnet ? 0 : priced.totalCNY,
                priceWarning: isEvmTestnet ? nil : priced.priceWarning,
                note: note,
                queriedAt: Date()
            )

        case .tron(let raw21, let base58):
            let tronApi = TronApi(base: providers.tronApiBase, apiKey: providers.tronApiKey, testnet: testnet)
            let overview = try await tronApi.accountOverview(address: base58)
            var holdings: [TokenHolding] = [
                TokenHolding(
                    id: "native",
                    contract: "",
                    symbol: "TRX",
                    decimals: 6,
                    balanceRaw: U256(overview.trxSun),
                    balanceDisplay: Double(overview.trxSun) / 1e6,
                    priceId: testnet ? nil : "tron",
                    usdPrice: nil,
                    isKnown: true
                ),
            ]
            var unpricedItems: [UnpricedTokenItem] = []
            if overview.isActivated {
                for item in overview.trc20Balances {
                    let key = TokenCatalog.canonicalContract(item.contract, baseChain: .tron)
                    if let known = TokenCatalog.lookupTron(contract: item.contract) {
                        holdings.append(TokenHolding(
                            id: key,
                            contract: known.contract,
                            symbol: known.symbol,
                            decimals: known.decimals,
                            balanceRaw: item.raw,
                            balanceDisplay: item.raw.toDouble(decimals: known.decimals),
                            priceId: testnet ? nil : known.priceId,
                            usdPrice: nil,
                            isKnown: true
                        ))
                    } else {
                        let displayContract = TRONAddress.canonical(item.contract) ?? item.contract
                        unpricedItems.append(UnpricedTokenItem(
                            id: key,
                            contract: displayContract,
                            symbol: nil,
                            amountText: L("lookup.svc.raw_value", item.raw.decimalString)
                        ))
                    }
                }
            } else if !testnet {
                // Unactivated mainnet TRON addresses return `data: []` from `/v1/accounts` even when they
                // hold TRC-20 balances (e.g. USDT/USDC sent to a brand-new address). Probe USDT & USDC directly.
                let ownerTvm20 = Array(raw21[1...])
                for fallbackToken in [TokenConfig.tronUsdt, TokenConfig.tronUsdc] {
                    guard let c21 = TRONAddress.parse(fallbackToken.contract),
                          let raw = try? await tronApi.trc20Balance(contract21: c21, ownerTvm20: ownerTvm20),
                          !raw.isZero else {
                        continue
                    }
                    let key = TokenCatalog.canonicalContract(fallbackToken.contract, baseChain: .tron)
                    holdings.append(TokenHolding(
                        id: key,
                        contract: fallbackToken.contract,
                        symbol: fallbackToken.symbol,
                        decimals: fallbackToken.decimals,
                        balanceRaw: raw,
                        balanceDisplay: raw.toDouble(decimals: fallbackToken.decimals),
                        priceId: fallbackToken.priceId,
                        usdPrice: nil,
                        isKnown: true
                    ))
                }
            }

            if let hint = primaryToken,
               hint.chain == .trc20,
               let contract21 = TRONAddress.parse(hint.token.contract) {
                let key = TokenCatalog.canonicalContract(hint.token.contract, baseChain: .tron)
                let livePrimaryRaw: U256
                if overview.isActivated {
                    let matched = overview.trc20Balances.first {
                        TokenCatalog.canonicalContract($0.contract, baseChain: .tron) == key
                    }
                    livePrimaryRaw = matched?.raw ?? .zero
                } else {
                    livePrimaryRaw = try await tronApi.trc20Balance(contract21: contract21, ownerTvm20: Array(raw21[1...]))
                }
                holdings.removeAll { $0.id == key }
                unpricedItems.removeAll { TokenCatalog.canonicalContract($0.contract, baseChain: .tron) == key }
                let explicitOverride = hint.priceIdOverride.trimmingCharacters(in: .whitespacesAndNewlines)
                let primaryPriceId: String?
                if !explicitOverride.isEmpty {
                    primaryPriceId = explicitOverride
                } else if testnet {
                    primaryPriceId = nil
                } else {
                    let tokOverride = hint.token.priceId.trimmingCharacters(in: .whitespacesAndNewlines)
                    primaryPriceId = PriceService.coingeckoID(
                        symbol: hint.token.symbol,
                        priceIdOverride: tokOverride.isEmpty ? nil : tokOverride
                    )
                }
                let sym = hint.token.symbol.trimmingCharacters(in: .whitespacesAndNewlines)
                holdings.append(TokenHolding(
                    id: key,
                    contract: hint.token.contract,
                    symbol: sym.isEmpty ? "TRC20" : sym,
                    decimals: hint.token.decimals,
                    balanceRaw: livePrimaryRaw,
                    balanceDisplay: livePrimaryRaw.toDouble(decimals: hint.token.decimals),
                    priceId: primaryPriceId,
                    usdPrice: nil,
                    isKnown: true
                ))
            }

            let priced = await applyPrices(to: holdings, priceService: ps, fiat: fiat)
            let note: String?
            if testnet {
                note = overview.isActivated
                    ? L("lookup.svc.note_tron_testnet")
                    : L("lookup.svc.note_tron_testnet_unactivated")
            } else if overview.isActivated {
                note = nil
            } else {
                let nonZeroTokens = holdings.filter { $0.id != "native" && !$0.balanceRaw.isZero }
                if !nonZeroTokens.isEmpty {
                    let syms = nonZeroTokens.map(\.symbol).joined(separator: "/")
                    note = L("lookup.svc.note_tron_unactivated_tokens", syms)
                } else {
                    note = primaryToken != nil
                        ? L("lookup.svc.note_tron_unactivated_primary_empty")
                        : L("lookup.svc.note_tron_unactivated_empty")
                }
            }
            return AddressLookupResult(
                address: base58,
                baseChain: .tron,
                chainLabel: testnet ? L("lookup.svc.chain_tron_testnet") : "TRON",
                isTestnet: testnet,
                isActivated: overview.isActivated,
                fiat: fiat,
                holdings: priced.holdings,
                unpricedItems: unpricedItems,
                totalCNY: testnet ? 0 : priced.totalCNY,
                priceWarning: testnet ? nil : priced.priceWarning,
                note: note,
                queriedAt: Date()
            )
        }
    }

    private static func applyPrices(
        to rawHoldings: [TokenHolding],
        priceService: PriceService,
        fiat: FiatCurrency
    ) async -> (holdings: [TokenHolding], totalCNY: Double, priceWarning: String?) {
        var ids: Set<String> = []
        var needsTetherFX = false
        for h in rawHoldings {
            if let pid = h.priceId, !pid.isEmpty {
                ids.insert(pid)
            } else if h.usdPrice != nil && fiat == .cny {
                needsTetherFX = true
            }
        }
        if needsTetherFX { ids.insert("tether") }

        let prices = await priceService.prices(ids: Array(ids), fiat: fiat)
        let tetherFiat = prices["tether"]

        var out = rawHoldings
        var missingQuotes = 0
        for i in out.indices {
            let h = out[i]
            if let pid = h.priceId, !pid.isEmpty, let p = prices[pid] {
                out[i].priceCNY = p
                out[i].valueCNY = h.balanceDisplay * p
            } else if let usd = h.usdPrice {
                if fiat == .usd {
                    out[i].priceCNY = usd
                    out[i].valueCNY = h.balanceDisplay * usd
                } else if let fx = tetherFiat {
                    let rate = usd * fx
                    out[i].priceCNY = rate
                    out[i].valueCNY = h.balanceDisplay * rate
                } else if !h.balanceRaw.isZero {
                    missingQuotes += 1
                }
            } else if let pid = h.priceId, !pid.isEmpty, !h.balanceRaw.isZero {
                missingQuotes += 1
            }
        }

        out.sort { lhs, rhs in
            if (lhs.id == "native") != (rhs.id == "native") {
                return lhs.id == "native"
            }
            let lv = lhs.valueCNY ?? -1
            let rv = rhs.valueCNY ?? -1
            if lv != rv { return lv > rv }
            return lhs.symbol < rhs.symbol
        }

        let total = out.reduce(0.0) { $0 + ($1.valueCNY ?? 0) }
        let warning = missingQuotes > 0
            ? L("lookup.svc.missing_quotes_warn", missingQuotes, fiat.rawValue)
            : nil
        return (out, total, warning)
    }
}
