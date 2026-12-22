import Foundation

/// Minimal protobuf (proto3) writer for TRON transactions.
///
/// Implements only what TRON needs: varint fields and length-delimited fields,
/// with proto3 default-value omission (zero scalars, empty bytes/strings are
/// not serialized). Fields must be appended in ascending field-number order to
/// match canonical protobuf serialization byte-for-byte.
enum Protobuf {
    static func varint(_ value: UInt64) -> [UInt8] {
        var v = value
        var out = [UInt8]()
        repeat {
            var byte = UInt8(v & 0x7f)
            v >>= 7
            if v != 0 { byte |= 0x80 }
            out.append(byte)
        } while v != 0
        return out
    }

    private static func tag(_ field: Int, wireType: Int) -> [UInt8] {
        varint(UInt64(field) << 3 | UInt64(wireType))
    }

    /// varint field; omitted when value == 0 (proto3 semantics).
    static func fieldUInt64(_ field: Int, _ value: UInt64) -> [UInt8] {
        value == 0 ? [] : tag(field, wireType: 0) + varint(value)
    }

    /// Length-delimited field (bytes / string / embedded message); omitted when empty.
    static func fieldBytes(_ field: Int, _ value: [UInt8]) -> [UInt8] {
        value.isEmpty ? [] : tag(field, wireType: 2) + varint(UInt64(value.count)) + value
    }

    static func fieldString(_ field: Int, _ value: String) -> [UInt8] {
        fieldBytes(field, Array(value.utf8))
    }

    /// Embedded message field (always emitted when `present`).
    static func fieldMessage(_ field: Int, _ encoded: [UInt8], present: Bool = true) -> [UInt8] {
        present ? tag(field, wireType: 2) + varint(UInt64(encoded.count)) + encoded : []
    }
}