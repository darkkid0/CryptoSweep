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

    // MARK: - Closed-loop wallet verification (cryptographic + disk persistence)

    struct VerificationStep: Identifiable, Equatable {
        let id: String
        let title: String
        let passed: Bool
        let isAdvisory: Bool
        let detail: String
    }

    struct VerificationReport: Equatable {
        var wallet: WalletConfig
        let address: String
        var steps: [VerificationStep]
        var warning: String?

        /// True only when all mandatory local checks (derivation, sign/verify/recover, persistence) passed.
        var isLocallyVerified: Bool {
            let required = steps.filter { !$0.isAdvisory }
            return !required.isEmpty && required.allSatisfy(\.passed)
        }
    }

    /// Runs offline cryptographic verification on a wallet config:
    /// 1. Validates BIP-39 mnemonic & re-derives private key + address independently, ensuring
    ///    exact consistency with `wallet.privateKey` and `expectedAddress`.
    /// 2. Signs a fixed digest with Secp256k1, verifies the signature, recovers the public key,
    ///    and re-encodes the recovered address to prove funds sent here can actually be spent.
    static func verifyCryptographically(
        wallet: WalletConfig,
        expectedAddress: String,
        testnet: Bool = false
    ) -> [VerificationStep] {
        var steps: [VerificationStep] = []

        // Step 1: Independent mnemonic -> key -> address + privateKey cross-check.
        let mnemonicTrim = wallet.mnemonic.trimmingCharacters(in: .whitespacesAndNewlines)
        let privTrim = wallet.privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let mnemonicOK = !mnemonicTrim.isEmpty && BIP39.validate(mnemonicTrim)

        var mnemonicOnly = wallet
        mnemonicOnly.privateKey = ""
        mnemonicOnly.xprv = ""
        mnemonicOnly.addressOverride = ""
        let resolvedFromMnemonic = WalletResolver.resolve(mnemonicOnly, testnet: testnet)

        var privOnly = wallet
        privOnly.mnemonic = ""
        privOnly.xprv = ""
        privOnly.addressOverride = ""
        let resolvedFromPriv = WalletResolver.resolve(privOnly, testnet: testnet)

        let derivedMatch = mnemonicOK
            && resolvedFromMnemonic.error == nil
            && resolvedFromPriv.error == nil
            && resolvedFromMnemonic.address == expectedAddress
            && resolvedFromPriv.address == expectedAddress
            && resolvedFromMnemonic.privateKey == resolvedFromPriv.privateKey
            && resolvedFromMnemonic.privateKey != nil
            && !privTrim.isEmpty

        steps.append(VerificationStep(
            id: "derive",
            title: "助记词与私钥独立派生校验",
            passed: derivedMatch,
            isAdvisory: false,
            detail: derivedMatch
                ? "BIP-39 校验和有效，助记词与私钥独立推导地址均与目标一致"
                : "派生校验失败：\(resolvedFromMnemonic.error ?? resolvedFromPriv.error ?? "地址或私钥不匹配")"
        ))

        // Step 2: Real Secp256k1 sign + verify + public-key recovery -> address re-encoding.
        var signOK = false
        var signDetail = "私钥缺失，无法执行签名自检"
        if let priv = resolvedFromMnemonic.privateKey, let pub = resolvedFromMnemonic.publicKey {
            let testDigest = Hashing.sha256(Array("CryptoSweep-Wallet-Verify-v1:\(expectedAddress)".utf8))
            if let sig = Secp256k1.sign(hash32: testDigest, priv: priv) {
                let verified = Secp256k1.verify(hash32: testDigest, r: sig.r, s: sig.s, pub: pub)
                var recoveredMatch = false
                if verified, let recPub = Secp256k1.recoverPublicKey(hash32: testDigest, r: sig.r, s: sig.s, recid: sig.recid) {
                    let recoveredAddr: String?
                    switch baseChain(for: wallet.chain) {
                    case .btc:
                        recoveredAddr = BTCAddress.encode(hash160: Hashing.hash160(recPub.compressed()), type: .p2wpkh, testnet: testnet)
                    case .eth, .erc20:
                        recoveredAddr = ETHAddress.toChecksumHex(ETHAddress.fromPublicKey(recPub))
                    case .tron, .trc20:
                        recoveredAddr = TRONAddress.toBase58Check(TRONAddress.rawAddress21(fromPublicKey: recPub))
                    }
                    recoveredMatch = (recPub == pub && recoveredAddr == expectedAddress)
                }
                signOK = verified && recoveredMatch
                signDetail = signOK
                    ? "Secp256k1 签名、验签与公钥恢复地址全部通过（确认可正常转出）"
                    : "签名校验或公钥恢复地址不匹配"
            } else {
                signDetail = "Secp256k1 签名失败"
            }
        }
        steps.append(VerificationStep(
            id: "sign",
            title: "离线签名与公钥恢复自检",
            passed: signOK,
            isAdvisory: false,
            detail: signDetail
        ))

        return steps
    }

    /// Reads `configURL` back from disk (plus Keychain when enabled), locates `walletID`,
    /// and re-runs full cryptographic derivation + sign/verify/recover checks to confirm
    /// BOTH mnemonic and privateKey survived persistence intact.
    static func verifyPersistedOnDisk(
        walletID: String,
        expectedAddress: String,
        testnet: Bool = false,
        configURL: URL = AppConfig.configURL
    ) -> VerificationStep {
        do {
            let data = try Data(contentsOf: configURL)
            let (decoded, envelope) = try AppConfig.decodeConfigData(data, configURL: configURL)
            let expectsEncrypted = StorageConfig.load(for: configURL).encryptionEnabled
                || ConfigVaultSession.shared.isUnlocked(for: configURL)
            if expectsEncrypted && envelope == nil {
                return VerificationStep(
                    id: "disk",
                    title: "本地持久化回读校验",
                    passed: false,
                    isAdvisory: false,
                    detail: "安全校验失败：当前处于加密模式但磁盘文件不是加密信封"
                )
            }
            if envelope != nil && decoded.settings.useKeychainForSecrets {
                return VerificationStep(
                    id: "disk",
                    title: "本地持久化回读校验",
                    passed: false,
                    isAdvisory: false,
                    detail: "安全校验失败：加密配置信封不允许拆分私钥至本地钥匙串"
                )
            }
            let hydrated: AppConfig
            if envelope != nil {
                // Encrypted envelopes must contain full wallet secrets self-contained (never backfill from Keychain).
                hydrated = decoded
            } else {
                let (h, keychainErr) = decoded.hydratedFromKeychainWithError(configURL: configURL)
                if let keychainErr {
                    return VerificationStep(
                        id: "disk",
                        title: "本地持久化回读校验",
                        passed: false,
                        isAdvisory: false,
                        detail: "回读钥匙串失败：\(keychainErr)"
                    )
                }
                hydrated = h
            }
            guard let persisted = hydrated.wallet(id: walletID) else {
                return VerificationStep(
                    id: "disk",
                    title: "本地持久化回读校验",
                    passed: false,
                    isAdvisory: false,
                    detail: "回读配置文件时未找到新建钱包记录"
                )
            }
            let cryptoSteps = verifyCryptographically(wallet: persisted, expectedAddress: expectedAddress, testnet: testnet)
            let ok = !cryptoSteps.isEmpty && cryptoSteps.allSatisfy(\.passed)
            let firstFail = cryptoSteps.first(where: { !$0.passed })?.detail
            return VerificationStep(
                id: "disk",
                title: "本地持久化回读校验",
                passed: ok,
                isAdvisory: false,
                detail: ok
                    ? "已从 \(configURL.lastPathComponent) 重新读取并完整通过助记词/私钥派生与签名自检"
                    : "回读还原校验失败：\(firstFail ?? "密钥缺失或地址不一致")"
            )
        } catch {
            return VerificationStep(
                id: "disk",
                title: "本地持久化回读校验",
                passed: false,
                isAdvisory: false,
                detail: "回读配置文件失败：\(error.localizedDescription)"
            )
        }
    }
}