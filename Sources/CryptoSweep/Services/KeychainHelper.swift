import Foundation
import Security

/// Optional macOS Keychain storage for wallet secrets (mnemonics, xprv, private keys).
/// Plaintext `config.json` remains the default unless the user opts in via Settings.
enum KeychainHelper {
    private static let service = "local.cryptosweep.app.secrets"

    static func account(walletID: String, field: String) -> String {
        "\(walletID).\(field)"
    }

    @discardableResult
    static func store(_ value: String, walletID: String, field: String) -> Bool {
        let acct = account(walletID: walletID, field: field)
        let data = Data(value.utf8)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct,
        ]
        if value.isEmpty {
            SecItemDelete(query as CFDictionary)
            return true
        }
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
        }
        return status == errSecSuccess
    }

    static func load(walletID: String, field: String) -> String? {
        let acct = account(walletID: walletID, field: field)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: acct,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func delete(walletID: String) {
        for field in ["mnemonic", "mnemonicPassphrase", "xprv", "privateKey"] {
            let query: [String: Any] = [
                kSecClass as String: kSecClassGenericPassword,
                kSecAttrService as String: service,
                kSecAttrAccount as String: account(walletID: walletID, field: field),
            ]
            SecItemDelete(query as CFDictionary)
        }
    }

    @discardableResult
    static func saveWalletSecrets(_ wallet: WalletConfig) -> Bool {
        let ok1 = store(wallet.mnemonic, walletID: wallet.id, field: "mnemonic")
        let ok2 = store(wallet.mnemonicPassphrase, walletID: wallet.id, field: "mnemonicPassphrase")
        let ok3 = store(wallet.xprv, walletID: wallet.id, field: "xprv")
        let ok4 = store(wallet.privateKey, walletID: wallet.id, field: "privateKey")
        return ok1 && ok2 && ok3 && ok4
    }

    static func hydrate(_ wallet: WalletConfig) -> WalletConfig {
        var copy = wallet
        if copy.mnemonic.isEmpty, let v = load(walletID: wallet.id, field: "mnemonic") {
            copy.mnemonic = v
        }
        if copy.mnemonicPassphrase.isEmpty, let v = load(walletID: wallet.id, field: "mnemonicPassphrase") {
            copy.mnemonicPassphrase = v
        }
        if copy.xprv.isEmpty, let v = load(walletID: wallet.id, field: "xprv") {
            copy.xprv = v
        }
        if copy.privateKey.isEmpty, let v = load(walletID: wallet.id, field: "privateKey") {
            copy.privateKey = v
        }
        return copy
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
