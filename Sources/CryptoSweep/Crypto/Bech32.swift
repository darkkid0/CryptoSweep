import Foundation

/// Bech32 (BIP-173) and Bech32m (BIP-350) encoding plus segwit/taproot address helpers.
enum Bech32 {
    static let charset = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"

    enum Encoding: Equatable {
        case bech32   // BIP-173 (witness v0)
        case bech32m  // BIP-350 (witness v1..16, e.g. Taproot)

        var constant: Int {
            switch self {
            case .bech32: return 1
            case .bech32m: return 0x2bc830a3
            }
        }
    }

    // MARK: - Core bech32 / bech32m

    private static func polymod(_ values: [Int]) -> Int {
        let generator = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        var chk = 1
        for v in values {
            let b = chk >> 25
            chk = ((chk & 0x1ffffff) << 5) ^ v
            for i in 0..<5 where (b >> i) & 1 == 1 {
                chk ^= generator[i]
            }
        }
        return chk
    }

    private static func hrpExpand(_ hrp: [UInt8]) -> [Int] {
        var out: [Int] = []
        for c in hrp { out.append(Int(c) >> 5) }
        out.append(0)
        for c in hrp { out.append(Int(c) & 31) }
        return out
    }

    static func encode(hrp: String, data: [Int], encoding: Encoding = .bech32) -> String? {
        guard !hrp.isEmpty, hrp.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 }) else { return nil }
        guard data.allSatisfy({ $0 >= 0 && $0 < 32 }) else { return nil }
        let lowerHRP = hrp.lowercased()
        let values = hrpExpand(Array(lowerHRP.utf8)) + data
        let mod = polymod(values + [0, 0, 0, 0, 0, 0]) ^ encoding.constant
        var checksum = [Int](repeating: 0, count: 6)
        for i in 0..<6 {
            checksum[i] = (mod >> UInt(5 * (5 - i))) & 31
        }
        var result = lowerHRP + "1"
        for d in data + checksum {
            result.append(charset[charset.index(charset.startIndex, offsetBy: d)])
        }
        return result
    }

    /// Decodes a bech32 or bech32m string. Accepts all-lowercase or all-uppercase per BIP-173/350;
    /// mixed case is rejected.
    static func decodeWithEncoding(_ string: String) -> (hrp: String, data: [Int], encoding: Encoding)? {
        guard !string.isEmpty, string.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 }) else { return nil }
        var hasLower = false
        var hasUpper = false
        for byte in string.utf8 {
            if byte >= 97 && byte <= 122 { hasLower = true }
            else if byte >= 65 && byte <= 90 { hasUpper = true }
        }
        guard !(hasLower && hasUpper) else { return nil }
        let normalized = string.lowercased()
        guard let oneIndex = normalized.lastIndex(of: "1") else { return nil }
        let hrp = String(normalized[normalized.startIndex..<oneIndex])
        let dataPart = String(normalized[normalized.index(after: oneIndex)...])
        guard !hrp.isEmpty else { return nil }
        guard dataPart.count >= 6 else { return nil }
        var data = [Int]()
        data.reserveCapacity(dataPart.count)
        for c in dataPart {
            guard let idx = charset.firstIndex(of: c) else { return nil }
            data.append(charset.distance(from: charset.startIndex, to: idx))
        }
        let chk = polymod(hrpExpand(Array(hrp.utf8)) + data)
        let encoding: Encoding
        if chk == Encoding.bech32.constant {
            encoding = .bech32
        } else if chk == Encoding.bech32m.constant {
            encoding = .bech32m
        } else {
            return nil
        }
        return (hrp, Array(data.dropLast(6)), encoding)
    }

    /// Decodes a bech32 (BIP-173) string (all-lowercase or all-uppercase; mixed case rejected).
    static func decode(_ string: String) -> (hrp: String, data: [Int])? {
        guard let decoded = decodeWithEncoding(string), decoded.encoding == .bech32 else { return nil }
        return (decoded.hrp, decoded.data)
    }

    // MARK: - Bit conversion

    /// Regroup bits from `fromBits`-wide values into `toBits`-wide values.
    static func convertBits(_ data: [UInt8], fromBits: Int, toBits: Int, pad: Bool) -> [Int]? {
        var acc = 0
        var bits = 0
        var out = [Int]()
        let maxv = (1 << toBits) - 1
        for value in data {
            acc = (acc << fromBits) | Int(value)
            bits += fromBits
            while bits >= toBits {
                bits -= toBits
                out.append((acc >> bits) & maxv)
            }
        }
        if pad {
            if bits > 0 { out.append((acc << (toBits - bits)) & maxv) }
        } else {
            if bits >= fromBits || ((acc << (toBits - bits)) & maxv) != 0 { return nil }
        }
        return out
    }

    // MARK: - Segwit / Taproot addresses

    struct SegwitAddress: Equatable {
        let hrp: String
        let witnessVersion: Int
        let program: [UInt8]
    }

    static func encodeSegwitAddress(hrp: String, witnessVersion: Int, program: [UInt8]) -> String? {
        guard witnessVersion >= 0 && witnessVersion <= 16 else { return nil }
        if witnessVersion == 0 {
            guard program.count == 20 || program.count == 32 else { return nil }
        } else {
            guard program.count >= 2 && program.count <= 40 else { return nil }
        }
        guard let converted = convertBits(program, fromBits: 8, toBits: 5, pad: true) else { return nil }
        var data = [witnessVersion]
        data += converted
        return encode(hrp: hrp, data: data, encoding: witnessVersion == 0 ? .bech32 : .bech32m)
    }

    static func decodeSegwitAddress(_ address: String) -> SegwitAddress? {
        guard address.count <= 90 else { return nil }
        guard let (hrp, data, encoding) = decodeWithEncoding(address) else { return nil }
        guard !data.isEmpty else { return nil }
        let witnessVersion = data[0]
        guard witnessVersion >= 0 && witnessVersion <= 16 else { return nil }
        if witnessVersion == 0 {
            guard encoding == .bech32 else { return nil }
        } else {
            guard encoding == .bech32m else { return nil }
        }
        guard let programGroups = convertBits(Array(data.dropFirst().map { UInt8($0) }), fromBits: 5, toBits: 8, pad: false) else { return nil }
        let program = programGroups.map { UInt8($0) }
        if witnessVersion == 0 {
            guard program.count == 20 || program.count == 32 else { return nil }
        } else {
            guard program.count >= 2 && program.count <= 40 else { return nil }
        }
        return SegwitAddress(hrp: hrp, witnessVersion: witnessVersion, program: program)
    }
}