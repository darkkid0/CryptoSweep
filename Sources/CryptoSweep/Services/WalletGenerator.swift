import Foundation

/// Generates fresh wallets (mnemonic + private key + derived address) for use
/// as automatic sweep targets.
enum WalletGenerator {
    struct GeneratedWallet {
        let mnemonic: String
        let privateKeyHex: String
        let address: String
        let chain: Chain        // base chain of the generated wallet
        let derivationPath: String
    }

    /// Map a source wallet's chain to the base chain used for generated targets.
    static func baseChain(for chain: Chain) -> Chain {
        switch chain {
        case .btc: return .btc
        case .eth, .erc20: return .eth
        case .tron, .trc20: return .tron
        }
    }

    /// Generate a new 12-word wallet for the given base chain.
    /// - BTC targets use P2WPKH (`m/84'/0'/0'/0/0` mainnet, `m/84'/1'/0'/0/0` testnet),
    /// - ETH uses `m/44'/60'/0'/0/0`,
    /// - TRON uses `m/44'/195'/0'/0/0`.
    static func generate(baseChain: Chain, testnet: Bool = false) -> GeneratedWallet? {
        guard let mnemonic = BIP39.generate(wordCount: 12) else { return nil }
        guard let seed = BIP39.seed(mnemonic: mnemonic),
              let master = ExtendedKey.master(fromSeed: seed) else { return nil }

        let targetChain: Chain
        let path: String
        switch baseChain {
        case .btc:
            targetChain = .btc
            path = testnet ? "m/84'/1'/0'/0/0" : "m/84'/0'/0'/0/0"
        case .eth, .erc20:
            targetChain = .eth
            path = "m/44'/60'/0'/0/0"
        case .tron, .trc20:
            targetChain = .tron
            path = "m/44'/195'/0'/0/0"
        }
        guard let derived = master.derive(path: path), let priv = derived.privateKey else { return nil }
        let pub = derived.publicKey

        let address: String
        switch targetChain {
        case .btc:
            guard let encoded = BTCAddress.encode(hash160: Hashing.hash160(pub.compressed()), type: .p2wpkh, testnet: testnet) else {
                return nil
            }
            address = encoded
        case .eth:
            address = ETHAddress.toChecksumHex(ETHAddress.fromPublicKey(pub))
        case .tron:
            guard let encoded = TRONAddress.toBase58Check(TRONAddress.rawAddress21(fromPublicKey: pub)) else {
                return nil
            }
            address = encoded
        case .erc20, .trc20:
            return nil // tokens never generate directly
        }

        return GeneratedWallet(mnemonic: mnemonic, privateKeyHex: priv.hexString,
                               address: address, chain: targetChain, derivationPath: path)
    }
}