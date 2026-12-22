import Foundation

/// Bitcoin address types supported for monitoring and sweeping.
enum BTCAddressType: String, Codable, CaseIterable {
    case p2pkh       // legacy (BIP44, m/44')
    case p2wpkh      // native segwit (BIP84, m/84')
    case p2shP2wpkh  // wrapped segwit (BIP49, m/49')

    /// Infer the address type from a BIP-44 derivation path purpose segment.
    static func fromDerivationPath(_ path: String) -> BTCAddressType? {
        let normalized = path.lowercased()
        if normalized.contains("/44'") || normalized.contains("/44h") { return .p2pkh }
        if normalized.contains("/49'") || normalized.contains("/49h") { return .p2shP2wpkh }
        if normalized.contains("/84'") || normalized.contains("/84h") { return .p2wpkh }
        return nil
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

    /// Parsed address: type plus the 20-byte hash160 / witness program.
    struct Parsed {
        let type: BTCAddressType
        let hash160: [UInt8]
    }

    /// Parse a bech32 or base58check Bitcoin address. When `testnet` is provided,
    /// enforces matching network prefix (`bc` / `0x00` / `0x05` vs `tb` / `0x6f` / `0xc4`).
    /// Base58 0x05/0xc4 (P2SH) addresses are assumed to be P2SH-P2WPKH (the common wrapped form);
    /// spending a plain-P2SH address with the derived redeem script simply fails safely at broadcast time.
    static func parse(_ address: String, testnet: Bool? = nil) -> Parsed? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let segwit = Bech32.decodeSegwitAddress(trimmed), segwit.witnessVersion == 0, segwit.program.count == 20 {
            if let testnet {
                guard segwit.hrp == (testnet ? "tb" : "bc") else { return nil }
            } else {
                guard segwit.hrp == "bc" || segwit.hrp == "tb" else { return nil }
            }
            return Parsed(type: .p2wpkh, hash160: segwit.program)
        }
        if let payload = Base58.decodeCheck(trimmed), payload.count == 21 {
            switch payload[0] {
            case 0x00:
                guard testnet != true else { return nil }
                return Parsed(type: .p2pkh, hash160: Array(payload[1...]))
            case 0x6f:
                guard testnet != false else { return nil }
                return Parsed(type: .p2pkh, hash160: Array(payload[1...]))
            case 0x05:
                guard testnet != true else { return nil }
                return Parsed(type: .p2shP2wpkh, hash160: Array(payload[1...]))
            case 0xc4:
                guard testnet != false else { return nil }
                return Parsed(type: .p2shP2wpkh, hash160: Array(payload[1...]))
            default:
                return nil
            }
        }
        return nil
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
    }

    /// Parse a WIF-encoded private key (preserving compression flag) or raw 32-byte hex (compressed).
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
            return PrivateKeyInfo(key: d, compressed: isCompressed)
        }
        // Raw hex
        if let bytes = Hex.decode(trimmed), bytes.count == 32,
           let d = U256(bytes32BE: bytes), Secp256k1.isValidPrivateKey(d) {
            return PrivateKeyInfo(key: d, compressed: true)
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

    /// Parse "0x..."/"..." address. Mixed-case input must have a valid EIP-55
    /// checksum; lowercase/uppercase-only input is accepted as-is.
    static func parse(_ text: String) -> [UInt8]? {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("0x") || s.hasPrefix("0X") { s.removeFirst(2) }
        guard s.count == 40, let bytes = Hex.decode(s) else { return nil }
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