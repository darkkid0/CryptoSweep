import Foundation

/// A discovered non-primary asset balance held by a monitored address (display & total CNY only).
struct TokenHolding: Identifiable, Equatable {
    let id: String              // "native" or lowercased contract address
    let contract: String        // "" for native TRX/ETH
    let symbol: String
    let decimals: Int
    let balanceRaw: U256
    let balanceDisplay: Double
    let priceId: String?        // CoinGecko id when known/verified
    let usdPrice: Double?       // explorer-reported USD price fallback (e.g. Blockscout)
    let isKnown: Bool           // true for verified catalog / explorer-priced token
    var priceCNY: Double? = nil
    var valueCNY: Double? = nil

    var balanceText: String {
        String(format: "%.8g", balanceDisplay) + " " + symbol
    }
}

/// Verified mainnet contract metadata used to price multi-token holdings safely
/// without trusting spam/airdrop tokens.
enum TokenCatalog {
    struct Entry: Equatable {
        let symbol: String
        let contract: String
        let decimals: Int
        let priceId: String
    }

    static let tronTokens: [Entry] = [
        Entry(symbol: "USDT", contract: "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", decimals: 6, priceId: "tether"),
        Entry(symbol: "USDC", contract: "TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8", decimals: 6, priceId: "usd-coin"),
        Entry(symbol: "USDD", contract: "TXDk8mbtRbXeYuMNS83CfKPaYYT8XWv9Hz", decimals: 18, priceId: "usdd"),
        Entry(symbol: "TUSD", contract: "TUpMhErZL2fhh4sVNULAbNKLokS4GjC1F4", decimals: 18, priceId: "true-usd"),
        Entry(symbol: "WTRX", contract: "TNUC9Qb1rRpS5CbWLmNMxXBjyFoydXjWFR", decimals: 6, priceId: "wrapped-tron"),
        Entry(symbol: "JST", contract: "TCFLL5dx5ZJdKnWuesXxi1VPwjLVmWZZy9", decimals: 18, priceId: "just"),
        Entry(symbol: "SUN", contract: "TSSMHYeV2uE9qYH95DqyoCuNCzEL1NvU3S", decimals: 18, priceId: "sun-token"),
        Entry(symbol: "BTT", contract: "TAFjULxiVgT4qWk6UZwjqwZXTSaGaqnVp4", decimals: 18, priceId: "bittorrent"),
        Entry(symbol: "WIN", contract: "TLa2f6VPqDgRE67v1736s7bJ8Ray5wYjU7", decimals: 6, priceId: "wink"),
    ]

    static let ethTokens: [Entry] = [
        Entry(symbol: "USDT", contract: "0xdac17f958d2ee523a2206206994597c13d831ec7", decimals: 6, priceId: "tether"),
        Entry(symbol: "USDC", contract: "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", decimals: 6, priceId: "usd-coin"),
        Entry(symbol: "DAI", contract: "0x6b175474e89094c44da98b954eedeac495271d0f", decimals: 18, priceId: "dai"),
        Entry(symbol: "WBTC", contract: "0x2260fac5e5542a773aa44fbcfedf7c193bc2c599", decimals: 8, priceId: "wrapped-bitcoin"),
        Entry(symbol: "WETH", contract: "0xc02aaa39b223fe8d0a0e5c4f27ead9083c756cc2", decimals: 18, priceId: "weth"),
        Entry(symbol: "LINK", contract: "0x514910771af9ca656af840dff83e8264ecf986ca", decimals: 18, priceId: "chainlink"),
        Entry(symbol: "UNI", contract: "0x1f9840a85d5af5bf1d1762f925bdaddc4201f984", decimals: 18, priceId: "uniswap"),
        Entry(symbol: "SHIB", contract: "0x95ad61b0a150d79219dcf64e1e6cc01f0b64c4ce", decimals: 18, priceId: "shiba-inu"),
        Entry(symbol: "AAVE", contract: "0x7fc66500c84a76ad7e9c93437bfc5ac33e2ddae9", decimals: 18, priceId: "aave"),
    ]

    private static let tronByHexKey: [String: Entry] = {
        var map: [String: Entry] = [:]
        for entry in tronTokens {
            if let raw = TRONAddress.parse(entry.contract) {
                map[TRONAddress.hexForm(raw)] = entry
            }
        }
        return map
    }()

    private static let tronByLowerBase58: [String: Entry] = {
        var map: [String: Entry] = [:]
        for entry in tronTokens {
            map[entry.contract.lowercased()] = entry
        }
        return map
    }()

    private static let ethByContract: [String: Entry] = {
        var map: [String: Entry] = [:]
        for entry in ethTokens {
            if let bytes = ETHAddress.parse(entry.contract) {
                map["0x" + Hex.encode(bytes)] = entry
            }
        }
        return map
    }()

    /// Canonical contract key for dictionary lookup & comparison across hex / Base58 / checksum variants.
    static func canonicalContract(_ contract: String, baseChain: Chain) -> String {
        let trimmed = contract.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        switch WalletGenerator.baseChain(for: baseChain) {
        case .eth:
            if let bytes = ETHAddress.parse(trimmed) {
                return "0x" + Hex.encode(bytes)
            }
            return trimmed.lowercased()
        case .tron:
            if let raw = TRONAddress.parse(trimmed) {
                return TRONAddress.hexForm(raw)
            }
            if let known = tronByLowerBase58[trimmed.lowercased()],
               let raw = TRONAddress.parse(known.contract) {
                return TRONAddress.hexForm(raw)
            }
            return trimmed
        default:
            return trimmed.lowercased()
        }
    }

    /// Canonical address key for locking, deduplication, and comparison.
    static func canonicalAddressKey(_ address: String, baseChain: Chain) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        switch WalletGenerator.baseChain(for: baseChain) {
        case .btc:
            if let recipient = BTCAddress.parseRecipient(trimmed) {
                return recipient.canonicalAddress
            }
            return trimmed
        case .eth:
            if let bytes = ETHAddress.parse(trimmed) {
                return "0x" + Hex.encode(bytes)
            }
            return trimmed.lowercased()
        case .tron:
            if let raw = TRONAddress.parse(trimmed) {
                return TRONAddress.hexForm(raw)
            }
            return trimmed
        default:
            return trimmed.lowercased()
        }
    }

    static func lookupTron(contract: String) -> Entry? {
        let key = canonicalContract(contract, baseChain: .tron)
        return tronByHexKey[key]
    }

    static func lookupEth(contract: String) -> Entry? {
        let key = canonicalContract(contract, baseChain: .eth)
        return ethByContract[key]
    }

    /// Canonical deduplication key for an address + asset so portfolio totals never double-count.
    static func portfolioAssetKey(baseChain: Chain, address: String, contract: String) -> String {
        let base = WalletGenerator.baseChain(for: baseChain)
        let normAddr = canonicalAddressKey(address, baseChain: base)
        let normContract = canonicalContract(contract, baseChain: base)
        return "\(base.rawValue)|\(normAddr)|\(normContract)"
    }
}
