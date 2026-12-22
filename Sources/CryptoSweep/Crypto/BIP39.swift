import Foundation
import Security

/// BIP-39 mnemonics: generation, validation (checksum) and seed derivation.
enum BIP39 {
    private static let lock = NSLock()
    private static var cachedWordlist: [String]?
    private static var wordIndex: [String: Int]?

    static func loadWordlist() -> [String]? {
        lock.lock()
        defer { lock.unlock() }
        if let cachedWordlist { return cachedWordlist }
        guard let url = Bundle.module.url(forResource: "bip39-english", withExtension: "txt") else { return nil }
        guard let content = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let words = content.split(whereSeparator: \.isNewline).map(String.init)
        guard words.count == 2048 else { return nil }
        cachedWordlist = words
        var index = [String: Int]()
        index.reserveCapacity(2048)
        for (i, w) in words.enumerated() { index[w] = i }
        wordIndex = index
        return words
    }

    private static func currentWordIndex() -> [String: Int]? {
        lock.lock()
        let existing = wordIndex
        lock.unlock()
        if let existing { return existing }
        _ = loadWordlist()
        lock.lock()
        defer { lock.unlock() }
        return wordIndex
    }

    /// Unicode NFKD, lowercase, collapse whitespace to single spaces (per BIP-39).
    static func normalize(_ mnemonic: String) -> String {
        mnemonic.decomposedStringWithCompatibilityMapping
            .lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
    }

    /// Full BIP-39 validation: word count, dictionary membership, checksum.
    static func validate(_ mnemonic: String) -> Bool {
        let normalized = normalize(mnemonic)
        let words = normalized.split(separator: " ").map(String.init)
        guard [12, 15, 18, 21, 24].contains(words.count) else { return false }
        guard let index = currentWordIndex() else { return false }
        guard words.allSatisfy({ index[$0] != nil }) else { return false }

        let totalBits = words.count * 11
        let checksumBits = totalBits / 33
        let entropyBits = totalBits - checksumBits
        guard entropyBits % 32 == 0 else { return false }

        var bits = [UInt8]()
        bits.reserveCapacity(totalBits)
        for word in words {
            let value = UInt32(index[word]!)
            for b in (0..<11).reversed() {
                bits.append(UInt8((value >> UInt32(b)) & 1))
            }
        }

        var entropy = [UInt8]()
        for i in 0..<(entropyBits / 8) {
            var v: UInt8 = 0
            for b in 0..<8 { v = (v << 1) | bits[i * 8 + b] }
            entropy.append(v)
        }

        let hash = Hashing.sha256(entropy)
        var expected: UInt32 = 0
        for i in 0..<checksumBits {
            expected = (expected << 1) | UInt32((hash[i / 8] >> UInt32(7 - i % 8)) & 1)
        }
        var actual: UInt32 = 0
        for i in 0..<checksumBits {
            actual = (actual << 1) | UInt32(bits[entropyBits + i])
        }
        return expected == actual
    }

    /// BIP-39 seed: PBKDF2-HMAC-SHA512(NFKD(mnemonic), "mnemonic" + NFKD(passphrase), 2048, 64).
    static func seed(mnemonic: String, passphrase: String = "", iterations: Int = 2048) -> [UInt8]? {
        let normalized = normalize(mnemonic)
        guard validate(normalized) else { return nil }
        let normPass = passphrase.decomposedStringWithCompatibilityMapping
        return Hashing.pbkdf2SHA512(
            password: Array(normalized.utf8),
            salt: Array(("mnemonic" + normPass).utf8),
            iterations: iterations,
            keyLength: 64
        )
    }

    // MARK: - Generation

    /// Entropy byte count for a given word count.
    static func entropyBytes(forWordCount wordCount: Int) -> Int? {
        switch wordCount {
        case 12: return 16
        case 15: return 20
        case 18: return 24
        case 21: return 28
        case 24: return 32
        default: return nil
        }
    }

    /// Cryptographically secure random entropy.
    static func generateEntropy(byteCount: Int) -> [UInt8]? {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let result = SecRandomCopyBytes(kSecRandomDefault, byteCount, &bytes)
        guard result == errSecSuccess else { return nil }
        return bytes
    }

    /// Encode entropy as a BIP-39 mnemonic (BIP-39 checksum included).
    static func mnemonic(fromEntropy entropy: [UInt8]) -> String? {
        guard let wordlist = loadWordlist(), wordlist.count == 2048 else { return nil }
        let entropyBits = entropy.count * 8
        guard [128, 160, 192, 224, 256].contains(entropyBits) else { return nil }
        let checksumBits = entropyBits / 32

        let hash = Hashing.sha256(entropy)
        var checksum = 0
        for i in 0..<checksumBits {
            checksum = (checksum << 1) | Int((hash[i / 8] >> UInt32(7 - i % 8)) & 1)
        }

        // Full bit sequence: entropy bits followed by checksum bits (MSB first).
        var bits = [UInt8]()
        bits.reserveCapacity(entropyBits + checksumBits)
        for byte in entropy {
            for b in (0..<8).reversed() {
                bits.append(UInt8((byte >> UInt32(b)) & 1))
            }
        }
        for i in stride(from: checksumBits - 1, through: 0, by: -1) {
            bits.append(UInt8((checksum >> i) & 1))
        }
        guard bits.count % 11 == 0 else { return nil }

        var words = [String]()
        var index = 0
        while index < bits.count {
            var value = 0
            for b in 0..<11 {
                value = (value << 1) | Int(bits[index + b])
            }
            guard value < 2048 else { return nil }
            words.append(wordlist[value])
            index += 11
        }
        return words.joined(separator: " ")
    }

    /// Generate a fresh mnemonic of the given word count (12/15/18/21/24).
    static func generate(wordCount: Int = 12) -> String? {
        guard let byteCount = entropyBytes(forWordCount: wordCount),
              let entropy = generateEntropy(byteCount: byteCount) else { return nil }
        return mnemonic(fromEntropy: entropy)
    }
}