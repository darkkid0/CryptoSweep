import Foundation

// MARK: - Bitcoin (mempool.space / esplora-compatible)

struct BtcFeeEstimates {
    let fastest: Int
    let halfHour: Int
    let hour: Int
    let minimum: Int
}

struct BtcHistoryItem {
    let txid: String      // display hex
    let confirmed: Bool
    let blockHeight: Int?
    let feeSats: Int64?
}

final class BtcApi {
    private let base: String

    /// Resolves the effective BTC API base URL, automatically switching default mempool.space
    /// mainnet URLs to `/testnet/api` when `testnet == true`.
    static func effectiveBase(configured: String, testnet: Bool) -> String {
        let trimmed = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = trimmed.hasSuffix("/") ? String(trimmed.dropLast()) : trimmed
        let isDefaultMainnet = cleaned.isEmpty || cleaned == "https://mempool.space/api"
        if testnet && isDefaultMainnet {
            return "https://mempool.space/testnet/api"
        }
        return cleaned.isEmpty ? "https://mempool.space/api" : cleaned
    }

    init(base: String, testnet: Bool = false) {
        self.base = Self.effectiveBase(configured: base, testnet: testnet)
    }

    private func apiURL(_ path: String) throws -> URL {
        guard let url = URL(string: base + path) else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.btc.invalid_url", path)])
        }
        return url
    }

    func utxos(address: String) async throws -> [BTCUTXO] {
        let data = try await HTTP.getJSON(try apiURL("/address/\(address)/utxo"))
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.btc.utxo_parse_failed")])
        }
        var out: [BTCUTXO] = []
        for item in arr {
            guard let txid = item["txid"] as? String,
                  let voutNum = (item["vout"] as? NSNumber)?.int64Value,
                  voutNum >= 0 && voutNum <= Int64(UInt32.max),
                  let valueNum = item["value"] as? NSNumber else { continue }
            let vout = UInt32(voutNum)
            let value = valueNum.int64Value
            guard value >= 0 else { continue }
            var height: Int?
            if let status = item["status"] as? [String: Any],
               let confirmed = status["confirmed"] as? Bool, confirmed,
               let h = (status["block_height"] as? Int) ?? (status["height"] as? Int) {
                height = h
            }
            if let utxo = BTCUTXO.fromDisplayHex(txid, vout: vout, valueSats: UInt64(value), height: height) {
                out.append(utxo)
            }
        }
        return out
    }

    func recommendedFees() async throws -> BtcFeeEstimates {
        let data = try await HTTP.getJSON(try apiURL("/v1/fees/recommended"))
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fastest = json["fastestFee"] as? Int,
              let halfHour = json["halfHourFee"] as? Int,
              let hour = json["hourFee"] as? Int,
              let minimum = json["minimumFee"] as? Int else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.btc.fee_parse_failed")])
        }
        return BtcFeeEstimates(fastest: fastest, halfHour: halfHour, hour: hour, minimum: minimum)
    }

    func txHistory(address: String, limit: Int = 20) async throws -> [BtcHistoryItem] {
        let data = try await HTTP.getJSON(try apiURL("/address/\(address)/txs"))
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.common.history_parse_failed")])
        }
        var out: [BtcHistoryItem] = []
        for item in arr.prefix(limit) {
            guard let txid = item["txid"] as? String else { continue }
            var confirmed = false
            var height: Int?
            if let status = item["status"] as? [String: Any] {
                confirmed = (status["confirmed"] as? Bool) ?? false
                height = (status["block_height"] as? Int)
                    ?? (status["blockHeight"] as? Int)
                    ?? (status["height"] as? Int)
            }
            let fee = (item["fee"] as? NSNumber)?.int64Value
            out.append(BtcHistoryItem(txid: txid, confirmed: confirmed, blockHeight: height, feeSats: fee))
        }
        return out
    }

    /// Broadcasts a raw transaction (hex). Returns the txid.
    func broadcast(rawHex: String, beforeSend: (@MainActor () throws -> Void)? = nil) async throws -> String {
        let url = try apiURL("/tx")
        let body = Data((rawHex.hasPrefix("0x") ? String(rawHex.dropFirst(2)) : rawHex).utf8)
        let data = try await HTTP.postJSON(url, body: body, headers: ["Content-Type": "text/plain"], beforeSend: beforeSend)
        guard let txid = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !txid.isEmpty else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.btc.broadcast_empty")])
        }
        return txid
    }
}

// MARK: - Ethereum JSON-RPC

struct EthGasParams {
    let maxFeePerGas: UInt64
    let maxPriorityFeePerGas: UInt64
    let baseFeePerGas: UInt64
}

final class EthApi {
    private let rpcURL: URL?
    private let rawRPC: String
    private let chainIdOverride: Int?
    private let cacheLock = NSLock()
    private var cachedChainId: Int?

    /// Validates and resolves a configured EVM RPC URL (defaulting to publicnode ONLY when empty;
    /// malformed non-empty strings return `nil` so callers fail closed instead of routing to Mainnet).
    static func validatedRPCURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return URL(string: "https://ethereum-rpc.publicnode.com")!
        }
        guard !trimmed.unicodeScalars.contains(where: {
            CharacterSet.whitespacesAndNewlines.contains($0) || CharacterSet.controlCharacters.contains($0)
        }) else {
            return nil
        }
        guard let parsed = URL(string: trimmed),
              let scheme = parsed.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = parsed.host, !host.isEmpty else {
            return nil
        }
        return parsed
    }

    init(rpc: String, chainIdOverride: Int?) {
        let trimmed = rpc.trimmingCharacters(in: .whitespacesAndNewlines)
        self.rawRPC = trimmed
        self.rpcURL = Self.validatedRPCURL(trimmed)
        self.chainIdOverride = chainIdOverride
    }

    private func resolvedURL() throws -> URL {
        guard let url = rpcURL else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.invalid_rpc_url", rawRPC)])
        }
        return url
    }

    func chainId() async throws -> Int {
        let url = try resolvedURL()
        if let cached = cacheLock.withLock({ cachedChainId }) { return cached }
        do {
            let result = try await JsonRpc.call(url, method: "eth_chainId")
            guard let id = HexUtil.uintFromHex(result).flatMap({ Int(exactly: $0) }), id > 0 else {
                if let override = chainIdOverride, override > 0 {
                    cacheLock.withLock { cachedChainId = override }
                    return override
                }
                throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.chain_id_parse_failed")])
            }
            if let override = chainIdOverride, override > 0, override != id {
                throw NSError(
                    domain: "EthApi",
                    code: -2,
                    userInfo: [NSLocalizedDescriptionKey: L("api.eth.chain_id_mismatch", override, id)]
                )
            }
            cacheLock.withLock { cachedChainId = id }
            return id
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let ns = error as NSError
            if ns.domain == "EthApi" && ns.code == -2 {
                throw error
            }
            if let override = chainIdOverride, override > 0 {
                return override
            }
            throw error
        }
    }

    func balance(address: [UInt8]) async throws -> U256 {
        let result = try await JsonRpc.call(try resolvedURL(), method: "eth_getBalance",
                                             params: ["0x" + Hex.encode(address), "latest"])
        guard let val = HexUtil.u256FromHex(result) else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.balance_parse_failed")])
        }
        return val
    }

    /// Strictly parses an ABI-encoded 32-byte (64-hex-char) `uint256` `balanceOf(address)` response.
    /// Fails closed on empty `"0x"` (no deployed code at contract address on current chain) or truncated hex.
    static func parseERC20BalanceHex(_ any: Any) -> U256? {
        guard let s = any as? String else { return nil }
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("0x") || t.hasPrefix("0X") { t.removeFirst(2) }
        guard t.count == 64 else { return nil }
        return U256(hex: t)
    }

    func erc20Balance(contract: [UInt8], owner: [UInt8]) async throws -> U256 {
        let callObject: [String: String] = [
            "to": "0x" + Hex.encode(contract),
            "data": "0x" + Hex.encode(ERC20.balanceOfData(owner: owner)),
        ]
        let result = try await JsonRpc.call(try resolvedURL(), method: "eth_call", params: [callObject, "latest"])
        guard let val = Self.parseERC20BalanceHex(result) else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.erc20_balance_invalid")])
        }
        return val
    }

    /// Canonical Multicall3 address deployed identically across Ethereum and major L2/EVM chains.
    static let multicall3Address = "0xcA11bde05977b3631167028862bE2a173976CA11"

    /// Encodes `aggregate3((address,bool,bytes)[])` for querying multiple ERC-20 `balanceOf` calls in one RPC request.
    static func encodeMulticall3ERC20Balances(contracts: [[UInt8]], owner: [UInt8]) -> [UInt8] {
        func word(_ value: UInt64) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: 32)
            for i in 0..<8 {
                out[31 - i] = UInt8((value >> (i * 8)) & 0xff)
            }
            return out
        }
        let selector = Array(Hashing.keccak256(Array("aggregate3((address,bool,bytes)[])".utf8)).prefix(4))
        let balanceCall = ERC20.balanceOfData(owner: owner) // 36 bytes
        let paddedLen = ((balanceCall.count + 31) / 32) * 32
        var callDataPadded = balanceCall
        callDataPadded += [UInt8](repeating: 0, count: paddedLen - balanceCall.count)

        let tupleSize = 32 + 32 + 32 + 32 + paddedLen // 192 bytes for 36-byte calldata
        var out = selector
        out += word(32) // offset to Call3[]
        out += word(UInt64(contracts.count))
        let offsetsTableSize = contracts.count * 32
        for i in 0..<contracts.count {
            out += word(UInt64(offsetsTableSize + i * tupleSize))
        }
        for contract in contracts {
            out += [UInt8](repeating: 0, count: 12) + contract.prefix(20)
            if contract.count < 20 { out += [UInt8](repeating: 0, count: 20 - contract.count) }
            out += word(1) // allowFailure = true
            out += word(96) // offset to bytes callData within tuple
            out += word(UInt64(balanceCall.count))
            out += callDataPadded
        }
        return out
    }

    /// Decodes the ABI return payload of `aggregate3((address,bool,bytes)[])` into optional `U256` balances.
    static func decodeMulticall3ERC20Balances(hex: String, count: Int) -> [U256?]? {
        guard count >= 0 else { return nil }
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("0x") || clean.hasPrefix("0X") { clean.removeFirst(2) }
        guard let bytes = Hex.decode(clean), bytes.count >= 64 else { return nil }
        func safeAdd(_ a: Int, _ b: Int) -> Int? {
            let (sum, ov) = a.addingReportingOverflow(b)
            return ov ? nil : sum
        }
        func readUInt64(at offset: Int) -> Int? {
            guard offset >= 0, let end = safeAdd(offset, 32), end <= bytes.count else { return nil }
            // Ensure upper 24 bytes are zero for safe offsets/lengths.
            for i in offset..<(offset + 24) where bytes[i] != 0 { return nil }
            var val: UInt64 = 0
            for i in (offset + 24)..<(offset + 32) {
                val = (val << 8) | UInt64(bytes[i])
            }
            return Int(exactly: val)
        }
        guard let arrayOffset = readUInt64(at: 0),
              let arrCount = readUInt64(at: arrayOffset),
              arrCount == count,
              let elemsBase = safeAdd(arrayOffset, 32),
              elemsBase <= bytes.count else { return nil }
        var results: [U256?] = []
        results.reserveCapacity(count)
        for i in 0..<count {
            let (slotOff, mulOv) = i.multipliedReportingOverflow(by: 32)
            guard !mulOv,
                  let elemPtr = safeAdd(elemsBase, slotOff),
                  let elemRel = readUInt64(at: elemPtr),
                  let tupleStart = safeAdd(elemsBase, elemRel),
                  let okFlag = readUInt64(at: tupleStart),
                  let bytesRelPtr = safeAdd(tupleStart, 32),
                  let bytesRel = readUInt64(at: bytesRelPtr),
                  let bytesStart = safeAdd(tupleStart, bytesRel),
                  let dataLen = readUInt64(at: bytesStart) else { return nil }
            if okFlag != 0,
               dataLen >= 32,
               let wordStart = safeAdd(bytesStart, 32),
               let wordEnd = safeAdd(bytesStart, 64),
               wordEnd <= bytes.count,
               dataLen <= bytes.count - wordStart {
                let wordBytes = Array(bytes[wordStart..<wordEnd])
                results.append(U256(bytes32BE: wordBytes))
            } else {
                results.append(nil)
            }
        }
        return results
    }

    /// Queries multiple ERC-20 token balances in a single `eth_call` via Multicall3.
    func multicall3ERC20Balances(contracts: [[UInt8]], owner: [UInt8]) async throws -> [U256?] {
        guard !contracts.isEmpty else { return [] }
        let payload = Self.encodeMulticall3ERC20Balances(contracts: contracts, owner: owner)
        let callObject: [String: String] = [
            "to": Self.multicall3Address,
            "data": "0x" + Hex.encode(payload),
        ]
        let result = try await JsonRpc.call(try resolvedURL(), method: "eth_call", params: [callObject, "latest"])
        guard let hex = result as? String,
              let decoded = Self.decodeMulticall3ERC20Balances(hex: hex, count: contracts.count) else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.multicall_parse_failed")])
        }
        return decoded
    }

    func nonce(address: [UInt8]) async throws -> UInt64 {
        let result = try await JsonRpc.call(try resolvedURL(), method: "eth_getTransactionCount",
                                             params: ["0x" + Hex.encode(address), "pending"])
        guard let n = HexUtil.uintFromHex(result) else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.nonce_parse_failed")])
        }
        return n
    }

    func latestNonce(address: [UInt8]) async throws -> UInt64 {
        let result = try await JsonRpc.call(try resolvedURL(), method: "eth_getTransactionCount",
                                             params: ["0x" + Hex.encode(address), "latest"])
        guard let n = HexUtil.uintFromHex(result) else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.latest_nonce_parse_failed")])
        }
        return n
    }

    /// Canonical OP-Stack `GasPriceOracle` predeploy address (Base, Optimism, and their testnets).
    static let opStackGasPriceOracleAddress = "0x420000000000000000000000000000000000000F"

    /// Returns true for OP-Stack L2 chains whose `op-geth` sequencer enforces
    /// `balance >= value + gasLimit * maxFeePerGas + l1Fee` via `GasPriceOracle`.
    static func isOPStackChain(_ chainId: Int) -> Bool {
        chainId == 10 || chainId == 8453 || chainId == 84532 || chainId == 11155420
    }

    /// ABI-encodes `getL1FeeUpperBound(uint256)` (OP-Stack Fjord `GasPriceOracle`).
    static func encodeOPStackL1FeeUpperBound(unsignedTxSize: UInt64) -> [UInt8] {
        let selector = Array(Hashing.keccak256(Array("getL1FeeUpperBound(uint256)".utf8)).prefix(4))
        var word = [UInt8](repeating: 0, count: 32)
        for i in 0..<8 {
            word[31 - i] = UInt8((unsignedTxSize >> (i * 8)) & 0xff)
        }
        return selector + word
    }

    /// ABI-encodes `getL1Fee(bytes)` using worst-case incompressible `0xff` bytes (fallback for pre-Fjord OP-Stack nodes).
    static func encodeOPStackL1FeeFallback(worstCaseTxSize: Int) -> [UInt8] {
        let selector = Array(Hashing.keccak256(Array("getL1Fee(bytes)".utf8)).prefix(4))
        let len = max(1, min(worstCaseTxSize, 2048))
        func u64Word(_ v: UInt64) -> [UInt8] {
            var w = [UInt8](repeating: 0, count: 32)
            for i in 0..<8 { w[31 - i] = UInt8((v >> (i * 8)) & 0xff) }
            return w
        }
        let paddedLen = ((len + 31) / 32) * 32
        var payload = [UInt8](repeating: 0xff, count: len)
        if paddedLen > len {
            payload += [UInt8](repeating: 0, count: paddedLen - len)
        }
        return selector + u64Word(32) + u64Word(UInt64(len)) + payload
    }

    /// Queries OP-Stack `GasPriceOracle` L1 data fee (wei) with a 20% L1 basefee-fluctuation safety margin.
    func opStackL1FeeWei(unsignedTxByteLength: UInt64) async throws -> U256 {
        let url = try resolvedURL()
        let rawL1Fee: U256
        let upperCall: [String: String] = [
            "to": Self.opStackGasPriceOracleAddress,
            "data": "0x" + Hex.encode(Self.encodeOPStackL1FeeUpperBound(unsignedTxSize: unsignedTxByteLength)),
        ]
        do {
            let res = try await JsonRpc.call(url, method: "eth_call", params: [upperCall, "latest"])
            guard let parsed = Self.parseERC20BalanceHex(res) else {
                throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.opstack_oracle_invalid")])
            }
            rawL1Fee = parsed
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            let fallbackSize = Int(min(unsignedTxByteLength + 70, 2048))
            let fallbackCall: [String: String] = [
                "to": Self.opStackGasPriceOracleAddress,
                "data": "0x" + Hex.encode(Self.encodeOPStackL1FeeFallback(worstCaseTxSize: fallbackSize)),
            ]
            let res = try await JsonRpc.call(url, method: "eth_call", params: [fallbackCall, "latest"])
            guard let parsed = Self.parseERC20BalanceHex(res) else {
                throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.opstack_l1_fee_failed")])
            }
            rawL1Fee = parsed
        }
        // Add 20% headroom for L1 blob/basefee movement between eth_call and sequencer inclusion.
        let (headroom, _) = U256.divmodBinary(hi: .zero, lo: rawL1Fee, v: U256(5))
        let (padded, carry) = rawL1Fee.addingWithCarry(headroom)
        guard !carry else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.opstack_l1_fee_overflow")])
        }
        return padded
    }

    /// Pure EIP-1559 fee calculation helper:
    /// - When `baseFee > 0` (Ethereum, Arbitrum, Base, Optimism, Polygon): preserves legitimate `0` priority
    ///   tips (e.g. Arbitrum One) and sets `maxFeePerGas = min(2 * baseFee + priority, cap)`.
    /// - When `baseFee == 0` (e.g. BNB Chain / BSC or legacy RPC fallback): sets BOTH `maxFeePerGas` and
    ///   `maxPriorityFeePerGas` to `gasPrice` so `effectiveGasPrice = 0 + min(tip, maxFee)` is never underpriced!
    static func resolveGasFees(
        baseFee: UInt64,
        priority: UInt64,
        gotPriority: Bool,
        gasPrice: UInt64?,
        cap: UInt64 = 10_000_000_000_000
    ) -> EthGasParams? {
        let rawMaxFee: UInt64
        let effectivePriority: UInt64
        if baseFee > 0 {
            let doubled = baseFee > UInt64.max / 2 ? UInt64.max : baseFee * 2
            rawMaxFee = doubled > UInt64.max - priority ? UInt64.max : doubled + priority
            effectivePriority = priority
        } else {
            guard let gp = gasPrice, gp > 0 else { return nil }
            rawMaxFee = gotPriority ? max(gp, priority) : gp
            effectivePriority = rawMaxFee
        }
        let maxFee = min(rawMaxFee, cap)
        let safePriority = min(effectivePriority, maxFee)
        return EthGasParams(maxFeePerGas: maxFee, maxPriorityFeePerGas: safePriority, baseFeePerGas: baseFee)
    }

    func gasParams() async throws -> EthGasParams {
        let url = try resolvedURL()
        var priority: UInt64 = 1_500_000_000 // 1.5 gwei tip fallback when node omits eth_maxPriorityFeePerGas
        var gotPriority = false
        do {
            let result = try await JsonRpc.call(url, method: "eth_maxPriorityFeePerGas")
            if let p = HexUtil.uintFromHex(result) {
                priority = p // Accept legitimate 0 priority fee on L2s like Arbitrum One.
                gotPriority = true
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Optional on some legacy/L2 RPCs; handled below.
        }

        var baseFee: UInt64 = 0
        do {
            let result = try await JsonRpc.call(url, method: "eth_getBlockByNumber", params: ["latest", false])
            if let block = result as? [String: Any],
               let bf = HexUtil.uintFromHex(block["baseFeePerGas"] ?? "0x0") {
                baseFee = bf
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Fall through to eth_gasPrice.
        }

        var gasPrice: UInt64?
        if baseFee == 0 {
            let gasPriceResult = try await JsonRpc.call(url, method: "eth_gasPrice")
            gasPrice = HexUtil.uintFromHex(gasPriceResult)
        }
        guard let resolved = Self.resolveGasFees(
            baseFee: baseFee,
            priority: priority,
            gotPriority: gotPriority,
            gasPrice: gasPrice
        ) else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.gas_params_failed")])
        }
        return resolved
    }

    func estimateGas(from: [UInt8], to: [UInt8], value: U256, data: [UInt8]) async throws -> UInt64 {
        var params: [String: String] = [
            "from": "0x" + Hex.encode(from),
            "to": "0x" + Hex.encode(to),
        ]
        if !value.isZero { params["value"] = HexUtil.quantityHex(value) }
        if !data.isEmpty { params["data"] = "0x" + Hex.encode(data) }
        let result = try await JsonRpc.call(try resolvedURL(), method: "eth_estimateGas", params: [params])
        guard let gas = HexUtil.uintFromHex(result), gas > 0 else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.estimate_gas_invalid")])
        }
        return gas
    }

    func sendRaw(rawHex: String, beforeSend: (@MainActor () throws -> Void)? = nil) async throws -> String {
        let hex = rawHex.hasPrefix("0x") ? rawHex : "0x" + rawHex
        let result = try await JsonRpc.call(
            try resolvedURL(),
            method: "eth_sendRawTransaction",
            params: [hex],
            beforeSend: beforeSend
        )
        guard let hash = result as? String, !hash.isEmpty else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.eth.send_raw_invalid")])
        }
        return hash
    }
}

// MARK: - Transaction history (explorers)

struct ExplorerTx {
    let hash: String
    let timestamp: Date?
    let valueDisplay: String?
}

struct BlockscoutTokenBalance: Equatable {
    let contract: String
    let symbol: String
    let decimals: Int
    let balanceRaw: U256
    let exchangeRateUSD: Double?
}

final class ExplorerApi {
    private let explorerApiKey: String

    init(explorerApiKey: String) {
        self.explorerApiKey = explorerApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func ethHistory(address20: [UInt8], chainId: Int = 1, limit: Int = 15) async throws -> [ExplorerTx] {
        let addr = "0x" + Hex.encode(address20)
        if !explorerApiKey.isEmpty {
            return try await etherscanHistory(addr, chainId: chainId, limit: limit)
        }
        guard chainId == 1 else {
            throw NSError(
                domain: "ExplorerApi",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: L("api.explorer.non_mainnet_key_required", chainId)]
            )
        }
        return try await blockscoutHistory(addr, limit: limit)
    }

    /// Discovers ERC-20 token holdings for an Ethereum mainnet address via Blockscout API v2 (no key needed).
    func ethTokenBalances(address20: [UInt8]) async throws -> [BlockscoutTokenBalance] {
        let addr = "0x" + Hex.encode(address20)
        guard let url = URL(string: "https://eth.blockscout.com/api/v2/addresses/\(addr)/token-balances") else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.common.invalid_url")])
        }
        let data = try await HTTP.getJSON(url)
        guard let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.explorer.erc20_balances_parse_failed")])
        }
        var out: [BlockscoutTokenBalance] = []
        for item in items {
            guard let token = item["token"] as? [String: Any] else { continue }
            let type = (token["type"] as? String ?? "").uppercased()
            guard type.isEmpty || type == "ERC-20" || type == "ERC20" else { continue }
            guard let contract = (token["address_hash"] as? String) ?? (token["address"] as? String),
                  !contract.isEmpty,
                  let valueStr = item["value"] as? String,
                  let raw = U256(decimal: valueStr),
                  !raw.isZero else { continue }
            let decimals: Int
            if let dStr = token["decimals"] as? String, let d = Int(dStr), (0...18).contains(d) {
                decimals = d
            } else if let dNum = token["decimals"] as? NSNumber, (0...18).contains(dNum.intValue) {
                decimals = dNum.intValue
            } else {
                continue
            }
            let symbol = (token["symbol"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "TOKEN"
            var usdRate: Double?
            if let rateStr = token["exchange_rate"] as? String, let r = Double(rateStr), r.isFinite, r > 0 {
                usdRate = r
            }
            let canonicalContract = ETHAddress.canonical(contract) ?? contract
            out.append(BlockscoutTokenBalance(
                contract: canonicalContract,
                symbol: symbol.isEmpty ? "TOKEN" : symbol,
                decimals: decimals,
                balanceRaw: raw,
                exchangeRateUSD: usdRate
            ))
        }
        return out
    }

    private func blockscoutHistory(_ addr: String, limit: Int) async throws -> [ExplorerTx] {
        guard let url = URL(string: "https://eth.blockscout.com/api/v2/addresses/\(addr)/transactions") else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.common.invalid_url")])
        }
        let data = try await HTTP.getJSON(url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["items"] as? [[String: Any]] else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.common.history_parse_failed")])
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fallbackFormatter = ISO8601DateFormatter()
        fallbackFormatter.formatOptions = [.withInternetDateTime]
        var out: [ExplorerTx] = []
        for item in items.prefix(limit) {
            guard let hash = item["hash"] as? String else { continue }
            var ts: Date?
            if let s = item["timestamp"] as? String {
                ts = formatter.date(from: s) ?? fallbackFormatter.date(from: s)
            }
            out.append(ExplorerTx(hash: hash, timestamp: ts, valueDisplay: nil))
        }
        return out
    }

    private func etherscanHistory(_ addr: String, chainId: Int, limit: Int) async throws -> [ExplorerTx] {
        var components = URLComponents(string: "https://api.etherscan.io/v2/api")
        components?.queryItems = [
            URLQueryItem(name: "chainid", value: String(chainId)),
            URLQueryItem(name: "module", value: "account"),
            URLQueryItem(name: "action", value: "txlist"),
            URLQueryItem(name: "address", value: addr),
            URLQueryItem(name: "sort", value: "desc"),
            URLQueryItem(name: "apikey", value: explorerApiKey),
        ]
        guard let url = components?.url else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.common.invalid_url")])
        }
        let data = try await HTTP.getJSON(url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.common.history_parse_failed")])
        }
        guard let result = json["result"] as? [[String: Any]] else {
            let detail = (json["result"] as? String) ?? (json["message"] as? String) ?? L("net.err.unknown")
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.explorer.etherscan_history_failed", detail)])
        }
        var out: [ExplorerTx] = []
        for item in result.prefix(limit) {
            guard let hash = item["hash"] as? String else { continue }
            var ts: Date?
            if let s = item["timeStamp"] as? String, let unix = Double(s) {
                ts = Date(timeIntervalSince1970: unix)
            }
            var valueDisplay: String?
            if let wei = item["value"] as? String, let weiU256 = U256(decimal: wei) {
                valueDisplay = Self.formatEther(weiU256)
            }
            out.append(ExplorerTx(hash: hash, timestamp: ts, valueDisplay: valueDisplay))
        }
        return out
    }

    /// Formats a wei amount as an ETH decimal string (display only).
    static func formatEther(_ wei: U256) -> String {
        let pow10 = U256(UInt64(1_000_000_000_000_000_000)) // 1e18
        let (whole, frac) = U256.divmodBinary(hi: .zero, lo: wei, v: pow10)
        let wholeStr = whole.decimalString
        if frac.isZero { return wholeStr }
        let fracStr = String(format: "%018llu", frac.w[3])
        var trimmed = fracStr
        while trimmed.hasSuffix("0") { trimmed.removeLast() }
        return wholeStr + "." + trimmed
    }
}