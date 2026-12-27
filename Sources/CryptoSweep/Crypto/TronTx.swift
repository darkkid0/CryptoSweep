import Foundation

/// TRON addresses: base58check with 0x41 prefix. Public key derivation uses the
/// same keccak256(x||y)[12:] as Ethereum; only the encoding differs.
enum TRONAddress {
    /// 20-byte TVM address from a public key.
    static func tvmFromPublicKey(_ pub: Secp256k1.PublicKey) -> [UInt8] {
        ETHAddress.fromPublicKey(pub)
    }

    /// 21-byte raw address (0x41 prefix + TVM address).
    static func rawAddress21(fromPublicKey pub: Secp256k1.PublicKey) -> [UInt8] {
        [0x41] + tvmFromPublicKey(pub)
    }

    static func toBase58Check(_ raw21: [UInt8]) -> String? {
        guard raw21.count == 21, raw21[0] == 0x41 else { return nil }
        return Base58.encodeCheck(payload: raw21)
    }

    /// Parse "T..." (base58check, 34 chars) or "41..." hex (42 chars).
    /// Returns the 21 raw bytes.
    static func parse(_ text: String) -> [UInt8]? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("T"), s.count == 34 {
            guard let payload = Base58.decodeCheck(s), payload.count == 21, payload[0] == 0x41 else { return nil }
            return payload
        }
        if s.count == 42, s.lowercased().hasPrefix("41"),
           let bytes = Hex.decode(s), bytes.count == 21, bytes[0] == 0x41 {
            return bytes
        }
        return nil
    }

    /// Canonical Base58Check "T..." string for any valid TRON address input ("T..." or "41...").
    static func canonical(_ text: String) -> String? {
        guard let raw21 = parse(text) else { return nil }
        return toBase58Check(raw21)
    }

    /// Hex form used inside transaction JSON payloads ("41" + 40 hex chars).
    static func hexForm(_ raw21: [UInt8]) -> String {
        Hex.encode(raw21)
    }
}

/// TRON transaction construction and signing.
///
/// Wire format (verified byte-for-byte against tronpy):
/// - `raw_data` = protobuf `Transaction.raw` with fields in ascending order:
///   ref_block_bytes(1), ref_block_hash(4), expiration(8), contract(11, repeated),
///   timestamp(14), fee_limit(18).
/// - Each contract wraps its payload in `google.protobuf.Any{type_url(1), value(2)}`.
/// - txID = sha256(raw_data); the 65-byte signature (r||s||v, RFC6979-SHA256,
///   low-s, v = recovery id) is taken over that txID digest.
enum TronTx {
    struct RefBlock: Equatable {
        let bytes: [UInt8] // ref_block_bytes (2 bytes: blockID[6..<8], lower 16 bits of block number)
        let hash: [UInt8]  // ref_block_hash (8 bytes: blockID[8..<16])

        init?(bytes: [UInt8], hash: [UInt8]) {
            guard bytes.count == 2, hash.count == 8 else { return nil }
            self.bytes = bytes
            self.hash = hash
        }

        /// Parse `RefBlock` from a 32-byte TRON `blockID`.
        /// Per java-tron/TAPOS: bytes 6..<8 are `ref_block_bytes`, bytes 8..<16 are `ref_block_hash`.
        static func fromBlockID(_ idBytes: [UInt8]) -> RefBlock? {
            guard idBytes.count == 32 else { return nil }
            return RefBlock(bytes: Array(idBytes[6..<8]), hash: Array(idBytes[8..<16]))
        }
    }

    enum Contract {
        case trxTransfer(owner: [UInt8], to: [UInt8], amountSun: UInt64)
        case trc20Transfer(owner: [UInt8], contract: [UInt8], data: [UInt8])
    }

    /// ERC/TRC-20 `transfer(address,uint256)` call data.
    static func trc20TransferData(toTvm20: [UInt8], amount: U256) -> [UInt8] {
        precondition(toTvm20.count == 20, "TRC20 recipient must be 20-byte TVM address")
        var data = Hex.decode("a9059cbb")!
        data += [UInt8](repeating: 0, count: 12) + toTvm20
        data += amount.bytes32
        return data
    }

    static func trc20TransferData(toTvm20: [UInt8], amount: UInt64) -> [UInt8] {
        trc20TransferData(toTvm20: toTvm20, amount: U256(amount))
    }

    /// `balanceOf(address)` call data.
    static func balanceOfData(ownerTvm20: [UInt8]) -> [UInt8] {
        precondition(ownerTvm20.count == 20, "TRC20 owner must be 20-byte TVM address")
        var data = Hex.decode("70a08231")!
        data += [UInt8](repeating: 0, count: 12) + ownerTvm20
        return data
    }

    /// Serialize `Transaction.raw`.
    static func rawData(contract: Contract,
                        ref: RefBlock,
                        expirationMs: UInt64,
                        timestampMs: UInt64,
                        feeLimitSun: UInt64) -> [UInt8] {
        var typeUrl: String
        var typeEnum: UInt64
        var inner: [UInt8]

        switch contract {
        case .trxTransfer(let owner, let to, let amountSun):
            precondition(owner.count == 21 && to.count == 21, "TRON addresses must be 21 bytes")
            typeUrl = "type.googleapis.com/protocol.TransferContract"
            typeEnum = 1 // ContractType.TransferContract
            inner = []
            inner += Protobuf.fieldBytes(1, owner)
            inner += Protobuf.fieldBytes(2, to)
            inner += Protobuf.fieldUInt64(3, amountSun)
        case .trc20Transfer(let owner, let contractAddress, let data):
            precondition(owner.count == 21 && contractAddress.count == 21, "TRON addresses must be 21 bytes")
            typeUrl = "type.googleapis.com/protocol.TriggerSmartContract"
            typeEnum = 31 // ContractType.TriggerSmartContract
            inner = []
            inner += Protobuf.fieldBytes(1, owner)
            inner += Protobuf.fieldBytes(2, contractAddress)
            // call_value(3) = 0 → omitted; call_token_value(5)/token_id(6) = 0 → omitted
            inner += Protobuf.fieldBytes(4, data)
        }

        // Any { type_url = 1, value = 2 }
        var any = [UInt8]()
        any += Protobuf.fieldString(1, typeUrl)
        any += Protobuf.fieldBytes(2, inner)

        // Contract { type = 1, parameter = 2, Permission_id = 5 (omitted when 0) }
        var contractMsg = [UInt8]()
        contractMsg += Protobuf.fieldUInt64(1, typeEnum)
        contractMsg += Protobuf.fieldMessage(2, any)

        // Transaction.raw — ascending field order.
        var raw = [UInt8]()
        raw += Protobuf.fieldBytes(1, ref.bytes)
        raw += Protobuf.fieldBytes(4, ref.hash)
        raw += Protobuf.fieldUInt64(8, expirationMs)
        raw += Protobuf.fieldMessage(11, contractMsg)
        raw += Protobuf.fieldUInt64(14, timestampMs)
        raw += Protobuf.fieldUInt64(18, feeLimitSun)
        return raw
    }

    /// TRON txID = sha256(raw_data).
    static func txid(rawData: [UInt8]) -> [UInt8] {
        Hashing.sha256(rawData)
    }

    /// 65-byte compact signature r||s||v over the txID digest.
    static func sign(txidDigest: [UInt8], priv: U256) -> [UInt8]? {
        guard txidDigest.count == 32 else { return nil }
        guard let sig = Secp256k1.sign(hash32: txidDigest, priv: priv), sig.recid < 2 else { return nil }
        var out = sig.r.bytes32
        out += sig.s.bytes32
        out.append(UInt8(sig.recid & 1))
        return out
    }

    /// Full signed transaction: Transaction { raw_data = 1, signature = 2 (repeated) }.
    static func fullTransaction(rawData: [UInt8], signature: [UInt8]) -> [UInt8] {
        var out = [UInt8]()
        out += Protobuf.fieldMessage(1, rawData)
        out += Protobuf.fieldBytes(2, signature)
        return out
    }

    /// Broadcast JSON body matching TRON full-node `/wallet/broadcasttransaction`
    /// (same shape tronpy sends: txID + raw_data dict + raw_data_hex + signature).
    static func broadcastJSON(contract: Contract,
                              ref: RefBlock,
                              expirationMs: UInt64,
                              timestampMs: UInt64,
                              feeLimitSun: UInt64,
                              txidHex: String,
                              rawDataHex: String,
                              signatureHex: String) -> [String: Any] {
        var valueDict: [String: Any]
        var typeString: String
        var typeUrl: String
        switch contract {
        case .trxTransfer(let owner, let to, let amountSun):
            typeString = "TransferContract"
            typeUrl = "type.googleapis.com/protocol.TransferContract"
            valueDict = [
                "owner_address": TRONAddress.hexForm(owner),
                "to_address": TRONAddress.hexForm(to),
                "amount": amountSun,
            ]
        case .trc20Transfer(let owner, let contractAddress, let data):
            typeString = "TriggerSmartContract"
            typeUrl = "type.googleapis.com/protocol.TriggerSmartContract"
            valueDict = [
                "owner_address": TRONAddress.hexForm(owner),
                "contract_address": TRONAddress.hexForm(contractAddress),
                "call_value": 0,
                "data": Hex.encode(data),
            ]
        }
        var rawDict: [String: Any] = [
            "ref_block_bytes": Hex.encode(ref.bytes),
            "ref_block_hash": Hex.encode(ref.hash),
            "expiration": expirationMs,
            "timestamp": timestampMs,
            "contract": [[
                "type": typeString,
                "parameter": ["type_url": typeUrl, "value": valueDict],
            ]],
        ]
        if feeLimitSun > 0 {
            rawDict["fee_limit"] = feeLimitSun
        }
        let body: [String: Any] = [
            "txID": txidHex,
            "raw_data": rawDict,
            "raw_data_hex": rawDataHex,
            "signature": [signatureHex],
        ]
        return body
    }
}