#if DEBUG
import Foundation

/// Temporary arithmetic debugger (removed once the core is verified).
enum DebugArith {
    static func run() {
        print("--- U256 arithmetic debug ---")

        // Constants sanity
        print("p  =", Secp256k1.p.hexString, "(len \(Secp256k1.p.hexString.count))")
        print("n  =", Secp256k1.n.hexString)
        print("Gx =", Secp256k1.g.0.hexString)

        // Small divmod cases
        let small: [(U256, U256, U256, String, UInt64)] = [
            (U256(0), U256(5), U256(3), String(repeating: "0", count: 63) + "1", 2),
            (U256(0), U256(15), U256(5), String(repeating: "0", count: 63) + "3", 0),
            (U256(0), U256(100), U256(7), String(repeating: "0", count: 63) + "e", 2),
            (U256(1), U256(0), U256(3), String(repeating: "5", count: 64), 1), // 2^256 / 3
            (U256(1), U256(0), U256(2), "8000000000000000000000000000000000000000000000000000000000000000", 0), // 2^256/2 = 2^255
            (U256(2), U256(0), U256(3), String(repeating: "a", count: 64), 2), // 2*2^256 / 3
            (U256(0), U256(hex: "ffffffffffffffff")!, U256(hex: "ffffffff")!, String(repeating: "0", count: 55) + "100000001", 0), // (2^64-1)/(2^32-1) = 2^32+1
        ]
        for (i, c) in small.enumerated() {
            let (q, r) = U256.divmodBinary(hi: c.0, lo: c.1, v: c.2)
            let okQ = q.hexString == c.3
            let okR = r == U256(c.4)
            let qMsg = okQ ? "OK" : "BAD got \(q.hexString) want \(c.3)"
            let rMsg = okR ? "OK" : "BAD got \(r.hexString) want \(String(c.4, radix: 16))"
            print("divmod#\(i): q \(qMsg) | r \(rMsg)")
        }

        // Oracle divmod case 0
        let hi = U256(hex: "9e30691c238642ea126a1e48cc11d357c30d8b7628dbd25e63b229f1c4069545")!
        let lo = U256(hex: "015c33b2df1461aaf8eb18b90074513021da8978206f5c6671e0c07e9e115e4b")!
        let v = U256(hex: "de11cc9dea959c212e9c82b1478c281d687c966c377b9aa2bb2edb20035b739a")!
        let (q, r) = U256.divmodBinary(hi: hi, lo: lo, v: v)
        print("oracle divmod q got :", q.hexString)
        print("oracle divmod q want: b65bf14b5e446f8e3505127fa37cc3736e0571550765ee1ce290e5170f1b9737")
        print("oracle divmod r got :", r.hexString)
        print("oracle divmod r want: 98c69caf4ce8d6a31e5adff07f2b91d785844388ff1be70784bcef61bcfdb235")
        // verify q*v + r == hi*2^256 + lo via multipliedFull path
        let (qvHi, qvLo) = q.multipliedFull(v)
        let (sumLo, carry) = qvLo.addingWithCarry(r)
        print("reconstruct q*v+r lo matches lo:", sumLo == lo, "carry matches hi:", carry ? qvHi.adding(U256(1)) == hi : qvHi == hi)

        // Small mulmod
        print("2*3 mod 5 =", U256(2).multipliedMod(U256(3), U256(5))?.hexString ?? "nil", "(want 1)")
        let a = U256(hex: "d76d4330f1446beab0c11fdecb91ce375bc8fbbcbde5c0994164d8399f767c46")!
        let b = U256(hex: "c6a5387777330bdbd7210dff076ce2ef87b0b125ec1d7da0a6eb8c9ebd69fe2a")!
        let m = a.multipliedMod(b, Secp256k1.p)
        print("mulmod p got :", m?.hexString ?? "nil")
        print("mulmod p want: cd683fafdff7de74a00b46a83eb978621b9b52d3b1942a29bcebda303d9d4ea0")

        // multiply(2) vs 2G
        if let aff = Secp256k1.toAffine(Secp256k1.multiply(U256(2))) {
            print("2G x:", aff.0.hexString)
            print("2G y:", aff.1.hexString)
            print("want x: c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5")
            print("want y: 1ae168fea63dc339a3c58419466ceaeef7f632653266d0e1236431a950cfe52a")
        } else {
            print("multiply(2) -> infinity?!")
        }

        // --- Base58 tracing ---
        print("--- base58 ---")
        let basic: [[UInt8]] = [
            [], [0x00], [0x01], [0x00, 0x01], Array("ab".utf8), [0x00, 0x00, 0x01],
            [0x00, 0x4a, 0x64, 0xfe, 0x56],
        ]
        for data in basic {
            let enc = Base58.encode(data)
            let dec = Base58.decode(enc)
            let decHex = dec.map { Hex.encode($0) } ?? "nil"
            print("b58 \(Hex.encode(data)) -> \(enc) back: \(decHex) rt: \(dec == data)")
        }
        let genesisHash160 = Hex.decode("62e907b15cbf27d5425399ebf6f0fb50ebb88f18")!
        let genesisAddr = Base58.encodeCheck(payload: [0x00] + genesisHash160)
        print("genesis swift:", genesisAddr)
        print("genesis want : 1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa")
        let wif = "KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn"
        if let full = Base58.decode(wif) {
            print("wif raw decode count:", full.count)
            print("wif raw:", Hex.encode(full))
            let payload = Array(full.prefix(full.count - 4))
            let checksum = Array(full.suffix(4))
            print("wif checksum match:", Array(Hashing.sha256d(payload).prefix(4)) == checksum)
        } else {
            print("wif raw decode: NIL")
        }
        let wifKey1 = Base58.encodeCheck(payload: [0x80] + [UInt8](repeating: 0, count: 31) + [0x01] + [0x01])
        print("wif(k=1) swift:", wifKey1)
        print("wif(k=1) want : KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn")

        // Timing benchmark.
        let bigKey = U256(hex: "b938451ee325faa633406bc44dc2a627940eee3cba6f875c2e84496e7857dd87")!
        let t0 = Date()
        _ = Secp256k1.publicKey(fromPrivate: bigKey)
        let t1 = Date()
        print(String(format: "publicKey(256-bit): %.3f s", t1.timeIntervalSince(t0)))
        let t2 = Date()
        _ = Secp256k1.sign(hash32: Hex.decode(String(repeating: "2", count: 64))!,
                           priv: U256(hex: String(repeating: "1", count: 64))!)
        let t3 = Date()
        print(String(format: "sign: %.3f s", t3.timeIntervalSince(t2)))
        let t4 = Date()
        _ = bigKey.multipliedMod(bigKey, Secp256k1.p)
        let t5 = Date()
        print(String(format: "one mulmod: %.6f s", t5.timeIntervalSince(t4)))
        let t6 = Date()
        _ = bigKey.invertedMod(Secp256k1.p)
        let t7 = Date()
        print(String(format: "one inverse (Fermat): %.3f s", t7.timeIntervalSince(t6)))
    }
}
#endif