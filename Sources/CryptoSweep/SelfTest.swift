import Foundation

/// Offline self-test for the cryptography core. Every expected value below was
/// generated/verified against independent implementations (Python hashlib /
/// pycryptodome / eth-keys / the bitcoin/bips official test vectors).
enum SelfTest {
    private static var passed = 0
    private static var failed: [String] = []

    static func run() -> Bool {
        print("CryptoSweep 密码学核心自检")
        testU256()
        testHashing()
        testHMAC()
        testPBKDF2()
        testSecp256k1()
        testECDSA()
        testEncodings()
        testBIP32()
        testBIP39()
        testBTCAddresses()
        testETHAndTx()
        testBitcoinTx()
        testTRON()
        testWalletGeneration()
        print("")
        if failed.isEmpty {
            print("✅ 全部通过：\(passed) 项检查")
            return true
        }
        print("❌ 失败 \(failed.count) / \(passed + failed.count)：")
        for f in failed { print("  - \(f)") }
        return false
    }

    // MARK: - Harness

    private static func expect(_ condition: Bool, _ name: String) {
        if condition {
            passed += 1
        } else {
            failed.append(name)
            print("  FAIL: \(name)")
        }
    }

    private static func expectHex(_ actual: String, _ expected: String, _ name: String) {
        expect(actual.lowercased() == expected.lowercased(), "\(name)\n      got:  \(actual)\n      want: \(expected)")
    }

    /// Deterministic pseudo-random message used across hash vectors.
    private static func testMessage(_ length: Int) -> [UInt8] {
        (0..<length).map { UInt8(($0 * 37 + 11) % 251) }
    }

    // MARK: - U256

    private static func testU256() {
        let h = "d76d4330f1446beab0c11fdecb91ce375bc8fbbcbde5c0994164d8399f767c46"
        let a = U256(hex: h)!
        expectHex(a.hexString, h, "U256 hex round-trip")
        expect(a.bytes32.count == 32, "U256 bytes32 length")
        expect(U256(bytes32BE: a.bytes32) == a, "U256 bytes32 round-trip")
        expect(U256(hex: "0x0000000000000000000000000000000000000000000000000000000000000001") == U256(1), "U256 hex 0x prefix + leading zeros")
        expect(U256(hex: "zz") == nil, "U256 rejects invalid hex")

        // (2^128)^2 = 2^256 -> (hi = 1, lo = 0)
        let two128 = U256(hex: "0000000000000000000000000000000100000000000000000000000000000000")!
        let (hi, lo) = two128.multipliedFull(two128)
        expect(hi == U256(1) && lo.isZero, "U256 multiply: 2^128 squared")

        // Addition carry / subtraction borrow
        let maxU = U256(hex: "ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")!
        let (sum, carry) = maxU.addingWithCarry(U256(1))
        expect(carry && sum.isZero, "U256 addition overflow")
        let (diff, borrow) = U256.zero.subtractingWithBorrow(U256(1))
        expect(borrow && diff == maxU, "U256 subtraction underflow")

        let p = Secp256k1.p
        let n = Secp256k1.n

        // Oracle vectors: (a*b) mod p, a^-1 mod p
        let modPVectors: [(String, String, String, String)] = [
            ("d76d4330f1446beab0c11fdecb91ce375bc8fbbcbde5c0994164d8399f767c46",
             "c6a5387777330bdbd7210dff076ce2ef87b0b125ec1d7da0a6eb8c9ebd69fe2a",
             "cd683fafdff7de74a00b46a83eb978621b9b52d3b1942a29bcebda303d9d4ea0",
             "a78dc12d61385cc5a1b9cb68e97263c9ebe237b8a22ce121d927dd135a9ddce0"),
            ("2a9eba0cdf561d802a759159fb7ff337f5cae3bf3729c619c60a3cab359eeefc",
             "a02fdaa1ad864c44e049548e8a0a8c9632ea6928f6236bf2504b74ba4a0fe75e",
             "051d9ffe964b484efb803e25653c50e88dd942585f760d04aaf928f454b9e0be",
             "cbf8d9061d8f7d2ec7ef30a1331e95e6d5deb4140aa93c93248d822a058605f1"),
            ("f3001cee05da8467f06313fff9a01fe8419521fe0e979cf32d1634b4b4653253",
             "6b384309c9a937a68c8f95ef04a012e8677fd139d84a1d3a5b8e8fb2bff29102",
             "dec4519a323ad40a253e957df0bb4b6c4d8a8b8d60f5adee51c0fbba543770d6",
             "cef191a7a90d85a571a6012690c76fadfaf364736883fa66509a137292c886e2"),
        ]
        for (i, v) in modPVectors.enumerated() {
            let av = U256(hex: v.0)!
            let bv = U256(hex: v.1)!
            expect(av.multipliedMod(bv, p)?.hexString == v.2, "U256 mulmod p #\(i)")
            expect(av.invertedMod(p)?.hexString == v.3, "U256 inverse mod p #\(i)")
            // Fermat's little theorem: a^(p-1) ≡ 1 (mod p)
            let pm1 = p.subtracting(U256(1))
            expect(U256.powmod(av, pm1, p) == U256.one, "U256 Fermat a^(p-1)=1 #\(i)")
            // associativity: (a*b)*c ≡ a*(b*c)
            if let ab = av.multipliedMod(bv, p), let abc = ab.multipliedMod(av, p),
               let bc = bv.multipliedMod(av, p), let bac = av.multipliedMod(bc, p) {
                expect(abc == bac, "U256 mulmod associativity #\(i)")
            }
        }

        let modNVectors: [(String, String, String)] = [
            ("5f2dd97f1cfb10f62827688de6a16a3b0d464138a62332553fc1ea36f17fd375",
             "3fd4235992edcf451a1afe878b33e968617959ce3f1f65a8de5271007814e8a3",
             "014bfaafb06a8180a0c140f3e023ca8b4a503e304d186dfb387c00ed05c72807"),
            ("f7108e96f770c2263266aa3bb0cde917f7f35634f0e3cd972e81d66d346c6e2c",
             "ef901b932a7c18806a3753915c76f18a0585a01c4c7d6df0621aef57e4cc4133",
             "21cfc06376a02e4321e213a9c3facdc49848c5014843a9196d9ccf98f8be20bd"),
            ("b52fa53c0bf64ef773ec28d00252f615d75b1e249419cf4d60597bdc5dbe440a",
             "3eff8b3fc177f1131e782196324f3e81f453324ef486ab739faba8272e50bd4f",
             "cc37490b5173b5d65726e40ffa43b38ac812c5e5ba65ca8d4755fe3351ec4cf0"),
        ]
        for (i, v) in modNVectors.enumerated() {
            let av = U256(hex: v.0)!
            let bv = U256(hex: v.1)!
            expect(av.multipliedMod(bv, n)?.hexString == v.2, "U256 mulmod n #\(i)")
        }

        let divmodVectors: [(String, String, String, String, String)] = [
            ("9e30691c238642ea126a1e48cc11d357c30d8b7628dbd25e63b229f1c4069545",
             "015c33b2df1461aaf8eb18b90074513021da8978206f5c6671e0c07e9e115e4b",
             "de11cc9dea959c212e9c82b1478c281d687c966c377b9aa2bb2edb20035b739a",
             "b65bf14b5e446f8e3505127fa37cc3736e0571550765ee1ce290e5170f1b9737",
             "98c69caf4ce8d6a31e5adff07f2b91d785844388ff1be70784bcef61bcfdb235"),
            ("5af84e6b4f59672710e6d8e6568068b9b52a43abad8d194a9892139600ddb74d",
             "78f845f57b3120df2f4d4c8650d7d13fb24891917b121dc54e5a3a26d18a669a",
             "960d5a8f9a656aafd14125844d25deb354f46a6910acff0043892dfc254cb865",
             "9b338f2f88dc99d098cb0f2c44272676b10fe65374500a5c67a65cf527e92e8a",
             "6a5d271a7424d0f6e8ca5a1743f76515a071594f48cf59ae82c8b9f2b61fda28"),
            ("c7eec61bbf9703c096fabb7b1ba95a54767d5274c68deb5d403a960a8652dbd0",
             "fa749692f21ff5eb6ed78f5d0960afe94bbdbb01dc14ed575e0730b3cc170c31",
             "e488b6c85ad3ba328332f05a5829681876531737f129c8c6d1ca4dc4edfde417",
             "dff615dbf66f0a73e90d0d001e8caac8735462edb1a55e04248c7f869a4a3296",
             "ddcc4851d7bcc75403e523132c75d5041c7705737f87d82e7c94d530fe20e8b7"),
        ]
        for (i, v) in divmodVectors.enumerated() {
            let hiV = U256(hex: v.0)!
            let loV = U256(hex: v.1)!
            let dv = U256(hex: v.2)!
            let (q, r) = U256.divmodBinary(hi: hiV, lo: loV, v: dv)
            expect(q.hexString == v.3, "U256 divmod q #\(i)")
            expect(r.hexString == v.4, "U256 divmod r #\(i)")
        }
    }

    // MARK: - Hashing

    private static func testHashing() {
        // (length, sha256, sha512, ripemd160, keccak256) — Python hashlib /
        // pycryptodome reference outputs for message = bytes[(i*37+11) % 251].
        let vectors: [(Int, String, String, String, String)] = [
            (0,
             "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
             "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e",
             "9c1185a5c5e9fc54612808977ee8f548b2258d31",
             "c5d2460186f7233c927e7db2dcc703c0e500b653ca82273b7bfad8045d85a470"),
            (1,
             "e7cf46a078fed4fafd0b5e3aff144802b853f8ae459a4f0c14add3314b7cc3a6",
             "527cff2b6fdfbc0f54fe092b17d6d8c7e22500242635fa56981e85a64da6ce8a12a3a66cf69fd48f588bcba9bad141b8e351a0cdd4925ae57289933eec1fc153",
             "e257e7861ba1b82bdcff75ff2bb1613d83b797bd",
             "60811857dd566889ff6255277d82526f2d9b3bbcb96076be22a5860765ac3d06"),
            (3,
             "b39fad1a1075f64570b3226d339ea818f9c66ecd2f1c59fd8b9c5a32b54c513f",
             "b634899da10b86dd03ad5e7cef4279fa2addbc82a4fdc782c99d95d776ceec8777201d4acdf259e9f935fa43ff71ac7e7317220734b9f43bd9192c8bdf46ac8c",
             "16aa9ef587ba6eafb263a947382cd0e8ee5b390c",
             "873b9e9b393ac5cc7f91818e7ff97dcbfddc2bb555d6933229115dc1f1c1d5ca"),
            (55,
             "d643d8ca488d0db0668617a149d6fd5485e54f53726f9711b95c464ed252e43e",
             "f5ccb0edbe3de6e573f3d89cba6b900c8202ff4326d98d22152b018c3d9fce41abc0c46737ea4eda29ae83ca829e9207b356d4c2cf0757921901e6b42c403b36",
             "bde4f1f65ccbb391cef9d72005d82188880552af",
             "eb9379fe683d2149dc3853eb2a30d523b0a54b740279d3c0e4b64099f0592db6"),
            (56,
             "c1c8aa7589f4b1f5f6c31798938334105600796f00c7a250eed9d21697307010",
             "1eb2dbf33daaf58959047eac28719dc406b30dc5af7f6b2554eface25a15a5505b8f4bc82085021d1758480f6a63ce1b40bc4038f9254206c31f4c69066e24a2",
             "66f138f34aa01e44ff900d0668f5b3fb7547331a",
             "8505617224cea2a63de869ae7a320ed0100c753088b95d71e3adfb57a1baea9e"),
            (63,
             "29aedc46471a4185c66f4dc4de21bb2ff1d7cc079e55acecd048df754c248ab6",
             "57600240fb963da9eaf238e5fe48e809c84312f8ccb62f3940a243b77d22ceecd5d67f3269734b2772b3da54820e394bf99b2eade1fd28b56e8c274e50e17271",
             "984036149ae8a30c2413cddd0f0a60e2e35f1732",
             "6edf42d3b64398dc0bb938a9f40c566198bbfe60dfbc0e1f585dbd4829f406bc"),
            (64,
             "4eb13c2833fb1abb469f21b7e81763071474c2c2d0b8219c316c4c0af0ea587f",
             "a5cdbccb11bd5327f7098c44a27692f322855da56cb1d15c2eafcd2097103f3464b65c5a905c63f31be04feedd7bb58c9e5b8fafe106be6807fd156975f4644f",
             "d543eb8cc0e9f430c83fcdc240c515b6ad7a8dc0",
             "c0c9a25d936ba86c710ba0c281104d356c25053ad54919777bc08d4b2418e1a4"),
            (65,
             "4fc7aade0732624e8380f1c9c37d6a277269e9beab232b1b33108f5f5446fb04",
             "2444fac5dcfee561ec49f68614e587e3d7cd7478a563508dc2395eaa056d4ed972e94a3301417ae1e8cc44aaaf2a9c63431555d24be83a0153783a823b5e3d69",
             "5882de833c4308ffc9143dbcbca49d4de767b4c6",
             "8dd903765e982048d780e19206c8290b089b0c6347e0d60522f9b3d7ec7fb191"),
            (111,
             "0979f22b1527a46c75e30ace66f20f4904c36d81808160e1ee87e1e64cdae4af",
             "c4f3fd5468626b86762872f178166dbc6e3a9ecc8377ca004835c3f3b8bb194ad8f32734bd38ca5121b7a59c02b73c3725e9fbbb6077e9165e41b9be2ac6fe67",
             "4477d81acc287d60280682f16789c4f9200187e2",
             "2323dbff73e861152c40322d32df1ba23c6f33f4250b895e5bd470f7abd42aa0"),
            (112,
             "d28baae5c43bc7d7be466a04097d5c421cf005f2cc3742de556fc27fd8ee1692",
             "6835411227e2c48cf197ee3aa13519e2c27661bfd7827f9def3654e526ff0f78329965eed854b842a9700b7c7476ec755327d4406a9b4bb1417f427745be1139",
             "f0201630a045ea71f43c85ea2e7bb9aa930f3192",
             "1dbd8e8b09b32617ed5358de4fc7c37a4cf8c1ee904a47f3787395c6f996e4f5"),
            (127,
             "eacbfdbc9440ae0e4aaba1920e19f0be8dc8815a84e1d72243299039606fab19",
             "caaa696a31c1f7ff199b16380a3ce8a8cfe21711e4ebffeeb40645f3ea54cdaed582f35294551e9f806423fa051fde8368f460b522efdd35feac5246769a19ba",
             "ac76c294e24a9403f47a3b5f4c69a4aedd7b3e8e",
             "c54a5f662d64e6e6eaa3d6461bef5dc7c4f3d69343a96b759b8acd32757334c1"),
            (128,
             "bb5eb7b4ddfd6804dea38ff8d0fc7493d15cf875651edc3ef55c3350dc5b7d3c",
             "1004a13de6c2e4338f3dd2ec6e12a95767ea9a83b805ae1426a155802ba2e4296f53b1a2f35aa4ae5e776c23cef256a80f4c0a4ab1f1a85ae1fcdab843440e1f",
             "6197e2453dd65accf345f9a2a60116c03c41ea18",
             "d38793f5c1499969e8048668f8f75959fd091f1ddcbade65e2349a4cc21314b8"),
            (135,
             "bff2bb6cd3661ba252a165c1347047086f788ebebfff7326dab131f8971da9a1",
             "09b08564eda32b6ec46871c16a2a2da4373ee89bc59febb46a64f573c8b575fbf7716a88c9b74f250770a6cff9d56e966b7aa5438d72a710afa948ff64700ba9",
             "bbaf79b533a0d84b0a68080b960c69a3bfb81c68",
             "8a5bed0d848e16ef633f80ea19c51840bcf2f9193cadc6d2c2fc1bc92436669d"),
            (136,
             "48b8c03fa9e85e11debe7be5cb1af6756abaafe505331ffa1a8dfc6f12069e31",
             "f8c6d62033b7848824feda7d1eb3256d11500429d1f668ba01d96f7b444bd42499b967c6c85f264d62d78a779478c8ecb8c73807421bcd5425e9fe458880a77c",
             "2a318beb514fc6cb39118e5751802a80af8b2e3d",
             "c655279d3fc952789c46855988e583a06a593a0502f07d90dfdc292f848532d1"),
            (137,
             "2730feebdd10ced3d7e706f02b4538dde085a271a239de301922c8682347efa7",
             "ea05a30a616b14b34d0344589eff828622b08e2136f37bc98990fe41fa294029d297a00974bcd64c92e20819b56d27683b80bac0a00b6bf78571b966e22b525c",
             "1cb1e7ec82ee0492526d4c533fe864aa48efc7c4",
             "69fb44f3e5788caeb59970a01c082baa7ec3de1e1c7dfff32a92f7bc29a39118"),
            (200,
             "e6aa32b959de1e2c0b59be14dc034c06d324b8fb74191d6e50cd3d83d2643a39",
             "963a8e996e2c39533cf84e0022a13feac778019f11fa7f71cc8d09586d5c4c4d3b7685f78c2d3d8b10ff53b3227e16a7ecae05a27bb3cc0a9e1a4788dfb412fe",
             "46e4f0ef19039d756cc1f20ee05905a6377c2303",
             "9633c108435109c6e0071aed1be7cd3281ad47230b3241196ef73df8862a7ad3"),
        ]
        for v in vectors {
            let msg = testMessage(v.0)
            expectHex(Hex.encode(Hashing.sha256(msg)), v.1, "sha256(len=\(v.0))")
            expectHex(Hex.encode(Hashing.sha512(msg)), v.2, "sha512(len=\(v.0))")
            expectHex(Hex.encode(Hashing.ripemd160(msg)), v.3, "ripemd160(len=\(v.0))")
            expectHex(Hex.encode(Hashing.keccak256(msg)), v.4, "keccak256(len=\(v.0))")
        }

        // Known answers
        expectHex(Hex.encode(Hashing.sha256(Array("abc".utf8))), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "sha256('abc')")
        expectHex(Hex.encode(Hashing.sha512(Array("abc".utf8))), "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f", "sha512('abc')")
        expectHex(Hex.encode(Hashing.keccak256(Array("abc".utf8))), "4e03657aea45a94fc7d47ba826c8d667c0d1e6e33a64a036ec44f58fa12d6c45", "keccak256('abc')")
        expectHex(Hex.encode(Hashing.sha256d(Array("abc".utf8))), Hex.encode(Hashing.sha256(Hashing.sha256(Array("abc".utf8)))), "sha256d consistency")
    }

    // MARK: - HMAC

    private static func testHMAC() {
        let fox = Array("The quick brown fox jumps over the lazy dog".utf8)
        expectHex(
            Hex.encode(Hashing.hmacSHA256(key: Array("key".utf8), data: fox)),
            "f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8",
            "hmac-sha256(key, fox)"
        )
        expectHex(
            Hex.encode(Hashing.hmacSHA256(key: [UInt8](repeating: 0x0b, count: 20), data: Array("Hi There".utf8))),
            "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7",
            "hmac-sha256 RFC423 case 1"
        )
        expectHex(
            Hex.encode(Hashing.hmacSHA512(key: Array("key".utf8), data: fox)),
            "b42af09057bac1e2d41708e48a902e09b5ff7f12ab428a4fe86653c73dd248fb82f948a549f7b791a5b41915ee4d1ec3935357e4e2317250d0372afa2ebeeb3a",
            "hmac-sha512(key, fox)"
        )
    }

    // MARK: - PBKDF2

    private static func testPBKDF2() {
        expectHex(
            Hex.encode(Hashing.pbkdf2SHA512(password: Array("password".utf8), salt: Array("salt".utf8), iterations: 1, keyLength: 64)),
            "867f70cf1ade02cff3752599a3a53dc4af34c7a669815ae5d513554e1c8cf252c02d470a285a0501bad999bfe943c08f050235d7d68b1da55e63f73b60a57fce",
            "pbkdf2-sha512 (password, salt, 1, 64)"
        )
        expectHex(
            Hex.encode(Hashing.pbkdf2SHA512(password: Array("password".utf8), salt: Array("salt".utf8), iterations: 4096, keyLength: 64)),
            "d197b1b33db0143e018b12f3d1d1479e6cdebdcc97c5c0f87f6902e072f457b5143f30602641b3d55cd335988cb36b84376060ecd532e039b742a239434af2d5",
            "pbkdf2-sha512 (password, salt, 4096, 64)"
        )
    }

    // MARK: - secp256k1

    private static func onCurve(_ pub: Secp256k1.PublicKey) -> Bool {
        let p = Secp256k1.p
        guard let xx = pub.x.multipliedMod(pub.x, p) else { return false }
        guard let x3 = xx.multipliedMod(pub.x, p) else { return false }
        guard let lhs = pub.y.multipliedMod(pub.y, p) else { return false }
        let rhs = x3.addingMod(U256(7), p)
        return lhs == rhs
    }

    private static func testSecp256k1() {
        // Key 1 → generator G
        let pub1 = Secp256k1.publicKey(fromPrivate: U256(1))
        expect(pub1 != nil, "publicKey(1) exists")
        if let pub1 {
            expectHex(Hex.encode(pub1.compressed()), "0279be667ef9dcbbac55a06295ce870b07029bfcdb2dce28d959f2815b16f81798", "publicKey(1) compressed == G")
            expectHex(Hex.encode(Hashing.hash160(pub1.compressed())), "751e76e8199196d454941c45d1b3a323f1433bd6", "hash160(compressed G)")
            expect(onCurve(pub1), "G on curve")
        }

        // k·G points (Python ecdsa library reference)
        let points: [(UInt64, String, String)] = [
            (2, "c6047f9441ed7d6d3045406e95c07cd85c778e4b8cef3ca7abac09b95c709ee5", "1ae168fea63dc339a3c58419466ceaeef7f632653266d0e1236431a950cfe52a"),
            (3, "f9308a019258c31049344f85f89d5229b531c845836f99b08601f113bce036f9", "388f7b0f632de8140fe337e62a37f3566500a99934c2231b6cb9fd7584b8e672"),
            (5, "2f8bde4d1a07209355b4a7250a5c5128e88b84bddc619ab7cba8d569b240efe4", "d8ac222636e5e3d6d4dba9dda6c9c426f788271bab0d6840dca87d3aa6ac62d6"),
            (100, "ed3bace23c5e17652e174c835fb72bf53ee306b3406a26890221b4cef7500f88", "e57a6f571288ccffdcda5e8a7a1f87bf97bd17be084895d0fce17ad5e335286e"),
        ]
        for (k, xh, yh) in points {
            guard let pub = Secp256k1.publicKey(fromPrivate: U256(k)) else {
                expect(false, "publicKey(\(k)) exists")
                continue
            }
            expectHex(pub.x.hexString, xh, "k·G x (k=\(k))")
            expectHex(pub.y.hexString, yh, "k·G y (k=\(k))")
            expect(onCurve(pub), "k·G on curve (k=\(k))")
        }

        // Group order: n·G = infinity
        expect(Secp256k1.multiply(Secp256k1.n).isInfinity, "n·G is infinity")

        // Invalid private keys rejected
        expect(Secp256k1.publicKey(fromPrivate: .zero) == nil, "zero private key rejected")
        expect(Secp256k1.publicKey(fromPrivate: Secp256k1.n) == nil, "private key == n rejected")
        expect(Secp256k1.publicKey(fromPrivate: Secp256k1.p) == nil, "private key == p rejected")

        // Compressed key decompression round-trip (both parities)
        if let pub1 {
            expect(Secp256k1.decompressPublicKey(pub1.compressed()) == pub1, "decompressPublicKey round-trip (0x02)")
            var oddPrefix = pub1.compressed()
            oddPrefix[0] = 0x03
            if let odd = Secp256k1.decompressPublicKey(oddPrefix) {
                expect(odd.x == pub1.x && odd.y == Secp256k1.p.subtracting(pub1.y), "decompressPublicKey flips parity (0x03)")
            } else {
                expect(false, "decompressPublicKey (0x03) failed")
            }
        }
    }

    // MARK: - ECDSA

    private static func testECDSA() {
        struct Vector { let d: String; let m: String; let r: String; let s: String; let v: Int }
        // (d, msgHash, r, s, v) — signatures produced by eth-keys 0.8 (deterministic
        // RFC 6979) and verified by it; used to cross-check our RFC 6979-SHA256 output.
        let vectors: [Vector] = [
            Vector(d: String(repeating: "1", count: 64), m: String(repeating: "2", count: 64),
                   r: "cfd18ee918d6729134adbc61212142cf71fcf186dfc3123cfca8f7062e0fad5a",
                   s: "703cc467d9857349ddb6e148bd1663f5050f3f6b9d788d64349c357f14eb4a5f", v: 0),
            Vector(d: "b938451ee325faa633406bc44dc2a627940eee3cba6f875c2e84496e7857dd87",
                   m: "d1877dffb5d46f9ea92669ef4b6cd21db2d5ee3f47a7c7a9b066a6dad4a26dd0",
                   r: "45e3dbbcbb62cf30bc889766c976851b770db3591c9d13f3c3b1ac24eaff553",
                   s: "d3970ec6d3957ea3416d58ba604ba05915008f78d1ed58cebff8fce7619a643", v: 0),
            Vector(d: "f897181304f8c31cc30d0ea339a7ff57bffa07750a5d5bfe345986d33aa67f53",
                   m: "84a3d739a97678edbb4567bcfc4886c6acabee5643a969213258024de078b375",
                   r: "b4dcee347194d1b0c6c6c7ce4a7f2f2990e1eeecef26128ce9459384faba3f7",
                   s: "783614d91bccf045f1f6e8b5590b44777bc34fc7d218fa6eafd67a8d59851d43", v: 0),
            Vector(d: "9a094dea760ee1c3b1ee4a0a3d41c6df48c3fd37cd9201ff3215e84814d92cfa",
                   m: "86f6dfd466249a9a8e458033fd6f64c65a72a3b517c1253c751c406b2c5878f9",
                   r: "93d2acbc94d887db6c4c5fc1fcb44bdef05a363e099136bb3e6e7180d0763a75",
                   s: "acc8b1a4a168abc17120ce208161b30c94c0060a9e11883f8ffb4aaeb3c1c3b", v: 1),
        ]

        let n = Secp256k1.n
        let halfN = n.shiftedRight(1)

        for vec in vectors {
            let label = String(vec.d.prefix(8))
            guard let d = U256(hex: vec.d), let msg = Hex.decode(vec.m) else {
                expect(false, "vector parse (\(label))")
                continue
            }
            guard let sig = Secp256k1.sign(hash32: msg, priv: d) else {
                expect(false, "sign failed (\(label))")
                continue
            }
            // r must match exactly; s must match or be its low-s complement
            // (accepts either nonce-normalization convention of the reference lib).
            let rO = U256(hex: vec.r)!
            let sO = U256(hex: vec.s)!
            let rMatch = sig.r == rO
            let sMatch = sig.s == sO || sig.s == n.subtracting(sO)
            expect(rMatch && sMatch, "sign matches reference r/s (\(label)) got r=\(sig.r.hexString) s=\(sig.s.hexString)")
            expect(sig.s <= halfN, "signature is low-s (\(label))")

            // Determinism (RFC 6979)
            if let sig2 = Secp256k1.sign(hash32: msg, priv: d) {
                expect(sig2.r == sig.r && sig2.s == sig.s, "signature deterministic (\(label))")
            }

            guard let pub = Secp256k1.publicKey(fromPrivate: d) else { continue }
            expect(Secp256k1.verify(hash32: msg, r: rO, s: sO, pub: pub), "verify reference signature (\(label))")
            expect(Secp256k1.verify(hash32: msg, r: sig.r, s: sig.s, pub: pub), "verify own signature (\(label))")

            // Recovery from the reference signature must yield the signer's public key.
            if let rec = Secp256k1.recoverPublicKey(hash32: msg, r: rO, s: sO, recid: vec.v) {
                expect(rec == pub, "recover public key from reference signature (\(label))")
            } else {
                expect(false, "recovery returned nil (\(label))")
            }
            // Recovery from our own signature too.
            if let rec = Secp256k1.recoverPublicKey(hash32: msg, r: sig.r, s: sig.s, recid: sig.recid) {
                expect(rec == pub, "recover public key from own signature (\(label))")
            } else {
                expect(false, "own recovery returned nil (\(label))")
            }

            // Tamper detection
            var badS = sig.s
            badS.w[3] ^= 1
            expect(!Secp256k1.verify(hash32: msg, r: sig.r, s: badS, pub: pub), "tampered signature rejected (\(label))")
        }
    }

    // MARK: - Base58 / Bech32 encodings

    private static func testEncodings() {
        // Basic base58 round-trips (including leading-zero handling).
        let basic: [[UInt8]] = [[], [0x00], [0x01], [0x00, 0x01], [0x00, 0x00, 0x01], Array("ab".utf8)]
        for data in basic {
            let enc = Base58.encode(data)
            expect(Base58.decode(enc) == data, "base58 round-trip \(Hex.encode(data)) -> \(enc)")
        }

        // WIF (compressed) vectors — Python base58check reference.
        let wifKey1 = Base58.encodeCheck(payload: [0x80] + [UInt8](repeating: 0, count: 31) + [0x01] + [0x01])
        expect(wifKey1 == "KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn", "WIF(k=1) got \(wifKey1)")
        let wifKey11 = Base58.encodeCheck(payload: [0x80] + [UInt8](repeating: 0x11, count: 32) + [0x01])
        expect(wifKey11 == "KwntMbt59tTsj8xqpqYqRRWufyjGunvhSyeMo3NTYpFYzZbXJ5Hp", "WIF(k=0x11..1) got \(wifKey11)")
        // WIF decode round-trip
        if let payload = Base58.decodeCheck(wifKey1) {
            expect(payload.count == 34 && payload[0] == 0x80 && payload[33] == 0x01
                   && Array(payload[1..<33]) == [UInt8](repeating: 0, count: 31) + [0x01], "WIF decode round-trip")
        } else {
            expect(false, "WIF decode round-trip (decode failed)")
        }
        // Corrupt checksum must fail
        var badWIF = Array(wifKey1)
        let lastIdx = badWIF.index(before: badWIF.endIndex)
        badWIF[lastIdx] = badWIF[lastIdx] == "Z" ? "Y" : "Z"
        expect(Base58.decodeCheck(String(badWIF)) == nil, "WIF bad checksum rejected")

        // P2PKH encoding of the genesis address hash160 (Python-verified).
        let genesisHash160 = Hex.decode("62e907b15cbf27d5425399ebf6f0fb50ebb88f18")!
        let genesisAddress = Base58.encodeCheck(payload: [0x00] + genesisHash160)
        expect(genesisAddress == "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa", "genesis P2PKH address got \(genesisAddress)")
        if let decoded = Base58.decodeCheck(genesisAddress), decoded.count == 21, decoded[0] == 0x00 {
            expect(Array(decoded[1..<21]) == genesisHash160, "genesis address decode")
        } else {
            expect(false, "genesis address decode (failed)")
        }

        // Bech32 segwit addresses (BIP-173 official examples).
        let program20 = Hex.decode("751e76e8199196d454941c45d1b3a323f1433bd6")!
        let bcAddress = Bech32.encodeSegwitAddress(hrp: "bc", witnessVersion: 0, program: program20)
        expect(bcAddress == "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", "bc P2WPKH encode got \(bcAddress ?? "nil")")
        if let decoded = Bech32.decodeSegwitAddress("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4") {
            expect(decoded.hrp == "bc" && decoded.witnessVersion == 0 && decoded.program == program20, "bc P2WPKH decode")
        } else {
            expect(false, "bc P2WPKH decode (failed)")
        }
        let program32 = Hex.decode("1863143c14c5166804bd19203356da136c985678cd4d27a1b8c6329604903262")!
        let tbAddress = Bech32.encodeSegwitAddress(hrp: "tb", witnessVersion: 0, program: program32)
        expect(tbAddress == "tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7", "tb P2WSH encode got \(tbAddress ?? "nil")")
        if let decoded = Bech32.decodeSegwitAddress("tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sl5k7") {
            expect(decoded.hrp == "tb" && decoded.witnessVersion == 0 && decoded.program == program32, "tb P2WSH decode")
        } else {
            expect(false, "tb P2WSH decode (failed)")
        }
        // Invalid cases from BIP-173
        expect(Bech32.decodeSegwitAddress("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t5") == nil, "bad checksum rejected")
        expect(Bech32.decodeSegwitAddress("tb1qrp33g0q5c5txsp9arysrx4k6zdkfs4nce4xj0gdcccefvpysxf3q0sL5k7") == nil, "mixed case rejected")
        expect(Bech32.decodeSegwitAddress("bc1rw5uspcuh") == nil, "invalid program length rejected")
    }

    // MARK: - BIP-32 (official test vectors 1–4)

    private static func testBIP32() {
        struct Vector {
            let seed: String
            let nodes: [(path: String, xprv: String, xpub: String)]
        }
        let vectors: [Vector] = [
            Vector(seed: "000102030405060708090a0b0c0d0e0f", nodes: [
                ("m",
                 "xprv9s21ZrQH143K3QTDL4LXw2F7HEK3wJUD2nW2nRk4stbPy6cq3jPPqjiChkVvvNKmPGJxWUtg6LnF5kejMRNNU3TGtRBeJgk33yuGBxrMPHi",
                 "xpub661MyMwAqRbcFtXgS5sYJABqqG9YLmC4Q1Rdap9gSE8NqtwybGhePY2gZ29ESFjqJoCu1Rupje8YtGqsefD265TMg7usUDFdp6W1EGMcet8"),
                ("m/0H",
                 "xprv9uHRZZhk6KAJC1avXpDAp4MDc3sQKNxDiPvvkX8Br5ngLNv1TxvUxt4cV1rGL5hj6KCesnDYUhd7oWgT11eZG7XnxHrnYeSvkzY7d2bhkJ7",
                 "xpub68Gmy5EdvgibQVfPdqkBBCHxA5htiqg55crXYuXoQRKfDBFA1WEjWgP6LHhwBZeNK1VTsfTFUHCdrfp1bgwQ9xv5ski8PX9rL2dZXvgGDnw"),
                ("m/0H/1",
                 "xprv9wTYmMFdV23N2TdNG573QoEsfRrWKQgWeibmLntzniatZvR9BmLnvSxqu53Kw1UmYPxLgboyZQaXwTCg8MSY3H2EU4pWcQDnRnrVA1xe8fs",
                 "xpub6ASuArnXKPbfEwhqN6e3mwBcDTgzisQN1wXN9BJcM47sSikHjJf3UFHKkNAWbWMiGj7Wf5uMash7SyYq527Hqck2AxYysAA7xmALppuCkwQ"),
                ("m/0H/1/2H",
                 "xprv9z4pot5VBttmtdRTWfWQmoH1taj2axGVzFqSb8C9xaxKymcFzXBDptWmT7FwuEzG3ryjH4ktypQSAewRiNMjANTtpgP4mLTj34bhnZX7UiM",
                 "xpub6D4BDPcP2GT577Vvch3R8wDkScZWzQzMMUm3PWbmWvVJrZwQY4VUNgqFJPMM3No2dFDFGTsxxpG5uJh7n7epu4trkrX7x7DogT5Uv6fcLW5"),
                ("m/0H/1/2H/2",
                 "xprvA2JDeKCSNNZky6uBCviVfJSKyQ1mDYahRjijr5idH2WwLsEd4Hsb2Tyh8RfQMuPh7f7RtyzTtdrbdqqsunu5Mm3wDvUAKRHSC34sJ7in334",
                 "xpub6FHa3pjLCk84BayeJxFW2SP4XRrFd1JYnxeLeU8EqN3vDfZmbqBqaGJAyiLjTAwm6ZLRQUMv1ZACTj37sR62cfN7fe5JnJ7dh8zL4fiyLHV"),
                ("m/0H/1/2H/2/1000000000",
                 "xprvA41z7zogVVwxVSgdKUHDy1SKmdb533PjDz7J6N6mV6uS3ze1ai8FHa8kmHScGpWmj4WggLyQjgPie1rFSruoUihUZREPSL39UNdE3BBDu76",
                 "xpub6H1LXWLaKsWFhvm6RVpEL9P4KfRZSW7abD2ttkWP3SSQvnyA8FSVqNTEcYFgJS2UaFcxupHiYkro49S8yGasTvXEYBVPamhGW6cFJodrTHy"),
            ]),
            Vector(seed: "fffcf9f6f3f0edeae7e4e1dedbd8d5d2cfccc9c6c3c0bdbab7b4b1aeaba8a5a29f9c999693908d8a8784817e7b7875726f6c696663605d5a5754514e4b484542", nodes: [
                ("m",
                 "xprv9s21ZrQH143K31xYSDQpPDxsXRTUcvj2iNHm5NUtrGiGG5e2DtALGdso3pGz6ssrdK4PFmM8NSpSBHNqPqm55Qn3LqFtT2emdEXVYsCzC2U",
                 "xpub661MyMwAqRbcFW31YEwpkMuc5THy2PSt5bDMsktWQcFF8syAmRUapSCGu8ED9W6oDMSgv6Zz8idoc4a6mr8BDzTJY47LJhkJ8UB7WEGuduB"),
                ("m/0",
                 "xprv9vHkqa6EV4sPZHYqZznhT2NPtPCjKuDKGY38FBWLvgaDx45zo9WQRUT3dKYnjwih2yJD9mkrocEZXo1ex8G81dwSM1fwqWpWkeS3v86pgKt",
                 "xpub69H7F5d8KSRgmmdJg2KhpAK8SR3DjMwAdkxj3ZuxV27CprR9LgpeyGmXUbC6wb7ERfvrnKZjXoUmmDznezpbZb7ap6r1D3tgFxHmwMkQTPH"),
                ("m/0/2147483647H",
                 "xprv9wSp6B7kry3Vj9m1zSnLvN3xH8RdsPP1Mh7fAaR7aRLcQMKTR2vidYEeEg2mUCTAwCd6vnxVrcjfy2kRgVsFawNzmjuHc2YmYRmagcEPdU9",
                 "xpub6ASAVgeehLbnwdqV6UKMHVzgqAG8Gr6riv3Fxxpj8ksbH9ebxaEyBLZ85ySDhKiLDBrQSARLq1uNRts8RuJiHjaDMBU4Zn9h8LZNnBC5y4a"),
                ("m/0/2147483647H/1",
                 "xprv9zFnWC6h2cLgpmSA46vutJzBcfJ8yaJGg8cX1e5StJh45BBciYTRXSd25UEPVuesF9yog62tGAQtHjXajPPdbRCHuWS6T8XA2ECKADdw4Ef",
                 "xpub6DF8uhdarytz3FWdA8TvFSvvAh8dP3283MY7p2V4SeE2wyWmG5mg5EwVvmdMVCQcoNJxGoWaU9DCWh89LojfZ537wTfunKau47EL2dhHKon"),
                ("m/0/2147483647H/1/2147483646H",
                 "xprvA1RpRA33e1JQ7ifknakTFpgNXPmW2YvmhqLQYMmrj4xJXXWYpDPS3xz7iAxn8L39njGVyuoseXzU6rcxFLJ8HFsTjSyQbLYnMpCqE2VbFWc",
                 "xpub6ERApfZwUNrhLCkDtcHTcxd75RbzS1ed54G1LkBUHQVHQKqhMkhgbmJbZRkrgZw4koxb5JaHWkY4ALHY2grBGRjaDMzQLcgJvLJuZZvRcEL"),
                ("m/0/2147483647H/1/2147483646H/2",
                 "xprvA2nrNbFZABcdryreWet9Ea4LvTJcGsqrMzxHx98MMrotbir7yrKCEXw7nadnHM8Dq38EGfSh6dqA9QWTyefMLEcBYJUuekgW4BYPJcr9E7j",
                 "xpub6FnCn6nSzZAw5Tw7cgR9bi15UV96gLZhjDstkXXxvCLsUXBGXPdSnLFbdpq8p9HmGsApME5hQTZ3emM2rnY5agb9rXpVGyy3bdW6EEgAtqt"),
            ]),
            Vector(seed: "4b381541583be4423346c643850da4b320e46a87ae3d2a4e6da11eba819cd4acba45d239319ac14f863b8d5ab5a0d0c64d2e8a1e7d1457df2e5a3c51c73235be", nodes: [
                ("m",
                 "xprv9s21ZrQH143K25QhxbucbDDuQ4naNntJRi4KUfWT7xo4EKsHt2QJDu7KXp1A3u7Bi1j8ph3EGsZ9Xvz9dGuVrtHHs7pXeTzjuxBrCmmhgC6",
                 "xpub661MyMwAqRbcEZVB4dScxMAdx6d4nFc9nvyvH3v4gJL378CSRZiYmhRoP7mBy6gSPSCYk6SzXPTf3ND1cZAceL7SfJ1Z3GC8vBgp2epUt13"),
                ("m/0H",
                 "xprv9uPDJpEQgRQfDcW7BkF7eTya6RPxXeJCqCJGHuCJ4GiRVLzkTXBAJMu2qaMWPrS7AANYqdq6vcBcBUdJCVVFceUvJFjaPdGZ2y9WACViL4L",
                 "xpub68NZiKmJWnxxS6aaHmn81bvJeTESw724CRDs6HbuccFQN9Ku14VQrADWgqbhhTHBaohPX4CjNLf9fq9MYo6oDaPPLPxSb7gwQN3ih19Zm4Y"),
            ]),
            Vector(seed: "3ddd5602285899a946114506157c7997e5444528f3003f6134712147db19b678", nodes: [
                ("m",
                 "xprv9s21ZrQH143K48vGoLGRPxgo2JNkJ3J3fqkirQC2zVdk5Dgd5w14S7fRDyHH4dWNHUgkvsvNDCkvAwcSHNAQwhwgNMgZhLtQC63zxwhQmRv",
                 "xpub661MyMwAqRbcGczjuMoRm6dXaLDEhW1u34gKenbeYqAix21mdUKJyuyu5F1rzYGVxyL6tmgBUAEPrEz92mBXjByMRiJdba9wpnN37RLLAXa"),
                ("m/0H",
                 "xprv9vB7xEWwNp9kh1wQRfCCQMnZUEG21LpbR9NPCNN1dwhiZkjjeGRnaALmPXCX7SgjFTiCTT6bXes17boXtjq3xLpcDjzEuGLQBM5ohqkao9G",
                 "xpub69AUMk3qDBi3uW1sXgjCmVjJ2G6WQoYSnNHyzkmdCHEhSZ4tBok37xfFEqHd2AddP56Tqp4o56AePAgCjYdvpW2PU2jbUPFKsav5ut6Ch1m"),
                ("m/0H/1H",
                 "xprv9xJocDuwtYCMNAo3Zw76WENQeAS6WGXQ55RCy7tDJ8oALr4FWkuVoHJeHVAcAqiZLE7Je3vZJHxspZdFHfnBEjHqU5hG1Jaj32dVoS6XLT1",
                 "xpub6BJA1jSqiukeaesWfxe6sNK9CCGaujFFSJLomWHprUL9DePQ4JDkM5d88n49sMGJxrhpjazuXYWdMf17C9T5XnxkopaeS7jGk1GyyVziaMt"),
            ]),
        ]

        for (vi, vec) in vectors.enumerated() {
            guard let seedBytes = Hex.decode(vec.seed) else {
                expect(false, "BIP32 v\(vi): seed parse")
                continue
            }
            guard let master = ExtendedKey.master(fromSeed: seedBytes) else {
                expect(false, "BIP32 v\(vi): master derivation")
                continue
            }
            let root = vec.nodes[0]
            expect(master.serialized(isPrivate: true) == root.xprv, "BIP32 v\(vi): root xprv")
            expect(master.serialized(isPrivate: false) == root.xpub, "BIP32 v\(vi): root xpub")
            for node in vec.nodes {
                guard let derived = master.derive(path: node.path) else {
                    expect(false, "BIP32 v\(vi): derive \(node.path)")
                    continue
                }
                let gotPrv = derived.serialized(isPrivate: true) ?? "nil"
                let gotPub = derived.serialized(isPrivate: false) ?? "nil"
                expect(gotPrv == node.xprv, "BIP32 v\(vi): \(node.path) xprv\n      got:  \(gotPrv)\n      want: \(node.xprv)")
                expect(gotPub == node.xpub, "BIP32 v\(vi): \(node.path) xpub\n      got:  \(gotPub)\n      want: \(node.xpub)")
                if let reparsed = ExtendedKey.parse(node.xprv) {
                    expect(reparsed == derived, "BIP32 v\(vi): \(node.path) parse round-trip")
                } else {
                    expect(false, "BIP32 v\(vi): \(node.path) parse failed")
                }
            }
        }

        // CKDpub: derive m/0 from vector 2's master *public* key.
        if let masterPub = ExtendedKey.parse(vectors[1].nodes[0].xpub),
           let child = masterPub.derive(childIndex: 0) {
            expect(child.serialized(isPrivate: false) == vectors[1].nodes[1].xpub, "BIP32: CKDpub m/0 from xpub")
            expect(child.privateKey == nil, "BIP32: CKDpub result has no private key")
        } else {
            expect(false, "BIP32: CKDpub setup failed")
        }
        // Hardened derivation must fail from a public-only key.
        if let masterPub = ExtendedKey.parse(vectors[1].nodes[0].xpub) {
            expect(masterPub.derive(childIndex: 0x80000000) == nil, "BIP32: hardened from xpub rejected")
        }
    }

    // MARK: - BIP-39

    private static func testBIP39() {
        let abandon = String(repeating: "abandon ", count: 11) + "about"
        expect(BIP39.validate(abandon), "BIP39: abandon mnemonic valid")
        expect(!BIP39.validate(String(repeating: "abandon ", count: 11) + "abc"), "BIP39: bad checksum rejected")
        expect(!BIP39.validate(String(repeating: "abandon ", count: 12)), "BIP39: all-same-words rejected (checksum)")
        expect(!BIP39.validate("abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon"), "BIP39: 11 words rejected")
        expect(!BIP39.validate("notaword " + String(repeating: "abandon ", count: 11) + "about"), "BIP39: non-dictionary word rejected")

        if let seedEmpty = BIP39.seed(mnemonic: abandon) {
            expectHex(Hex.encode(seedEmpty),
                      "5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc19a5ac40b389cd370d086206dec8aa6c43daea6690f20ad3d8d48b2d2ce9e38e4",
                      "BIP39 seed (empty passphrase)")
        } else {
            expect(false, "BIP39 seed (empty passphrase) failed")
        }
        if let seedTrezor = BIP39.seed(mnemonic: abandon, passphrase: "TREZOR") {
            expectHex(Hex.encode(seedTrezor),
                      "c55257c360c07c72029aebc1b53c05ed0362ada38ead3e3e9efa3708e53495531f09a6987599d18264c1e1c92f2cf141630c7a3c4ab7c81b2f001698e7463b04",
                      "BIP39 seed (TREZOR passphrase)")
        } else {
            expect(false, "BIP39 seed (TREZOR) failed")
        }
    }

    // MARK: - BTC addresses / WIF

    private static func testBTCAddresses() {
        let h160 = Hex.decode("751e76e8199196d454941c45d1b3a323f1433bd6")! // hash160(compressed G)

        // P2WPKH — known BIP-173 vector.
        let wpkh = BTCAddress.encode(hash160: h160, type: .p2wpkh)
        expect(wpkh == "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", "P2WPKH encode got \(wpkh ?? "nil")")
        if let parsed = wpkh.flatMap({ BTCAddress.parse($0) }) {
            expect(parsed.type == .p2wpkh && parsed.hash160 == h160, "P2WPKH parse")
        } else {
            expect(false, "P2WPKH parse failed")
        }

        // P2PKH — known vector (Python reference) + round-trip.
        let pkh = BTCAddress.encode(hash160: h160, type: .p2pkh)
        expect(pkh == "1BgGZ9tcN4rm9KBzDn7KprQz87SZ26SAMH", "P2PKH known vector got \(pkh ?? "nil")")
        if let parsed = pkh.flatMap({ BTCAddress.parse($0) }) {
            expect(parsed.type == .p2pkh && parsed.hash160 == h160, "P2PKH round-trip")
        } else {
            expect(false, "P2PKH round-trip failed")
        }

        // P2SH-P2WPKH — known vector (Python reference) + round-trip.
        let sh = BTCAddress.encode(hash160: h160, type: .p2shP2wpkh)
        expect(sh == "3JvL6Ymt8MVWiCNHC7oWU6nLeHNJKLZGLN", "P2SH-P2WPKH known vector got \(sh ?? "nil")")
        if let parsed = sh.flatMap({ BTCAddress.parse($0) }) {
            let expectedSH = Hashing.hash160(BTCAddress.redeemScript(forHash160: h160))
            expect(parsed.type == .p2shP2wpkh && parsed.hash160 == expectedSH, "P2SH-P2WPKH round-trip")
        } else {
            expect(false, "P2SH-P2WPKH round-trip failed")
        }

        // WIF / raw key parsing.
        let key = U256(1)
        if let wif = BTCAddress.encodeWIF(key) {
            expect(wif == "KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn", "encodeWIF(k=1)")
            expect(BTCAddress.parsePrivateKey(wif) == key, "WIF encode/parse round-trip")
        } else {
            expect(false, "WIF encode failed")
        }
        let key11Hex = String(repeating: "1", count: 64)
        expect(BTCAddress.parsePrivateKey(key11Hex) == U256(hex: key11Hex), "raw hex private key parse")
        expect(BTCAddress.parsePrivateKey("not-a-key") == nil, "invalid key rejected")

        // Derivation path inference.
        expect(BTCAddressType.fromDerivationPath("m/44'/0'/0'/0/0") == .p2pkh, "path inference 44'")
        expect(BTCAddressType.fromDerivationPath("m/49'/0'/0'/0/0") == .p2shP2wpkh, "path inference 49'")
        expect(BTCAddressType.fromDerivationPath("m/84'/0'/0'/0/0") == .p2wpkh, "path inference 84'")
        expect(BTCAddressType.fromDerivationPath("m/0/5") == nil, "path inference none")
    }

    // MARK: - ETH addresses / RLP / EIP-1559

    private static func testETHAndTx() {
        // EIP-55 address vectors (eth_keys + eth_utils reference).
        let addrVectors: [(String, String)] = [
            (String(repeating: "0", count: 63) + "1", "0x7E5F4552091A69125d5DfCb7b8C2659029395Bdf"),
            (String(repeating: "1", count: 64), "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A"),
            ("de" + String(repeating: "ad", count: 31), "0x33a3E8576dc8C3599b9d35a1ecEc853d8ae5ba48"),
        ]
        for (keyHex, expected) in addrVectors {
            guard let key = U256(hex: keyHex) else {
                expect(false, "addr vector parse \(expected)")
                continue
            }
            guard let addr = ETHAddress.fromPrivateKey(key) else {
                expect(false, "addr derive \(expected)")
                continue
            }
            let checksummed = ETHAddress.toChecksumHex(addr)
            expect(checksummed == expected, "ETH address derive \(expected) got \(checksummed)")
            expect(ETHAddress.parse(checksummed) == addr, "ETH address parse checksummed")
            let bare = expected.lowercased().hasPrefix("0x") ? String(expected.lowercased().dropFirst(2)) : expected.lowercased()
            expect(ETHAddress.parse(bare) == addr, "ETH address parse lowercase")
            // Break the checksum by flipping one letter's case; must be rejected.
            var badChars = Array(expected)
            for idx in 2..<badChars.count {
                let c = badChars[idx]
                if (c >= "a" && c <= "z") || (c >= "A" && c <= "Z") {
                    badChars[idx] = c >= "a" ? Character(c.uppercased()) : Character(c.lowercased())
                    break
                }
            }
            let bad = String(badChars)
            expect(ETHAddress.parse(bad) == nil, "ETH bad checksum rejected (\(bad))")
        }

        // RLP vectors (Python rlp reference).
        expectHex(Hex.encode(RLP.encode(data: [])), "80", "rlp empty string")
        expectHex(Hex.encode(RLP.encode(data: Array("dog".utf8))), "83646f67", "rlp 'dog'")
        expectHex(Hex.encode(RLP.encode(int: 0)), "80", "rlp int 0")
        expectHex(Hex.encode(RLP.encode(int: 1)), "01", "rlp int 1 (single byte rule)")
        expectHex(Hex.encode(RLP.encode(int: 1024)), "820400", "rlp int 1024")
        expectHex(Hex.encode(RLP.encode(data: [0x01])), "01", "rlp byte 0x01 (single byte rule)")
        expectHex(Hex.encode(RLP.encode(data: [0x80])), "8180", "rlp byte 0x80 (header form)")
        expectHex(
            Hex.encode(RLP.list([RLP.encode(data: Array("cat".utf8)), RLP.encode(data: Array("dog".utf8))])),
            "c88363617483646f67", "rlp [cat,dog]")
        expectHex(
            Hex.encode(RLP.list([RLP.list([]), RLP.list([RLP.list([])])])),
            "c3c0c1c0", "rlp [[],[[]]]")
        let long = [UInt8](repeating: 0x41, count: 100)
        let longEnc = RLP.encode(data: long)
        expect(longEnc.count == 102 && longEnc[0] == 0xb8 && longEnc[1] == 100, "rlp long string header")

        // EIP-1559 raw transaction — byte-exact against eth_account 0.14 output.
        let tx = EthereumTx(
            chainId: 1, nonce: 0,
            maxPriorityFeePerGas: 1_000_000_000, maxFeePerGas: 2_000_000_000,
            gasLimit: 21_000,
            to: [UInt8](repeating: 0, count: 20),
            value: U256(1_000_000_000_000_000_000)
        )
        let txKey = U256(hex: String(repeating: "1", count: 64))!
        if let raw = tx.signedRaw(privateKey: txKey) {
            expectHex(Hex.encode(raw),
                      "02f8720180843b9aca008477359400825208940000000000000000000000000000000000000000880de0b6b3a764000080c080a0f99903d477823f5f754d3c8d6f360bd285ef9efd9aea1d4aed46060f98a41b9ba04322f70f94c95a00e29ad9d1392ec89e851672d349c76ef8baf9ff810bfee3ef",
                      "EIP-1559 raw tx byte-exact")
        } else {
            expect(false, "EIP-1559 signing failed")
        }

        // ERC-20 call data shape.
        let transferData = ERC20.transferData(to: [UInt8](repeating: 0xab, count: 20), amount: U256(1))
        expect(transferData.count == 4 + 64 && Hex.encode(Array(transferData.prefix(4))) == "a9059cbb", "erc20 transfer selector")
        expect(Hex.encode(Array(transferData.suffix(32))) == String(repeating: "0", count: 63) + "1", "erc20 amount padding")
        let balanceData = ERC20.balanceOfData(owner: [UInt8](repeating: 0xcd, count: 20))
        expect(Hex.encode(Array(balanceData.prefix(4))) == "70a08231" && balanceData.count == 36, "erc20 balanceOf selector")
    }

    // MARK: - Bitcoin transactions (BIP-143 official example)

    private static func testBitcoinTx() {
        func le64FromHex(_ hex: String) -> UInt64 {
            guard let b = Hex.decode(hex), b.count == 8 else { return 0 }
            var v: UInt64 = 0
            for byte in b.reversed() { v = (v << 8) | UInt64(byte) }
            return v
        }

        // Unsigned transaction from the BIP-143 "Native P2WPKH" example.
        let unsignedHex = "0100000002fff7f7881a8099afa6940d42d1e7f6362bec38171ea3edf433541db4e4ad969f0000000000eeffffffef51e1b804cc89d182d279655c3aa89e815b1b309fe287d9b2b55d57b90ec68a0100000000ffffffff02202cb206000000001976a9148280b37df378db99f66f85c95a783a76ac7a6d5988ac9093510d000000001976a9143bde42dbee7e4dbe6a21b2d50ce2f0167faa815988ac11000000"
        var tx = Transaction()
        tx.version = 1
        tx.inputs = [
            TxIn(prevTxidRaw: Hex.decode("fff7f7881a8099afa6940d42d1e7f6362bec38171ea3edf433541db4e4ad969f")!,
                 prevVout: 0, scriptSig: [], sequence: 0xffffffee, witness: []),
            TxIn(prevTxidRaw: Hex.decode("ef51e1b804cc89d182d279655c3aa89e815b1b309fe287d9b2b55d57b90ec68a")!,
                 prevVout: 1, scriptSig: [], sequence: 0xffffffff, witness: []),
        ]
        tx.outputs = [
            TxOut(valueSats: le64FromHex("202cb20600000000"),
                  scriptPubKey: Hex.decode("76a9148280b37df378db99f66f85c95a783a76ac7a6d5988ac")!),
            TxOut(valueSats: le64FromHex("9093510d00000000"),
                  scriptPubKey: Hex.decode("76a9143bde42dbee7e4dbe6a21b2d50ce2f0167faa815988ac")!),
        ]
        tx.lockTime = 0x11

        expectHex(Hex.encode(tx.serializeLegacy()), unsignedHex, "BIP143 unsigned tx serialize")

        // BIP-143 sighash for input 1 (P2WPKH). The scriptCode is the 25-byte
        // P2PKH script (the doc's leading "19" is its varint length prefix).
        let scriptCode = Hex.decode("76a9141d0f172a0ecb48aee1be1f2687d2963ae33f71a188ac")!
        let sighash = BitcoinTx.bip143Sighash(tx: tx, inputIndex: 1, scriptCode: scriptCode, amountSats: 600_000_000)
        expectHex(Hex.encode(sighash), "c37af31116d1b27caf68aae9e3ac82f1477929014d5b917657d0eb49478cb670", "BIP143 sighash input1")

        // Sign input 1 → expected DER+hashtype bytes (Bitcoin Core reference).
        let key1 = U256(hex: "619c335025c7f4012e556c2a58b2506e30b8511b53ade95ea316fd8c3286feb9")!
        guard let sig1 = Secp256k1.sign(hash32: sighash, priv: key1) else {
            expect(false, "BIP143 sign failed")
            return
        }
        let der1 = BitcoinTx.derSignature(r: sig1.r, s: sig1.s) + [0x01]
        expectHex(Hex.encode(der1),
                  "304402203609e17b84f6a7d30c80bfa610b5b4542f32a8a0d5447a12fb1366d7f01cc44a0220573a954c4518331561406f90300e8f3358f51928d43c212a8caed02de67eebee01",
                  "BIP143 signature input1")

        // Legacy sighash + signature for input 0 (P2PK).
        let p2pkScript = Hex.decode("2103c9f4836b9a4f77fc0d81f7bcb01b7f1b35916864b9476c241ce9fc198bd25432ac")!
        let legacyHash = BitcoinTx.legacySighash(tx: tx, inputIndex: 0, scriptPubKey: p2pkScript)
        let key0 = U256(hex: "bbc27228ddcb9209d7fd6f36b02f7dfa6252af40bb2f1cbc7a557da8027ff866")!
        guard let sig0 = Secp256k1.sign(hash32: legacyHash, priv: key0) else {
            expect(false, "legacy sign failed")
            return
        }
        let der0 = BitcoinTx.derSignature(r: sig0.r, s: sig0.s) + [0x01]
        expectHex(Hex.encode(der0),
                  "30450221008b9d1dc26ba6a9cb62127b02742fa9d754cd3bebf337f7a55d114c8e5cdd30be022040529b194ba3f9281a99f2b1c0a19c0489bc22ede944ccf4ecbab4cc618ef3ed01",
                  "legacy signature input0")

        // Full signed transaction serialization (witness format).
        var signed = tx
        signed.inputs[0].scriptSig = Hex.decode("4830450221008b9d1dc26ba6a9cb62127b02742fa9d754cd3bebf337f7a55d114c8e5cdd30be022040529b194ba3f9281a99f2b1c0a19c0489bc22ede944ccf4ecbab4cc618ef3ed01")!
        signed.inputs[1].witness = [
            Hex.decode("304402203609e17b84f6a7d30c80bfa610b5b4542f32a8a0d5447a12fb1366d7f01cc44a0220573a954c4518331561406f90300e8f3358f51928d43c212a8caed02de67eebee01")!,
            Hex.decode("025476c2e83188368da1ff3e292e7acafcdb3566bb0ad253f62fc70f07aeee6357")!,
        ]
        let signedHex = "01000000000102fff7f7881a8099afa6940d42d1e7f6362bec38171ea3edf433541db4e4ad969f00000000494830450221008b9d1dc26ba6a9cb62127b02742fa9d754cd3bebf337f7a55d114c8e5cdd30be022040529b194ba3f9281a99f2b1c0a19c0489bc22ede944ccf4ecbab4cc618ef3ed01eeffffffef51e1b804cc89d182d279655c3aa89e815b1b309fe287d9b2b55d57b90ec68a0100000000ffffffff02202cb206000000001976a9148280b37df378db99f66f85c95a783a76ac7a6d5988ac9093510d000000001976a9143bde42dbee7e4dbe6a21b2d50ce2f0167faa815988ac000247304402203609e17b84f6a7d30c80bfa610b5b4542f32a8a0d5447a12fb1366d7f01cc44a0220573a954c4518331561406f90300e8f3358f51928d43c212a8caed02de67eebee0121025476c2e83188368da1ff3e292e7acafcdb3566bb0ad253f62fc70f07aeee635711000000"
        expectHex(Hex.encode(signed.serialize()), signedHex, "BIP143 signed tx serialize")

        // Script builders.
        expectHex(Hex.encode(BitcoinScript.p2wpkh(hash160: Hex.decode("1d0f172a0ecb48aee1be1f2687d2963ae33f71a1")!)),
                  "00141d0f172a0ecb48aee1be1f2687d2963ae33f71a1", "p2wpkh script")
        expectHex(Hex.encode(BitcoinScript.p2pkh(hash160: Hex.decode("8280b37df378db99f66f85c95a783a76ac7a6d59")!)),
                  "76a9148280b37df378db99f66f85c95a783a76ac7a6d5988ac", "p2pkh script")
        expectHex(Hex.encode(BitcoinScript.p2sh(scriptHash: Hex.decode("8280b37df378db99f66f85c95a783a76ac7a6d59")!)),
                  "a9148280b37df378db99f66f85c95a783a76ac7a6d5987", "p2sh script")
    }

    // MARK: - TRON (byte-level vectors from the tronpy reference implementation)

    private static func testTRON() {
        // Addresses
        let addrVectors: [(String, String)] = [
            (String(repeating: "0", count: 63) + "1", "TMVQGm1qAQYVdetCeGRRkTWYYrLXuHK2HC"),
            (String(repeating: "1", count: 64), "TCLBgkbfVkJroVBJVqBEsxtPNQEQMTQCLQ"),
            ("de" + String(repeating: "ad", count: 31), "TEgFpLjC7aB7ZMLP4xjV3kghxQ1jN6xYCD"),
        ]
        for (keyHex, expected) in addrVectors {
            guard let key = U256(hex: keyHex), let pub = Secp256k1.publicKey(fromPrivate: key) else {
                expect(false, "TRON addr key parse \(expected)")
                continue
            }
            let raw21 = TRONAddress.rawAddress21(fromPublicKey: pub)
            let addr = TRONAddress.toBase58Check(raw21)
            expect(addr == expected, "TRON address derive \(expected) got \(addr ?? "nil")")
            expect(TRONAddress.parse(expected) == raw21, "TRON address parse \(expected)")
        }
        let k11Key = U256(hex: String(repeating: "1", count: 64))!
        let k11Pub = Secp256k1.publicKey(fromPrivate: k11Key)!
        let k11Raw = TRONAddress.rawAddress21(fromPublicKey: k11Pub)
        expect(TRONAddress.parse(Hex.encode(k11Raw)) == k11Raw, "TRON hex-form parse")
        expect(TRONAddress.parse("not-an-address") == nil, "TRON invalid address rejected")
        expect(TRONAddress.parse("TCLBgkbfVkJroVBJVqBEsxtPNQEQMTQCLX") == nil, "TRON bad checksum rejected")

        // Protobuf varint
        expect(Hex.encode(Protobuf.varint(0)) == "00", "varint 0")
        expect(Hex.encode(Protobuf.varint(1)) == "01", "varint 1")
        expect(Hex.encode(Protobuf.varint(127)) == "7f", "varint 127")
        expect(Hex.encode(Protobuf.varint(128)) == "8001", "varint 128")
        expect(Hex.encode(Protobuf.varint(300)) == "ac02", "varint 300")
        expect(Hex.encode(Protobuf.varint(1735689600000)) == "80f8a5f9c132", "varint expiration")

        // Transaction vectors (spec-accurate 2-byte ref_block_bytes + 8-byte ref_block_hash):
        // sender = k11, recipient = k1, USDT-TRC20 contract.
        let toKey = U256(1)
        let toPub = Secp256k1.publicKey(fromPrivate: toKey)!
        let toRaw = TRONAddress.rawAddress21(fromPublicKey: toPub)
        let usdtContract = TRONAddress.parse("TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t")!
        let sampleBlockID = Hex.decode("00000000040a1b2caabbccddeeff001122334455667788990011223344556677")!
        guard let ref = TronTx.RefBlock.fromBlockID(sampleBlockID) else {
            expect(false, "TRON RefBlock.fromBlockID failed")
            return
        }
        expectHex(Hex.encode(ref.bytes), "1b2c", "TRON ref_block_bytes = blockID[6..<8]")
        expectHex(Hex.encode(ref.hash), "aabbccddeeff0011", "TRON ref_block_hash = blockID[8..<16]")
        expect(TronTx.RefBlock(bytes: [1, 2, 3, 4], hash: [UInt8](repeating: 0, count: 8)) == nil,
               "TRON RefBlock rejects 4-byte ref_block_bytes")
        expect(TronTx.RefBlock(bytes: [1, 2], hash: [UInt8](repeating: 0, count: 16)) == nil,
               "TRON RefBlock rejects 16-byte ref_block_hash")

        // --- USDT (TRC20) transfer with fee_limit = 30_000_000 sun ---
        let usdtData = TronTx.trc20TransferData(toTvm20: Array(toRaw[1...]), amount: 1_000_000)
        let usdtRawData = TronTx.rawData(contract: .trc20Transfer(owner: k11Raw, contract: usdtContract, data: usdtData),
                                         ref: ref, expirationMs: 1735689600000, timestampMs: 1735689540000, feeLimitSun: 30_000_000)
        expectHex(Hex.encode(usdtRawData),
                  "0a021b2c2208aabbccddeeff00114080f8a5f9c1325aae01081f12a9010a31747970652e676f6f676c65617069732e636f6d2f70726f746f636f6c2e54726967676572536d617274436f6e747261637412740a154119e7e376e7c213b7e7e7e46cc70a5dd086daff2a121541a614f803b6fd780986a42c78ec9c7f77e6ded13c2244a9059cbb0000000000000000000000007e5f4552091a69125d5dfcb7b8c2659029395bdf00000000000000000000000000000000000000000000000000000000000f424070a0a3a2f9c13290018087a70e",
                  "TRON USDT raw_data (2/8 TAPOS + fee_limit)")
        let usdtTxid = TronTx.txid(rawData: usdtRawData)
        expectHex(Hex.encode(usdtTxid), "ee49e1399d93bb76ae2d3385b8ecca4397b057833a0e5f3acbae61adbe4c1eaa", "TRON USDT txid")
        guard let usdtSig = TronTx.sign(txidDigest: usdtTxid, priv: k11Key), usdtSig.count == 65 else {
            expect(false, "TRON USDT sign failed")
            return
        }
        let usdtR = U256(bytes32BE: Array(usdtSig[0..<32]))!
        let usdtS = U256(bytes32BE: Array(usdtSig[32..<64]))!
        let usdtV = Int(usdtSig[64])
        expect(Secp256k1.verify(hash32: usdtTxid, r: usdtR, s: usdtS, pub: k11Pub), "TRON USDT sig verifies")
        expect(Secp256k1.recoverPublicKey(hash32: usdtTxid, r: usdtR, s: usdtS, recid: usdtV) == k11Pub,
               "TRON USDT sig recovers sender pubkey")
        let usdtFull = TronTx.fullTransaction(rawData: usdtRawData, signature: usdtSig)
        expect(usdtFull.count == 2 + usdtRawData.count + 2 + 65 + 1, "TRON USDT full transaction length")

        // Large U256 TRC20 transfer (> UInt64.max, e.g. 25 * 10^18)
        let bigTok = U256(decimal: "25000000000000000000")!
        let bigData = TronTx.trc20TransferData(toTvm20: Array(toRaw[1...]), amount: bigTok)
        expect(bigData.count == 4 + 64 && Hex.encode(Array(bigData.suffix(32))) == bigTok.hexString,
               "TRON TRC20 U256 amount encoding")

        // --- TRX transfer (fee_limit omitted when 0) ---
        let trxRawData = TronTx.rawData(contract: .trxTransfer(owner: k11Raw, to: toRaw, amountSun: 1_000_000),
                                        ref: ref, expirationMs: 1735689600000, timestampMs: 1735689540000, feeLimitSun: 0)
        expectHex(Hex.encode(trxRawData),
                  "0a021b2c2208aabbccddeeff00114080f8a5f9c1325a67080112630a2d747970652e676f6f676c65617069732e636f6d2f70726f746f636f6c2e5472616e73666572436f6e747261637412320a154119e7e376e7c213b7e7e7e46cc70a5dd086daff2a1215417e5f4552091a69125d5dfcb7b8c2659029395bdf18c0843d70a0a3a2f9c132",
                  "TRON TRX raw_data (2/8 TAPOS)")
        let trxTxid = TronTx.txid(rawData: trxRawData)
        expectHex(Hex.encode(trxTxid), "de909fbbf3740d9e5913ba6963018dbfa64c08a79d534b6bab6d13a1d1add69b", "TRON TRX txid")
        guard let trxSig = TronTx.sign(txidDigest: trxTxid, priv: k11Key), trxSig.count == 65 else {
            expect(false, "TRON TRX sign failed")
            return
        }
        let trxR = U256(bytes32BE: Array(trxSig[0..<32]))!
        let trxS = U256(bytes32BE: Array(trxSig[32..<64]))!
        let trxV = Int(trxSig[64])
        expect(Secp256k1.verify(hash32: trxTxid, r: trxR, s: trxS, pub: k11Pub), "TRON TRX sig verifies")
        expect(Secp256k1.recoverPublicKey(hash32: trxTxid, r: trxR, s: trxS, recid: trxV) == k11Pub,
               "TRON TRX sig recovers sender pubkey")
        let trxFull = TronTx.fullTransaction(rawData: trxRawData, signature: trxSig)
        expect(trxFull.count > trxRawData.count + 65, "TRON TRX full transaction encoded")

        let bjson = TronTx.broadcastJSON(
            contract: .trc20Transfer(owner: k11Raw, contract: usdtContract, data: usdtData),
            ref: ref, expirationMs: 1735689600000, timestampMs: 1735689540000, feeLimitSun: 30_000_000,
            txidHex: Hex.encode(usdtTxid), rawDataHex: Hex.encode(usdtRawData), signatureHex: Hex.encode(usdtSig)
        )
        if let rawDict = bjson["raw_data"] as? [String: Any] {
            expect((rawDict["ref_block_bytes"] as? String) == "1b2c", "TRON broadcastJSON ref_block_bytes")
            expect((rawDict["ref_block_hash"] as? String) == "aabbccddeeff0011", "TRON broadcastJSON ref_block_hash")
            expect((rawDict["fee_limit"] as? UInt64) == 30_000_000, "TRON broadcastJSON fee_limit")
        } else {
            expect(false, "TRON broadcastJSON missing raw_data")
        }
    }

    // MARK: - Wallet generation (BIP-39 encoding + WalletGenerator)

    private static func testWalletGeneration() {
        // BIP-39 encode: 16 zero bytes → known mnemonic (official trezor vector).
        let zeroEntropy = [UInt8](repeating: 0, count: 16)
        let zeroMn = BIP39.mnemonic(fromEntropy: zeroEntropy)
        expect(zeroMn == "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about",
               "BIP39 encode 16 zero bytes got \(zeroMn ?? "nil")")
        expect(BIP39.validate(zeroMn ?? ""), "BIP39 encoded mnemonic validates")
        if let m = zeroMn, let s = BIP39.seed(mnemonic: m) {
            expectHex(Hex.encode(s),
                      "5eb00bbddcf069084889a8ab9155568165f5c453ccb85e70811aaed6f6da5fc19a5ac40b389cd370d086206dec8aa6c43daea6690f20ad3d8d48b2d2ce9e38e4",
                      "BIP39 encoded mnemonic seed (round-trip)")
        } else {
            expect(false, "BIP39 encoded mnemonic seed failed")
        }
        // 32 zero bytes → 24-word mnemonic (round-trip).
        let zeroEntropy32 = [UInt8](repeating: 0, count: 32)
        let mn32 = BIP39.mnemonic(fromEntropy: zeroEntropy32)
        expect(mn32?.split(separator: " ").count == 24, "BIP39 encode 32 zero bytes → 24 words")
        expect(BIP39.validate(mn32 ?? ""), "BIP39 24-word zero-entropy validates")

        // Generated mnemonics are valid + seedable for all word counts.
        for wc in [12, 15, 18, 21, 24] {
            guard let m = BIP39.generate(wordCount: wc) else {
                expect(false, "BIP39 generate \(wc) words")
                continue
            }
            expect(m.split(separator: " ").count == wc, "BIP39 generate \(wc)-word count")
            expect(BIP39.validate(m) && BIP39.seed(mnemonic: m) != nil, "BIP39 generated \(wc)-word valid + seedable")
        }

        // WalletGenerator: structural validity + resolver round-trip.
        for base in [Chain.btc, .eth, .tron] {
            guard let gw = WalletGenerator.generate(baseChain: base) else {
                expect(false, "WalletGenerator \(base.rawValue)")
                continue
            }
            expect(BIP39.validate(gw.mnemonic), "WalletGenerator \(base.rawValue) mnemonic valid")
            expect(gw.privateKeyHex.count == 64, "WalletGenerator \(base.rawValue) private key hex")
            var wc = WalletConfig()
            wc.name = "gen-test"
            wc.chain = gw.chain
            wc.mnemonic = gw.mnemonic
            wc.privateKey = gw.privateKeyHex
            let resolved = WalletResolver.resolve(wc, testnet: false)
            expect(resolved.error == nil && resolved.address == gw.address,
                   "WalletGenerator \(base.rawValue) resolver match (\(gw.address)) got \(resolved.error ?? resolved.address)")
        }

        // Regression tests for fixed issues.
        if let tb = WalletGenerator.generate(baseChain: .btc, testnet: true) {
            expect(tb.address.hasPrefix("tb1q") && tb.derivationPath == "m/84'/1'/0'/0/0",
                   "WalletGenerator btc testnet address/path")
            expect(BTCAddress.parse(tb.address, testnet: false) == nil, "BTCAddress rejects tb1 on mainnet")
            expect(BTCAddress.parse(tb.address, testnet: true) != nil, "BTCAddress accepts tb1 on testnet")
        } else {
            expect(false, "WalletGenerator btc testnet failed")
        }
        expect(BTCAddress.parse("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", testnet: true) == nil,
               "BTCAddress rejects bc1 on testnet")

        // Uncompressed WIF handling (k=1: 5HpHagT65TZzG1PH3CSu63k8DbpvD8s5ip4nEB3kEsreAnchuDf).
        let uncompWif = "5HpHagT65TZzG1PH3CSu63k8DbpvD8s5ip4nEB3kEsreAnchuDf"
        if let info = BTCAddress.parsePrivateKeyInfo(uncompWif) {
            expect(info.key == U256(1) && !info.compressed, "uncompressed WIF compression flag preserved")
            var segwitWC = WalletConfig()
            segwitWC.chain = .btc
            segwitWC.privateKey = uncompWif
            segwitWC.btcAddressType = "p2wpkh"
            expect(WalletResolver.validate(segwitWC) != nil, "uncompressed WIF rejected for SegWit")
            var legacyWC = WalletConfig()
            legacyWC.chain = .btc
            legacyWC.privateKey = uncompWif
            let legRes = WalletResolver.resolve(legacyWC, testnet: false)
            expect(legRes.error == nil && !legRes.btcCompressed && legRes.address == "1EHNa6Q4Jz2uvNExL497mE43ikXhwF6kZm",
                   "uncompressed WIF derives legacy P2PKH got \(legRes.error ?? legRes.address)")
        } else {
            expect(false, "uncompressed WIF failed to parse")
        }

        // U256 decimal parsing, large display threshold (> UInt64.max), and formatEther (%018llu).
        let bigWei = U256(decimal: "25500000000000000001")
        expect(bigWei?.decimalString == "25500000000000000001", "U256 decimal round-trip > UInt64.max")
        expect(U256(decimal: "123abc") == nil, "U256 decimal rejects non-digits")
        expect(U256.fromDisplay(25.5, decimals: 18) == U256(decimal: "25500000000000000000"),
               "U256.fromDisplay > UInt64.max (25.5 ETH)")
        if let wei = bigWei {
            expect(ExplorerApi.formatEther(wei) == "25.500000000000000001",
                   "ExplorerApi.formatEther preserves 64-bit fraction")
        }

        // Bech32 rejects short data parts and overly long segwit addresses.
        expect(Bech32.decode("bc1abc") == nil, "Bech32 rejects short data part")
        expect(Bech32.decodeSegwitAddress("bc1" + String(repeating: "q", count: 90)) == nil,
               "Bech32 rejects >90 char segwit address")

        // BIP39 NFKD normalization collapses full-width whitespace.
        expect(BIP39.normalize("Abandon\u{3000}ABANDON") == "abandon abandon", "BIP39 NFKD normalize")

        // SecureFile writes with 0600 permissions.
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-selftest-\(UUID().uuidString)")
        let tmpFile = tmpDir.appendingPathComponent("secret.json")
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        do {
            try SecureFile.writeAtomic(Data("{\"ok\":true}".utf8), to: tmpFile)
            let attrs = try FileManager.default.attributesOfItem(atPath: tmpFile.path)
            let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
            expect(perms == 0o600, "SecureFile creates file with 0600 permissions")
        } catch {
            expect(false, "SecureFile.writeAtomic threw: \(error.localizedDescription)")
        }

        // Regression tests for round-2 audit fixes.
        var wsWallet = WalletConfig()
        wsWallet.chain = .eth
        wsWallet.mnemonic = "   \n\t  "
        expect(wsWallet.isQueryOnly, "WalletConfig.isQueryOnly ignores whitespace-only secrets")
        expect(WalletResolver.validate(wsWallet) != nil, "whitespace-only wallet fails validation")

        var dirtyConfig = AppConfig()
        dirtyConfig.settings.feeRateSatPerVByte = 0
        dirtyConfig.settings.tronFeeLimitSun = -100
        let cleanConfig = dirtyConfig.sanitized()
        expect(cleanConfig.settings.feeRateSatPerVByte == 1, "sanitized clamps feeRateSatPerVByte >= 1")
        expect(cleanConfig.settings.tronFeeLimitSun == 0, "sanitized clamps tronFeeLimitSun >= 0")

        let roundTripVal = U256(decimal: "1234500000000000000")!.toDouble(decimals: 18)
        expect(abs(roundTripVal - 1.2345) < 1e-12, "U256.toDouble converts 18-decimal value")

        var threshWallet = WalletConfig()
        threshWallet.chain = .erc20
        threshWallet.token = TokenConfig.usdt
        threshWallet.threshold = 100
        threshWallet.sweepMode = .excess
        var rt = WalletRuntime(configID: threshWallet.id, resolved: WalletResolver.resolve(threshWallet, testnet: false))
        rt.balanceRaw = U256(100_000_000) // exactly 100 USDT
        rt.balanceDisplay = 100
        expect(!rt.isAboveThreshold, "WalletRuntime.isAboveThreshold (.excess) false when balance == threshold")
        rt.balanceRaw = U256(100_000_001)
        expect(rt.isAboveThreshold, "WalletRuntime.isAboveThreshold (.excess) true when balance > threshold")
        threshWallet.sweepMode = .all
        rt = WalletRuntime(configID: threshWallet.id, resolved: WalletResolver.resolve(threshWallet, testnet: false))
        rt.balanceRaw = U256(100_000_000)
        expect(rt.isAboveThreshold, "WalletRuntime.isAboveThreshold (.all) true when balance == threshold")

        // WalletAutoDetector tests.
        let detEmpty = WalletAutoDetector.detect(input: "   ")
        expect(detEmpty.sourceKind == .empty && !detEmpty.isRecognized, "detector empty input")

        let detHex = WalletAutoDetector.detect(input: "0x" + String(repeating: "1", count: 64))
        expect(detHex.sourceKind == .hexPrivateKey && detHex.normalizedInput == String(repeating: "1", count: 64),
               "detector strips 0x from 64-char hex private key")
        expect(detHex.candidates.contains(where: { $0.chain == .btc && $0.btcAddressType == .p2wpkh })
               && detHex.candidates.contains(where: { $0.chain == .eth && $0.address == "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A" })
               && detHex.candidates.contains(where: { $0.chain == .tron && $0.address == "TCLBgkbfVkJroVBJVqBEsxtPNQEQMTQCLQ" }),
               "detector hex key derives BTC + ETH + TRON candidates")

        let detCompWif = WalletAutoDetector.detect(input: "KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn")
        expect(detCompWif.sourceKind == .btcWIF(compressed: true, isTestnetPrefix: false)
               && detCompWif.candidates.count == 3
               && detCompWif.candidates.allSatisfy({ $0.chain == .btc }),
               "detector compressed WIF locks BTC with 3 address types")

        let detUncompWif = WalletAutoDetector.detect(input: uncompWif)
        expect(detUncompWif.sourceKind == .btcWIF(compressed: false, isTestnetPrefix: false)
               && detUncompWif.candidates.count == 1
               && detUncompWif.candidates.first?.address == "1EHNa6Q4Jz2uvNExL497mE43ikXhwF6kZm",
               "detector uncompressed WIF locks legacy P2PKH only")

        let detTronAddr = WalletAutoDetector.detect(input: "TCLBgkbfVkJroVBJVqBEsxtPNQEQMTQCLQ")
        expect(detTronAddr.sourceKind == .tronAddress
               && detTronAddr.inputMode == .addressOnly
               && detTronAddr.candidates.map(\.chain) == [.tron, .trc20],
               "detector TRON address infers TRX/TRC20 query-only")

        let detEthAddr = WalletAutoDetector.detect(input: "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A")
        expect(detEthAddr.sourceKind == .ethAddress
               && detEthAddr.inputMode == .addressOnly
               && detEthAddr.candidates.map(\.chain) == [.eth, .erc20],
               "detector ETH address infers ETH/ERC20 query-only")

        let detBtcAddr = WalletAutoDetector.detect(input: "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4")
        expect(detBtcAddr.sourceKind == .btcAddress(isTestnetPrefix: false)
               && detBtcAddr.candidates.count == 1
               && detBtcAddr.candidates.first?.chain == .btc,
               "detector BTC address locks BTC query-only")

        let detMn = WalletAutoDetector.detect(input: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about")
        expect(detMn.sourceKind == .mnemonic(wordCount: 12)
               && detMn.candidates.first(where: { $0.id == "btc-p2wpkh" })?.address == "bc1qcr8te4kr609gcawutmrza0j4xv80jy8z306fyu"
               && detMn.candidates.contains(where: { $0.chain == .eth })
               && detMn.candidates.contains(where: { $0.chain == .tron }),
               "detector BIP39 mnemonic derives BTC/ETH/TRON candidates")

        let detBad = WalletAutoDetector.detect(input: "not-a-valid-secret")
        expect(!detBad.isRecognized, "detector rejects invalid input")

        // TokenCatalog & TronApi account overview parsing + deduplicated totalCNY tests.
        expect(TokenCatalog.lookupTron(contract: "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t")?.symbol == "USDT",
               "TokenCatalog resolves TRON USDT")
        expect(TokenCatalog.lookupTron(contract: "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb") == nil,
               "TokenCatalog rejects unknown/spam TRC20 contract")
        expect(TokenCatalog.lookupEth(contract: "0xA0b86991c6218b36c1d19D4a2e9Eb0cE3606eB48")?.symbol == "USDC",
               "TokenCatalog resolves ETH USDC case-insensitively")

        let tronJSON = """
        {"success":true,"data":[{"balance":123456789,"trc20":[{"T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb":"999999999"},{"TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t":"500000000"}]}]}
        """
        if let ov = try? TronApi.parseAccountOverview(data: Data(tronJSON.utf8)) {
            expect(ov.isActivated && ov.trxSun == 123_456_789 && ov.trc20Balances.count == 2,
                   "TronApi.parseAccountOverview parses TRX + TRC20 holdings")
        } else {
            expect(false, "TronApi.parseAccountOverview failed on valid payload")
        }
        let unactJSON = "{\"success\":true,\"data\":[]}"
        if let ov = try? TronApi.parseAccountOverview(data: Data(unactJSON.utf8)) {
            expect(!ov.isActivated && ov.trxSun == 0 && ov.trc20Balances.isEmpty,
                   "TronApi.parseAccountOverview handles unactivated account")
        } else {
            expect(false, "TronApi.parseAccountOverview failed on unactivated payload")
        }

        // Deduplicated totalCNY: TRX + USDT extra holding sums both, and adding USDT separately does not double-count.
        var trxWC = WalletConfig()
        trxWC.id = "w-trx"
        trxWC.chain = .tron
        trxWC.addressOverride = "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"
        var rtTrx = WalletRuntime(configID: trxWC.id, resolved: WalletResolver.resolve(trxWC, testnet: false))
        rtTrx.valueCNY = 1000
        rtTrx.extraHoldings = [
            TokenHolding(id: "tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t", contract: "tr7nhqjekqxgtci8q8zy4pl8otszgjlj6t",
                         symbol: "USDT", decimals: 6, balanceRaw: U256(500_000_000), balanceDisplay: 500,
                         priceId: "tether", usdPrice: nil, isKnown: true, priceCNY: 6.7, valueCNY: 3350)
        ]
        var usdtWC = WalletConfig()
        usdtWC.id = "w-usdt"
        usdtWC.chain = .trc20
        usdtWC.addressOverride = "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"
        usdtWC.token = TokenConfig.tronUsdt
        var rtUsdt = WalletRuntime(configID: usdtWC.id, resolved: WalletResolver.resolve(usdtWC, testnet: false))
        rtUsdt.valueCNY = 3350
        rtUsdt.extraHoldings = [
            TokenHolding(id: "native", contract: "", symbol: "TRX", decimals: 6,
                         balanceRaw: U256(123_456_789), balanceDisplay: 123.456789,
                         priceId: "tron", usdPrice: nil, isKnown: true, priceCNY: 1.88, valueCNY: 1000)
        ]
        expect(abs(MonitorEngine.computeTotalCNY(runtimes: [rtTrx]) - 4350) < 1e-9,
               "computeTotalCNY includes extra holdings on single wallet")
        expect(abs(MonitorEngine.computeTotalCNY(runtimes: [rtTrx, rtUsdt]) - 4350) < 1e-9,
               "computeTotalCNY deduplicates overlapping TRX + USDT wallets")
        var rtUsdtFailed = rtUsdt
        rtUsdtFailed.valueCNY = 0
        rtUsdtFailed.lastError = "HTTP 429"
        expect(abs(MonitorEngine.computeTotalCNY(runtimes: [rtTrx, rtUsdtFailed]) - 4350) < 1e-9,
               "computeTotalCNY does not let errored wallet zero out valid extra holding")

        // AddressLookupService parsing & secret rejection tests.
        switch AddressLookupService.parseAddress("   ") {
        case .empty: expect(true, "lookup empty address")
        default: expect(false, "lookup empty address")
        }
        switch AddressLookupService.parseAddress("T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb") {
        case .valid(.tron(_, let base58)):
            expect(base58 == "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb", "lookup parses TRON address")
        default:
            expect(false, "lookup failed to parse TRON address")
        }
        switch AddressLookupService.parseAddress("0x19e7e376e7c213b7e7e7e46cc70a5dd086daff2a") {
        case .valid(.eth(_, let checksum)):
            expect(checksum == "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A", "lookup normalizes ETH checksum")
        default:
            expect(false, "lookup failed to parse ETH address")
        }
        switch AddressLookupService.parseAddress("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4") {
        case .valid(.btc(_, let type, let isTestnet)):
            expect(type == .p2wpkh && !isTestnet, "lookup parses BTC mainnet P2WPKH")
        default:
            expect(false, "lookup failed to parse BTC mainnet address")
        }
        switch AddressLookupService.parseAddress("tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx") {
        case .valid(.btc(_, let type, let isTestnet)):
            expect(type == .p2wpkh && isTestnet, "lookup parses BTC testnet P2WPKH")
        default:
            expect(false, "lookup failed to parse BTC testnet address")
        }
        switch AddressLookupService.parseAddress(String(repeating: "1", count: 64)) {
        case .rejectedSecret: expect(true, "lookup rejects 64-char hex private key")
        default: expect(false, "lookup should reject 64-char hex private key")
        }
        switch AddressLookupService.parseAddress("KwDiBf89QgGbjEhKnhXJuH7LrciVrZi3qYjgd9M7rFU73sVHnoWn") {
        case .rejectedSecret: expect(true, "lookup rejects WIF private key")
        default: expect(false, "lookup should reject WIF private key")
        }
        switch AddressLookupService.parseAddress("abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about") {
        case .rejectedSecret: expect(true, "lookup rejects BIP39 mnemonic")
        default: expect(false, "lookup should reject BIP39 mnemonic")
        }
        switch AddressLookupService.parseAddress("not-an-address") {
        case .invalid: expect(true, "lookup rejects invalid input")
        default: expect(false, "lookup should reject invalid input")
        }

        // Rate-limit defaults, minimum clamping, and backoff helpers
        var cfg = AppConfig()
        expect(cfg.settings.checkIntervalSeconds == Settings.defaultCheckInterval, "default check interval is 120s")
        expect(cfg.providers.priceCacheSeconds == ProviderConfig.defaultPriceCacheSeconds, "default price cache is 120s")
        cfg.settings.checkIntervalSeconds = 5
        cfg.providers.priceCacheSeconds = 5
        let sanitizedCfg = cfg.sanitized()
        expect(sanitizedCfg.settings.checkIntervalSeconds == Settings.minCheckInterval, "sanitized clamps check interval to 60s min")
        expect(sanitizedCfg.providers.priceCacheSeconds == ProviderConfig.minPriceCacheSeconds, "sanitized clamps price cache to 60s min")
        cfg.settings.checkIntervalSeconds = 99999
        expect(cfg.settings.clampedInterval == Settings.maxCheckInterval, "clampedInterval caps at 3600s")
        expect(HostRateLimiter.minInterval(forHost: "api.trongrid.io", headers: [:]) >= 1.2, "trongrid unkeyed min interval >= 1.2s")
        expect(HostRateLimiter.minInterval(forHost: "api.trongrid.io", headers: ["TRON-PRO-API-KEY": "abc"]) < 1.0, "trongrid keyed min interval relaxed")
        expect(HostRateLimiter.minInterval(forHost: "api.coingecko.com", headers: [:]) >= 2.0, "coingecko unkeyed min interval >= 2.0s")
        expect(HostRateLimiter.parseRetryAfter("3") == 3.0, "Retry-After numeric parsed")
        expect(HostRateLimiter.parseRetryAfter("999") == 12.0, "Retry-After capped at 12s")
        expect(HostRateLimiter.parseRetryAfter("invalid") == nil, "Retry-After invalid ignored")

        // Transfer eligibility & recipient validation
        let trxAsset = TransferAsset(id: "native", baseChain: .tron, symbol: "TRX", contract: "", decimals: 6,
                                     balanceRaw: U256(1_000_000), balanceDisplay: 1.0, priceCNY: 1.8, isNative: true, isKnown: true)
        expect(MonitorEngine.evaluateTransferEligibility(canSweep: false, isBusy: false, hasConfigError: false, asset: trxAsset, nativeBalanceRaw: U256(1_000_000), tronFeeLimitSun: 0).isAvailable == false, "query-only wallet cannot transfer")
        expect(MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: true, hasConfigError: false, asset: trxAsset, nativeBalanceRaw: U256(1_000_000), tronFeeLimitSun: 0).isAvailable == false, "busy wallet cannot transfer")
        expect(MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: trxAsset, nativeBalanceRaw: U256(1_000_000), tronFeeLimitSun: 0).isAvailable == true, "funded TRX wallet can transfer")

        let usdtTrc20 = TransferAsset(id: "tr7", baseChain: .tron, symbol: "USDT", contract: TokenConfig.tronUsdt.contract, decimals: 6,
                                      balanceRaw: U256(5_000_000), balanceDisplay: 5.0, priceCNY: 6.7, isNative: false, isKnown: true)
        let trc20Warn = MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: usdtTrc20, nativeBalanceRaw: U256(1_000_000), tronFeeLimitSun: 0)
        expect(trc20Warn.isAvailable && trc20Warn.warning != nil, "TRC20 with fee_limit=0 warns")

        let unknownTrc20 = TransferAsset(id: "x", baseChain: .tron, symbol: "FAKE", contract: TokenConfig.tronUsdt.contract, decimals: 6,
                                         balanceRaw: U256(100), balanceDisplay: 1, priceCNY: nil, isNative: false, isKnown: false)
        expect(MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: unknownTrc20, nativeBalanceRaw: U256(1_000_000), tronFeeLimitSun: 30_000_000).isAvailable == false, "unknown token cannot transfer")

        let btcDust = TransferAsset(id: "native", baseChain: .btc, symbol: "BTC", contract: "", decimals: 8,
                                    balanceRaw: U256(500), balanceDisplay: 0.000005, priceCNY: nil, isNative: true, isKnown: true)
        expect(MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: btcDust, nativeBalanceRaw: U256(500), tronFeeLimitSun: 0).isAvailable == false, "BTC dust cannot transfer")

        let usdtErc20 = TransferAsset(id: "erc", baseChain: .eth, symbol: "USDT", contract: TokenConfig.usdt.contract, decimals: 6,
                                      balanceRaw: U256(1_000_000), balanceDisplay: 1.0, priceCNY: 6.7, isNative: false, isKnown: true)
        expect(MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: usdtErc20, nativeBalanceRaw: .zero, tronFeeLimitSun: 0).isAvailable == false, "ERC20 with 0 ETH gas cannot transfer")
        expect(MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: usdtErc20, nativeBalanceRaw: U256(1_000_000_000_000_000), tronFeeLimitSun: 0).isAvailable == true, "ERC20 with ETH gas can transfer")

        expect(MonitorEngine.validateRecipient("T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwc", baseChain: .tron, sourceAddress: "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb", testnet: false).isValid == false, "invalid TRON checksum rejected")
        expect(MonitorEngine.validateRecipient("T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb", baseChain: .tron, sourceAddress: "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb", testnet: false).isSelfTransfer == true, "self transfer flagged")
        expect(MonitorEngine.validateRecipient("0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A", baseChain: .eth, sourceAddress: "0x0000000000000000000000000000000000000001", testnet: false).isValid == true, "valid ETH recipient accepted")
        expect(MonitorEngine.validateRecipient("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", baseChain: .btc, sourceAddress: "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa", testnet: false).isValid == true, "valid BTC mainnet recipient accepted")
        expect(MonitorEngine.validateRecipient("tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx", baseChain: .btc, sourceAddress: "1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa", testnet: false).isValid == false, "BTC testnet rejected on mainnet")

        // Multicall3 ABI encode/decode tests
        if let usdtBytes = ETHAddress.parse(TokenConfig.usdt.contract),
           let ownerBytes = ETHAddress.parse("0x0000000000000000000000000000000000000001") {
            let encoded = EthApi.encodeMulticall3ERC20Balances(contracts: [usdtBytes], owner: ownerBytes)
            let expectedSelector = Array(Hashing.keccak256(Array("aggregate3((address,bool,bytes)[])".utf8)).prefix(4))
            expect(Array(encoded.prefix(4)) == expectedSelector, "Multicall3 selector matches aggregate3")
            expect(encoded.count == 4 + 32 + 32 + 32 + 192, "Multicall3 encoded length matches ABI")
        }
        // Construct synthetic ABI Result[] with 1 success (value=1_000_000) and 1 failure.
        func abiWord(_ v: UInt64) -> [UInt8] {
            var w = [UInt8](repeating: 0, count: 32)
            for i in 0..<8 { w[31 - i] = UInt8((v >> (i * 8)) & 0xff) }
            return w
        }
        let tuple0 = abiWord(1) + abiWord(64) + abiWord(32) + abiWord(1_000_000) // 128 bytes
        let tuple1 = abiWord(0) + abiWord(64) + abiWord(0) // 96 bytes
        let mcResp = abiWord(32) + abiWord(2) + abiWord(64) + abiWord(64 + 128) + tuple0 + tuple1
        if let decoded = EthApi.decodeMulticall3ERC20Balances(hex: "0x" + Hex.encode(mcResp), count: 2) {
            expect(decoded.count == 2 && decoded[0] == U256(1_000_000) && decoded[1] == nil, "Multicall3 decoder handles success & failure")
        } else {
            expect(false, "Multicall3 decoder failed on valid ABI payload")
        }

        // Explorer URL, EVM presets, fiat formatting, address book & wallet reordering
        expect(ExplorerURL.address("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", baseChain: .btc, testnet: false)?.absoluteString == "https://mempool.space/address/bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", "BTC mainnet explorer URL")
        expect(ExplorerURL.address("tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx", baseChain: .btc, testnet: true)?.absoluteString == "https://mempool.space/testnet/address/tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx", "BTC testnet explorer URL")
        expect(ExplorerURL.address("0xabc", baseChain: .eth, evmChainId: 42161)?.absoluteString == "https://arbiscan.io/address/0xabc", "Arbitrum explorer URL")
        expect(ExplorerURL.transaction("dry-run", baseChain: .tron) == nil, "dry-run has no explorer tx URL")
        expect(ExplorerURL.contract("TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", baseChain: .tron)?.absoluteString == "https://tronscan.org/#/contract/TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", "TRON contract explorer URL")
        expect(EVMNetworkPreset.all.count >= 6, "EVM presets populated")
        expect(Format.fiat(1234.5, currency: .usd) == "$1,234.50", "USD fiat formatting")
        expect(Format.fiatCompact(2500, currency: .usd) == "$2.5k", "USD compact formatting")

        var abCfg = AppConfig()
        expect(abCfg.settings.fiatCurrency == .cny && !abCfg.settings.useKeychainForSecrets, "defaults keep CNY and plaintext config")
        let contact = AddressBookEntry(id: "c1", label: "冷钱包", chain: .tron, address: "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb")
        abCfg.upsertContact(contact)
        expect(abCfg.addressBook.count == 1, "address book upsert")
        abCfg.removeContact(id: "c1")
        expect(abCfg.addressBook.isEmpty, "address book remove")
        var wA = WalletConfig(); wA.id = "A"
        var wB = WalletConfig(); wB.id = "B"
        abCfg.wallets = [wA, wB]
        abCfg.moveWallet(fromID: "B", toID: "A")
        expect(abCfg.wallets.map(\.id) == ["B", "A"], "wallet reorder moves B before A")

        // Regression tests for DNS/network retry, host error context, safe fee arithmetic & token casing.
        expect(HTTP.isRetryableURLError(URLError(.cannotFindHost)), "retryable: cannotFindHost")
        expect(HTTP.isRetryableURLError(URLError(.dnsLookupFailed)), "retryable: dnsLookupFailed")
        expect(HTTP.isRetryableURLError(URLError(.timedOut)), "retryable: timedOut")
        expect(HTTP.isRetryableURLError(URLError(.networkConnectionLost)), "retryable: networkConnectionLost")
        expect(HTTP.isRetryableURLError(URLError(.cannotConnectToHost)), "retryable: cannotConnectToHost")
        expect(!HTTP.isRetryableURLError(URLError(.badURL)), "non-retryable: badURL")
        expect(!HTTP.isRetryableURLError(URLError(.cancelled)), "non-retryable: cancelled")
        let hostErr = HTTP.formatNetworkError(URLError(.cannotFindHost), url: URL(string: "https://api.trongrid.io/v1/accounts/x")!)
        expect(hostErr.localizedDescription.hasPrefix("[api.trongrid.io] "), "formatNetworkError prefixes host")

        expect(TxService.safeUInt64Ceil(Double.nan) == 0, "safeUInt64Ceil handles NaN")
        expect(TxService.safeUInt64Ceil(-5.0) == 0, "safeUInt64Ceil handles negative")
        expect(TxService.safeUInt64Ceil(Double.infinity) == 0, "safeUInt64Ceil handles infinity")
        expect(TxService.safeUInt64Ceil(1e30) == UInt64.max - 1, "safeUInt64Ceil caps huge float")
        expect(TxService.safeUInt64Ceil(10.1) == 11, "safeUInt64Ceil rounds up")
        expect(TxService.safeFeeSats(vsize: 140, rate: 2, factor: 1.15, addOne: true) == 323, "safeFeeSats normal calculation")
        expect(TxService.safeFeeSats(vsize: Int.max, rate: Int.max, factor: 1e10, addOne: true) == UInt64.max, "safeFeeSats caps extreme overflow")

        expect(TokenCatalog.lookupTron(contract: TokenConfig.tronUsdt.contract.lowercased())?.contract == TokenConfig.tronUsdt.contract,
               "TokenCatalog preserves canonical TRON contract case")
        expect(AddressLookupResult(
            address: "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb",
            baseChain: .tron,
            chainLabel: "TRON",
            isTestnet: false,
            isActivated: true,
            fiat: .usd,
            holdings: [],
            unpricedItems: [],
            totalCNY: 12.34,
            priceWarning: nil,
            note: nil,
            queriedAt: Date()
        ).fiat == .usd, "AddressLookupResult preserves queried fiat currency")

        // Closed-loop wallet cryptographic + disk persistence verification tests.
        for base in [Chain.btc, .eth, .tron] {
            if let gw = WalletGenerator.generate(baseChain: base) {
                var vw = WalletConfig()
                vw.name = "vault-\(base.rawValue)"
                vw.chain = gw.chain
                vw.mnemonic = gw.mnemonic
                vw.privateKey = gw.privateKeyHex
                vw.derivationPath = gw.derivationPath
                vw.isVault = true
                let steps = WalletGenerator.verifyCryptographically(wallet: vw, expectedAddress: gw.address, testnet: false)
                expect(steps.count == 2 && steps.allSatisfy(\.passed), "WalletGenerator.verifyCryptographically passes for \(base.rawValue)")
                let badSteps = WalletGenerator.verifyCryptographically(wallet: vw, expectedAddress: "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb", testnet: false)
                expect(!badSteps.allSatisfy(\.passed), "WalletGenerator.verifyCryptographically rejects mismatched address for \(base.rawValue)")

                if base == .tron {
                    let vTmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-verify-\(UUID().uuidString)")
                    let vCfgURL = vTmpDir.appendingPathComponent("config.json")
                    defer { try? FileManager.default.removeItem(at: vTmpDir) }
                    var testCfg = AppConfig()
                    testCfg.wallets = [vw]
                    if let encoded = try? JSONEncoder().encode(testCfg) {
                        try? SecureFile.writeAtomic(encoded, to: vCfgURL)
                        let diskOK = WalletGenerator.verifyPersistedOnDisk(walletID: vw.id, expectedAddress: gw.address, testnet: false, configURL: vCfgURL)
                        expect(diskOK.passed, "WalletGenerator.verifyPersistedOnDisk passes on persisted config")
                        let diskMiss = WalletGenerator.verifyPersistedOnDisk(walletID: "missing-id", expectedAddress: gw.address, testnet: false, configURL: vCfgURL)
                        expect(!diskMiss.passed, "WalletGenerator.verifyPersistedOnDisk fails when wallet missing")
                    } else {
                        expect(false, "failed to encode test config for verifyPersistedOnDisk")
                    }
                }
            }
        }

        // Token-before-native transfer ordering tests.
        let orderedAssets = MonitorEngine.orderedForTransfer(
            [trxAsset, usdtTrc20],
            isNative: { $0.isNative },
            value: { asset in asset.priceCNY.map { p in p * asset.balanceDisplay } }
        )
        expect(orderedAssets.map(\.symbol) == ["USDT", "TRX"], "orderedForTransfer places TRC20 token before native TRX")

        // Saved destinations sorting & deduplication + auto-transfer readiness tests.
        var srcW = WalletConfig()
        srcW.id = "src-1"
        srcW.name = "热钱包"
        srcW.chain = .tron
        srcW.privateKey = String(repeating: "1", count: 64) // TCLBgkbfVkJroVBJVqBEsxtPNQEQMTQCLQ
        srcW.threshold = 100
        srcW.sweepEnabled = true

        var vaultW = WalletConfig()
        vaultW.id = "vault-1"
        vaultW.name = "冷库一号"
        vaultW.chain = .tron
        vaultW.privateKey = String(repeating: "0", count: 63) + "1" // TMVQGm1qAQYVdetCeGRRkTWYYrLXuHK2HC
        vaultW.isVault = true
        vaultW.verifiedLocally = true

        let srcResolved = WalletResolver.resolve(srcW, testnet: false)
        let vaultResolved = WalletResolver.resolve(vaultW, testnet: false)
        let abEntry = AddressBookEntry(id: "ab1", label: "外部地址", chain: .tron, address: "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb")
        let dests = MonitorEngine.savedDestinations(
            for: .tron,
            excludingSource: srcResolved.address,
            wallets: [srcW, vaultW],
            addressBook: [abEntry],
            testnet: false
        )
        expect(dests.count == 2 && dests.first?.isVault == true && dests.first?.isVerified == true,
               "savedDestinations excludes source and prioritizes verified vault first")

        // Readiness: missing target fails, self-transfer fails, loop target fails, valid vault passes.
        let rtNoTarget = WalletRuntime(configID: srcW.id, resolved: srcResolved)
        expect(!MonitorEngine.evaluateAutoTransferReadiness(rt: rtNoTarget, settings: Settings(), allWallets: [srcW, vaultW]).isReady,
               "autoTransferReadiness rejects missing target")

        srcW.targetAddress = srcResolved.address
        let rtSelf = WalletRuntime(configID: srcW.id, resolved: WalletResolver.resolve(srcW, testnet: false))
        expect(!MonitorEngine.evaluateAutoTransferReadiness(rt: rtSelf, settings: Settings(), allWallets: [srcW, vaultW]).isReady,
               "autoTransferReadiness rejects self-transfer")

        srcW.targetAddress = vaultResolved.address
        var loopVault = vaultW
        loopVault.isVault = false
        loopVault.sweepEnabled = true
        let rtLoop = WalletRuntime(configID: srcW.id, resolved: WalletResolver.resolve(srcW, testnet: false))
        expect(!MonitorEngine.evaluateAutoTransferReadiness(rt: rtLoop, settings: Settings(), allWallets: [srcW, loopVault]).isReady,
               "autoTransferReadiness rejects target wallet that also has auto-transfer enabled")

        let rtReady = WalletRuntime(configID: srcW.id, resolved: WalletResolver.resolve(srcW, testnet: false))
        let readyRes = MonitorEngine.evaluateAutoTransferReadiness(rt: rtReady, settings: Settings(), allWallets: [srcW, vaultW])
        expect(readyRes.isReady && readyRes.resolvedTarget == vaultResolved.address && readyRes.resolvedTargetLabel == "冷库一号",
               "autoTransferReadiness passes with verified vault target")

        var vaultSanitize = AppConfig()
        vaultW.sweepEnabled = true
        vaultW.nativeGasReserve = -5
        vaultSanitize.wallets = [vaultW]
        vaultSanitize.settings.maxConsecutiveAutoTransferFailures = 0
        let cleanVaultCfg = vaultSanitize.sanitized()
        expect(cleanVaultCfg.wallets.first?.sweepEnabled == false && cleanVaultCfg.wallets.first?.nativeGasReserve == 0 && cleanVaultCfg.settings.maxConsecutiveAutoTransferFailures == 1,
               "sanitized forces vault sweepEnabled=false and clamps gas reserve & failure limit")

        // Additional logic safety guards: gasReserve >= threshold, incoming-target loop,
        // non-sweep invalid target validation, and safe detachment when deleting a target wallet.
        var badReserveW = srcW
        badReserveW.nativeGasReserve = 100 // == threshold (100)
        expect(WalletResolver.validate(badReserveW, testnet: false) != nil,
               "WalletResolver.validate rejects nativeGasReserve >= threshold")
        let rtBadReserve = WalletRuntime(configID: badReserveW.id, resolved: WalletResolver.resolve(badReserveW, testnet: false))
        expect(!MonitorEngine.evaluateAutoTransferReadiness(rt: rtBadReserve, settings: Settings(), allWallets: [badReserveW, vaultW]).isReady,
               "autoTransferReadiness rejects nativeGasReserve >= threshold")

        var incomingTargetW = vaultW
        incomingTargetW.isVault = false
        incomingTargetW.threshold = 50
        incomingTargetW.targetAddress = "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"
        let rtIncomingTarget = WalletRuntime(configID: incomingTargetW.id, resolved: WalletResolver.resolve(incomingTargetW, testnet: false))
        expect(!MonitorEngine.evaluateAutoTransferReadiness(rt: rtIncomingTarget, settings: Settings(), allWallets: [srcW, incomingTargetW]).isReady,
               "autoTransferReadiness rejects wallet already targeted by another auto-transfer wallet")

        var badTargetNoSweep = srcW
        badTargetNoSweep.sweepEnabled = false
        badTargetNoSweep.targetAddress = "not-a-valid-tron-addr"
        expect(WalletResolver.validate(badTargetNoSweep, testnet: false) != nil,
               "WalletResolver.validate rejects malformed targetAddress even when sweepEnabled is false")

        var detachCfg = AppConfig()
        detachCfg.wallets = [srcW, vaultW]
        expect(detachCfg.walletsTargeting(walletID: vaultW.id, testnet: false).map(\.id) == [srcW.id],
               "walletsTargeting identifies source wallets referencing a vault")
        let affectedNames = detachCfg.removeAndDetachDependents(id: vaultW.id, testnet: false)
        expect(affectedNames == ["热钱包"]
               && detachCfg.wallets.count == 1
               && detachCfg.wallets[0].targetAddress.isEmpty
               && !detachCfg.wallets[0].sweepEnabled
               && detachCfg.wallets[0].autoTransferPausedReason != nil,
               "removeAndDetachDependents pauses & clears target on dependent source wallets")
    }
}