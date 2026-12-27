import Foundation

/// Presets and metadata for EVM networks supported by CryptoSweep's generic `EthApi`.
struct EVMNetworkPreset: Identifiable, Equatable {
    let id: Int // chainId
    let name: String
    let rpcURL: String
    let explorerBase: String
    let nativeSymbol: String
    let nativePriceId: String?
    let isTestnet: Bool

    static let all: [EVMNetworkPreset] = [
        EVMNetworkPreset(id: 1, name: "Ethereum", rpcURL: "https://ethereum-rpc.publicnode.com", explorerBase: "https://etherscan.io", nativeSymbol: "ETH", nativePriceId: "ethereum", isTestnet: false),
        EVMNetworkPreset(id: 42161, name: "Arbitrum", rpcURL: "https://arbitrum-one-rpc.publicnode.com", explorerBase: "https://arbiscan.io", nativeSymbol: "ETH", nativePriceId: "ethereum", isTestnet: false),
        EVMNetworkPreset(id: 8453, name: "Base", rpcURL: "https://base-rpc.publicnode.com", explorerBase: "https://basescan.org", nativeSymbol: "ETH", nativePriceId: "ethereum", isTestnet: false),
        EVMNetworkPreset(id: 10, name: "Optimism", rpcURL: "https://optimism-rpc.publicnode.com", explorerBase: "https://optimistic.etherscan.io", nativeSymbol: "ETH", nativePriceId: "ethereum", isTestnet: false),
        EVMNetworkPreset(id: 137, name: "Polygon", rpcURL: "https://polygon-bor-rpc.publicnode.com", explorerBase: "https://polygonscan.com", nativeSymbol: "POL", nativePriceId: "polygon-ecosystem-token", isTestnet: false),
        EVMNetworkPreset(id: 56, name: "BNB Chain", rpcURL: "https://bsc-rpc.publicnode.com", explorerBase: "https://bscscan.com", nativeSymbol: "BNB", nativePriceId: "binancecoin", isTestnet: false),
    ]

    static let testnets: [EVMNetworkPreset] = [
        EVMNetworkPreset(id: 11155111, name: "Ethereum Sepolia", rpcURL: "https://ethereum-sepolia-rpc.publicnode.com", explorerBase: "https://sepolia.etherscan.io", nativeSymbol: "SepoliaETH", nativePriceId: nil, isTestnet: true),
        EVMNetworkPreset(id: 17000, name: "Ethereum Holesky", rpcURL: "https://ethereum-holesky-rpc.publicnode.com", explorerBase: "https://holesky.etherscan.io", nativeSymbol: "HoleskyETH", nativePriceId: nil, isTestnet: true),
        EVMNetworkPreset(id: 84532, name: "Base Sepolia", rpcURL: "https://base-sepolia-rpc.publicnode.com", explorerBase: "https://sepolia.basescan.org", nativeSymbol: "SepoliaETH", nativePriceId: nil, isTestnet: true),
        EVMNetworkPreset(id: 11155420, name: "OP Sepolia", rpcURL: "https://optimism-sepolia-rpc.publicnode.com", explorerBase: "https://sepolia-optimism.etherscan.io", nativeSymbol: "SepoliaETH", nativePriceId: nil, isTestnet: true),
        EVMNetworkPreset(id: 421614, name: "Arbitrum Sepolia", rpcURL: "https://arbitrum-sepolia-rpc.publicnode.com", explorerBase: "https://sepolia.arbiscan.io", nativeSymbol: "SepoliaETH", nativePriceId: nil, isTestnet: true),
        EVMNetworkPreset(id: 97, name: "BNB Testnet", rpcURL: "https://bsc-testnet-rpc.publicnode.com", explorerBase: "https://testnet.bscscan.com", nativeSymbol: "tBNB", nativePriceId: nil, isTestnet: true),
        EVMNetworkPreset(id: 80002, name: "Polygon Amoy", rpcURL: "https://polygon-amoy-bor-rpc.publicnode.com", explorerBase: "https://amoy.polygonscan.com", nativeSymbol: "POL", nativePriceId: nil, isTestnet: true),
    ]

    struct ChainMetadata: Equatable {
        let chainId: Int
        let name: String
        let nativeSymbol: String
        let nativePriceId: String?
        let isTestnet: Bool
        let explorerBase: String?
    }

    static func byChainId(_ chainId: Int?) -> EVMNetworkPreset? {
        guard let chainId else { return all.first }
        return all.first(where: { $0.id == chainId }) ?? testnets.first(where: { $0.id == chainId })
    }

    /// Returns accurate native coin symbol, CoinGecko priceId, testnet flag, and explorer URL for any EVM chainId.
    static func metadata(for chainId: Int) -> ChainMetadata {
        if let preset = byChainId(chainId) {
            return ChainMetadata(
                chainId: preset.id,
                name: preset.name,
                nativeSymbol: preset.nativeSymbol,
                nativePriceId: preset.nativePriceId,
                isTestnet: preset.isTestnet,
                explorerBase: preset.explorerBase
            )
        }
        return ChainMetadata(
            chainId: chainId,
            name: "EVM (Chain \(chainId))",
            nativeSymbol: "Native",
            nativePriceId: nil,
            isTestnet: false,
            explorerBase: nil
        )
    }
}

/// Builds clickable block explorer URLs for addresses, token contracts, and transactions.
/// Strictly validates address / contract / tx-hash formats to prevent URL path/query injection.
enum ExplorerURL {
    private static func isHex64(_ s: String) -> Bool {
        s.count == 64 && s.unicodeScalars.allSatisfy {
            (48...57).contains($0.value) || (65...70).contains($0.value) || (97...102).contains($0.value)
        }
    }

    private static func evmExplorerBase(testnet: Bool, evmChainId: Int?) -> String? {
        if let cid = evmChainId {
            return EVMNetworkPreset.metadata(for: cid).explorerBase
        }
        return testnet ? "https://sepolia.etherscan.io" : "https://etherscan.io"
    }

    static func address(_ address: String, baseChain: Chain, testnet: Bool = false, evmChainId: Int? = nil) -> URL? {
        let addr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addr.isEmpty else { return nil }
        switch baseChain {
        case .btc:
            guard let parsed = BTCAddress.parseRecipient(addr) else { return nil }
            let base = parsed.isTestnet ? "https://mempool.space/testnet" : "https://mempool.space"
            return URL(string: "\(base)/address/\(parsed.canonicalAddress)")
        case .eth, .erc20:
            guard let canonical = ETHAddress.canonical(addr),
                  let base = evmExplorerBase(testnet: testnet, evmChainId: evmChainId) else { return nil }
            return URL(string: "\(base)/address/\(canonical)")
        case .tron, .trc20:
            guard let canonical = TRONAddress.canonical(addr) else { return nil }
            let base = testnet ? "https://nile.tronscan.org" : "https://tronscan.org"
            return URL(string: "\(base)/#/address/\(canonical)")
        }
    }

    static func contract(_ contract: String, baseChain: Chain, testnet: Bool = false, evmChainId: Int? = nil) -> URL? {
        let c = contract.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return nil }
        switch baseChain {
        case .eth, .erc20:
            guard let canonical = ETHAddress.canonical(c),
                  let base = evmExplorerBase(testnet: testnet, evmChainId: evmChainId) else { return nil }
            return URL(string: "\(base)/token/\(canonical)")
        case .tron, .trc20:
            guard let canonical = TRONAddress.canonical(c) else { return nil }
            let base = testnet ? "https://nile.tronscan.org" : "https://tronscan.org"
            return URL(string: "\(base)/#/contract/\(canonical)")
        case .btc:
            return nil
        }
    }

    static func transaction(_ txid: String, baseChain: Chain, testnet: Bool = false, evmChainId: Int? = nil, isDryRun: Bool = false) -> URL? {
        guard !isDryRun else { return nil }
        let hash = txid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hash.isEmpty, hash != "dry-run", !hash.hasPrefix("dry-run") else { return nil }
        switch baseChain {
        case .btc:
            guard isHex64(hash) else { return nil }
            let base = testnet ? "https://mempool.space/testnet" : "https://mempool.space"
            return URL(string: "\(base)/tx/\(hash.lowercased())")
        case .eth, .erc20:
            let bare = (hash.hasPrefix("0x") || hash.hasPrefix("0X")) ? String(hash.dropFirst(2)) : hash
            guard isHex64(bare),
                  let base = evmExplorerBase(testnet: testnet, evmChainId: evmChainId) else { return nil }
            return URL(string: "\(base)/tx/0x\(bare.lowercased())")
        case .tron, .trc20:
            let bare = (hash.hasPrefix("0x") || hash.hasPrefix("0X")) ? String(hash.dropFirst(2)) : hash
            guard isHex64(bare) else { return nil }
            let base = testnet ? "https://nile.tronscan.org" : "https://tronscan.org"
            return URL(string: "\(base)/#/transaction/\(bare.lowercased())")
        }
    }
}
