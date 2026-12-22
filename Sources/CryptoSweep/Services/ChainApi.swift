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

    init(base: String) {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? "https://mempool.space/api" : trimmed
        self.base = effective.hasSuffix("/") ? String(effective.dropLast()) : effective
    }

    private func apiURL(_ path: String) throws -> URL {
        guard let url = URL(string: base + path) else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "BTC API URL 无效: \(path)"])
        }
        return url
    }

    func utxos(address: String) async throws -> [BTCUTXO] {
        let data = try await HTTP.getJSON(try apiURL("/address/\(address)/utxo"))
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "UTXO 响应解析失败"])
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
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "手续费响应解析失败"])
        }
        return BtcFeeEstimates(fastest: fastest, halfHour: halfHour, hour: hour, minimum: minimum)
    }

    func txHistory(address: String, limit: Int = 20) async throws -> [BtcHistoryItem] {
        let data = try await HTTP.getJSON(try apiURL("/address/\(address)/txs"))
        guard let arr = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "历史响应解析失败"])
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
    func broadcast(rawHex: String) async throws -> String {
        let url = try apiURL("/tx")
        let body = Data((rawHex.hasPrefix("0x") ? String(rawHex.dropFirst(2)) : rawHex).utf8)
        let data = try await HTTP.postJSON(url, body: body, headers: ["Content-Type": "text/plain"])
        guard let txid = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !txid.isEmpty else {
            throw NSError(domain: "BtcApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "广播响应为空"])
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
    private let rpcURL: URL
    private let chainIdOverride: Int?
    private var cachedChainId: Int?

    init(rpc: String, chainIdOverride: Int?) {
        let trimmed = rpc.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? "https://ethereum-rpc.publicnode.com" : trimmed
        self.rpcURL = URL(string: effective) ?? URL(string: "https://ethereum-rpc.publicnode.com")!
        self.chainIdOverride = chainIdOverride
    }

    func chainId() async throws -> Int {
        if let override = chainIdOverride { return override }
        if let cached = cachedChainId { return cached }
        let result = try await JsonRpc.call(rpcURL, method: "eth_chainId")
        guard let id = HexUtil.uintFromHex(result).flatMap({ Int(exactly: $0) }), id > 0 else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "chainId 解析失败"])
        }
        cachedChainId = id
        return id
    }

    func balance(address: [UInt8]) async throws -> U256 {
        let result = try await JsonRpc.call(rpcURL, method: "eth_getBalance",
                                             params: ["0x" + Hex.encode(address), "latest"])
        return HexUtil.u256FromHex(result) ?? .zero
    }

    func erc20Balance(contract: [UInt8], owner: [UInt8]) async throws -> U256 {
        let callObject: [String: String] = [
            "to": "0x" + Hex.encode(contract),
            "data": "0x" + Hex.encode(ERC20.balanceOfData(owner: owner)),
        ]
        let result = try await JsonRpc.call(rpcURL, method: "eth_call", params: [callObject, "latest"])
        return HexUtil.u256FromHex(result) ?? .zero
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
        var clean = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("0x") || clean.hasPrefix("0X") { clean.removeFirst(2) }
        guard let bytes = Hex.decode(clean), bytes.count >= 64 else { return nil }
        func readUInt64(at offset: Int) -> Int? {
            guard offset >= 0, offset + 32 <= bytes.count else { return nil }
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
              arrCount == count else { return nil }
        let elemsBase = arrayOffset + 32
        var results: [U256?] = []
        results.reserveCapacity(count)
        for i in 0..<count {
            guard let elemRel = readUInt64(at: elemsBase + i * 32) else { return nil }
            let tupleStart = elemsBase + elemRel
            guard let okFlag = readUInt64(at: tupleStart),
                  let bytesRel = readUInt64(at: tupleStart + 32) else { return nil }
            let bytesStart = tupleStart + bytesRel
            guard let dataLen = readUInt64(at: bytesStart) else { return nil }
            if okFlag != 0, dataLen >= 32, bytesStart + 64 <= bytes.count {
                let wordBytes = Array(bytes[(bytesStart + 32)..<(bytesStart + 64)])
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
        let result = try await JsonRpc.call(rpcURL, method: "eth_call", params: [callObject, "latest"])
        guard let hex = result as? String,
              let decoded = Self.decodeMulticall3ERC20Balances(hex: hex, count: contracts.count) else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "Multicall3 响应解析失败"])
        }
        return decoded
    }

    func nonce(address: [UInt8]) async throws -> UInt64 {
        let result = try await JsonRpc.call(rpcURL, method: "eth_getTransactionCount",
                                             params: ["0x" + Hex.encode(address), "pending"])
        return HexUtil.uintFromHex(result) ?? 0
    }

    func gasParams() async throws -> EthGasParams {
        var priority: UInt64 = 2_000_000_000 // 2 gwei fallback
        if let result = try? await JsonRpc.call(rpcURL, method: "eth_maxPriorityFeePerGas"),
           let p = HexUtil.uintFromHex(result), p > 0 {
            priority = p
        }
        var baseFee: UInt64 = 0
        if let result = try? await JsonRpc.call(rpcURL, method: "eth_getBlockByNumber", params: ["latest", false]),
           let block = result as? [String: Any],
           let bf = HexUtil.uintFromHex(block["baseFeePerGas"] ?? "0x0") {
            baseFee = bf
        }
        let cap: UInt64 = 10_000_000_000_000 // cap 10,000 gwei
        let rawMaxFee: UInt64
        if baseFee > 0 {
            let doubled = baseFee > UInt64.max / 2 ? UInt64.max : baseFee * 2
            rawMaxFee = doubled > UInt64.max - priority ? UInt64.max : doubled + priority
        } else if let result = try? await JsonRpc.call(rpcURL, method: "eth_gasPrice"),
                  let gasPrice = HexUtil.uintFromHex(result), gasPrice > 0 {
            rawMaxFee = max(gasPrice, priority)
        } else {
            rawMaxFee = priority
        }
        let maxFee = min(rawMaxFee, cap)
        let safePriority = min(priority, maxFee)
        return EthGasParams(maxFeePerGas: maxFee, maxPriorityFeePerGas: safePriority, baseFeePerGas: baseFee)
    }

    func estimateGas(from: [UInt8], to: [UInt8], value: U256, data: [UInt8]) async throws -> UInt64 {
        var params: [String: String] = [
            "from": "0x" + Hex.encode(from),
            "to": "0x" + Hex.encode(to),
        ]
        if !value.isZero { params["value"] = "0x" + Hex.encode(value.minimalBE) }
        if !data.isEmpty { params["data"] = "0x" + Hex.encode(data) }
        let result = try await JsonRpc.call(rpcURL, method: "eth_estimateGas", params: [params])
        return HexUtil.uintFromHex(result) ?? 0
    }

    func sendRaw(rawHex: String) async throws -> String {
        let hex = rawHex.hasPrefix("0x") ? rawHex : "0x" + rawHex
        let result = try await JsonRpc.call(rpcURL, method: "eth_sendRawTransaction", params: [hex])
        guard let hash = result as? String, !hash.isEmpty else {
            throw NSError(domain: "EthApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "发送交易响应无效"])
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
        return try await blockscoutHistory(addr, limit: limit)
    }

    /// Discovers ERC-20 token holdings for an Ethereum mainnet address via Blockscout API v2 (no key needed).
    func ethTokenBalances(address20: [UInt8]) async throws -> [BlockscoutTokenBalance] {
        let addr = "0x" + Hex.encode(address20)
        guard let url = URL(string: "https://eth.blockscout.com/api/v2/addresses/\(addr)/token-balances") else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "URL 无效"])
        }
        let data = try await HTTP.getJSON(url)
        guard let items = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "ERC20 代币余额响应解析失败"])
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
            out.append(BlockscoutTokenBalance(
                contract: contract,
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
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "URL 无效"])
        }
        let data = try await HTTP.getJSON(url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["items"] as? [[String: Any]] else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "历史响应解析失败"])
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
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "URL 无效"])
        }
        let data = try await HTTP.getJSON(url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "历史响应解析失败"])
        }
        guard let result = json["result"] as? [[String: Any]] else {
            let detail = (json["result"] as? String) ?? (json["message"] as? String) ?? "未知错误"
            throw NSError(domain: "ExplorerApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "Etherscan 历史查询失败: \(detail)"])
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