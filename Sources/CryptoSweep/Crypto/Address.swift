import Foundation

/// Bitcoin address types supported for monitoring and sweeping.
enum BTCAddressType: String, Codable, CaseIterable {
    case p2pkh       // legacy (BIP44, m/44')
    case p2wpkh      // native segwit (BIP84, m/84')
    case p2shP2wpkh  // wrapped segwit (BIP49, m/49')

    /// Infer the address type strictly from the BIP-43 purpose segment (first component after `m/`).
    /// Prevents account/index segments like `m/84'/0'/44'/0/0` from being misclassified as P2PKH.
    static func fromDerivationPath(_ path: String) -> BTCAddressType? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let parts = trimmed.split(separator: "/").map(String.init)
        guard !parts.isEmpty else { return nil }
        let purposeIndex = (parts[0] == "m") ? 1 : 0
        guard purposeIndex < parts.count else { return nil }
        switch parts[purposeIndex] {
        case "44'", "44h": return .p2pkh
        case "49'", "49h": return .p2shP2wpkh
        case "84'", "84h": return .p2wpkh
        default: return nil
        }
    }
}

/// Bitcoin address / WIF encoding and parsing.
enum BTCAddress {
    /// Encode a 20-byte hash160 into an address of the given type.
    static func encode(hash160: [UInt8], type: BTCAddressType, testnet: Bool = false) -> String? {
        guard hash160.count == 20 else { return nil }
        switch type {
        case .p2pkh:
            return Base58.encodeCheck(payload: [testnet ? 0x6f : 0x00] + hash160)
        case .p2wpkh:
            return Bech32.encodeSegwitAddress(hrp: testnet ? "tb" : "bc", witnessVersion: 0, program: hash160)
        case .p2shP2wpkh:
            let redeemScript = [UInt8](repeating: 0x00, count: 1) + [UInt8](repeating: 0x14, count: 1) + hash160
            let scriptHash = Hashing.hash160(redeemScript)
            return Base58.encodeCheck(payload: [testnet ? 0xc4 : 0x05] + scriptHash)
        }
    }

    /// The redeem script for a P2SH-P2WPKH address derived from `hash160`.
    static func redeemScript(forHash160 hash160: [UInt8]) -> [UInt8] {
        [0x00, 0x14] + hash160
    }

    /// Parsed spendable address: type plus the 20-byte hash160 / scriptHash and exact canonical address.
    /// NOTE: For `.p2shP2wpkh`, `hash160` holds the 20-byte scriptHash (NOT pubkey hash), so
    /// `canonicalAddress` MUST be stored directly without re-running `BTCAddress.encode(...)`!
    struct Parsed: Equatable {
        let type: BTCAddressType
        let hash160: [UInt8]
        let isTestnet: Bool
        let canonicalAddress: String
    }

    /// Any valid Bitcoin recipient output address (includes P2PKH, P2SH, P2WPKH, P2WSH, and Taproot P2TR).
    struct Recipient: Equatable {
        enum Kind: Equatable {
            case p2pkh([UInt8])  // 20-byte pubkey hash
            case p2sh([UInt8])   // 20-byte script hash
            case p2wpkh([UInt8]) // v0, 20-byte witness program
            case p2wsh([UInt8])  // v0, 32-byte witness program
            case p2tr([UInt8])   // v1, 32-byte Taproot x-only pubkey
        }

        let kind: Kind
        let isTestnet: Bool
        let canonicalAddress: String

        var scriptPubKey: [UInt8] {
            switch kind {
            case .p2pkh(let h): return BitcoinScript.p2pkh(hash160: h)
            case .p2sh(let h): return BitcoinScript.p2sh(scriptHash: h)
            case .p2wpkh(let h): return BitcoinScript.p2wpkh(hash160: h)
            case .p2wsh(let h): return BitcoinScript.p2wsh(scriptHash32: h)
            case .p2tr(let k): return BitcoinScript.p2tr(outputKey32: k)
            }
        }

        /// Output serialized weight contribution in vBytes.
        var outputSizeVBytes: Int {
            switch kind {
            case .p2pkh: return 34
            case .p2sh: return 32
            case .p2wpkh: return 31
            case .p2wsh, .p2tr: return 43
            }
        }
    }

    /// Parse any valid Bitcoin recipient/lookup address (P2PKH, P2SH, P2WPKH, P2WSH, Taproot P2TR).
    /// Supports both lowercase and all-uppercase Bech32/Bech32m per BIP-173/350.
    static func parseRecipient(_ address: String, testnet: Bool? = nil) -> Recipient? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let segwit = Bech32.decodeSegwitAddress(trimmed) {
            let isTest: Bool
            if segwit.hrp == "bc" {
                isTest = false
            } else if segwit.hrp == "tb" {
                isTest = true
            } else {
                return nil
            }
            if let testnet, testnet != isTest { return nil }
            let canonical = trimmed.lowercased()
            if segwit.witnessVersion == 0 && segwit.program.count == 20 {
                return Recipient(kind: .p2wpkh(segwit.program), isTestnet: isTest, canonicalAddress: canonical)
            }
            if segwit.witnessVersion == 0 && segwit.program.count == 32 {
                return Recipient(kind: .p2wsh(segwit.program), isTestnet: isTest, canonicalAddress: canonical)
            }
            if segwit.witnessVersion == 1 && segwit.program.count == 32 {
                return Recipient(kind: .p2tr(segwit.program), isTestnet: isTest, canonicalAddress: canonical)
            }
            return nil
        }
        if let payload = Base58.decodeCheck(trimmed), payload.count == 21 {
            let body = Array(payload[1...])
            switch payload[0] {
            case 0x00:
                guard testnet != true else { return nil }
                return Recipient(kind: .p2pkh(body), isTestnet: false, canonicalAddress: trimmed)
            case 0x6f:
                guard testnet != false else { return nil }
                return Recipient(kind: .p2pkh(body), isTestnet: true, canonicalAddress: trimmed)
            case 0x05:
                guard testnet != true else { return nil }
                return Recipient(kind: .p2sh(body), isTestnet: false, canonicalAddress: trimmed)
            case 0xc4:
                guard testnet != false else { return nil }
                return Recipient(kind: .p2sh(body), isTestnet: true, canonicalAddress: trimmed)
            default:
                return nil
            }
        }
        return nil
    }

    /// Parse a bech32 or base58check spendable Bitcoin address (P2PKH / P2SH-P2WPKH / P2WPKH).
    /// When `testnet` is provided, enforces matching network prefix (`bc` / `0x00` / `0x05` vs `tb` / `0x6f` / `0xc4`).
    static func parse(_ address: String, testnet: Bool? = nil) -> Parsed? {
        guard let recipient = parseRecipient(address, testnet: testnet) else { return nil }
        switch recipient.kind {
        case .p2pkh(let h):
            return Parsed(type: .p2pkh, hash160: h, isTestnet: recipient.isTestnet, canonicalAddress: recipient.canonicalAddress)
        case .p2sh(let h):
            return Parsed(type: .p2shP2wpkh, hash160: h, isTestnet: recipient.isTestnet, canonicalAddress: recipient.canonicalAddress)
        case .p2wpkh(let h):
            return Parsed(type: .p2wpkh, hash160: h, isTestnet: recipient.isTestnet, canonicalAddress: recipient.canonicalAddress)
        case .p2wsh, .p2tr:
            return nil
        }
    }

    /// Hash160 of a public key for the given address type.
    static func hash160(forPublicKey pub: Secp256k1.PublicKey, type: BTCAddressType, compressed: Bool = true) -> [UInt8] {
        let bytes = (compressed || type != .p2pkh) ? pub.compressed() : pub.uncompressed()
        return Hashing.hash160(bytes)
    }

    // MARK: - WIF / raw private keys

    struct PrivateKeyInfo: Equatable {
        let key: U256
        let compressed: Bool
        /// Non-nil for WIF keys (`false` = mainnet `0x80`, `true` = testnet `0xef`); `nil` for raw 64-hex keys.
        let isTestnetWIF: Bool?
    }

    /// Parse a WIF-encoded private key (preserving compression flag & network prefix) or raw 32-byte hex (compressed).
    static func parsePrivateKeyInfo(_ text: String) -> PrivateKeyInfo? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // WIF
        if let payload = Base58.decodeCheck(trimmed) {
            let isCompressed = payload.count == 34 && payload[33] == 0x01
            let isUncompressed = payload.count == 33
            guard isCompressed || isUncompressed else { return nil }
            guard payload[0] == 0x80 || payload[0] == 0xef else { return nil }
            let keyBytes = Array(payload[1..<33])
            guard let d = U256(bytes32BE: keyBytes), Secp256k1.isValidPrivateKey(d) else { return nil }
            return PrivateKeyInfo(key: d, compressed: isCompressed, isTestnetWIF: payload[0] == 0xef)
        }
        // Raw hex
        if let bytes = Hex.decode(trimmed), bytes.count == 32,
           let d = U256(bytes32BE: bytes), Secp256k1.isValidPrivateKey(d) {
            return PrivateKeyInfo(key: d, compressed: true, isTestnetWIF: nil)
        }
        return nil
    }

    /// Parse a WIF-encoded private key or raw 32-byte hex key.
    static func parsePrivateKey(_ text: String) -> U256? {
        parsePrivateKeyInfo(text)?.key
    }

    /// Encode a private key as compressed WIF.
    static func encodeWIF(_ key: U256, testnet: Bool = false) -> String? {
        guard Secp256k1.isValidPrivateKey(key) else { return nil }
        let payload = [testnet ? 0xef : 0x80] + key.bytes32 + [0x01]
        return Base58.encodeCheck(payload: payload)
    }
}

/// Ethereum addresses with EIP-55 checksum casing.
enum ETHAddress {
    /// Derive the 20-byte address from a public key (keccak256 of x||y, last 20 bytes).
    static func fromPublicKey(_ pub: Secp256k1.PublicKey) -> [UInt8] {
        var full: [UInt8] = [0x04]
        full += pub.x.bytes32
        full += pub.y.bytes32
        let hash = Hashing.keccak256(Array(full[1...]))
        return Array(hash[12...])
    }

    static func fromPrivateKey(_ key: U256) -> [UInt8]? {
        guard let pub = Secp256k1.publicKey(fromPrivate: key) else { return nil }
        return fromPublicKey(pub)
    }

    /// EIP-55 checksummed "0x..." representation.
    static func toChecksumHex(_ address: [UInt8]) -> String {
        guard address.count == 20 else { return "" }
        let lower = Hex.encode(address)
        let hash = Hex.encode(Hashing.keccak256(Array(lower.utf8)))
        var out = "0x"
        out.reserveCapacity(42)
        for (i, c) in lower.enumerated() {
            if c >= "a" && c <= "f" {
                let hashNibble = Int(String(hash[hash.index(hash.startIndex, offsetBy: i)]), radix: 16)!
                out.append(hashNibble >= 8 ? Character(c.uppercased()) : c)
            } else {
                out.append(c)
            }
        }
        return out
    }

    /// Canonical EIP-55 checksummed "0x..." address string for any valid ETH address input.
    static func canonical(_ text: String) -> String? {
        guard let bytes = parse(text) else { return nil }
        return toChecksumHex(bytes)
    }

    /// Parse "0x..."/"..." address. Mixed-case input must have a valid EIP-55
    /// checksum; lowercase/uppercase-only input is accepted as-is.
    static func parse(_ text: String) -> [UInt8]? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("0x") || s.hasPrefix("0X") { s.removeFirst(2) }
        guard s.count == 40,
              s.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (65...70).contains($0.value) || (97...102).contains($0.value) }),
              let bytes = Hex.decode(s),
              bytes.count == 20 else { return nil }
        let hasUpper = s.contains(where: { $0 >= "A" && $0 <= "F" })
        let hasLower = s.contains(where: { $0 >= "a" && $0 <= "f" })
        if hasUpper && hasLower {
            // Verify checksum against the lowercase form.
            let recomputed = toChecksumHex(bytes)
            guard recomputed.lowercased() == "0x" + s.lowercased() else { return nil }
            // Also verify the casing matches exactly.
            guard recomputed == "0x" + s else { return nil }
        }
        return bytes
    }
}