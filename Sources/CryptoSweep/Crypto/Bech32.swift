import Foundation

/// Bech32 (BIP-173) encoding plus segwit address helpers (BIP-141/173).
enum Bech32 {
    static let charset = "qpzry9x8gf2tvdw0s3jn54khce6mua7l"

    // MARK: - Core bech32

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

    static func encode(hrp: String, data: [Int]) -> String? {
        guard data.allSatisfy({ $0 >= 0 && $0 < 32 }) else { return nil }
        let values = hrpExpand(Array(hrp.utf8)) + data
        let mod = polymod(values + [0, 0, 0, 0, 0, 0]) ^ 1
        var checksum = [Int](repeating: 0, count: 6)
        for i in 0..<6 {
            checksum[i] = (mod >> UInt(5 * (5 - i))) & 31
        }
        var result = hrp + "1"
        for d in data + checksum {
            result.append(charset[charset.index(charset.startIndex, offsetBy: d)])
        }
        return result
    }

    /// Decodes a lowercase bech32 string. Uppercase/mixed case is rejected
    /// (segwit addresses are lowercase per BIP-173).
    static func decode(_ string: String) -> (hrp: String, data: [Int])? {
        guard let oneIndex = string.lastIndex(of: "1") else { return nil }
        let hrp = String(string[string.startIndex..<oneIndex])
        let dataPart = String(string[string.index(after: oneIndex)...])
        guard !hrp.isEmpty else { return nil }
        guard hrp.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 }) else { return nil }
        guard dataPart.count >= 6 else { return nil }
        var data = [Int]()
        for c in dataPart {
            guard let idx = charset.firstIndex(of: c) else { return nil }
            data.append(charset.distance(from: charset.startIndex, to: idx))
        }
        guard polymod(hrpExpand(Array(hrp.utf8)) + data) == 1 else { return nil }
        return (hrp, Array(data.dropLast(6)))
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

    // MARK: - Segwit addresses

    struct SegwitAddress {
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
        return encode(hrp: hrp, data: data)
    }

    static func decodeSegwitAddress(_ address: String) -> SegwitAddress? {
        guard address.count <= 90 else { return nil }
        guard let (hrp, data) = decode(address) else { return nil }
        guard !data.isEmpty else { return nil }
        let witnessVersion = data[0]
        guard witnessVersion >= 0 && witnessVersion <= 16 else { return nil }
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