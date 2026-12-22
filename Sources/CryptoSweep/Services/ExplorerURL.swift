import Foundation

/// Presets for popular EVM networks supported by CryptoSweep's generic `EthApi`.
struct EVMNetworkPreset: Identifiable, Equatable {
    let id: Int // chainId
    let name: String
    let rpcURL: String
    let explorerBase: String

    static let all: [EVMNetworkPreset] = [
        EVMNetworkPreset(id: 1, name: "Ethereum", rpcURL: "https://ethereum-rpc.publicnode.com", explorerBase: "https://etherscan.io"),
        EVMNetworkPreset(id: 42161, name: "Arbitrum", rpcURL: "https://arbitrum-one-rpc.publicnode.com", explorerBase: "https://arbiscan.io"),
        EVMNetworkPreset(id: 8453, name: "Base", rpcURL: "https://base-rpc.publicnode.com", explorerBase: "https://basescan.org"),
        EVMNetworkPreset(id: 10, name: "Optimism", rpcURL: "https://optimism-rpc.publicnode.com", explorerBase: "https://optimistic.etherscan.io"),
        EVMNetworkPreset(id: 137, name: "Polygon", rpcURL: "https://polygon-bor-rpc.publicnode.com", explorerBase: "https://polygonscan.com"),
        EVMNetworkPreset(id: 56, name: "BNB Chain", rpcURL: "https://bsc-rpc.publicnode.com", explorerBase: "https://bscscan.com"),
    ]

    static func byChainId(_ chainId: Int?) -> EVMNetworkPreset? {
        guard let chainId else { return all.first }
        return all.first(where: { $0.id == chainId })
    }
}

/// Builds clickable block explorer URLs for addresses, token contracts, and transactions.
enum ExplorerURL {
    static func address(_ address: String, baseChain: Chain, testnet: Bool = false, evmChainId: Int? = nil) -> URL? {
        let addr = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !addr.isEmpty else { return nil }
        switch baseChain {
        case .btc:
            let base = testnet ? "https://mempool.space/testnet" : "https://mempool.space"
            return URL(string: "\(base)/address/\(addr)")
        case .eth, .erc20:
            let base = EVMNetworkPreset.byChainId(evmChainId)?.explorerBase ?? "https://etherscan.io"
            return URL(string: "\(base)/address/\(addr)")
        case .tron, .trc20:
            return URL(string: "https://tronscan.org/#/address/\(addr)")
        }
    }

    static func contract(_ contract: String, baseChain: Chain, evmChainId: Int? = nil) -> URL? {
        let c = contract.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !c.isEmpty else { return nil }
        switch baseChain {
        case .eth, .erc20:
            let base = EVMNetworkPreset.byChainId(evmChainId)?.explorerBase ?? "https://etherscan.io"
            return URL(string: "\(base)/token/\(c)")
        case .tron, .trc20:
            return URL(string: "https://tronscan.org/#/contract/\(c)")
        case .btc:
            return nil
        }
    }

    static func transaction(_ txid: String, baseChain: Chain, testnet: Bool = false, evmChainId: Int? = nil) -> URL? {
        let hash = txid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hash.isEmpty, hash != "dry-run" else { return nil }
        switch baseChain {
        case .btc:
            let base = testnet ? "https://mempool.space/testnet" : "https://mempool.space"
            return URL(string: "\(base)/tx/\(hash)")
        case .eth, .erc20:
            let base = EVMNetworkPreset.byChainId(evmChainId)?.explorerBase ?? "https://etherscan.io"
            return URL(string: "\(base)/tx/\(hash)")
        case .tron, .trc20:
            return URL(string: "https://tronscan.org/#/transaction/\(hash)")
        }
    }
}
