import Foundation

/// secp256k1 elliptic curve: key validation, public key derivation,
/// RFC 6979 deterministic ECDSA signing, verification and public key recovery.
///
/// Field/scalar arithmetic lives in `U256`; points use Jacobian coordinates
/// internally (one field inversion per affine conversion).
enum Secp256k1 {
    // p = 2^256 - 2^32 - 977
    static let p = U256(hex: "fffffffffffffffffffffffffffffffffffffffffffffffffffffffefffffc2f")!
    // n = group order
    static let n = U256(hex: "fffffffffffffffffffffffffffffffebaaedce6af48a03bbfd25e8cd0364141")!
    // Generator G
    static let g: (U256, U256) = (
        U256(hex: "79be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798")!,
        U256(hex: "483ada7726a3c4655da4fbfc0e1108a8fd17b448a68554199c47d08ffb10d4b8")!
    )

    struct PublicKey: Equatable {
        let x: U256
        let y: U256

        func compressed() -> [UInt8] {
            var bytes = [UInt8(y.bit(at: 0) ? 0x03 : 0x02)]
            bytes += x.bytes32
            return bytes
        }

        func uncompressed() -> [UInt8] {
            var bytes: [UInt8] = [0x04]
            bytes += x.bytes32
            bytes += y.bytes32
            return bytes
        }
    }

    static func isValidPrivateKey(_ d: U256) -> Bool {
        d > .zero && d < n
    }

    // MARK: - Field arithmetic (mod p)

    private static func fAdd(_ a: U256, _ b: U256) -> U256 { a.addingMod(b, p) }
    private static func fSub(_ a: U256, _ b: U256) -> U256 { a.subtractingMod(b, p) }

    private static func fMul(_ a: U256, _ b: U256) -> U256 {
        // Operands are always reduced mod p here, so the product's high half is < p.
        guard let r = a.multipliedMod(b, p) else {
            preconditionFailure("field multiplication overflowed")
        }
        return r
    }

    private static func fInv(_ a: U256) -> U256? {
        a.invertedMod(p)
    }

    // MARK: - Jacobian points

    struct JPoint {
        var x: U256
        var y: U256
        var z: U256
        var isInfinity: Bool { z.isZero }
    }

    private static var infinity: JPoint { JPoint(x: .zero, y: .zero, z: .zero) }

    /// Jacobian doubling for a = 0 (dbl-2007-bl).
    static func doubleJ(_ p1: JPoint) -> JPoint {
        if p1.isInfinity { return p1 }
        let a = fMul(p1.x, p1.x)                          // A = X1²
        let b = fMul(p1.y, p1.y)                          // B = Y1²
        let c = fMul(b, b)                                // C = B²
        let xb = fAdd(p1.x, b)
        let d = fSub(fSub(fMul(xb, xb), a), c)            // D' = (X1+B)² − A − C
        let dTwo = fAdd(d, d)                             // D = 2·D'
        let e = fAdd(fAdd(a, a), a)                       // E = 3A
        let f = fMul(e, e)                                // F = E²
        let x3 = fSub(f, fAdd(dTwo, dTwo))                // X3 = F − 2D
        let c2 = fAdd(c, c)
        let c4 = fAdd(c2, c2)
        let c8 = fAdd(c4, c4)                             // 8C
        let y3 = fSub(fMul(e, fSub(dTwo, x3)), c8)        // Y3 = E(D−X3) − 8C
        let z3 = fAdd(fMul(p1.y, p1.z), fMul(p1.y, p1.z)) // Z3 = 2·Y1·Z1
        return JPoint(x: x3, y: y3, z: z3)
    }

    /// Jacobian addition (add-2007-bl). Handles P1 = ±P2 and infinity.
    static func addJ(_ p1: JPoint, _ p2: JPoint) -> JPoint {
        if p1.isInfinity { return p2 }
        if p2.isInfinity { return p1 }
        let z1z1 = fMul(p1.z, p1.z)
        let z2z2 = fMul(p2.z, p2.z)
        let u1 = fMul(p1.x, z2z2)
        let u2 = fMul(p2.x, z1z1)
        let s1 = fMul(p1.y, fMul(z2z2, p2.z))
        let s2 = fMul(p2.y, fMul(z1z1, p1.z))
        if u1 == u2 {
            if s1 == s2 { return doubleJ(p1) }
            return infinity // P1 = −P2
        }
        let h = fSub(u2, u1)
        let r = fSub(s2, s1)
        let hh = fMul(h, h)
        let hhh = fMul(hh, h)
        let u1hh = fMul(u1, hh)
        let x3 = fSub(fMul(r, r), fAdd(hhh, fAdd(u1hh, u1hh)))
        let y3 = fSub(fMul(r, fSub(u1hh, x3)), fMul(s1, hhh))
        let z3 = fMul(fMul(p1.z, p2.z), h)
        return JPoint(x: x3, y: y3, z: z3)
    }

    /// Double-and-add scalar multiplication, MSB first.
    static func multiply(_ scalar: U256, base: (U256, U256)? = nil) -> JPoint {
        let (bx, by) = base ?? g
        var result = infinity
        var started = false
        for i in stride(from: 255, through: 0, by: -1) {
            if scalar.bit(at: i) { started = true }
            if !started { continue }
            result = doubleJ(result)
            if scalar.bit(at: i) {
                result = addJ(result, JPoint(x: bx, y: by, z: .one))
            }
        }
        return result
    }

    static func toAffine(_ point: JPoint) -> (U256, U256)? {
        if point.isInfinity { return nil }
        guard let zInv = fInv(point.z) else { return nil }
        let zInv2 = fMul(zInv, zInv)
        let x = fMul(point.x, zInv2)
        let y = fMul(point.y, fMul(zInv2, zInv))
        return (x, y)
    }

    // MARK: - Keys

    static func publicKey(fromPrivate d: U256) -> PublicKey? {
        guard isValidPrivateKey(d) else { return nil }
        let product = multiply(d)
        guard let (x, y) = toAffine(product) else { return nil }
        return PublicKey(x: x, y: y)
    }

    // MARK: - RFC 6979 deterministic ECDSA (HMAC-SHA256)

    private static func rfc6979Nonce(privateKey: U256, hash32: [UInt8]) -> U256? {
        // RFC 6979 §3.2 with q = n (256 bits) and hash output = 256 bits,
        // so bits2octets/int2octets are identity operations.
        var v = [UInt8](repeating: 0x01, count: 32)
        var k = [UInt8](repeating: 0x00, count: 32)
        let xBytes = privateKey.bytes32

        var data = [UInt8](); data += v; data.append(0x00); data += xBytes; data += hash32
        k = Hashing.hmacSHA256(key: k, data: data)
        v = Hashing.hmacSHA256(key: k, data: v)
        data = [UInt8](); data += v; data.append(0x01); data += xBytes; data += hash32
        k = Hashing.hmacSHA256(key: k, data: data)
        v = Hashing.hmacSHA256(key: k, data: v)

        for _ in 0..<1000 {
            v = Hashing.hmacSHA256(key: k, data: v)
            if let candidate = U256(bytes32BE: v), candidate > .zero, candidate < n {
                return candidate
            }
            var update = [UInt8](); update += v; update.append(0x00)
            k = Hashing.hmacSHA256(key: k, data: update)
            v = Hashing.hmacSHA256(key: k, data: v)
        }
        return nil
    }

    /// Deterministic signature (low-S normalized). `recid` carries the recovery
    /// id (bit 0 = y parity of R, bit 1 = x(R) ≥ n, which never occurs here).
    static func sign(hash32: [UInt8], priv: U256) -> (r: U256, s: U256, recid: Int)? {
        guard hash32.count == 32, isValidPrivateKey(priv) else { return nil }
        guard let k = rfc6979Nonce(privateKey: priv, hash32: hash32) else { return nil }
        let bigR = multiply(k)
        guard let (rx, ry) = toAffine(bigR) else { return nil }
        guard let r = rx.reducedMod(n), !r.isZero else { return nil }
        guard let kInv = k.invertedMod(n) else { return nil }
        let z = U256(bytes32BE: hash32)!.reducedMod(n)!
        let rd = r.multipliedMod(priv, n)!
        let sRaw = kInv.multipliedMod(z.addingMod(rd, n), n)!

        var s = sRaw
        var recid = (ry.bit(at: 0) ? 1 : 0) | (rx >= n ? 2 : 0)
        let halfN = n.shiftedRight(1)
        if s > halfN {
            s = n.subtracting(s)
            recid ^= 1
        }
        return (r, s, recid)
    }

    static func verify(hash32: [UInt8], r: U256, s: U256, pub: PublicKey) -> Bool {
        guard hash32.count == 32 else { return false }
        guard r > .zero && r < n && s > .zero && s < n else { return false }
        guard let sInv = s.invertedMod(n) else { return false }
        let z = U256(bytes32BE: hash32)!.reducedMod(n)!
        guard let u1 = z.multipliedMod(sInv, n) else { return false }
        guard let u2 = r.multipliedMod(sInv, n) else { return false }
        let p1 = multiply(u1)
        let p2 = multiply(u2, base: (pub.x, pub.y))
        let sum = addJ(p1, p2)
        guard let (sx, _) = toAffine(sum) else { return false }
        guard let rx = sx.reducedMod(n) else { return false }
        return rx == r
    }

    /// Recovers the public key that produced (r, s, recid) over hash32.
    static func recoverPublicKey(hash32: [UInt8], r: U256, s: U256, recid: Int) -> PublicKey? {
        guard recid >= 0 && recid < 4, hash32.count == 32 else { return nil }
        guard r > .zero && r < n && s > .zero && s < n else { return nil }

        var x = r
        if recid & 2 != 0 {
            let (x2, carry) = x.addingWithCarry(n)
            if carry { return nil }
            x = x2
        }
        guard x < p else { return nil }

        // y² = x³ + 7 (p ≡ 3 mod 4 → square root via exponentiation)
        let y2 = fAdd(fMul(fMul(x, x), x), U256(7))
        guard var y = sqrtModP(y2) else { return nil }
        if y.bit(at: 0) != ((recid & 1) == 1) {
            y = fSub(p, y)
        }

        guard let rInv = r.invertedMod(n) else { return nil }
        let z = U256(bytes32BE: hash32)!.reducedMod(n)!
        let sR = multiply(s, base: (x, y))
        let zG = multiply(z)
        let negZG = JPoint(x: zG.x, y: fSub(p, zG.y), z: zG.z)
        let sum = addJ(sR, negZG)
        guard let sumAffine = toAffine(sum) else { return nil }
        let q = multiply(rInv, base: sumAffine)
        guard let (qx, qy) = toAffine(q) else { return nil }
        return PublicKey(x: qx, y: qy)
    }

    private static func sqrtModP(_ a: U256) -> U256? {
        let (p1, carry) = p.addingWithCarry(U256(1))
        precondition(!carry)
        let exp = p1.shiftedRight(2) // (p+1)/4, exact since p ≡ 3 (mod 4)
        guard let root = U256.powmod(a, exp, p) else { return nil }
        guard let check = root.multipliedMod(root, p) else { return nil }
        guard check == a.reducedMod(p) else { return nil }
        return root
    }

    /// Decompress a 33-byte compressed public key (0x02/0x03 prefix).
    static func decompressPublicKey(_ data: [UInt8]) -> PublicKey? {
        guard data.count == 33, data[0] == 0x02 || data[0] == 0x03 else { return nil }
        guard let x = U256(bytes32BE: Array(data[1..<33])), x < p else { return nil }
        let y2 = fAdd(fMul(fMul(x, x), x), U256(7))
        guard var y = sqrtModP(y2) else { return nil }
        let wantOdd = data[0] == 0x03
        if y.bit(at: 0) != wantOdd {
            y = fSub(p, y)
        }
        return PublicKey(x: x, y: y)
    }
}