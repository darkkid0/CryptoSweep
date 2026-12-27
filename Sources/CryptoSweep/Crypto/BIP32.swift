import Foundation

/// BIP-32 hierarchical deterministic keys: master key from seed, child
/// derivation (private and public), xprv/xpub serialization and parsing.
struct ExtendedKey: Equatable {
    let depth: UInt8
    let parentFingerprint: UInt32
    let childNumber: UInt32
    let chainCode: [UInt8] // 32 bytes
    let privateKey: U256?  // nil for public-only keys
    let publicKey: Secp256k1.PublicKey
    let isTestnetVersion: Bool

    init(
        depth: UInt8,
        parentFingerprint: UInt32,
        childNumber: UInt32,
        chainCode: [UInt8],
        privateKey: U256?,
        publicKey: Secp256k1.PublicKey,
        isTestnetVersion: Bool = false
    ) {
        self.depth = depth
        self.parentFingerprint = parentFingerprint
        self.childNumber = childNumber
        self.chainCode = chainCode
        self.privateKey = privateKey
        self.publicKey = publicKey
        self.isTestnetVersion = isTestnetVersion
    }

    // MARK: - Creation

    static func master(fromSeed seed: [UInt8]) -> ExtendedKey? {
        guard seed.count >= 16 && seed.count <= 64 else { return nil }
        let i = Hashing.hmacSHA512(key: Array("Bitcoin seed".utf8), data: seed)
        guard let il = U256(bytes32BE: Array(i.prefix(32))) else { return nil }
        guard Secp256k1.isValidPrivateKey(il) else { return nil }
        let chainCode = Array(i.suffix(32))
        guard let pub = Secp256k1.publicKey(fromPrivate: il) else { return nil }
        return ExtendedKey(depth: 0, parentFingerprint: 0, childNumber: 0,
                           chainCode: chainCode, privateKey: il, publicKey: pub)
    }

    /// First 4 bytes of HASH160(compressed public key).
    var fingerprint: UInt32 {
        let h = Hashing.hash160(publicKey.compressed())
        var fp: UInt32 = 0
        for i in 0..<4 { fp = (fp << 8) | UInt32(h[i]) }
        return fp
    }

    // MARK: - Derivation

    func derive(childIndex: UInt32) -> ExtendedKey? {
        let hardened = childIndex >= 0x80000000
        var data = [UInt8]()
        if hardened {
            guard let priv = privateKey else { return nil } // hardened needs the private key
            data.append(0x00)
            data += priv.bytes32
        } else {
            data += publicKey.compressed()
        }
        data.append(UInt8(truncatingIfNeeded: childIndex >> 24))
        data.append(UInt8(truncatingIfNeeded: childIndex >> 16))
        data.append(UInt8(truncatingIfNeeded: childIndex >> 8))
        data.append(UInt8(truncatingIfNeeded: childIndex))

        let i = Hashing.hmacSHA512(key: chainCode, data: data)
        guard depth < UInt8.max else { return nil }
        guard let il = U256(bytes32BE: Array(i.prefix(32))), il < Secp256k1.n else { return nil }
        let childChainCode = Array(i.suffix(32))

        if let priv = privateKey {
            // k_child = (IL + k_par) mod n; fail when result is zero.
            let (sum, carry) = priv.addingWithCarry(il)
            let kChild: U256
            if carry || !(sum < Secp256k1.n) {
                kChild = sum.subtracting(Secp256k1.n)
                if kChild.isZero { return nil }
            } else {
                kChild = sum
            }
            guard let pub = Secp256k1.publicKey(fromPrivate: kChild) else { return nil }
            return ExtendedKey(depth: depth &+ 1, parentFingerprint: fingerprint, childNumber: childIndex,
                               chainCode: childChainCode, privateKey: kChild, publicKey: pub,
                               isTestnetVersion: isTestnetVersion)
        } else {
            // Public-only: k_child·G = IL·G + k_par·G
            let sum = Secp256k1.addJ(
                Secp256k1.multiply(il),
                Secp256k1.JPoint(x: publicKey.x, y: publicKey.y, z: .one)
            )
            guard let (nx, ny) = Secp256k1.toAffine(sum) else { return nil }
            return ExtendedKey(depth: depth &+ 1, parentFingerprint: fingerprint, childNumber: childIndex,
                               chainCode: childChainCode, privateKey: nil,
                               publicKey: Secp256k1.PublicKey(x: nx, y: ny),
                               isTestnetVersion: isTestnetVersion)
        }
    }

    /// Derive along a BIP-32 path such as "m/84'/0'/0'/0/0" (h/'/H all mark hardened).
    func derive(path: String) -> ExtendedKey? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var current = self
        var components = trimmed.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if components.first == "m" || components.first == "M" {
            guard self.depth == 0 else { return nil }
            components.removeFirst()
        }
        for component in components {
            var hardened = false
            var indexString = component
            if indexString.hasSuffix("'") || indexString.hasSuffix("h") || indexString.hasSuffix("H") {
                hardened = true
                indexString = String(indexString.dropLast())
            }
            guard !indexString.isEmpty,
                  indexString.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let index = UInt32(indexString),
                  index < 0x80000000 else { return nil }
            let childIndex = hardened ? index &+ 0x80000000 : index
            guard let next = current.derive(childIndex: childIndex) else { return nil }
            current = next
        }
        return current
    }

    // MARK: - Serialization

    /// Mainnet: xprv = 0x0488ADE4, xpub = 0x0488B21E; Testnet: tprv = 0x04358394, tpub = 0x043587CF.
    func serialized(isPrivate: Bool) -> String? {
        var payload = [UInt8]()
        if isPrivate {
            guard let priv = privateKey else { return nil }
            payload += isTestnetVersion ? [0x04, 0x35, 0x83, 0x94] : [0x04, 0x88, 0xAD, 0xE4]
            payload.append(depth)
            payload += fingerprintBytes(parentFingerprint)
            payload += fingerprintBytes(childNumber)
            payload += chainCode
            payload.append(0x00)
            payload += priv.bytes32
        } else {
            payload += isTestnetVersion ? [0x04, 0x35, 0x87, 0xCF] : [0x04, 0x88, 0xB2, 0x1E]
            payload.append(depth)
            payload += fingerprintBytes(parentFingerprint)
            payload += fingerprintBytes(childNumber)
            payload += chainCode
            payload += publicKey.compressed()
        }
        return Base58.encodeCheck(payload: payload)
    }

    private func fingerprintBytes(_ value: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: value >> 24),
         UInt8(truncatingIfNeeded: value >> 16),
         UInt8(truncatingIfNeeded: value >> 8),
         UInt8(truncatingIfNeeded: value)]
    }

    /// Parse an xprv/xpub (or tprv/tpub) string. Rejects malformed keys per
    /// BIP-32 test vector 5.
    static func parse(_ string: String) -> ExtendedKey? {
        guard let payload = Base58.decodeCheck(string), payload.count == 78 else { return nil }
        let version = Array(payload.prefix(4))
        let depth = payload[4]
        var parentFingerprint: UInt32 = 0
        for i in 5..<9 { parentFingerprint = (parentFingerprint << 8) | UInt32(payload[i]) }
        var childNumber: UInt32 = 0
        for i in 9..<13 { childNumber = (childNumber << 8) | UInt32(payload[i]) }
        let chainCode = Array(payload[13..<45])
        let keyData = Array(payload[45..<78])

        let isPrivate = version == [0x04, 0x88, 0xAD, 0xE4] || version == [0x04, 0x35, 0x83, 0x94]
        let isPublic = version == [0x04, 0x88, 0xB2, 0x1E] || version == [0x04, 0x35, 0x87, 0xCF]
        let isTestnet = version == [0x04, 0x35, 0x83, 0x94] || version == [0x04, 0x35, 0x87, 0xCF]
        guard isPrivate || isPublic else { return nil }
        // Depth 0 must have zero parent fingerprint and zero child index (BIP-32 vector 5).
        if depth == 0 && (parentFingerprint != 0 || childNumber != 0) { return nil }

        if isPrivate {
            guard keyData.count == 33, keyData[0] == 0x00 else { return nil }
            guard let priv = U256(bytes32BE: Array(keyData[1..<33])) else { return nil }
            guard Secp256k1.isValidPrivateKey(priv) else { return nil }
            guard let pub = Secp256k1.publicKey(fromPrivate: priv) else { return nil }
            return ExtendedKey(depth: depth, parentFingerprint: parentFingerprint, childNumber: childNumber,
                               chainCode: chainCode, privateKey: priv, publicKey: pub,
                               isTestnetVersion: isTestnet)
        } else {
            guard let pub = Secp256k1.decompressPublicKey(keyData) else { return nil }
            return ExtendedKey(depth: depth, parentFingerprint: parentFingerprint, childNumber: childNumber,
                               chainCode: chainCode, privateKey: nil, publicKey: pub,
                               isTestnetVersion: isTestnet)
        }
    }
}