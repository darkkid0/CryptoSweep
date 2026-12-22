import Foundation

/// Base58 and Base58Check encoding (Bitcoin).
enum Base58 {
    static let alphabet = "123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz"

    static func encode(_ data: [UInt8]) -> String {
        var zeros = 0
        while zeros < data.count && data[zeros] == 0 { zeros += 1 }
        var digits = [UInt8]() // base-58 digits, least significant first
        for byte in data {
            var carry = Int(byte)
            for i in digits.indices {
                carry += Int(digits[i]) << 8
                digits[i] = UInt8(truncatingIfNeeded: carry % 58)
                carry /= 58
            }
            while carry > 0 {
                digits.append(UInt8(truncatingIfNeeded: carry % 58))
                carry /= 58
            }
        }
        var result = String(repeating: String(alphabet[alphabet.startIndex]), count: zeros)
        for d in digits.reversed() {
            result.append(alphabet[alphabet.index(alphabet.startIndex, offsetBy: Int(d))])
        }
        return result
    }

    static func decode(_ string: String) -> [UInt8]? {
        var map = [Character: UInt8]()
        for (offset, c) in alphabet.enumerated() {
            map[c] = UInt8(offset)
        }
        let chars = Array(string)
        var zeros = 0
        var i = 0
        while i < chars.count && chars[i] == "1" {
            zeros += 1
            i += 1
        }
        var nums = [UInt8]() // base-256, most significant first
        for c in chars[i...] {
            guard let v = map[c] else { return nil }
            var carry = Int(v)
            for j in nums.indices.reversed() {
                carry += Int(nums[j]) * 58 // accumulate in the input base (58)
                nums[j] = UInt8(truncatingIfNeeded: carry)
                carry >>= 8
            }
            while carry > 0 {
                nums.insert(UInt8(truncatingIfNeeded: carry), at: 0)
                carry >>= 8
            }
        }
        var out = [UInt8](repeating: 0, count: zeros)
        out += nums
        return out
    }

    /// base58check(payload) = base58(payload || sha256d(payload)[0..4])
    static func encodeCheck(payload: [UInt8]) -> String {
        var full = payload
        full += Array(Hashing.sha256d(payload).prefix(4))
        return encode(full)
    }

    static func decodeCheck(_ string: String) -> [UInt8]? {
        guard let full = decode(string), full.count >= 4 else { return nil }
        let payload = Array(full.prefix(full.count - 4))
        let checksum = Array(full.suffix(4))
        guard Array(Hashing.sha256d(payload).prefix(4)) == checksum else { return nil }
        return payload
    }
}