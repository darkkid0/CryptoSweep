import Foundation

/// TRON full-node client (TRONGrid-compatible REST API).
final class TronApi {
    private let base: String
    private let apiKey: String

    init(base: String, apiKey: String = "") {
        let trimmed = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = trimmed.isEmpty ? "https://api.trongrid.io" : trimmed
        self.base = effective.hasSuffix("/") ? String(effective.dropLast()) : effective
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
        guard let json = try JSONSerialization.jsonObject(with: resp) as? [String: Any] else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额响应解析失败"])
        }
        if let resultDict = json["result"] as? [String: Any],
           let ok = resultDict["result"] as? Bool, !ok {
            let msg = Self.decodeNodeMessage(resultDict["message"] as? String)
                ?? (resultDict["code"] as? String) ?? "未知错误"
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额查询失败: \(msg)"])
        }
        guard let constantResult = json["constant_result"] as? [String],
              let first = constantResult.first else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额响应缺少 constant_result"])
        }
        var hex = first.trimmingCharacters(in: .whitespacesAndNewlines)
        if hex.hasPrefix("0x") || hex.hasPrefix("0X") { hex.removeFirst(2) }
        if hex.isEmpty { return .zero }
        guard let value = U256(hex: hex) else {
            throw NSError(domain: "TronApi", code: -1, userInfo: [NSLocalizedDescriptionKey: "TRC20 余额数值解析失败"])
        }
        return value
    }

    // MARK: - Block reference

    struct AccountResource: Equatable {
        let energyLimit: Int64
        let energyUsed: Int64
        let freeNetLimit: Int64
        let freeNetUsed: Int64
        let netLimit: Int64
        let netUsed: Int64

        var energyAvailable: Int64 { max(0, energyLimit - energyUsed) }
        var bandwidthAvailable: Int64 { max(0, freeNetLimit - freeNetUsed) + max(0, netLimit - netUsed) }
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
            (json[key] as? NSNumber)?.int64Value ?? 0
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
    func broadcast(body: [String: Any]) async throws -> String {
        let data = try JSONSerialization.data(withJSONObject: body)
        let resp = try await HTTP.postJSON(try url("/wallet/broadcasttransaction"), body: data, headers: authHeaders)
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