import Foundation

/// Bitcoin transaction primitives: UTXO, serialization (legacy + segwit),
/// legacy and BIP-143 sighashes, DER signature encoding, input signing.

struct BTCUTXO {
    /// 32 bytes in serialization order (little-endian, as it appears in raw txs).
    let txidRaw: [UInt8]
    let vout: UInt32
    let valueSats: UInt64
    let height: Int? // nil = unconfirmed

    /// Explorer-style (reversed) txid hex.
    var txidHex: String { Hex.encode(txidRaw.reversed()) }

    static func fromDisplayHex(_ hex: String, vout: UInt32, valueSats: UInt64, height: Int? = nil) -> BTCUTXO? {
        guard let raw = Hex.decode(hex), raw.count == 32 else { return nil }
        return BTCUTXO(txidRaw: Array(raw.reversed()), vout: vout, valueSats: valueSats, height: height)
    }
}

struct TxOut {
    var valueSats: UInt64
    var scriptPubKey: [UInt8]
}

struct TxIn {
    var prevTxidRaw: [UInt8] // 32 bytes, serialization order
    var prevVout: UInt32
    var scriptSig: [UInt8]
    var sequence: UInt32
    var witness: [[UInt8]] // empty when not segwit-signed
}

struct Transaction {
    var version: Int32 = 1
    var inputs: [TxIn] = []
    var outputs: [TxOut] = []
    var lockTime: UInt32 = 0

    var hasWitness: Bool { inputs.contains { !$0.witness.isEmpty } }

    static func varint(_ n: UInt64) -> [UInt8] {
        if n < 0xfd { return [UInt8(n)] }
        if n <= 0xffff { return [0xfd, UInt8(truncatingIfNeeded: n & 0xff), UInt8(truncatingIfNeeded: n >> 8)] }
        if n <= 0xffffffff {
            return [0xfe] + [UInt8(truncatingIfNeeded: n & 0xff), UInt8(truncatingIfNeeded: n >> 8),
                             UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 24)]
        }
        return [0xff] + [UInt8(truncatingIfNeeded: n & 0xff), UInt8(truncatingIfNeeded: n >> 8),
                         UInt8(truncatingIfNeeded: n >> 16), UInt8(truncatingIfNeeded: n >> 24),
                         UInt8(truncatingIfNeeded: n >> 32), UInt8(truncatingIfNeeded: n >> 40),
                         UInt8(truncatingIfNeeded: n >> 48), UInt8(truncatingIfNeeded: n >> 56)]
    }

    private static func le32(_ v: UInt32) -> [UInt8] {
        [UInt8(truncatingIfNeeded: v & 0xff), UInt8(truncatingIfNeeded: v >> 8 & 0xff),
         UInt8(truncatingIfNeeded: v >> 16 & 0xff), UInt8(truncatingIfNeeded: v >> 24 & 0xff)]
    }

    private static func le64(_ v: UInt64) -> [UInt8] {
        (0..<8).map { UInt8(truncatingIfNeeded: v >> UInt64(8 * $0) & 0xff) }
    }

    /// Base serialization without witness data.
    func serializeLegacy() -> [UInt8] {
        var out = Transaction.le32(UInt32(bitPattern: version))
        out += Transaction.varint(UInt64(inputs.count))
        for input in inputs {
            out += input.prevTxidRaw
            out += Transaction.le32(input.prevVout)
            out += Transaction.varint(UInt64(input.scriptSig.count))
            out += input.scriptSig
            out += Transaction.le32(input.sequence)
        }
        out += Transaction.varint(UInt64(outputs.count))
        for output in outputs {
            out += Transaction.le64(output.valueSats)
            out += Transaction.varint(UInt64(output.scriptPubKey.count))
            out += output.scriptPubKey
        }
        out += Transaction.le32(lockTime)
        return out
    }

    /// Full serialization per BIP-141: marker/flag after the version, legacy
    /// inputs, outputs, then the per-input witness section, then locktime.
    func serialize() -> [UInt8] {
        guard hasWitness else { return serializeLegacy() }
        var out = Transaction.le32(UInt32(bitPattern: version))
        out += [0x00, 0x01] // marker + flag
        out += Transaction.varint(UInt64(inputs.count))
        for input in inputs {
            out += input.prevTxidRaw
            out += Transaction.le32(input.prevVout)
            out += Transaction.varint(UInt64(input.scriptSig.count))
            out += input.scriptSig
            out += Transaction.le32(input.sequence)
        }
        out += Transaction.varint(UInt64(outputs.count))
        for output in outputs {
            out += Transaction.le64(output.valueSats)
            out += Transaction.varint(UInt64(output.scriptPubKey.count))
            out += output.scriptPubKey
        }
        // Witness section: one stack per input, after the outputs.
        for input in inputs {
            out += Transaction.varint(UInt64(input.witness.count))
            for item in input.witness {
                out += Transaction.varint(UInt64(item.count))
                out += item
            }
        }
        out += Transaction.le32(lockTime)
        return out
    }

    /// txid (sha256d of legacy serialization), serialization order.
    var txidRaw: [UInt8] { Hashing.sha256d(serializeLegacy()) }

    /// Explorer-style txid hex (reversed).
    var txidHex: String { Hex.encode(txidRaw.reversed()) }
}

/// Common Bitcoin script builders.
enum BitcoinScript {
    /// P2PKH scriptPubKey: OP_DUP OP_HASH160 <20> OP_EQUALVERIFY OP_CHECKSIG
    static func p2pkh(hash160: [UInt8]) -> [UInt8] {
        [0x76, 0xa9, 0x14] + hash160 + [0x88, 0xac]
    }

    /// Native P2WPKH scriptPubKey: OP_0 <20>
    static func p2wpkh(hash160: [UInt8]) -> [UInt8] {
        [0x00, 0x14] + hash160
    }

    /// Native P2WSH scriptPubKey: OP_0 <32>
    static func p2wsh(scriptHash32: [UInt8]) -> [UInt8] {
        precondition(scriptHash32.count == 32)
        return [0x00, 0x20] + scriptHash32
    }

    /// Taproot P2TR scriptPubKey: OP_1 <32>
    static func p2tr(outputKey32: [UInt8]) -> [UInt8] {
        precondition(outputKey32.count == 32)
        return [0x51, 0x20] + outputKey32
    }

    /// P2SH scriptPubKey: OP_HASH160 <20> OP_EQUAL
    static func p2sh(scriptHash: [UInt8]) -> [UInt8] {
        [0xa9, 0x14] + scriptHash + [0x87]
    }

    /// BIP-143 scriptCode for witness-v0 key spends (P2WPKH and P2SH-P2WPKH
    /// both use the P2PKH script of the pubkey hash).
    static func witnessV0ScriptCode(pubkeyHash160: [UInt8]) -> [UInt8] {
        p2pkh(hash160: pubkeyHash160)
    }
}

enum BitcoinTx {
    /// DER-encode an ECDSA signature (without trailing sighash byte).
    static func derSignature(r: U256, s: U256) -> [UInt8] {
        func derInteger(_ v: U256) -> [UInt8] {
            var bytes = v.bytes32
            var start = 0
            while start < 31 && bytes[start] == 0 { start += 1 }
            bytes = Array(bytes[start...])
            if bytes[0] & 0x80 != 0 {
                bytes.insert(0x00, at: 0)
            }
            return [0x02, UInt8(bytes.count)] + bytes
        }
        let body = derInteger(r) + derInteger(s)
        return [0x30, UInt8(body.count)] + body
    }

    /// Minimal data push for scriptSig.
    static func push(_ data: [UInt8]) -> [UInt8] {
        precondition(data.count < 0x4c, "use OP_PUSHDATA for larger items")
        return [UInt8(data.count)] + data
    }

    /// Legacy (pre-segwit) SIGHASH_ALL style digest.
    static func legacySighash(tx: Transaction, inputIndex: Int, scriptPubKey: [UInt8], sighashType: UInt32 = 1) -> [UInt8] {
        var modified = tx
        for i in modified.inputs.indices {
            modified.inputs[i].scriptSig = (i == inputIndex) ? scriptPubKey : []
            modified.inputs[i].witness = []
        }
        var ser = modified.serializeLegacy()
        ser += Transaction.le32Public(sighashType)
        return Hashing.sha256d(ser)
    }

    /// BIP-143 digest for witness-v0 inputs (supports all standard sighash flags).
    static func bip143Sighash(tx: Transaction, inputIndex: Int, scriptCode: [UInt8], amountSats: UInt64, sighashType: UInt32 = 1) -> [UInt8] {
        let anyoneCanPay = sighashType & 0x80 != 0
        let isNone = (sighashType & 0x1f) == 0x02
        let isSingle = (sighashType & 0x1f) == 0x03
        let zeroHash = [UInt8](repeating: 0, count: 32)

        var data = [UInt8]()
        data += Transaction.le32Public(UInt32(bitPattern: tx.version))

        if !anyoneCanPay {
            var outpoints = [UInt8]()
            for input in tx.inputs {
                outpoints += input.prevTxidRaw
                outpoints += Transaction.le32Public(input.prevVout)
            }
            data += Hashing.sha256d(outpoints)
        } else {
            data += zeroHash
        }

        if !anyoneCanPay && !isNone && !isSingle {
            var sequences = [UInt8]()
            for input in tx.inputs {
                sequences += Transaction.le32Public(input.sequence)
            }
            data += Hashing.sha256d(sequences)
        } else {
            data += zeroHash
        }

        let input = tx.inputs[inputIndex]
        data += input.prevTxidRaw
        data += Transaction.le32Public(input.prevVout)
        data += Transaction.varint(UInt64(scriptCode.count))
        data += scriptCode
        data += Transaction.le64Public(amountSats)
        data += Transaction.le32Public(input.sequence)

        if !isNone && !isSingle {
            var outputsData = [UInt8]()
            for output in tx.outputs {
                outputsData += Transaction.le64Public(output.valueSats)
                outputsData += Transaction.varint(UInt64(output.scriptPubKey.count))
                outputsData += output.scriptPubKey
            }
            data += Hashing.sha256d(outputsData)
        } else if isSingle && inputIndex < tx.outputs.count {
            let output = tx.outputs[inputIndex]
            var singleOut = Transaction.le64Public(output.valueSats)
            singleOut += Transaction.varint(UInt64(output.scriptPubKey.count))
            singleOut += output.scriptPubKey
            data += Hashing.sha256d(singleOut)
        } else {
            data += zeroHash
        }

        data += Transaction.le32Public(tx.lockTime)
        data += Transaction.le32Public(sighashType)
        return Hashing.sha256d(data)
    }

    /// Sign every input of a sweep transaction. All inputs must spend from the
    /// same address (same key). `utxos` must be parallel to `tx.inputs`.
    /// Uncompressed public keys are only valid for legacy P2PKH inputs.
    static func signInputs(tx: Transaction,
                           privateKey: U256,
                           publicKey: Secp256k1.PublicKey,
                           utxos: [BTCUTXO],
                           addressType: BTCAddressType,
                           compressed: Bool = true) -> Transaction? {
        guard utxos.count == tx.inputs.count, !tx.inputs.isEmpty else { return nil }
        if !compressed && addressType != .p2pkh { return nil }
        let pubBytes = compressed ? publicKey.compressed() : publicKey.uncompressed()
        let pubkeyHash = Hashing.hash160(pubBytes)
        var signed = tx
        for (i, input) in tx.inputs.enumerated() {
            let utxo = utxos[i]
            guard utxo.txidRaw == input.prevTxidRaw, utxo.vout == input.prevVout else { return nil }
            switch addressType {
            case .p2pkh:
                let script = BitcoinScript.p2pkh(hash160: pubkeyHash)
                let sighash = legacySighash(tx: tx, inputIndex: i, scriptPubKey: script)
                guard let sig = Secp256k1.sign(hash32: sighash, priv: privateKey) else { return nil }
                let derWithHashType = derSignature(r: sig.r, s: sig.s) + [0x01]
                signed.inputs[i].scriptSig = push(derWithHashType) + push(pubBytes)
                signed.inputs[i].witness = []
            case .p2wpkh, .p2shP2wpkh:
                let scriptCode = BitcoinScript.witnessV0ScriptCode(pubkeyHash160: pubkeyHash)
                let sighash = bip143Sighash(tx: tx, inputIndex: i, scriptCode: scriptCode, amountSats: utxo.valueSats)
                guard let sig = Secp256k1.sign(hash32: sighash, priv: privateKey) else { return nil }
                let derWithHashType = derSignature(r: sig.r, s: sig.s) + [0x01]
                if addressType == .p2shP2wpkh {
                    // scriptSig pushes the redeem script (0x00 0x14 <hash160>)
                    signed.inputs[i].scriptSig = push(BitcoinScript.p2wpkh(hash160: pubkeyHash))
                } else {
                    signed.inputs[i].scriptSig = []
                }
                signed.inputs[i].witness = [derWithHashType, pubBytes]
            }
        }
        return signed
    }
}

// Little-endian helpers exposed for tests.
extension Transaction {
    static func le32Public(_ v: UInt32) -> [UInt8] { le32(v) }
    static func le64Public(_ v: UInt64) -> [UInt8] { le64(v) }
}