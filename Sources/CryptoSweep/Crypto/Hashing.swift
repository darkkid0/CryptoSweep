import Foundation

/// Hash function primitives: SHA-256, SHA-512, HMAC, PBKDF2, RIPEMD-160,
/// Keccak-256 (original Ethereum padding) and Bitcoin's HASH160.
///
/// All implementations are single-shot over `[UInt8]` — inputs in this app are
/// always small (keys, hashes, short messages).
enum Hashing {
    // MARK: - SHA-256

    private static let sha256H: [UInt32] = [
        0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
        0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19,
    ]

    private static let sha256K: [UInt32] = [
        0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
        0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
        0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
        0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
        0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
        0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
        0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
        0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
    ]

    static func sha256(_ message: [UInt8]) -> [UInt8] {
        var h = sha256H
        let padded = mdPadding(message, blockSize: 64, lengthBytes: 8)
        for blockStart in stride(from: 0, to: padded.count, by: 64) {
            sha256Compress(&h, block: Array(padded[blockStart..<blockStart + 64]))
        }
        var out = [UInt8]()
        out.reserveCapacity(32)
        for word in h {
            out.append(UInt8(truncatingIfNeeded: word >> 24))
            out.append(UInt8(truncatingIfNeeded: word >> 16))
            out.append(UInt8(truncatingIfNeeded: word >> 8))
            out.append(UInt8(truncatingIfNeeded: word))
        }
        return out
    }

    private static func sha256Compress(_ h: inout [UInt32], block: [UInt8]) {
        var w = [UInt32](repeating: 0, count: 64)
        for i in 0..<16 {
            w[i] = UInt32(block[4 * i]) << 24
                | UInt32(block[4 * i + 1]) << 16
                | UInt32(block[4 * i + 2]) << 8
                | UInt32(block[4 * i + 3])
        }
        for i in 16..<64 {
            let s0 = rotr32(w[i - 15], 7) ^ rotr32(w[i - 15], 18) ^ (w[i - 15] >> 3)
            let s1 = rotr32(w[i - 2], 17) ^ rotr32(w[i - 2], 19) ^ (w[i - 2] >> 10)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }
        var a = h[0], b = h[1], c = h[2], d = h[3]
        var e = h[4], f = h[5], g = h[6], hh = h[7]
        for i in 0..<64 {
            let S1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25)
            let ch = (e & f) ^ (~e & g)
            let temp1 = hh &+ S1 &+ ch &+ sha256K[i] &+ w[i]
            let S0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = S0 &+ maj
            hh = g; g = f; f = e
            e = d &+ temp1
            d = c; c = b; b = a
            a = temp1 &+ temp2
        }
        h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
        h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
    }

    // MARK: - SHA-512

    private static let sha512H: [UInt64] = [
        0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
        0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179,
    ]

    static func sha512(_ message: [UInt8]) -> [UInt8] {
        var h = sha512H
        let padded = mdPadding(message, blockSize: 128, lengthBytes: 16)
        for blockStart in stride(from: 0, to: padded.count, by: 128) {
            sha512Compress(&h, block: Array(padded[blockStart..<blockStart + 128]))
        }
        var out = [UInt8]()
        out.reserveCapacity(64)
        for word in h {
            for shift in stride(from: 56, through: 0, by: -8) {
                out.append(UInt8(truncatingIfNeeded: word >> UInt64(shift)))
            }
        }
        return out
    }

    private static func sha512Compress(_ h: inout [UInt64], block: [UInt8]) {
        var w = [UInt64](repeating: 0, count: 80)
        for i in 0..<16 {
            var v: UInt64 = 0
            for j in 0..<8 {
                v = (v << 8) | UInt64(block[8 * i + j])
            }
            w[i] = v
        }
        for i in 16..<80 {
            let s0 = rotr64(w[i - 15], 1) ^ rotr64(w[i - 15], 8) ^ (w[i - 15] >> 7)
            let s1 = rotr64(w[i - 2], 19) ^ rotr64(w[i - 2], 61) ^ (w[i - 2] >> 6)
            w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
        }
        var a = h[0], b = h[1], c = h[2], d = h[3]
        var e = h[4], f = h[5], g = h[6], hh = h[7]
        for i in 0..<80 {
            let S1 = rotr64(e, 14) ^ rotr64(e, 18) ^ rotr64(e, 41)
            let ch = (e & f) ^ (~e & g)
            let temp1 = hh &+ S1 &+ ch &+ k512[i] &+ w[i]
            let S0 = rotr64(a, 28) ^ rotr64(a, 34) ^ rotr64(a, 39)
            let maj = (a & b) ^ (a & c) ^ (b & c)
            let temp2 = S0 &+ maj
            hh = g; g = f; f = e
            e = d &+ temp1
            d = c; c = b; b = a
            a = temp1 &+ temp2
        }
        h[0] = h[0] &+ a; h[1] = h[1] &+ b; h[2] = h[2] &+ c; h[3] = h[3] &+ d
        h[4] = h[4] &+ e; h[5] = h[5] &+ f; h[6] = h[6] &+ g; h[7] = h[7] &+ hh
    }

    static func sha256d(_ data: [UInt8]) -> [UInt8] {
        sha256(sha256(data))
    }

    // MARK: - HMAC

    private static func hmacGeneric(blockSize: Int, hash: ([UInt8]) -> [UInt8], key: [UInt8], data: [UInt8]) -> [UInt8] {
        var k = key
        if k.count > blockSize { k = hash(k) }
        while k.count < blockSize { k.append(0) }
        let ipad = k.map { $0 ^ 0x36 }
        let opad = k.map { $0 ^ 0x5c }
        var inner = [UInt8]()
        inner.reserveCapacity(ipad.count + data.count)
        inner += ipad
        inner += data
        let innerHash = hash(inner)
        var outer = [UInt8]()
        outer.reserveCapacity(opad.count + innerHash.count)
        outer += opad
        outer += innerHash
        return hash(outer)
    }

    static func hmacSHA256(key: [UInt8], data: [UInt8]) -> [UInt8] {
        hmacGeneric(blockSize: 64, hash: sha256, key: key, data: data)
    }

    static func hmacSHA512(key: [UInt8], data: [UInt8]) -> [UInt8] {
        hmacGeneric(blockSize: 128, hash: sha512, key: key, data: data)
    }

    // MARK: - PBKDF2 (HMAC-SHA512, used by BIP39)

    static func pbkdf2(prf: ([UInt8], [UInt8]) -> [UInt8], password: [UInt8], salt: [UInt8], iterations: Int, keyLength: Int) -> [UInt8] {
        var out = [UInt8]()
        var blockIndex: UInt32 = 1
        while out.count < keyLength {
            var saltBlock = salt
            saltBlock.append(UInt8(truncatingIfNeeded: blockIndex >> 24))
            saltBlock.append(UInt8(truncatingIfNeeded: blockIndex >> 16))
            saltBlock.append(UInt8(truncatingIfNeeded: blockIndex >> 8))
            saltBlock.append(UInt8(truncatingIfNeeded: blockIndex))
            var u = prf(password, saltBlock)
            var t = u
            for _ in 1..<max(iterations, 1) {
                u = prf(password, u)
                for j in 0..<t.count { t[j] ^= u[j] }
            }
            out += t
            blockIndex += 1
        }
        return Array(out.prefix(keyLength))
    }

    static func pbkdf2SHA512(password: [UInt8], salt: [UInt8], iterations: Int, keyLength: Int) -> [UInt8] {
        pbkdf2(prf: hmacSHA512, password: password, salt: salt, iterations: iterations, keyLength: keyLength)
    }

    // MARK: - RIPEMD-160
    //
    // Tables transcribed from the public-domain reference implementation
    // (Litzenberger 2008, as adapted by Pieter Wuille).

    private static let ripemdRL: [[UInt8]] = [
        [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15],
        [7, 4, 13, 1, 10, 6, 15, 3, 12, 0, 9, 5, 2, 14, 11, 8],
        [3, 10, 14, 4, 9, 15, 8, 1, 2, 7, 0, 6, 13, 11, 5, 12],
        [1, 9, 11, 10, 0, 8, 12, 4, 13, 3, 7, 15, 14, 5, 6, 2],
        [4, 0, 5, 9, 7, 12, 2, 10, 14, 1, 3, 8, 11, 6, 15, 13],
    ]

    private static let ripemdRR: [[UInt8]] = [
        [5, 14, 7, 0, 9, 2, 11, 4, 13, 6, 15, 8, 1, 10, 3, 12],
        [6, 11, 3, 7, 0, 13, 5, 10, 14, 15, 8, 12, 4, 9, 1, 2],
        [15, 5, 1, 3, 7, 14, 6, 9, 11, 8, 12, 2, 10, 0, 4, 13],
        [8, 6, 4, 1, 3, 11, 15, 0, 5, 12, 2, 13, 9, 7, 10, 14],
        [12, 15, 10, 4, 1, 5, 8, 7, 6, 2, 13, 14, 0, 3, 9, 11],
    ]

    private static let ripemdSL: [[UInt8]] = [
        [11, 14, 15, 12, 5, 8, 7, 9, 11, 13, 14, 15, 6, 7, 9, 8],
        [7, 6, 8, 13, 11, 9, 7, 15, 7, 12, 15, 9, 11, 7, 13, 12],
        [11, 13, 6, 7, 14, 9, 13, 15, 14, 8, 13, 6, 5, 12, 7, 5],
        [11, 12, 14, 15, 14, 15, 9, 8, 9, 14, 5, 6, 8, 6, 5, 12],
        [9, 15, 5, 11, 6, 8, 13, 12, 5, 12, 13, 14, 11, 8, 5, 6],
    ]

    private static let ripemdSR: [[UInt8]] = [
        [8, 9, 9, 11, 13, 15, 15, 5, 7, 7, 8, 11, 14, 14, 12, 6],
        [9, 13, 15, 7, 12, 8, 9, 11, 7, 7, 12, 7, 6, 15, 13, 11],
        [9, 7, 15, 11, 8, 6, 6, 14, 12, 13, 5, 14, 13, 13, 7, 5],
        [15, 5, 8, 11, 14, 14, 6, 14, 6, 9, 12, 9, 12, 5, 15, 8],
        [8, 5, 12, 9, 12, 5, 14, 6, 8, 13, 6, 5, 15, 13, 11, 11],
    ]

    private static let ripemdKL: [UInt32] = [0x00000000, 0x5A827999, 0x6ED9EBA1, 0x8F1BBCDC, 0xA953FD4E]
    private static let ripemdKR: [UInt32] = [0x50A28BE6, 0x5C4DD124, 0x6D703EF3, 0x7A6D76E9, 0x00000000]

    private static func ripemdF(_ round: Int, _ x: UInt32, _ y: UInt32, _ z: UInt32) -> UInt32 {
        switch round {
        case 0: return x ^ y ^ z
        case 1: return (x & y) | (~x & z)
        case 2: return (x | ~y) ^ z
        case 3: return (x & z) | (y & ~z)
        default: return x ^ (y | ~z)
        }
    }

    static func ripemd160(_ message: [UInt8]) -> [UInt8] {
        var h: [UInt32] = [0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0]

        // MD4-style padding: 0x80, zeros to 56 mod 64, then 64-bit LE bit length.
        var msg = message
        let bitLength = UInt64(message.count) &* 8
        msg.append(0x80)
        while msg.count % 64 != 56 { msg.append(0) }
        for i in 0..<8 {
            msg.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(8 * i)))
        }

        for blockStart in stride(from: 0, to: msg.count, by: 64) {
            let block = Array(msg[blockStart..<blockStart + 64])
            var x = [UInt32](repeating: 0, count: 16)
            for i in 0..<16 {
                x[i] = UInt32(block[4 * i])
                    | UInt32(block[4 * i + 1]) << 8
                    | UInt32(block[4 * i + 2]) << 16
                    | UInt32(block[4 * i + 3]) << 24
            }

            var al = h[0], bl = h[1], cl = h[2], dl = h[3], el = h[4]
            var ar = h[0], br = h[1], cr = h[2], dr = h[3], er = h[4]

            for round in 0..<5 {
                // Right line uses the reversed function order: F5, F4, F3, F2, F1.
                let leftRound = round
                let rightRound = 4 - round
                for w in 0..<16 {
                    let t = rol32(
                        al &+ ripemdF(leftRound, bl, cl, dl) &+ x[Int(ripemdRL[round][w])] &+ ripemdKL[round],
                        Int(ripemdSL[round][w])
                    ) &+ el
                    al = el; el = dl; dl = rol32(cl, 10); cl = bl; bl = t

                    let tr = rol32(
                        ar &+ ripemdF(rightRound, br, cr, dr) &+ x[Int(ripemdRR[round][w])] &+ ripemdKR[round],
                        Int(ripemdSR[round][w])
                    ) &+ er
                    ar = er; er = dr; dr = rol32(cr, 10); cr = br; br = tr
                }
            }

            // Final mixing stage.
            let t = h[1] &+ cl &+ dr
            h[1] = h[2] &+ dl &+ er
            h[2] = h[3] &+ el &+ ar
            h[3] = h[4] &+ al &+ br
            h[4] = h[0] &+ bl &+ cr
            h[0] = t
        }

        var out = [UInt8]()
        out.reserveCapacity(20)
        for word in h {
            out.append(UInt8(truncatingIfNeeded: word))
            out.append(UInt8(truncatingIfNeeded: word >> 8))
            out.append(UInt8(truncatingIfNeeded: word >> 16))
            out.append(UInt8(truncatingIfNeeded: word >> 24))
        }
        return out
    }

    // MARK: - Keccak-256 (Ethereum)

    private static let keccakRC: [UInt64] = [
        0x0000000000000001, 0x0000000000008082, 0x800000000000808a, 0x8000000080008000,
        0x000000000000808b, 0x0000000080000001, 0x8000000080008081, 0x8000000000008009,
        0x000000000000008a, 0x0000000000000088, 0x0000000080008009, 0x000000008000000a,
        0x000000008000808b, 0x800000000000008b, 0x8000000000008089, 0x8000000000008003,
        0x8000000000008002, 0x8000000000000080, 0x000000000000800a, 0x800000008000000a,
        0x8000000080008081, 0x8000000000008080, 0x0000000080000001, 0x8000000080008008,
    ]

    /// Rotation offsets indexed as `x + 5 * y` (lane layout used by the state).
    private static let keccakRho: [Int] = [
        0, 1, 62, 28, 27,
        36, 44, 6, 55, 20,
        3, 10, 43, 25, 39,
        41, 45, 15, 21, 8,
        18, 2, 61, 56, 14,
    ]

    static func keccak256(_ message: [UInt8]) -> [UInt8] {
        keccak(message, rateBytes: 136, digestBytes: 32)
    }

    private static func keccak(_ message: [UInt8], rateBytes: Int, digestBytes: Int) -> [UInt8] {
        var state = [UInt64](repeating: 0, count: 25)

        // Original Keccak padding (pad10*1 with domain byte 0x01).
        var padded = message
        padded.append(0x01)
        while padded.count % rateBytes != 0 { padded.append(0x00) }
        padded[padded.count - 1] |= 0x80

        for blockStart in stride(from: 0, to: padded.count, by: rateBytes) {
            let block = Array(padded[blockStart..<blockStart + rateBytes])
            for i in 0..<(rateBytes / 8) {
                var lane: UInt64 = 0
                for j in 0..<8 {
                    lane |= UInt64(block[8 * i + j]) << UInt64(8 * j)
                }
                state[i] ^= lane
            }
            keccakF1600(&state)
        }

        var out = [UInt8]()
        out.reserveCapacity(digestBytes)
        for i in 0..<((digestBytes + 7) / 8) {
            let lane = state[i]
            for j in 0..<8 {
                if out.count < digestBytes {
                    out.append(UInt8(truncatingIfNeeded: lane >> UInt64(8 * j)))
                }
            }
        }
        return out
    }

    private static func keccakF1600(_ a: inout [UInt64]) {
        for round in 0..<24 {
            // θ
            var c = [UInt64](repeating: 0, count: 5)
            for x in 0..<5 {
                c[x] = a[x] ^ a[x + 5] ^ a[x + 10] ^ a[x + 15] ^ a[x + 20]
            }
            for x in 0..<5 {
                let d = c[(x + 4) % 5] ^ rol64(c[(x + 1) % 5], 1)
                for y in 0..<5 {
                    a[x + 5 * y] ^= d
                }
            }
            // ρ + π
            var b = [UInt64](repeating: 0, count: 25)
            for x in 0..<5 {
                for y in 0..<5 {
                    b[y + 5 * ((2 * x + 3 * y) % 5)] = rol64(a[x + 5 * y], UInt64(keccakRho[x + 5 * y]))
                }
            }
            // χ
            for x in 0..<5 {
                for y in 0..<5 {
                    a[x + 5 * y] = b[x + 5 * y] ^ ((~b[(x + 1) % 5 + 5 * y]) & b[(x + 2) % 5 + 5 * y])
                }
            }
            // ι
            a[0] ^= keccakRC[round]
        }
    }

    // MARK: - Bitcoin HASH160

    static func hash160(_ data: [UInt8]) -> [UInt8] {
        ripemd160(sha256(data))
    }

    // MARK: - Bit helpers

    /// Merkle–Damgård padding: 0x80, zeros, then the message bit length as a
    /// big-endian integer in the final `lengthBytes` bytes (8 for SHA-256,
    /// 16 for SHA-512).
    private static func mdPadding(_ message: [UInt8], blockSize: Int, lengthBytes: Int) -> [UInt8] {
        var msg = message
        let bitLength = UInt64(message.count) &* 8
        msg.append(0x80)
        let targetMod = blockSize - lengthBytes
        while msg.count % blockSize != targetMod { msg.append(0) }
        var suffix = [UInt8](repeating: 0, count: lengthBytes)
        for i in 0..<8 {
            suffix[lengthBytes - 1 - i] = UInt8(truncatingIfNeeded: bitLength >> UInt64(8 * i))
        }
        msg += suffix
        return msg
    }

    private static func rotr32(_ x: UInt32, _ n: UInt32) -> UInt32 {
        if n == 0 { return x }
        return (x >> n) | (x << (32 - n))
    }

    private static func rol32(_ x: UInt32, _ n: Int) -> UInt32 {
        if n == 0 { return x }
        let s = UInt32(n % 32)
        if s == 0 { return x }
        return (x << s) | (x >> (32 - s))
    }

    private static func rotr64(_ x: UInt64, _ n: UInt64) -> UInt64 {
        if n == 0 { return x }
        return (x >> n) | (x << (64 - n))
    }

    private static func rol64(_ x: UInt64, _ n: UInt64) -> UInt64 {
        if n == 0 { return x }
        let s = n % 64
        if s == 0 { return x }
        return (x << s) | (x >> (64 - s))
    }
}