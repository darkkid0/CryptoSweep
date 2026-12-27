import Foundation

/// EIP-1559 (type 2) Ethereum transaction: encoding, signing, ERC-20 helpers.
struct EthereumTx {
    var chainId: UInt64
    var nonce: UInt64
    var maxPriorityFeePerGas: UInt64
    var maxFeePerGas: UInt64
    var gasLimit: UInt64
    var to: [UInt8]        // 20 bytes
    var value: U256        // wei
    var data: [UInt8] = []

    /// The payload hashed for signing: 0x02 || rlp([chainId, nonce, maxPriority, maxFee, gas, to, value, data, accessList]).
    func signingPayload() -> [UInt8] {
        var contents = [UInt8]()
        contents += RLP.encode(int: chainId)
        contents += RLP.encode(int: nonce)
        contents += RLP.encode(int: maxPriorityFeePerGas)
        contents += RLP.encode(int: maxFeePerGas)
        contents += RLP.encode(int: gasLimit)
        contents += RLP.encode(data: to)
        contents += RLP.encode(u256: value)
        contents += RLP.encode(data: data)
        contents += RLP.encodeList(contents: []) // empty access list (0xc0)
        let body = RLP.encodeList(contents: contents)
        return [0x02] + body
    }

    /// Sign and produce the raw transaction bytes (0x02 || rlp([..., r, s, yParity])).
    func signedRaw(privateKey: U256) -> [UInt8]? {
        guard to.count == 20 else { return nil }
        let payload = signingPayload()
        let hash = Hashing.keccak256(payload)
        guard let sig = Secp256k1.sign(hash32: hash, priv: privateKey), sig.recid < 2 else { return nil }
        var contents = [UInt8]()
        contents += RLP.encode(int: chainId)
        contents += RLP.encode(int: nonce)
        contents += RLP.encode(int: maxPriorityFeePerGas)
        contents += RLP.encode(int: maxFeePerGas)
        contents += RLP.encode(int: gasLimit)
        contents += RLP.encode(data: to)
        contents += RLP.encode(u256: value)
        contents += RLP.encode(data: data)
        contents += RLP.encodeList(contents: []) // access list
        // EIP-1559 signature field order: yParity, r, s.
        contents += RLP.encode(int: UInt64(sig.recid & 1))
        contents += RLP.encode(u256: sig.r)
        contents += RLP.encode(u256: sig.s)
        let body = RLP.encodeList(contents: contents)
        return [0x02] + body
    }

    /// Estimated fee in wei for this tx at the given max fee.
    var maxFeeWei: U256 {
        U256(gasLimit).multipliedFull(U256(maxFeePerGas)).1
    }
}

/// ERC-20 call data builders.
enum ERC20 {
    static func transferData(to: [UInt8], amount: U256) -> [UInt8] {
        precondition(to.count == 20, "ERC20 recipient must be 20 bytes")
        var data = Hex.decode("a9059cbb")!
        data += pad32(to)
        data += pad32(amount.bytes32)
        return data
    }

    static func balanceOfData(owner: [UInt8]) -> [UInt8] {
        precondition(owner.count == 20, "ERC20 owner must be 20 bytes")
        var data = Hex.decode("70a08231")!
        data += pad32(owner)
        return data
    }

    private static func pad32(_ bytes: [UInt8]) -> [UInt8] {
        precondition(bytes.count <= 32)
        return [UInt8](repeating: 0, count: 32 - bytes.count) + bytes
    }
}