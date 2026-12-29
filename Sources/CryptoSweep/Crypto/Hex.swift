import Foundation

/// Hex encoding/decoding helpers.
enum Hex {
    private static let lower = Array("0123456789abcdef")
    private static let upper = Array("0123456789ABCDEF")

    static func encode(_ bytes: [UInt8], upper: Bool = false) -> String {
        let table = upper ? self.upper : self.lower
        var out = String()
        out.reserveCapacity(bytes.count * 2)
        for b in bytes {
            out.append(table[Int(b >> 4)])
            out.append(table[Int(b & 0x0f)])
        }
        return out
    }

    /// Decode a hex string. Tolerates an optional "0x"/"0X" prefix and surrounding whitespace.
    /// Operates directly on UTF-8 bytes so multi-scalar Unicode grapheme clusters (e.g. "0\u{20e3}")
    /// are rejected safely without trapping. Returns nil for invalid or odd-length input.
    static func decode(_ string: String) -> [UInt8]? {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("0x") || s.hasPrefix("0X") { s.removeFirst(2) }
        if s.isEmpty { return [] }
        let utf8 = Array(s.utf8)
        guard utf8.count % 2 == 0 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(utf8.count / 2)
        var i = 0
        while i < utf8.count {
            guard let h = nibble(utf8[i]), let l = nibble(utf8[i + 1]) else { return nil }
            out.append((h << 4) | l)
            i += 2
        }
        return out
    }

    @inline(__always)
    private static func nibble(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 0x30...0x39: return byte - 0x30       // '0'...'9'
        case 0x61...0x66: return byte - 0x61 + 10  // 'a'...'f'
        case 0x41...0x46: return byte - 0x41 + 10  // 'A'...'F'
        default: return nil
        }
    }
}