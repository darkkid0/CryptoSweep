import Foundation

/// TRON full-node client (TRONGrid-compatible REST API).
final class TronApi {
    private let base: String
    private let apiKey: String
    private let cacheLock = NSLock()
    private var cachedEnergyFeeSun: (value: Int64, fetchedAt: TimeInterval)?

    /// Resolves the effective TRON API base URL, automatically switching default TRONGrid
    /// mainnet URLs to Nile testnet (`https://nile.trongrid.io`) when `testnet == true`
    /// while preserving any custom endpoint (such as Shasta).
    static func effectiveBase(configured: String, testnet: Bool) -> String {
        var cleaned = configured.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix("/") { cleaned.removeLast() }
        let isDefaultMainnet = cleaned.isEmpty || cleaned.lowercased() == "https://api.trongrid.io"
        if testnet && isDefaultMainnet {
            return "https://nile.trongrid.io"
        }
        return cleaned.isEmpty ? "https://api.trongrid.io" : cleaned
    }

    init(base: String, apiKey: String = "", testnet: Bool = false) {
        self.base = Self.effectiveBase(configured: base, testnet: testnet)
        self.apiKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var authHeaders: [String: String] {
        apiKey.isEmpty ? [:] : ["TRON-PRO-API-KEY": apiKey]
    }

    private func url(_ path: String) throws -> URL {
        guard let u = URL(string: base + path) else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRON API URL 无效: \(path)"])
        }
        return u
    }

    // MARK: - Balances

    struct AccountOverview: Equatable {
        let trxSun: UInt64
        let isActivated: Bool
        let trc20Balances: [(contract: String, raw: U256)]

        static func == (lhs: AccountOverview, rhs: AccountOverview) -> Bool {
            guard lhs.trxSun == rhs.trxSun,
                  lhs.isActivated == rhs.isActivated,
                  lhs.trc20Balances.count == rhs.trc20Balances.count else { return false }
            for (a, b) in zip(lhs.trc20Balances, rhs.trc20Balances) {
                if a.contract != b.contract || a.raw != b.raw { return false }
            }
            return true
        }
    }

    /// Parses a TRONGrid `/v1/accounts/{base58}` JSON response into native TRX + all TRC-20 balances.
    static func parseAccountOverview(data: Data) throws -> AccountOverview {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRX 余额响应解析失败"])
        }
        if let success = json["success"] as? Bool, !success {
            let err = json["error"] as? String ?? "请求失败"
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRX 余额查询失败: \(err)"])
        }
        guard let arr = json["data"] as? [[String: Any]] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRX 余额响应格式无效"])
        }
        guard let first = arr.first else {
            return AccountOverview(trxSun: 0, isActivated: false, trc20Balances: [])
        }
        var trxSun: UInt64 = 0
        if let bal = first["balance"] as? NSNumber {
            guard bal.int64Value >= 0 else {
                throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRX 余额响应为负数"])
            }
            trxSun = UInt64(bal.int64Value)
        }
        var trc20: [(contract: String, raw: U256)] = []
        if let trc20Arr = first["trc20"] as? [[String: Any]] {
            for entry in trc20Arr {
                for (contract, rawValue) in entry {
                    let parsed: U256?
                    if let s = rawValue as? String {
                        parsed = U256(decimal: s)
                    } else if let n = rawValue as? NSNumber, n.int64Value >= 0 {
                        parsed = U256(UInt64(n.int64Value))
                    } else {
                        parsed = nil
                    }
                    if let raw = parsed, !raw.isZero {
                        trc20.append((contract: contract, raw: raw))
                    }
                }
            }
        }
        return AccountOverview(trxSun: trxSun, isActivated: true, trc20Balances: trc20)
    }

    /// Account overview (native TRX + all TRC-20 balances + activation state) in a single HTTP request.
    func accountOverview(address: String) async throws -> AccountOverview {
        let data = try await HTTP.getJSON(try url("/v1/accounts/\(address)"), headers: authHeaders)
        return try Self.parseAccountOverview(data: data)
    }

    /// TRX balance in sun via GET /v1/accounts/{base58}.
    /// Returns 0 for unactivated accounts (`data: []`) or accounts with no TRX field.
    func trxBalance(address: String) async throws -> UInt64 {
        try await accountOverview(address: address).trxSun
    }

    /// Pure parser for TRON `/wallet/triggerconstantcontract` `balanceOf(address)` responses.
    /// Fails closed on TVM revert payloads (`result.result == true` with `result.message`/`ret: FAILED`),
    /// empty results, or non-32-byte ABI return values so revert data can never be misread as a balance.
    static func parseTRC20BalanceResponse(data: Data) throws -> U256 {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额响应解析失败"])
        }
        if let resultDict = json["result"] as? [String: Any] {
            let ok = resultDict["result"] as? Bool
            let rawMsg = (resultDict["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawCode = (resultDict["code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasErrorCode = !(rawCode?.isEmpty ?? true) && rawCode?.uppercased() != "SUCCESS"
            if ok == false || !(rawMsg?.isEmpty ?? true) || hasErrorCode {
                let decodedMsg = Self.decodeNodeMessage(rawMsg) ?? rawCode ?? "未知错误"
                throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额查询失败: \(decodedMsg)"])
            }
        }
        if let tx = json["transaction"] as? [String: Any],
           let retArr = tx["ret"] as? [[String: Any]] {
            for retItem in retArr {
                if let retStatus = retItem["ret"] as? String, retStatus.uppercased() == "FAILED" {
                    throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额查询在 TVM 回滚 (FAILED)"])
                }
                if let contractRet = retItem["contractRet"] as? String, contractRet.uppercased() != "SUCCESS" {
                    throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额查询返回异常状态: \(contractRet)"])
                }
            }
        }
        guard let constantResult = json["constant_result"] as? [String],
              let first = constantResult.first else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额响应缺少 constant_result"])
        }
        var hex = first.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("0x") || hex.hasPrefix("0X") { hex.removeFirst(2) }
        // ABI-encoded uint256 balanceOf(address) is strictly 32 bytes (64 hex chars).
        guard hex.count == 64, let value = U256(hex: hex) else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额返回值长度或格式无效"])
        }
        return value
    }

    /// TRC-20 balance (raw U256 units) via read-only `/wallet/triggerconstantcontract`.
    func trc20Balance(contract21: [UInt8], ownerTvm20: [UInt8]) async throws -> U256 {
        let ownerHex41 = Hex.encode([0x41] + ownerTvm20)
        let contractHex41 = Hex.encode(contract21)
        let paramHex = String(repeating: "0", count: 24) + Hex.encode(ownerTvm20)
        let body: [String: Any] = [
            "owner_address": ownerHex41,
            "contract_address": contractHex41,
            "function_selector": "balanceOf(address)",
            "parameter": paramHex,
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let resp = try await HTTP.postJSON(try url("/wallet/triggerconstantcontract"), body: data, headers: authHeaders, retryable: true)
        return try Self.parseTRC20BalanceResponse(data: resp)
    }

    // MARK: - Block reference

    struct AccountResource: Equatable {
        let energyLimit: Int64
        let energyUsed: Int64
        let freeNetLimit: Int64
        let freeNetUsed: Int64
        let netLimit: Int64
        let netUsed: Int64

        private static func safeAvailable(limit: Int64, used: Int64) -> Int64 {
            let safeLimit = max(Int64(0), limit)
            let safeUsed = max(Int64(0), used)
            guard safeLimit > safeUsed else { return 0 }
            let (diff, ov) = safeLimit.subtractingReportingOverflow(safeUsed)
            return ov ? 0 : diff
        }

        var energyAvailable: Int64 {
            Self.safeAvailable(limit: energyLimit, used: energyUsed)
        }

        var freeBandwidthAvailable: Int64 {
            Self.safeAvailable(limit: freeNetLimit, used: freeNetUsed)
        }

        var stakedBandwidthAvailable: Int64 {
            Self.safeAvailable(limit: netLimit, used: netUsed)
        }

        /// Per `java-tron` `BandwidthProcessor`, a single transaction MUST fit 100% inside EITHER
        /// `stakedNet` OR `freeNet` — TRON never splits one transaction across both pools.
        var singleTxBandwidthAvailable: Int64 {
            max(freeBandwidthAvailable, stakedBandwidthAvailable)
        }

        var bandwidthAvailable: Int64 {
            let freeAvail = freeBandwidthAvailable
            let stakedAvail = stakedBandwidthAvailable
            let (sum, ov) = freeAvail.addingReportingOverflow(stakedAvail)
            return ov ? Int64.max : sum
        }
    }

    /// Queries Energy and Bandwidth resources via `/wallet/getaccountresource` (read-only).
    func accountResource(address: String) async throws -> AccountResource {
        guard let raw21 = TRONAddress.parse(address) else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRON 地址无效"])
        }
        let body: [String: Any] = ["address": Hex.encode(raw21)]
        let reqData = try JSONSerialization.data(withJSONObject: body)
        let data = try await HTTP.postJSON(try url("/wallet/getaccountresource"), body: reqData, headers: authHeaders, retryable: true)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRON 资源响应解析失败"])
        }
        func int64Field(_ key: String) -> Int64 {
            max(0, (json[key] as? NSNumber)?.int64Value ?? 0)
        }
        return AccountResource(
            energyLimit: int64Field("EnergyLimit"),
            energyUsed: int64Field("EnergyUsed"),
            freeNetLimit: int64Field("freeNetLimit"),
            freeNetUsed: int64Field("freeNetUsed"),
            netLimit: int64Field("NetLimit"),
            netUsed: int64Field("NetUsed")
        )
    }

    /// ERC/TRC-20 `Transfer(address,address,uint256)` event topic0 (`keccak256`).
    private static let trc20TransferTopicHex = "ddf252ad1be2c89b69c2b068fc378daa952ba7f163c4a11628f55a4df523b3ef"
    /// Official mainnet USDT-TRC20 contract hex (`TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t`), whose
    /// Solidity 0.4.25 `transfer()` omits `return true` and therefore returns 32 zero bytes on success.
    private static let mainnetTronUsdtHex = "41a614f803b6fd780986a42c78ec9c7f77e6ded13c"

    /// Pure parser for TRON `/wallet/triggerconstantcontract` simulation responses.
    /// Correctly handles real TRONGrid TVM revert schemas (`result.result == true` with non-empty
    /// `result.message` and `transaction.ret[0].ret == "FAILED"`) as well as official USDT-TRC20's
    /// 32-zero-byte return value on successful transfers.
    static func parseTRC20EnergySimulation(data: Data, contract21: [UInt8]) throws -> Int64 {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 能量预估响应解析失败"])
        }
        if let resultDict = json["result"] as? [String: Any] {
            let ok = resultDict["result"] as? Bool
            let rawMsg = (resultDict["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let rawCode = (resultDict["code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let hasErrorCode = !(rawCode?.isEmpty ?? true) && rawCode?.uppercased() != "SUCCESS"
            if ok == false || !(rawMsg?.isEmpty ?? true) || hasErrorCode {
                let decodedMsg = Self.decodeNodeMessage(rawMsg) ?? rawCode ?? "合约模拟执行失败"
                throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 模拟转出被拒: \(decodedMsg)"])
            }
        }
        if let tx = json["transaction"] as? [String: Any],
           let retArr = tx["ret"] as? [[String: Any]] {
            for retItem in retArr {
                if let retStatus = retItem["ret"] as? String, retStatus.uppercased() == "FAILED" {
                    throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 合约模拟执行失败 (FAILED)"])
                }
                if let contractRet = retItem["contractRet"] as? String, contractRet.uppercased() != "SUCCESS" {
                    throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 合约模拟返回异常状态: \(contractRet)"])
                }
            }
        }

        // Check if simulation emitted a standard Transfer(address,address,uint256) log event.
        var emittedTransferLog = false
        if let logs = json["logs"] as? [[String: Any]] {
            for log in logs {
                if let topics = log["topics"] as? [String], let first = topics.first {
                    let cleanTopic = first.lowercased().replacingOccurrences(of: "0x", with: "")
                    if cleanTopic == Self.trc20TransferTopicHex {
                        emittedTransferLog = true
                        break
                    }
                }
            }
        }

        if let constArr = json["constant_result"] as? [String],
           let first = constArr.first {
            var trimmed = first.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.hasPrefix("0x") { trimmed.removeFirst(2) }
            // Solidity Error(string) (0x08c379a0) or Panic(uint256) (0x4e487b71) revert payload.
            if trimmed.hasPrefix("08c379a0") || trimmed.hasPrefix("4e487b71") {
                throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 合约模拟返回 Revert 错误负载，已中止转出"])
            }
            // Standard TRC-20 bool return: reject 32 zero bytes UNLESS it is mainnet USDT-TRC20
            // (known non-returning Solidity 0.4.25 quirk) OR a Transfer event log was emitted.
            if trimmed.count == 64, let val = U256(hex: trimmed), val.isZero {
                let contractHex = TRONAddress.hexForm(contract21).lowercased()
                let isKnownZeroReturnUSDT = (contractHex == Self.mainnetTronUsdtHex)
                if !isKnownZeroReturnUSDT && !emittedTransferLog {
                    throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 transfer 模拟返回 false 且未产生 Transfer 事件，已中止转出"])
                }
            }
        }

        guard let energyUsed = (json["energy_used"] as? NSNumber)?.int64Value, energyUsed > 0 else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 能量预估缺少 energy_used 字段"])
        }
        return energyUsed
    }

    /// Simulates a TRC-20 `transfer(address,uint256)` call via `/wallet/triggerconstantcontract`
    /// to detect reverts before signing and obtain the exact `energy_used` (e.g. ~65k vs ~130k for
    /// brand-new/zero-USDT recipients). Fails closed on revert or missing `energy_used`.
    func estimateTRC20Energy(
        contract21: [UInt8],
        ownerRaw21: [UInt8],
        toRaw21: [UInt8],
        amount: U256
    ) async throws -> Int64 {
        let fullData = TronTx.trc20TransferData(toTvm20: Array(toRaw21[1...]), amount: amount)
        let paramHex = Hex.encode(Array(fullData.dropFirst(4))) // 64-byte ABI args without selector
        let body: [String: Any] = [
            "owner_address": Hex.encode(ownerRaw21),
            "contract_address": Hex.encode(contract21),
            "function_selector": "transfer(address,uint256)",
            "parameter": paramHex,
        ]
        let reqData = try JSONSerialization.data(withJSONObject: body)
        let resp = try await HTTP.postJSON(try url("/wallet/triggerconstantcontract"), body: reqData, headers: authHeaders, retryable: true)
        return try Self.parseTRC20EnergySimulation(data: resp, contract21: contract21)
    }

    /// Queries the current TRON chain energy burn price in sun/energy via `/wallet/getchainparameters`.
    /// Cached for 10 minutes; defaults conservatively to 420 sun/energy if unavailable.
    func chainEnergyFeeSun() async -> Int64 {
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = cacheLock.withLock({ cachedEnergyFeeSun }), now - cached.fetchedAt < 600 {
            return cached.value
        }
        do {
            let data = try await HTTP.getJSON(try url("/wallet/getchainparameters"), headers: authHeaders)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let params = json["chainParameter"] as? [[String: Any]] {
                for item in params {
                    if (item["key"] as? String) == "getEnergyFee",
                       let val = (item["value"] as? NSNumber)?.int64Value, val > 0 {
                        cacheLock.withLock { cachedEnergyFeeSun = (val, ProcessInfo.processInfo.systemUptime) }
                        return val
                    }
                }
            }
        } catch {
            // Fall back to conservative mainnet burn rate (420 sun/energy).
        }
        return 420
    }

    /// Latest block reference for TAPOS: `ref_block_bytes` = blockID[6..<8], `ref_block_hash` = blockID[8..<16].
    func latestBlockRef() async throws -> TronTx.RefBlock {
        let data = try await HTTP.getJSON(try url("/wallet/getnowblock"), headers: authHeaders)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let blockIDHex = json["blockID"] as? String else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "区块信息响应解析失败"])
        }
        var hex = blockIDHex
        if hex.hasPrefix("0x") || hex.hasPrefix("0X") { hex.removeFirst(2) }
        guard let idBytes = Hex.decode(hex), let ref = TronTx.RefBlock.fromBlockID(idBytes) else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "blockID 格式无效"])
        }
        return ref
    }

    // MARK: - Broadcast

    /// Broadcasts a signed transaction. Returns the txid reported by the node.
    func broadcast(body: [String: Any], beforeSend: (@MainActor () throws -> Void)? = nil) async throws -> String {
        let data = try JSONSerialization.data(withJSONObject: body)
        let resp = try await HTTP.postJSON(
            try url("/wallet/broadcasttransaction"),
            body: data,
            headers: authHeaders,
            beforeSend: beforeSend
        )
        guard let json = try JSONSerialization.jsonObject(with: resp) as? [String: Any] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "广播响应解析失败"])
        }
        if let result = json["result"] as? Bool, result {
            if let txid = json["txid"] as? String, !txid.isEmpty { return txid }
            if let txID = json["txID"] as? String, !txID.isEmpty { return txID }
            return (body["txID"] as? String) ?? "broadcast-ok"
        }
        if (json["result"] as? Bool) == false || json["code"] != nil || json["message"] != nil {
            let message = Self.decodeNodeMessage(json["message"] as? String)
                ?? (json["code"] as? String) ?? "未知错误"
            let code = json["code"] as? String
            let detail = (code != nil && code != message) ? "\(code!): \(message)" : message
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "广播被拒绝: \(detail)"])
        }
        if let txid = json["txid"] as? String, !txid.isEmpty {
            return txid
        }
        if let txID = json["txID"] as? String, !txID.isEmpty {
            return txID
        }
        throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "广播响应无 txid"])
    }

    /// TRON full nodes often return `message` as hex-encoded ASCII/UTF-8.
    private static func decodeNodeMessage(_ raw: String?) -> String? {
        guard let raw, !raw.isEmpty else { return nil }
        if let bytes = Hex.decode(raw), !bytes.isEmpty,
           let text = String(bytes: bytes, encoding: .utf8),
           text.allSatisfy({ $0.isASCII && ($0 >= " " || $0 == "\n" || $0 == "\t") }) {
            return text
        }
        return raw
    }

    // MARK: - History

    func txHistory(address: String, limit: Int = 15) async throws -> [ExplorerTx] {
        let data = try await HTTP.getJSON(try url("/v1/accounts/\(address)/transactions?limit=\(limit)"), headers: authHeaders)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["data"] as? [[String: Any]] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "历史响应解析失败"])
        }
        var out: [ExplorerTx] = []
        for item in items {
            guard let hash = item["txID"] as? String ?? item["txid"] as? String else { continue }
            var ts: Date?
            if let s = item["timestamp"] as? NSNumber {
                ts = Date(timeIntervalSince1970: s.doubleValue / 1000)
            } else if let s = item["block_timestamp"] as? NSNumber {
                ts = Date(timeIntervalSince1970: s.doubleValue / 1000)
            }
            out.append(ExplorerTx(hash: hash, timestamp: ts, valueDisplay: nil))
        }
        return Array(out.prefix(limit))
    }
}