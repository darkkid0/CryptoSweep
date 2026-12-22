import Foundation

/// Coin price service (CoinGecko-compatible) with caching and optional API key.
final class PriceService {
    struct Quote {
        let cny: Double
        let fetchedAt: Date
    }

    private let lock = NSLock()
    private var cache: [String: Quote] = [:]
    private var lastFailureAt: Date?
    private var providers: ProviderConfig

    init(providers: ProviderConfig) {
        self.providers = providers
    }

    func updateProviders(_ providers: ProviderConfig) {
        lock.withLock {
            let endpointChanged = self.providers.priceApiBase.trimmingCharacters(in: .whitespacesAndNewlines) != providers.priceApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
                || self.providers.priceApiKey.trimmingCharacters(in: .whitespacesAndNewlines) != providers.priceApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            self.providers = providers
            if endpointChanged {
                cache.removeAll()
                lastFailureAt = nil
            }
        }
    }

    /// Maps a token symbol to a CoinGecko id (with optional per-wallet override).
    static func coingeckoID(symbol: String, priceIdOverride: String?) -> String? {
        if let override = priceIdOverride, !override.isEmpty { return override }
        switch symbol.uppercased() {
        case "BTC", "WBTC": return "bitcoin"
        case "ETH", "WETH": return "ethereum"
        case "USDT": return "tether"
        case "USDC": return "usd-coin"
        case "BNB": return "binancecoin"
        case "SOL": return "solana"
        case "XRP": return "ripple"
        case "DOGE": return "dogecoin"
        case "TRX": return "tron"
        case "ADA": return "cardano"
        default: return nil
        }
    }

    /// Returns CNY prices for the requested ids, using cache when fresh.
    /// On fetch failure, stale cached values are returned when available.
    func pricesCNY(ids: [String]) async -> [String: Double] {
        let uniqueIDs = Array(Set(ids.filter { !$0.isEmpty })).sorted()
        guard !uniqueIDs.isEmpty else { return [:] }

        let now = Date()
        let (activeProviders, initialResult, missing, inCooldown): (ProviderConfig, [String: Double], [String], Bool) = lock.withLock {
            let p = self.providers
            let ttl = TimeInterval(p.priceCacheSeconds)
            var res: [String: Double] = [:]
            var miss: [String] = []
            for id in uniqueIDs {
                if let quote = cache[id], now.timeIntervalSince(quote.fetchedAt) < ttl {
                    res[id] = quote.cny
                } else {
                    miss.append(id)
                }
            }
            let coolingDown = self.lastFailureAt.map { now.timeIntervalSince($0) < min(ttl, 60.0) } ?? false
            return (p, res, miss, coolingDown)
        }
        var result = initialResult

        if !missing.isEmpty {
            if inCooldown {
                lock.withLock {
                    for id in missing {
                        if let quote = cache[id] {
                            result[id] = quote.cny
                        }
                    }
                }
                return result
            }
            if let fetched = try? await fetch(ids: missing, providers: activeProviders) {
                lock.withLock {
                    lastFailureAt = nil
                    for (id, price) in fetched {
                        cache[id] = Quote(cny: price, fetchedAt: now)
                        result[id] = price
                    }
                }
            } else {
                // Record failure cooldown and fall back to stale cache for the missing ids.
                lock.withLock {
                    lastFailureAt = Date()
                    for id in missing {
                        if let quote = cache[id] {
                            result[id] = quote.cny
                        }
                    }
                }
            }
        }
        return result
    }

    private func fetch(ids: [String], providers: ProviderConfig) async throws -> [String: Double] {
        let trimmedBase = providers.priceApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBase = trimmedBase.isEmpty ? "https://api.coingecko.com/api/v3" : trimmedBase
        var components = URLComponents(string: effectiveBase.appending("/simple/price"))
        components?.queryItems = [
            URLQueryItem(name: "ids", value: ids.joined(separator: ",")),
            URLQueryItem(name: "vs_currencies", value: "cny"),
        ]
        guard let url = components?.url else {
            throw NSError(domain: "PriceService", code: -1, userInfo: [NSLocalizedDescriptionKey: "价格 API URL 无效"])
        }
        var headers: [String: String] = [:]
        let key = providers.priceApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            let headerName = effectiveBase.lowercased().contains("pro-api.coingecko.com")
                ? "x-cg-pro-api-key"
                : "x-cg-demo-api-key"
            headers[headerName] = key
        }
        let data = try await HTTP.getJSON(url, headers: headers)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] else {
            throw NSError(domain: "PriceService", code: -1, userInfo: [NSLocalizedDescriptionKey: "价格响应解析失败"])
        }
        var out: [String: Double] = [:]
        for (id, value) in json {
            if let cny = value["cny"] as? NSNumber {
                out[id] = cny.doubleValue
            }
        }
        return out
    }
}

private extension String {
    func appending(_ suffix: String) -> String {
        hasSuffix("/") ? String(dropLast()) + suffix : self + suffix
    }
}