import Foundation
import CommonCrypto
import CryptoKit
import LocalAuthentication
import Security
import Darwin

// MARK: - Private heap key buffer (no Swift Array CoW leakage)

/// Reference-type fixed-size sensitive byte buffer wiped in-place via `memset_s` on `wipe()` and `deinit`.
/// Avoids Swift `[UInt8]` copy-on-write duplicating secret key material when zeroing.
final class SecureKeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private let buffer: UnsafeMutableRawBufferPointer
    private let allocCount: Int
    private var _isWiped = false

    let byteCount: Int

    var isWiped: Bool {
        lock.lock()
        defer { lock.unlock() }
        return _isWiped
    }

    init(byteCount: Int) {
        let clamped = max(0, byteCount)
        self.byteCount = clamped
        self.allocCount = max(1, clamped)
        self.buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: self.allocCount, alignment: 1)
        self.buffer.initializeMemory(as: UInt8.self, repeating: 0)
    }

    convenience init(data: Data) {
        self.init(byteCount: data.count)
        data.withUnsafeBytes { src in
            if let srcBase = src.baseAddress, let dstBase = buffer.baseAddress, !src.isEmpty {
                memcpy(dstBase, srcBase, src.count)
            }
        }
    }

    convenience init(bytes: [UInt8]) {
        self.init(byteCount: bytes.count)
        bytes.withUnsafeBytes { src in
            if let srcBase = src.baseAddress, let dstBase = buffer.baseAddress, !src.isEmpty {
                memcpy(dstBase, srcBase, src.count)
            }
        }
    }

    convenience init(utf8Of string: String) {
        let count = string.utf8.count
        self.init(byteCount: count)
        if count > 0, let dstBase = buffer.baseAddress {
            let dst = dstBase.assumingMemoryBound(to: UInt8.self)
            var idx = 0
            for byte in string.utf8 {
                dst[idx] = byte
                idx += 1
            }
        }
    }

    deinit {
        if let base = buffer.baseAddress, allocCount > 0 {
            _ = memset_s(base, allocCount, 0, allocCount)
        }
        buffer.deallocate()
    }

    func wipe() {
        lock.lock()
        defer { lock.unlock() }
        if let base = buffer.baseAddress, allocCount > 0 {
            _ = memset_s(base, allocCount, 0, allocCount)
        }
        _isWiped = true
    }

    func withUnsafeMutableBytes<T>(_ body: (UnsafeMutableRawBufferPointer) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(UnsafeMutableRawBufferPointer(start: buffer.baseAddress, count: byteCount))
    }

    func withUnsafeBytes<T>(_ body: (UnsafeRawBufferPointer) throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try body(UnsafeRawBufferPointer(start: buffer.baseAddress, count: byteCount))
    }

    func clone() -> SecureKeyBox? {
        lock.lock()
        defer { lock.unlock() }
        guard !_isWiped else { return nil }
        let copy = SecureKeyBox(byteCount: byteCount)
        if byteCount > 0, let src = buffer.baseAddress, let dst = copy.buffer.baseAddress {
            memcpy(dst, src, byteCount)
        }
        return copy
    }

    func symmetricKey() -> SymmetricKey? {
        lock.lock()
        defer { lock.unlock() }
        guard !_isWiped, byteCount == EncryptedConfigEnvelope.keyLength else { return nil }
        return SymmetricKey(data: UnsafeRawBufferPointer(start: buffer.baseAddress, count: byteCount))
    }

    func base64EncodedString() -> String? {
        lock.lock()
        defer { lock.unlock() }
        guard !_isWiped, let base = buffer.baseAddress else { return nil }
        return Data(bytesNoCopy: base, count: byteCount, deallocator: .none).base64EncodedString()
    }

    /// Test helper verifying all bytes in the backing buffer are zero.
    var isAllZeroBytes: Bool {
        lock.lock()
        defer { lock.unlock() }
        for b in buffer where b != 0 { return false }
        return true
    }
}

/// Wipes a temporary `Data` buffer in-place via `memset_s`.
func wipeDataBuffer(_ data: inout Data) {
    let count = data.count
    guard count > 0 else { return }
    data.withUnsafeMutableBytes { ptr in
        if let base = ptr.baseAddress {
            _ = memset_s(base, ptr.count, 0, ptr.count)
        }
    }
}

// MARK: - Encrypted envelope format

/// Self-describing AEAD encrypted envelope for `AppConfig`.
/// All header metadata fields are bound via AES-256-GCM AAD so any tampering fails authentication.
struct EncryptedConfigEnvelope: Codable, Equatable {
    static let currentFormatVersion = 1
    static let defaultIterations = 600_000
    static let minIterations = 100_000
    static let maxIterations = 5_000_000
    static let maxRevision = Int.max / 2
    static let kdfName = "pbkdf2-hmac-sha512"

    static func nextRevision(after current: Int) -> Int {
        let clamped = min(max(0, current), maxRevision)
        return clamped < maxRevision ? clamped + 1 : maxRevision
    }
    static let cipherName = "aes-256-gcm"
    static let saltLength = 32
    static let nonceLength = 12
    static let tagLength = 16
    static let keyLength = 32

    let cryptosweepEncrypted: Int
    let kdf: String
    let iterations: Int
    let salt: String          // Base64 (32 bytes)
    let cipher: String
    let nonce: String         // Base64 (12 bytes)
    let tag: String           // Base64 (16 bytes)
    let ciphertext: String    // Base64
    let revision: Int         // Monotonically increasing (> 0) for iCloud conflict detection
    let deviceID: String      // Stable per-Mac identifier of the last writer (no "|" or control chars)
    let updatedAt: String     // ISO-8601 UTC timestamp (no "|" or control chars)

    /// Canonical Additional Authenticated Data binding every envelope metadata field.
    /// `validateHeader` forbids `"|"` and control chars in `deviceID`/`updatedAt` so field boundaries are unambiguous.
    var canonicalAAD: Data {
        let joined = [
            "cryptosweep-enc-v\(cryptosweepEncrypted)",
            kdf,
            String(iterations),
            salt,
            cipher,
            String(revision),
            deviceID,
            updatedAt,
        ].joined(separator: "|")
        return Data(joined.utf8)
    }
}

enum ConfigCryptoError: LocalizedError, Equatable {
    case emptyPassword
    case weakPassword(minLength: Int)
    case randomGenerationFailed
    case keyDerivationFailed
    case unsupportedEnvelope(String)
    case invalidEnvelopeEncoding
    case invalidPasswordOrTampered
    case encryptionFailed(String)
    case vaultLocked

    var errorDescription: String? {
        switch self {
        case .emptyPassword:
            return "主密码不能为空"
        case .weakPassword(let minLen):
            return "主密码长度至少需要 \(minLen) 位字符"
        case .randomGenerationFailed:
            return "系统安全随机数生成失败"
        case .keyDerivationFailed:
            return "密钥派生（PBKDF2）失败"
        case .unsupportedEnvelope(let detail):
            return "不支持的加密配置格式：\(detail)"
        case .invalidEnvelopeEncoding:
            return "加密配置信封格式无效或已损坏"
        case .invalidPasswordOrTampered:
            return "主密码错误，或加密配置文件已被篡改/损坏"
        case .encryptionFailed(let detail):
            return "加密失败：\(detail)"
        case .vaultLocked:
            return "配置已锁定，请先输入主密码解锁"
        }
    }
}

// MARK: - Core crypto operations

enum ConfigCrypto {
    static let minimumPasswordLength = 8

    private static func makeEnvelopeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static func makeEnvelopeDecoder() -> JSONDecoder {
        JSONDecoder()
    }

    private static func makeISOFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }

    /// Validates that an AAD-bound header string contains no `"|"` delimiter or ASCII control characters.
    static func isValidHeaderField(_ value: String) -> Bool {
        guard !value.isEmpty, value.utf8.count <= 128 else { return false }
        for scalar in value.unicodeScalars {
            if scalar == "|" || scalar.value < 0x20 || scalar.value == 0x7F {
                return false
            }
        }
        return true
    }

    static func sanitizeDeviceID(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var scalars = String.UnicodeScalarView()
        var utf8Bytes = 0
        for scalar in trimmed.unicodeScalars {
            guard scalar != "|", scalar.value >= 0x20, scalar.value != 0x7F else { continue }
            let scalarLen = scalar.utf8.count
            if utf8Bytes + scalarLen > 64 { break }
            scalars.append(scalar)
            utf8Bytes += scalarLen
        }
        let cleaned = String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? UUID().uuidString : cleaned
    }

    /// Fast discriminator: returns true when `data` is a JSON object containing `"cryptosweepEncrypted"`.
    static func isEncryptedEnvelope(_ data: Data) -> Bool {
        guard let obj = try? JSONSerialization.jsonObject(with: data, options: []) as? [String: Any] else {
            return false
        }
        return obj["cryptosweepEncrypted"] != nil
    }

    /// Parses and validates an `EncryptedConfigEnvelope` without decrypting it.
    static func inspectEnvelope(_ data: Data) throws -> EncryptedConfigEnvelope {
        let env: EncryptedConfigEnvelope
        do {
            env = try makeEnvelopeDecoder().decode(EncryptedConfigEnvelope.self, from: data)
        } catch {
            throw ConfigCryptoError.invalidEnvelopeEncoding
        }
        try validateHeader(env)
        return env
    }

    static func validateHeader(_ env: EncryptedConfigEnvelope) throws {
        guard env.cryptosweepEncrypted == EncryptedConfigEnvelope.currentFormatVersion else {
            throw ConfigCryptoError.unsupportedEnvelope("版本 \(env.cryptosweepEncrypted)")
        }
        guard env.kdf == EncryptedConfigEnvelope.kdfName else {
            throw ConfigCryptoError.unsupportedEnvelope("KDF \(env.kdf)")
        }
        guard env.cipher == EncryptedConfigEnvelope.cipherName else {
            throw ConfigCryptoError.unsupportedEnvelope("算法 \(env.cipher)")
        }
        guard (EncryptedConfigEnvelope.minIterations...EncryptedConfigEnvelope.maxIterations).contains(env.iterations) else {
            throw ConfigCryptoError.unsupportedEnvelope("迭代次数 \(env.iterations) 超出允许范围")
        }
        guard (1...EncryptedConfigEnvelope.maxRevision).contains(env.revision),
              isValidHeaderField(env.deviceID),
              isValidHeaderField(env.updatedAt) else {
            throw ConfigCryptoError.invalidEnvelopeEncoding
        }
        guard let saltData = Data(base64Encoded: env.salt), saltData.count == EncryptedConfigEnvelope.saltLength,
              let nonceData = Data(base64Encoded: env.nonce), nonceData.count == EncryptedConfigEnvelope.nonceLength,
              let tagData = Data(base64Encoded: env.tag), tagData.count == EncryptedConfigEnvelope.tagLength,
              Data(base64Encoded: env.ciphertext) != nil else {
            throw ConfigCryptoError.invalidEnvelopeEncoding
        }
    }

    static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw ConfigCryptoError.randomGenerationFailed
        }
        return Data(bytes)
    }

    /// Hardware-accelerated PBKDF2-HMAC-SHA512 via macOS CommonCrypto, deriving directly into a `SecureKeyBox`.
    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SecureKeyBox {
        guard !password.isEmpty else { throw ConfigCryptoError.emptyPassword }
        guard salt.count == EncryptedConfigEnvelope.saltLength,
              (EncryptedConfigEnvelope.minIterations...EncryptedConfigEnvelope.maxIterations).contains(iterations) else {
            throw ConfigCryptoError.keyDerivationFailed
        }
        let passBox = SecureKeyBox(utf8Of: password)
        defer { passBox.wipe() }
        let keyBox = SecureKeyBox(byteCount: EncryptedConfigEnvelope.keyLength)
        let saltBytes = [UInt8](salt)
        let status: Int32 = passBox.withUnsafeBytes { passPtr in
            saltBytes.withUnsafeBytes { saltPtr in
                keyBox.withUnsafeMutableBytes { outPtr in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passPtr.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passPtr.count,
                        saltPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        saltBytes.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA512),
                        UInt32(iterations),
                        outPtr.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        outPtr.count
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            keyBox.wipe()
            throw ConfigCryptoError.keyDerivationFailed
        }
        return keyBox
    }

    /// Encrypts `plaintext` with an already-derived `SecureKeyBox` + existing salt/iterations,
    /// always generating a fresh random 12-byte GCM nonce and binding all header fields as AAD.
    static func encrypt(
        plaintext: Data,
        keyBox: SecureKeyBox,
        salt: Data,
        iterations: Int,
        revision: Int,
        deviceID: String,
        updatedAt: Date = Date()
    ) throws -> (envelope: EncryptedConfigEnvelope, encoded: Data) {
        guard let symmetricKey = keyBox.symmetricKey() else {
            throw ConfigCryptoError.encryptionFailed("密钥无效或已清零")
        }
        guard salt.count == EncryptedConfigEnvelope.saltLength else {
            throw ConfigCryptoError.encryptionFailed("盐值长度无效")
        }
        guard (EncryptedConfigEnvelope.minIterations...EncryptedConfigEnvelope.maxIterations).contains(iterations) else {
            throw ConfigCryptoError.unsupportedEnvelope("迭代次数 \(iterations) 超出允许范围")
        }
        let nonceData = try randomBytes(count: EncryptedConfigEnvelope.nonceLength)
        let gcmNonce: AES.GCM.Nonce
        do {
            gcmNonce = try AES.GCM.Nonce(data: nonceData)
        } catch {
            throw ConfigCryptoError.encryptionFailed("Nonce 无效")
        }

        let safeRevision = min(max(1, revision), EncryptedConfigEnvelope.maxRevision)
        let safeDeviceID = sanitizeDeviceID(deviceID)
        let stamp = makeISOFormatter().string(from: updatedAt)
        let saltB64 = salt.base64EncodedString()
        let nonceB64 = nonceData.base64EncodedString()
        let placeholder = EncryptedConfigEnvelope(
            cryptosweepEncrypted: EncryptedConfigEnvelope.currentFormatVersion,
            kdf: EncryptedConfigEnvelope.kdfName,
            iterations: iterations,
            salt: saltB64,
            cipher: EncryptedConfigEnvelope.cipherName,
            nonce: nonceB64,
            tag: "",
            ciphertext: "",
            revision: safeRevision,
            deviceID: safeDeviceID,
            updatedAt: stamp
        )
        let sealed: AES.GCM.SealedBox
        do {
            sealed = try AES.GCM.seal(plaintext, using: symmetricKey, nonce: gcmNonce, authenticating: placeholder.canonicalAAD)
        } catch {
            throw ConfigCryptoError.encryptionFailed(error.localizedDescription)
        }
        let envelope = EncryptedConfigEnvelope(
            cryptosweepEncrypted: EncryptedConfigEnvelope.currentFormatVersion,
            kdf: EncryptedConfigEnvelope.kdfName,
            iterations: iterations,
            salt: saltB64,
            cipher: EncryptedConfigEnvelope.cipherName,
            nonce: nonceB64,
            tag: sealed.tag.base64EncodedString(),
            ciphertext: sealed.ciphertext.base64EncodedString(),
            revision: safeRevision,
            deviceID: safeDeviceID,
            updatedAt: stamp
        )
        try validateHeader(envelope)
        let encoded = try makeEnvelopeEncoder().encode(envelope)
        return (envelope, encoded)
    }

    /// Derives a fresh random salt + key from `password` and encrypts `plaintext`.
    static func encryptWithNewPassword(
        plaintext: Data,
        password: String,
        iterations: Int = EncryptedConfigEnvelope.defaultIterations,
        revision: Int = 1,
        deviceID: String
    ) throws -> (envelope: EncryptedConfigEnvelope, encoded: Data, keyBox: SecureKeyBox, salt: Data) {
        let salt = try randomBytes(count: EncryptedConfigEnvelope.saltLength)
        let keyBox = try deriveKey(password: password, salt: salt, iterations: iterations)
        do {
            let (env, encoded) = try encrypt(
                plaintext: plaintext,
                keyBox: keyBox,
                salt: salt,
                iterations: iterations,
                revision: revision,
                deviceID: deviceID
            )
            return (env, encoded, keyBox, salt)
        } catch {
            keyBox.wipe()
            throw error
        }
    }

    /// Decrypts an envelope using an already-derived `SecureKeyBox`.
    static func decrypt(envelope: EncryptedConfigEnvelope, keyBox: SecureKeyBox) throws -> Data {
        try validateHeader(envelope)
        guard let symmetricKey = keyBox.symmetricKey() else {
            throw ConfigCryptoError.invalidPasswordOrTampered
        }
        guard let nonceData = Data(base64Encoded: envelope.nonce),
              let tagData = Data(base64Encoded: envelope.tag),
              let ctData = Data(base64Encoded: envelope.ciphertext) else {
            throw ConfigCryptoError.invalidEnvelopeEncoding
        }
        do {
            let nonce = try AES.GCM.Nonce(data: nonceData)
            let box = try AES.GCM.SealedBox(nonce: nonce, ciphertext: ctData, tag: tagData)
            return try AES.GCM.open(box, using: symmetricKey, authenticating: envelope.canonicalAAD)
        } catch {
            throw ConfigCryptoError.invalidPasswordOrTampered
        }
    }

    /// Derives the key from `password` and decrypts `envelopeData`.
    static func decrypt(
        envelopeData: Data,
        password: String
    ) throws -> (plaintext: Data, envelope: EncryptedConfigEnvelope, keyBox: SecureKeyBox, salt: Data) {
        let envelope = try inspectEnvelope(envelopeData)
        guard let salt = Data(base64Encoded: envelope.salt) else {
            throw ConfigCryptoError.invalidEnvelopeEncoding
        }
        let keyBox = try deriveKey(password: password, salt: salt, iterations: envelope.iterations)
        do {
            let plaintext = try decrypt(envelope: envelope, keyBox: keyBox)
            return (plaintext, envelope, keyBox, salt)
        } catch {
            keyBox.wipe()
            throw error
        }
    }

    /// Password strength rating (for UI feedback).
    enum PasswordStrength {
        case weak, fair, strong

        var label: String {
            switch self {
            case .weak: return "弱"
            case .fair: return "中"
            case .strong: return "强"
            }
        }
    }

    static func evaluatePasswordStrength(_ password: String) -> PasswordStrength {
        guard password.count >= minimumPasswordLength else { return .weak }
        var classes = 0
        if password.contains(where: \.isLowercase) { classes += 1 }
        if password.contains(where: \.isUppercase) { classes += 1 }
        if password.contains(where: \.isNumber) { classes += 1 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { classes += 1 }
        if password.count >= 14 && classes >= 3 { return .strong }
        if password.count >= 12 && classes >= 2 { return .strong }
        if password.count >= 10 && classes >= 2 { return .fair }
        return classes >= 3 ? .fair : .weak
    }

    // MARK: - Remembered Unlock Key (Keychain + LocalAuthentication)

    struct RememberedUnlockRecord: Codable, Equatable {
        let salt: String
        let iterations: Int
        let keyBase64: String
    }

    enum BiometricAuthOutcome {
        case authenticated
        case cancelled
        case failed(String)
    }

    static let rememberedUnlockAccount = "vault.unlockKey"

    @discardableResult
    static func storeRememberedUnlockKey(
        keyBox: SecureKeyBox,
        salt: Data,
        iterations: Int,
        configURL: URL = AppConfig.configURL
    ) -> Bool {
        guard let keyB64 = keyBox.base64EncodedString() else { return false }
        let rec = RememberedUnlockRecord(
            salt: salt.base64EncodedString(),
            iterations: iterations,
            keyBase64: keyB64
        )
        guard var data = try? JSONEncoder().encode(rec) else {
            return false
        }
        defer { wipeDataBuffer(&data) }
        guard let json = String(data: data, encoding: .utf8) else {
            return false
        }
        return KeychainHelper.backend.store(
            json,
            service: KeychainHelper.service(for: configURL),
            account: rememberedUnlockAccount
        )
    }

    enum RememberedKeyLoadResult: Equatable {
        case found(RememberedUnlockRecord)
        case notFound
        case error(OSStatus)
    }

    static func loadRememberedUnlockRecordResult(configURL: URL = AppConfig.configURL) -> RememberedKeyLoadResult {
        let res = KeychainHelper.backend.load(
            service: KeychainHelper.service(for: configURL),
            account: rememberedUnlockAccount
        )
        switch res {
        case .notFound:
            return .notFound
        case .error(let status):
            return .error(status)
        case .found(let json):
            guard var data = json.data(using: .utf8) else { return .notFound }
            defer { wipeDataBuffer(&data) }
            guard let rec = try? JSONDecoder().decode(RememberedUnlockRecord.self, from: data),
                  var keyData = Data(base64Encoded: rec.keyBase64) else {
                return .notFound
            }
            defer { wipeDataBuffer(&keyData) }
            guard keyData.count == EncryptedConfigEnvelope.keyLength,
                  let saltData = Data(base64Encoded: rec.salt),
                  saltData.count == EncryptedConfigEnvelope.saltLength,
                  (EncryptedConfigEnvelope.minIterations...EncryptedConfigEnvelope.maxIterations).contains(rec.iterations) else {
                return .notFound
            }
            return .found(rec)
        }
    }

    static func loadRememberedUnlockRecord(configURL: URL = AppConfig.configURL) -> RememberedUnlockRecord? {
        if case .found(let rec) = loadRememberedUnlockRecordResult(configURL: configURL) {
            return rec
        }
        return nil
    }

    @discardableResult
    static func clearRememberedUnlockKey(configURL: URL = AppConfig.configURL) -> Bool {
        KeychainHelper.backend.delete(
            service: KeychainHelper.service(for: configURL),
            account: rememberedUnlockAccount
        )
    }

    /// Evaluates Touch ID / Apple Watch / macOS user authentication BEFORE retrieving
    /// the remembered unlock key from Keychain. Distinguishes user cancellation from errors.
    static func authenticateOwner(reason: String) async -> BiometricAuthOutcome {
        let context = LAContext()
        context.localizedCancelTitle = "改用主密码"
        var authErr: NSError?
        let policy: LAPolicy
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometricsOrWatch, error: &authErr) {
            policy = .deviceOwnerAuthenticationWithBiometricsOrWatch
        } else if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &authErr) {
            policy = .deviceOwnerAuthentication
        } else {
            return .failed(authErr?.localizedDescription ?? "当前 Mac 无法使用生物识别或系统认证")
        }
        return await withCheckedContinuation { continuation in
            context.evaluatePolicy(policy, localizedReason: reason) { success, error in
                if success {
                    continuation.resume(returning: .authenticated)
                } else if let laErr = error as? LAError,
                          laErr.code == .userCancel || laErr.code == .appCancel || laErr.code == .systemCancel || laErr.code == .userFallback {
                    continuation.resume(returning: .cancelled)
                } else {
                    continuation.resume(returning: .failed(error?.localizedDescription ?? "身份验证失败"))
                }
            }
        }
    }

    static func queryBiometryPresentation() -> (displayName: String, systemImage: String) {
        let context = LAContext()
        var err: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometricsOrWatch, error: &err) {
            switch context.biometryType {
            case .touchID: return ("触控 ID", "touchid")
            case .faceID: return ("面容 ID", "faceid")
            default: return ("Apple Watch / 生物识别", "touchid")
            }
        }
        return ("系统密码", "key.fill")
    }
}

// MARK: - In-memory unlocked session

/// Thread-safe holder for the active symmetric config key while the vault is unlocked.
/// Calling `lock()` wipes key bytes in-place via `SecureKeyBox.wipe()` and drops the session.
final class ConfigVaultSession: @unchecked Sendable {
    static let shared = ConfigVaultSession()

    private let lockObj = NSLock()
    private var keyBox: SecureKeyBox?
    private var salt: Data = Data()
    private var iterations: Int = EncryptedConfigEnvelope.defaultIterations
    private var currentRevision: Int = 0
    private var activeCanonicalPath: String?

    private static let standardProductionKey = ":standard-production:"

    /// Canonicalizes paths via `AppConfig.canonicalFilePath(for:)` (resolving directory symlinks
    /// identically before/after creation and across `rename()` on leaf symlinks) and maps BOTH
    /// standard `~/.config/cryptosweep/config.json` and legacy `~/Library/Application Support/CryptoSweep/config.json`
    /// to a constant production sentinel (matching `KeychainHelper.service(for:)`).
    static func canonicalKey(for configURL: URL) -> String {
        let stdProd = AppConfig.canonicalFilePath(for: AppConfig.standardHomeConfigURL)
        let legacyProd = AppConfig.canonicalFilePath(
            for: AppConfig.legacyAppSupportDirectory.appendingPathComponent("config.json")
        )
        let target = AppConfig.canonicalFilePath(for: configURL)
        if target == stdProd || target == legacyProd {
            return standardProductionKey
        }
        return target
    }

    var isUnlocked: Bool {
        isUnlocked(for: AppConfig.configURL)
    }

    func isUnlocked(for configURL: URL) -> Bool {
        lockObj.lock()
        defer { lockObj.unlock() }
        guard let box = keyBox, !box.isWiped else { return false }
        if let activeCanonicalPath {
            return activeCanonicalPath == Self.canonicalKey(for: configURL)
        }
        return true
    }

    var revision: Int {
        lockObj.lock()
        defer { lockObj.unlock() }
        return currentRevision
    }

    var activeSaltBase64: String? {
        lockObj.lock()
        defer { lockObj.unlock() }
        guard let box = keyBox, !box.isWiped else { return nil }
        return salt.base64EncodedString()
    }

    var activeIterations: Int? {
        lockObj.lock()
        defer { lockObj.unlock() }
        guard let box = keyBox, !box.isWiped else { return nil }
        return iterations
    }

    /// Returns true if `envelope`'s KDF parameters (`salt` or `iterations`) differ from the active
    /// unlocked session — distinguishing genuine password rotation on another Mac from same-salt corruption/tampering.
    func isSaltOrIterationsMismatch(for envelope: EncryptedConfigEnvelope) -> Bool {
        lockObj.lock()
        defer { lockObj.unlock() }
        guard let box = keyBox, !box.isWiped else { return false }
        return envelope.salt != salt.base64EncodedString() || envelope.iterations != iterations
    }

    func activate(keyBox: SecureKeyBox, salt: Data, iterations: Int, revision: Int, configURL: URL = AppConfig.configURL) {
        guard let ownedCopy = keyBox.clone() else { return }
        lockObj.lock()
        defer { lockObj.unlock() }
        self.keyBox?.wipe()
        self.keyBox = ownedCopy
        self.salt = salt
        self.iterations = iterations
        self.currentRevision = max(0, revision)
        self.activeCanonicalPath = Self.canonicalKey(for: configURL)
    }

    func updateRevision(_ revision: Int) {
        lockObj.lock()
        defer { lockObj.unlock() }
        let clamped = min(max(0, revision), EncryptedConfigEnvelope.maxRevision)
        self.currentRevision = max(self.currentRevision, clamped)
    }

    func lock() {
        lockObj.lock()
        defer { lockObj.unlock() }
        self.keyBox?.wipe()
        self.keyBox = nil
        salt = Data()
        iterations = EncryptedConfigEnvelope.defaultIterations
        currentRevision = 0
        activeCanonicalPath = nil
    }

    /// Returns a privately cloned key box for storing into Keychain (caller MUST `wipe()` it).
    func exportKeyForKeychain() -> (keyBox: SecureKeyBox, salt: Data, iterations: Int)? {
        lockObj.lock()
        defer { lockObj.unlock() }
        guard let copy = keyBox?.clone() else { return nil }
        return (copy, salt, iterations)
    }

    /// Seals `plaintext` with the active session key using a fresh 12-byte random nonce WITHOUT
    /// advancing `currentRevision` yet. Callers MUST call `updateRevision(envelope.revision)` ONLY
    /// after the encrypted bytes are durably written to disk so write failures/rollbacks never poison `currentRevision`.
    func seal(plaintext: Data, deviceID: String, nextRevisionOverride: Int? = nil) throws -> (envelope: EncryptedConfigEnvelope, encoded: Data) {
        lockObj.lock()
        guard let boxCopy = self.keyBox?.clone() else {
            lockObj.unlock()
            throw ConfigCryptoError.vaultLocked
        }
        let saltCopy = self.salt
        let iterCopy = self.iterations
        let nextRev: Int
        if let override = nextRevisionOverride {
            guard (1...EncryptedConfigEnvelope.maxRevision).contains(override) else {
                lockObj.unlock()
                throw ConfigCryptoError.encryptionFailed("配置修订号超出允许范围")
            }
            nextRev = override
        } else {
            guard self.currentRevision < EncryptedConfigEnvelope.maxRevision else {
                lockObj.unlock()
                throw ConfigCryptoError.encryptionFailed("配置修订号已达上限，请关闭并重新启用加密以重置修订号")
            }
            nextRev = self.currentRevision + 1
        }
        lockObj.unlock()

        defer { boxCopy.wipe() }
        return try ConfigCrypto.encrypt(
            plaintext: plaintext,
            keyBox: boxCopy,
            salt: saltCopy,
            iterations: iterCopy,
            revision: nextRev,
            deviceID: deviceID
        )
    }

    /// Convenience wrapper sealing and committing revision in one step.
    func encrypt(plaintext: Data, deviceID: String, nextRevisionOverride: Int? = nil) throws -> (envelope: EncryptedConfigEnvelope, encoded: Data) {
        let res = try seal(plaintext: plaintext, deviceID: deviceID, nextRevisionOverride: nextRevisionOverride)
        updateRevision(res.envelope.revision)
        return res
    }

    /// Decrypts `envelope` using the active session key; throws if salt/iterations differ or auth fails.
    func decrypt(envelope: EncryptedConfigEnvelope) throws -> Data {
        lockObj.lock()
        guard let boxCopy = self.keyBox?.clone() else {
            lockObj.unlock()
            throw ConfigCryptoError.vaultLocked
        }
        let saltCopy = self.salt
        let iterCopy = self.iterations
        lockObj.unlock()

        defer { boxCopy.wipe() }
        guard envelope.salt == saltCopy.base64EncodedString(),
              envelope.iterations == iterCopy else {
            throw ConfigCryptoError.invalidPasswordOrTampered
        }
        return try ConfigCrypto.decrypt(envelope: envelope, keyBox: boxCopy)
    }
}

// MARK: - Local non-sensitive storage bootstrap metadata (storage.json)

/// Lightweight, non-sensitive local pointer persisted beside `config.json` (`storage.json`, 0600).
/// Never stores private keys, wallet addresses, or passwords.
struct StorageConfig: Codable, Equatable {
    var deviceID: String = UUID().uuidString
    var encryptionEnabled: Bool = false
    var rememberUnlockInKeychain: Bool = false
    /// Non-sensitive KDF metadata mirroring the remembered Keychain record so the locked UI can
    /// check availability without reading secret key bytes from Keychain on every render/keystroke.
    var rememberedSalt: String = ""
    var rememberedIterations: Int = 0
    var autoLockMinutes: Int = 0 // 0 = off; otherwise 5 / 15 / 30 / 60
    var iCloudSyncEnabled: Bool = false
    var customICloudDirectoryPath: String = ""
    var lastSyncedRevision: Int = 0
    var lastSyncedAt: String = ""
    var lastSyncedEnvelopeHash: String = ""
    /// Set to true when pulling an encrypted config authored by another Mac with autoSweepMaster=true,
    /// pausing automatic sweeping locally until the user explicitly confirms this Mac should run it.
    var localAutoSweepGuardActive: Bool = false

    private enum CodingKeys: String, CodingKey {
        case deviceID, encryptionEnabled, rememberUnlockInKeychain
        case rememberedSalt, rememberedIterations, autoLockMinutes
        case iCloudSyncEnabled, customICloudDirectoryPath
        case lastSyncedRevision, lastSyncedAt, lastSyncedEnvelopeHash
        case localAutoSweepGuardActive
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = ConfigCrypto.sanitizeDeviceID(try c.orDefault(String.self, .deviceID, UUID().uuidString))
        encryptionEnabled = try c.orDefault(Bool.self, .encryptionEnabled, false)
        rememberUnlockInKeychain = try c.orDefault(Bool.self, .rememberUnlockInKeychain, false)
        rememberedSalt = try c.orDefault(String.self, .rememberedSalt, "")
        rememberedIterations = max(0, try c.orDefault(Int.self, .rememberedIterations, 0))
        autoLockMinutes = max(0, try c.orDefault(Int.self, .autoLockMinutes, 0))
        iCloudSyncEnabled = try c.orDefault(Bool.self, .iCloudSyncEnabled, false)
        customICloudDirectoryPath = try c.orDefault(String.self, .customICloudDirectoryPath, "")
        lastSyncedRevision = max(0, try c.orDefault(Int.self, .lastSyncedRevision, 0))
        lastSyncedAt = try c.orDefault(String.self, .lastSyncedAt, "")
        lastSyncedEnvelopeHash = try c.orDefault(String.self, .lastSyncedEnvelopeHash, "")
        localAutoSweepGuardActive = try c.orDefault(Bool.self, .localAutoSweepGuardActive, false)
    }

    static func fileURL(for configURL: URL = AppConfig.configURL) -> URL {
        configURL.deletingLastPathComponent().appendingPathComponent("storage.json")
    }

    /// Mirrors `AppConfig.effectiveReadURL`: falls back to legacy `~/Library/Application Support/CryptoSweep/storage.json`
    /// ONLY when `configURL` allows legacy fallback, NEITHER primary `storage.json` NOR primary `config.json` exists yet,
    /// AND legacy `config.json` ALSO exists (strictly pairing `config.json` + `storage.json` from the same directory so an
    /// orphaned legacy `storage.json` can never lock out a fresh CLI/GUI config).
    static func effectiveReadURL(for configURL: URL = AppConfig.configURL) -> URL {
        let primary = fileURL(for: configURL)
        if AppConfig.pathExistsOrInaccessible(primary.path) { return primary }
        if !AppConfig.pathExistsOrInaccessible(configURL.path), AppConfig.allowsLegacyFallback(for: configURL) {
            let legacyConfig = AppConfig.legacyAppSupportDirectory.appendingPathComponent("config.json")
            let legacyStorage = AppConfig.legacyAppSupportDirectory.appendingPathComponent("storage.json")
            if AppConfig.pathExistsOrInaccessible(legacyConfig.path)
                && AppConfig.pathExistsOrInaccessible(legacyStorage.path) {
                return legacyStorage
            }
        }
        return primary
    }

    enum LoadOutcome {
        case loaded(StorageConfig)
        case notFound
        case failed(Error)
    }

    /// Strict read-only load distinguishing absent `storage.json` from corrupt/unreadable metadata.
    static func loadStrict(for configURL: URL = AppConfig.configURL, allowLegacyFallback: Bool = true) -> LoadOutcome {
        let url = allowLegacyFallback ? effectiveReadURL(for: configURL) : fileURL(for: configURL)
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(StorageConfig.self, from: data)
            return .loaded(decoded)
        } catch {
            if AppConfig.isFileNotFoundError(error) {
                var st = stat()
                if lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK {
                    return .failed(NSError(
                        domain: NSPOSIXErrorDomain,
                        code: Int(ELOOP),
                        userInfo: [NSLocalizedDescriptionKey: "storage.json 是无效或未挂载的符号链接: \(url.path)"]
                    ))
                }
                return .notFound
            }
            return .failed(error)
        }
    }

    /// Strictly read-only load: returns default metadata without creating `storage.json` when absent.
    static func load(for configURL: URL = AppConfig.configURL) -> StorageConfig {
        switch loadStrict(for: configURL) {
        case .loaded(let decoded): return decoded
        case .notFound, .failed: return StorageConfig()
        }
    }

    static func existsOnDisk(for configURL: URL = AppConfig.configURL) -> Bool {
        AppConfig.pathExistsOrInaccessible(effectiveReadURL(for: configURL).path)
    }

    func save(for configURL: URL = AppConfig.configURL) throws {
        var copy = self
        copy.deviceID = ConfigCrypto.sanitizeDeviceID(copy.deviceID)
        copy.autoLockMinutes = max(0, copy.autoLockMinutes)
        if !copy.encryptionEnabled {
            copy.iCloudSyncEnabled = false
            copy.rememberUnlockInKeychain = false
            copy.rememberedSalt = ""
            copy.rememberedIterations = 0
            copy.autoLockMinutes = 0
            copy.localAutoSweepGuardActive = false
        } else if !copy.rememberUnlockInKeychain {
            copy.rememberedSalt = ""
            copy.rememberedIterations = 0
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(copy)
        try SecureFile.writeAtomic(data, to: Self.fileURL(for: configURL))
    }
}
