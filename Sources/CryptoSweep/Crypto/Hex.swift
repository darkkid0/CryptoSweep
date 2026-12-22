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
    /// Returns nil for invalid or odd-length input.
    static func decode(_ string: String) -> [UInt8]? {
        var s = string.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("0x") || s.hasPrefix("0X") { s.removeFirst(2) }
        if s.isEmpty { return [] }
        guard s.count % 2 == 0 else { return nil }
        var out = [UInt8]()
        out.reserveCapacity(s.count / 2)
        var iterator = s.makeIterator()
        while let hi = iterator.next(), let lo = iterator.next() {
            guard let h = hi.hexDigitValue, let l = lo.hexDigitValue else { return nil }
            out.append(UInt8(h << 4 | l))
        }
        return out
    }
}

private extension Character {
    var hexDigitValue: UInt8? {
        switch self {
        case "0"..."9": return UInt8(self.asciiValue! - Character("0").asciiValue!)
        case "a"..."f": return UInt8(self.asciiValue! - Character("a").asciiValue! + 10)
        case "A"..."F": return UInt8(self.asciiValue! - Character("A").asciiValue! + 10)
        default: return nil
        }
    }
}