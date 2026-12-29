import Foundation
import Security

/// Abstraction over macOS Keychain calls so `SelfTest` can exercise error paths and rollback
/// deterministically without mutating or prompting the user's real login Keychain.
protocol KeychainBackend {
    func load(service: String, account: String) -> KeychainHelper.LoadResult
    func store(_ value: String, service: String, account: String) -> Bool
    func delete(service: String, account: String) -> Bool
}

struct SecurityKeychainBackend: KeychainBackend {
    func load(service: String, account: String) -> KeychainHelper.LoadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else {
                return .error(errSecDecode)
            }
            return .found(text)
        }
        if status == errSecItemNotFound {
            return .notFound
        }
        return .error(status)
    }

    func store(_ value: String, service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        if value.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
        let data = Data(value.utf8)
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
        ]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            addQuery[kSecAttrSynchronizable as String] = false
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    func delete(service: String, account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        return status == errSecSuccess || status == errSecItemNotFound
    }
}

/// Optional macOS Keychain storage for wallet secrets (mnemonics, xprv, private keys).
/// Plaintext `config.json` remains the default unless the user opts in via Settings.
enum KeychainHelper {
    enum LoadResult: Equatable {
        case found(String)
        case notFound
        case error(OSStatus)
    }

    struct HydrateOutcome {
        let wallet: WalletConfig
        let failedFields: [(field: String, status: OSStatus)]
        var hadError: Bool { !failedFields.isEmpty }
    }

    struct SnapshotEntry {
        let walletID: String
        let field: String
        let previous: LoadResult // only .found or .notFound
    }

    static let baseService = "local.cryptosweep.app.secrets"
    static let secretFields = ["mnemonic", "mnemonicPassphrase", "xprv", "privateKey"]

    /// Swappable backend (defaults to real macOS Security.framework; overridden only in SelfTest).
    static var backend: KeychainBackend = SecurityKeychainBackend()

    /// Isolates custom `CRYPTOSWEEP_CONFIG` and custom `XDG_CONFIG_HOME` paths into their own
    /// Keychain service namespace while keeping both the standard `~/.config/cryptosweep/config.json`
    /// path and the legacy `~/Library/Application Support/CryptoSweep/config.json` path on
    /// `baseService` for backward compatibility (strictly pure, zero filesystem side effects).
    static func service(for configURL: URL = AppConfig.configURL) -> String {
        let standardProdPath = AppConfig.canonicalFilePath(for: AppConfig.standardHomeConfigURL)
        let legacyProdPath = AppConfig.canonicalFilePath(
            for: AppConfig.legacyAppSupportDirectory.appendingPathComponent("config.json")
        )
        let targetPath = AppConfig.canonicalFilePath(for: configURL)
        if targetPath == standardProdPath || targetPath == legacyProdPath {
            return baseService
        }
        let pathHash = Hashing.sha256(Array(targetPath.utf8))
            .prefix(8)
            .map { String(format: "%02x", $0) }
            .joined()
        return "\(baseService).\(pathHash)"
    }

    static func account(walletID: String, field: String) -> String {
        "\(walletID).\(field)"
    }

    @discardableResult
    static func store(_ value: String, walletID: String, field: String, configURL: URL = AppConfig.configURL) -> Bool {
        backend.store(value, service: service(for: configURL), account: account(walletID: walletID, field: field))
    }

    static func loadResult(walletID: String, field: String, configURL: URL = AppConfig.configURL) -> LoadResult {
        backend.load(service: service(for: configURL), account: account(walletID: walletID, field: field))
    }

    static func load(walletID: String, field: String, configURL: URL = AppConfig.configURL) -> String? {
        if case .found(let v) = loadResult(walletID: walletID, field: field, configURL: configURL) {
            return v
        }
        return nil
    }

    @discardableResult
    static func delete(walletID: String, configURL: URL = AppConfig.configURL) -> Bool {
        let svc = service(for: configURL)
        var allOK = true
        for field in secretFields {
            if !backend.delete(service: svc, account: account(walletID: walletID, field: field)) {
                allOK = false
            }
        }
        return allOK
    }

    @discardableResult
    static func saveWalletSecrets(_ wallet: WalletConfig, configURL: URL = AppConfig.configURL) -> Bool {
        let pairs: [(String, String)] = [
            ("mnemonic", wallet.mnemonic),
            ("mnemonicPassphrase", wallet.mnemonicPassphrase),
            ("xprv", wallet.xprv),
            ("privateKey", wallet.privateKey),
        ]
        for (field, value) in pairs {
            if !store(value, walletID: wallet.id, field: field, configURL: configURL) {
                return false
            }
        }
        return true
    }

    /// Snapshots existing Keychain values for `wallets` before a batch mutation.
    /// Fails closed (returns `.failure(OSStatus)`) if ANY read returns a Keychain error so we never
    /// overwrite or wipe secrets when Keychain access is locked/denied.
    static func snapshotSecrets(for wallets: [WalletConfig], configURL: URL = AppConfig.configURL) -> Result<[SnapshotEntry], NSError> {
        var entries: [SnapshotEntry] = []
        entries.reserveCapacity(wallets.count * secretFields.count)
        for wallet in wallets {
            for field in secretFields {
                let res = loadResult(walletID: wallet.id, field: field, configURL: configURL)
                switch res {
                case .found, .notFound:
                    entries.append(SnapshotEntry(walletID: wallet.id, field: field, previous: res))
                case .error(let status):
                    return .failure(NSError(
                        domain: "KeychainHelper",
                        code: Int(status),
                        userInfo: [NSLocalizedDescriptionKey: "读取 macOS 钥匙串失败（状态码 \(status)），已中止写入以避免覆盖或丢失私钥"]
                    ))
                }
            }
        }
        return .success(entries)
    }

    /// Restores Keychain entries to a previously captured snapshot on write or disk-save failure.
    static func restoreSnapshot(_ snapshot: [SnapshotEntry], configURL: URL = AppConfig.configURL) {
        let svc = service(for: configURL)
        for entry in snapshot {
            let acct = account(walletID: entry.walletID, field: entry.field)
            switch entry.previous {
            case .found(let oldValue):
                _ = backend.store(oldValue, service: svc, account: acct)
            case .notFound:
                _ = backend.delete(service: svc, account: acct)
            case .error:
                break
            }
        }
    }

    /// Hydrates empty secret fields from Keychain while explicitly reporting any Keychain read errors.
    static func hydrateResult(_ wallet: WalletConfig, configURL: URL = AppConfig.configURL) -> HydrateOutcome {
        var copy = wallet
        var failed: [(String, OSStatus)] = []

        func readField(_ field: String, into current: inout String) {
            guard current.isEmpty else { return }
            switch loadResult(walletID: wallet.id, field: field, configURL: configURL) {
            case .found(let v):
                current = v
            case .notFound:
                break
            case .error(let status):
                failed.append((field, status))
            }
        }

        readField("mnemonic", into: &copy.mnemonic)
        readField("mnemonicPassphrase", into: &copy.mnemonicPassphrase)
        readField("xprv", into: &copy.xprv)
        readField("privateKey", into: &copy.privateKey)
        return HydrateOutcome(wallet: copy, failedFields: failed)
    }

    static func hydrate(_ wallet: WalletConfig, configURL: URL = AppConfig.configURL) -> WalletConfig {
        hydrateResult(wallet, configURL: configURL).wallet
    }

    static func stripped(_ wallet: WalletConfig) -> WalletConfig {
        var copy = wallet
        copy.mnemonic = ""
        copy.mnemonicPassphrase = ""
        copy.xprv = ""
        copy.privateKey = ""
        return copy
    }
}
