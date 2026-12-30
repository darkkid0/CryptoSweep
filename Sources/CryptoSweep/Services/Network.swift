import Foundation

/// Per-host request pacing and cooldown tracker shared across all chain and price API clients.
/// Uses monotonic uptime (`systemUptime`), re-checks 429 cooldowns after waking, and releases
/// reserved slots on task cancellation so siblings are never stalled.
actor HostRateLimiter {
    static let shared = HostRateLimiter()

    private var nextAllowedAt: [String: TimeInterval] = [:]
    private var cooldownUntil: [String: TimeInterval] = [:]

    func acquire(url: URL, headers: [String: String]) async throws {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return }
        let minInterval = Self.minInterval(forHost: host, headers: headers)
        while true {
            try Task.checkCancellation()
            let now = ProcessInfo.processInfo.systemUptime
            let cooldown = cooldownUntil[host] ?? 0
            if cooldown > now {
                let wait = cooldown - now
                try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                continue
            }
            let nextAllowed = nextAllowedAt[host] ?? 0
            if nextAllowed > now {
                let wait = nextAllowed - now
                let mySlotEnd = nextAllowed + minInterval
                nextAllowedAt[host] = mySlotEnd
                do {
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                } catch {
                    // Only release our reserved slot if no later waiter has queued behind us,
                    // preventing wake-time collisions with already-queued tasks.
                    if nextAllowedAt[host] == mySlotEnd {
                        let afterCancel = ProcessInfo.processInfo.systemUptime
                        nextAllowedAt[host] = max(afterCancel, nextAllowed)
                    }
                    throw error
                }
                let afterWake = ProcessInfo.processInfo.systemUptime
                if (cooldownUntil[host] ?? 0) > afterWake {
                    continue
                }
                return
            }
            nextAllowedAt[host] = now + minInterval
            return
        }
    }

    func backoff(url: URL, wait: TimeInterval) {
        guard let host = url.host?.lowercased(), !host.isEmpty else { return }
        let clampedWait = min(max(wait, 0.5), 60.0)
        let until = ProcessInfo.processInfo.systemUptime + clampedWait
        if until > (cooldownUntil[host] ?? 0) {
            cooldownUntil[host] = until
        }
        if until > (nextAllowedAt[host] ?? 0) {
            nextAllowedAt[host] = until
        }
    }

    static func minInterval(forHost host: String, headers: [String: String]) -> TimeInterval {
        let lower = host.lowercased()
        let hasKey: (String) -> Bool = { name in
            headers.contains { $0.key.caseInsensitiveCompare(name) == .orderedSame && !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        if lower.contains("trongrid") {
            return hasKey("TRON-PRO-API-KEY") ? 0.35 : 1.2
        }
        if lower.contains("coingecko") {
            return (hasKey("x-cg-pro-api-key") || hasKey("x-cg-demo-api-key")) ? 0.5 : 2.0
        }
        if lower.contains("mempool.space") || lower.contains("blockstream.info") {
            return 0.5
        }
        if lower.contains("blockscout") {
            return 0.8
        }
        if lower.contains("etherscan") {
            return 0.35
        }
        return 0.25
    }

    /// Parses numeric `Retry-After` header seconds (clamped to `1...12`s for interactive responsiveness).
    static func parseRetryAfter(_ raw: String?) -> TimeInterval? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if let secs = Double(raw), secs.isFinite, secs > 0 {
            return min(max(secs, 1.0), 12.0)
        }
        return nil
    }
}

/// Small HTTP/JSON-RPC helpers shared by the chain services.
enum HTTP {
    static let userAgent = "CryptoSweep/1.0"
    private static let retryableStatusCodes: Set<Int> = [429, 502, 503, 504]
    private static let retryableURLErrorCodes: Set<URLError.Code> = [
        .cannotFindHost,
        .dnsLookupFailed,
        .timedOut,
        .networkConnectionLost,
        .cannotConnectToHost,
        .resourceUnavailable,
    ]

    static func isRetryableURLError(_ error: Error) -> Bool {
        if let urlErr = error as? URLError {
            return retryableURLErrorCodes.contains(urlErr.code)
        }
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain {
            return retryableURLErrorCodes.contains(URLError.Code(rawValue: nsErr.code))
        }
        return false
    }

    static func formatNetworkError(_ error: Error, url: URL) -> NSError {
        let host = url.host ?? url.absoluteString
        let nsErr = error as NSError
        if nsErr.domain == NSURLErrorDomain || error is URLError {
            let desc = error.localizedDescription
            return NSError(domain: nsErr.domain, code: nsErr.code,
                           userInfo: [NSLocalizedDescriptionKey: "[\(host)] \(desc)"])
        }
        return nsErr
    }

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.timeoutIntervalForResource = 35
        config.httpAdditionalHeaders = ["User-Agent": userAgent, "Accept": "application/json"]
        return URLSession(configuration: config)
    }()

    static func getJSON(_ url: URL, headers: [String: String] = [:], maxRetries: Int = 2) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        return try await execute(request: request, url: url, headers: headers, maxRetries: maxRetries)
    }

    /// Sends a POST request. Only pass `retryable: true` for idempotent read-only calls (never broadcasts!).
    /// `beforeSend`, when provided, is invoked immediately AFTER `HostRateLimiter.acquire` completes
    /// and immediately BEFORE the HTTP request hits the wire (closes post-sign rate-limit TOCTOU windows).
    static func postJSON(
        _ url: URL,
        body: Data,
        headers: [String: String] = [:],
        retryable: Bool = false,
        maxRetries: Int = 2,
        beforeSend: (@MainActor () throws -> Void)? = nil
    ) async throws -> Data {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { request.setValue(v, forHTTPHeaderField: k) }
        return try await execute(
            request: request,
            url: url,
            headers: headers,
            maxRetries: retryable ? maxRetries : 0,
            beforeSend: beforeSend
        )
    }

    private static func execute(
        request: URLRequest,
        url: URL,
        headers: [String: String],
        maxRetries: Int,
        beforeSend: (@MainActor () throws -> Void)? = nil
    ) async throws -> Data {
        var attempt = 0
        let host = url.host ?? url.absoluteString
        while true {
            try await HostRateLimiter.shared.acquire(url: url, headers: headers)
            try Task.checkCancellation()
            if let beforeSend {
                try await beforeSend()
            }
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch is CancellationError {
                throw CancellationError()
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                throw CancellationError()
            } catch {
                let ns = error as NSError
                if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled {
                    throw CancellationError()
                }
                if attempt < maxRetries, isRetryableURLError(error) {
                    let wait = min(1.2 * pow(2.0, Double(attempt)), 5.0)
                    await HostRateLimiter.shared.backoff(url: url, wait: wait)
                    attempt += 1
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
                throw formatNetworkError(error, url: url)
            }
            guard let http = response as? HTTPURLResponse else {
                throw NSError(domain: "HTTP", code: -1, userInfo: [NSLocalizedDescriptionKey: L("net.err.invalid_response", host)])
            }
            if (200..<300).contains(http.statusCode) {
                return data
            }

            if http.statusCode == 429 || retryableStatusCodes.contains(http.statusCode) {
                let retryAfter = HostRateLimiter.parseRetryAfter(http.value(forHTTPHeaderField: "Retry-After"))
                let fallbackDelay: TimeInterval = (http.statusCode == 429)
                    ? (1.6 * pow(2.0, Double(attempt)))
                    : (0.8 * pow(2.0, Double(attempt)))
                let wait = retryAfter ?? min(fallbackDelay, 8.0)
                await HostRateLimiter.shared.backoff(url: url, wait: wait)

                if attempt < maxRetries {
                    attempt += 1
                    try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    continue
                }
            }

            let snippet = String(data: data.prefix(200), encoding: .utf8) ?? ""
            let message: String
            if http.statusCode == 429 {
                message = L("net.err.http_429", host)
            } else {
                message = "[\(host)] HTTP \(http.statusCode): \(snippet)"
            }
            throw NSError(domain: "HTTP", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: message])
        }
    }
}

/// Minimal JSON-RPC 2.0 client (Ethereum JSON-RPC).
struct JsonRpc {
    private static let nonRetryableMethods: Set<String> = ["eth_sendRawTransaction"]

    static func call(
        _ url: URL,
        method: String,
        params: [Any] = [],
        headers: [String: String] = [:],
        beforeSend: (@MainActor () throws -> Void)? = nil
    ) async throws -> Any {
        let body: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": method,
            "params": params,
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let isReadOnly = !nonRetryableMethods.contains(method)
        let response = try await HTTP.postJSON(
            url,
            body: data,
            headers: headers,
            retryable: isReadOnly,
            beforeSend: beforeSend
        )
        guard let json = try JSONSerialization.jsonObject(with: response) as? [String: Any] else {
            throw NSError(domain: "JsonRpc", code: -1, userInfo: [NSLocalizedDescriptionKey: L("net.err.rpc_parse_failed")])
        }
        if let error = json["error"] as? [String: Any] {
            let message = error["message"] as? String ?? L("net.err.unknown")
            throw NSError(domain: "JsonRpc", code: error["code"] as? Int ?? -1,
                          userInfo: [NSLocalizedDescriptionKey: L("net.err.rpc_error", message)])
        }
        guard let result = json["result"], !(result is NSNull) else {
            throw NSError(domain: "JsonRpc", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: L("net.err.rpc_missing_result")])
        }
        return result
    }
}

/// Hex helpers for JSON-RPC / explorer payloads.
enum HexUtil {
    static func uintFromHex(_ any: Any) -> UInt64? {
        guard let s = any as? String else { return nil }
        var t = s
        if t.hasPrefix("0x") || t.hasPrefix("0X") { t.removeFirst(2) }
        return UInt64(t, radix: 16)
    }

    static func u256FromHex(_ any: Any) -> U256? {
        guard let s = any as? String else { return nil }
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("0x") || t.hasPrefix("0X") { t.removeFirst(2) }
        guard !t.isEmpty else { return nil }
        return U256(hex: t)
    }

    /// Encodes a `U256` per the Ethereum JSON-RPC `QUANTITY` specification:
    /// `"0x0"` for zero, or `"0x"` followed by lowercase hex with NO leading zeros (`"0x1"`, `"0xde0b..."`).
    static func quantityHex(_ value: U256) -> String {
        if value.isZero { return "0x0" }
        let raw = Hex.encode(value.minimalBE)
        let stripped = raw.drop(while: { $0 == "0" })
        return "0x" + (stripped.isEmpty ? "0" : String(stripped))
    }
}
