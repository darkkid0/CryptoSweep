import Foundation

/// Coin price service (CoinGecko-compatible) with caching and optional API key.
final class PriceService {
    struct Quote {
        let cny: Double?
        let usd: Double?
        let fetchedAt: Date
    }

    private let lock = NSLock()
    private var cache: [String: Quote] = [:]
    private var lastFailureAt: Date?
    private var providers: ProviderConfig
    private var generation: UInt64 = 0

    init(providers: ProviderConfig) {
        self.providers = providers
    }

    func updateProviders(_ providers: ProviderConfig) {
        lock.withLock {
            let endpointChanged = self.providers.priceApiBase.trimmingCharacters(in: .whitespacesAndNewlines) != providers.priceApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
                || self.providers.priceApiKey.trimmingCharacters(in: .whitespacesAndNewlines) != providers.priceApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            self.providers = providers
            if endpointChanged {
                generation &+= 1
                cache.removeAll()
                lastFailureAt = nil
            }
        }
    }

    /// Synchronous read-only lookup of currently cached quotes (used for instant fiat switching).
    func cachedPrices(ids: [String], fiat: FiatCurrency) -> [String: Double] {
        lock.withLock {
            var res: [String: Double] = [:]
            for id in ids where !id.isEmpty {
                if let quote = cache[id], let val = (fiat == .usd ? quote.usd : quote.cny) {
                    res[id] = val
                }
            }
            return res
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
        case "POL", "MATIC": return "polygon-ecosystem-token"
        case "SOL": return "solana"
        case "XRP": return "ripple"
        case "DOGE": return "dogecoin"
        case "TRX": return "tron"
        case "ADA": return "cardano"
        default: return nil
        }
    }

    /// Returns prices in the requested fiat currency (`CNY` or `USD`), caching both currencies
    /// from a single CoinGecko request so switching fiat currency in Settings is instant.
    func prices(ids: [String], fiat: FiatCurrency) async -> [String: Double] {
        let uniqueIDs = Array(Set(ids.filter { !$0.isEmpty })).sorted()
        guard !uniqueIDs.isEmpty else { return [:] }

        let now = Date()
        let (activeProviders, startGen, initialResult, missing, inCooldown): (ProviderConfig, UInt64, [String: Double], [String], Bool) = lock.withLock {
            let p = self.providers
            let ttl = TimeInterval(p.priceCacheSeconds)
            var res: [String: Double] = [:]
            var miss: [String] = []
            for id in uniqueIDs {
                if let quote = cache[id], now.timeIntervalSince(quote.fetchedAt) < ttl {
                    if let val = (fiat == .usd ? quote.usd : quote.cny) {
                        res[id] = val
                    } else {
                        miss.append(id)
                    }
                } else {
                    miss.append(id)
                }
            }
            let coolingDown = self.lastFailureAt.map { now.timeIntervalSince($0) < min(ttl, 60.0) } ?? false
            return (p, self.generation, res, miss, coolingDown)
        }
        var result = initialResult

        if !missing.isEmpty {
            if inCooldown {
                lock.withLock {
                    for id in missing {
                        if let quote = cache[id], let val = (fiat == .usd ? quote.usd : quote.cny) {
                            result[id] = val
                        }
                    }
                }
                return result
            }
            do {
                let fetched = try await fetch(ids: missing, providers: activeProviders)
                let fetchedAt = Date()
                lock.withLock {
                    guard self.generation == startGen else { return }
                    lastFailureAt = nil
                    for (id, pair) in fetched {
                        let quote = Quote(cny: pair.cny, usd: pair.usd, fetchedAt: fetchedAt)
                        cache[id] = quote
                        if let val = (fiat == .usd ? quote.usd : quote.cny) {
                            result[id] = val
                        }
                    }
                }
            } catch is CancellationError {
                lock.withLock {
                    for id in missing {
                        if let quote = cache[id], let val = (fiat == .usd ? quote.usd : quote.cny) {
                            result[id] = val
                        }
                    }
                }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                lock.withLock {
                    for id in missing {
                        if let quote = cache[id], let val = (fiat == .usd ? quote.usd : quote.cny) {
                            result[id] = val
                        }
                    }
                }
            } catch let nsErr as NSError where nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                lock.withLock {
                    for id in missing {
                        if let quote = cache[id], let val = (fiat == .usd ? quote.usd : quote.cny) {
                            result[id] = val
                        }
                    }
                }
            } catch {
                lock.withLock {
                    guard self.generation == startGen else { return }
                    lastFailureAt = Date()
                    for id in missing {
                        if let quote = cache[id], let val = (fiat == .usd ? quote.usd : quote.cny) {
                            result[id] = val
                        }
                    }
                }
            }
        }
        return result
    }

    /// Returns CNY prices for the requested ids, using cache when fresh.
    /// On fetch failure, stale cached values are returned when available.
    func pricesCNY(ids: [String]) async -> [String: Double] {
        await prices(ids: ids, fiat: .cny)
    }

    private func fetch(ids: [String], providers: ProviderConfig) async throws -> [String: (cny: Double?, usd: Double?)] {
        let trimmedBase = providers.priceApiBase.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBase = trimmedBase.isEmpty ? "https://api.coingecko.com/api/v3" : trimmedBase
        var components = URLComponents(string: effectiveBase.appending("/simple/price"))
        components?.queryItems = [
            URLQueryItem(name: "ids", value: ids.joined(separator: ",")),
            URLQueryItem(name: "vs_currencies", value: "cny,usd"),
        ]
        guard let url = components?.url else {
            throw NSError(domain: "PriceService", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.price.invalid_url")])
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
            throw NSError(domain: "PriceService", code: -1, userInfo: [NSLocalizedDescriptionKey: L("api.price.parse_failed")])
        }
        var out: [String: (cny: Double?, usd: Double?)] = [:]
        for (id, value) in json {
            let cny = (value["cny"] as? NSNumber)?.doubleValue
            let usd = (value["usd"] as? NSNumber)?.doubleValue
            if cny != nil || usd != nil {
                out[id] = (cny: cny, usd: usd)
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