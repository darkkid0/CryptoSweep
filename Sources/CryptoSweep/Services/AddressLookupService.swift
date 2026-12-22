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
    let isTestnet: Bool
    let isActivated: Bool?
    let fiat: FiatCurrency
    let holdings: [TokenHolding]
    let unpricedItems: [UnpricedTokenItem]
    let totalCNY: Double // total in `fiat` currency
    let priceWarning: String?
    let note: String?
    let queriedAt: Date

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
        case btc(address: String, type: BTCAddressType, isTestnet: Bool)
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
                return .rejectedSecret("检测到助记词；查询框仅接受公开地址。如需导入钱包，请使用「＋ 添加钱包」。")
            }
            return .invalid("地址不应包含空格；请粘贴单个 BTC / ETH / TRON 公开地址。")
        }
        if trimmed.hasPrefix("xprv") || trimmed.hasPrefix("tprv") {
            return .rejectedSecret("检测到扩展私钥 (xprv/tprv)；查询框仅接受公开地址。如需导入，请使用「＋ 添加钱包」。")
        }
        if trimmed.hasPrefix("xpub") || trimmed.hasPrefix("tpub") {
            return .invalid("暂不支持直接查询扩展公钥 (xpub/tpub)，请粘贴单个 BTC 地址。")
        }

        // Valid public addresses.
        if let parsedBTC = BTCAddress.parse(trimmed, testnet: nil) {
            let isTestnet = BTCAddress.parse(trimmed, testnet: true) != nil
            return .valid(.btc(address: trimmed, type: parsedBTC.type, isTestnet: isTestnet))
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
            return .rejectedSecret("检测到私钥；查询框仅接受公开地址。如需导入并自动识别余额，请使用「＋ 添加钱包」。")
        }

        return .invalid("无法识别地址格式（支持 BTC bc1/1/3/tb1、ETH 0x…、TRON T…/41…）")
    }

    static func lookupError(_ message: String) -> NSError {
        NSError(domain: "AddressLookup", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Queries all discovered balances and fiat values for any BTC / ETH / TRON address.
    static func lookup(
        rawAddress: String,
        providers: ProviderConfig,
        priceService: PriceService? = nil,
        fiat: FiatCurrency = .cny
    ) async throws -> AddressLookupResult {
        let target: ParsedTarget
        switch parseAddress(rawAddress) {
        case .empty:
            throw lookupError("请输入钱包地址")
        case .rejectedSecret(let msg), .invalid(let msg):
            throw lookupError(msg)
        case .valid(let t):
            target = t
        }

        let ps = priceService ?? PriceService(providers: providers)

        switch target {
        case .btc(let address, let btcType, let isTestnet):
            let trimmedBase = providers.btcApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
            let isDefaultMainnet = trimmedBase.isEmpty
                || trimmedBase == "https://mempool.space/api"
                || trimmedBase == "https://mempool.space/api/"
            let apiBase = (isTestnet && isDefaultMainnet) ? "https://mempool.space/testnet/api" : providers.btcApiBase
            let btcApi = BtcApi(base: apiBase)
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
                isKnown: !isTestnet
            )
            var priceWarning: String?
            if !isTestnet {
                let prices = await ps.prices(ids: ["bitcoin"], fiat: fiat)
                if let p = prices["bitcoin"] {
                    holding.priceCNY = p
                    holding.valueCNY = btcDisplay * p
                } else {
                    priceWarning = "暂时无法获取 BTC \(fiat.rawValue) 报价（可能触发价格接口限流）"
                }
            }
            let typeLabel = WalletAutoDetector.btcTypeLabel(btcType)
            let label = isTestnet ? "Bitcoin 测试网 · \(typeLabel)" : "Bitcoin · \(typeLabel)"
            let note = isTestnet
                ? "测试网 BTC 无真实市值"
                : (utxos.isEmpty ? "当前地址暂无 UTXO" : "共 \(utxos.count) 个 UTXO")
            return AddressLookupResult(
                address: address,
                baseChain: .btc,
                chainLabel: label,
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
            async let chainIdTask = try? ethApi.chainId()
            let nativeWei = try await nativeTask
            let chainId = (await chainIdTask) ?? (providers.ethChainId ?? 1)

            var holdings: [TokenHolding] = [
                TokenHolding(
                    id: "native",
                    contract: "",
                    symbol: "ETH",
                    decimals: 18,
                    balanceRaw: nativeWei,
                    balanceDisplay: nativeWei.toDouble(decimals: 18),
                    priceId: "ethereum",
                    usdPrice: nil,
                    isKnown: true
                ),
            ]
            var unpricedItems: [UnpricedTokenItem] = []
            var note: String?

            if chainId == 1, let bsTokens = try? await explorerApi.ethTokenBalances(address20: bytes20) {
                for item in bsTokens {
                    let key = item.contract.lowercased()
                    if let known = TokenCatalog.lookupEth(contract: item.contract) {
                        holdings.append(TokenHolding(
                            id: key,
                            contract: key,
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
                            contract: key,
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
                // Fallback to direct RPC calls for verified catalog ERC-20 tokens on mainnet
                // (or USDT/USDC on non-mainnet EVM chains) when Blockscout is unavailable.
                let fallbackTokens: [TokenCatalog.Entry] = chainId == 1
                    ? TokenCatalog.ethTokens
                    : [
                        TokenCatalog.Entry(symbol: TokenConfig.usdt.symbol, contract: TokenConfig.usdt.contract, decimals: TokenConfig.usdt.decimals, priceId: TokenConfig.usdt.priceId),
                        TokenCatalog.Entry(symbol: TokenConfig.usdc.symbol, contract: TokenConfig.usdc.contract, decimals: TokenConfig.usdc.decimals, priceId: TokenConfig.usdc.priceId),
                    ]
                note = chainId == 1
                    ? "Blockscout 暂不可用，当前已通过 RPC Multicall3 查询 ETH 及常见代币（\(fallbackTokens.map(\.symbol).joined(separator: " / "))）"
                    : "当前 RPC Chain ID=\(chainId)，仅查询 ETH / USDT / USDC"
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
                            id: entry.contract.lowercased(),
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
                                    id: entry.contract.lowercased(),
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

            let priced = await applyPrices(to: holdings, priceService: ps, fiat: fiat)
            return AddressLookupResult(
                address: checksum,
                baseChain: .eth,
                chainLabel: chainId == 1 ? "Ethereum" : "EVM (Chain \(chainId))",
                isTestnet: false,
                isActivated: nil,
                fiat: fiat,
                holdings: priced.holdings,
                unpricedItems: unpricedItems,
                totalCNY: priced.totalCNY,
                priceWarning: priced.priceWarning,
                note: note,
                queriedAt: Date()
            )

        case .tron(_, let base58):
            let tronApi = TronApi(base: providers.tronApiBase, apiKey: providers.tronApiKey)
            let overview = try await tronApi.accountOverview(address: base58)
            var holdings: [TokenHolding] = [
                TokenHolding(
                    id: "native",
                    contract: "",
                    symbol: "TRX",
                    decimals: 6,
                    balanceRaw: U256(overview.trxSun),
                    balanceDisplay: Double(overview.trxSun) / 1e6,
                    priceId: "tron",
                    usdPrice: nil,
                    isKnown: true
                ),
            ]
            var unpricedItems: [UnpricedTokenItem] = []
            for item in overview.trc20Balances {
                let key = item.contract.lowercased()
                if let known = TokenCatalog.lookupTron(contract: item.contract) {
                    holdings.append(TokenHolding(
                        id: key,
                        contract: known.contract,
                        symbol: known.symbol,
                        decimals: known.decimals,
                        balanceRaw: item.raw,
                        balanceDisplay: item.raw.toDouble(decimals: known.decimals),
                        priceId: known.priceId,
                        usdPrice: nil,
                        isKnown: true
                    ))
                } else {
                    unpricedItems.append(UnpricedTokenItem(
                        id: key,
                        contract: item.contract,
                        symbol: nil,
                        amountText: "原始值 \(item.raw.decimalString)"
                    ))
                }
            }

            let priced = await applyPrices(to: holdings, priceService: ps, fiat: fiat)
            let note = overview.isActivated ? nil : "该波场地址尚未在链上激活"
            return AddressLookupResult(
                address: base58,
                baseChain: .tron,
                chainLabel: "TRON",
                isTestnet: false,
                isActivated: overview.isActivated,
                fiat: fiat,
                holdings: priced.holdings,
                unpricedItems: unpricedItems,
                totalCNY: priced.totalCNY,
                priceWarning: priced.priceWarning,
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
            } else if !h.balanceRaw.isZero {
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
            ? "有 \(missingQuotes) 种代币暂时未获取到 \(fiat.rawValue) 报价（可能触发价格接口限流）"
            : nil
        return (out, total, warning)
    }
}
