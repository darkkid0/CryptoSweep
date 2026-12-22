import Foundation

/// RLP encoding (Ethereum's recursive byte-string serialization).
enum RLP {
    /// Item header for a string (or list when `isList`).
    private static func header(length: Int, isList: Bool) -> [UInt8] {
        let base: UInt8 = isList ? 0xc0 : 0x80
        if length <= 55 {
            return [base + UInt8(length)]
        }
        var lenBytes = [UInt8]()
        var l = length
        while l > 0 {
            lenBytes.insert(UInt8(truncatingIfNeeded: l & 0xff), at: 0)
            l >>= 8
        }
        return [base + 55 + UInt8(lenBytes.count)] + lenBytes
    }

    /// Encode a byte string. Empty input encodes as 0x80. A single byte in
    /// [0x00, 0x7f] is its own RLP encoding (no header).
    static func encode(data: [UInt8]) -> [UInt8] {
        if data.count == 1 && data[0] < 0x80 { return data }
        return header(length: data.count, isList: false) + data
    }

    /// Encode an unsigned integer canonically (big-endian, no leading zeros;
    /// 0 encodes as the empty byte string 0x80; single bytes < 0x80 encode
    /// as themselves).
    static func encode(int: UInt64) -> [UInt8] {
        if int == 0 { return [0x80] }
        var bytes = [UInt8]()
        var v = int
        while v > 0 {
            bytes.insert(UInt8(truncatingIfNeeded: v & 0xff), at: 0)
            v >>= 8
        }
        return encode(data: bytes)
    }

    /// Encode a U256 canonically (minimal big-endian bytes).
    static func encode(u256: U256) -> [UInt8] {
        encode(data: u256.minimalBE)
    }

    /// Encode a list whose contents are already-encoded items.
    static func encodeList(contents: [UInt8]) -> [UInt8] {
        header(length: contents.count, isList: true) + contents
    }

    /// Convenience: encode a list of already-encoded items and return the bytes.
    static func list(_ items: [[UInt8]]) -> [UInt8] {
        encodeList(contents: items.reduce(into: [UInt8]()) { $0 += $1 })
    }
}

extension U256 {
    /// Minimal big-endian bytes (RLP canonical integer form); empty for zero.
    var minimalBE: [UInt8] {
        if isZero { return [] }
        let bytes = bytes32
        var start = 0
        while start < 31 && bytes[start] == 0 { start += 1 }
        return Array(bytes[start...])
    }
}