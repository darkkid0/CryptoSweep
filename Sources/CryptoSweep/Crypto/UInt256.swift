import Foundation

/// Fixed-width 256-bit unsigned integer used for secp256k1 field/scalar arithmetic,
/// RLP amounts and raw token values.
///
/// Limb layout: `w[0]` is the MOST significant limb (big-endian order), so the hex
/// string reading order matches the limb order.
struct U256: Equatable, Hashable, Comparable, CustomStringConvertible {
    var w: [UInt64] // exactly 4 limbs, w[0] = most significant

    // MARK: creation

    init(limbsMSB: [UInt64]) {
        precondition(limbsMSB.count == 4, "U256 requires exactly 4 limbs")
        self.w = limbsMSB
    }

    init(_ v: UInt64) {
        self.w = [0, 0, 0, v]
    }

    static var zero: U256 { U256(limbsMSB: [0, 0, 0, 0]) }
    static var one: U256 { U256(limbsMSB: [0, 0, 0, 1]) }
    private static let zeroCached = U256(limbsMSB: [0, 0, 0, 0])
    private static let oneCached = U256(limbsMSB: [0, 0, 0, 1])

    /// Parse a hex string (optional 0x prefix, case insensitive, leading zeros allowed).
    init?(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s.hasPrefix("0x") { s.removeFirst(2) }
        if s.isEmpty { return nil }
        guard s.unicodeScalars.allSatisfy({ (48...57).contains($0.value) || (97...102).contains($0.value) }) else {
            return nil
        }
        while s.count > 64 && s.hasPrefix("0") { s.removeFirst() }
        if s.count > 64 { return nil }
        while s.count < 64 { s.insert("0", at: s.startIndex) }
        var limbs = [UInt64](repeating: 0, count: 4)
        var offset = 0
        while offset < 64 {
            let start = s.index(s.startIndex, offsetBy: offset)
            let end = s.index(start, offsetBy: 16)
            guard let v = UInt64(s[start..<end], radix: 16) else { return nil }
            limbs[offset / 16] = v
            offset += 16
        }
        self.w = limbs
    }

    init?(bytes32BE bytes: [UInt8]) {
        guard bytes.count == 32 else { return nil }
        var limbs = [UInt64](repeating: 0, count: 4)
        for i in 0..<4 {
            var v: UInt64 = 0
            for j in 0..<8 {
                v = (v << 8) | UInt64(bytes[i * 8 + j])
            }
            limbs[i] = v
        }
        self.w = limbs
    }

    /// Big-endian 32 byte representation.
    var bytes32: [UInt8] {
        var out = [UInt8]()
        out.reserveCapacity(32)
        for limb in w {
            for shift in stride(from: 56, through: 0, by: -8) {
                out.append(UInt8(truncatingIfNeeded: limb >> UInt64(shift)))
            }
        }
        return out
    }

    var hexString: String {
        w.map { String(format: "%016llx", $0) }.joined()
    }

    var description: String { hexString }

    // MARK: basics

    var isZero: Bool {
        w[0] == 0 && w[1] == 0 && w[2] == 0 && w[3] == 0
    }

    static func < (lhs: U256, rhs: U256) -> Bool {
        for i in 0..<4 where lhs.w[i] != rhs.w[i] {
            return lhs.w[i] < rhs.w[i]
        }
        return false
    }

    /// Bit `i` where 0 is the least significant bit.
    func bit(at i: Int) -> Bool {
        precondition(i >= 0 && i < 256)
        let limbIndex = 3 - i / 64
        let offset = UInt64(i % 64)
        return (w[limbIndex] >> offset) & 1 == 1
    }

    // MARK: addition / subtraction

    func addingWithCarry(_ other: U256) -> (U256, Bool) {
        var out = [UInt64](repeating: 0, count: 4)
        var carry: UInt64 = 0
        var i = 3
        while i >= 0 {
            let sum = w[i] &+ other.w[i]
            let c1: UInt64 = sum < w[i] ? 1 : 0
            let sum2 = sum &+ carry
            let c2: UInt64 = sum2 < sum ? 1 : 0
            out[i] = sum2
            carry = c1 + c2
            i -= 1
        }
        return (U256(limbsMSB: out), carry != 0)
    }

    func subtractingWithBorrow(_ other: U256) -> (U256, Bool) {
        var out = [UInt64](repeating: 0, count: 4)
        var borrow: UInt64 = 0
        var i = 3
        while i >= 0 {
            let diff = w[i] &- other.w[i]
            let b1: UInt64 = w[i] < other.w[i] ? 1 : 0
            let diff2 = diff &- borrow
            let b2: UInt64 = diff < borrow ? 1 : 0
            out[i] = diff2
            borrow = b1 + b2
            i -= 1
        }
        return (U256(limbsMSB: out), borrow != 0)
    }

    func adding(_ other: U256) -> U256 { addingWithCarry(other).0 }
    func subtracting(_ other: U256) -> U256 { subtractingWithBorrow(other).0 }

    // MARK: shifts

    func shiftedRight(_ k: Int) -> U256 {
        if k <= 0 { return self }
        if k >= 256 { return .zero }
        var out = [UInt64](repeating: 0, count: 4)
        let limbShift = k / 64
        let bitShift = k % 64
        for i in 0..<4 {
            let src = i - limbShift
            if src < 0 { continue }
            var v = w[src] >> UInt64(bitShift)
            if bitShift > 0 && src - 1 >= 0 {
                v |= w[src - 1] << UInt64(64 - bitShift)
            }
            out[i] = v
        }
        return U256(limbsMSB: out)
    }

    // MARK: multiplication

    /// 64×64 → 128-bit multiplication via 32-bit halves (no UInt128 dependency,
    /// which would require macOS 15+).
    private static func mul64(_ a: UInt64, _ b: UInt64) -> (hi: UInt64, lo: UInt64) {
        let mask = UInt64(0xFFFFFFFF)
        let aLo = a & mask, aHi = a >> 32
        let bLo = b & mask, bHi = b >> 32
        let ll = aLo * bLo
        let lh = aLo * bHi
        let hl = aHi * bLo
        let hh = aHi * bHi
        let llHi = ll >> 32
        let mid = llHi + (lh & mask) + (hl & mask)
        let lo = (mid & mask) << 32 | (ll & mask)
        let hi = hh + (lh >> 32) + (hl >> 32) + (mid >> 32)
        return (hi, lo)
    }

    /// Adds `value` (as an initial carry) into `acc[i]`, propagating upward.
    /// Returns the outgoing carry (0 or 1).
    private static func addCarried(_ acc: inout [UInt64], from i: Int, value: UInt64) -> UInt64 {
        var carry = value
        var idx = i
        while idx < acc.count {
            let old = acc[idx]
            let sum = old &+ carry
            acc[idx] = sum
            carry = sum < old ? 1 : 0
            if carry == 0 { return 0 }
            idx += 1
        }
        return carry
    }

    /// Schoolbook 4x4 -> 8 limb multiplication on little-endian limbs.
    private static func multiplyLE(_ a: [UInt64], _ b: [UInt64]) -> [UInt64] {
        var acc = [UInt64](repeating: 0, count: 8)
        for i in 0..<4 {
            for j in 0..<4 {
                let (hi, lo) = mul64(a[i], b[j])
                _ = addCarried(&acc, from: i + j, value: lo)
                _ = addCarried(&acc, from: i + j + 1, value: hi)
            }
        }
        return acc
    }

    /// Full 512-bit product as (high, low) halves.
    func multipliedFull(_ other: U256) -> (U256, U256) {
        let le = U256.multiplyLE(
            [w[3], w[2], w[1], w[0]],
            [other.w[3], other.w[2], other.w[1], other.w[0]]
        )
        // `le` is little-endian: le[0] is the least significant limb.
        let low = U256(limbsMSB: [le[3], le[2], le[1], le[0]])
        let high = U256(limbsMSB: [le[7], le[6], le[5], le[4]])
        return (high, low)
    }

    // MARK: division

    /// Restoring binary long division of the 512-bit value `(hi:lo)` by `v`.
    ///
    /// Precondition: `v != 0` and `hi < v` (which guarantees the quotient fits in
    /// 256 bits). Used for modular reduction where operands are already reduced.
    ///
    /// The running remainder is kept in 256 bits plus an overflow bit: when
    /// `2*r + dividendBit >= 2^256` the shifted value wraps, but the true value
    /// is then `>= 2^256 > v`, so exactly one subtraction of `v` is due and the
    /// wrapped 256-bit slice (borrow discarded) equals the true result.
    ///
    /// Implemented allocation-free (local limb variables) for speed.
    static func divmodBinary(hi: U256, lo: U256, v: U256) -> (U256, U256) {
        precondition(!v.isZero, "division by zero")
        precondition(hi < v, "quotient would overflow 256 bits")

        var q = [UInt64](repeating: 0, count: 4) // MSB-first
        // Running remainder as local limbs (r0 = most significant).
        var r0: UInt64 = 0, r1: UInt64 = 0, r2: UInt64 = 0, r3: UInt64 = 0
        let v0 = v.w[0], v1 = v.w[1], v2 = v.w[2], v3 = v.w[3]

        for bit in stride(from: 511, through: 0, by: -1) {
            let overflowBit = (r0 >> 63) & 1
            let dbit: UInt64
            if bit >= 256 {
                let idx = bit - 256
                dbit = (hi.w[3 - idx / 64] >> UInt64(idx % 64)) & 1
            } else {
                dbit = (lo.w[3 - bit / 64] >> UInt64(bit % 64)) & 1
            }
            // r = (r << 1) | dbit — carries flow from less-significant limbs
            // (r0 is the most significant limb; the dividend bit enters r3).
            let c0 = (r1 >> 63) & 1
            let c1 = (r2 >> 63) & 1
            let c2 = (r3 >> 63) & 1
            r0 = (r0 << 1) | c0
            r1 = (r1 << 1) | c1
            r2 = (r2 << 1) | c2
            r3 = (r3 << 1) | dbit

            let geq: Bool
            if overflowBit == 1 {
                geq = true // true value >= 2^256 > v
            } else {
                geq = !(r0 < v0 || (r0 == v0 && (r1 < v1 || (r1 == v1 && (r2 < v2 || (r2 == v2 && r3 < v3))))))
            }
            if geq {
                var borrow: UInt64 = 0
                var t: UInt64
                (t, borrow) = subWithBorrow(r3, v3, borrow); r3 = t
                (t, borrow) = subWithBorrow(r2, v2, borrow); r2 = t
                (t, borrow) = subWithBorrow(r1, v1, borrow); r1 = t
                (t, borrow) = subWithBorrow(r0, v0, borrow); r0 = t
                // With overflowBit == 1 the final borrow is discarded by design.
                if bit < 256 {
                    q[3 - bit / 64] |= UInt64(1) << UInt64(bit % 64)
                }
            }
        }
        return (U256(limbsMSB: q), U256(limbsMSB: [r0, r1, r2, r3]))
    }

    private static func subWithBorrow(_ a: UInt64, _ s: UInt64, _ borrowIn: UInt64) -> (UInt64, UInt64) {
        let d1 = a &- s
        let b1: UInt64 = a < s ? 1 : 0
        let d2 = d1 &- borrowIn
        let b2: UInt64 = d1 < borrowIn ? 1 : 0
        return (d2, b1 + b2)
    }

    /// `self mod m` (self may be any 256-bit value).
    func reducedMod(_ m: U256) -> U256? {
        guard !m.isZero else { return nil }
        return U256.divmodBinary(hi: .zero, lo: self, v: m).1
    }

    /// `(self * other) mod m`. Both operands should already be reduced mod `m`
    /// (required so the high half of the product is `< m`).
    func multipliedMod(_ other: U256, _ m: U256) -> U256? {
        guard !m.isZero else { return nil }
        let (hi, lo) = multipliedFull(other)
        guard hi < m else { return nil }
        return U256.divmodBinary(hi: hi, lo: lo, v: m).1
    }

    func addingMod(_ other: U256, _ m: U256) -> U256 {
        let (sum, carry) = addingWithCarry(other)
        if carry || !(sum < m) {
            return sum.subtracting(m)
        }
        return sum
    }

    func subtractingMod(_ other: U256, _ m: U256) -> U256 {
        let (diff, borrow) = subtractingWithBorrow(other)
        if borrow {
            return diff.adding(m)
        }
        return diff
    }

    /// Square-and-multiply modular exponentiation.
    static func powmod(_ base: U256, _ exponent: U256, _ m: U256) -> U256? {
        guard !m.isZero else { return nil }
        guard var b = base.reducedMod(m) else { return nil }
        var result = U256.one
        var e = exponent
        while !e.isZero {
            if e.bit(at: 0), let r = result.multipliedMod(b, m) {
                result = r
            }
            guard let squared = b.multipliedMod(b, m) else { return nil }
            b = squared
            e = e.shiftedRight(1)
        }
        return result
    }

    /// Modular inverse via Fermat's little theorem. `m` must be prime and
    /// `self mod m` must be non-zero.
    func invertedMod(_ m: U256) -> U256? {
        let (mMinusTwo, borrow) = m.subtractingWithBorrow(U256(2))
        guard !borrow else { return nil }
        guard let inv = U256.powmod(self, mMinusTwo, m) else { return nil }
        if inv.isZero { return nil } // self ≡ 0 (mod m): no inverse
        return inv
    }
}

extension U256 {
    /// Parse an unsigned base-10 integer string (digits only). Returns nil on invalid input or overflow.
    init?(decimal: String) {
        let s = decimal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        var acc = U256.zero
        let ten = U256(10)
        for scalar in s.unicodeScalars {
            guard scalar.value >= 48 && scalar.value <= 57 else { return nil }
            let digit = UInt64(scalar.value - 48)
            let (mulHi, mulLo) = acc.multipliedFull(ten)
            guard mulHi.isZero else { return nil }
            let (next, carry) = mulLo.addingWithCarry(U256(digit))
            guard !carry else { return nil }
            acc = next
        }
        self = acc
    }

    /// 10^exponent for 0...18 (fits in UInt64 / U256 cleanly).
    static func pow10(_ exponent: Int) -> U256? {
        guard exponent >= 0 && exponent <= 18 else { return nil }
        var v: UInt64 = 1
        for _ in 0..<exponent { v *= 10 }
        return U256(v)
    }

    /// Converts raw integer units to a display `Double` (approximate, for UI/messages).
    /// Returns 0 for invalid negative or out-of-range decimals (never `Double.infinity`).
    func toDouble(decimals: Int) -> Double {
        guard !isZero, decimals >= 0, decimals <= 77 else { return 0 }
        if let pow10 = U256.pow10(decimals) {
            let (whole, frac) = U256.divmodBinary(hi: .zero, lo: self, v: pow10)
            let wholeDouble = Double(whole.decimalString) ?? 0
            let fracDouble = Double(frac.decimalString) ?? 0
            let res = wholeDouble + fracDouble / pow(10.0, Double(decimals))
            return res.isFinite ? res : 0
        }
        let rawDouble = Double(decimalString) ?? 0
        let scale = pow(10.0, Double(decimals))
        guard rawDouble.isFinite, scale.isFinite, scale > 0 else { return 0 }
        let res = rawDouble / scale
        return res.isFinite ? res : 0
    }

    /// Exact pure-string decimal parser: converts a non-negative human decimal string (e.g. "123.456789")
    /// into raw integer units at `decimals` without IEEE-754 Double rounding or truncation.
    /// Rejects negative values, signs, scientific notation, invalid characters, and non-zero digits beyond `decimals`.
    init?(decimalString: String, decimals: Int) {
        guard decimals >= 0 && decimals <= 18 else { return nil }
        let trimmed = decimalString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return nil }
        let intPart = String(parts[0])
        let fracPartRaw = parts.count == 2 ? String(parts[1]) : ""
        guard !intPart.isEmpty || !fracPartRaw.isEmpty else { return nil }
        guard intPart.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }),
              fracPartRaw.unicodeScalars.allSatisfy({ (48...57).contains($0.value) }) else {
            return nil
        }
        var fracPart = fracPartRaw
        if fracPart.count > decimals {
            let excess = fracPart.dropFirst(decimals)
            guard excess.allSatisfy({ $0 == "0" }) else { return nil }
            fracPart = String(fracPart.prefix(decimals))
        } else if fracPart.count < decimals {
            fracPart += String(repeating: "0", count: decimals - fracPart.count)
        }
        let combined = (intPart + fracPart).drop(while: { $0 == "0" })
        if combined.isEmpty {
            self = .zero
            return
        }
        self.init(decimal: String(combined))
    }

    /// Converts a non-negative display `Double` to raw integer units (supports > UInt64.max).
    /// Returns `nil` if a strictly positive display value is strictly below 1 atomic unit (`10^-decimals`)
    /// or unrepresentable, preventing sub-atomic values like `0.0000006` (6 decimals) from rounding up to `1`.
    static func fromDisplay(_ display: Double, decimals: Int) -> U256? {
        guard display.isFinite, display >= 0, decimals >= 0, decimals <= 18 else { return nil }
        if display == 0 { return .zero }
        let minAtomic = pow(10.0, -Double(decimals))
        if display < minAtomic * (1.0 - 1e-9) {
            return nil
        }
        let formatted = String(format: "%.\(decimals)f", locale: Locale(identifier: "en_US_POSIX"), display)
        guard let parsed = U256(decimalString: formatted, decimals: decimals), !parsed.isZero else {
            return nil
        }
        return parsed
    }

    /// Decimal string representation (repeated division by 10^19).
    var decimalString: String {
        if isZero { return "0" }
        let chunk = U256(UInt64(10_000_000_000_000_000_000)) // 10^19
        var parts: [UInt64] = []
        var cur = self
        while !cur.isZero {
            let (q, r) = U256.divmodBinary(hi: .zero, lo: cur, v: chunk)
            parts.append(r.w[3]) // r < 10^19 < UInt64.max
            cur = q
        }
        var s = String(parts.last!)
        for p in parts.dropLast().reversed() {
            s += String(format: "%019llu", p)
        }
        return s
    }
}