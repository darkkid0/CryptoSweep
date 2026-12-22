import Foundation
import UserNotifications
import AppKit

// MARK: - Wallet runtime state

enum WalletStatus: String {
    case idle       // normal, below threshold
    case ready      // threshold reached (sweep disabled or waiting)
    case sweeping
    case error
    case queryOnly  // no private key — monitoring only
    case disabled
}

struct WalletRuntime {
    let configID: String
    var resolved: ResolvedWallet
    var balanceDisplay: Double = 0
    var balanceRaw: U256 = .zero
    var priceCNY: Double? = nil
    var valueCNY: Double? = nil
    /// Additional non-primary assets discovered on the same address (e.g. USDT-TRC20 on a TRX wallet).
    /// Included in portfolio totalCNY (deduplicated) without affecting threshold/sweep targeting.
    var extraHoldings: [TokenHolding] = []
    var unpricedTokens: [UnpricedTokenItem] = []
    var unpricedTokenCount: Int { unpricedTokens.count }
    var lastChecked: Date? = nil
    var lastError: String? = nil
    var status: WalletStatus = .idle
    var consecutiveTriggers: Int = 0
    var lastSweepTx: String? = nil
    var lastSweepAt: Date? = nil
    var history: [ExplorerTx] = []
    var historyLoaded = false
    var historyLoading = false

    var config: WalletConfig { resolved.config }
    var displayName: String {
        config.name.isEmpty ? String(resolved.address.prefix(10)) + "…" : config.name
    }
    var decimals: Int {
        switch config.chain {
        case .btc: return 8
        case .eth: return 18
        case .tron: return 6
        case .erc20: return config.token?.decimals ?? 18
        case .trc20: return config.token?.decimals ?? 6
        }
    }

    var thresholdRaw: U256? {
        guard config.threshold > 0 else { return nil }
        return U256.fromDisplay(config.threshold, decimals: decimals)
    }

    /// Exact threshold comparison in raw base units (avoids Double rounding mismatches).
    /// In `.excess` mode, balance must be strictly greater than threshold so equal
    /// balance does not repeatedly trigger alerts and fail with "低于保留阈值".
    var isAboveThreshold: Bool {
        guard config.threshold > 0 else { return false }
        if let rawThresh = thresholdRaw {
            return config.sweepMode == .excess ? (balanceRaw > rawThresh) : (balanceRaw >= rawThresh)
        }
        return config.sweepMode == .excess ? (balanceDisplay > config.threshold) : (balanceDisplay >= config.threshold)
    }

    var balanceText: String {
        String(format: "%.8g", balanceDisplay) + " " + resolved.symbol
    }

    var baseChain: Chain { WalletGenerator.baseChain(for: config.chain) }

    var primaryContractKey: String {
        switch config.chain {
        case .btc, .eth, .tron: return ""
        case .erc20, .trc20: return config.token?.contract.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        }
    }

    var extraValueCNY: Double {
        extraHoldings.reduce(0.0) { $0 + ($1.valueCNY ?? 0) }
    }

    var combinedValueCNY: Double {
        (valueCNY ?? 0) + extraValueCNY
    }
}

// MARK: - Manual transfer models & eligibility

struct TransferAsset: Identifiable, Equatable {
    let id: String              // "native" or lowercased contract
    let baseChain: Chain        // .btc, .eth, .tron
    let symbol: String
    let contract: String        // "" for native; case-preserved contract for tokens
    let decimals: Int
    let balanceRaw: U256
    let balanceDisplay: Double
    let priceCNY: Double?
    let isNative: Bool
    let isKnown: Bool

    var balanceText: String {
        String(format: "%.8g", balanceDisplay) + " " + symbol
    }
}

enum TransferEligibility: Equatable {
    case available(warning: String?)
    case unavailable(reason: String)

    var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    var reason: String? {
        if case .unavailable(let r) = self { return r }
        return nil
    }

    var warning: String? {
        if case .available(let w) = self { return w }
        return nil
    }
}

enum TransferAmountMode: Equatable {
    case all
    case exact(U256)
}

struct TransferOutcome: Equatable {
    let txid: String
    let dryRun: Bool
    let sentAmountText: String
    let recipient: String
}

// MARK: - Notifications

@MainActor
final class Notifier {
    static let shared = Notifier()
    private var permissionRequested = false

    func requestIfNeeded(enabled: Bool) async {
        guard enabled, !permissionRequested else { return }
        permissionRequested = true
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func notify(title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
}

// MARK: - Monitor engine

@MainActor
final class MonitorEngine {
    private(set) var config: AppConfig
    private var runtimesByID: [String: WalletRuntime] = [:]
    private var loopTask: Task<Void, Never>?
    private var totalTriggerNotified = false
    private var isTicking = false
    private var pendingTick = false
    private var sweepingIDs: Set<String> = []
    private var configRevision = 0
    /// Short-lived cross-tick TRON account overview cache so adding/editing a second wallet
    /// shortly after startup does not immediately re-query already fresh addresses.
    private var recentTronOverviews: [String: (overview: TronApi.AccountOverview, fetchedAt: Date)] = [:]
    private let tronOverviewReuseTTL: TimeInterval = 15.0
    private var blockscoutCooldownUntil: Date?

    let priceService: PriceService
    let eventLog: EventLog
    private var btcApi: BtcApi
    private var ethApi: EthApi
    private var explorerApi: ExplorerApi
    private var tronApi: TronApi

    /// Called on the main actor whenever runtime state changes (for UI refresh).
    var onStateChange: (() -> Void)?

    /// Called when the engine modifies the config itself (e.g. auto-generated wallets).
    var onConfigChange: (() -> Void)?

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    private static let shortTimestamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        return f
    }()

    init(config: AppConfig, eventLog: EventLog) {
        self.config = config
        self.eventLog = eventLog
        self.priceService = PriceService(providers: config.providers)
        self.btcApi = BtcApi(base: config.providers.btcApiBase)
        self.ethApi = EthApi(rpc: config.providers.ethRpc, chainIdOverride: config.providers.ethChainId)
        self.explorerApi = ExplorerApi(explorerApiKey: config.providers.explorerApiKey)
        self.tronApi = TronApi(base: config.providers.tronApiBase, apiKey: config.providers.tronApiKey)
        rebuildRuntimes()
    }

    // MARK: - State access

    var runtimes: [WalletRuntime] {
        config.wallets.compactMap { runtimesByID[$0.id] }
    }

    var totalCNY: Double {
        Self.computeTotalCNY(runtimes: runtimes)
    }

    /// Computes total portfolio CNY across all enabled wallets' primary and discovered extra holdings,
    /// deduplicated by `(baseChain, address, contract)` so monitoring both TRX and USDT-TRC20 on the
    /// same address never double-counts.
    static nonisolated func computeTotalCNY(runtimes: [WalletRuntime]) -> Double {
        var assetValues: [String: Double] = [:]
        for rt in runtimes where rt.config.enabled {
            let primaryKey = TokenCatalog.portfolioAssetKey(
                baseChain: rt.baseChain,
                address: rt.resolved.address,
                contract: rt.primaryContractKey
            )
            if let v = rt.valueCNY {
                if rt.lastError == nil || assetValues[primaryKey] == nil {
                    assetValues[primaryKey] = v
                }
            }
            for holding in rt.extraHoldings {
                let extraKey = TokenCatalog.portfolioAssetKey(
                    baseChain: rt.baseChain,
                    address: rt.resolved.address,
                    contract: holding.contract
                )
                if let v = holding.valueCNY, assetValues[extraKey] == nil {
                    assetValues[extraKey] = v
                }
            }
        }
        return assetValues.values.reduce(0.0, +)
    }

    // MARK: - Lifecycle

    func start() {
        guard loopTask == nil else { return }
        eventLog.log("info", "监测引擎启动（间隔 \(config.settings.clampedInterval)s，钱包 \(config.wallets.count) 个）")
        loopTask = Task { [weak self] in
            await self?.loop()
        }
        Task { await Notifier.shared.requestIfNeeded(enabled: config.settings.notifyEnabled) }
        Task { await tick() } // initial refresh
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        eventLog.log("info", "监测引擎停止")
    }

    private func loop() async {
        while !Task.isCancelled {
            let interval = UInt64(config.settings.clampedInterval) * 1_000_000_000
            try? await Task.sleep(nanoseconds: interval)
            if Task.isCancelled { break }
            await tick()
        }
    }

    private func restartLoop() {
        guard loopTask != nil else { return }
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            await self?.loop()
        }
    }

    /// Apply a new config (external file change or UI edit). Resets per-wallet
    /// cached balance/history when identity fields (chain/address/token) change,
    /// and only triggers an immediate balance tick when network/wallet data actually changed.
    func refreshConfig(_ newConfig: AppConfig) {
        let oldConfig = self.config
        let sanitized = newConfig.sanitized()
        let oldWalletMap = Dictionary(uniqueKeysWithValues: oldConfig.wallets.map { ($0.id, $0) })

        let endpointProvidersChanged =
            oldConfig.providers.btcApiBase != sanitized.providers.btcApiBase ||
            oldConfig.providers.ethRpc != sanitized.providers.ethRpc ||
            oldConfig.providers.ethChainId != sanitized.providers.ethChainId ||
            oldConfig.providers.explorerApiKey != sanitized.providers.explorerApiKey ||
            oldConfig.providers.tronApiBase != sanitized.providers.tronApiBase ||
            oldConfig.providers.tronApiKey != sanitized.providers.tronApiKey
        let priceProviderChanged =
            oldConfig.providers.priceApiBase != sanitized.providers.priceApiBase ||
            oldConfig.providers.priceApiKey != sanitized.providers.priceApiKey
        let testnetChanged = oldConfig.settings.testnet != sanitized.settings.testnet
        let intervalChanged = oldConfig.settings.clampedInterval != sanitized.settings.clampedInterval

        let needsWalletRefresh = sanitized.wallets.contains { wallet in
            guard wallet.enabled else { return false }
            guard let old = oldWalletMap[wallet.id] else { return true } // newly added
            if !old.enabled { return true } // newly enabled
            return old.chain != wallet.chain ||
                old.mnemonic != wallet.mnemonic ||
                old.mnemonicPassphrase != wallet.mnemonicPassphrase ||
                old.xprv != wallet.xprv ||
                old.privateKey != wallet.privateKey ||
                old.derivationPath != wallet.derivationPath ||
                old.addressOverride != wallet.addressOverride ||
                old.btcAddressType != wallet.btcAddressType ||
                old.token?.contract.lowercased() != wallet.token?.contract.lowercased() ||
                old.token?.decimals != wallet.token?.decimals ||
                old.priceId != wallet.priceId
        }

        if oldConfig.providers.tronApiBase != sanitized.providers.tronApiBase ||
            oldConfig.providers.tronApiKey != sanitized.providers.tronApiKey {
            recentTronOverviews.removeAll()
        }

        self.config = sanitized
        configRevision += 1
        priceService.updateProviders(self.config.providers)
        btcApi = BtcApi(base: self.config.providers.btcApiBase)
        ethApi = EthApi(rpc: self.config.providers.ethRpc, chainIdOverride: self.config.providers.ethChainId)
        explorerApi = ExplorerApi(explorerApiKey: self.config.providers.explorerApiKey)
        tronApi = TronApi(base: self.config.providers.tronApiBase, apiKey: self.config.providers.tronApiKey)
        rebuildRuntimes()
        if intervalChanged {
            restartLoop()
        }
        onStateChange?()
        if endpointProvidersChanged || priceProviderChanged || testnetChanged || needsWalletRefresh {
            Task { await tick() }
        }
    }

    private func rebuildRuntimes() {
        var new: [String: WalletRuntime] = [:]
        for wallet in config.wallets {
            let resolved = WalletResolver.resolve(wallet, testnet: config.settings.testnet)
            if var existing = runtimesByID[wallet.id] {
                let identityChanged = existing.config.chain != wallet.chain
                    || existing.resolved.address != resolved.address
                    || existing.resolved.btcType != resolved.btcType
                    || existing.resolved.btcCompressed != resolved.btcCompressed
                    || existing.config.token?.contract.lowercased() != wallet.token?.contract.lowercased()
                    || existing.config.token?.decimals != wallet.token?.decimals
                    || existing.resolved.error != resolved.error
                if identityChanged {
                    var fresh = WalletRuntime(configID: wallet.id, resolved: resolved)
                    fresh.lastSweepTx = existing.config.chain == wallet.chain && existing.resolved.address == resolved.address ? existing.lastSweepTx : nil
                    fresh.lastSweepAt = existing.config.chain == wallet.chain && existing.resolved.address == resolved.address ? existing.lastSweepAt : nil
                    if resolved.error != nil {
                        fresh.status = .error
                        fresh.lastError = resolved.error
                    } else if !wallet.enabled {
                        fresh.status = .disabled
                    } else if wallet.isQueryOnly {
                        fresh.status = .queryOnly
                    }
                    new[wallet.id] = fresh
                } else {
                    existing.resolved = resolved
                    if !wallet.enabled {
                        existing.status = .disabled
                    } else if wallet.isQueryOnly && existing.status != .error {
                        existing.status = .queryOnly
                    } else if existing.status == .disabled {
                        existing.status = existing.isAboveThreshold ? .ready : .idle
                    }
                    if existing.config.threshold != wallet.threshold {
                        existing.consecutiveTriggers = 0
                    }
                    new[wallet.id] = existing
                }
            } else {
                var rt = WalletRuntime(configID: wallet.id, resolved: resolved)
                if resolved.error != nil {
                    rt.status = .error
                    rt.lastError = resolved.error
                    eventLog.log("error", "钱包「\(wallet.name)」解析失败: \(resolved.error ?? "")")
                } else if !wallet.enabled {
                    rt.status = .disabled
                } else if wallet.isQueryOnly {
                    rt.status = .queryOnly
                }
                new[wallet.id] = rt
            }
        }
        runtimesByID = new
    }

    // MARK: - Refresh cycle

    func refreshNow() async {
        // Explicit user refresh should not reuse short cross-tick TRON snapshots.
        recentTronOverviews.removeAll()
        await tick()
    }

    /// Runs a single balance + price discovery pass and returns the resulting runtimes and deduplicated total CNY.
    func runReadOnlySnapshot() async -> ([WalletRuntime], Double) {
        recentTronOverviews.removeAll()
        await tick()
        return (runtimes, totalCNY)
    }

    func tick() async {
        if isTicking {
            pendingTick = true
            return
        }
        isTicking = true
        defer { isTicking = false }

        repeat {
            pendingTick = false
            await runSingleTick()
        } while pendingTick && !Task.isCancelled
    }

    private func runSingleTick() async {
        guard !config.wallets.isEmpty else {
            onStateChange?()
            return
        }

        // Phase 1: refresh primary balances + discover other token holdings on each address first,
        // so sweep decisions see fresh data and all CoinGecko IDs can be fetched in a single batch.
        // Share per-address account overviews within this tick to avoid duplicate API calls / 429s.
        var tronOverviewCache: [String: TronApi.AccountOverview] = [:]
        var ethTokenCache: [String: [BlockscoutTokenBalance]] = [:]
        let snapshotIDs = config.wallets.map(\.id)
        for id in snapshotIDs {
            guard var rt = runtimesByID[id] else { continue }
            if !rt.config.enabled {
                rt.status = .disabled
                runtimesByID[id] = rt
                continue
            }
            if rt.resolved.error != nil {
                rt.status = .error
                rt.lastError = rt.resolved.error
                runtimesByID[id] = rt
                continue
            }
            await updateBalance(walletID: id, tronOverviewCache: &tronOverviewCache, ethTokenCache: &ethTokenCache)
        }

        // Phase 1b: batch-fetch CoinGecko CNY quotes for primary assets + verified extra holdings.
        var priceIDs: Set<String> = []
        var needsTetherFX = false
        for id in snapshotIDs {
            guard let rt = runtimesByID[id], rt.config.enabled, rt.resolved.error == nil else { continue }
            if let pid = priceID(for: rt) { priceIDs.insert(pid) }
            for holding in rt.extraHoldings {
                if let pid = holding.priceId, !pid.isEmpty {
                    priceIDs.insert(pid)
                } else if holding.usdPrice != nil {
                    needsTetherFX = true
                }
            }
        }
        if needsTetherFX { priceIDs.insert("tether") }
        let prices = await priceService.pricesCNY(ids: Array(priceIDs))
        let tetherCNY = prices["tether"]

        // Phase 1c: apply prices to primary assets (skipping errored wallets) and discovered extra holdings.
        for id in snapshotIDs {
            guard var rt = runtimesByID[id], rt.config.enabled, rt.resolved.error == nil else { continue }
            if rt.lastError == nil, rt.lastChecked != nil, let pid = priceID(for: rt), let price = prices[pid] {
                rt.priceCNY = price
                rt.valueCNY = rt.balanceDisplay * price
            }
            if !rt.extraHoldings.isEmpty {
                for i in rt.extraHoldings.indices {
                    let h = rt.extraHoldings[i]
                    if let pid = h.priceId, !pid.isEmpty, let p = prices[pid] {
                        rt.extraHoldings[i].priceCNY = p
                        rt.extraHoldings[i].valueCNY = h.balanceDisplay * p
                    } else if let usd = h.usdPrice, let fx = tetherCNY {
                        let cnyRate = usd * fx
                        rt.extraHoldings[i].priceCNY = cnyRate
                        rt.extraHoldings[i].valueCNY = h.balanceDisplay * cnyRate
                    }
                }
            }
            runtimesByID[id] = rt
        }

        // Phase 2: evaluate thresholds and sweep (strictly against primary asset).
        for id in snapshotIDs {
            await evaluateAndMaybeSweep(walletID: id)
        }

        checkTotalValueTrigger()
        onStateChange?()
    }

    private func priceID(for rt: WalletRuntime) -> String? {
        switch rt.config.chain {
        case .btc:
            return PriceService.coingeckoID(symbol: "BTC", priceIdOverride: rt.config.priceId.isEmpty ? nil : rt.config.priceId)
        case .eth:
            return PriceService.coingeckoID(symbol: "ETH", priceIdOverride: rt.config.priceId.isEmpty ? nil : rt.config.priceId)
        case .tron:
            return PriceService.coingeckoID(symbol: "TRX", priceIdOverride: rt.config.priceId.isEmpty ? nil : rt.config.priceId)
        case .erc20, .trc20:
            let token = rt.config.token
            let override = !rt.config.priceId.isEmpty ? rt.config.priceId
                : (token?.priceId.isEmpty == false ? token?.priceId : nil)
            return PriceService.coingeckoID(symbol: token?.symbol ?? "", priceIdOverride: override)
        }
    }

    private func decimals(for rt: WalletRuntime) -> Int {
        switch rt.config.chain {
        case .btc: return 8
        case .eth: return 18
        case .tron: return 6
        case .erc20: return rt.config.token?.decimals ?? 18
        case .trc20: return rt.config.token?.decimals ?? 6
        }
    }

    private func updateBalance(
        walletID: String,
        tronOverviewCache: inout [String: TronApi.AccountOverview],
        ethTokenCache: inout [String: [BlockscoutTokenBalance]]
    ) async {
        guard let initial = runtimesByID[walletID] else { return }
        let startRevision = configRevision
        let previousRaw = initial.balanceRaw
        let hadBaseline = initial.lastChecked != nil
        let targetAddress = initial.resolved.address
        let chain = initial.config.chain
        do {
            let newRaw: U256
            let newDisplay: Double
            var discoveredExtras: [TokenHolding] = []
            var discoveredUnpriced: [UnpricedTokenItem] = []

            switch chain {
            case .btc:
                let utxos = try await btcApi.utxos(address: targetAddress)
                var total: U256 = .zero
                for u in utxos { total = total.adding(U256(u.valueSats)) }
                newRaw = total
                newDisplay = u256ToDouble(total, decimals: 8)
            case .eth:
                guard let addr = initial.resolved.ethAddress else { throw engineError("缺少 ETH 地址") }
                let wei = try await ethApi.balance(address: addr)
                newRaw = wei
                newDisplay = u256ToDouble(wei, decimals: 18)
                let (extras, unknown) = await fetchEthExtraHoldings(owner: addr, excludingContract: nil, cache: &ethTokenCache)
                discoveredExtras = extras
                discoveredUnpriced = unknown
            case .erc20:
                guard let addr = initial.resolved.ethAddress,
                      let token = initial.config.token,
                      let contract = ETHAddress.parse(token.contract) else {
                    throw engineError("缺少 ERC20 地址/合约")
                }
                let raw = try await ethApi.erc20Balance(contract: contract, owner: addr)
                newRaw = raw
                newDisplay = u256ToDouble(raw, decimals: token.decimals)
                var extras: [TokenHolding] = []
                if let nativeWei = try? await ethApi.balance(address: addr), !nativeWei.isZero {
                    extras.append(TokenHolding(
                        id: "native",
                        contract: "",
                        symbol: "ETH",
                        decimals: 18,
                        balanceRaw: nativeWei,
                        balanceDisplay: u256ToDouble(nativeWei, decimals: 18),
                        priceId: "ethereum",
                        usdPrice: nil,
                        isKnown: true
                    ))
                }
                let (ercExtras, unknown) = await fetchEthExtraHoldings(owner: addr, excludingContract: token.contract, cache: &ethTokenCache)
                extras += ercExtras
                discoveredExtras = extras
                discoveredUnpriced = unknown
            case .tron:
                let overview: TronApi.AccountOverview
                if let cached = tronOverviewCache[targetAddress] {
                    overview = cached
                } else if let recent = recentTronOverviews[targetAddress],
                          Date().timeIntervalSince(recent.fetchedAt) < tronOverviewReuseTTL {
                    tronOverviewCache[targetAddress] = recent.overview
                    overview = recent.overview
                } else {
                    let fetched = try await tronApi.accountOverview(address: targetAddress)
                    tronOverviewCache[targetAddress] = fetched
                    recentTronOverviews[targetAddress] = (fetched, Date())
                    overview = fetched
                }
                newRaw = U256(overview.trxSun)
                newDisplay = Double(overview.trxSun) / 1e6
                let (extras, unknown) = Self.extractTronExtraHoldings(from: overview, includeNative: false, excludingContract: nil)
                discoveredExtras = extras
                discoveredUnpriced = unknown
            case .trc20:
                guard let tronRaw = initial.resolved.tronRaw,
                      let token = initial.config.token,
                      let contract = TRONAddress.parse(token.contract) else {
                    throw engineError("缺少 TRC20 地址/合约")
                }
                let targetContractLower = token.contract.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let overview: TronApi.AccountOverview?
                if let cached = tronOverviewCache[targetAddress] {
                    overview = cached
                } else if let recent = recentTronOverviews[targetAddress],
                          Date().timeIntervalSince(recent.fetchedAt) < tronOverviewReuseTTL {
                    tronOverviewCache[targetAddress] = recent.overview
                    overview = recent.overview
                } else {
                    do {
                        let fetched = try await tronApi.accountOverview(address: targetAddress)
                        tronOverviewCache[targetAddress] = fetched
                        recentTronOverviews[targetAddress] = (fetched, Date())
                        overview = fetched
                    } catch let err as NSError where err.domain == "HTTP" && err.code == 429 {
                        throw err // Do not spend another credit on fallback when already rate-limited.
                    } catch {
                        overview = nil
                    }
                }
                if let overview {
                    let found = overview.trc20Balances.first { $0.contract.lowercased() == targetContractLower }
                    newRaw = found?.raw ?? .zero
                    newDisplay = u256ToDouble(newRaw, decimals: token.decimals)
                    let (extras, unknown) = Self.extractTronExtraHoldings(from: overview, includeNative: true, excludingContract: token.contract)
                    discoveredExtras = extras
                    discoveredUnpriced = unknown
                } else {
                    let ownerTvm = Array(tronRaw[1...])
                    let raw = try await tronApi.trc20Balance(contract21: contract, ownerTvm20: ownerTvm)
                    newRaw = raw
                    newDisplay = u256ToDouble(raw, decimals: token.decimals)
                }
            }
            // Re-read latest state so concurrent edits or history loads are not clobbered.
            guard var latest = runtimesByID[walletID] else { return }
            if startRevision != configRevision && (latest.config.chain != chain || latest.resolved.address != targetAddress) {
                return
            }
            if sweepingIDs.contains(walletID) {
                return // do not overwrite live balance/status while a sweep is running
            }
            latest.balanceRaw = newRaw
            latest.balanceDisplay = newDisplay
            latest.extraHoldings = discoveredExtras
            latest.unpricedTokens = discoveredUnpriced
            latest.lastError = nil
            latest.lastChecked = Date()
            if !latest.config.enabled {
                latest.status = .disabled
            } else if latest.config.isQueryOnly && !latest.isAboveThreshold {
                latest.status = .queryOnly
            } else {
                latest.status = latest.isAboveThreshold ? .ready : .idle
            }
            runtimesByID[walletID] = latest
            // Balance-change sound alert (primary asset only).
            if hadBaseline && previousRaw != newRaw {
                announceBalanceChange(latest, from: previousRaw)
            }
        } catch {
            guard var latest = runtimesByID[walletID] else { return }
            if startRevision != configRevision && (latest.config.chain != chain || latest.resolved.address != targetAddress) {
                return
            }
            if sweepingIDs.contains(walletID) {
                return
            }
            latest.lastError = error.localizedDescription
            latest.status = .error
            runtimesByID[walletID] = latest
            eventLog.log("error", "余额查询失败 [\(latest.displayName)]: \(error.localizedDescription)")
        }
    }

    private func fetchEthExtraHoldings(
        owner: [UInt8],
        excludingContract: String?,
        cache: inout [String: [BlockscoutTokenBalance]]
    ) async -> ([TokenHolding], [UnpricedTokenItem]) {
        let addrKey = Hex.encode(owner)
        let balances: [BlockscoutTokenBalance]
        if let cached = cache[addrKey] {
            balances = cached
        } else {
            if let until = blockscoutCooldownUntil, Date() < until {
                return ([], [])
            }
            guard (try? await ethApi.chainId()) == 1 else {
                return ([], [])
            }
            do {
                let fetched = try await explorerApi.ethTokenBalances(address20: owner)
                blockscoutCooldownUntil = nil
                cache[addrKey] = fetched
                balances = fetched
            } catch let err as NSError where err.domain == "HTTP" && (err.code == 403 || err.code == 429) {
                blockscoutCooldownUntil = Date().addingTimeInterval(600)
                return ([], [])
            } catch {
                return ([], [])
            }
        }
        let excluded = excludingContract?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var holdings: [TokenHolding] = []
        var unpriced: [UnpricedTokenItem] = []
        for item in balances {
            let key = item.contract.lowercased()
            if let excluded, key == excluded { continue }
            if let known = TokenCatalog.lookupEth(contract: item.contract) {
                holdings.append(TokenHolding(
                    id: key,
                    contract: known.contract,
                    symbol: known.symbol,
                    decimals: known.decimals,
                    balanceRaw: item.balanceRaw,
                    balanceDisplay: item.balanceRaw.toDouble(decimals: known.decimals),
                    priceId: known.priceId,
                    usdPrice: item.exchangeRateUSD,
                    isKnown: true
                ))
            } else if let usd = item.exchangeRateUSD, usd > 0 {
                holdings.append(TokenHolding(
                    id: key,
                    contract: item.contract,
                    symbol: item.symbol,
                    decimals: item.decimals,
                    balanceRaw: item.balanceRaw,
                    balanceDisplay: item.balanceRaw.toDouble(decimals: item.decimals),
                    priceId: nil,
                    usdPrice: usd,
                    isKnown: true
                ))
            } else {
                let amount = item.balanceRaw.toDouble(decimals: item.decimals)
                unpriced.append(UnpricedTokenItem(
                    id: key,
                    contract: item.contract,
                    symbol: item.symbol,
                    amountText: String(format: "%.6g %@", amount, item.symbol)
                ))
            }
        }
        return (holdings, unpriced)
    }

    private static func extractTronExtraHoldings(
        from overview: TronApi.AccountOverview,
        includeNative: Bool,
        excludingContract: String?
    ) -> ([TokenHolding], [UnpricedTokenItem]) {
        let excluded = excludingContract?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var holdings: [TokenHolding] = []
        var unpriced: [UnpricedTokenItem] = []
        if includeNative && overview.trxSun > 0 {
            holdings.append(TokenHolding(
                id: "native",
                contract: "",
                symbol: "TRX",
                decimals: 6,
                balanceRaw: U256(overview.trxSun),
                balanceDisplay: Double(overview.trxSun) / 1e6,
                priceId: "tron",
                usdPrice: nil,
                isKnown: true
            ))
        }
        for item in overview.trc20Balances {
            let key = item.contract.lowercased()
            if let excluded, key == excluded { continue }
            if let known = TokenCatalog.lookupTron(contract: item.contract) {
                holdings.append(TokenHolding(
                    id: key,
                    contract: known.contract,
                    symbol: known.symbol,
                    decimals: known.decimals,
                    balanceRaw: item.raw,
                    balanceDisplay: item.raw.toDouble(decimals: known.decimals),
                    priceId: known.priceId,
                    usdPrice: nil,
                    isKnown: true
                ))
            } else {
                unpriced.append(UnpricedTokenItem(
                    id: key,
                    contract: item.contract,
                    symbol: nil,
                    amountText: "原始单位 \(item.raw.decimalString)"
                ))
            }
        }
        return (holdings, unpriced)
    }

    /// Logs and (optionally) sounds an alert when a monitored balance changed.
    private func announceBalanceChange(_ rt: WalletRuntime, from previous: U256) {
        let decimals = decimals(for: rt)
        let oldText = String(format: "%.6f", u256ToDouble(previous, decimals: decimals))
        let newText = String(format: "%.6f", u256ToDouble(rt.balanceRaw, decimals: decimals))
        eventLog.log("info", "余额变动 [\(rt.displayName)]: \(oldText) → \(newText) \(rt.resolved.symbol)")
        if config.settings.soundAlertEnabled {
            let sound = NSSound(named: NSSound.Name(config.settings.soundAlertName))
            sound?.play()
        }
    }

    // MARK: - Threshold evaluation & sweeping

    private func evaluateAndMaybeSweep(walletID: String) async {
        guard var rt = runtimesByID[walletID] else { return }
        guard rt.config.enabled,
              rt.resolved.error == nil,
              rt.lastError == nil,
              rt.lastChecked != nil,
              !sweepingIDs.contains(walletID) else {
            return
        }
        let settings = config.settings

        if rt.isAboveThreshold {
            rt.consecutiveTriggers += 1
            if rt.consecutiveTriggers == max(1, settings.minConsecutiveTriggers) {
                eventLog.log("info", "阈值触发 [\(rt.displayName)]: 余额 \(rt.balanceText) ≥ 阈值 \(rt.config.threshold)")
                if settings.notifyEnabled {
                    Notifier.shared.notify(
                        title: "CryptoSweep 阈值触发",
                        body: "\(rt.displayName) 余额 \(String(format: "%.6f", rt.balanceDisplay)) 已达阈值 \(rt.config.threshold)"
                    )
                }
            }
        } else {
            rt.consecutiveTriggers = 0
        }
        runtimesByID[walletID] = rt

        // Auto-sweep gating.
        guard settings.autoSweepMaster else { return }
        guard rt.config.sweepEnabled else { return }
        guard rt.isAboveThreshold else { return }
        guard rt.consecutiveTriggers >= max(1, settings.minConsecutiveTriggers) else { return }
        guard rt.resolved.canSweep else {
            eventLog.log("warn", "钱包「\(rt.displayName)」已触发阈值但没有私钥，无法自动归集")
            return
        }
        if let last = rt.lastSweepAt, Date().timeIntervalSince(last) < Double(settings.clampedInterval) * 2 {
            return // cooldown: wait for the balance to settle
        }

        await performSweep(walletID: walletID, manual: false)
    }

    /// Manual sweep from the UI — explicit user intent; bypasses the master
    /// switch but respects dry-run.
    func manualSweep(walletID: String) async {
        guard let rt = runtimesByID[walletID] else { return }
        guard rt.resolved.canSweep else {
            eventLog.log("warn", "钱包「\(rt.displayName)」没有私钥，无法归集")
            return
        }
        await performSweep(walletID: walletID, manual: true)
    }

    // MARK: - Manual transfer eligibility & execution

    /// Evaluates whether a specific asset on a monitored wallet can be transferred right now.
    static nonisolated func evaluateTransferEligibility(
        canSweep: Bool,
        isBusy: Bool,
        hasConfigError: Bool,
        asset: TransferAsset,
        nativeBalanceRaw: U256?,
        tronFeeLimitSun: Int
    ) -> TransferEligibility {
        if hasConfigError {
            return .unavailable(reason: "钱包配置无效，请先编辑修复")
        }
        if !canSweep {
            return .unavailable(reason: "仅查询钱包（无私钥），无法发起转账")
        }
        if isBusy {
            return .unavailable(reason: "正在执行归集或转账，请稍候")
        }
        if !asset.isKnown {
            return .unavailable(reason: "未识别合约或缺少小数位，暂不支持转账")
        }
        if !asset.isNative {
            switch asset.baseChain {
            case .eth, .erc20:
                if ETHAddress.parse(asset.contract) == nil {
                    return .unavailable(reason: "ERC20 合约地址无效")
                }
            case .tron, .trc20:
                if TRONAddress.parse(asset.contract) == nil {
                    return .unavailable(reason: "TRC20 合约地址无效")
                }
            case .btc:
                return .unavailable(reason: "BTC 暂不支持代币转账")
            }
        }
        if asset.balanceRaw.isZero {
            return .unavailable(reason: "\(asset.symbol) 余额为 0")
        }
        if asset.baseChain == .btc && asset.isNative && asset.balanceRaw < U256(546) {
            return .unavailable(reason: "BTC 余额低于粉尘下限 (546 sat)")
        }
        if asset.baseChain == .eth && !asset.isNative {
            if let native = nativeBalanceRaw, native.isZero {
                return .unavailable(reason: "ETH 余额为 0，无法支付 gas 手续费")
            }
        }
        if asset.baseChain == .tron && !asset.isNative {
            if tronFeeLimitSun == 0 {
                return .available(warning: "当前 TRC20 手续费上限为 0 sun，若未质押/租用能量将失败")
            }
            if let native = nativeBalanceRaw, native.isZero {
                return .available(warning: "当前 TRX 余额为 0，需依赖质押/租用能量才能成功")
            }
        }
        return .available(warning: nil)
    }

    /// Validates a recipient address against the source wallet's base chain and network.
    static nonisolated func validateRecipient(
        _ rawAddress: String,
        baseChain: Chain,
        sourceAddress: String,
        testnet: Bool
    ) -> (isValid: Bool, message: String, isSelfTransfer: Bool) {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, "请输入目标接收地址", false)
        }
        let isSelf: Bool
        switch baseChain {
        case .btc:
            guard BTCAddress.parse(trimmed, testnet: testnet) != nil else {
                return (false, "无效的 BTC \(testnet ? "测试网" : "主网")地址", false)
            }
            isSelf = (trimmed == sourceAddress)
        case .eth:
            guard let bytes = ETHAddress.parse(trimmed) else {
                return (false, "无效的 ETH 地址（需以 0x 开头，42 位）", false)
            }
            let srcLower = sourceAddress.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            isSelf = (("0x" + Hex.encode(bytes)).lowercased() == srcLower)
        case .tron:
            guard let bytes = TRONAddress.parse(trimmed),
                  let base58 = TRONAddress.toBase58Check(bytes) else {
                return (false, "无效的 TRON 地址（T… 或 41… hex）", false)
            }
            isSelf = (base58 == sourceAddress)
        default:
            return (false, "不支持的链类型", false)
        }
        if isSelf {
            return (true, "目标地址与当前钱包相同（将产生手续费）", true)
        }
        let netText = (baseChain == .btc) ? (testnet ? "BTC 测试网" : "BTC 主网") : (baseChain == .eth ? "Ethereum" : "TRON")
        return (true, "地址格式有效（\(netText)）", false)
    }

    /// Executes an explicit user-initiated transfer of either the primary coin or any verified token on the wallet.
    func manualTransfer(
        walletID: String,
        asset: TransferAsset,
        recipient: String,
        amountMode: TransferAmountMode
    ) async throws -> TransferOutcome {
        guard !sweepingIDs.contains(walletID) else {
            throw engineError("钱包正在执行归集或转账，请稍候")
        }
        guard var rt = runtimesByID[walletID] else {
            throw engineError("未找到该钱包")
        }
        guard rt.resolved.error == nil else {
            throw engineError("钱包配置无效，无法转账")
        }
        guard rt.resolved.canSweep else {
            throw engineError("仅查询钱包（无私钥），无法发起转账")
        }
        let trimmedTarget = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let validation = Self.validateRecipient(
            trimmedTarget,
            baseChain: asset.baseChain,
            sourceAddress: rt.resolved.address,
            testnet: config.settings.testnet
        )
        guard validation.isValid else {
            throw engineError(validation.message)
        }
        if case .exact(let raw) = amountMode, raw.isZero {
            throw engineError("转账金额必须大于 0")
        }

        sweepingIDs.insert(walletID)
        defer { sweepingIDs.remove(walletID) }

        rt.status = .sweeping
        rt.lastError = nil
        runtimesByID[walletID] = rt
        onStateChange?()

        let dryRun = config.settings.sweepDryRun
        eventLog.log("sweep", "手动转账开始 [\(rt.displayName)] \(asset.symbol) → \(trimmedTarget)")

        do {
            let outcome: TransferOutcome
            switch asset.baseChain {
            case .btc:
                outcome = try await transferBTC(rt, asset: asset, target: trimmedTarget, amountMode: amountMode, dryRun: dryRun)
            case .eth:
                outcome = try await transferETH(rt, asset: asset, target: trimmedTarget, amountMode: amountMode, dryRun: dryRun)
            case .tron:
                outcome = try await transferTRON(rt, asset: asset, target: trimmedTarget, amountMode: amountMode, dryRun: dryRun)
            default:
                throw engineError("不支持的链类型")
            }

            if !dryRun {
                recentTronOverviews.removeValue(forKey: rt.resolved.address)
            }
            if var updated = runtimesByID[walletID] {
                updated.lastSweepTx = outcome.txid
                updated.lastSweepAt = Date()
                updated.status = .idle
                runtimesByID[walletID] = updated
            }
            eventLog.log("sweep", "\(dryRun ? "[dry-run] " : "")手动转账成功 [\(rt.displayName)]: \(outcome.sentAmountText) → \(trimmedTarget) (\(outcome.txid))")
            if config.settings.notifyEnabled {
                Notifier.shared.notify(
                    title: dryRun ? "CryptoSweep 模拟转账完成" : "CryptoSweep 转账已广播",
                    body: "\(rt.displayName): \(outcome.sentAmountText) → \(Format.shortAddress(trimmedTarget))"
                )
            }
            onStateChange?()
            return outcome
        } catch {
            if var updated = runtimesByID[walletID] {
                updated.status = .error
                updated.lastError = "转账失败: \(error.localizedDescription)"
                runtimesByID[walletID] = updated
            }
            eventLog.log("error", "手动转账失败 [\(rt.displayName)]: \(error.localizedDescription)")
            onStateChange?()
            throw error
        }
    }

    private func transferBTC(
        _ rt: WalletRuntime,
        asset: TransferAsset,
        target: String,
        amountMode: TransferAmountMode,
        dryRun: Bool
    ) async throws -> TransferOutcome {
        guard let btcType = rt.resolved.btcType,
              let priv = rt.resolved.privateKey,
              let pub = rt.resolved.publicKey else {
            throw engineError("钱包密钥不完整")
        }
        let testnet = config.settings.testnet
        guard let parsedTarget = BTCAddress.parse(target, testnet: testnet),
              let parsedSource = BTCAddress.parse(rt.resolved.address, testnet: testnet) else {
            throw engineError("BTC 地址无效或与当前网络（\(testnet ? "测试网" : "主网")）不匹配")
        }

        let allUtxos = try await btcApi.utxos(address: rt.resolved.address)
        guard !allUtxos.isEmpty else { throw engineError("没有可用的 UTXO") }

        var rate = max(1, config.settings.feeRateSatPerVByte)
        if let fees = try? await btcApi.recommendedFees() {
            let apiRate = max(fees.halfHour, fees.minimum)
            if apiRate > 0 { rate = apiRate }
        }
        let factor = max(1.0, config.settings.feeSafetyFactor)

        let inputVsize: Int
        let outputVsize: Int
        let overhead: Int
        switch btcType {
        case .p2wpkh:     inputVsize = 68;  outputVsize = 31; overhead = 11
        case .p2shP2wpkh: inputVsize = 91;  outputVsize = 31; overhead = 11
        case .p2pkh:      inputVsize = (rt.resolved.btcCompressed ? 148 : 180); outputVsize = 34; overhead = 10
        }

        let perInputFee = UInt64((Double(inputVsize) * Double(rate) * factor).rounded(.up))
        let utxos = allUtxos.filter { $0.valueSats > perInputFee }
        guard !utxos.isEmpty else {
            throw engineError("所有 UTXO 面额均低于其输入手续费（约 \(perInputFee) sat）")
        }

        var total: U256 = .zero
        for u in utxos { total = total.adding(U256(u.valueSats)) }

        let feeForOutputs: (Int) -> U256 = { outCount in
            let vsize = utxos.count * inputVsize + outCount * outputVsize + overhead
            let feeSats = Int((Double(vsize) * Double(rate) * factor).rounded(.up)) + 1
            return U256(UInt64(feeSats))
        }

        let sendU256: U256
        var outputs: [TxOut] = []

        switch amountMode {
        case .all:
            let fee1 = feeForOutputs(1)
            guard total > fee1 else {
                throw engineError("余额不足以支付手续费（约需 \(fee1.w[3]) sat）")
            }
            sendU256 = total.subtracting(fee1)
            guard sendU256 >= U256(546), sendU256.w[0] == 0, sendU256.w[1] == 0, sendU256.w[2] == 0 else {
                throw engineError("扣除手续费后余额低于粉尘下限 (546 sat)")
            }
            outputs = [TxOut(valueSats: sendU256.w[3], scriptPubKey: scriptForAddress(parsedTarget))]
        case .exact(let requested):
            guard requested >= U256(546), requested.w[0] == 0, requested.w[1] == 0, requested.w[2] == 0 else {
                throw engineError("BTC 转账金额不能低于粉尘下限 (546 sat)")
            }
            let fee1 = feeForOutputs(1)
            let (needed1, ov1) = requested.addingWithCarry(fee1)
            guard !ov1, total >= needed1 else {
                throw engineError("余额不足以支付转账金额与手续费（约需 \(needed1.decimalString) sat）")
            }
            sendU256 = requested
            outputs = [TxOut(valueSats: requested.w[3], scriptPubKey: scriptForAddress(parsedTarget))]

            let fee2 = feeForOutputs(2)
            let (needed2, ov2) = requested.addingWithCarry(fee2)
            if !ov2 && total >= needed2 {
                let change = total.subtracting(needed2)
                if change >= U256(546) && change.w[0] == 0 && change.w[1] == 0 && change.w[2] == 0 {
                    outputs.append(TxOut(valueSats: change.w[3], scriptPubKey: scriptForAddress(parsedSource)))
                }
            }
        }

        var tx = Transaction()
        tx.version = 1
        tx.inputs = utxos.map {
            TxIn(prevTxidRaw: $0.txidRaw, prevVout: $0.vout, scriptSig: [], sequence: 0xfffffffd, witness: [])
        }
        tx.outputs = outputs
        tx.lockTime = 0

        guard let signed = BitcoinTx.signInputs(tx: tx, privateKey: priv, publicKey: pub,
                                                 utxos: utxos, addressType: btcType,
                                                 compressed: rt.resolved.btcCompressed) else {
            throw engineError("BTC 交易签名失败")
        }
        let sentText = String(format: "%.8g %@", u256ToDouble(sendU256, decimals: 8), asset.symbol)
        if dryRun {
            return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: target)
        }
        let txid = try await btcApi.broadcast(rawHex: Hex.encode(signed.serialize()))
        return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: target)
    }

    private func transferETH(
        _ rt: WalletRuntime,
        asset: TransferAsset,
        target: String,
        amountMode: TransferAmountMode,
        dryRun: Bool
    ) async throws -> TransferOutcome {
        guard let addr = rt.resolved.ethAddress, let priv = rt.resolved.privateKey else {
            throw engineError("钱包密钥不完整")
        }
        guard let targetAddr = ETHAddress.parse(target) else {
            throw engineError("目标 ETH 地址无效")
        }
        let isToken = !asset.isNative
        let gas = try await ethApi.gasParams()
        let nonce = try await ethApi.nonce(address: addr)
        let chainId = UInt64(truncatingIfNeeded: try await ethApi.chainId())
        let ethBalance = try await ethApi.balance(address: addr)

        var to = targetAddr
        var data: [UInt8] = []
        var value: U256 = .zero
        let sendAmount: U256

        if isToken {
            guard let contract = ETHAddress.parse(asset.contract) else {
                throw engineError("ERC20 合约地址无效")
            }
            let liveTokenRaw = try await ethApi.erc20Balance(contract: contract, owner: addr)
            guard !liveTokenRaw.isZero else { throw engineError("\(asset.symbol) 余额为 0") }
            switch amountMode {
            case .all:
                sendAmount = liveTokenRaw
            case .exact(let req):
                guard req <= liveTokenRaw else { throw engineError("\(asset.symbol) 余额不足") }
                sendAmount = req
            }
            let callData = ERC20.transferData(to: targetAddr, amount: sendAmount)
            let gasLimit: UInt64
            if let estimate = try? await ethApi.estimateGas(from: addr, to: contract, value: .zero, data: callData),
               estimate > 0 {
                let (padded, overflow) = estimate.addingReportingOverflow(estimate / 5)
                gasLimit = overflow ? estimate : padded
            } else {
                gasLimit = 100_000
            }
            let gasCost = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            guard ethBalance >= gasCost else {
                throw engineError("ETH 余额不足支付 gas（约需 \(String(format: "%.6g", u256ToDouble(gasCost, decimals: 18))) ETH）")
            }
            to = contract
            data = callData
            value = .zero

            let tx = EthereumTx(
                chainId: chainId, nonce: nonce,
                maxPriorityFeePerGas: gas.maxPriorityFeePerGas,
                maxFeePerGas: gas.maxFeePerGas,
                gasLimit: gasLimit,
                to: to, value: value, data: data
            )
            guard let rawTx = tx.signedRaw(privateKey: priv) else {
                throw engineError("ERC20 交易签名失败")
            }
            let sentText = String(format: "%.8g %@", u256ToDouble(sendAmount, decimals: asset.decimals), asset.symbol)
            if dryRun {
                return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: target)
            }
            let txid = try await ethApi.sendRaw(rawHex: "0x" + Hex.encode(rawTx))
            return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: target)
        } else {
            let gasLimit: UInt64 = 21_000
            let gasCost = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            switch amountMode {
            case .all:
                guard ethBalance > gasCost else {
                    throw engineError("ETH 余额不足以支付 gas（约需 \(String(format: "%.6g", u256ToDouble(gasCost, decimals: 18))) ETH）")
                }
                sendAmount = ethBalance.subtracting(gasCost)
            case .exact(let req):
                let (needed, overflow) = req.addingWithCarry(gasCost)
                guard !overflow, ethBalance >= needed else {
                    throw engineError("ETH 余额不足以支付转账金额 + gas（约需 \(String(format: "%.6g", u256ToDouble(gasCost, decimals: 18))) ETH）")
                }
                sendAmount = req
            }
            guard !sendAmount.isZero else { throw engineError("扣除 gas 后余额过小") }
            value = sendAmount

            let tx = EthereumTx(
                chainId: chainId, nonce: nonce,
                maxPriorityFeePerGas: gas.maxPriorityFeePerGas,
                maxFeePerGas: gas.maxFeePerGas,
                gasLimit: gasLimit,
                to: to, value: value, data: data
            )
            guard let rawTx = tx.signedRaw(privateKey: priv) else {
                throw engineError("ETH 交易签名失败")
            }
            let sentText = String(format: "%.8g %@", u256ToDouble(sendAmount, decimals: 18), asset.symbol)
            if dryRun {
                return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: target)
            }
            let txid = try await ethApi.sendRaw(rawHex: "0x" + Hex.encode(rawTx))
            return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: target)
        }
    }

    private func transferTRON(
        _ rt: WalletRuntime,
        asset: TransferAsset,
        target: String,
        amountMode: TransferAmountMode,
        dryRun: Bool
    ) async throws -> TransferOutcome {
        guard let priv = rt.resolved.privateKey, let ownerRaw = rt.resolved.tronRaw else {
            throw engineError("钱包密钥不完整")
        }
        guard let parsedTarget = TRONAddress.parse(target),
              let canonicalTarget = TRONAddress.toBase58Check(parsedTarget) else {
            throw engineError("目标 TRON 地址无效")
        }
        let isToken = !asset.isNative
        let liveRaw: U256
        var contract21: [UInt8]?
        if isToken {
            guard let c = TRONAddress.parse(asset.contract) else {
                throw engineError("TRC20 合约地址无效")
            }
            contract21 = c
            liveRaw = try await tronApi.trc20Balance(contract21: c, ownerTvm20: Array(ownerRaw[1...]))
        } else {
            liveRaw = U256(try await tronApi.trxBalance(address: rt.resolved.address))
        }
        guard !liveRaw.isZero else { throw engineError("\(asset.symbol) 余额为 0") }

        let sendAmount: U256
        switch amountMode {
        case .all:
            sendAmount = liveRaw
        case .exact(let req):
            guard req <= liveRaw else { throw engineError("\(asset.symbol) 余额不足") }
            sendAmount = req
        }
        guard !sendAmount.isZero else { throw engineError("转账金额必须大于 0") }

        let ref = try await tronApi.latestBlockRef()
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        let expirationMs = nowMs + 60_000
        let feeLimit: UInt64 = isToken ? UInt64(max(0, config.settings.tronFeeLimitSun)) : 0

        if isToken && feeLimit == 0 {
            eventLog.log("warn", "[\(rt.displayName)] TRC20 fee_limit 为 0；若未质押/租用能量将因 OUT_OF_ENERGY 失败")
        }

        let contract: TronTx.Contract
        if isToken, let c = contract21 {
            let data = TronTx.trc20TransferData(toTvm20: Array(parsedTarget[1...]), amount: sendAmount)
            contract = .trc20Transfer(owner: ownerRaw, contract: c, data: data)
        } else {
            guard sendAmount.w[0] == 0, sendAmount.w[1] == 0, sendAmount.w[2] == 0 else {
                throw engineError("TRX 余额数值过大")
            }
            contract = .trxTransfer(owner: ownerRaw, to: parsedTarget, amountSun: sendAmount.w[3])
        }

        let rawData = TronTx.rawData(contract: contract, ref: ref, expirationMs: expirationMs,
                                     timestampMs: nowMs, feeLimitSun: feeLimit)
        let txid = TronTx.txid(rawData: rawData)
        guard let signature = TronTx.sign(txidDigest: txid, priv: priv) else {
            throw engineError("TRON 交易签名失败")
        }

        let sentText = String(format: "%.8g %@", u256ToDouble(sendAmount, decimals: asset.decimals), asset.symbol)
        if dryRun {
            return TransferOutcome(txid: Hex.encode(txid), dryRun: true, sentAmountText: sentText, recipient: canonicalTarget)
        }
        let body = TronTx.broadcastJSON(contract: contract, ref: ref, expirationMs: expirationMs,
                                        timestampMs: nowMs, feeLimitSun: feeLimit,
                                        txidHex: Hex.encode(txid), rawDataHex: Hex.encode(rawData),
                                        signatureHex: Hex.encode(signature))
        let broadcastTxid = try await tronApi.broadcast(body: body)
        return TransferOutcome(txid: broadcastTxid, dryRun: false, sentAmountText: sentText, recipient: canonicalTarget)
    }

    private func performSweep(walletID: String, manual: Bool) async {
        guard !sweepingIDs.contains(walletID) else {
            eventLog.log("warn", "钱包正在归集中，已忽略重复触发")
            return
        }
        guard var rt = runtimesByID[walletID] else { return }
        guard rt.resolved.error == nil else {
            eventLog.log("error", "钱包「\(rt.displayName)」配置无效，无法归集")
            return
        }
        sweepingIDs.insert(walletID)
        defer { sweepingIDs.remove(walletID) }

        rt.status = .sweeping
        rt.lastError = nil
        runtimesByID[walletID] = rt
        onStateChange?()

        eventLog.log("sweep", manual ? "手动归集开始 [\(rt.displayName)]" : "自动归集开始 [\(rt.displayName)]")

        do {
            let dryRun = config.settings.sweepDryRun
            let target = try await resolveSweepTarget(for: rt, dryRun: dryRun)
            let txid: String
            switch rt.config.chain {
            case .btc:
                txid = try await sweepBTC(rt, target: target, dryRun: dryRun)
            case .eth, .erc20:
                txid = try await sweepETH(rt, target: target, dryRun: dryRun)
            case .tron, .trc20:
                txid = try await sweepTRON(rt, target: target, dryRun: dryRun)
            }
            guard var updated = runtimesByID[walletID] else {
                onStateChange?()
                return
            }
            updated.lastSweepTx = txid
            updated.lastSweepAt = Date()
            updated.status = .idle
            updated.consecutiveTriggers = 0
            runtimesByID[walletID] = updated
            eventLog.log("sweep", "归集成功 [\(updated.displayName)]: \(txid)")
            if config.settings.notifyEnabled {
                Notifier.shared.notify(title: "CryptoSweep 归集成功",
                                       body: "\(updated.displayName) 已转账：\(txid)")
            }
        } catch {
            guard var updated = runtimesByID[walletID] else {
                onStateChange?()
                return
            }
            updated.status = .error
            updated.lastError = "归集失败: \(error.localizedDescription)"
            runtimesByID[walletID] = updated
            eventLog.log("error", "归集失败 [\(rt.displayName)]: \(error.localizedDescription)")
            if config.settings.notifyEnabled {
                Notifier.shared.notify(title: "CryptoSweep 归集失败",
                                       body: "\(rt.displayName): \(error.localizedDescription)")
            }
        }
        onStateChange?()
    }

    // MARK: - Sweep target resolution (explicit or auto-generated cold wallet)

    /// Resolve the sweep target address. If the wallet has no explicit target but
    /// auto-generation is enabled, reuse an existing empty auto-generated wallet
    /// or generate a new one (persisted to config unless `dryRun` is true).
    private func resolveSweepTarget(for rt: WalletRuntime, dryRun: Bool) async throws -> String {
        let explicit = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if !explicit.isEmpty { return explicit }
        guard rt.config.autoGenerateTarget else {
            throw engineError("未设置归集目标地址（请开启「自动生成新钱包」或填写目标地址）")
        }

        let baseChain = WalletGenerator.baseChain(for: rt.config.chain)

        // Reuse an existing empty auto-generated wallet for this source.
        // For ERC20/TRC20 sources, verify token balance on-chain too (native balance stays 0).
        for wallet in config.wallets
        where wallet.enabled && wallet.generated && wallet.generatedBy == rt.config.id && wallet.chain == baseChain {
            let resolved = WalletResolver.resolve(wallet, testnet: config.settings.testnet)
            guard resolved.error == nil else { continue }
            guard let bal = runtimesByID[wallet.id], bal.lastChecked != nil, bal.lastError == nil, bal.balanceRaw.isZero else { continue }
            var tokenIsEmpty = true
            if rt.config.chain == .erc20,
               let owner = resolved.ethAddress,
               let token = rt.config.token,
               let contract = ETHAddress.parse(token.contract) {
                if let tokBal = try? await ethApi.erc20Balance(contract: contract, owner: owner) {
                    tokenIsEmpty = tokBal.isZero
                } else {
                    tokenIsEmpty = false // unknown — avoid accidental reuse
                }
            } else if rt.config.chain == .trc20,
                      let ownerRaw = resolved.tronRaw,
                      let token = rt.config.token,
                      let contract = TRONAddress.parse(token.contract) {
                if let tokBal = try? await tronApi.trc20Balance(contract21: contract, ownerTvm20: Array(ownerRaw[1...])) {
                    tokenIsEmpty = tokBal.isZero
                } else {
                    tokenIsEmpty = false
                }
            }
            if tokenIsEmpty {
                eventLog.log("info", "复用自动冷钱包 [\(wallet.name)] 作为归集目标: \(resolved.address)")
                return resolved.address
            }
        }

        // Generate a new wallet. In dry-run mode, keep it strictly in memory without persisting.
        guard let generated = WalletGenerator.generate(baseChain: baseChain, testnet: config.settings.testnet) else {
            throw engineError("自动生成钱包失败")
        }
        if dryRun {
            eventLog.log("sweep", "[dry-run] 模拟生成冷钱包作为目标（未写入配置）: \(generated.address)")
            return generated.address
        }
        var newWallet = WalletConfig()
        newWallet.name = "自动冷钱包 \(Self.shortTimestamp.string(from: Date()))"
        newWallet.chain = generated.chain
        newWallet.mnemonic = generated.mnemonic
        newWallet.privateKey = generated.privateKeyHex
        newWallet.derivationPath = generated.derivationPath
        newWallet.generated = true
        newWallet.generatedBy = rt.config.id
        newWallet.generatedAt = Self.isoFormatter.string(from: Date())
        newWallet.enabled = true
        config.upsert(newWallet)
        do {
            try config.save()
        } catch {
            eventLog.log("error", "保存自动生成的钱包失败: \(error.localizedDescription)")
        }
        rebuildRuntimes()
        onConfigChange?()
        eventLog.log("sweep", "已自动生成冷钱包 [\(newWallet.name)]: \(generated.address)（助记词/私钥已保存至配置）")
        if config.settings.notifyEnabled {
            Notifier.shared.notify(title: "CryptoSweep 已生成冷钱包",
                                   body: "\(newWallet.name): \(generated.address)")
        }
        return generated.address
    }

    // MARK: - BTC sweep

    private func sweepBTC(_ rt: WalletRuntime, target: String, dryRun: Bool) async throws -> String {
        guard let btcType = rt.resolved.btcType,
              let priv = rt.resolved.privateKey,
              let pub = rt.resolved.publicKey else {
            throw engineError("钱包密钥不完整")
        }
        let testnet = config.settings.testnet
        guard let parsedTarget = BTCAddress.parse(target, testnet: testnet) else {
            throw engineError("目标地址无效或与当前网络（\(testnet ? "测试网" : "主网")）不匹配")
        }

        let allUtxos = try await btcApi.utxos(address: rt.resolved.address)
        guard !allUtxos.isEmpty else { throw engineError("没有可归集的 UTXO") }

        // Fee rate (recommended API, fallback to configured rate; always >= 1 sat/vB).
        var rate = max(1, config.settings.feeRateSatPerVByte)
        if let fees = try? await btcApi.recommendedFees() {
            let apiRate = max(fees.halfHour, fees.minimum)
            if apiRate > 0 {
                rate = apiRate
            }
        }
        let factor = max(1.0, config.settings.feeSafetyFactor)

        // Size estimates in vbytes.
        let inputVsize: Int
        let outputVsize: Int
        let overhead: Int
        switch btcType {
        case .p2wpkh:      inputVsize = 68;  outputVsize = 31; overhead = 11
        case .p2shP2wpkh:  inputVsize = 91;  outputVsize = 31; overhead = 11
        case .p2pkh:       inputVsize = (rt.resolved.btcCompressed ? 148 : 180); outputVsize = 34; overhead = 10
        }

        // Skip uneconomical dust UTXOs whose value cannot cover their own input fee.
        let perInputFee = UInt64((Double(inputVsize) * Double(rate) * factor).rounded(.up))
        let utxos = allUtxos.filter { $0.valueSats > perInputFee }
        guard !utxos.isEmpty else {
            throw engineError("所有 UTXO 面额均低于其自身输入手续费（约 \(perInputFee) sat），跳过归集")
        }
        if utxos.count < allUtxos.count {
            eventLog.log("info", "[\(rt.displayName)] 已跳过 \(allUtxos.count - utxos.count) 个粉尘 UTXO")
        }

        var total: U256 = .zero
        for u in utxos { total = total.adding(U256(u.valueSats)) }

        let vsize = utxos.count * inputVsize + outputVsize + overhead
        let feeSats = Int((Double(vsize) * Double(rate) * factor).rounded(.up)) + 1
        let feeU256 = U256(UInt64(feeSats))
        guard total >= feeU256 else {
            throw engineError("余额不足以支付手续费（约需 \(feeSats) sat）")
        }

        let thresholdSats = try requiredThresholdRaw(rt.config.threshold, decimals: 8)
        let afterFee = total.subtracting(feeU256)
        var send: U256?
        switch rt.config.sweepMode {
        case .all:
            send = afterFee
        case .excess:
            let (d, borrow) = afterFee.subtractingWithBorrow(thresholdSats)
            send = borrow ? nil : d
        }
        guard let sendU256 = send, !sendU256.isZero, sendU256 >= U256(546),
              sendU256.w[0] == 0, sendU256.w[1] == 0, sendU256.w[2] == 0 else {
            throw engineError("扣除手续费/保留额后余额过小，跳过归集")
        }

        var tx = Transaction()
        tx.version = 1
        // BIP-125 opt-in RBF sequence (0xfffffffd) so stuck sweeps can be fee-bumped.
        tx.inputs = utxos.map {
            TxIn(prevTxidRaw: $0.txidRaw, prevVout: $0.vout, scriptSig: [], sequence: 0xfffffffd, witness: [])
        }
        tx.outputs = [TxOut(valueSats: sendU256.w[3], scriptPubKey: scriptForAddress(parsedTarget))]
        tx.lockTime = 0

        guard let signed = BitcoinTx.signInputs(tx: tx, privateKey: priv, publicKey: pub,
                                                 utxos: utxos, addressType: btcType,
                                                 compressed: rt.resolved.btcCompressed) else {
            throw engineError("交易签名失败")
        }
        let rawHex = Hex.encode(signed.serialize())

        if dryRun {
            eventLog.log("sweep", "[dry-run] BTC 归集 [\(rt.displayName)]: \(sendU256.w[3]) sat → \(target)")
            return "dry-run"
        }
        return try await btcApi.broadcast(rawHex: rawHex)
    }

    private func scriptForAddress(_ parsed: BTCAddress.Parsed) -> [UInt8] {
        switch parsed.type {
        case .p2pkh: return BitcoinScript.p2pkh(hash160: parsed.hash160)
        case .p2wpkh: return BitcoinScript.p2wpkh(hash160: parsed.hash160)
        case .p2shP2wpkh: return BitcoinScript.p2sh(scriptHash: parsed.hash160)
        }
    }

    // MARK: - ETH / ERC20 sweep

    private func sweepETH(_ rt: WalletRuntime, target: String, dryRun: Bool) async throws -> String {
        guard let addr = rt.resolved.ethAddress, let priv = rt.resolved.privateKey else {
            throw engineError("钱包密钥不完整")
        }
        guard let targetAddr = ETHAddress.parse(target) else {
            throw engineError("目标地址无效")
        }
        let isToken = rt.config.chain == .erc20
        let decimals = isToken ? (rt.config.token?.decimals ?? 18) : 18

        let gas = try await ethApi.gasParams()
        let nonce = try await ethApi.nonce(address: addr)
        let chainId = UInt64(truncatingIfNeeded: try await ethApi.chainId())
        let ethBalance = try await ethApi.balance(address: addr)

        let thresholdRaw = try requiredThresholdRaw(rt.config.threshold, decimals: decimals)

        // Always fetch live balance right before building the transaction.
        let liveRaw: U256
        var tokenContract: [UInt8]?
        if isToken {
            guard let token = rt.config.token, let contract = ETHAddress.parse(token.contract) else {
                throw engineError("ERC20 合约配置无效")
            }
            tokenContract = contract
            liveRaw = try await ethApi.erc20Balance(contract: contract, owner: addr)
        } else {
            liveRaw = ethBalance
        }
        if var latest = runtimesByID[rt.configID] {
            latest.balanceRaw = liveRaw
            latest.balanceDisplay = u256ToDouble(liveRaw, decimals: decimals)
            runtimesByID[rt.configID] = latest
        }

        // Compute transfer amount for ERC20 before gas estimation so estimateGas matches real calldata.
        var erc20Amount: U256 = .zero
        if isToken {
            guard !liveRaw.isZero else { throw engineError("余额为零") }
            switch rt.config.sweepMode {
            case .all:
                erc20Amount = liveRaw
            case .excess:
                guard liveRaw > thresholdRaw else { throw engineError("余额低于保留阈值") }
                let (d, borrow) = liveRaw.subtractingWithBorrow(thresholdRaw)
                guard !borrow, !d.isZero else { throw engineError("可归集数量为零") }
                erc20Amount = d
            }
        }

        // Gas limit: native transfer is always 21000; ERC-20 estimate already includes base 21000 gas.
        var gasLimit: UInt64 = 21_000
        if isToken, let contract = tokenContract {
            if let estimate = try? await ethApi.estimateGas(from: addr, to: contract, value: .zero,
                                                             data: ERC20.transferData(to: targetAddr, amount: erc20Amount)),
               estimate > 0 {
                let (padded, overflow) = estimate.addingReportingOverflow(estimate / 5)
                gasLimit = overflow ? estimate : padded
            } else {
                gasLimit = 100_000
            }
        }
        let gasCost = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1

        var to = targetAddr
        var data: [UInt8] = []
        var value: U256 = .zero

        if isToken, let contract = tokenContract {
            guard ethBalance >= gasCost else {
                throw engineError("ETH 余额不足支付 gas（约需 \(u256ToDouble(gasCost, decimals: 18)) ETH）")
            }
            to = contract
            data = ERC20.transferData(to: targetAddr, amount: erc20Amount)
            value = .zero
        } else {
            // Native: the sent amount must leave enough for gas.
            guard liveRaw > gasCost else { throw engineError("ETH 余额不足以支付 gas") }
            let amount: U256
            switch rt.config.sweepMode {
            case .all:
                amount = liveRaw.subtracting(gasCost)
            case .excess:
                let (thresholdPlusGas, overflow) = thresholdRaw.addingWithCarry(gasCost)
                guard !overflow, liveRaw > thresholdPlusGas else { throw engineError("余额低于保留阈值+gas") }
                let (d1, borrow1) = liveRaw.subtractingWithBorrow(thresholdRaw)
                guard !borrow1 else { throw engineError("金额计算错误") }
                amount = d1.subtracting(gasCost)
            }
            guard !amount.isZero else { throw engineError("扣除 gas 后余额过小") }
            value = amount
        }

        let tx = EthereumTx(
            chainId: chainId, nonce: nonce,
            maxPriorityFeePerGas: gas.maxPriorityFeePerGas,
            maxFeePerGas: gas.maxFeePerGas,
            gasLimit: gasLimit,
            to: to, value: value, data: data
        )
        guard let rawTx = tx.signedRaw(privateKey: priv) else {
            throw engineError("交易签名失败")
        }

        if dryRun {
            let logAmount = isToken ? erc20Amount : value
            eventLog.log("sweep", "[dry-run] \(isToken ? "ERC20" : "ETH") 归集 [\(rt.displayName)]: \(u256ToDouble(logAmount, decimals: decimals)) \(rt.resolved.symbol) → \(target)")
            return "dry-run"
        }
        return try await ethApi.sendRaw(rawHex: "0x" + Hex.encode(rawTx))
    }

    // MARK: - TRON / TRC20 sweep

    private func sweepTRON(_ rt: WalletRuntime, target: String, dryRun: Bool) async throws -> String {
        guard let priv = rt.resolved.privateKey, let ownerRaw = rt.resolved.tronRaw else {
            throw engineError("钱包密钥不完整")
        }
        guard let parsedTarget = TRONAddress.parse(target) else {
            throw engineError("目标地址无效")
        }
        let isToken = rt.config.chain == .trc20
        let decimals = isToken ? (rt.config.token?.decimals ?? 6) : 6

        // Always fetch live balance right before building the transaction.
        let liveRaw: U256
        var contract21: [UInt8]?
        if isToken {
            guard let token = rt.config.token, let c = TRONAddress.parse(token.contract) else {
                throw engineError("TRC20 合约配置无效")
            }
            contract21 = c
            liveRaw = try await tronApi.trc20Balance(contract21: c, ownerTvm20: Array(ownerRaw[1...]))
        } else {
            let sun = try await tronApi.trxBalance(address: rt.resolved.address)
            liveRaw = U256(sun)
        }
        if var latest = runtimesByID[rt.configID] {
            latest.balanceRaw = liveRaw
            latest.balanceDisplay = u256ToDouble(liveRaw, decimals: decimals)
            runtimesByID[rt.configID] = latest
        }

        guard !liveRaw.isZero else { throw engineError("余额为零") }
        let thresholdRaw = try requiredThresholdRaw(rt.config.threshold, decimals: decimals)

        let amtU256: U256
        switch rt.config.sweepMode {
        case .all:
            amtU256 = liveRaw
        case .excess:
            guard liveRaw > thresholdRaw else { throw engineError("余额低于保留阈值") }
            let (d, borrow) = liveRaw.subtractingWithBorrow(thresholdRaw)
            guard !borrow, !d.isZero else { throw engineError("可归集数量为零") }
            amtU256 = d
        }
        guard !amtU256.isZero else { throw engineError("可归集数量为零") }

        let ref = try await tronApi.latestBlockRef()
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        let expirationMs = nowMs + 60_000
        let configuredFeeLimit = UInt64(max(0, config.settings.tronFeeLimitSun))
        let feeLimit: UInt64 = isToken ? configuredFeeLimit : 0

        if isToken && feeLimit == 0 {
            eventLog.log("warn", "[\(rt.displayName)] TRC20 fee_limit 为 0；若账户未质押/租用能量将因 OUT_OF_ENERGY 失败")
        }

        let contract: TronTx.Contract
        if isToken, let c = contract21 {
            let targetTvm = Array(parsedTarget[1...])
            let data = TronTx.trc20TransferData(toTvm20: targetTvm, amount: amtU256)
            contract = .trc20Transfer(owner: ownerRaw, contract: c, data: data)
        } else {
            guard amtU256.w[0] == 0, amtU256.w[1] == 0, amtU256.w[2] == 0 else {
                throw engineError("TRX 余额数值过大")
            }
            contract = .trxTransfer(owner: ownerRaw, to: parsedTarget, amountSun: amtU256.w[3])
        }

        let rawData = TronTx.rawData(contract: contract, ref: ref, expirationMs: expirationMs,
                                     timestampMs: nowMs, feeLimitSun: feeLimit)
        let txid = TronTx.txid(rawData: rawData)
        guard let signature = TronTx.sign(txidDigest: txid, priv: priv) else {
            throw engineError("交易签名失败")
        }

        if dryRun {
            let amountText = String(format: "%.6f", u256ToDouble(amtU256, decimals: decimals))
            eventLog.log("sweep", "[dry-run] TRON 归集 [\(rt.displayName)]: \(amountText) \(rt.resolved.symbol) → \(target) (txid \(String(Hex.encode(txid).prefix(12)))…)")
            return "dry-run"
        }
        let body = TronTx.broadcastJSON(contract: contract, ref: ref, expirationMs: expirationMs,
                                        timestampMs: nowMs, feeLimitSun: feeLimit,
                                        txidHex: Hex.encode(txid), rawDataHex: Hex.encode(rawData),
                                        signatureHex: Hex.encode(signature))
        return try await tronApi.broadcast(body: body)
    }

    // MARK: - Total value trigger

    private func checkTotalValueTrigger() {
        guard let trigger = config.settings.totalValueTriggerCNY, trigger > 0 else { return }
        let total = totalCNY
        if total >= trigger {
            if !totalTriggerNotified {
                totalTriggerNotified = true
                eventLog.log("info", String(format: "组合总价值 ¥%.2f 达到提醒线 ¥%.2f", total, trigger))
                if config.settings.notifyEnabled {
                    Notifier.shared.notify(title: "CryptoSweep 总值提醒",
                                           body: String(format: "监测组合总价值 ¥%.2f 已达 ¥%.2f", total, trigger))
                }
            }
        } else {
            totalTriggerNotified = false
        }
    }

    // MARK: - History

    func loadHistory(walletID: String) async {
        guard var rt = runtimesByID[walletID], !rt.historyLoading else { return }
        guard rt.resolved.error == nil else { return }
        let startRevision = configRevision
        let chain = rt.config.chain
        let address = rt.resolved.address
        let ethAddress = rt.resolved.ethAddress
        rt.historyLoading = true
        runtimesByID[walletID] = rt
        onStateChange?()
        do {
            let fetched: [ExplorerTx]
            switch chain {
            case .btc:
                let items = try await btcApi.txHistory(address: address)
                fetched = items.map {
                    ExplorerTx(hash: $0.txid, timestamp: nil,
                               valueDisplay: $0.feeSats.map { "fee \($0) sat" })
                }
            case .eth, .erc20:
                guard let addr = ethAddress else { throw engineError("缺少地址") }
                let resolvedChainId = (try? await ethApi.chainId()) ?? (config.providers.ethChainId ?? 1)
                fetched = try await explorerApi.ethHistory(address20: addr, chainId: resolvedChainId)
            case .tron, .trc20:
                fetched = try await tronApi.txHistory(address: address)
            }
            guard var latest = runtimesByID[walletID] else { return }
            if startRevision != configRevision && (latest.config.chain != chain || latest.resolved.address != address) {
                return
            }
            latest.history = fetched
            latest.historyLoaded = true
            latest.historyLoading = false
            runtimesByID[walletID] = latest
        } catch {
            guard var latest = runtimesByID[walletID] else { return }
            if startRevision != configRevision && (latest.config.chain != chain || latest.resolved.address != address) {
                return
            }
            latest.historyLoading = false
            runtimesByID[walletID] = latest
            eventLog.log("error", "历史查询失败 [\(latest.displayName)]: \(error.localizedDescription)")
        }
        onStateChange?()
    }

    // MARK: - Helpers

    private func engineError(_ message: String) -> NSError {
        NSError(domain: "MonitorEngine", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// Converts a display-unit threshold to raw integer units (supports > UInt64.max).
    /// Throws if a positive threshold cannot be represented accurately.
    private func requiredThresholdRaw(_ display: Double, decimals: Int) throws -> U256 {
        guard display > 0 else { return .zero }
        guard let raw = U256.fromDisplay(display, decimals: decimals) else {
            throw engineError("阈值数值无效或超出范围: \(display)")
        }
        return raw
    }

    /// Converts raw units to a display Double (approximate, for UI/messages).
    private func u256ToDouble(_ raw: U256, decimals: Int) -> Double {
        raw.toDouble(decimals: decimals)
    }
}