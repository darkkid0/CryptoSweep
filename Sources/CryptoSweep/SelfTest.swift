import Foundation

/// Offline self-test for the cryptography core. Every expected value below was
/// generated/verified against independent implementations (Python hashlib /
/// pycryptodome / eth-keys / the bitcoin/bips official test vectors).
enum SelfTest {
    private static var passed = 0
    private static var failed: [String] = []

    static func run() -> Bool {
        passed = 0
        failed = []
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
        testAdversarialRegressions()
        testRound1ReReviewRegressions()
        testRound2ReReviewRegressions()
        testRound3ReReviewRegressions()
        testRound4ReReviewRegressions()
        testRound5ReReviewRegressions()
        testRound8ReReviewRegressions()
        testRound9ReReviewRegressions()
        testRound10ReReviewRegressions()
        testRound12ReReviewRegressions()
        testRound13ReReviewRegressions()
        testRound14ReReviewRegressions()
        testConfigEncryptionAndICloudSync()
        testLocalization()
        testUpdateService()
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
            } else {
                expect(false, "U256 mulmod associativity #\(i) returned nil")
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
            } else {
                expect(false, "signature deterministic returned nil (\(label))")
            }

            guard let pub = Secp256k1.publicKey(fromPrivate: d) else {
                expect(false, "publicKey derivation failed (\(label))")
                continue
            }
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
        } else {
            expect(false, "BIP32: masterPub parse failed for hardened check")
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
        } else {
            expect(false, "bigWei failed to parse")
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
        case .valid(.btc(_, let typeLabel, let isTestnet)):
            expect(typeLabel == "P2WPKH" && !isTestnet, "lookup parses BTC mainnet P2WPKH")
        default:
            expect(false, "lookup failed to parse BTC mainnet address")
        }
        switch AddressLookupService.parseAddress("tb1qw508d6qejxtdg4y5r3zarvary0c5xw7kxpjzsx") {
        case .valid(.btc(_, let typeLabel, let isTestnet)):
            expect(typeLabel == "P2WPKH" && isTestnet, "lookup parses BTC testnet P2WPKH")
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
        expect(cfg.settings.checkIntervalSeconds == 120, "default check interval is 120s")
        expect(cfg.providers.priceCacheSeconds == 120, "default price cache is 120s")
        cfg.settings.checkIntervalSeconds = 5
        cfg.providers.priceCacheSeconds = 5
        let sanitizedCfg = cfg.sanitized()
        expect(sanitizedCfg.settings.checkIntervalSeconds == 60, "sanitized clamps check interval to 60s min")
        expect(sanitizedCfg.providers.priceCacheSeconds == 60, "sanitized clamps price cache to 60s min")
        cfg.settings.checkIntervalSeconds = 99999
        expect(cfg.settings.clampedInterval == 3600, "clampedInterval caps at 3600s")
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
        let trc20ZeroFee = MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: usdtTrc20, nativeBalanceRaw: U256(1_000_000), tronFeeLimitSun: 0)
        expect(!trc20ZeroFee.isAvailable, "TRC20 with fee_limit=0 is blocked (java-tron rejects fee_limit == 0)")
        let trc20LowTrx = MonitorEngine.evaluateTransferEligibility(canSweep: true, isBusy: false, hasConfigError: false, asset: usdtTrc20, nativeBalanceRaw: .zero, tronFeeLimitSun: 65_000_000)
        expect(trc20LowTrx.isAvailable && trc20LowTrx.warning != nil, "TRC20 with valid fee_limit and 0 TRX warns")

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
        } else {
            expect(false, "Multicall3 test addresses failed to parse")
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
        let validEthAddr = "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A"
        expect(ExplorerURL.address(validEthAddr, baseChain: .eth, evmChainId: 42161)?.absoluteString == "https://arbiscan.io/address/\(validEthAddr)", "Arbitrum explorer URL")
        expect(ExplorerURL.address("0xabc", baseChain: .eth, evmChainId: 42161) == nil, "ExplorerURL rejects malformed short ETH address")
        expect(ExplorerURL.address("\(validEthAddr)/../../evil?x=1", baseChain: .eth, evmChainId: 1) == nil, "ExplorerURL rejects path/query injection")
        expect(ExplorerURL.transaction("dry-run", baseChain: .tron) == nil, "dry-run has no explorer tx URL")
        expect(ExplorerURL.transaction(String(repeating: "a", count: 64), baseChain: .tron, isDryRun: true) == nil, "isDryRun=true suppresses real-looking TRON txid URL")
        expect(ExplorerURL.transaction(String(repeating: "a", count: 64), baseChain: .tron, testnet: true)?.absoluteString == "https://nile.tronscan.org/#/transaction/\(String(repeating: "a", count: 64))", "TRON testnet tx explorer URL")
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
            } else {
                expect(false, "WalletGenerator.generate failed for \(base.rawValue)")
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

    // MARK: - Adversarial Regression Tests (C1–C10, H1–H17, M1–M14, P3)

    private final class MockKeychainBackend: KeychainBackend {
        var storage: [String: String] = [:]
        var forcedLoadError: OSStatus?
        var failStoreOnAccount: String?
        var failDelete = false

        private func key(_ s: String, _ a: String) -> String { "\(s)|\(a)" }

        func load(service: String, account: String) -> KeychainHelper.LoadResult {
            if let err = forcedLoadError { return .error(err) }
            if let v = storage[key(service, account)] { return .found(v) }
            return .notFound
        }

        func store(_ value: String, service: String, account: String) -> Bool {
            if let target = failStoreOnAccount, account == target { return false }
            if value.isEmpty { return delete(service: service, account: account) }
            storage[key(service, account)] = value
            return true
        }

        func delete(service: String, account: String) -> Bool {
            if failDelete { return false }
            storage.removeValue(forKey: key(service, account))
            return true
        }
    }

    private static func testAdversarialRegressions() {
        // 1. U256 shiftedRight(k >= 64), hex sign rejection, exact decimalString parser, safe toDouble.
        let topLimb = U256(limbsMSB: [0x1234_5678_9abc_def0, 0x0fed_cba9_8765_4321, 0, 0])
        expect(topLimb.shiftedRight(64) == U256(limbsMSB: [0, 0x1234_5678_9abc_def0, 0x0fed_cba9_8765_4321, 0]),
               "U256.shiftedRight(64) moves MSB limb downward")
        expect(topLimb.shiftedRight(128) == U256(limbsMSB: [0, 0, 0x1234_5678_9abc_def0, 0x0fed_cba9_8765_4321]),
               "U256.shiftedRight(128) shifts 2 limbs right")
        expect(topLimb.shiftedRight(192) == U256(limbsMSB: [0, 0, 0, 0x1234_5678_9abc_def0]),
               "U256.shiftedRight(192) shifts 3 limbs right")
        expect(topLimb.shiftedRight(68) == topLimb.shiftedRight(64).shiftedRight(4),
               "U256.shiftedRight(68) matches chained 64+4 shift")
        expect(U256(limbsMSB: [0x8000_0000_0000_0000, 0, 0, 0]).shiftedRight(255) == U256.one,
               "U256.shiftedRight(255) extracts top bit")
        expect(topLimb.shiftedRight(0) == topLimb && topLimb.shiftedRight(-5) == topLimb,
               "U256.shiftedRight(<=0) is identity")
        expect(U256(hex: "+1") == nil && U256(hex: "-1") == nil && U256(hex: "0x+ab") == nil,
               "U256(hex:) rejects sign characters")

        // Pure-string exact 18-decimal parsing (exceeds IEEE-754 Double 53-bit precision).
        let exact18 = U256(decimalString: "1234567890123456.123456789012345678", decimals: 18)
        expect(exact18?.decimalString == "1234567890123456123456789012345678",
               "U256(decimalString:decimals:) preserves full 34-digit 18-decimal precision")
        expect(U256(decimalString: "1.0000001", decimals: 6) == nil,
               "U256(decimalString:) rejects non-zero excess fractional digits")
        expect(U256(decimalString: "1.50000000", decimals: 6) == U256(1_500_000),
               "U256(decimalString:) allows trailing fractional zeros")
        expect(U256(decimalString: "-1", decimals: 6) == nil && U256(decimalString: "1e5", decimals: 6) == nil,
               "U256(decimalString:) rejects negative and scientific notation")
        expect(U256(1000).toDouble(decimals: 99) == 0 && U256(1000).toDouble(decimals: -1) == 0,
               "U256.toDouble returns 0 (never infinity) on out-of-range decimals")

        // 2. C1: BTC .excess change output + miner-fee upper-bound invariant + P2TR/P2WSH recipients.
        if let srcParsed = BTCAddress.parse("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", testnet: false),
           let dstParsed = BTCAddress.parseRecipient("bc1q00000000000000000000000000000000000000", testnet: false) ?? BTCAddress.parseRecipient("1A1zP1eP5QGefi2DMPTfTL5SLmv7DivfNa", testnet: false),
           let utxo = BTCUTXO.fromDisplayHex(String(repeating: "ab", count: 32), vout: 0, valueSats: 2_000_000) {
            do {
                let res = try TxService.planBTCOutputs(
                    utxos: [utxo],
                    source: srcParsed,
                    sourceCompressed: true,
                    target: dstParsed,
                    plan: TxService.BTCPlan(mode: .all, reserveThresholdSats: U256(1_000_000), isExcessSweep: true),
                    rateSatPerVByte: 10,
                    feeSafetyFactor: 1.15,
                    logTag: "自动转账"
                )
                let outputSum = res.outputs.reduce(UInt64(0)) { $0 + $1.valueSats }
                let feePaid = utxo.valueSats - outputSum
                expect(res.outputs.count == 2, "C1: BTC .excess emits 2 outputs (target + source change)")
                expect(res.outputs[1].valueSats == 1_000_000 && res.outputs[1].scriptPubKey == TxService.scriptForAddress(srcParsed),
                       "C1: BTC .excess returns exact reserved threshold to source address")
                expect(feePaid == res.expectedFeeSats && feePaid < 5_000,
                       "C1: BTC .excess miner fee is bounded (~1.6k sat), NOT burning reserved threshold")
            } catch {
                expect(false, "C1: BTC .excess planning unexpectedly failed: \(error.localizedDescription)")
            }

            // Sub-dust .excess threshold must be rejected (cannot create valid change output).
            do {
                _ = try TxService.planBTCOutputs(
                    utxos: [utxo],
                    source: srcParsed,
                    sourceCompressed: true,
                    target: dstParsed,
                    plan: TxService.BTCPlan(mode: .all, reserveThresholdSats: U256(400), isExcessSweep: true),
                    rateSatPerVByte: 10,
                    feeSafetyFactor: 1.15,
                    logTag: "自动转账"
                )
                expect(false, "C1: BTC .excess should reject sub-dust reserveThresholdSats (< 546)")
            } catch {
                expect(true, "C1: BTC .excess rejects sub-dust reserveThresholdSats (< 546)")
            }
        } else {
            expect(false, "C1: BTC test setup failed")
        }

        // 3. M10: Uppercase Bech32 (BIP-173) & Taproot Bech32m (BIP-350) + P2WSH recipients.
        expect(Bech32.decodeSegwitAddress("BC1QW508D6QEJXTDG4Y5R3ZARVARY0C5XW7KV8F3T4") != nil,
               "M10: uppercase BIP-173 Bech32 accepted")
        // BIP-350 official Taproot vector (witness v1, 32-byte program).
        let taprootAddr = "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0"
        if let tr = Bech32.decodeSegwitAddress(taprootAddr) {
            expect(tr.hrp == "bc" && tr.witnessVersion == 1 && tr.program.count == 32,
                   "M10: BIP-350 Taproot P2TR decoded with Bech32m")
            expect(Bech32.encodeSegwitAddress(hrp: "bc", witnessVersion: 1, program: tr.program) == taprootAddr,
                   "M10: BIP-350 Taproot P2TR round-trip encoding")
        } else {
            expect(false, "M10: BIP-350 Taproot P2TR decode failed")
        }
        expect(BTCAddress.parseRecipient(taprootAddr, testnet: false) != nil,
               "M10: BTCAddress.parseRecipient accepts Taproot bc1p…")
        expect(BTCAddress.parseRecipient(taprootAddr.uppercased(), testnet: false)?.canonicalAddress == taprootAddr,
               "M10: uppercase Taproot canonicalizes to lowercase")
        expect(MonitorEngine.validateRecipient(taprootAddr, baseChain: .btc, sourceAddress: "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", testnet: false).isValid,
               "M10: validateRecipient accepts Taproot recipient")
        if case .valid(.btc(let addr, let label, let isTest)) = AddressLookupService.parseAddress(taprootAddr) {
            expect(addr == taprootAddr && label.contains("Taproot") && !isTest,
                   "M10: AddressLookupService accepts Taproot address")
        } else {
            expect(false, "M10: AddressLookupService failed to parse Taproot address")
        }
        // BIP-350 rejects witness v0 encoded with bech32m and witness v1 encoded with bech32.
        let badV0Bech32m = Bech32.encode(hrp: "bc", data: [0] + (Bech32.convertBits([UInt8](repeating: 1, count: 20), fromBits: 8, toBits: 5, pad: true) ?? []), encoding: .bech32m) ?? ""
        expect(Bech32.decodeSegwitAddress(badV0Bech32m) == nil, "M10: witness v0 with Bech32m checksum rejected")
        let badV1Bech32 = Bech32.encode(hrp: "bc", data: [1] + (Bech32.convertBits([UInt8](repeating: 1, count: 32), fromBits: 8, toBits: 5, pad: true) ?? []), encoding: .bech32) ?? ""
        expect(Bech32.decodeSegwitAddress(badV1Bech32) == nil, "M10: witness v1 with Bech32 checksum rejected")

        // 4. C2 & H5: Keychain typed error handling, save hard-block, rollback, service scoping & plaintext readback.
        let savedBackend = KeychainHelper.backend
        let prevConfigEnv = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"]
        let prevKeychainErr = AppConfig.lastKeychainError
        let prevLoadErr = AppConfig.lastLoadError
        let prevSavedHash = AppConfig.lastSavedHash
        let kcTmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-kc-\(UUID().uuidString)")
        let kcCfgURL = kcTmpDir.appendingPathComponent("config.json")
        defer {
            KeychainHelper.backend = savedBackend
            AppConfig.lastKeychainError = prevKeychainErr
            AppConfig.lastLoadError = prevLoadErr
            AppConfig.lastSavedHash = prevSavedHash
            if let prevConfigEnv {
                setenv("CRYPTOSWEEP_CONFIG", prevConfigEnv, 1)
            } else {
                unsetenv("CRYPTOSWEEP_CONFIG")
            }
            try? FileManager.default.removeItem(at: kcTmpDir)
        }
        let mockKC = MockKeychainBackend()
        KeychainHelper.backend = mockKC
        setenv("CRYPTOSWEEP_CONFIG", kcCfgURL.path, 1)
        AppConfig.lastKeychainError = nil
        AppConfig.lastLoadError = nil

        expect(KeychainHelper.service(for: kcCfgURL) != KeychainHelper.baseService,
               "H5: custom CRYPTOSWEEP_CONFIG uses isolated Keychain service namespace")
        var kcCfg = AppConfig()
        kcCfg.settings.useKeychainForSecrets = true
        var kcWallet = WalletConfig()
        kcWallet.id = "kc-w1"
        kcWallet.name = "KeychainTest"
        kcWallet.chain = .tron
        kcWallet.mnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        kcWallet.privateKey = String(repeating: "2", count: 64)
        kcCfg.wallets = [kcWallet]
        do {
            try kcCfg.save()
            expect(KeychainHelper.loadResult(walletID: "kc-w1", field: "privateKey", configURL: kcCfgURL) == .found(kcWallet.privateKey)
                   && KeychainHelper.loadResult(walletID: "kc-w1", field: "mnemonic", configURL: kcCfgURL) == .found(kcWallet.mnemonic),
                   "C2: Keychain save stores secrets in isolated namespace")
        } catch {
            expect(false, "C2: initial Keychain save failed: \(error.localizedDescription)")
        }

        // Simulate locked/ACL-denied Keychain on reload: secrets must NOT be wiped and save() must hard-block!
        mockKC.forcedLoadError = errSecInteractionNotAllowed
        let reloadedLocked = AppConfig.loadOrCreate(createIfMissing: false)
        expect(AppConfig.lastKeychainError != nil && reloadedLocked.wallets.first?.privateKey.isEmpty == true,
               "C2: locked Keychain sets AppConfig.lastKeychainError")
        do {
            try reloadedLocked.save()
            expect(false, "C2: save() must throw when lastKeychainError is set")
        } catch {
            expect(true, "C2: save() hard-blocks writes while Keychain read error is active")
        }
        mockKC.forcedLoadError = nil
        expect(KeychainHelper.loadResult(walletID: "kc-w1", field: "privateKey", configURL: kcCfgURL) == .found(kcWallet.privateKey),
               "C2: Keychain secret survived locked-Keychain reload untouched")

        // Real rollback test: modify BOTH mnemonic (written first) AND privateKey (fails on write),
        // verifying that mnemonic (which WAS mutated in storage before failure) rolls back to original!
        AppConfig.lastKeychainError = nil
        AppConfig.lastLoadError = nil
        var kcWallet2 = kcWallet
        kcWallet2.mnemonic = "zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong"
        kcWallet2.privateKey = String(repeating: "3", count: 64)
        var failCfg = kcCfg
        failCfg.wallets = [kcWallet2]
        mockKC.failStoreOnAccount = KeychainHelper.account(walletID: "kc-w1", field: "privateKey")
        do {
            try failCfg.save()
            expect(false, "H5: partial Keychain failure should throw")
        } catch {
            mockKC.failStoreOnAccount = nil
            expect(KeychainHelper.loadResult(walletID: "kc-w1", field: "mnemonic", configURL: kcCfgURL) == .found(kcWallet.mnemonic)
                   && KeychainHelper.loadResult(walletID: "kc-w1", field: "privateKey", configURL: kcCfgURL) == .found(kcWallet.privateKey),
                   "H5: failed Keychain write rolls back ALREADY-MUTATED mnemonic and keeps original privateKey")
        }

        // Plaintext downgrade verification check.
        var plainCfg = kcCfg
        plainCfg.settings.useKeychainForSecrets = false
        _ = try? plainCfg.save()
        expect(AppConfig.verifyPlaintextReadback(expectedWallets: plainCfg.wallets, at: kcCfgURL),
               "C2: verifyPlaintextReadback confirms plaintext secrets on disk before Keychain deletion")
        expect(!AppConfig.verifyPlaintextReadback(expectedWallets: [kcWallet2], at: kcCfgURL),
               "C2: verifyPlaintextReadback rejects mismatched secrets")

        // Empty store delete failure propagation.
        mockKC.failDelete = true
        expect(!KeychainHelper.store("", walletID: "kc-w1", field: "privateKey", configURL: kcCfgURL),
               "H5: store empty string returns false when SecItemDelete fails")
        mockKC.failDelete = false

        // 5. H4: Address/contract canonicalization across hex, bare hex, Base58, and cachedAddress detach.
        var bareEthW = WalletConfig()
        bareEthW.chain = .eth
        bareEthW.addressOverride = "19e7e376e7c213b7e7e7e46cc70a5dd086daff2a"
        expect(WalletResolver.resolve(bareEthW, testnet: false).address == "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A",
               "H4: resolveETH canonicalizes bare 40-hex addressOverride to EIP-55")

        var hexTronW = WalletConfig()
        hexTronW.chain = .tron
        hexTronW.addressOverride = "41a614f803b6fd780986a42c78ec9c7f77e6ded13c" // TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t
        expect(WalletResolver.resolve(hexTronW, testnet: false).address == "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t",
               "H4: resolveTRON canonicalizes 41-hex addressOverride to Base58Check")
        expect(TokenCatalog.lookupTron(contract: "41a614f803b6fd780986a42c78ec9c7f77e6ded13c")?.symbol == "USDT",
               "H4: TokenCatalog.lookupTron recognizes 41-hex contract form")
        expect(TokenCatalog.portfolioAssetKey(baseChain: .tron, address: "41a614f803b6fd780986a42c78ec9c7f77e6ded13c", contract: "41a614f803b6fd780986a42c78ec9c7f77e6ded13c")
               == TokenCatalog.portfolioAssetKey(baseChain: .tron, address: "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", contract: "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t"),
               "H4: portfolioAssetKey canonicalizes TRON 41-hex vs Base58")
        expect(MonitorEngine.validateRecipient("41a614f803b6fd780986a42c78ec9c7f77e6ded13c", baseChain: .tron, sourceAddress: "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", testnet: false).isSelfTransfer,
               "H4: validateRecipient detects self-transfer between 41-hex and T-base58")

        // Unresolvable vault wallet still detaches dependent source wallets via cachedAddress.
        var unresolvableVault = WalletConfig()
        unresolvableVault.id = "broken-vault"
        unresolvableVault.name = "损坏冷库"
        unresolvableVault.chain = .tron
        unresolvableVault.isVault = true
        unresolvableVault.cachedAddress = "TMVQGm1qAQYVdetCeGRRkTWYYrLXuHK2HC"
        var depSrc = WalletConfig()
        depSrc.id = "dep-src"
        depSrc.name = "依赖热钱包"
        depSrc.chain = .tron
        depSrc.privateKey = String(repeating: "1", count: 64)
        depSrc.targetAddress = "TMVQGm1qAQYVdetCeGRRkTWYYrLXuHK2HC"
        depSrc.sweepEnabled = true
        var detachBrokenCfg = AppConfig()
        detachBrokenCfg.wallets = [depSrc, unresolvableVault]
        let detachedBroken = detachBrokenCfg.removeAndDetachDependents(id: unresolvableVault.id, testnet: false)
        expect(detachedBroken == ["依赖热钱包"] && detachBrokenCfg.wallets.first?.sweepEnabled == false && detachBrokenCfg.wallets.first?.targetAddress.isEmpty == true,
               "H4: removeAndDetachDependents uses cachedAddress when deleted vault cannot resolve")

        // 6. H6: BTC mnemonic derivationPath address-type inference + invalid btcAddressType + WIF testnet mismatch.
        let testMnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        var btc44 = WalletConfig(); btc44.chain = .btc; btc44.mnemonic = testMnemonic; btc44.derivationPath = "m/44'/0'/0'/0/0"
        let res44 = WalletResolver.resolve(btc44, testnet: false)
        expect(res44.btcType == .p2pkh && res44.address.hasPrefix("1"), "H6: BTC mnemonic m/44' infers P2PKH")
        var btc49 = WalletConfig(); btc49.chain = .btc; btc49.mnemonic = testMnemonic; btc49.derivationPath = "m/49'/0'/0'/0/0"
        let res49 = WalletResolver.resolve(btc49, testnet: false)
        expect(res49.btcType == .p2shP2wpkh && res49.address.hasPrefix("3"), "H6: BTC mnemonic m/49' infers P2SH-P2WPKH")
        var btcBadType = btc44; btcBadType.btcAddressType = "p2tr_bogus"
        expect(WalletResolver.resolve(btcBadType, testnet: false).error != nil, "H6: resolveBTC rejects invalid btcAddressType")
        if let testWif = BTCAddress.encodeWIF(U256(1), testnet: true) {
            var wifMismatch = WalletConfig(); wifMismatch.chain = .btc; wifMismatch.privateKey = testWif
            expect(WalletResolver.resolve(wifMismatch, testnet: false).error != nil,
                   "P3: resolveBTC rejects testnet WIF when testnet=false")
            expect(WalletResolver.resolve(wifMismatch, testnet: true).error == nil,
                   "P3: resolveBTC accepts testnet WIF when testnet=true")
        } else {
            expect(false, "P3: encodeWIF(testnet: true) failed")
        }

        // 7. H9: Check-2 loop guard scans ALL sibling wallets sharing target address (no premature break).
        var targetA = WalletConfig(); targetA.id = "t-native"; targetA.name = "TargetTRX"; targetA.chain = .tron
        targetA.privateKey = String(repeating: "0", count: 63) + "1"; targetA.sweepEnabled = false
        var targetB = WalletConfig(); targetB.id = "t-usdt"; targetB.name = "TargetUSDT"; targetB.chain = .trc20
        targetB.token = .tronUsdt; targetB.privateKey = targetA.privateKey; targetB.sweepEnabled = true
        let targetAddrStr = WalletResolver.resolve(targetA, testnet: false).address
        var senderW = WalletConfig(); senderW.id = "sender-1"; senderW.name = "Sender"; senderW.chain = .tron
        senderW.privateKey = String(repeating: "1", count: 64); senderW.threshold = 10; senderW.targetAddress = targetAddrStr; senderW.sweepEnabled = true
        let senderRT = WalletRuntime(configID: senderW.id, resolved: WalletResolver.resolve(senderW, testnet: false))
        let loopCheck = MonitorEngine.evaluateAutoTransferReadiness(rt: senderRT, settings: Settings(), allWallets: [targetA, targetB, senderW])
        expect(!loopCheck.isReady && loopCheck.issues.contains(where: { $0.contains("TargetUSDT") }),
               "H9: Check-2 detects sweeping sibling wallet even when earlier same-address wallet has sweepEnabled=false")

        // 8. H11 & H15: EVM chain metadata & BtcApi testnet URL switch.
        expect(EVMNetworkPreset.metadata(for: 137).nativeSymbol == "POL" && EVMNetworkPreset.metadata(for: 137).nativePriceId == "polygon-ecosystem-token",
               "H11: Polygon chain 137 maps to POL")
        expect(EVMNetworkPreset.metadata(for: 56).nativeSymbol == "BNB" && EVMNetworkPreset.metadata(for: 56).nativePriceId == "binancecoin",
               "H11: BSC chain 56 maps to BNB")
        expect(EVMNetworkPreset.metadata(for: 11155111).isTestnet && EVMNetworkPreset.metadata(for: 11155111).nativePriceId == nil,
               "H11: Sepolia chain 11155111 marked testnet with nil priceId")
        expect(EVMNetworkPreset.metadata(for: 999999).nativeSymbol == "Native" && EVMNetworkPreset.metadata(for: 999999).nativePriceId == nil,
               "H11: unknown EVM chainId uses unpriced Native")
        expect(BtcApi.effectiveBase(configured: "https://mempool.space/api", testnet: true) == "https://mempool.space/testnet/api",
               "H15: BtcApi switches default mempool.space to /testnet/api when testnet=true")
        expect(BtcApi.effectiveBase(configured: "https://custom.esplora.local/api", testnet: true) == "https://custom.esplora.local/api",
               "H15: BtcApi preserves custom BTC API URL when testnet=true")

        // 9. H12: EventLog newline sanitization, flush, clear removes .log.old, reload reads tail.
        let logTmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-log-\(UUID().uuidString)")
        let logURL = logTmpDir.appendingPathComponent("events.log")
        let oldLogURL = logTmpDir.appendingPathComponent("events.log.old")
        defer { try? FileManager.default.removeItem(at: logTmpDir) }
        try? FileManager.default.createDirectory(at: logTmpDir, withIntermediateDirectories: true)
        try? Data("old".utf8).write(to: oldLogURL)
        let evLog = EventLog(url: logURL, persistToFile: true)
        evLog.log("info", "line1\n[2099-01-01 00:00:00] [sweep] forged")
        evLog.flush()
        let exported = evLog.exportText()
        expect(exported.split(separator: "\n").count == 1 && !exported.contains("\n["),
               "H12: EventLog sanitizes embedded newlines against log injection")
        let reloadedLog = EventLog(url: logURL, persistToFile: true)
        expect(reloadedLog.snapshot().count == 1, "H12: EventLog reloads persisted tail on init")
        evLog.clear()
        expect(!FileManager.default.fileExists(atPath: oldLogURL.path),
               "H12: EventLog.clear removes rotated events.log.old")

        // 10. H14: buildWalletTransferAssets preserves configured L2/custom primary token when liveSnapshot omits it.
        var customErc = WalletConfig()
        customErc.id = "l2-tok"
        customErc.chain = .erc20
        customErc.privateKey = String(repeating: "4", count: 64)
        customErc.token = TokenConfig(symbol: "ARB", contract: "0x912ce59144191c1204e64559fe8253a0e49e6548", decimals: 18, priceId: "arbitrum")
        var customRT = WalletRuntime(configID: customErc.id, resolved: WalletResolver.resolve(customErc, testnet: false))
        customRT.balanceRaw = U256(decimalString: "50", decimals: 18)!
        customRT.balanceDisplay = 50
        let l2Snap = AddressLookupResult(
            address: customRT.resolved.address, baseChain: .eth, chainLabel: "Arbitrum", chainId: 42161,
            isTestnet: false, isActivated: nil, fiat: .cny,
            holdings: [TokenHolding(id: "native", contract: "", symbol: "ETH", decimals: 18, balanceRaw: U256(1_000_000_000_000_000), balanceDisplay: 0.001, priceId: "ethereum", usdPrice: nil, isKnown: true)],
            unpricedItems: [], totalCNY: 10, priceWarning: nil, note: nil, queriedAt: Date()
        )
        let mergedAssets = MonitorEngine.buildWalletTransferAssets(rt: customRT, snapshot: l2Snap, tronFeeLimitSun: 30_000_000)
        expect(mergedAssets.contains(where: { $0.isPrimary && $0.asset.symbol == "ARB" && $0.eligibility.isAvailable }),
               "H14: buildWalletTransferAssets preserves configured L2 primary token when omitted by liveSnapshot")

        // 11. M3 & M12: Config sanitization, resilient AddressBookEntry decoding & non-creating loadOrCreate.
        var badCfg = AppConfig()
        badCfg.providers.ethChainId = -1
        badCfg.settings.totalValueTriggerCNY = Double.infinity
        var badTokW = WalletConfig(); badTokW.chain = .erc20; badTokW.token = TokenConfig(symbol: "X", contract: TokenConfig.usdt.contract, decimals: 99, priceId: "")
        badCfg.wallets = [badTokW]
        let cleanBad = badCfg.sanitized()
        expect(cleanBad.providers.ethChainId == nil && cleanBad.settings.totalValueTriggerCNY == nil && cleanBad.wallets.first?.token?.decimals == 18,
               "M3: sanitized clears negative ethChainId, non-finite trigger, and clamps token.decimals <= 18")
        if let abDecoded = try? JSONDecoder().decode(AddressBookEntry.self, from: Data(#"{"label":"Cold","chain":"trc20","address":"T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"}"#.utf8)) {
            expect(abDecoded.chain == .tron && !abDecoded.id.isEmpty && abDecoded.note.isEmpty,
                   "M12: AddressBookEntry decodes cleanly with missing id/note and normalizes baseChain")
        } else {
            expect(false, "M12: AddressBookEntry resilient decode failed")
        }
        let nonExistURL = kcTmpDir.appendingPathComponent("should-not-create.json")
        setenv("CRYPTOSWEEP_CONFIG", nonExistURL.path, 1)
        _ = AppConfig.loadOrCreate(createIfMissing: false)
        expect(!FileManager.default.fileExists(atPath: nonExistURL.path),
               "M12: loadOrCreate(createIfMissing: false) does not create empty config file")

        // 12. M13 & P3: Format.unitPrice no scientific notation + crypto guard assertions.
        expect(Format.unitPrice(654321.5, currency: .cny) == "¥654,321.50" && !Format.unitPrice(654321.5, currency: .cny).contains("e+"),
               "M13: Format.unitPrice avoids scientific notation on BTC prices")
        expect(Format.unitPrice(0.000125, currency: .usd) == "$0.000125",
               "M13: Format.unitPrice preserves small decimals without scientific notation")

        let badEthTx = EthereumTx(chainId: 1, nonce: 0, maxPriorityFeePerGas: 1, maxFeePerGas: 2, gasLimit: 21_000, to: [UInt8](repeating: 1, count: 19), value: .one, data: [])
        expect(badEthTx.signedRaw(privateKey: U256(1)) == nil, "P3: EthereumTx rejects non-20-byte recipient")
        expect(TronTx.sign(txidDigest: [1, 2, 3], priv: U256(1)) == nil, "P3: TronTx.sign rejects non-32-byte digest")

        var dummyTx = Transaction()
        dummyTx.inputs = [TxIn(prevTxidRaw: [UInt8](repeating: 1, count: 32), prevVout: 0, scriptSig: [], sequence: 0xffffffff, witness: [])]
        dummyTx.outputs = [TxOut(valueSats: 1000, scriptPubKey: BitcoinScript.p2wpkh(hash160: [UInt8](repeating: 2, count: 20)))]
        let sc = BitcoinScript.witnessV0ScriptCode(pubkeyHash160: [UInt8](repeating: 2, count: 20))
        let hAll = BitcoinTx.bip143Sighash(tx: dummyTx, inputIndex: 0, scriptCode: sc, amountSats: 2000, sighashType: 0x01)
        let hAcp = BitcoinTx.bip143Sighash(tx: dummyTx, inputIndex: 0, scriptCode: sc, amountSats: 2000, sighashType: 0x81)
        let hNone = BitcoinTx.bip143Sighash(tx: dummyTx, inputIndex: 0, scriptCode: sc, amountSats: 2000, sighashType: 0x02)
        expect(hAll.count == 32 && hAcp.count == 32 && hNone.count == 32 && hAll != hAcp && hAll != hNone && hAcp != hNone,
               "P3: bip143Sighash handles SIGHASH_ANYONECANPAY and SIGHASH_NONE distinctly")
    }

    // MARK: - Adversarial Re-Review Round 1 Regression Tests

    private static func testRound1ReReviewRegressions() {
        // 1. P2SH canonicalAddress MUST NOT double-hash (3... mainnet & 2... testnet).
        let p2shMain = "3J98t1WpEZ73CNmQviecrnyiWrnqRhWNLy"
        if let parsedMain = BTCAddress.parse(p2shMain, testnet: false),
           let recMain = BTCAddress.parseRecipient(p2shMain, testnet: false) {
            expect(parsedMain.canonicalAddress == p2shMain && recMain.canonicalAddress == p2shMain,
                   "R1-C1: P2SH mainnet canonicalAddress preserves original 3... address (no double-hash)")
        } else {
            expect(false, "R1-C1: P2SH mainnet failed to parse")
        }
        var p2shWatch = WalletConfig()
        p2shWatch.chain = .btc
        p2shWatch.addressOverride = p2shMain
        let p2shResolved = WalletResolver.resolve(p2shWatch, testnet: false)
        expect(p2shResolved.error == nil && p2shResolved.address == p2shMain,
               "R1-C1: WalletResolver.resolve watch-only P2SH preserves original 3... address")
        expect(ExplorerURL.address(p2shMain, baseChain: .btc, testnet: false)?.absoluteString == "https://mempool.space/address/\(p2shMain)",
               "R1-C1: ExplorerURL P2SH address matches original 3... address")

        let p2shTestPayload = [UInt8(0xc4)] + [UInt8](repeating: 0x22, count: 20)
        let p2shTest = Base58.encodeCheck(payload: p2shTestPayload)
        expect(BTCAddress.parse(p2shTest, testnet: true)?.canonicalAddress == p2shTest,
               "R1-C1: P2SH testnet canonicalAddress preserves original 2... address")

        // 2. TronApi.parseTRC20EnergySimulation: mainnet USDT 64-zero success, real TVM REVERT detection, non-USDT false.
        let usdt21 = TRONAddress.parse(TokenConfig.tronUsdt.contract)!
        let usdc21 = TRONAddress.parse(TokenConfig.tronUsdc.contract)!
        let transferTopic = "ddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"

        let usdtMainnetSuccess = """
        {"result":{"result":true},"energy_used":64285,"constant_result":["\(String(repeating: "0", count: 64))"],"logs":[{"topics":["\(transferTopic)"]}],"transaction":{"ret":[{}]}}
        """
        if let e = try? TronApi.parseTRC20EnergySimulation(data: Data(usdtMainnetSuccess.utf8), contract21: usdt21) {
            expect(e == 64285, "R1-C2: mainnet USDT-TRC20 64-zero constant_result with Transfer log succeeds")
        } else {
            expect(false, "R1-C2: mainnet USDT-TRC20 valid simulation was wrongly rejected")
        }

        let usdtNoLogsSuccess = """
        {"result":{"result":true},"energy_used":130285,"constant_result":["\(String(repeating: "0", count: 64))"],"transaction":{"ret":[{}]}}
        """
        expect((try? TronApi.parseTRC20EnergySimulation(data: Data(usdtNoLogsSuccess.utf8), contract21: usdt21)) == 130285,
               "R1-C2: official USDT-TRC20 64-zero void-return simulation succeeds")

        // Real TRONGrid TVM revert: result.result == true + result.message != nil + ret: [{"ret":"FAILED"}]!
        let realTvmRevert = """
        {"result":{"result":true,"message":"524556455254206f70636f6465206578656375746564"},"energy_used":15400,"constant_result":["08c379a0\(String(repeating: "0", count: 128))"],"transaction":{"ret":[{"ret":"FAILED"}]}}
        """
        expect((try? TronApi.parseTRC20EnergySimulation(data: Data(realTvmRevert.utf8), contract21: usdt21)) == nil,
               "R1-C2: TRONGrid TVM REVERT (result:true + message + ret:FAILED) fails closed")

        let retFailedNoMsg = """
        {"result":{"result":true},"energy_used":15400,"constant_result":["\(String(repeating: "0", count: 64))"],"transaction":{"ret":[{"ret":"FAILED"}]}}
        """
        expect((try? TronApi.parseTRC20EnergySimulation(data: Data(retFailedNoMsg.utf8), contract21: usdt21)) == nil,
               "R1-C2: transaction.ret[].ret == FAILED fails closed")

        let contractRetRevert = """
        {"result":{"result":true},"energy_used":15400,"constant_result":["\(String(repeating: "0", count: 63))1"],"transaction":{"ret":[{"contractRet":"REVERT"}]}}
        """
        expect((try? TronApi.parseTRC20EnergySimulation(data: Data(contractRetRevert.utf8), contract21: usdc21)) == nil,
               "R1-C2: transaction.ret[].contractRet != SUCCESS fails closed")

        let panicReturn = """
        {"result":{"result":true},"energy_used":15400,"constant_result":["4e487b71\(String(repeating: "0", count: 64))"],"transaction":{"ret":[{}]}}
        """
        expect((try? TronApi.parseTRC20EnergySimulation(data: Data(panicReturn.utf8), contract21: usdt21)) == nil,
               "R1-C2: Solidity Panic(uint256) selector 4e487b71 fails closed")

        let nonUsdtZeroNoLog = """
        {"result":{"result":true},"energy_used":32000,"constant_result":["\(String(repeating: "0", count: 64))"],"transaction":{"ret":[{}]}}
        """
        expect((try? TronApi.parseTRC20EnergySimulation(data: Data(nonUsdtZeroNoLog.utf8), contract21: usdc21)) == nil,
               "R1-C2: non-USDT TRC20 returning false (64 zeros) without Transfer log fails closed")

        let nonUsdtTrue = """
        {"result":{"result":true},"energy_used":32000,"constant_result":["\(String(repeating: "0", count: 63))1"],"transaction":{"ret":[{}]}}
        """
        expect((try? TronApi.parseTRC20EnergySimulation(data: Data(nonUsdtTrue.utf8), contract21: usdc21)) == 32000,
               "R1-C2: standard TRC20 returning bool true succeeds")

        // 3. TxService.evaluateTronTRC20Affordability (java-tron VMActuator total-energy fee_limit & overflow safety).
        expect((try? TxService.evaluateTronTRC20Affordability(
            energyNeeded: 65_000, energyAvailable: 200_000, bandwidthAvailable: 500,
            energyPriceSun: 210, feeLimitSun: 0, availableTrxSun: 100_000_000
        )) == nil, "R1-H1: TRON fee_limit=0 rejected even with 200k staked energy")

        expect((try? TxService.evaluateTronTRC20Affordability(
            energyNeeded: 65_000, energyAvailable: 200_000, bandwidthAvailable: 500,
            energyPriceSun: 210, feeLimitSun: 10_000_000, availableTrxSun: 100_000_000
        )) == nil, "R1-H1: TRON fee_limit < totalEnergy*price*1.1 rejected even when energy is staked")

        if let okStaked = try? TxService.evaluateTronTRC20Affordability(
            energyNeeded: 65_000, energyAvailable: 200_000, bandwidthAvailable: 500,
            energyPriceSun: 210, feeLimitSun: 30_000_000, availableTrxSun: 0
        ) {
            expect(okStaked.liquidBurnSun == 0 && okStaked.requiredFeeLimitSun >= 15_000_000,
                   "R1-H1: TRON staked energy with adequate fee_limit needs 0 liquid TRX")
        } else {
            expect(false, "R1-H1: valid staked-energy TRC20 affordability check failed")
        }

        expect((try? TxService.evaluateTronTRC20Affordability(
            energyNeeded: 65_000, energyAvailable: 0, bandwidthAvailable: 500,
            energyPriceSun: 210, feeLimitSun: 30_000_000, availableTrxSun: 5_000_000
        )) == nil, "R1-H1: TRON un-staked energy shortfall requires sufficient liquid TRX")

        expect((try? TxService.evaluateTronTRC20Affordability(
            energyNeeded: Int64.max, energyAvailable: 0, bandwidthAvailable: 0,
            energyPriceSun: Int64.max, feeLimitSun: UInt64.max, availableTrxSun: UInt64.max
        )) == nil, "R1-H1: TRON extreme energy*price overflow rejects cleanly without trapping")

        // 4. ETHAddress.parse strict hex + 20-byte check; BTCAddressType purpose-only parsing; U256.fromDisplay sub-atomic check.
        expect(ETHAddress.parse("0x0x" + String(repeating: "a", count: 38)) == nil,
               "R1-M1: ETHAddress.parse rejects double 0x prefix")
        expect(ETHAddress.parse("0x  " + String(repeating: "a", count: 38)) == nil,
               "R1-M1: ETHAddress.parse rejects whitespace inside hex payload")
        expect(ETHAddress.parse("0x" + String(repeating: "a", count: 40))?.count == 20,
               "R1-M1: ETHAddress.parse returns exact 20 bytes for valid address")

        expect(BTCAddressType.fromDerivationPath("m/84'/0'/44'/0/0") == .p2wpkh,
               "R1-M2: fromDerivationPath inspects BIP-43 purpose only (ignores account 44')")
        expect(BTCAddressType.fromDerivationPath("m/49'/0'/84'/0/0") == .p2shP2wpkh,
               "R1-M2: fromDerivationPath inspects BIP-43 purpose only (ignores account 84')")
        expect(BTCAddressType.fromDerivationPath("m/44'/0'/49'/0/0") == .p2pkh,
               "R1-M2: fromDerivationPath m/44' -> p2pkh")

        expect(U256.fromDisplay(0.0000001, decimals: 6) == nil,
               "R1-M3: U256.fromDisplay rejects positive sub-atomic value that would truncate to 0")
        expect(U256.fromDisplay(0.000001, decimals: 6) == U256(1),
               "R1-M3: U256.fromDisplay accepts exact 1 atomic unit")

        // 5. WalletResolver.validate accepts Taproot/P2WSH watch-only & rejects sub-atomic thresholds.
        var taprootWatch = WalletConfig()
        taprootWatch.chain = .btc
        taprootWatch.addressOverride = "bc1p0xlxvlhemja6c4dqv22uapctqupfhlxm9h8z3k2e72q4k9hcz7vqzk5jj0"
        expect(WalletResolver.validate(taprootWatch, testnet: false) == nil,
               "R1-M4: WalletResolver.validate accepts Taproot bc1p... watch-only BTC wallet")
        var subAtomicW = WalletConfig()
        subAtomicW.chain = .trc20
        subAtomicW.token = .tronUsdt
        subAtomicW.addressOverride = "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"
        subAtomicW.threshold = 0.0000001
        expect(WalletResolver.validate(subAtomicW, testnet: false) != nil,
               "R1-M4: WalletResolver.validate rejects sub-atomic positive threshold")

        // 6. Multicall3 overflow-safe bounds checks against adversarial huge offsets.
        func abiWordR1(_ v: UInt64) -> [UInt8] {
            var w = [UInt8](repeating: 0, count: 32)
            for i in 0..<8 { w[31 - i] = UInt8((v >> (i * 8)) & 0xff) }
            return w
        }
        let hugeOffset = abiWordR1(UInt64(Int.max - 16)) + abiWordR1(1)
        expect(EthApi.decodeMulticall3ERC20Balances(hex: "0x" + Hex.encode(hugeOffset), count: 1) == nil,
               "R1-M5: decodeMulticall3ERC20Balances rejects huge Int-overflow arrayOffset safely")
        let hugeDataLen = abiWordR1(32) + abiWordR1(1) + abiWordR1(32) + abiWordR1(1) + abiWordR1(64) + abiWordR1(UInt64(Int.max - 8)) + abiWordR1(42)
        if let decodedBadLen = EthApi.decodeMulticall3ERC20Balances(hex: "0x" + Hex.encode(hugeDataLen), count: 1) {
            expect(decodedBadLen == [nil], "R1-M5: decodeMulticall3ERC20Balances rejects out-of-bounds dataLen as nil")
        } else {
            expect(true, "R1-M5: decodeMulticall3ERC20Balances rejects out-of-bounds dataLen")
        }

        // 7. KeychainHelper.service(for:) isolates custom XDG_CONFIG_HOME without creating dirs; restoreRawConfigFile works.
        let prevXdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
        let prevCfgEnvR1 = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"]
        let prevSavedHashR1 = AppConfig.lastSavedHash
        let xdgTmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-xdg-\(UUID().uuidString)")
        defer {
            AppConfig.lastSavedHash = prevSavedHashR1
            if let prevXdg { setenv("XDG_CONFIG_HOME", prevXdg, 1) } else { unsetenv("XDG_CONFIG_HOME") }
            if let prevCfgEnvR1 { setenv("CRYPTOSWEEP_CONFIG", prevCfgEnvR1, 1) } else { unsetenv("CRYPTOSWEEP_CONFIG") }
            try? FileManager.default.removeItem(at: xdgTmpDir)
        }
        unsetenv("CRYPTOSWEEP_CONFIG")
        setenv("XDG_CONFIG_HOME", xdgTmpDir.path, 1)
        let xdgCfgURL = AppConfig.configURL
        expect(!FileManager.default.fileExists(atPath: xdgTmpDir.path),
               "R1-M6: reading AppConfig.configURL/defaultConfigDirectory has zero filesystem side effects")
        expect(KeychainHelper.service(for: xdgCfgURL) != KeychainHelper.baseService,
               "R1-M6: custom XDG_CONFIG_HOME gets isolated Keychain service namespace")

        let restoreURL = xdgTmpDir.appendingPathComponent("restore-test.json")
        let origBytes = Data("{\"v\":1}".utf8)
        try? SecureFile.writeAtomic(origBytes, to: restoreURL)
        try? SecureFile.writeAtomic(Data("{\"v\":2}".utf8), to: restoreURL)
        expect(AppConfig.restoreRawConfigFile(origBytes, at: restoreURL) && (try? Data(contentsOf: restoreURL)) == origBytes,
               "R1-M6: restoreRawConfigFile restores exact prior bytes")
        expect(AppConfig.restoreRawConfigFile(nil, at: restoreURL) && !FileManager.default.fileExists(atPath: restoreURL.path),
               "R1-M6: restoreRawConfigFile(nil) removes newly created file")

        // 8. EventLog lockfile permissions & rotation safety.
        let evDir = xdgTmpDir.appendingPathComponent("evlock")
        let evFile = evDir.appendingPathComponent("events.log")
        let evLockFile = evDir.appendingPathComponent("events.log.lock")
        let ev = EventLog(url: evFile, persistToFile: true)
        ev.log("info", "lock-test")
        ev.flush()
        let lockPerms = (try? FileManager.default.attributesOfItem(atPath: evLockFile.path)[.posixPermissions] as? NSNumber)?.intValue
        expect(FileManager.default.fileExists(atPath: evLockFile.path) && lockPerms == 0o600,
               "R1-M7: EventLog creates sibling events.log.lock with 0600 permissions")
        ev.clear()
        expect((try? Data(contentsOf: evFile).isEmpty) == true,
               "R1-M7: EventLog.clear truncates log under sibling file lock")

        // 9. buildWalletTransferAssets fallback ID matches canonical AddressLookupService ID for TRC-20 & bare-hex ERC-20.
        var trcW = WalletConfig()
        trcW.chain = .trc20
        trcW.token = TokenConfig.tronUsdt
        trcW.privateKey = String(repeating: "1", count: 64)
        let trcRT = WalletRuntime(configID: trcW.id, resolved: WalletResolver.resolve(trcW, testnet: false))
        let trcFallback = MonitorEngine.buildWalletTransferAssets(rt: trcRT, snapshot: nil, tronFeeLimitSun: 30_000_000)
        expect(trcFallback.first?.asset.id == TokenCatalog.canonicalContract(TokenConfig.tronUsdt.contract, baseChain: .tron),
               "R1-H2: buildWalletTransferAssets fallback TRC20 ID matches canonical contract key")

        var bareErcW = WalletConfig()
        bareErcW.chain = .erc20
        bareErcW.token = TokenConfig(symbol: "USDT", contract: "dac17f958d2ee523a2206206994597c13d831ec7", decimals: 6, priceId: "tether")
        bareErcW.privateKey = String(repeating: "1", count: 64)
        let bareErcRT = WalletRuntime(configID: bareErcW.id, resolved: WalletResolver.resolve(bareErcW, testnet: false))
        let bareErcFallback = MonitorEngine.buildWalletTransferAssets(rt: bareErcRT, snapshot: nil, tronFeeLimitSun: 30_000_000)
        expect(bareErcFallback.first?.asset.id == TokenCatalog.canonicalContract(TokenConfig.usdt.contract, baseChain: .eth),
               "R1-H2: buildWalletTransferAssets fallback bare-hex ERC20 ID matches canonical 0x key")

        // 10. ExplorerURL mainnet BTC address ignores global testnet=true.
        expect(ExplorerURL.address("bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4", baseChain: .btc, testnet: true)?.absoluteString == "https://mempool.space/address/bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4",
               "R1-M8: ExplorerURL mainnet BTC address stays on mainnet even when testnet=true")
    }

    // MARK: - Adversarial Re-Review Round 2 Regression Tests

    private static func testRound2ReReviewRegressions() {
        let savedBackend = KeychainHelper.backend
        let prevXdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]
        let prevCfgEnv = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"]
        let prevKeychainErr = AppConfig.lastKeychainError
        let prevLoadErr = AppConfig.lastLoadError
        let prevSavedHash = AppConfig.lastSavedHash
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-r2-\(UUID().uuidString)")
        defer {
            KeychainHelper.backend = savedBackend
            AppConfig.lastKeychainError = prevKeychainErr
            AppConfig.lastLoadError = prevLoadErr
            AppConfig.lastSavedHash = prevSavedHash
            if let prevXdg { setenv("XDG_CONFIG_HOME", prevXdg, 1) } else { unsetenv("XDG_CONFIG_HOME") }
            if let prevCfgEnv { setenv("CRYPTOSWEEP_CONFIG", prevCfgEnv, 1) } else { unsetenv("CRYPTOSWEEP_CONFIG") }
            try? FileManager.default.removeItem(at: tmpDir)
        }

        // 1. Legacy App Support config shares baseService with standard ~/.config/cryptosweep/config.json.
        let legacyCfgURL = AppConfig.legacyAppSupportDirectory.appendingPathComponent("config.json")
        expect(KeychainHelper.service(for: legacyCfgURL) == KeychainHelper.baseService
               && KeychainHelper.service(for: AppConfig.standardHomeConfigURL) == KeychainHelper.baseService,
               "R2-C1: legacy App Support config and standard config share Keychain baseService")

        // 2. Defense-in-depth in AppConfig.save(): refuses to wipe existing Keychain secrets when a wallet has empty secrets & empty addressOverride.
        let mockKC = MockKeychainBackend()
        KeychainHelper.backend = mockKC
        let kcURL = tmpDir.appendingPathComponent("defense/config.json")
        setenv("CRYPTOSWEEP_CONFIG", kcURL.path, 1)
        AppConfig.lastKeychainError = nil
        AppConfig.lastLoadError = nil
        var defenseCfg = AppConfig()
        defenseCfg.settings.useKeychainForSecrets = true
        var wSecret = WalletConfig()
        wSecret.id = "def-1"
        wSecret.chain = .tron
        wSecret.privateKey = String(repeating: "7", count: 64)
        defenseCfg.wallets = [wSecret]
        _ = try? defenseCfg.save()
        var wipedCfg = defenseCfg
        wipedCfg.wallets[0].privateKey = "" // simulates unhydrated wallet with empty addressOverride
        do {
            try wipedCfg.save()
            expect(false, "R2-C1: AppConfig.save() must refuse to wipe existing Keychain secrets for empty secretless wallet")
        } catch {
            expect(KeychainHelper.loadResult(walletID: "def-1", field: "privateKey", configURL: kcURL) == .found(wSecret.privateKey),
                   "R2-C1: AppConfig.save() defense-in-depth preserves Keychain secret untouched")
        }

        // 3. Custom XDG_CONFIG_HOME is NOT considered standard config location (isolates legacy migration/fallback).
        unsetenv("CRYPTOSWEEP_CONFIG")
        setenv("XDG_CONFIG_HOME", tmpDir.appendingPathComponent("xdg-iso").path, 1)
        expect(!AppConfig.isStandardConfigLocation,
               "R2-H2: custom XDG_CONFIG_HOME sets isStandardConfigLocation == false")

        // 4. Duplicate or empty wallet IDs in external JSON fail decoding cleanly (preventing Dictionary crash & Keychain collision).
        let dupJSON = """
        {"wallets":[{"id":"dup-1","chain":"tron","addressOverride":"T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"},{"id":"dup-1","chain":"eth","addressOverride":"0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A"}]}
        """
        expect((try? JSONDecoder().decode(AppConfig.self, from: Data(dupJSON.utf8))) == nil,
               "R2-H3: AppConfig decoding rejects duplicate wallet IDs")
        let emptyIDJSON = """
        {"wallets":[{"id":"   ","chain":"tron","addressOverride":"T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"}]}
        """
        expect((try? JSONDecoder().decode(AppConfig.self, from: Data(emptyIDJSON.utf8))) == nil,
               "R2-H3: AppConfig decoding rejects whitespace-only wallet IDs")

        // 5. Read-only loadOrCreate(createIfMissing: false) does NOT create .corrupt-*.bak files, and hydrateKeychain: false skips Keychain.
        let corruptDir = tmpDir.appendingPathComponent("corrupt-ro")
        let corruptURL = corruptDir.appendingPathComponent("config.json")
        try? FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        try? Data("{bad json".utf8).write(to: corruptURL)
        setenv("CRYPTOSWEEP_CONFIG", corruptURL.path, 1)
        _ = AppConfig.loadOrCreate(createIfMissing: false)
        let filesInCorruptDir = (try? FileManager.default.contentsOfDirectory(atPath: corruptDir.path)) ?? []
        expect(AppConfig.lastLoadError != nil && filesInCorruptDir == ["config.json"],
               "R2-M4: loadOrCreate(createIfMissing: false) does not create .corrupt-*.bak backups")

        setenv("CRYPTOSWEEP_CONFIG", kcURL.path, 1)
        mockKC.forcedLoadError = errSecInteractionNotAllowed
        _ = AppConfig.loadOrCreate(createIfMissing: false, hydrateKeychain: false)
        expect(AppConfig.lastKeychainError == nil,
               "R2-M4: loadOrCreate(hydrateKeychain: false) skips Keychain queries (CLI lookup safe)")
        mockKC.forcedLoadError = nil

        // 6. TronApi.parseTRC20BalanceResponse fails closed on TVM reverts, empty strings, and non-64-hex revert payloads.
        let validBalResp = """
        {"result":{"result":true},"constant_result":["\(String(repeating: "0", count: 56))05f5e100"],"transaction":{"ret":[{}]}}
        """
        expect((try? TronApi.parseTRC20BalanceResponse(data: Data(validBalResp.utf8))) == U256(100_000_000),
               "R2-H5: parseTRC20BalanceResponse parses valid 32-byte uint256")
        expect(EthApi.validatedRPCURL("")?.host == "ethereum-rpc.publicnode.com",
               "R2-H2: EthApi.validatedRPCURL defaults empty string to publicnode")
        expect(EthApi.validatedRPCURL("https://sepolia.infura.io/v3/ bad key") == nil
               && EthApi.validatedRPCURL("ftp://evil.example/rpc") == nil,
               "R2-H2: EthApi.validatedRPCURL fails closed on malformed or non-HTTP(S) RPC URL")
        let tvmRevertBal = """
        {"result":{"result":true,"message":"524556455254"},"constant_result":["\(String(repeating: "0", count: 64))"],"transaction":{"ret":[{"ret":"FAILED"}]}}
        """
        expect((try? TronApi.parseTRC20BalanceResponse(data: Data(tvmRevertBal.utf8))) == nil,
               "R2-H5: parseTRC20BalanceResponse rejects TVM REVERT with result:true")
        let emptyRevertBal = """
        {"result":{"result":true},"constant_result":[""],"transaction":{"ret":[{}]}}
        """
        expect((try? TronApi.parseTRC20BalanceResponse(data: Data(emptyRevertBal.utf8))) == nil,
               "R2-H5: parseTRC20BalanceResponse rejects empty constant_result")
        let customErrBal = """
        {"result":{"result":true},"constant_result":["82b42900"],"transaction":{"ret":[{}]}}
        """
        expect((try? TronApi.parseTRC20BalanceResponse(data: Data(customErrBal.utf8))) == nil,
               "R2-H5: parseTRC20BalanceResponse rejects 4-byte custom revert selector instead of parsing as balance")

        // 7. TronApi.AccountResource and TxService.safeTronEnergyCostSun overflow/negative saturation safety.
        let extremeRes = TronApi.AccountResource(
            energyLimit: 100, energyUsed: -50,
            freeNetLimit: Int64.max, freeNetUsed: 0,
            netLimit: Int64.max, netUsed: 0
        )
        expect(extremeRes.energyAvailable == 100 && extremeRes.bandwidthAvailable == Int64.max,
               "R2-L10: AccountResource saturates negative/overflowing resource values safely")
        expect(TxService.safeTronEnergyCostSun(energy: 1_000_000_000, priceSun: 1_000_000_000, marginPercent: Int.max) == nil,
               "R2-L10: safeTronEnergyCostSun rejects extreme marginPercent overflow cleanly")

        // 8. ExtendedKey preserves xprv/tprv network version and WalletResolver enforces it on BTC.
        if let seed = BIP39.seed(mnemonic: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"),
           let master = ExtendedKey.master(fromSeed: seed),
           let xprvMain = master.serialized(isPrivate: true) {
            // Re-encode same key with testnet tprv version bytes 0x04358394.
            let rawMain = Base58.decodeCheck(xprvMain)!
            let tprvStr = Base58.encodeCheck(payload: [0x04, 0x35, 0x83, 0x94] + Array(rawMain.dropFirst(4)))
            expect(ExtendedKey.parse(xprvMain)?.isTestnetVersion == false && ExtendedKey.parse(tprvStr)?.isTestnetVersion == true,
                   "R2-L11: ExtendedKey.parse distinguishes xprv mainnet vs tprv testnet")
            var btcTprvW = WalletConfig(); btcTprvW.chain = .btc; btcTprvW.xprv = tprvStr
            expect(WalletResolver.validate(btcTprvW, testnet: false) != nil && WalletResolver.resolve(btcTprvW, testnet: false).error != nil,
                   "R2-L11: BTC WalletResolver rejects tprv on mainnet")
            expect(WalletResolver.validate(btcTprvW, testnet: true) == nil && WalletResolver.resolve(btcTprvW, testnet: true).error == nil,
                   "R2-L11: BTC WalletResolver accepts tprv on testnet")
        } else {
            expect(false, "R2-L11: ExtendedKey test setup failed")
        }

        // 9. buildWalletTransferAssets ignores liveSnapshot whose address or baseChain does not match rt.
        var wEth = WalletConfig()
        wEth.chain = .eth
        wEth.privateKey = String(repeating: "1", count: 64)
        let rtEth = WalletRuntime(configID: wEth.id, resolved: WalletResolver.resolve(wEth, testnet: false))
        let wrongAddrSnap = AddressLookupResult(
            address: "0x000000000000000000000000000000000000dEaD",
            baseChain: .eth, chainLabel: "Ethereum", chainId: 1, isTestnet: false, isActivated: nil, fiat: .cny,
            holdings: [TokenHolding(id: "native", contract: "", symbol: "ETH", decimals: 18, balanceRaw: U256(999), balanceDisplay: 999, priceId: "ethereum", usdPrice: nil, isKnown: true)],
            unpricedItems: [], totalCNY: 999, priceWarning: nil, note: nil, queriedAt: Date()
        )
        let assetsFromWrongSnap = MonitorEngine.buildWalletTransferAssets(rt: rtEth, snapshot: wrongAddrSnap, tronFeeLimitSun: 30_000_000)
        expect(assetsFromWrongSnap.first?.asset.balanceRaw == U256.zero,
               "R2-L8: buildWalletTransferAssets ignores snapshot from a different address")

        // 10. BTC walletsTargeting / removeAndDetachDependents detaches mainnet dependents even when deleted in testnet mode.
        var btcVault = WalletConfig(); btcVault.id = "btc-v1"; btcVault.name = "BTC冷库"; btcVault.chain = .btc
        btcVault.privateKey = String(repeating: "5", count: 64); btcVault.isVault = true
        let btcVaultMainAddr = WalletResolver.resolve(btcVault, testnet: false).address
        var btcSrc = WalletConfig(); btcSrc.id = "btc-s1"; btcSrc.name = "BTC热钱包"; btcSrc.chain = .btc
        btcSrc.privateKey = String(repeating: "6", count: 64); btcSrc.targetAddress = btcVaultMainAddr; btcSrc.sweepEnabled = true
        var btcDetachCfg = AppConfig(); btcDetachCfg.wallets = [btcSrc, btcVault]
        let detachedInTestnet = btcDetachCfg.removeAndDetachDependents(id: btcVault.id, testnet: true)
        expect(detachedInTestnet == ["BTC热钱包"] && btcDetachCfg.wallets.first?.sweepEnabled == false && btcDetachCfg.wallets.first?.targetAddress.isEmpty == true,
               "R2-L9: deleting mainnet BTC vault while in testnet mode still detaches mainnet dependent source wallet")
    }

    // MARK: - Adversarial Re-Review Round 3 Regression Tests

    private static func testRound3ReReviewRegressions() {
        // 1. Ethereum JSON-RPC QUANTITY encoding (no leading zeros like "0x01" or "0x0de0...").
        expect(HexUtil.quantityHex(.zero) == "0x0", "R3-C1: quantityHex(0) == 0x0")
        expect(HexUtil.quantityHex(U256(1)) == "0x1", "R3-C1: quantityHex(1) == 0x1 (no leading zero)")
        expect(HexUtil.quantityHex(U256(15)) == "0xf", "R3-C1: quantityHex(15) == 0xf")
        expect(HexUtil.quantityHex(U256(16)) == "0x10", "R3-C1: quantityHex(16) == 0x10")
        let oneEth = U256(decimal: "1000000000000000000")!
        expect(HexUtil.quantityHex(oneEth) == "0xde0b6b3a7640000", "R3-C1: quantityHex(1 ETH) strips leading nibble zero")

        // 2. HexUtil.u256FromHex & EthApi.parseERC20BalanceHex fail closed on empty "0x" / non-64-hex data.
        expect(HexUtil.u256FromHex("0x") == nil && HexUtil.u256FromHex("0x0") == U256.zero,
               "R3-M3: HexUtil.u256FromHex rejects empty 0x while accepting 0x0")
        expect(EthApi.parseERC20BalanceHex("0x") == nil && EthApi.parseERC20BalanceHex("0x01") == nil,
               "R3-M3: parseERC20BalanceHex rejects empty 0x and non-32-byte payloads")
        expect(EthApi.parseERC20BalanceHex("0x" + String(repeating: "0", count: 56) + "05f5e100") == U256(100_000_000),
               "R3-M3: parseERC20BalanceHex parses valid 32-byte uint256")

        // 3. EthApi.resolveGasFees preserves 0 priority on baseFee>0 L2s (Arbitrum) AND prices baseFee==0 chains (BSC) properly.
        if let arbFees = EthApi.resolveGasFees(baseFee: 10_000_000, priority: 0, gotPriority: true, gasPrice: nil) {
            expect(arbFees.maxPriorityFeePerGas == 0 && arbFees.maxFeePerGas == 20_000_000,
                   "R3-H2: Arbitrum (baseFee>0, priority=0) preserves 0 priority tip")
        } else {
            expect(false, "R3-H2: Arbitrum resolveGasFees returned nil")
        }
        if let bscFees = EthApi.resolveGasFees(baseFee: 0, priority: 0, gotPriority: true, gasPrice: 3_000_000_000) {
            expect(bscFees.maxPriorityFeePerGas == 3_000_000_000 && bscFees.maxFeePerGas == 3_000_000_000,
                   "R3-H2: BSC (baseFee==0, priority=0) sets tip == maxFee == gasPrice (not 0)")
        } else {
            expect(false, "R3-H2: BSC resolveGasFees returned nil")
        }
        if let legacyFees = EthApi.resolveGasFees(baseFee: 0, priority: 1_500_000_000, gotPriority: false, gasPrice: 5_000_000_000) {
            expect(legacyFees.maxPriorityFeePerGas == 5_000_000_000 && legacyFees.maxFeePerGas == 5_000_000_000,
                   "R3-H2: baseFee==0 fallback without priority matches full gasPrice")
        } else {
            expect(false, "R3-H2: legacy resolveGasFees returned nil")
        }

        // 4. BTC wallet with btcAddressType=="" preserves resolved P2PKH / P2SH type (never silently mutating to P2WPKH).
        var btcLegacyKey = WalletConfig()
        btcLegacyKey.chain = .btc
        btcLegacyKey.privateKey = String(repeating: "1", count: 64)
        btcLegacyKey.btcAddressType = ""
        expect(WalletResolver.resolve(btcLegacyKey, testnet: false).btcType == .p2pkh,
               "R3-UI2: hex BTC privateKey with empty btcAddressType resolves to .p2pkh")
        var btcBip49 = WalletConfig()
        btcBip49.chain = .btc
        btcBip49.mnemonic = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        btcBip49.derivationPath = "m/49'/0'/0'/0/0"
        btcBip49.btcAddressType = ""
        expect(WalletResolver.resolve(btcBip49, testnet: false).btcType == .p2shP2wpkh,
               "R3-UI2: m/49' mnemonic with empty btcAddressType resolves to .p2shP2wpkh")
    }

    // MARK: - Adversarial Re-Review Round 4 Regression Tests

    private static func testRound4ReReviewRegressions() {
        // 1. OP-Stack chain detection & GasPriceOracle ABI encoding (Base 8453, Optimism 10 + testnets).
        expect(EthApi.isOPStackChain(10) && EthApi.isOPStackChain(8453)
               && EthApi.isOPStackChain(84532) && EthApi.isOPStackChain(11155420),
               "R4-C2: OP-Stack chains recognized (Optimism, Base, OP Sepolia, Base Sepolia)")
        expect(!EthApi.isOPStackChain(1) && !EthApi.isOPStackChain(42161)
               && !EthApi.isOPStackChain(137) && !EthApi.isOPStackChain(56),
               "R4-C2: Non-OP-Stack chains (Mainnet, Arbitrum, Polygon, BSC) excluded")

        let upperCall = EthApi.encodeOPStackL1FeeUpperBound(unsignedTxSize: 130)
        let expectedUpperSel = Array(Hashing.keccak256(Array("getL1FeeUpperBound(uint256)".utf8)).prefix(4))
        expect(upperCall.count == 36
               && Array(upperCall.prefix(4)) == expectedUpperSel
               && upperCall[35] == 130
               && upperCall[4..<35].allSatisfy { $0 == 0 },
               "R4-C2: getL1FeeUpperBound(uint256) ABI encoding matches 4-byte selector + 32-byte BE size")

        let fallbackCall = EthApi.encodeOPStackL1FeeFallback(worstCaseTxSize: 200)
        let expectedFallbackSel = Array(Hashing.keccak256(Array("getL1Fee(bytes)".utf8)).prefix(4))
        expect(fallbackCall.count == 4 + 32 + 32 + 224
               && Array(fallbackCall.prefix(4)) == expectedFallbackSel
               && fallbackCall[35] == 32
               && fallbackCall[67] == 200
               && fallbackCall[68..<(68 + 200)].allSatisfy { $0 == 0xff }
               && fallbackCall[(68 + 200)...].allSatisfy { $0 == 0x00 },
               "R4-C2: getL1Fee(bytes) worst-case fallback ABI encoding matches dynamic bytes layout")

        // 2. TRON singleTxBandwidthAvailable enforces java-tron's non-combinable pool rule.
        let splitPoolRes = TronApi.AccountResource(
            energyLimit: 200_000, energyUsed: 0,
            freeNetLimit: 600, freeNetUsed: 400, // freeAvail = 200
            netLimit: 200, netUsed: 0            // stakedAvail = 200
        )
        expect(splitPoolRes.freeBandwidthAvailable == 200
               && splitPoolRes.stakedBandwidthAvailable == 200
               && splitPoolRes.bandwidthAvailable == 400
               && splitPoolRes.singleTxBandwidthAvailable == 200,
               "R4-C3: singleTxBandwidthAvailable takes max(free, staked) instead of summing pools")
        var blockedSplitPool = false
        do {
            _ = try TxService.evaluateTronTRC20Affordability(
                energyNeeded: 65_000,
                energyAvailable: 200_000,
                bandwidthAvailable: splitPoolRes.singleTxBandwidthAvailable,
                energyPriceSun: 420,
                feeLimitSun: 50_000_000,
                availableTrxSun: 0
            )
        } catch {
            blockedSplitPool = true
        }
        expect(blockedSplitPool, "R4-C3: TRC20 affordability rejects split 200+200 bandwidth pool when liquid TRX is 0")

        let stakedSufficientRes = TronApi.AccountResource(
            energyLimit: 200_000, energyUsed: 0,
            freeNetLimit: 600, freeNetUsed: 400, // freeAvail = 200
            netLimit: 500, netUsed: 0            // stakedAvail = 500
        )
        expect(stakedSufficientRes.singleTxBandwidthAvailable == 500,
               "R4-C3: singleTxBandwidthAvailable uses larger staked pool (500)")
        var allowedStakedPool = false
        if let (_, burn) = try? TxService.evaluateTronTRC20Affordability(
            energyNeeded: 65_000,
            energyAvailable: 200_000,
            bandwidthAvailable: stakedSufficientRes.singleTxBandwidthAvailable,
            energyPriceSun: 420,
            feeLimitSun: 50_000_000,
            availableTrxSun: 0
        ) {
            allowedStakedPool = (burn == 0)
        }
        expect(allowedStakedPool, "R4-C3: TRC20 affordability succeeds with 0 TRX when single pool covers 350 B")

        // 3. WalletRuntime.extraHoldingsDiscoveryFailed default + toggle.
        var ethWallet = WalletConfig()
        ethWallet.chain = .eth
        ethWallet.addressOverride = "0x000000000000000000000000000000000000dEaD"
        var rt = WalletRuntime(configID: ethWallet.id, resolved: WalletResolver.resolve(ethWallet, testnet: false))
        expect(!rt.extraHoldingsDiscoveryFailed, "R4-C4: extraHoldingsDiscoveryFailed defaults to false")
        rt.extraHoldingsDiscoveryFailed = true
        expect(rt.extraHoldingsDiscoveryFailed, "R4-C4: extraHoldingsDiscoveryFailed flag stores discovery failure state")

        // 4. Token decimals validation rejects out-of-range / unparsed (-1) values consistently with WalletEditorView readiness.
        var ercBad = WalletConfig()
        ercBad.chain = .erc20
        ercBad.addressOverride = "0x000000000000000000000000000000000000dEaD"
        ercBad.token = TokenConfig(symbol: "USDT", contract: "0xdAC17F958D2ee523a2206206994597C13D831ec7", decimals: -1, priceId: "tether")
        expect(WalletResolver.validate(ercBad, testnet: false) != nil,
               "R4-UI4: WalletResolver.validate rejects unparsed (-1) ERC20 token decimals")
        ercBad.token?.decimals = 19
        expect(WalletResolver.validate(ercBad, testnet: false) != nil,
               "R4-UI4: WalletResolver.validate rejects >18 ERC20 token decimals")
        ercBad.token?.decimals = 6
        expect(WalletResolver.validate(ercBad, testnet: false) == nil,
               "R4-UI4: WalletResolver.validate accepts valid 6-decimal ERC20 token")
    }

    // MARK: - Adversarial Re-Review Round 5 Regression Tests

    private static func testRound5ReReviewRegressions() {
        // 1. TronApi.effectiveBase mirrors BtcApi.effectiveBase: routes default mainnet TRONGrid to Nile on testnet,
        // while preserving custom endpoints (e.g. Shasta).
        expect(TronApi.effectiveBase(configured: "", testnet: false) == "https://api.trongrid.io",
               "R5-CLI1: TronApi empty base defaults to mainnet when testnet == false")
        expect(TronApi.effectiveBase(configured: "", testnet: true) == "https://nile.trongrid.io",
               "R5-CLI1: TronApi empty base switches to Nile when testnet == true")
        expect(TronApi.effectiveBase(configured: "https://api.trongrid.io///", testnet: true) == "https://nile.trongrid.io",
               "R5-CLI1: TronApi default mainnet URL with trailing slashes switches to Nile on testnet")
        expect(TronApi.effectiveBase(configured: "https://api.shasta.trongrid.io/", testnet: true) == "https://api.shasta.trongrid.io",
               "R5-CLI1: TronApi preserves custom Shasta testnet URL")

        // 2. MonitorEngine.extractTronExtraHoldings clears priceId on testnet so testnet TRON extra holdings never price at real fiat.
        let sampleOverview = TronApi.AccountOverview(
            trxSun: 50_000_000,
            isActivated: true,
            trc20Balances: [(contract: TokenConfig.tronUsdt.contract, raw: U256(100_000_000))]
        )
        let (mainnetExtras, _) = MonitorEngine.extractTronExtraHoldings(
            from: sampleOverview, includeNative: true, excludingContract: nil, testnet: false
        )
        expect(mainnetExtras.count == 2
               && mainnetExtras.first(where: { $0.id == "native" })?.priceId == "tron"
               && mainnetExtras.first(where: { $0.symbol == "USDT" })?.priceId == "tether",
               "R5-UI4: extractTronExtraHoldings assigns CoinGecko priceIds on mainnet")
        let (testnetExtras, _) = MonitorEngine.extractTronExtraHoldings(
            from: sampleOverview, includeNative: true, excludingContract: nil, testnet: true
        )
        expect(testnetExtras.count == 2
               && testnetExtras.allSatisfy { $0.priceId == nil },
               "R5-UI4: extractTronExtraHoldings strips all CoinGecko priceIds on testnet")

        // 3. L2 Sepolia testnets (Base Sepolia 84532, OP Sepolia 11155420, Arbitrum Sepolia 421614) metadata & ExplorerURLs.
        let sampleEth = "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A"
        for (cid, expectedHost) in [
            (84532, "https://sepolia.basescan.org"),
            (11155420, "https://sepolia-optimism.etherscan.io"),
            (421614, "https://sepolia.arbiscan.io"),
        ] {
            let meta = EVMNetworkPreset.metadata(for: cid)
            expect(meta.isTestnet && meta.nativeSymbol == "SepoliaETH" && meta.nativePriceId == nil && meta.explorerBase == expectedHost,
                   "R5-CLI2: EVMNetworkPreset.metadata(\(cid)) classifies L2 Sepolia accurately as testnet")
            let url = ExplorerURL.address(sampleEth, baseChain: .eth, testnet: true, evmChainId: cid)?.absoluteString ?? ""
            expect(url == "\(expectedHost)/address/\(sampleEth)",
                   "R5-CLI2: ExplorerURL.address builds valid explorer link for chainId \(cid)")
        }
    }

    // MARK: - Adversarial Re-Review Round 8 Regression Tests

    private static func testRound8ReReviewRegressions() {
        // 1. WalletRuntime.displaySymbol tracks active EVM chain native symbol (POL / BNB / SepoliaETH).
        var ethCfg = WalletConfig()
        ethCfg.chain = .eth
        ethCfg.addressOverride = "0x19E7E376E7C213B7E7e7e46cc70A5dD086DAff2A"
        var ethRT = WalletRuntime(configID: ethCfg.id, resolved: WalletResolver.resolve(ethCfg, testnet: false))
        ethRT.balanceDisplay = 100
        expect(ethRT.displaySymbol == "ETH" && ethRT.balanceText == "100 ETH",
               "R8-UI4: WalletRuntime.displaySymbol defaults to ETH when evmNativeSymbol is nil")
        ethRT.evmNativeSymbol = EVMNetworkPreset.metadata(for: 137).nativeSymbol
        expect(ethRT.displaySymbol == "POL" && ethRT.balanceText == "100 POL",
               "R8-UI4: WalletRuntime.displaySymbol reflects Polygon POL")
        ethRT.evmNativeSymbol = EVMNetworkPreset.metadata(for: 56).nativeSymbol
        expect(ethRT.displaySymbol == "BNB" && ethRT.balanceText == "100 BNB",
               "R8-UI4: WalletRuntime.displaySymbol reflects BNB Chain BNB")

        // 2. ethNativeBalanceUnknown prevents false 0-ETH lockout on ERC-20 transfer eligibility & readiness.
        var ercCfg = WalletConfig()
        ercCfg.chain = .erc20
        ercCfg.privateKey = String(repeating: "1", count: 64)
        ercCfg.token = TokenConfig.usdt
        ercCfg.threshold = 10
        ercCfg.sweepEnabled = true
        ercCfg.targetAddress = "0x000000000000000000000000000000000000dEaD"
        var ercRT = WalletRuntime(configID: ercCfg.id, resolved: WalletResolver.resolve(ercCfg, testnet: false))
        ercRT.balanceRaw = U256(100_000_000)
        ercRT.balanceDisplay = 100
        ercRT.lastChecked = Date()
        ercRT.ethNativeBalanceUnknown = true
        let entriesUnknown = MonitorEngine.buildWalletTransferAssets(rt: ercRT, snapshot: nil, tronFeeLimitSun: 30_000_000)
        expect(entriesUnknown.first?.eligibility.isAvailable == true,
               "R8-UI1: ERC-20 stays transferable when native gas balance query failed transiently (ethNativeBalanceUnknown)")
        let readyUnknown = MonitorEngine.evaluateAutoTransferReadiness(
            rt: ercRT, settings: Settings(), allWallets: [ercCfg], addressBook: []
        )
        expect(!readyUnknown.warnings.contains(where: { $0 == L("readiness.warn_eth_zero_gas") }),
               "R8-UI1: Readiness suppresses false 0-ETH warning when ethNativeBalanceUnknown == true")

        ercRT.ethNativeBalanceUnknown = false
        let entriesZeroGas = MonitorEngine.buildWalletTransferAssets(rt: ercRT, snapshot: nil, tronFeeLimitSun: 30_000_000)
        expect(entriesZeroGas.first?.eligibility.isAvailable == false,
               "R8-UI1: ERC-20 is disabled when native gas balance is confirmed 0 (ethNativeBalanceUnknown == false)")
    }

    // MARK: - Adversarial Re-Review Round 9 Regression Tests

    private static func testRound9ReReviewRegressions() {
        // 1. Outgoing loop check catches unresolved local target wallet via cachedAddress / addressOverride.
        var srcWallet = WalletConfig()
        srcWallet.chain = .eth
        srcWallet.privateKey = String(repeating: "1", count: 64)
        srcWallet.threshold = 0.05
        srcWallet.sweepEnabled = true
        srcWallet.targetAddress = "0x000000000000000000000000000000000000dEaD"
        var brokenTarget = WalletConfig()
        brokenTarget.name = "BrokenLoopTarget"
        brokenTarget.chain = .eth
        brokenTarget.mnemonic = "not a valid bip39 mnemonic phrase at all" // fails WalletResolver.resolve!
        brokenTarget.cachedAddress = "0x000000000000000000000000000000000000dEaD"
        brokenTarget.sweepEnabled = true
        let srcRT = WalletRuntime(configID: srcWallet.id, resolved: WalletResolver.resolve(srcWallet, testnet: false))
        let readiness = MonitorEngine.evaluateAutoTransferReadiness(
            rt: srcRT, settings: Settings(), allWallets: [srcWallet, brokenTarget], addressBook: []
        )
        expect(!readiness.isReady && readiness.issues.contains(where: { $0 == L("readiness.issue_target_loop", "BrokenLoopTarget") }),
               "R9-C2: Outgoing loop guard catches unresolved target wallet via cachedAddress")

        // 2. TRC-20 with extraHoldingsDiscoveryFailed does NOT falsely report 0 TRX warning.
        var trcCfg = WalletConfig()
        trcCfg.chain = .trc20
        trcCfg.privateKey = String(repeating: "2", count: 64)
        trcCfg.token = TokenConfig.tronUsdt
        var trcRT = WalletRuntime(configID: trcCfg.id, resolved: WalletResolver.resolve(trcCfg, testnet: false))
        trcRT.balanceRaw = U256(50_000_000)
        trcRT.balanceDisplay = 50
        trcRT.lastChecked = Date()
        trcRT.extraHoldingsDiscoveryFailed = true
        let trcEntries = MonitorEngine.buildWalletTransferAssets(rt: trcRT, snapshot: nil, tronFeeLimitSun: 30_000_000)
        expect(trcEntries.first?.eligibility.isAvailable == true && trcEntries.first?.eligibility.warning == nil,
               "R9-S2: TRC-20 with transient accountOverview failure does not falsely warn 0 TRX")

        // 3. WalletCandidate.token is mutable so probed USDC/DAI candidate rows bind the discovered token.
        var cand = WalletCandidate(
            id: "erc20", chain: .erc20, btcAddressType: nil, token: TokenConfig.usdt,
            address: "0x000000000000000000000000000000000000dEaD", derivationPath: "",
            title: "ERC20", subtitle: ""
        )
        cand.token = TokenConfig.usdc
        expect(cand.token?.symbol == "USDC" && cand.token?.contract == TokenConfig.usdc.contract,
               "R9-UI3: WalletCandidate.token can be updated to probed non-USDT token (USDC)")
    }

    // MARK: - Adversarial Re-Review Round 10 Regression Tests

    private static func testRound10ReReviewRegressions() {
        // 1. Live-resolved wallet ignores stale cachedAddress in walletsTargeting & evaluateAutoTransferReadiness.
        var rotatedWallet = WalletConfig()
        rotatedWallet.name = "RotatedWallet"
        rotatedWallet.chain = .eth
        rotatedWallet.privateKey = String(repeating: "2", count: 64) // resolves to Addr2 != 0x...dEaD
        rotatedWallet.cachedAddress = "0x000000000000000000000000000000000000dEaD" // stale Addr1
        rotatedWallet.sweepEnabled = true

        var hotWallet = WalletConfig()
        hotWallet.name = "HotWallet"
        hotWallet.chain = .eth
        hotWallet.privateKey = String(repeating: "1", count: 64)
        hotWallet.threshold = 0.1
        hotWallet.sweepEnabled = true
        hotWallet.targetAddress = "0x000000000000000000000000000000000000dEaD"

        var cfg = AppConfig()
        cfg.wallets = [hotWallet, rotatedWallet]
        expect(cfg.walletsTargeting(walletID: rotatedWallet.id, testnet: false).isEmpty,
               "R10-C2: walletsTargeting ignores stale cachedAddress when live resolution succeeds")

        let hotRT = WalletRuntime(configID: hotWallet.id, resolved: WalletResolver.resolve(hotWallet, testnet: false))
        let readiness = MonitorEngine.evaluateAutoTransferReadiness(
            rt: hotRT, settings: Settings(), allWallets: cfg.wallets, addressBook: []
        )
        expect(readiness.isReady,
               "R10-C2: evaluateAutoTransferReadiness ignores stale cachedAddress on live-resolved wallet (no false loop)")
    }

    // MARK: - Adversarial Re-Review Round 12 Regression Tests

    private static func testRound12ReReviewRegressions() {
        let mnemonicA = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        let mnemonicB = "legal winner thank year wave sausage worth useful legal winner thank yellow"
        let xprvB = "xprv9s21ZrQH143K3QTDL4LXw2F7HEK3wJUD2nW2nRk4stbPy6cq3jPPqjiChkVvvNKmPGJxWUtg6LnF5kejMRNNU3TGtRBeJgk33yuGBxrMPHi"

        // 1. Standard mnemonic derivation paths map back to "" so switching chains & probing use per-chain defaults.
        var btcStd = WalletConfig()
        btcStd.chain = .btc
        btcStd.btcAddressType = BTCAddressType.p2wpkh.rawValue
        btcStd.mnemonic = mnemonicA
        btcStd.derivationPath = "m/84'/0'/0'/0/0"
        expect(WalletEditorView.initialCustomDerivationPath(for: btcStd, testnet: false).isEmpty,
               "R12-UI1: Standard BTC P2WPKH mnemonic default path clears customDerivationPath to empty")
        expect(WalletEditorView.initialCustomDerivationPath(for: btcStd, testnet: true) == "m/84'/0'/0'/0/0",
               "R12-UI1: Mainnet path on testnet mode is preserved verbatim as custom")

        var ethStd = WalletConfig()
        ethStd.chain = .eth
        ethStd.mnemonic = mnemonicA
        ethStd.derivationPath = "m/44'/60'/0'/0/0"
        expect(WalletEditorView.initialCustomDerivationPath(for: ethStd, testnet: false).isEmpty,
               "R12-UI1: Standard ETH mnemonic default path clears customDerivationPath to empty")

        var ethCustom = ethStd
        ethCustom.derivationPath = "m/44'/60'/0'/0/5"
        expect(WalletEditorView.initialCustomDerivationPath(for: ethCustom, testnet: false) == "m/44'/60'/0'/0/5",
               "R12-UI1: Non-default custom mnemonic path (account index 5) is preserved verbatim")

        var xprvWallet = WalletConfig()
        xprvWallet.chain = .eth
        xprvWallet.xprv = xprvB
        xprvWallet.derivationPath = "0/0"
        expect(WalletEditorView.initialCustomDerivationPath(for: xprvWallet, testnet: false) == "0/0",
               "R12-UI1: xprv relative derivation path is preserved verbatim")

        // 2. Replacing a mnemonic with a new mnemonic or xprv clears stale custom/invalid derivation paths.
        let replacedByXprv = WalletEditorView.detectResolvingStalePath(
            input: xprvB,
            passphrase: "",
            customDerivationPath: "m/84'/0'/0'/0/0",
            testnet: false,
            previousValidInputMode: .mnemonic,
            previousValidNormalizedInput: mnemonicA,
            existingInitialInput: mnemonicA
        )
        let directXprv = WalletAutoDetector.detect(input: xprvB, customDerivationPath: "", testnet: false)
        expect(replacedByXprv.didResetPath
               && replacedByXprv.effectivePath.isEmpty
               && replacedByXprv.result.candidates.map(\.address) == directXprv.candidates.map(\.address),
               "R12-UI1: Replacing mnemonic with xprv clears stale mnemonic path instead of deriving +5 extra levels")

        let replacedAfterBadPath = WalletEditorView.detectResolvingStalePath(
            input: mnemonicB,
            passphrase: "",
            customDerivationPath: "m/bad",
            testnet: false,
            previousValidInputMode: .mnemonic,
            previousValidNormalizedInput: mnemonicA,
            existingInitialInput: mnemonicA
        )
        let directMnemonicB = WalletAutoDetector.detect(input: mnemonicB, customDerivationPath: "", testnet: false)
        expect(replacedAfterBadPath.didResetPath
               && replacedAfterBadPath.effectivePath.isEmpty
               && replacedAfterBadPath.result.candidates.first(where: { $0.chain == .eth })?.address
                   == directMnemonicB.candidates.first(where: { $0.chain == .eth })?.address,
               "R12-UI1: Replacing mnemonic after an invalid custom path resets path and derives standard candidates")

        let sameMnemonicBadPath = WalletEditorView.detectResolvingStalePath(
            input: mnemonicA,
            passphrase: "",
            customDerivationPath: "m/bad",
            testnet: false,
            previousValidInputMode: .mnemonic,
            previousValidNormalizedInput: mnemonicA,
            existingInitialInput: mnemonicA
        )
        expect(!sameMnemonicBadPath.didResetPath && sameMnemonicBadPath.result.candidates.isEmpty,
               "R12-UI1: Editing customDerivationPath to invalid text on same mnemonic preserves error instead of wiping input")

        // 3. Chain-aware tokenPresetFor rejects cross-chain tags and falls back to custom on any field edit.
        expect(WalletEditorView.tokenPresetFor(TokenConfig.usdt, chain: .erc20) == "usdt",
               "R12-UI2: ERC20 USDT matches usdt preset on .erc20")
        expect(WalletEditorView.tokenPresetFor(TokenConfig.usdc, chain: .erc20) == "usdc",
               "R12-UI2: ERC20 USDC matches usdc preset on .erc20")
        expect(WalletEditorView.tokenPresetFor(TokenConfig.usdc, chain: .trc20) == "custom",
               "R12-UI2: ERC20 USDC does NOT emit invalid usdc tag on .trc20")
        expect(WalletEditorView.tokenPresetFor(TokenConfig.tronUsdt, chain: .erc20) == "custom",
               "R12-UI2: TRON USDT contract on .erc20 switches preset to custom for one-click reset")
        expect(WalletEditorView.tokenPresetFor(TokenConfig.tronUsdt, chain: .trc20) == "usdt",
               "R12-UI2: TRON USDT matches usdt preset on .trc20")
        var editedUsdt = TokenConfig.usdt
        editedUsdt.decimals = 18
        expect(WalletEditorView.tokenPresetFor(editedUsdt, chain: .erc20) == "custom",
               "R12-UI2: Editing USDT decimals away from 6 switches preset to custom")
    }

    // MARK: - Adversarial Re-Review Round 13 Regression Tests

    private static func testRound13ReReviewRegressions() {
        let mnemonicA = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        let mnemonicB = "legal winner thank year wave sausage worth useful legal winner thank yellow"
        let masterA = ExtendedKey.master(fromSeed: BIP39.seed(mnemonic: mnemonicA, passphrase: "")!)!
        let accountA = masterA.derive(path: "m/84'/0'/0'")!
        let xprvMaster = "xprv9s21ZrQH143K3QTDL4LXw2F7HEK3wJUD2nW2nRk4stbPy6cq3jPPqjiChkVvvNKmPGJxWUtg6LnF5kejMRNNU3TGtRBeJgk33yuGBxrMPHi"

        // 1. BIP32.derive(path:) rejects empty segments, leading/trailing slashes, signs, and absolute m/... on depth > 0.
        expect(masterA.derive(path: "m") != nil, "R13-C3: depth-0 master accepts 'm'")
        expect(masterA.derive(path: "") == nil && masterA.derive(path: "   ") == nil,
               "R13-C3: BIP32.derive rejects empty/whitespace path")
        expect(masterA.derive(path: "/") == nil && masterA.derive(path: "///") == nil && masterA.derive(path: "m/") == nil,
               "R13-C3: BIP32.derive rejects bare slashes and trailing slash on 'm/'")
        expect(masterA.derive(path: "m/84'/0'//0/0") == nil && masterA.derive(path: "/0/0") == nil && masterA.derive(path: "0/0/") == nil,
               "R13-C3: BIP32.derive rejects empty interior/leading/trailing segments")
        expect(masterA.derive(path: "m/+84'/0'/0'/0/0") == nil,
               "R13-C3: BIP32.derive rejects '+' sign in path index")
        expect(accountA.depth == 3 && accountA.derive(path: "m/84'/0'/0'/0/0") == nil && accountA.derive(path: "m") == nil,
               "R13-C3: non-master ExtendedKey (depth > 0) rejects absolute 'm/...' path")
        expect(accountA.derive(path: "0/0") != nil,
               "R13-C3: non-master ExtendedKey accepts valid relative path '0/0'")

        // 2. Replacing a mnemonic clears BOTH stale mnemonicPassphrase and customDerivationPath.
        let replacedMnemonic = WalletEditorView.detectResolvingStalePath(
            input: mnemonicB,
            passphrase: "secret-passphrase",
            customDerivationPath: "m/44'/60'/0'/0/5",
            testnet: false,
            previousValidInputMode: .mnemonic,
            previousValidNormalizedInput: mnemonicA,
            existingInitialInput: mnemonicA
        )
        let directMnemonicB = WalletAutoDetector.detect(input: mnemonicB, passphrase: "", customDerivationPath: "", testnet: false)
        expect(replacedMnemonic.didResetPassphrase
               && replacedMnemonic.didResetPath
               && replacedMnemonic.effectivePassphrase.isEmpty
               && replacedMnemonic.effectivePath.isEmpty
               && replacedMnemonic.result.candidates.map(\.address) == directMnemonicB.candidates.map(\.address),
               "R13-C1: Replacing mnemonic clears stale passphrase & custom path and derives clean standard addresses")

        // 3. Switching existing xprv -> mnemonic (with custom path/passphrase) -> back to existing xprv resets stale path & passphrase.
        let returnedToExistingXprv = WalletEditorView.detectResolvingStalePath(
            input: xprvMaster,
            passphrase: "secret-passphrase",
            customDerivationPath: "m/44'/60'/0'/0/5",
            testnet: false,
            previousValidInputMode: .mnemonic,
            previousValidNormalizedInput: mnemonicA,
            existingInitialInput: xprvMaster
        )
        let directXprv = WalletAutoDetector.detect(input: xprvMaster, passphrase: "", customDerivationPath: "", testnet: false)
        expect(returnedToExistingXprv.didResetPath
               && returnedToExistingXprv.didResetPassphrase
               && returnedToExistingXprv.result.candidates.map(\.address) == directXprv.candidates.map(\.address),
               "R13-C2: Returning to existing xprv after entering custom path on another secret resets stale path & passphrase")

        // 4. Editing passphrase on the SAME mnemonic keeps passphrase and custom path intact.
        let sameMnemonicNewPass = WalletEditorView.detectResolvingStalePath(
            input: mnemonicA,
            passphrase: "new-pass",
            customDerivationPath: "m/44'/60'/0'/0/5",
            testnet: false,
            previousValidInputMode: .mnemonic,
            previousValidNormalizedInput: mnemonicA,
            existingInitialInput: mnemonicA
        )
        expect(!sameMnemonicNewPass.didResetPassphrase && !sameMnemonicNewPass.didResetPath
               && sameMnemonicNewPass.effectivePassphrase == "new-pass"
               && sameMnemonicNewPass.effectivePath == "m/44'/60'/0'/0/5",
               "R13-C1: Editing passphrase on same mnemonic preserves passphrase and custom path")

        // 5. tokenPresetFor(..., decimalsInput:) stays "custom" when decimalsInput is empty or invalid.
        expect(WalletEditorView.tokenPresetFor(TokenConfig.usdt, chain: .erc20, decimalsInput: "") == "custom"
               && WalletEditorView.tokenPresetFor(TokenConfig.usdt, chain: .erc20, decimalsInput: "20") == "custom"
               && WalletEditorView.tokenPresetFor(TokenConfig.usdt, chain: .erc20, decimalsInput: "18") == "custom",
               "R13-UI1: tokenPresetFor stays custom while tokenDecimalsInput is empty, out-of-range, or mismatched")
        expect(WalletEditorView.tokenPresetFor(TokenConfig.usdt, chain: .erc20, decimalsInput: "6") == "usdt",
               "R13-UI1: tokenPresetFor matches usdt when tokenDecimalsInput equals 6")
    }

    // MARK: - Adversarial Re-Review Round 14 Regression Tests

    private static func testRound14ReReviewRegressions() {
        // BIP-32 Test Vector 5: depth == 0 with non-zero childNumber must be rejected for both xprv and xpub.
        let badZeroDepthXprv = "xprv9s21ZrQH143K5xHBs26cwZK5DysagCJvyKkvGxYZfF4mZAqjPTNZDYRPyzMWuZqh2Ah4465C1KR38McHpLVffLbyzqfTkrY5tYLVhTL5ye4"
        let badZeroDepthXpub = "xpub661MyMwAqRbcJSMey3ddJhFon1i55f2nLYgX5LxBDabkRyAsvzgomLjsqFzpRTFkwhazZ36LecmLvsoS7aLKHNc4nYPgvP3geewEjpUTwEd"
        expect(ExtendedKey.parse(badZeroDepthXprv) == nil,
               "R14-C1: ExtendedKey.parse rejects depth-0 xprv with non-zero child index (BIP-32 Vector 5)")
        expect(ExtendedKey.parse(badZeroDepthXpub) == nil,
               "R14-C1: ExtendedKey.parse rejects depth-0 xpub with non-zero child index (BIP-32 Vector 5)")
    }

    // MARK: - Optional Local Encryption (AEAD) & iCloud Drive Sync Tests

    private static func testConfigEncryptionAndICloudSync() {
        let prevBackend = KeychainHelper.backend
        let prevEnv = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"]
        let prevLocked = AppConfig.isLocked
        let prevLockedEnv = AppConfig.lockedEnvelopeInfo
        let prevLoadErr = AppConfig.lastLoadError
        let prevKeychainErr = AppConfig.lastKeychainError
        let prevSavedHash = AppConfig.lastSavedHash
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("cs-enc-sync-\(UUID().uuidString)")
        let localDir = tmpDir.appendingPathComponent("local", isDirectory: true)
        let cloudDir = tmpDir.appendingPathComponent("icloud", isDirectory: true)
        let cfgURL = localDir.appendingPathComponent("config.json")
        try? FileManager.default.createDirectory(at: localDir, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: cloudDir, withIntermediateDirectories: true)

        let mockKC = MockKeychainBackend()
        KeychainHelper.backend = mockKC
        setenv("CRYPTOSWEEP_CONFIG", cfgURL.path, 1)
        ConfigVaultSession.shared.lock()
        AppConfig.isLocked = false
        AppConfig.lockedEnvelopeInfo = nil
        AppConfig.lastLoadError = nil
        AppConfig.lastKeychainError = nil

        defer {
            ConfigVaultSession.shared.lock()
            KeychainHelper.backend = prevBackend
            AppConfig.isLocked = prevLocked
            AppConfig.lockedEnvelopeInfo = prevLockedEnv
            AppConfig.lastLoadError = prevLoadErr
            AppConfig.lastKeychainError = prevKeychainErr
            AppConfig.lastSavedHash = prevSavedHash
            if let prevEnv { setenv("CRYPTOSWEEP_CONFIG", prevEnv, 1) } else { unsetenv("CRYPTOSWEEP_CONFIG") }
            try? FileManager.default.removeItem(at: tmpDir)
        }

        // 1. AEAD encrypt/decrypt round-trip, SecureKeyBox in-place wipe, unique random nonces,
        //    wrong password, AAD delimiter/header tamper & ciphertext tamper rejection.
        let samplePlain = Data("{\"secret\":\"hello-cryptosweep\"}".utf8)
        let testIter = EncryptedConfigEnvelope.minIterations
        expect(EncryptedConfigEnvelope.defaultIterations == 600_000,
               "ConfigCrypto: default PBKDF2 iterations is 600,000 (OWASP)")
        do {
            let enc1 = try ConfigCrypto.encryptWithNewPassword(
                plaintext: samplePlain,
                password: "StrongPassword#2026!",
                iterations: testIter,
                revision: 1,
                deviceID: "dev-mac-a"
            )
            defer { enc1.keyBox.wipe() }
            let enc2 = try ConfigCrypto.encrypt(
                plaintext: samplePlain,
                keyBox: enc1.keyBox,
                salt: enc1.salt,
                iterations: testIter,
                revision: 2,
                deviceID: "dev-mac-a"
            )
            expect(ConfigCrypto.isEncryptedEnvelope(enc1.encoded), "ConfigCrypto: detects encrypted envelope JSON")
            expect(!ConfigCrypto.isEncryptedEnvelope(samplePlain), "ConfigCrypto: distinguishes plaintext JSON")
            expect(enc1.envelope.nonce != enc2.envelope.nonce, "ConfigCrypto: fresh random 12-byte GCM nonce per write")

            let dec1 = try ConfigCrypto.decrypt(envelopeData: enc1.encoded, password: "StrongPassword#2026!")
            expect(dec1.plaintext == samplePlain && dec1.envelope.revision == 1 && !dec1.keyBox.isAllZeroBytes,
                   "ConfigCrypto: PBKDF2-HMAC-SHA512 + AES-256-GCM decrypt round-trip matches exactly")
            dec1.keyBox.wipe()
            expect(dec1.keyBox.isWiped && dec1.keyBox.isAllZeroBytes && dec1.keyBox.symmetricKey() == nil,
                   "SecureKeyBox: wipe() zeroes backing heap buffer in place and invalidates key use")

            // Wrong password rejected.
            var wrongRejected = false
            do {
                let d = try ConfigCrypto.decrypt(envelopeData: enc1.encoded, password: "WrongPassword#2026!")
                d.keyBox.wipe()
            } catch ConfigCryptoError.invalidPasswordOrTampered { wrongRejected = true }
            catch {}
            expect(wrongRejected, "ConfigCrypto: rejects wrong master password")

            // Header delimiter injection ("|" or control chars in deviceID/updatedAt) rejected by validateHeader.
            let pipeDeviceEnv = EncryptedConfigEnvelope(
                cryptosweepEncrypted: enc1.envelope.cryptosweepEncrypted,
                kdf: enc1.envelope.kdf,
                iterations: enc1.envelope.iterations,
                salt: enc1.envelope.salt,
                cipher: enc1.envelope.cipher,
                nonce: enc1.envelope.nonce,
                tag: enc1.envelope.tag,
                ciphertext: enc1.envelope.ciphertext,
                revision: enc1.envelope.revision,
                deviceID: "bad|device",
                updatedAt: enc1.envelope.updatedAt
            )
            var pipeRejected = false
            do { try ConfigCrypto.validateHeader(pipeDeviceEnv) }
            catch ConfigCryptoError.invalidEnvelopeEncoding { pipeRejected = true }
            catch {}
            expect(pipeRejected && !ConfigCrypto.sanitizeDeviceID("bad|dev\n1").contains("|"),
                   "ConfigCrypto: validateHeader rejects '|' AAD delimiter injection and sanitizeDeviceID strips unsafe chars")

            // Tamper AAD header field (revision 1 -> 99) rejected!
            let tamperedAAD = EncryptedConfigEnvelope(
                cryptosweepEncrypted: enc1.envelope.cryptosweepEncrypted,
                kdf: enc1.envelope.kdf,
                iterations: enc1.envelope.iterations,
                salt: enc1.envelope.salt,
                cipher: enc1.envelope.cipher,
                nonce: enc1.envelope.nonce,
                tag: enc1.envelope.tag,
                ciphertext: enc1.envelope.ciphertext,
                revision: 99,
                deviceID: enc1.envelope.deviceID,
                updatedAt: enc1.envelope.updatedAt
            )
            var aadTamperRejected = false
            do { _ = try ConfigCrypto.decrypt(envelope: tamperedAAD, keyBox: enc1.keyBox) }
            catch ConfigCryptoError.invalidPasswordOrTampered { aadTamperRejected = true }
            catch {}
            expect(aadTamperRejected, "ConfigCrypto: rejects 1-field AAD metadata tamper (revision)")

            // Tamper 1 byte of ciphertext rejected!
            var ctBytes = [UInt8](Data(base64Encoded: enc1.envelope.ciphertext)!)
            ctBytes[0] ^= 0x01
            let tamperedCT = EncryptedConfigEnvelope(
                cryptosweepEncrypted: enc1.envelope.cryptosweepEncrypted,
                kdf: enc1.envelope.kdf,
                iterations: enc1.envelope.iterations,
                salt: enc1.envelope.salt,
                cipher: enc1.envelope.cipher,
                nonce: enc1.envelope.nonce,
                tag: enc1.envelope.tag,
                ciphertext: Data(ctBytes).base64EncodedString(),
                revision: enc1.envelope.revision,
                deviceID: enc1.envelope.deviceID,
                updatedAt: enc1.envelope.updatedAt
            )
            var ctTamperRejected = false
            do { _ = try ConfigCrypto.decrypt(envelope: tamperedCT, keyBox: enc1.keyBox) }
            catch ConfigCryptoError.invalidPasswordOrTampered { ctTamperRejected = true }
            catch {}
            expect(ctTamperRejected, "ConfigCrypto: rejects 1-byte ciphertext tamper")
        } catch {
            expect(false, "ConfigCrypto round-trip threw unexpectedly: \(error)")
        }

        // 2. End-to-end AppConfig locked/unlocked persistence, zero .corrupt-*.bak on locked load,
        //    hard-blocked save while locked or when storage.encryptionEnabled==true,
        //    future v2 envelope fail-closed lock, WalletGenerator.verifyPersistedOnDisk on encrypted file,
        //    and RememberedUnlockRecord via MockKeychainBackend (including salt-mismatch invalidation).
        guard let gw = WalletGenerator.generate(baseChain: .tron) else {
            expect(false, "WalletGenerator.generate failed in encryption test")
            return
        }
        var vaultW = WalletConfig()
        vaultW.id = "enc-w1"
        vaultW.name = "EncryptedVault"
        vaultW.chain = .tron
        vaultW.mnemonic = gw.mnemonic
        vaultW.privateKey = gw.privateKeyHex
        vaultW.derivationPath = gw.derivationPath
        vaultW.isVault = true

        var sampleCfg = AppConfig()
        sampleCfg.wallets = [vaultW]
        sampleCfg.settings.autoSweepMaster = true
        let plainBytes = try! JSONEncoder().encode(sampleCfg)

        let sealedCfg = try! ConfigCrypto.encryptWithNewPassword(
            plaintext: plainBytes,
            password: "VaultMaster#2026",
            iterations: testIter,
            revision: 1,
            deviceID: "mac-a"
        )
        defer { sealedCfg.keyBox.wipe() }
        try! SecureFile.writeAtomic(sealedCfg.encoded, to: cfgURL)

        // Future format v2 envelope must fail closed with isLocked=true and zero .corrupt-*.bak!
        let v2Dir = tmpDir.appendingPathComponent("v2-test", isDirectory: true)
        let v2URL = v2Dir.appendingPathComponent("config.json")
        try? FileManager.default.createDirectory(at: v2Dir, withIntermediateDirectories: true)
        try? Data("{\"cryptosweepEncrypted\":2,\"kdf\":\"argon2id\"}".utf8).write(to: v2URL)
        setenv("CRYPTOSWEEP_CONFIG", v2URL.path, 1)
        _ = AppConfig.loadOrCreate(createIfMissing: true)
        let v2Files = (try? FileManager.default.contentsOfDirectory(atPath: v2Dir.path)) ?? []
        expect(AppConfig.isLocked && AppConfig.lastLoadError != nil && v2Files == ["config.json"],
               "Future v2 encrypted envelope fails closed with isLocked=true and zero .corrupt-*.bak")
        AppConfig.isLocked = false
        AppConfig.lastLoadError = nil
        setenv("CRYPTOSWEEP_CONFIG", cfgURL.path, 1)

        // Loading while locked must set isLocked=true, zero loadError, zero .corrupt-*.bak, and block save().
        _ = AppConfig.loadOrCreate(createIfMissing: true)
        let filesAfterLockedLoad = (try? FileManager.default.contentsOfDirectory(atPath: localDir.path)) ?? []
        expect(AppConfig.isLocked && AppConfig.lastLoadError == nil && filesAfterLockedLoad == ["config.json"],
               "Encrypted config loads into locked state with zero error and zero .corrupt-*.bak files")

        var lockedSaveBlocked = false
        do { _ = try AppConfig().save() }
        catch ConfigCryptoError.vaultLocked { lockedSaveBlocked = true }
        catch {}
        expect(lockedSaveBlocked && (try? Data(contentsOf: cfgURL)) == sealedCfg.encoded,
               "AppConfig.save() hard-blocks writes while locked and preserves encrypted file bytes")

        // Defense-in-depth: even if AppConfig.isLocked were cleared while session is locked, save() must refuse plaintext overwrite!
        AppConfig.isLocked = false
        var defenseSaveBlocked = false
        do { _ = try AppConfig().save() }
        catch ConfigCryptoError.vaultLocked { defenseSaveBlocked = true }
        catch {}
        expect(defenseSaveBlocked && AppConfig.isLocked && (try? Data(contentsOf: cfgURL)) == sealedCfg.encoded,
               "AppConfig.save() fails closed when on-disk config is encrypted and session is locked")

        // Unlock via password -> verify session path isolation + symlink canonicalization + save() bumps revision + verifyPersistedOnDisk.
        let unlocked = try? AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: cfgURL)
        expect(unlocked != nil && !AppConfig.isLocked && unlocked?.config.wallets.first?.mnemonic == gw.mnemonic,
               "AppConfig.unlockOnDisk decrypts and hydrates full wallet secrets")

        let otherURL = tmpDir.appendingPathComponent("other/config.json")
        expect(ConfigVaultSession.shared.isUnlocked(for: cfgURL) && !ConfigVaultSession.shared.isUnlocked(for: otherURL),
               "ConfigVaultSession isolates unlocked state strictly to its bound configURL")
        let stdKey = ConfigVaultSession.canonicalKey(for: AppConfig.standardHomeConfigURL)
        let legacyKey = ConfigVaultSession.canonicalKey(for: AppConfig.legacyAppSupportDirectory.appendingPathComponent("config.json"))
        expect(stdKey == legacyKey,
               "ConfigVaultSession.canonicalKey unifies standard ~/.config and legacy App Support config paths")

        // isSaltOrIterationsMismatch distinguishes same-salt tampering (false) vs remote password rotation (true).
        let rotatedEnv = try! ConfigCrypto.encryptWithNewPassword(
            plaintext: plainBytes,
            password: "NewRotatedPassword#2026",
            iterations: testIter,
            revision: 3,
            deviceID: "mac-b"
        )
        defer { rotatedEnv.keyBox.wipe() }
        expect(!ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: sealedCfg.envelope)
               && ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: rotatedEnv.envelope),
               "ConfigVaultSession.isSaltOrIterationsMismatch distinguishes same-salt tamper vs password rotation")

        let diskStep = WalletGenerator.verifyPersistedOnDisk(
            walletID: vaultW.id,
            expectedAddress: gw.address,
            testnet: false,
            configURL: cfgURL
        )
        expect(diskStep.passed, "WalletGenerator.verifyPersistedOnDisk succeeds on encrypted config.json")

        var modifiedCfg = unlocked!.config
        modifiedCfg.settings.fiatCurrency = .usd
        _ = try? modifiedCfg.save()
        let savedEncryptedBytes = (try? Data(contentsOf: cfgURL)) ?? Data()
        let savedEnv = try? ConfigCrypto.inspectEnvelope(savedEncryptedBytes)
        expect(savedEnv?.revision == 2
               && AppConfig.verifyEncryptedReadback(expectedWallets: modifiedCfg.wallets, keyBox: sealedCfg.keyBox, salt: sealedCfg.salt, iterations: testIter, at: cfgURL),
               "AppConfig.save() re-encrypts with incremented revision and passes verifyEncryptedReadback")

        // Remembered unlock key in MockKeychainBackend works & rejects salt mismatch after password rotation.
        expect(ConfigCrypto.storeRememberedUnlockKey(keyBox: sealedCfg.keyBox, salt: sealedCfg.salt, iterations: testIter, configURL: cfgURL),
               "storeRememberedUnlockKey persists derived key record to Keychain")
        ConfigVaultSession.shared.lock()
        AppConfig.isLocked = true
        let rec = ConfigCrypto.loadRememberedUnlockRecord(configURL: cfgURL)
        let bioUnlocked = rec.flatMap { try? AppConfig.unlockWithRememberedRecord($0, at: cfgURL) }
        expect(bioUnlocked != nil && bioUnlocked?.config.settings.fiatCurrency == .usd,
               "unlockWithRememberedRecord decrypts cleanly via Keychain record")

        if let rec {
            let staleRec = ConfigCrypto.RememberedUnlockRecord(
                salt: rotatedEnv.envelope.salt,
                iterations: rec.iterations,
                keyBase64: rec.keyBase64
            )
            var mismatchRejected = false
            do { _ = try AppConfig.unlockWithRememberedRecord(staleRec, at: cfgURL) }
            catch ConfigCryptoError.invalidPasswordOrTampered { mismatchRejected = true }
            catch {}
            expect(mismatchRejected, "unlockWithRememberedRecord fails closed when Keychain salt does not match envelope")
        }

        // 3. StorageConfig isolation + CloudSyncService plaintext gate, push, pull, conflict,
        //    first-sync protection, corrupt/v2 remote fail-closed, force backup, and .icloud placeholder.
        var storageA = StorageConfig()
        storageA.deviceID = "mac-a"
        storageA.encryptionEnabled = true
        storageA.iCloudSyncEnabled = true
        storageA.customICloudDirectoryPath = cloudDir.path
        try? storageA.save(for: cfgURL)
        let loadedStorage = StorageConfig.load(for: cfgURL)
        expect(loadedStorage.deviceID == "mac-a" && loadedStorage.iCloudSyncEnabled && loadedStorage.encryptionEnabled,
               "StorageConfig persists cleanly alongside custom CRYPTOSWEEP_CONFIG")

        // Hard plaintext gate: CloudSyncService refuses plaintext bytes!
        let plaintextPush = CloudSyncService.push(localEnvelopeData: plainBytes, storage: storageA)
        let cloudFile = CloudSyncService.syncFileURL(for: storageA)!
        if case .failed = plaintextPush {
            expect(!FileManager.default.fileExists(atPath: cloudFile.path),
                   "CloudSyncService.push refuses plaintext JSON and writes nothing to iCloud directory")
        } else {
            expect(false, "CloudSyncService.push must fail closed on plaintext data")
        }

        // saveConflictBackup must NEVER label plaintext bytes as .enc.json.
        let plainBackupURL = CloudSyncService.saveConflictBackup(plainBytes, in: localDir, label: "local")
        let encBackupURL = CloudSyncService.saveConflictBackup(savedEncryptedBytes, in: localDir, label: "local")
        expect(plainBackupURL?.lastPathComponent.hasSuffix(".bak") == true
               && plainBackupURL?.lastPathComponent.contains(".enc.json") == false
               && encBackupURL?.lastPathComponent.hasSuffix(".enc.json") == true,
               "saveConflictBackup labels plaintext backups .bak and encrypted backups .enc.json")

        // Encrypted push succeeds, duplicate push is .unchanged.
        let push1 = CloudSyncService.push(localEnvelopeData: savedEncryptedBytes, storage: storageA)
        if case .pushed(let rev, let hash, _) = push1 {
            storageA.lastSyncedRevision = rev
            storageA.lastSyncedEnvelopeHash = hash
            expect(rev == 2 && FileManager.default.fileExists(atPath: cloudFile.path),
                   "CloudSyncService.push writes encrypted config.enc.json to iCloud directory")
        } else {
            expect(false, "CloudSyncService.push failed unexpectedly on valid encrypted envelope")
        }
        if case .unchanged = CloudSyncService.push(localEnvelopeData: savedEncryptedBytes, storage: storageA) {
            expect(true, "CloudSyncService.push reports .unchanged when cloud already matches local hash")
        } else {
            expect(false, "Expected .unchanged on identical re-push")
        }

        // Mac B with NO local encrypted file pulls from iCloud -> .pulled(fromDifferentDevice: true).
        var storageB = StorageConfig()
        storageB.deviceID = "mac-b"
        storageB.encryptionEnabled = true
        storageB.iCloudSyncEnabled = true
        storageB.customICloudDirectoryPath = cloudDir.path
        if case .pulled(let env, _, _, let fromOther) = CloudSyncService.pull(localConfigData: nil, storage: storageB) {
            expect(env.revision == 2 && fromOther,
                   "CloudSyncService.pull detects config authored by another Mac (fromDifferentDevice == true)")
        } else {
            expect(false, "Expected .pulled when Mac B has no local encrypted file")
        }

        // First-time sync protection: Mac B ALREADY has its own local rev #1 vault and empty lastSyncedEnvelopeHash
        // while iCloud has Mac A's rev #2 -> MUST return .conflict (never silently wipe Mac B's local wallets!).
        if case .conflict(let info) = CloudSyncService.pull(localConfigData: sealedCfg.encoded, storage: storageB) {
            expect(info.localRevision == 1 && info.remoteRevision == 2,
                   "CloudSyncService.pull surfaces .conflict on first-time sync when local & remote both hold distinct vaults")
        } else {
            expect(false, "Expected .conflict on first-time sync with distinct local & remote vaults")
        }

        // Push conflict detection when another device wrote a lower/equal revision remote file (remoteHash != lastSyncedEnvelopeHash).
        let macBRev2 = try! ConfigCrypto.encrypt(
            plaintext: plainBytes,
            keyBox: sealedCfg.keyBox,
            salt: sealedCfg.salt,
            iterations: testIter,
            revision: 2,
            deviceID: "mac-b"
        )
        try! SecureFile.writeAtomic(macBRev2.encoded, to: cloudFile)
        let macARev3 = try! ConfigCrypto.encrypt(
            plaintext: plainBytes,
            keyBox: sealedCfg.keyBox,
            salt: sealedCfg.salt,
            iterations: testIter,
            revision: 3,
            deviceID: "mac-a"
        )
        if case .conflict(let info) = CloudSyncService.push(localEnvelopeData: macARev3.encoded, storage: storageA) {
            expect(info.localRevision == 3 && info.remoteRevision == 2 && info.remoteDeviceID == "mac-b",
                   "CloudSyncService.push detects same/lower-revision remote change via hash mismatch without silent overwrite")
        } else {
            expect(false, "Expected .conflict when remote changed since lastSyncedEnvelopeHash even with lower revision")
        }

        // Corrupt or future v2 remote file on iCloud must fail closed (NEVER silently overwritten by push!).
        let v2RemoteBytes = Data("{\"cryptosweepEncrypted\":2,\"kdf\":\"argon2id\"}".utf8)
        try! SecureFile.writeAtomic(v2RemoteBytes, to: cloudFile)
        if case .failed = CloudSyncService.push(localEnvelopeData: macARev3.encoded, storage: storageA) {
            expect((try? Data(contentsOf: cloudFile)) == v2RemoteBytes,
                   "CloudSyncService.push fails closed on unrecognized v2/corrupt remote file without overwriting it")
        } else {
            expect(false, "Expected .failed when remote cloud file is v2/corrupt")
        }

        // Restore valid remote rev #3 from Mac B, then verify concurrent rev #3 conflict & forceOverwrite backup.
        let macBRev3 = try! ConfigCrypto.encrypt(
            plaintext: plainBytes,
            keyBox: sealedCfg.keyBox,
            salt: sealedCfg.salt,
            iterations: testIter,
            revision: 3,
            deviceID: "mac-b"
        )
        try! SecureFile.writeAtomic(macBRev3.encoded, to: cloudFile)
        if case .conflict(let info) = CloudSyncService.push(localEnvelopeData: macARev3.encoded, storage: storageA) {
            expect(info.localRevision == 3 && info.remoteRevision == 3 && info.remoteDeviceID == "mac-b",
                   "CloudSyncService.push detects concurrent divergence and refuses silent overwrite")
        } else {
            expect(false, "Expected .conflict on divergent rev #3 push")
        }

        // Force overwrite preserves displaced remote as config.conflict-remote-*.enc.json backup.
        if case .pushed(let rev, _, _) = CloudSyncService.push(localEnvelopeData: macARev3.encoded, storage: storageA, forceOverwrite: true) {
            let cloudFiles = (try? FileManager.default.contentsOfDirectory(atPath: cloudDir.path)) ?? []
            expect(rev == 3 && cloudFiles.contains(where: { $0.hasPrefix("config.conflict-remote-") && $0.hasSuffix(".enc.json") }),
                   "CloudSyncService forceOverwrite backs up displaced remote file before writing")
        } else {
            expect(false, "Expected .pushed on forceOverwrite")
        }

        // Evicted .icloud placeholder prevents push/pull from overwriting undownloaded cloud data!
        try? FileManager.default.removeItem(at: cloudFile)
        let placeholder = CloudSyncService.placeholderURL(for: cloudFile)
        try? Data("placeholder".utf8).write(to: placeholder)
        if case .downloadingPlaceholder = CloudSyncService.push(localEnvelopeData: macARev3.encoded, storage: storageA) {
            expect(!FileManager.default.fileExists(atPath: cloudFile.path),
                   "CloudSyncService refuses to overwrite evicted .icloud placeholder file")
        } else {
            expect(false, "Expected .downloadingPlaceholder when .config.enc.json.icloud exists")
        }
        if case .downloadingPlaceholder = CloudSyncService.pull(localConfigData: macARev3.encoded, storage: storageA) {
            expect(true, "CloudSyncService.pull detects evicted .icloud placeholder")
        } else {
            expect(false, "Expected .downloadingPlaceholder on pull")
        }

        // deleteCloudCopy removes both cloudFile and evicted .icloud placeholder.
        CloudSyncService.deleteCloudCopy(for: storageA)
        expect(!FileManager.default.fileExists(atPath: placeholder.path),
               "CloudSyncService.deleteCloudCopy removes evicted .icloud placeholder cleanly")

        // 4. Round 2 hardening regressions:
        //    - symlink ancestor canonicalFilePath identical before & after file creation
        //    - revision upper bound (Int.max DoS protection) & safe nextRevision
        //    - sanitizeDeviceID multibyte UTF-8 & combining "|" scalar safety
        //    - SecureKeyBox(byteCount: 0) zero-length invariants
        //    - loadRememberedUnlockRecordResult distinguishes Keychain .error from .notFound
        //    - ConfigVaultSession.seal does not mutate revision before commit
        //    - AppConfig.save() unlocked branch fails closed against v2 / salt-rotated on-disk config
        //    - CloudSyncService same-deviceID divergence, expectedRemoteHash TOCTOU, pull branch matrix, unique backup names
        //    - CLI.ensureUnlockedIfNeeded password-file priority, \r\n trimming, empty file fail-closed

        // 4a. Symlink ancestor canonicalFilePath consistency before & after creation.
        let realParent = tmpDir.appendingPathComponent("real-sym-parent", isDirectory: true)
        let linkParent = tmpDir.appendingPathComponent("link-sym-parent", isDirectory: true)
        try? FileManager.default.createDirectory(at: realParent, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: linkParent, withDestinationURL: realParent)
        let preCreateURL = linkParent.appendingPathComponent("nested/config.json")
        let svcBefore = KeychainHelper.service(for: preCreateURL)
        let keyBefore = ConfigVaultSession.canonicalKey(for: preCreateURL)
        try? SecureFile.writeAtomic(Data("{}".utf8), to: preCreateURL)
        let svcAfter = KeychainHelper.service(for: preCreateURL)
        let keyAfter = ConfigVaultSession.canonicalKey(for: preCreateURL)
        expect(svcBefore == svcAfter && keyBefore == keyAfter,
               "R2-H4: canonicalFilePath keeps Keychain service & ConfigVaultSession key identical before/after file creation under symlinks")

        // 4b. Unbounded revision DoS protection & safe nextRevision.
        let hugeRevEnv = EncryptedConfigEnvelope(
            cryptosweepEncrypted: sealedCfg.envelope.cryptosweepEncrypted,
            kdf: sealedCfg.envelope.kdf,
            iterations: sealedCfg.envelope.iterations,
            salt: sealedCfg.envelope.salt,
            cipher: sealedCfg.envelope.cipher,
            nonce: sealedCfg.envelope.nonce,
            tag: sealedCfg.envelope.tag,
            ciphertext: sealedCfg.envelope.ciphertext,
            revision: Int.max,
            deviceID: sealedCfg.envelope.deviceID,
            updatedAt: sealedCfg.envelope.updatedAt
        )
        var hugeRevRejected = false
        do { try ConfigCrypto.validateHeader(hugeRevEnv) }
        catch ConfigCryptoError.invalidEnvelopeEncoding { hugeRevRejected = true }
        catch {}
        expect(hugeRevRejected && EncryptedConfigEnvelope.nextRevision(after: Int.max) == EncryptedConfigEnvelope.maxRevision,
               "R2-H2: validateHeader rejects Int.max revision and nextRevision never overflows")

        // 4c. sanitizeDeviceID multibyte UTF-8 & combining "|" scalar safety.
        let cjkID = String(repeating: "汉", count: 50) // 150 UTF-8 bytes
        let combiningPipeID = "mac|\u{0301}pro"
        let sanCjk = ConfigCrypto.sanitizeDeviceID(cjkID)
        let sanPipe = ConfigCrypto.sanitizeDeviceID(combiningPipeID)
        expect(ConfigCrypto.isValidHeaderField(sanCjk) && sanCjk.utf8.count <= 64
               && ConfigCrypto.isValidHeaderField(sanPipe) && !sanPipe.unicodeScalars.contains("|"),
               "R2-H5: sanitizeDeviceID enforces UTF-8 byte budget and scalar-level '|' stripping matching isValidHeaderField")
        let encWithWeirdID = try? ConfigCrypto.encrypt(
            plaintext: samplePlain,
            keyBox: sealedCfg.keyBox,
            salt: sealedCfg.salt,
            iterations: testIter,
            revision: 1,
            deviceID: cjkID
        )
        expect(encWithWeirdID != nil, "R2-H5: ConfigCrypto.encrypt succeeds and passes validateHeader on multibyte deviceID")

        // 4d. SecureKeyBox(byteCount: 0) exposes 0 bytes and empty base64.
        let emptyBox = SecureKeyBox(byteCount: 0)
        expect(emptyBox.byteCount == 0 && emptyBox.base64EncodedString() == "" && emptyBox.symmetricKey() == nil,
               "R2-L1: SecureKeyBox(byteCount: 0) exposes 0 bytes cleanly")

        // 4e. loadRememberedUnlockRecordResult distinguishes Keychain .error from .notFound.
        mockKC.forcedLoadError = errSecInteractionNotAllowed
        expect(ConfigCrypto.loadRememberedUnlockRecordResult(configURL: cfgURL) == .error(errSecInteractionNotAllowed),
               "R2-M1: loadRememberedUnlockRecordResult preserves OSStatus .error instead of collapsing to .notFound")
        mockKC.forcedLoadError = nil

        // 4f. ConfigVaultSession.seal does not mutate revision until updateRevision is called;
        //     AppConfig.save() unlocked branch fails closed on externally salt-rotated or v2 on-disk config.
        let revBeforeSeal = ConfigVaultSession.shared.revision
        let _ = try? ConfigVaultSession.shared.seal(plaintext: plainBytes, deviceID: "mac-a", nextRevisionOverride: revBeforeSeal + 50)
        expect(ConfigVaultSession.shared.revision == revBeforeSeal,
               "R2-M3: ConfigVaultSession.seal does not advance currentRevision before disk write succeeds")

        let prevCfgBytesBeforeRotate = try! Data(contentsOf: cfgURL)
        try! SecureFile.writeAtomic(rotatedEnv.encoded, to: cfgURL)
        var rotatedSaveBlocked = false
        do { _ = try modifiedCfg.save() }
        catch ConfigCryptoError.vaultLocked { rotatedSaveBlocked = true }
        catch {}
        expect(rotatedSaveBlocked && AppConfig.isLocked && !ConfigVaultSession.shared.isUnlocked(for: cfgURL)
               && (try? Data(contentsOf: cfgURL)) == rotatedEnv.encoded,
               "R2-H1: AppConfig.save() unlocked branch fails closed on externally password-rotated config.json without overwriting it")
        // Restore original config and re-unlock for subsequent tests.
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: cfgURL)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: cfgURL)

        // 4g. WalletGenerator.verifyPersistedOnDisk independently tests BOTH wrong path binding AND
        //     encrypted envelope with useKeychainForSecrets == true (same bound path).
        var badEncCfg = modifiedCfg
        badEncCfg.settings.useKeychainForSecrets = true
        let badEncPlain = try! JSONEncoder().encode(badEncCfg)
        let badEncSealed = try! ConfigCrypto.encrypt(
            plaintext: badEncPlain,
            keyBox: sealedCfg.keyBox,
            salt: sealedCfg.salt,
            iterations: testIter,
            revision: 9,
            deviceID: "mac-a"
        )
        let badEncURL = tmpDir.appendingPathComponent("bad-enc/config.json")
        // Write valid (useKeychainForSecrets == false) encrypted config to an UNBOUND path so wrongPathStep
        // strictly tests configURL session binding (cannot be masked by useKeychainForSecrets == true).
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: badEncURL)
        let wrongPathStep = WalletGenerator.verifyPersistedOnDisk(walletID: vaultW.id, expectedAddress: gw.address, testnet: false, configURL: badEncURL)
        expect(!wrongPathStep.passed && wrongPathStep.detail.contains(ConfigCryptoError.vaultLocked.localizedDescription),
               "R2-M4: verifyPersistedOnDisk strictly rejects encrypted file bound to a different configURL")

        try! SecureFile.writeAtomic(badEncSealed.encoded, to: cfgURL)
        let badKeychainFlagStep = WalletGenerator.verifyPersistedOnDisk(walletID: vaultW.id, expectedAddress: gw.address, testnet: false, configURL: cfgURL)
        expect(!badKeychainFlagStep.passed && badKeychainFlagStep.detail == L("vgen.disk.err_enc_keychain_split"),
               "R3-CLI1: verifyPersistedOnDisk independently rejects encrypted envelope with useKeychainForSecrets == true")
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: cfgURL)

        // 4g-2. Round 3 security regressions:
        //       - leaf file symlink, symlink/.., and dangling directory symlink canonicalFilePath invariance
        //       - constant sentinel canonicalKey for standard/legacy paths
        //       - AppConfig.save() unlocked branch fails closed on syntax-corrupt JSON AND higher-revision same-salt config
        //       - ConfigVaultSession.seal refuses to saturate at maxRevision
        let leafReal = tmpDir.appendingPathComponent("leaf-real.json")
        let leafLink = tmpDir.appendingPathComponent("leaf-link.json")
        try? Data("{\"a\":1}".utf8).write(to: leafReal)
        try? FileManager.default.createSymbolicLink(at: leafLink, withDestinationURL: leafReal)
        let leafSvcBefore = KeychainHelper.service(for: leafLink)
        let leafKeyBefore = ConfigVaultSession.canonicalKey(for: leafLink)
        try? SecureFile.writeAtomic(Data("{\"a\":2}".utf8), to: leafLink)
        expect(KeychainHelper.service(for: leafLink) == leafSvcBefore
               && ConfigVaultSession.canonicalKey(for: leafLink) == leafKeyBefore,
               "R3-H1: leaf symlink config path stays invariant across SecureFile.writeAtomic rename()")

        let dotDotReal = tmpDir.appendingPathComponent("dotdot-real/sub", isDirectory: true)
        let dotDotLink = tmpDir.appendingPathComponent("dotdot-link", isDirectory: true)
        try? FileManager.default.createDirectory(at: dotDotReal, withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: dotDotLink, withDestinationURL: dotDotReal)
        let dotDotCfg = URL(fileURLWithPath: dotDotLink.path + "/../config.json")
        let ddBefore = AppConfig.canonicalFilePath(for: dotDotCfg)
        try? SecureFile.writeAtomic(Data("{}".utf8), to: dotDotCfg)
        let ddAfter = AppConfig.canonicalFilePath(for: dotDotCfg)
        expect(ddBefore == ddAfter && ddBefore.hasSuffix("/dotdot-real/config.json"),
               "R3-M3: canonicalFilePath resolves symlink/.. identically before and after file creation")

        let danglingTarget = tmpDir.appendingPathComponent("dangling-target", isDirectory: true)
        let danglingLink = tmpDir.appendingPathComponent("dangling-link", isDirectory: true)
        try? FileManager.default.createSymbolicLink(at: danglingLink, withDestinationURL: danglingTarget)
        let danglingCfg = danglingLink.appendingPathComponent("config.json")
        let dangBefore = AppConfig.canonicalFilePath(for: danglingCfg)
        try? FileManager.default.createDirectory(at: danglingTarget, withIntermediateDirectories: true)
        try? SecureFile.writeAtomic(Data("{}".utf8), to: danglingCfg)
        let dangAfter = AppConfig.canonicalFilePath(for: danglingCfg)
        expect(dangBefore == dangAfter,
               "R3-M3: canonicalFilePath resolves dangling directory symlink identically before and after target creation")

        expect(ConfigVaultSession.canonicalKey(for: AppConfig.standardHomeConfigURL) == ":standard-production:",
               "R3-H1: ConfigVaultSession.canonicalKey uses constant production sentinel")

        // AppConfig.save() unlocked branch refuses to overwrite truncated/syntax-corrupt JSON AND higher-revision same-salt config!
        let corruptJSON = Data("{\"cryptosweepEncrypted\": 1, \"kdf\":".utf8)
        try! SecureFile.writeAtomic(corruptJSON, to: cfgURL)
        var corruptSaveBlocked = false
        do { _ = try modifiedCfg.save() }
        catch ConfigCryptoError.vaultLocked { corruptSaveBlocked = true }
        catch {}
        expect(corruptSaveBlocked && AppConfig.isLocked && (try? Data(contentsOf: cfgURL)) == corruptJSON,
               "R3-M2: AppConfig.save() unlocked branch fails closed on truncated/syntax-corrupt JSON without overwriting it")
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: cfgURL)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: cfgURL)

        let higherRevEnv = try! ConfigCrypto.encrypt(
            plaintext: plainBytes,
            keyBox: sealedCfg.keyBox,
            salt: sealedCfg.salt,
            iterations: testIter,
            revision: ConfigVaultSession.shared.revision + 5,
            deviceID: "cli-mac"
        )
        try! SecureFile.writeAtomic(higherRevEnv.encoded, to: cfgURL)
        var higherRevBlocked = false
        do { _ = try modifiedCfg.save() }
        catch { higherRevBlocked = true }
        expect(higherRevBlocked && !AppConfig.isLocked && (try? Data(contentsOf: cfgURL)) == higherRevEnv.encoded,
               "R3-M2: AppConfig.save() unlocked branch refuses to clobber higher-revision same-salt config (e.g. CLI write)")
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: cfgURL)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: cfgURL)

        // ConfigVaultSession.seal refuses to saturate at maxRevision.
        let prevSessRev = ConfigVaultSession.shared.revision
        ConfigVaultSession.shared.updateRevision(EncryptedConfigEnvelope.maxRevision)
        var satBlocked = false
        do { _ = try ConfigVaultSession.shared.seal(plaintext: plainBytes, deviceID: "mac-a") }
        catch ConfigCryptoError.encryptionFailed { satBlocked = true }
        catch {}
        expect(satBlocked, "R3-H2: ConfigVaultSession.seal refuses non-monotonic saturation at maxRevision")
        // Re-unlock to reset revision cleanly back to prevSessRev.
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: cfgURL)
        expect(ConfigVaultSession.shared.revision == prevSessRev, "R3-H2: re-unlock restores disk revision cleanly")

        // 4g-3. Round 4 regressions:
        //       - AppConfig.save() fails closed on non-ENOENT EACCES (chmod 000) in BOTH unlocked & plaintext branches
        //       - loadOrCreate on truncated JSON with storage.encryptionEnabled == true boots locked (zero split-brain)
        let eaccesDir = tmpDir.appendingPathComponent("eacces-test", isDirectory: true)
        let eaccesURL = eaccesDir.appendingPathComponent("config.json")
        try! FileManager.default.createDirectory(at: eaccesDir, withIntermediateDirectories: true)
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: eaccesURL)
        setenv("CRYPTOSWEEP_CONFIG", eaccesURL.path, 1)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: eaccesURL)
        _ = chmod(eaccesURL.path, 0o000)
        var eaccesUnlockedBlocked = false
        do { _ = try modifiedCfg.save() }
        catch ConfigCryptoError.vaultLocked { eaccesUnlockedBlocked = true }
        catch {}
        _ = chmod(eaccesURL.path, 0o600)
        expect(eaccesUnlockedBlocked && AppConfig.isLocked && (try? Data(contentsOf: eaccesURL)) == prevCfgBytesBeforeRotate,
               "R4-M2: AppConfig.save() unlocked branch fails closed on EACCES (chmod 000) without rename()-clobbering file")

        // Plaintext branch EACCES fail-closed!
        AppConfig.isLocked = false
        _ = chmod(eaccesURL.path, 0o000)
        var eaccesPlainBlocked = false
        do { _ = try AppConfig().save() }
        catch ConfigCryptoError.vaultLocked { eaccesPlainBlocked = true }
        catch {}
        _ = chmod(eaccesURL.path, 0o600)
        expect(eaccesPlainBlocked && AppConfig.isLocked && (try? Data(contentsOf: eaccesURL)) == prevCfgBytesBeforeRotate,
               "R4-M2: AppConfig.save() plaintext branch fails closed on unreadable EACCES file without overwriting with plaintext")

        // Cold startup on truncated JSON while storage.encryptionEnabled == true must boot into locked state!
        let truncDir = tmpDir.appendingPathComponent("trunc-enc-boot", isDirectory: true)
        let truncURL = truncDir.appendingPathComponent("config.json")
        try! FileManager.default.createDirectory(at: truncDir, withIntermediateDirectories: true)
        var truncStorage = StorageConfig()
        truncStorage.encryptionEnabled = true
        try! truncStorage.save(for: truncURL)
        try! SecureFile.writeAtomic(Data("{\"cryptosweepEncrypted\": 1, \"kdf\":".utf8), to: truncURL)
        setenv("CRYPTOSWEEP_CONFIG", truncURL.path, 1)
        _ = AppConfig.loadOrCreate(createIfMissing: true)
        let truncFiles = Set((try? FileManager.default.contentsOfDirectory(atPath: truncDir.path)) ?? [])
        expect(AppConfig.isLocked && AppConfig.lastLoadError != nil && truncFiles == ["config.json", "storage.json"],
               "R4-S4: loadOrCreate boots locked (zero split-brain, zero .corrupt-*.bak) on truncated JSON when storage.encryptionEnabled == true")

        // Live AppModel.lockVault() test: ensures lockVault -> engine.stop -> syncFromEngine NEVER recurses
        // and cleanly locks AppModel, AppConfig, and ConfigVaultSession while updating lockedEnvelope & lastSavedHash.
        setenv("CRYPTOSWEEP_CONFIG", cfgURL.path, 1)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: cfgURL)
        MainActor.assumeIsolated {
            let liveModel = AppModel(enableConfigWatcher: false, createConfigIfMissing: false)
            liveModel.recentLookupAddresses = ["T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"]
            liveModel.lockVault(reason: "selftest-lock")
            expect(liveModel.isLocked && AppConfig.isLocked && !ConfigVaultSession.shared.isUnlocked(for: cfgURL)
                   && liveModel.recentLookupAddresses.isEmpty && liveModel.lockedEnvelope != nil
                   && AppConfig.lastSavedHash == AppConfig.hashOf(prevCfgBytesBeforeRotate),
                   "R4-C1/S3: AppModel.lockVault() locks cleanly without syncFromEngine() recursion and clears sensitive state")
        }

        // Restore cfgURL unlocked session for remaining tests.
        setenv("CRYPTOSWEEP_CONFIG", cfgURL.path, 1)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: cfgURL)

        // 4h. CloudSyncService same-deviceID divergence, expectedRemoteHash TOCTOU, pull branch matrix, unique backup names.
        let b1 = CloudSyncService.saveConflictBackup(savedEncryptedBytes, in: localDir, label: "dup")
        let b2 = CloudSyncService.saveConflictBackup(savedEncryptedBytes, in: localDir, label: "dup")
        expect(b1 != nil && b2 != nil && b1 != b2,
               "R2-S15: saveConflictBackup creates distinct files when called twice in the same second")

        // .noRemoteFile when cloud file does not exist.
        if case .noRemoteFile = CloudSyncService.pull(localConfigData: savedEncryptedBytes, storage: storageA) {
            expect(true, "R2-Pull: reports .noRemoteFile when cloud config.enc.json is absent")
        } else {
            expect(false, "Expected .noRemoteFile")
        }

        // Write rev #2 to cloud, set baseline to rev #2 -> .upToDate.
        try! SecureFile.writeAtomic(savedEncryptedBytes, to: cloudFile)
        storageA.lastSyncedRevision = 2
        storageA.lastSyncedEnvelopeHash = AppConfig.hashOf(savedEncryptedBytes)
        if case .upToDate = CloudSyncService.pull(localConfigData: savedEncryptedBytes, storage: storageA) {
            expect(true, "R2-Pull: reports .upToDate when local and cloud match")
        } else {
            expect(false, "Expected .upToDate")
        }

        // Same-deviceID divergence on push: another file authored by "mac-a" replaced cloud while local advanced to rev #4 -> MUST conflict!
        let sameDevRev3 = try! ConfigCrypto.encrypt(plaintext: plainBytes, keyBox: sealedCfg.keyBox, salt: sealedCfg.salt, iterations: testIter, revision: 3, deviceID: "mac-a")
        let sameDevRev4 = try! ConfigCrypto.encrypt(plaintext: plainBytes, keyBox: sealedCfg.keyBox, salt: sealedCfg.salt, iterations: testIter, revision: 4, deviceID: "mac-a")
        try! SecureFile.writeAtomic(sameDevRev3.encoded, to: cloudFile)
        if case .conflict = CloudSyncService.push(localEnvelopeData: sameDevRev4.encoded, storage: storageA) {
            expect(true, "R2-S4: push detects diverged cloud file even when remote deviceID matches local deviceID")
        } else {
            expect(false, "Expected .conflict on same-deviceID diverged cloud file")
        }

        // forceOverwrite TOCTOU check: stale expectedRemoteHash must refuse blind overwrite and return .conflict!
        if case .conflict = CloudSyncService.push(localEnvelopeData: sameDevRev4.encoded, storage: storageA, forceOverwrite: true, expectedRemoteHash: "0000000000000000") {
            expect(true, "R2-S6: push(forceOverwrite: true) refuses blind overwrite when expectedRemoteHash no longer matches cloud")
        } else {
            expect(false, "Expected .conflict on stale expectedRemoteHash")
        }

        // Steady-state .pulled (only remote changed from rev #2 -> rev #3).
        if case .pulled(let env, _, _, _) = CloudSyncService.pull(localConfigData: savedEncryptedBytes, storage: storageA) {
            expect(env.revision == 3, "R2-Pull: steady-state remote advance triggers .pulled")
        } else {
            expect(false, "Expected .pulled when only remote advanced")
        }

        // Steady-state .localAhead (only local changed from rev #2 -> rev #3).
        try! SecureFile.writeAtomic(savedEncryptedBytes, to: cloudFile)
        if case .localAhead = CloudSyncService.pull(localConfigData: sameDevRev3.encoded, storage: storageA) {
            expect(true, "R2-Pull: steady-state local advance triggers .localAhead")
        } else {
            expect(false, "Expected .localAhead when only local advanced")
        }

        // Local reverted backup (local rev #1 < synced rev #2, remote still rev #2) -> MUST .conflict (never silently wipe restored backup!).
        if case .conflict = CloudSyncService.pull(localConfigData: sealedCfg.encoded, storage: storageA) {
            expect(true, "R2-S3: pull surfaces .conflict when local was reverted to older backup rev #1")
        } else {
            expect(false, "Expected .conflict on local backup revert")
        }

        // Corrupt / plaintext / v2 local config on pull -> MUST .failed (never silently overwrite!).
        if case .failed = CloudSyncService.pull(localConfigData: plainBytes, storage: storageA) {
            expect(true, "R2-S3: pull fails closed when non-nil local config is plaintext/corrupt/v2")
        } else {
            expect(false, "Expected .failed on non-encrypted local config in pull")
        }

        // 4i. CLI.ensureUnlockedIfNeeded: CRYPTOSWEEP_PASSWORD_FILE takes priority over CRYPTOSWEEP_PASSWORD,
        //     trims \r\n newlines, and empty file fails closed without falling back.
        let prevPassEnv = ProcessInfo.processInfo.environment["CRYPTOSWEEP_PASSWORD"]
        let prevPassFileEnv = ProcessInfo.processInfo.environment["CRYPTOSWEEP_PASSWORD_FILE"]
        defer {
            if let prevPassEnv { setenv("CRYPTOSWEEP_PASSWORD", prevPassEnv, 1) } else { unsetenv("CRYPTOSWEEP_PASSWORD") }
            if let prevPassFileEnv { setenv("CRYPTOSWEEP_PASSWORD_FILE", prevPassFileEnv, 1) } else { unsetenv("CRYPTOSWEEP_PASSWORD_FILE") }
        }
        let passFile = tmpDir.appendingPathComponent("pass-crlf.txt")
        try! SecureFile.writeAtomic(Data("VaultMaster#2026\r\n".utf8), to: passFile)
        ConfigVaultSession.shared.lock()
        AppConfig.isLocked = true
        setenv("CRYPTOSWEEP_PASSWORD_FILE", passFile.path, 1)
        setenv("CRYPTOSWEEP_PASSWORD", "WrongFallbackPassword", 1)
        expect(CLI.ensureUnlockedIfNeeded() && !AppConfig.isLocked,
               "R2-CLI: ensureUnlockedIfNeeded prioritizes 0600 CRYPTOSWEEP_PASSWORD_FILE and strips CRLF")

        let emptyPassFile = tmpDir.appendingPathComponent("pass-empty.txt")
        try! SecureFile.writeAtomic(Data("\r\n".utf8), to: emptyPassFile)
        ConfigVaultSession.shared.lock()
        AppConfig.isLocked = true
        setenv("CRYPTOSWEEP_PASSWORD_FILE", emptyPassFile.path, 1)
        setenv("CRYPTOSWEEP_PASSWORD", "VaultMaster#2026", 1)
        expect(!CLI.ensureUnlockedIfNeeded() && AppConfig.isLocked,
               "R2-CLI: empty CRYPTOSWEEP_PASSWORD_FILE fails closed without falling through to CRYPTOSWEEP_PASSWORD")

        // Holistic R1 regression tests
        // 1) Password file with group/world permissions (0644) or symlink MUST be rejected.
        let worldReadablePass = tmpDir.appendingPathComponent("pass-0644.txt")
        try! Data("VaultMaster#2026\n".utf8).write(to: worldReadablePass)
        _ = chmod(worldReadablePass.path, 0o644)
        ConfigVaultSession.shared.lock()
        AppConfig.isLocked = true
        setenv("CRYPTOSWEEP_PASSWORD_FILE", worldReadablePass.path, 1)
        unsetenv("CRYPTOSWEEP_PASSWORD")
        expect(!CLI.ensureUnlockedIfNeeded() && AppConfig.isLocked,
               "Holistic R1: 0644 CRYPTOSWEEP_PASSWORD_FILE is rejected")

        let passSymlink = tmpDir.appendingPathComponent("pass-link.txt")
        try? FileManager.default.removeItem(at: passSymlink)
        try! FileManager.default.createSymbolicLink(at: passSymlink, withDestinationURL: passFile)
        ConfigVaultSession.shared.lock()
        AppConfig.isLocked = true
        setenv("CRYPTOSWEEP_PASSWORD_FILE", passSymlink.path, 1)
        expect(!CLI.ensureUnlockedIfNeeded() && AppConfig.isLocked,
               "Holistic R1: symlink CRYPTOSWEEP_PASSWORD_FILE is rejected (O_NOFOLLOW)")

        // 2) Hex.decode rejects Unicode combining grapheme clusters without crashing (no Character.asciiValue!).
        expect(Hex.decode("0\u{20e3}1") == nil, "Holistic R1: Hex.decode rejects combining keycap grapheme safely")
        expect(Hex.decode("a\u{200d}b") == nil, "Holistic R1: Hex.decode rejects ZWJ grapheme safely")
        expect(Hex.decode("00\u{fe0f}") == nil, "Holistic R1: Hex.decode rejects variation selector safely")
        expect(Hex.decode("0xdeadBEEF") == [0xde, 0xad, 0xbe, 0xef], "Holistic R1: Hex.decode accepts valid ASCII hex")

        // 3) Secp256k1.sign reduces hash32 >= n per RFC 6979 bits2octets and produces verifiable low-S signature.
        let highDigest = [UInt8](repeating: 0xFF, count: 32)
        let privKeyTest = U256(42)
        let halfN = Secp256k1.n.shiftedRight(1)
        if let sigHigh = Secp256k1.sign(hash32: highDigest, priv: privKeyTest),
           let pubTest = Secp256k1.publicKey(fromPrivate: privKeyTest) {
            expect(sigHigh.s <= halfN, "Holistic R1: Secp256k1 high-digest signature is low-S")
            expect(Secp256k1.verify(hash32: highDigest, r: sigHigh.r, s: sigHigh.s, pub: pubTest),
                   "Holistic R1: Secp256k1 high-digest signature verifies")
        } else {
            expect(false, "Holistic R1: Secp256k1.sign should succeed on digest >= n")
        }

        // 4) U256.fromDisplay rejects strictly sub-atomic positive values (including 0.6 atomic unit).
        expect(U256.fromDisplay(0.0000006, decimals: 6) == nil,
               "Holistic R1: U256.fromDisplay rejects 0.6 atomic unit instead of rounding up to 1")
        expect(U256.fromDisplay(0.000001, decimals: 6) == U256(1),
               "Holistic R1: U256.fromDisplay preserves exact 1 atomic unit")

        // 5) BTC P2SH-P2WPKH output vsize = 32 vB, varint extra bytes, and <= 90_000 vB UTXO cap.
        expect(TxService.btcVsizeConstants(for: .p2shP2wpkh, compressed: true).output == 32,
               "Holistic R1: P2SH-P2WPKH output vsize is 32 vB")
        expect(TxService.btcVarintExtraBytes(inputCount: 252) == 0 && TxService.btcVarintExtraBytes(inputCount: 253) == 2,
               "Holistic R1: BTC input count varint extra bytes accurate at 252/253 boundary")
        var hugeUtxos: [BTCUTXO] = []
        hugeUtxos.reserveCapacity(2000)
        for i in 0..<2000 {
            let txid = [UInt8](repeating: UInt8(i & 0xFF), count: 32)
            hugeUtxos.append(BTCUTXO(txidRaw: txid, vout: UInt32(i), valueSats: UInt64(10_000 + i), height: 800_000))
        }
        let capped = TxService.selectStandardBTCUTXOs(
            usable: hugeUtxos, inputVsize: 68, targetOutputVsize: 31, changeOutputVsize: 31, overhead: 11
        )
        expect(capped.truncatedCount > 0 && capped.selected.count * 68 + 77 <= TxService.maxStandardBTCVsize,
               "Holistic R1: selectStandardBTCUTXOs caps huge UTXO sets below 90,000 vB")
        expect(capped.selected.first?.valueSats == 11_999,
               "Holistic R1: selectStandardBTCUTXOs prioritizes largest UTXOs first")

        // 6) BTC .excess dust floor + U256 nativeGasReserve < threshold validation.
        var btcLowExcess = WalletConfig()
        btcLowExcess.chain = .btc
        btcLowExcess.privateKey = "0000000000000000000000000000000000000000000000000000000000000001"
        btcLowExcess.targetAddress = "bc1qw508d6qejxtdg4y5r3zarvary0c5xw7kv8f3t4"
        btcLowExcess.sweepEnabled = true
        btcLowExcess.sweepMode = .excess
        btcLowExcess.threshold = 0.00000500 // 500 sat < 546 sat dust
        expect(WalletResolver.validate(btcLowExcess, testnet: false) != nil,
               "Holistic R1: WalletResolver rejects BTC .excess threshold < 546 sat")
        var tronCloseReserve = WalletConfig()
        tronCloseReserve.chain = .tron
        tronCloseReserve.privateKey = "0000000000000000000000000000000000000000000000000000000000000001"
        tronCloseReserve.targetAddress = "T9yD14Nj9j7xAB4dbGeiX9h8unkKHxuWwb"
        tronCloseReserve.sweepEnabled = true
        tronCloseReserve.threshold = 1.0
        tronCloseReserve.nativeGasReserve = 0.9999999 // rounds to 1_000_000 sun == thresholdRaw
        expect(WalletResolver.validate(tronCloseReserve, testnet: false) != nil,
               "Holistic R1: WalletResolver rejects TRON reserve that rounds to >= threshold in atomic sun")

        // 7) TRON constant-contract parsers accept string enum "code": "SUCCESS".
        let trc20SuccessJSON = Data("{\"result\":{\"result\":true,\"code\":\"SUCCESS\"},\"constant_result\":[\"00000000000000000000000000000000000000000000000000000000000f4240\"]}".utf8)
        expect((try? TronApi.parseTRC20BalanceResponse(data: trc20SuccessJSON)) == U256(1_000_000),
               "Holistic R1: parseTRC20BalanceResponse accepts string enum code=SUCCESS")
        let simSuccessJSON = Data("{\"result\":{\"result\":true,\"code\":\"SUCCESS\"},\"energy_used\":65000,\"constant_result\":[\"0000000000000000000000000000000000000000000000000000000000000001\"]}".utf8)
        let usdtContract21 = TRONAddress.parse(TokenConfig.tronUsdt.contract) ?? []
        expect((try? TronApi.parseTRC20EnergySimulation(data: simSuccessJSON, contract21: usdtContract21)) == 65_000,
               "Holistic R1: parseTRC20EnergySimulation accepts string enum code=SUCCESS")

        // 8) CloudSyncService.validateCustomDirectoryPath rejects unsafe paths (including parent/child/equal of local config dir).
        expect(CloudSyncService.validateCustomDirectoryPath("relative/dir").error != nil,
               "Holistic R1: custom sync dir rejects relative path")
        expect(CloudSyncService.validateCustomDirectoryPath("/tmp/../tmp").error != nil,
               "Holistic R1: custom sync dir rejects path traversal")
        expect(CloudSyncService.validateCustomDirectoryPath("/System").error != nil,
               "Holistic R1: custom sync dir rejects /System")
        expect(CloudSyncService.validateCustomDirectoryPath(localDir.path).error != nil,
               "Holistic R1: custom sync dir rejects active local config dir")
        expect(CloudSyncService.validateCustomDirectoryPath(tmpDir.path).error != nil,
               "Holistic R1: custom sync dir rejects parent of active local config dir")
        let goodSyncDir = tmpDir.appendingPathComponent("custom-sync-dir")
        try! FileManager.default.createDirectory(at: goodSyncDir, withIntermediateDirectories: true)
        expect(CloudSyncService.validateCustomDirectoryPath(goodSyncDir.path).error == nil,
               "Holistic R1: custom sync dir accepts safe isolated directory")

        // 9) AppConfig.hashOf uses full 64-hex SHA-256 and hashMatches preserves legacy 16-hex compatibility.
        let fullHash = AppConfig.hashOf(Data("hello-cryptosweep".utf8))
        expect(fullHash.count == 64, "Holistic R1: AppConfig.hashOf returns full 64-hex SHA-256")
        expect(AppConfig.hashMatches(fullHash, String(fullHash.prefix(16))),
               "Holistic R1: AppConfig.hashMatches supports legacy 16-hex prefix")
        expect(!AppConfig.hashMatches(fullHash, String(repeating: "0", count: 64)),
               "Holistic R1: AppConfig.hashMatches rejects mismatched hashes")

        // 10) Corrupt storage.json returns .failed from loadStrict and does NOT force plaintext config locked.
        let plainCheckDir = tmpDir.appendingPathComponent("plain-corrupt-storage")
        try! FileManager.default.createDirectory(at: plainCheckDir, withIntermediateDirectories: true)
        let plainCfgURL = plainCheckDir.appendingPathComponent("config.json")
        let plainStorageURL = plainCheckDir.appendingPathComponent("storage.json")
        try! JSONEncoder().encode(AppConfig()).write(to: plainCfgURL)
        try! Data("{corrupt-storage".utf8).write(to: plainStorageURL)
        if case .failed = StorageConfig.loadStrict(for: plainCfgURL) {
            expect(true, "Holistic R1: StorageConfig.loadStrict surfaces .failed on corrupt storage.json")
        } else {
            expect(false, "Expected .failed for corrupt storage.json")
        }
        setenv("CRYPTOSWEEP_CONFIG", plainCfgURL.path, 1)
        ConfigVaultSession.shared.lock()
        let loadedPlain = AppConfig.loadOrCreate()
        expect(!AppConfig.isLocked && AppConfig.lastStorageError != nil && loadedPlain.wallets.isEmpty,
               "Holistic R1: verified plaintext config stays unlocked when storage.json is corrupt while recording lastStorageError")

        // Holistic R2 regression tests
        // 1) validateCustomDirectoryPath blocks trailing '/', '/.', intermediate symlinks, APFS case on non-existent subdirs, and /tmp vs /private/tmp.
        let syncLink = tmpDir.appendingPathComponent("sync-link-to-local")
        try? FileManager.default.removeItem(at: syncLink)
        try! FileManager.default.createSymbolicLink(at: syncLink, withDestinationURL: localDir)
        expect(CloudSyncService.validateCustomDirectoryPath(syncLink.path + "/", localConfigURL: cfgURL).error != nil,
               "Holistic R2: custom sync dir rejects symlink with trailing slash")
        expect(CloudSyncService.validateCustomDirectoryPath(syncLink.path + "/.", localConfigURL: cfgURL).error != nil,
               "Holistic R2: custom sync dir rejects symlink with trailing /.")
        expect(CloudSyncService.validateCustomDirectoryPath(syncLink.path + "/sub", localConfigURL: cfgURL).error != nil,
               "Holistic R2: custom sync dir rejects intermediate user symlink")
        expect(CloudSyncService.validateCustomDirectoryPath("/SYSTEM/nonexistent-subdir/child", localConfigURL: cfgURL).error != nil,
               "Holistic R2: custom sync dir normalizes APFS case on longest existing prefix (/SYSTEM)")
        expect(CloudSyncService.validateCustomDirectoryPath("/private/tmp", localConfigURL: URL(fileURLWithPath: "/tmp/config.json")).error != nil,
               "Holistic R2: custom sync dir resolves leaf symlinks on localDir (/tmp vs /private/tmp)")

        // 2) AppConfig.readExistingData throws ELOOP on dangling symlinks (never returns nil) and save() preserves dangling symlinks.
        let danglingLeafCfg = tmpDir.appendingPathComponent("dangling-config.json")
        try? FileManager.default.removeItem(at: danglingLeafCfg)
        try! FileManager.default.createSymbolicLink(
            atPath: danglingLeafCfg.path,
            withDestinationPath: tmpDir.appendingPathComponent("nonexistent-volume/config.json").path
        )
        var danglingThrew = false
        do { _ = try AppConfig.readExistingData(at: danglingLeafCfg) } catch { danglingThrew = true }
        expect(danglingThrew, "Holistic R2: readExistingData throws on dangling symlink instead of returning nil")
        setenv("CRYPTOSWEEP_CONFIG", danglingLeafCfg.path, 1)
        ConfigVaultSession.shared.lock()
        AppConfig.isLocked = false
        AppConfig.lastStorageError = nil
        var danglingSaveFailed = false
        do { _ = try AppConfig().save() } catch { danglingSaveFailed = true }
        var dSt = stat()
        expect(danglingSaveFailed && lstat(danglingLeafCfg.path, &dSt) == 0 && (dSt.st_mode & S_IFMT) == S_IFLNK,
               "Holistic R2: AppConfig.save() fails closed and preserves dangling symlink")

        // 3) SecureFile.writeAtomic rejects relative '.' / '..' path segments.
        var dotSegRejected = false
        do {
            try SecureFile.writeAtomic(Data("x".utf8), to: URL(fileURLWithPath: tmpDir.path + "/./dot-test.json"))
        } catch {
            dotSegRejected = true
        }
        expect(dotSegRejected, "Holistic R2: SecureFile.writeAtomic rejects '.' path segments")

        // 4) Whitespace-only CRYPTOSWEEP_CONFIG does not break allowsLegacyFallback.
        setenv("CRYPTOSWEEP_CONFIG", "   \t\n ", 1)
        expect(AppConfig.configURL.lastPathComponent == "config.json" && AppConfig.isStandardConfigLocation == (ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"] == nil),
               "Holistic R2: whitespace-only CRYPTOSWEEP_CONFIG does not disable standard config location")

        // 5) EventLog.readBoundedLogData aligns mid-file UTF-8 Chinese tail cleanly (> 1 MB).
        let bigLogURL = tmpDir.appendingPathComponent("big-utf8-events.log")
        let sampleLine = "[2026-12-29 22:00:00] [info] 监测引擎运行正常，中文多字节字符边界测试事件\n"
        var bigLogData = Data()
        bigLogData.reserveCapacity(1_200_000)
        let sampleBytes = Data(sampleLine.utf8)
        while bigLogData.count < 1_150_000 {
            bigLogData.append(sampleBytes)
        }
        try! SecureFile.writeAtomic(bigLogData, to: bigLogURL)
        let bigLog = EventLog(url: bigLogURL)
        let loadedEvents = bigLog.snapshot()
        expect(!loadedEvents.isEmpty && loadedEvents.first?.message.contains("中文多字节字符边界测试事件") == true,
               "Holistic R2: EventLog > 1 MB Chinese UTF-8 log loads tail cleanly without UTF-8 boundary truncation")

        // Holistic R3 regression tests
        // 1) validateCustomDirectoryPath rejects /etc, /private/etc, /tmp, /private/tmp, /var, /var/tmp, and APFS case-colliding non-existent dirs.
        expect(CloudSyncService.validateCustomDirectoryPath("/etc", localConfigURL: cfgURL).error != nil,
               "Holistic R3: custom sync dir rejects /etc")
        expect(CloudSyncService.validateCustomDirectoryPath("/etc/ssh", localConfigURL: cfgURL).error != nil,
               "Holistic R3: custom sync dir rejects /etc/ssh")
        expect(CloudSyncService.validateCustomDirectoryPath("/private/etc", localConfigURL: cfgURL).error != nil,
               "Holistic R3: custom sync dir rejects /private/etc")
        expect(CloudSyncService.validateCustomDirectoryPath("/tmp", localConfigURL: cfgURL).error != nil,
               "Holistic R3: custom sync dir rejects shared /tmp root")
        expect(CloudSyncService.validateCustomDirectoryPath("/private/tmp", localConfigURL: cfgURL).error != nil,
               "Holistic R3: custom sync dir rejects shared /private/tmp root")
        expect(CloudSyncService.validateCustomDirectoryPath("/var", localConfigURL: cfgURL).error != nil,
               "Holistic R3: custom sync dir rejects /var")
        expect(CloudSyncService.validateCustomDirectoryPath("/var/tmp", localConfigURL: cfgURL).error != nil,
               "Holistic R3: custom sync dir rejects /var/tmp")
        let nonexistentLowerCfg = tmpDir.appendingPathComponent("not-created-dir/config.json")
        expect(CloudSyncService.validateCustomDirectoryPath(tmpDir.appendingPathComponent("NOT-CREATED-DIR").path, localConfigURL: nonexistentLowerCfg).error != nil,
               "Holistic R3: custom sync dir rejects case-colliding non-existent local config dir")
        expect(CloudSyncService.validateCustomDirectoryPath("/tmp/cryptosweep-isolated-sync-dir-test", localConfigURL: cfgURL).error == nil,
               "Holistic R3: custom sync dir still allows isolated subdirectory under /tmp")

        // 2) ENOTDIR ancestor path fails closed in loadOrCreate(createIfMissing: false).
        setenv("CRYPTOSWEEP_CONFIG", "/dev/null/config.json", 1)
        _ = AppConfig.loadOrCreate(createIfMissing: false)
        expect(AppConfig.lastLoadError != nil,
               "Holistic R3: ENOTDIR config path sets lastLoadError instead of silently returning empty config")

        // 3) pathExistsOrInaccessible distinguishes dangling symlinks from genuine ENOENT.
        expect(AppConfig.pathExistsOrInaccessible(danglingLeafCfg.path),
               "Holistic R3: pathExistsOrInaccessible returns true for dangling symlink")
        expect(!AppConfig.pathExistsOrInaccessible(tmpDir.appendingPathComponent("genuinely-absent.json").path),
               "Holistic R3: pathExistsOrInaccessible returns false for genuine ENOENT")

        // Holistic R4 regression tests
        // 1) Unlocked encrypted AppConfig.save() fails closed on corrupt storage.json (never fabricates a phantom deviceID).
        let r4EncDir = tmpDir.appendingPathComponent("r4-corrupt-storage-enc", isDirectory: true)
        try! FileManager.default.createDirectory(at: r4EncDir, withIntermediateDirectories: true)
        let r4EncCfg = r4EncDir.appendingPathComponent("config.json")
        let r4EncStorage = r4EncDir.appendingPathComponent("storage.json")
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: r4EncCfg)
        setenv("CRYPTOSWEEP_CONFIG", r4EncCfg.path, 1)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: r4EncCfg)
        try! Data("{corrupt-enc-storage".utf8).write(to: r4EncStorage)
        var r4EncBlocked = false
        do { _ = try AppConfig().save() } catch { r4EncBlocked = true }
        expect(r4EncBlocked && AppConfig.lastStorageError != nil && (try? Data(contentsOf: r4EncCfg)) == prevCfgBytesBeforeRotate,
               "Holistic R4: unlocked AppConfig.save() fails closed on corrupt storage.json without sealing phantom deviceID")
        try? FileManager.default.removeItem(at: r4EncStorage)
        let r4SavedOk = (try? AppConfig().save()) != nil
        expect(r4SavedOk && AppConfig.lastStorageError == nil && AppConfig.lastLoadError == nil,
               "Holistic R4: repairing/removing corrupt storage.json unblocks unlocked AppConfig.save() and clears stale errors")
        ConfigVaultSession.shared.lock()

        // 2) Plaintext config.json + storage.json(encryptionEnabled: true) in read-only AppModel(createConfigIfMissing: false) fails closed.
        let r4MismatchDir = tmpDir.appendingPathComponent("r4-mismatch-readonly", isDirectory: true)
        try! FileManager.default.createDirectory(at: r4MismatchDir, withIntermediateDirectories: true)
        let r4MismatchCfg = r4MismatchDir.appendingPathComponent("config.json")
        try! SecureFile.writeAtomic(try! JSONEncoder().encode(AppConfig()), to: r4MismatchCfg)
        var r4MismatchStorage = StorageConfig()
        r4MismatchStorage.encryptionEnabled = true
        try! r4MismatchStorage.save(for: r4MismatchCfg)
        setenv("CRYPTOSWEEP_CONFIG", r4MismatchCfg.path, 1)
        MainActor.assumeIsolated {
            let roModel = AppModel(enableConfigWatcher: false, createConfigIfMissing: false)
            expect(roModel.configLoadError != nil && AppConfig.lastStorageError != nil,
                   "Holistic R4: read-only AppModel fails closed on plaintext config + encrypted storage.json mismatch")
        }

        // Holistic R5 regression tests
        // 1) StorageConfig.existsOnDisk returns true for a dangling storage.json symlink.
        let r5Dir = tmpDir.appendingPathComponent("r5-dangling-storage", isDirectory: true)
        try! FileManager.default.createDirectory(at: r5Dir, withIntermediateDirectories: true)
        let r5Cfg = r5Dir.appendingPathComponent("config.json")
        let r5StorageLink = r5Dir.appendingPathComponent("storage.json")
        try! FileManager.default.createSymbolicLink(
            atPath: r5StorageLink.path,
            withDestinationPath: r5Dir.appendingPathComponent("missing-vol/storage.json").path
        )
        expect(StorageConfig.existsOnDisk(for: r5Cfg),
               "Holistic R5: StorageConfig.existsOnDisk returns true for dangling storage.json symlink")

        // 2) Dangling config.json symlink alongside storage.json(encryptionEnabled: true) boots locked (no split-brain).
        let r5DanglingEncDir = tmpDir.appendingPathComponent("r5-dangling-enc", isDirectory: true)
        try! FileManager.default.createDirectory(at: r5DanglingEncDir, withIntermediateDirectories: true)
        let r5DanglingCfg = r5DanglingEncDir.appendingPathComponent("config.json")
        try! FileManager.default.createSymbolicLink(
            atPath: r5DanglingCfg.path,
            withDestinationPath: r5DanglingEncDir.appendingPathComponent("unmounted/config.json").path
        )
        var r5EncStorage = StorageConfig()
        r5EncStorage.encryptionEnabled = true
        try! r5EncStorage.save(for: r5DanglingCfg)
        setenv("CRYPTOSWEEP_CONFIG", r5DanglingCfg.path, 1)
        ConfigVaultSession.shared.lock()
        _ = AppConfig.loadOrCreate(createIfMissing: false)
        expect(AppConfig.isLocked && AppConfig.lastLoadError != nil,
               "Holistic R5: dangling config.json symlink with encrypted storage.json fails closed locked")

        // Holistic R7 regression tests
        // 1) Read-only loadOrCreate(createIfMissing: false) fails closed when config.json is absent alongside encrypted storage.json.
        let r7AbsentDir = tmpDir.appendingPathComponent("r7-absent-enc-storage", isDirectory: true)
        try! FileManager.default.createDirectory(at: r7AbsentDir, withIntermediateDirectories: true)
        let r7AbsentCfg = r7AbsentDir.appendingPathComponent("config.json")
        var r7EncStorage = StorageConfig()
        r7EncStorage.encryptionEnabled = true
        try! r7EncStorage.save(for: r7AbsentCfg)
        setenv("CRYPTOSWEEP_CONFIG", r7AbsentCfg.path, 1)
        ConfigVaultSession.shared.lock()
        _ = AppConfig.loadOrCreate(createIfMissing: false)
        expect(AppConfig.lastStorageError != nil && AppConfig.lastLoadError != nil,
               "Holistic R7: read-only loadOrCreate fails closed when config.json is missing alongside encrypted storage.json")

        // 2) loadOrCreate on plaintext config locks any stale ConfigVaultSession bound to that URL.
        let r7PlainDir = tmpDir.appendingPathComponent("r7-stale-session-plain", isDirectory: true)
        try! FileManager.default.createDirectory(at: r7PlainDir, withIntermediateDirectories: true)
        let r7PlainCfg = r7PlainDir.appendingPathComponent("config.json")
        try! SecureFile.writeAtomic(prevCfgBytesBeforeRotate, to: r7PlainCfg)
        setenv("CRYPTOSWEEP_CONFIG", r7PlainCfg.path, 1)
        _ = try! AppConfig.unlockOnDisk(password: "VaultMaster#2026", at: r7PlainCfg)
        try! SecureFile.writeAtomic(try! JSONEncoder().encode(AppConfig()), to: r7PlainCfg)
        _ = AppConfig.loadOrCreate(createIfMissing: false)
        expect(!ConfigVaultSession.shared.isUnlocked(for: r7PlainCfg),
               "Holistic R7: loadOrCreate on plaintext config locks stale ConfigVaultSession bound to that URL")
    }

    // MARK: - v1.3.0 Localization (14 mainstream standalone locale packs)

    private static func testLocalization() {
        let mgr = LocalizationManager.shared
        let prevSelected = mgr.selectedLanguageCode
        defer { mgr.setLanguage(prevSelected, persistToDefaults: false) }

        let packs = mgr.allPacks
        let expectedCodes = [
            "zh-Hans", "zh-Hant", "en", "ja", "ko", "es",
            "fr", "de", "pt-BR", "ru", "it", "vi", "tr", "id"
        ]
        expect(packs.count >= expectedCodes.count, "i18n: at least \(expectedCodes.count) standalone locale JSON packs loaded")
        for code in expectedCodes {
            expect(packs[code] != nil, "i18n: standalone locale pack '\(code)' loaded")
        }
        expect(Array(mgr.availableLocales.prefix(expectedCodes.count).map(\.code)) == expectedCodes,
               "i18n: canonical display order matches all 14 mainstream languages")

        if let zhPack = packs["zh-Hans"] {
            let baseKeys = Set(zhPack.strings.keys)
            expect(baseKeys.count >= 1330, "i18n: zh-Hans contains comprehensive UI & service keyset (1339+ keys)")
            func extractPlaceholders(_ s: String) -> Set<String> {
                var out: Set<String> = []
                var idx = s.startIndex
                while idx < s.endIndex {
                    if s[idx] == "{" {
                        let after = s.index(after: idx)
                        if let close = s[after...].firstIndex(of: "}") {
                            let tok = s[after..<close]
                            if !tok.isEmpty && tok.allSatisfy({ $0.isASCII && $0.isNumber }) {
                                out.insert(String(tok))
                                idx = s.index(after: close)
                                continue
                            }
                        }
                    }
                    idx = s.index(after: idx)
                }
                return out
            }
            for code in packs.keys.sorted() {
                guard let pack = packs[code] else { continue }
                let keys = Set(pack.strings.keys)
                expect(keys == baseKeys, "i18n: '\(code)' has 100% key parity with zh-Hans")
                let anyEmpty = pack.strings.values.contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                expect(!anyEmpty, "i18n: '\(code)' has zero empty translations")
                var placeholderMismatch = false
                for (k, baseVal) in zhPack.strings {
                    if let otherVal = pack.strings[k], extractPlaceholders(baseVal) != extractPlaceholders(otherVal) {
                        placeholderMismatch = true
                        break
                    }
                }
                expect(!placeholderMismatch, "i18n: '\(code)' placeholder indices match zh-Hans")
            }
        }

        // Canonical language normalization (case-insensitive & fallback on deleted/invalid codes)
        expect(mgr.canonicalLanguageChoice("zh-hans") == "zh-Hans", "i18n: canonicalLanguageChoice normalizes zh-hans -> zh-Hans")
        expect(mgr.canonicalLanguageChoice("zh-hant") == "zh-Hant", "i18n: canonicalLanguageChoice normalizes zh-hant -> zh-Hant")
        expect(mgr.canonicalLanguageChoice("pt-br") == "pt-BR", "i18n: canonicalLanguageChoice normalizes pt-br -> pt-BR")
        expect(mgr.canonicalLanguageChoice("EN") == "en", "i18n: canonicalLanguageChoice normalizes EN -> en")
        expect(mgr.canonicalLanguageChoice("  SYSTEM  ") == "system", "i18n: canonicalLanguageChoice normalizes SYSTEM -> system")
        expect(mgr.canonicalLanguageChoice("deleted-lang") == "system", "i18n: canonicalLanguageChoice falls back to system for unknown codes")

        // Single-pass safe formatting (never re-expands substituted `{1}` and never crashes on C printf tokens)
        let safeFmt = LocalizationManager.format("A={0}, B={1}, OOB={9}", args: ["{1}%@%s", "real"])
        expect(safeFmt == "A={1}%@%s, B=real, OOB={9}",
               "i18n: single-pass format does not re-expand argument placeholders or crash on format tokens")

        // System language resolution across macOS preferredLanguages variants + dynamic custom packs
        let avail = Set(expectedCodes)
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["zh-Hans-CN"], availableCodes: avail) == "zh-Hans",
               "i18n: zh-Hans-CN resolves to zh-Hans")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["zh-Hant-TW"], availableCodes: avail) == "zh-Hant",
               "i18n: zh-Hant-TW resolves to zh-Hant")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["zh-HK"], availableCodes: avail) == "zh-Hant",
               "i18n: zh-HK resolves to zh-Hant")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["ja-JP"], availableCodes: avail) == "ja",
               "i18n: ja-JP resolves to ja")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["ko-KR"], availableCodes: avail) == "ko",
               "i18n: ko-KR resolves to ko")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["es-MX"], availableCodes: avail) == "es",
               "i18n: es-MX resolves to es")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["fr-FR"], availableCodes: avail) == "fr",
               "i18n: fr-FR resolves to fr")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["de-DE"], availableCodes: avail) == "de",
               "i18n: de-DE resolves to de")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["pt-BR"], availableCodes: avail) == "pt-BR",
               "i18n: pt-BR resolves to pt-BR")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["pt-PT"], availableCodes: avail) == "pt-BR",
               "i18n: pt-PT falls back cleanly to pt-BR")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["ru-RU"], availableCodes: avail) == "ru",
               "i18n: ru-RU resolves to ru")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["it-IT"], availableCodes: avail) == "it",
               "i18n: it-IT resolves to it")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["vi-VN"], availableCodes: avail) == "vi",
               "i18n: vi-VN resolves to vi")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["tr-TR"], availableCodes: avail) == "tr",
               "i18n: tr-TR resolves to tr")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["id-ID"], availableCodes: avail) == "id",
               "i18n: id-ID resolves to id")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["en-US"], availableCodes: avail) == "en",
               "i18n: en-US resolves to en")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["sv-SE"], availableCodes: avail) == "en",
               "i18n: unknown system language falls back to en")
        expect(LocalizationManager.resolveSystemLanguage(preferredLanguages: ["pl-PL"], availableCodes: avail.union(["pl"])) == "pl",
               "i18n: newly added standalone locale pack 'pl' is automatically matched")

        // Runtime switching across all 14 languages without touching UserDefaults
        for code in expectedCodes {
            mgr.setLanguage(code, persistToDefaults: false)
            expect(mgr.activeLanguageCode == code && !L("settings.title").isEmpty,
                   "i18n: runtime switch to '\(code)' activates pack and resolves strings")
        }
        mgr.setLanguage("en", persistToDefaults: false)
        let badEnv = EncryptedConfigEnvelope(
            cryptosweepEncrypted: 99, kdf: "pbkdf2-hmac-sha512", iterations: 600_000,
            salt: "", cipher: "aes-256-gcm", nonce: "", tag: "", ciphertext: "",
            revision: 1, deviceID: "dev", updatedAt: "2026-01-01T00:00:00Z"
        )
        var localizedHeaderErr = ""
        do { try ConfigCrypto.validateHeader(badEnv) } catch { localizedHeaderErr = error.localizedDescription }
        expect(mgr.activeLanguageCode == "en" && L("settings.title") == "Settings"
               && ConfigCrypto.PasswordStrength.strong.label == "Strong"
               && ConfigCrypto.BiometryKind.touchID.displayName == "Touch ID"
               && (ConfigCryptoError.emptyPassword.errorDescription ?? "").contains("empty")
               && localizedHeaderErr.contains("version 99")
               && Format.fiatCompact(12_000, currency: .cny) == "¥12.0k",
               "i18n: switching to en updates L(), PasswordStrength, BiometryKind, ConfigCryptoError detail & fiatCompact")
        mgr.setLanguage("zh-Hant", persistToDefaults: false)
        expect(Format.fiatCompact(12_000, currency: .cny) == "¥1.2萬" && Format.fiatCompact(120_000_000, currency: .cny) == "¥1.2億",
               "i18n: zh-Hant fiatCompact uses Traditional Chinese 萬/億")
        mgr.setLanguage("zh-Hans", persistToDefaults: false)
        expect(Format.fiatCompact(12_000, currency: .cny) == "¥1.2万" && Format.fiatCompact(120_000_000, currency: .cny) == "¥1.2亿",
               "i18n: zh-Hans fiatCompact uses Simplified Chinese 万/亿")

        // Structural LocalizedMessage equality & hot-reload across language switches
        let prevLoadMsg = AppConfig.lastLoadErrorMessage
        let prevStorageMsg = AppConfig.lastStorageErrorMessage
        defer {
            AppConfig.lastLoadErrorMessage = prevLoadMsg
            AppConfig.lastStorageErrorMessage = prevStorageMsg
        }
        let sampleStorageMsg = LocalizedMessage("vault.op.storage_mode_mismatch_save")
        AppConfig.lastStorageErrorMessage = sampleStorageMsg
        AppConfig.lastLoadErrorMessage = sampleStorageMsg
        let zhRendered = AppConfig.lastStorageError ?? ""
        mgr.setLanguage("en", persistToDefaults: false)
        let enRendered = AppConfig.lastStorageError ?? ""
        expect(AppConfig.lastStorageErrorMessage == AppConfig.lastLoadErrorMessage && zhRendered != enRendered && enRendered.contains("storage.json"),
               "i18n: lastStorageErrorMessage & lastLoadErrorMessage stay structurally equal and hot-reload across language switch")
        let failedUpdateMsg = UpdateService.localizedMessage(for: UpdateService.UpdateError.missingInstallAssets)
        expect(failedUpdateMsg.text == L("update.error.missing_assets"),
               "i18n: UpdateService.UpdateError.localizedMessage hot-reloads cleanly")
        mgr.setLanguage("zh-Hans", persistToDefaults: false)
        mgr.setLanguage("nonexistent-xx", persistToDefaults: false)
        expect(mgr.selectedLanguageCode == LocalizationManager.systemLanguageCode,
               "i18n: unknown language code safely normalizes to system")

        // Settings Codable backward compatibility & invalid language sanitization
        let legacyJSON = Data("{}".utf8)
        let decodedLegacy = try! JSONDecoder().decode(Settings.self, from: legacyJSON)
        expect(decodedLegacy.language == "system" && decodedLegacy.autoCheckUpdates == true,
               "i18n/updater: legacy Settings JSON defaults language=system & autoCheckUpdates=true")
        let badLangDecoded = try! JSONDecoder().decode(Settings.self, from: Data("{\"language\":\"zh-hans\"}".utf8))
        expect(badLangDecoded.language == "zh-Hans",
               "i18n: Settings decode canonicalizes case-mismatched language")
        let deletedLangDecoded = try! JSONDecoder().decode(Settings.self, from: Data("{\"language\":\"nonexistent-pack\"}".utf8))
        expect(deletedLangDecoded.language == "system",
               "i18n: Settings decode normalizes deleted/invalid language to system")
        var customSettings = Settings()
        customSettings.language = "ja"
        customSettings.autoCheckUpdates = false
        let rtData = try! JSONEncoder().encode(customSettings)
        let rtDecoded = try! JSONDecoder().decode(Settings.self, from: rtData)
        expect(rtDecoded.language == "ja" && rtDecoded.autoCheckUpdates == false,
               "i18n/updater: Settings round-trip preserves language & autoCheckUpdates")
    }

    // MARK: - v1.3.0 GitHub Auto-Update & Zero-Garbage Cleanup

    private static func testUpdateService() {
        // 1. SemVer 2.0.0 parsing & ordering
        let v120 = SemVer(string: "v1.2.0")
        let v130 = SemVer(string: "1.3.0")
        let v130Beta1 = SemVer(string: "v1.3.0-beta.1")
        let v130Beta2 = SemVer(string: "1.3.0-beta.2")
        let v130AlphaBeta = SemVer(string: "1.3.0-beta.alpha")
        let v130Build = SemVer(string: "1.3.0+build.42")
        expect(v120 != nil && v130 != nil && v120! < v130!, "SemVer: v1.2.0 < 1.3.0")
        expect(v130Beta1 != nil && v130Beta1! < v130!, "SemVer: 1.3.0-beta.1 < 1.3.0")
        expect(v130Beta1! < v130Beta2!, "SemVer: numeric prerelease ordering beta.1 < beta.2")
        expect(v130Beta2! < v130AlphaBeta!, "SemVer: numeric prerelease < alphanumeric prerelease")
        expect(v130Build == v130, "SemVer: +build metadata ignored for equality")
        expect(SemVer(string: "1.2") == nil && SemVer(string: "abc") == nil && SemVer(string: "1.2.3-") == nil,
               "SemVer: rejects malformed version strings")

        // 2. Strict GitHub host allowlist
        expect(UpdateService.isAllowedGitHubURL(URL(string: "https://api.github.com/repos/darkkid0/CryptoSweep/releases/latest")!),
               "UpdateService: allows api.github.com HTTPS")
        expect(UpdateService.isAllowedGitHubURL(URL(string: "https://github.com/darkkid0/CryptoSweep/releases/download/v1.3.0/CryptoSweep-v1.3.0-macos-arm64.zip")!),
               "UpdateService: allows github.com HTTPS")
        expect(UpdateService.isAllowedGitHubURL(URL(string: "https://objects.githubusercontent.com/github-production-release-asset/123")!),
               "UpdateService: allows objects.githubusercontent.com HTTPS")
        expect(UpdateService.isAllowedGitHubURL(URL(string: "https://release-assets.githubusercontent.com/asset.zip")!),
               "UpdateService: allows release-assets.githubusercontent.com HTTPS")
        expect(!UpdateService.isAllowedGitHubURL(URL(string: "http://github.com/darkkid0/CryptoSweep")!),
               "UpdateService: rejects cleartext HTTP")
        expect(!UpdateService.isAllowedGitHubURL(URL(string: "https://evil.example.com/CryptoSweep.zip")!),
               "UpdateService: rejects arbitrary third-party host")
        expect(!UpdateService.isAllowedGitHubURL(URL(string: "https://github.com.evil.com/CryptoSweep.zip")!),
               "UpdateService: rejects subdomain spoofing")
        expect(!UpdateService.isAllowedGitHubURL(URL(string: "https://user:pass@github.com/CryptoSweep.zip")!),
               "UpdateService: rejects embedded userinfo")
        expect(!UpdateService.isAllowedGitHubURL(URL(string: "https://github.com:8443/CryptoSweep.zip")!),
               "UpdateService: rejects non-443 port")

        // 3. SHA256SUMS.txt parser
        let validHex = String(repeating: "a1", count: 32)
        let sumsDoc = """
        # release checksums
        \(validHex)  CryptoSweep-v1.4.0-macos-arm64.zip
        \(String(repeating: "b2", count: 32)) *./CryptoSweep-v1.4.0-macos-arm64.dmg
        not-a-hash  CryptoSweep-v1.4.0-macos-arm64.zip
        """
        expect(UpdateService.parseSHA256Sums(sumsDoc, expectedFilename: "CryptoSweep-v1.4.0-macos-arm64.zip") == validHex,
               "UpdateService: parses standard shasum line")
        expect(UpdateService.parseSHA256Sums(sumsDoc, expectedFilename: "CryptoSweep-v1.4.0-macos-arm64.dmg") == String(repeating: "b2", count: 32),
               "UpdateService: parses binary-mode *./ shasum line")
        expect(UpdateService.parseSHA256Sums(sumsDoc, expectedFilename: "../evil.zip") == nil,
               "UpdateService: rejects path traversal filename in SHA256SUMS")
        expect(UpdateService.parseSHA256Sums(sumsDoc, expectedFilename: "missing.zip") == nil,
               "UpdateService: returns nil for missing asset checksum")

        // 4. Release payload evaluation
        let newerPayload = """
        {
          "tag_name": "v1.4.0",
          "name": "CryptoSweep v1.4.0",
          "body": "Bug fixes and improvements",
          "draft": false,
          "prerelease": false,
          "published_at": "2026-12-30T00:00:00Z",
          "html_url": "https://github.com/darkkid0/CryptoSweep/releases/tag/v1.4.0",
          "assets": [
            {
              "name": "CryptoSweep-v1.4.0-macos-arm64.zip",
              "browser_download_url": "https://github.com/darkkid0/CryptoSweep/releases/download/v1.4.0/CryptoSweep-v1.4.0-macos-arm64.zip",
              "size": 4500000
            },
            {
              "name": "SHA256SUMS.txt",
              "browser_download_url": "https://github.com/darkkid0/CryptoSweep/releases/download/v1.4.0/SHA256SUMS.txt",
              "size": 256
            }
          ]
        }
        """
        let newerOutcome = try? UpdateService.evaluateReleasePayload(Data(newerPayload.utf8), currentVersionString: "1.3.0")
        if case .updateAvailable(let rel) = newerOutcome {
            expect(rel.tagName == "v1.4.0" && rel.canOneClickInstall && rel.zipSizeBytes == 4500000,
                   "UpdateService: parses newer GitHub release with arm64 zip + SHA256SUMS")
        } else {
            expect(false, "UpdateService: expected updateAvailable for v1.4.0 over 1.3.0")
        }

        let sameOutcome = try? UpdateService.evaluateReleasePayload(Data(newerPayload.utf8), currentVersionString: "1.4.0")
        if case .upToDate = sameOutcome {
            expect(true, "UpdateService: same version returns upToDate")
        } else {
            expect(false, "UpdateService: same version should return upToDate")
        }

        let olderOutcome = try? UpdateService.evaluateReleasePayload(Data(newerPayload.utf8), currentVersionString: "1.5.0")
        if case .upToDate = olderOutcome {
            expect(true, "UpdateService: older remote release returns upToDate (anti-downgrade)")
        } else {
            expect(false, "UpdateService: older remote release should return upToDate")
        }

        let spoofedSumsPayload = newerPayload.replacingOccurrences(
            of: "https://github.com/darkkid0/CryptoSweep/releases/download/v1.4.0/SHA256SUMS.txt",
            with: "https://evil.example.com/SHA256SUMS.txt"
        )
        let spoofedSumsOutcome = try? UpdateService.evaluateReleasePayload(Data(spoofedSumsPayload.utf8), currentVersionString: "1.3.0")
        if case .updateAvailable(let rel) = spoofedSumsOutcome {
            expect(!rel.canOneClickInstall && rel.checksumsDownloadURL == nil,
                   "UpdateService: strips non-GitHub SHA256SUMS.txt URL and disables one-click install")
        } else {
            expect(false, "UpdateService: expected updateAvailable with canOneClickInstall=false when SHA256SUMS URL is disallowed")
        }

        let prereleasePayload = newerPayload.replacingOccurrences(of: "\"prerelease\": false", with: "\"prerelease\": true")
        let preOutcome = try? UpdateService.evaluateReleasePayload(Data(prereleasePayload.utf8), currentVersionString: "1.3.0")
        if case .upToDate = preOutcome {
            expect(true, "UpdateService: ignores prerelease when running stable version")
        } else {
            expect(false, "UpdateService: prerelease should be ignored on stable channel")
        }

        let draftPayload = newerPayload.replacingOccurrences(of: "\"draft\": false", with: "\"draft\": true")
        let draftOutcome = try? UpdateService.evaluateReleasePayload(Data(draftPayload.utf8), currentVersionString: "1.3.0")
        if case .upToDate = draftOutcome {
            expect(true, "UpdateService: ignores draft release")
        } else {
            expect(false, "UpdateService: draft release should be ignored")
        }

        let spoofedHTMLPayload = newerPayload.replacingOccurrences(of: "https://github.com/darkkid0/CryptoSweep/releases/tag/v1.4.0", with: "https://evil.example.com/phish")
        var spoofThrew = false
        do { _ = try UpdateService.evaluateReleasePayload(Data(spoofedHTMLPayload.utf8), currentVersionString: "1.3.0") } catch { spoofThrew = true }
        expect(spoofThrew, "UpdateService: rejects release with non-GitHub html_url")

        let spoofedAssetPayload = newerPayload.replacingOccurrences(
            of: "https://github.com/darkkid0/CryptoSweep/releases/download/v1.4.0/CryptoSweep-v1.4.0-macos-arm64.zip",
            with: "https://evil.example.com/trojan.zip"
        )
        let spoofedAssetOutcome = try? UpdateService.evaluateReleasePayload(Data(spoofedAssetPayload.utf8), currentVersionString: "1.3.0")
        if case .updateAvailable(let rel) = spoofedAssetOutcome {
            expect(!rel.canOneClickInstall && rel.zipDownloadURL == nil,
                   "UpdateService: strips non-GitHub asset download URL and disables one-click install")
        } else {
            expect(false, "UpdateService: expected updateAvailable with canOneClickInstall=false when asset URL is disallowed")
        }

        // 5. Install target eligibility & zero-garbage stale artifact cleanup (isolated temp dir)
        let fm = FileManager.default
        let tmpRoot = fm.temporaryDirectory.appendingPathComponent("cryptosweep-updater-selftest-\(UUID().uuidString)", isDirectory: true)
        try! fm.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpRoot) }

        if case .ineligible = UpdateService.evaluateInstallTarget(bundleURL: URL(fileURLWithPath: "/usr/local/bin/cryptosweep")) {
            expect(true, "UpdateService: non-.app target is ineligible")
        } else {
            expect(false, "UpdateService: non-.app target should be ineligible")
        }
        if case .ineligible = UpdateService.evaluateInstallTarget(bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/abc/d/CryptoSweep.app")) {
            expect(true, "UpdateService: AppTranslocation target is ineligible")
        } else {
            expect(false, "UpdateService: AppTranslocation target should be ineligible")
        }
        if case .ineligible = UpdateService.evaluateInstallTarget(bundleURL: URL(fileURLWithPath: "/Volumes/CryptoSweep/CryptoSweep.app")) {
            expect(true, "UpdateService: /Volumes DMG target is ineligible")
        } else {
            expect(false, "UpdateService: /Volumes DMG target should be ineligible")
        }
        if case .ineligible = UpdateService.evaluateInstallTarget(bundleURL: tmpRoot.appendingPathComponent(".build/release/CryptoSweep.app")) {
            expect(true, "UpdateService: /.build/ dev target is ineligible")
        } else {
            expect(false, "UpdateService: /.build/ dev target should be ineligible")
        }

        let fakeApp = tmpRoot.appendingPathComponent("CryptoSweep.app", isDirectory: true)
        let fakeExecDir = fakeApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try! fm.createDirectory(at: fakeExecDir, withIntermediateDirectories: true)
        let fakeExec = fakeExecDir.appendingPathComponent("cryptosweep")
        try! Data("#!/bin/sh\nexit 0\n".utf8).write(to: fakeExec)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeExec.path)
        if case .eligible(let appURL) = UpdateService.evaluateInstallTarget(bundleURL: fakeApp) {
            expect(appURL == fakeApp, "UpdateService: real writable .app with executable is eligible")
        } else {
            expect(false, "UpdateService: real writable .app should be eligible")
        }

        let symApp = tmpRoot.appendingPathComponent("Link.app")
        try! fm.createSymbolicLink(at: symApp, withDestinationURL: fakeApp)
        if case .ineligible = UpdateService.evaluateInstallTarget(bundleURL: symApp) {
            expect(true, "UpdateService: symlink .app target is ineligible")
        } else {
            expect(false, "UpdateService: symlink .app target should be ineligible")
        }

        // Unwritable parent directory check
        let roParent = tmpRoot.appendingPathComponent("ro-parent", isDirectory: true)
        let roApp = roParent.appendingPathComponent("CryptoSweep.app", isDirectory: true)
        let roExecDir = roApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try! fm.createDirectory(at: roExecDir, withIntermediateDirectories: true)
        let roExec = roExecDir.appendingPathComponent("cryptosweep")
        try! Data("#!/bin/sh\nexit 0\n".utf8).write(to: roExec)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roExec.path)
        try! fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roParent.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roParent.path) }
        if case .ineligible = UpdateService.evaluateInstallTarget(bundleURL: roApp) {
            expect(true, "UpdateService: unwritable parent directory (0555) is ineligible")
        } else {
            expect(false, "UpdateService: unwritable parent directory should be ineligible")
        }

        // Unwritable inner Contents/MacOS directory check
        let roInnerApp = tmpRoot.appendingPathComponent("InnerRO.app", isDirectory: true)
        let roInnerMacOS = roInnerApp.appendingPathComponent("Contents/MacOS", isDirectory: true)
        try! fm.createDirectory(at: roInnerMacOS, withIntermediateDirectories: true)
        let roInnerExec = roInnerMacOS.appendingPathComponent("cryptosweep")
        try! Data("#!/bin/sh\nexit 0\n".utf8).write(to: roInnerExec)
        try! fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roInnerExec.path)
        try! fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: roInnerMacOS.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: roInnerMacOS.path) }
        if case .ineligible = UpdateService.evaluateInstallTarget(bundleURL: roInnerApp) {
            expect(true, "UpdateService: unwritable inner Contents/MacOS (0555) is ineligible")
        } else {
            expect(false, "UpdateService: unwritable inner Contents/MacOS should be ineligible")
        }

        // Symlink containment audit: internal relative symlink allowed; absolute, multi-hop escape & loops rejected
        let extractCheckRoot = tmpRoot.appendingPathComponent("extract-check", isDirectory: true)
        let extractApp = extractCheckRoot.appendingPathComponent("CryptoSweep.app", isDirectory: true)
        let extractRes = extractApp.appendingPathComponent("Contents/Resources", isDirectory: true)
        try! fm.createDirectory(at: extractRes, withIntermediateDirectories: true)
        try! Data("ok".utf8).write(to: extractRes.appendingPathComponent("hello.txt"))
        try! fm.createSymbolicLink(atPath: extractRes.appendingPathComponent("internal-link").path, withDestinationPath: "hello.txt")
        expect((try? UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp)) != nil,
               "UpdateService: validateBundleSymlinkContainment allows intra-bundle relative symlink")

        // Multi-hop relative symlink escape (defeats lexical URL.standardizedFileURL!)
        let hopDir = extractRes.appendingPathComponent("a/b/c", isDirectory: true)
        try! fm.createDirectory(at: hopDir, withIntermediateDirectories: true)
        try! fm.createSymbolicLink(atPath: hopDir.appendingPathComponent("up").path, withDestinationPath: "../../../../..")
        try! fm.createSymbolicLink(atPath: hopDir.appendingPathComponent("escape").path, withDestinationPath: "up/../../../etc/hosts")
        var multiHopRejected = false
        do { try UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp) } catch { multiHopRejected = true }
        expect(multiHopRejected, "UpdateService: validateBundleSymlinkContainment rejects multi-hop relative symlink escape")
        try? fm.removeItem(at: hopDir)

        // Symlink loop rejection
        let loopDir = extractRes.appendingPathComponent("loop", isDirectory: true)
        try! fm.createDirectory(at: loopDir, withIntermediateDirectories: true)
        try! fm.createSymbolicLink(atPath: loopDir.appendingPathComponent("loopA").path, withDestinationPath: "loopB")
        try! fm.createSymbolicLink(atPath: loopDir.appendingPathComponent("loopB").path, withDestinationPath: "loopA")
        var loopRejected = false
        do { try UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp) } catch { loopRejected = true }
        expect(loopRejected, "UpdateService: validateBundleSymlinkContainment rejects symlink loops")
        try? fm.removeItem(at: loopDir)

        // Unicode grapheme-cluster vs POSIX byte-level `/` bypass regressions (Round 3):
        // 1) Absolute target disguised as "/\u{0301}/etc/hosts" where Swift String.hasPrefix("/") == false
        let unicodeDir = extractRes.appendingPathComponent("u", isDirectory: true)
        try! fm.createDirectory(at: unicodeDir, withIntermediateDirectories: true)
        try! fm.createSymbolicLink(atPath: unicodeDir.appendingPathComponent("abs-combining").path, withDestinationPath: "/\u{0301}/etc/hosts")
        var unicodeAbsRejected = false
        do { try UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp) } catch { unicodeAbsRejected = true }
        expect(unicodeAbsRejected, "UpdateService: validateBundleSymlinkContainment rejects Unicode combining-slash absolute symlink")
        try? fm.removeItem(at: unicodeDir)

        // 2) Relative escape using "./\u{0301}/../\u{0301}/.../../../../../../../etc/hosts" where Swift String.split(separator: "/") misses "/\u{0301}"
        let combDir = extractRes.appendingPathComponent("\u{0301}", isDirectory: true)
        try! fm.createDirectory(at: combDir, withIntermediateDirectories: true)
        let combTarget = "./\u{0301}/../\u{0301}/../\u{0301}/../\u{0301}/../\u{0301}/../../../../../../etc/hosts"
        try! fm.createSymbolicLink(atPath: extractRes.appendingPathComponent("comb-escape").path, withDestinationPath: combTarget)
        var unicodeRelRejected = false
        do { try UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp) } catch { unicodeRelRejected = true }
        expect(unicodeRelRejected, "UpdateService: validateBundleSymlinkContainment rejects Unicode combining-slash relative escape")
        try? fm.removeItem(at: extractRes.appendingPathComponent("comb-escape"))
        try? fm.removeItem(at: combDir)

        // 3) >255-byte UTF-8 APFS symlink prefix-collision: regular file P (255 UTF-8 bytes) +
        //    escaping symlink Q = P + "X" (256 UTF-8 bytes). Truncating d_namlen to MAXNAMLEN (255)
        //    would collide Q onto P (S_IFREG) and bypass symlink containment completely!
        let prefix255 = String(repeating: "中", count: 85) // 85 * 3 = 255 UTF-8 bytes
        let colliding256 = prefix255 + "X"                // 256 UTF-8 bytes (valid APFS name: 86 UTF-16 units)
        let longNameDir = extractRes.appendingPathComponent("longnames", isDirectory: true)
        try! fm.createDirectory(at: longNameDir, withIntermediateDirectories: true)
        try! Data("benign".utf8).write(to: longNameDir.appendingPathComponent(prefix255))
        try! fm.createSymbolicLink(atPath: longNameDir.appendingPathComponent(colliding256).path, withDestinationPath: "/etc/hosts")
        var longNameCollisionRejected = false
        do { try UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp) } catch { longNameCollisionRejected = true }
        expect(longNameCollisionRejected, "UpdateService: validateBundleSymlinkContainment rejects >255-byte UTF-8 symlink colliding with 255-byte regular file")
        try? fm.removeItem(at: longNameDir)

        // 4) APFS NFC->NFD ENAMETOOLONG multi-hop symlink containment bypass:
        //    Create the NFC directory chain via POSIX `mkdir` (raw UTF-8 NFC, avoiding Foundation URL's
        //    NFD `fileSystemRepresentation`) so the NFC path stays < PATH_MAX (1024) while an NFD symlink
        //    target expands candidate path >= 1024 and triggers `lstat(candidate) == -1 (ENAMETOOLONG)`.
        let nfcRootPath = extractRes.path + "/" + String(repeating: "a", count: 160)
        _ = nfcRootPath.withCString { Darwin.mkdir($0, 0o755) }
        var createdNFCDirs: [String] = [nfcRootPath]
        var curNFCPath = nfcRootPath
        var nfdChain: [String] = []
        for idx in 1...6 {
            let nfcComp = String(repeating: "\u{30AE}", count: 24) + "\(idx)"          // NFC 'ギ' (73 UTF-8 bytes)
            let nfdComp = String(repeating: "\u{30AD}\u{3099}", count: 24) + "\(idx)"  // NFD 'キ'+'゙' (145 UTF-8 bytes)
            curNFCPath += "/" + nfcComp
            let mkRC = curNFCPath.withCString { Darwin.mkdir($0, 0o755) }
            precondition(mkRC == 0, "mkdir NFC dir failed with errno \(errno)")
            createdNFCDirs.append(curNFCPath)
            nfdChain.append(nfdComp)
        }
        // Depth from extractApp to curNFCPath: Contents(1)/Resources(2)/d0(3)/d1..d6(9) -> 9 `..` lands inside extractApp
        let innerUpPath = curNFCPath + "/up"
        let upRC = "../../../../../../../../..".withCString { t in innerUpPath.withCString { p in Darwin.symlink(t, p) } }
        precondition(upRC == 0, "symlink inner up failed with errno \(errno)")
        let nfdEscapeTarget = nfdChain.joined(separator: "/") + "/up/../../../../../../../../../../etc/hosts"
        let nfdEscapeLinkPath = nfcRootPath + "/escape"
        let escRC = nfdEscapeTarget.withCString { t in nfdEscapeLinkPath.withCString { p in Darwin.symlink(t, p) } }
        precondition(escRC == 0, "symlink nfd escape failed with errno \(errno)")
        defer {
            _ = nfdEscapeLinkPath.withCString { Darwin.unlink($0) }
            _ = innerUpPath.withCString { Darwin.unlink($0) }
            for d in createdNFCDirs.reversed() {
                _ = d.withCString { Darwin.rmdir($0) }
            }
        }
        var nfdEscapeRejected = false
        do { try UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp) } catch { nfdEscapeRejected = true }
        expect(nfdEscapeRejected, "UpdateService: validateBundleSymlinkContainment fails closed on APFS NFC->NFD ENAMETOOLONG multi-hop escape")
        _ = nfdEscapeLinkPath.withCString { Darwin.unlink($0) }
        _ = innerUpPath.withCString { Darwin.unlink($0) }
        for d in createdNFCDirs.reversed() {
            _ = d.withCString { Darwin.rmdir($0) }
        }

        // Absolute symlink rejection
        try! fm.createSymbolicLink(atPath: extractRes.appendingPathComponent("escape-link").path, withDestinationPath: "/etc/hosts")
        var escapeRejected = false
        do { try UpdateService.validateBundleSymlinkContainment(rootDir: extractCheckRoot, allowedRoot: extractApp) } catch { escapeRejected = true }
        expect(escapeRejected, "UpdateService: validateBundleSymlinkContainment rejects absolute symlink")

        // Cleanup stale artifacts test: removes owned staging + sibling staging (even with 0500 read-only subdirs
        // or recycled non-cryptosweep PIDs) + old backup bundles, protects live cryptosweep staging dirs & fresh artifacts,
        // and skips unrelated dirs & symlinks.
        let fakeTmp = tmpRoot.appendingPathComponent("tmp-stage-root", isDirectory: true)
        try! fm.createDirectory(at: fakeTmp, withIntermediateDirectories: true)
        let staleStage = fakeTmp.appendingPathComponent("\(UpdateService.stageDirPrefix)old-run", isDirectory: true)
        let activeStage = tmpRoot.appendingPathComponent("\(UpdateService.siblingStagePrefix)active-run", isDirectory: true)
        let deadSiblingStage = tmpRoot.appendingPathComponent("\(UpdateService.siblingStagePrefix)dead-run", isDirectory: true)
        let roSubdirStage = tmpRoot.appendingPathComponent("\(UpdateService.siblingStagePrefix)ro-subdir", isDirectory: true)
        let roSubdirInner = roSubdirStage.appendingPathComponent("locked-dir", isDirectory: true)
        let roLongUTF8Stage = tmpRoot.appendingPathComponent("\(UpdateService.siblingStagePrefix)ro-long-utf8", isDirectory: true)
        let roLongUTF8Inner = roLongUTF8Stage.appendingPathComponent(String(repeating: "中", count: 86), isDirectory: true) // 258 UTF-8 bytes
        let recycledPIDStage = tmpRoot.appendingPathComponent("\(UpdateService.siblingStagePrefix)recycled-pid", isDirectory: true)
        let unrelatedDir = fakeTmp.appendingPathComponent("keep-me", isDirectory: true)
        let symlinkStage = fakeTmp.appendingPathComponent("\(UpdateService.stageDirPrefix)symlink")
        let staleBackup = tmpRoot.appendingPathComponent("\(UpdateService.backupAppPrefix)deadbeef.app", isDirectory: true)
        let symlinkBackup = tmpRoot.appendingPathComponent("\(UpdateService.backupAppPrefix)sym.app")
        try! fm.createDirectory(at: staleStage, withIntermediateDirectories: true)
        try! fm.createDirectory(at: activeStage, withIntermediateDirectories: true)
        try! Data("\(ProcessInfo.processInfo.processIdentifier)\n".utf8).write(to: activeStage.appendingPathComponent(UpdateService.ownerPIDFilename))
        try! fm.createDirectory(at: deadSiblingStage, withIntermediateDirectories: true)
        try! Data("999999\n".utf8).write(to: deadSiblingStage.appendingPathComponent(UpdateService.ownerPIDFilename))
        try! fm.createDirectory(at: roSubdirInner, withIntermediateDirectories: true)
        try! Data("junk".utf8).write(to: roSubdirInner.appendingPathComponent("file.bin"))
        try! fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roSubdirInner.path)
        try! fm.createDirectory(at: roLongUTF8Inner, withIntermediateDirectories: true)
        try! Data("junk".utf8).write(to: roLongUTF8Inner.appendingPathComponent("file.bin"))
        try! fm.setAttributes([.posixPermissions: 0o500], ofItemAtPath: roLongUTF8Inner.path)
        try! fm.createDirectory(at: recycledPIDStage, withIntermediateDirectories: true)
        let decoyProc = Process()
        decoyProc.executableURL = URL(fileURLWithPath: "/bin/sleep")
        decoyProc.arguments = ["5"]
        try! decoyProc.run()
        defer {
            if decoyProc.isRunning { decoyProc.terminate() }
            decoyProc.waitUntilExit()
        }
        try! Data("\(decoyProc.processIdentifier)\n".utf8).write(to: recycledPIDStage.appendingPathComponent(UpdateService.ownerPIDFilename))
        try! fm.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)
        try! fm.createSymbolicLink(at: symlinkStage, withDestinationURL: unrelatedDir)
        try! fm.createDirectory(at: staleBackup, withIntermediateDirectories: true)
        try! fm.createSymbolicLink(at: symlinkBackup, withDestinationURL: unrelatedDir)

        // Fresh backup is protected when minAgeSeconds > 0
        UpdateService.cleanupStaleUpdateArtifacts(currentAppURL: fakeApp, tempDirectory: fakeTmp, cleanCaches: false, minAgeSeconds: 60)
        expect(fm.fileExists(atPath: staleBackup.path), "UpdateService: cleanup protects freshly moved backup within minAgeSeconds")
        expect(fm.fileExists(atPath: activeStage.path), "UpdateService: cleanup protects active staging dir with live owner PID")

        // Stale artifacts removed when minAgeSeconds == 0, while live cryptosweep staging dir stays protected
        UpdateService.cleanupStaleUpdateArtifacts(currentAppURL: fakeApp, tempDirectory: fakeTmp, cleanCaches: false, minAgeSeconds: 0)
        expect(!fm.fileExists(atPath: staleStage.path), "UpdateService: cleanup removes stale tmp staging dir")
        expect(!fm.fileExists(atPath: deadSiblingStage.path), "UpdateService: cleanup removes dead sibling staging dir")
        expect(!fm.fileExists(atPath: roSubdirStage.path), "UpdateService: cleanup removes staging dir containing 0500 read-only subdirectory")
        expect(!fm.fileExists(atPath: roLongUTF8Stage.path), "UpdateService: cleanup removes staging dir containing >255-byte UTF-8 0500 read-only subdirectory")
        expect(!fm.fileExists(atPath: recycledPIDStage.path), "UpdateService: cleanup removes staging dir whose PID belongs to a non-cryptosweep process")
        expect(fm.fileExists(atPath: activeStage.path), "UpdateService: cleanup still protects live cryptosweep staging dir even at minAgeSeconds=0")
        expect(!fm.fileExists(atPath: staleBackup.path), "UpdateService: cleanup removes orphaned .CryptoSweep.old-*.app")
        expect(fm.fileExists(atPath: unrelatedDir.path), "UpdateService: cleanup never deletes unrelated directories")
        expect(AppConfig.pathExistsOrInaccessible(symlinkStage.path) && fm.fileExists(atPath: unrelatedDir.path),
               "UpdateService: cleanup refuses to follow staging symlinks")
        expect(AppConfig.pathExistsOrInaccessible(symlinkBackup.path) && fm.fileExists(atPath: unrelatedDir.path),
               "UpdateService: cleanup refuses to follow backup bundle symlinks")
    }
}