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
    var consecutiveAutoFailures: Int = 0
    var pendingAutoTransferApproval: Bool = false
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

/// A saved transfer destination on the same base chain (local saved wallet or address book entry).
struct SavedDestination: Identifiable, Equatable {
    enum Source: Equatable {
        case savedWallet(walletID: String, isVault: Bool, verified: Bool)
        case addressBook(contactID: String)
    }

    let id: String
    let label: String
    let address: String
    let baseChain: Chain
    let source: Source

    var isVault: Bool {
        if case .savedWallet(_, let v, _) = source { return v }
        return false
    }

    var isVerified: Bool {
        if case .savedWallet(_, _, let ok) = source { return ok }
        return false
    }

    var sourceBadge: String {
        switch source {
        case .savedWallet(_, let isVault, let verified):
            if isVault { return verified ? "已验证冷钱包" : "收款冷钱包" }
            return "已保存钱包"
        case .addressBook:
            return "常用地址簿"
        }
    }
}

/// Pre-flight readiness check for threshold-triggered automatic transfers.
struct AutoTransferReadiness: Equatable {
    let isReady: Bool
    let issues: [String]
    let warnings: [String]
    let resolvedTarget: String?
    let resolvedTargetLabel: String?
}

struct BatchTransferPlanItem: Identifiable, Equatable {
    var id: String { asset.id }
    let asset: TransferAsset
    let mode: TransferAmountMode
    let nativeGasReserveRaw: U256?
}

struct BatchTransferOutcomeItem: Identifiable, Equatable {
    let id: String
    let asset: TransferAsset
    let outcome: TransferOutcome?
    let error: String?

    var succeeded: Bool { outcome != nil && error == nil }
}

struct WalletTransferAssetEntry: Identifiable, Equatable {
    var id: String { asset.id }
    let asset: TransferAsset
    let eligibility: TransferEligibility
    let isPrimary: Bool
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
    private var loggedNotReadyByWalletID: [String: String] = [:]
    private var configRevision = 0
    private var errorRecoveryAttempts = 0
    private let maxErrorRecoveryAttempts = 3
    private let errorRecoveryIntervalSeconds = 30
    private var lastWakeRefreshAt: Date?
    private let wakeRefreshCooldownSeconds: TimeInterval = 15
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

    private var hasTransientWalletError: Bool {
        runtimesByID.values.contains { $0.config.enabled && $0.resolved.error == nil && $0.lastError != nil }
    }

    func start() {
        guard loopTask == nil else { return }
        eventLog.log("info", "监测引擎启动（间隔 \(config.settings.clampedInterval)s，钱包 \(config.wallets.count) 个）")
        Task { await Notifier.shared.requestIfNeeded(enabled: config.settings.notifyEnabled) }
        loopTask = Task { [weak self] in
            await self?.loop(runImmediately: true)
        }
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        eventLog.log("info", "监测引擎停止")
    }

    private func loop(runImmediately: Bool) async {
        if runImmediately && !Task.isCancelled {
            await tick()
            if !hasTransientWalletError {
                errorRecoveryAttempts = 0
            }
        }
        while !Task.isCancelled {
            let baseInterval = config.settings.clampedInterval
            let sleepSeconds: Int
            if hasTransientWalletError && errorRecoveryAttempts < maxErrorRecoveryAttempts {
                sleepSeconds = min(errorRecoveryIntervalSeconds, baseInterval)
                errorRecoveryAttempts += 1
            } else {
                sleepSeconds = baseInterval
            }
            try? await Task.sleep(nanoseconds: UInt64(sleepSeconds) * 1_000_000_000)
            if Task.isCancelled { break }
            await tick()
            if !hasTransientWalletError {
                errorRecoveryAttempts = 0
            }
        }
    }

    private func restartLoop() {
        guard loopTask != nil else { return }
        loopTask?.cancel()
        loopTask = Task { [weak self] in
            await self?.loop(runImmediately: false)
        }
    }

    /// Trigger a delayed refresh after macOS wakes from sleep so stale balances/errors recover automatically.
    func refreshAfterWake() {
        let now = Date()
        if let last = lastWakeRefreshAt, now.timeIntervalSince(last) < wakeRefreshCooldownSeconds {
            return
        }
        lastWakeRefreshAt = now
        errorRecoveryAttempts = 0
        recentTronOverviews.removeAll()
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.tick()
            if !self.hasTransientWalletError {
                self.errorRecoveryAttempts = 0
            }
            self.restartLoop()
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
        let fiatChanged = oldConfig.settings.fiatCurrency != sanitized.settings.fiatCurrency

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
        if fiatChanged {
            for id in runtimesByID.keys {
                guard var rt = runtimesByID[id] else { continue }
                rt.priceCNY = nil
                rt.valueCNY = nil
                for i in rt.extraHoldings.indices {
                    rt.extraHoldings[i].priceCNY = nil
                    rt.extraHoldings[i].valueCNY = nil
                }
                runtimesByID[id] = rt
            }
        }
        if intervalChanged {
            restartLoop()
        }
        onStateChange?()
        if endpointProvidersChanged || priceProviderChanged || testnetChanged || fiatChanged || needsWalletRefresh {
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
        errorRecoveryAttempts = 0
        recentTronOverviews.removeAll()
        await tick()
        if !hasTransientWalletError {
            errorRecoveryAttempts = 0
        }
        restartLoop()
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
        let activeFiat = config.settings.fiatCurrency
        var priceIDs: Set<String> = []
        var needsTetherFX = false
        for id in snapshotIDs {
            guard let rt = runtimesByID[id], rt.config.enabled, rt.resolved.error == nil else { continue }
            if let pid = priceID(for: rt) { priceIDs.insert(pid) }
            for holding in rt.extraHoldings {
                if let pid = holding.priceId, !pid.isEmpty {
                    priceIDs.insert(pid)
                } else if holding.usdPrice != nil && activeFiat == .cny {
                    needsTetherFX = true
                }
            }
        }
        if needsTetherFX { priceIDs.insert("tether") }
        let prices = await priceService.prices(ids: Array(priceIDs), fiat: activeFiat)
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
                    } else if let usd = h.usdPrice {
                        if activeFiat == .usd {
                            rt.extraHoldings[i].priceCNY = usd
                            rt.extraHoldings[i].valueCNY = h.balanceDisplay * usd
                        } else if let fx = tetherCNY {
                            let cnyRate = usd * fx
                            rt.extraHoldings[i].priceCNY = cnyRate
                            rt.extraHoldings[i].valueCNY = h.balanceDisplay * cnyRate
                        }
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
        let excluded = excludingContract?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // Try Blockscout first (when not cooling down after 403/429).
        var blockscoutBalances: [BlockscoutTokenBalance]?
        if let cached = cache[addrKey] {
            blockscoutBalances = cached
        } else if (blockscoutCooldownUntil.map { Date() >= $0 } ?? true) {
            if (try? await ethApi.chainId()) == 1 {
                do {
                    let fetched = try await explorerApi.ethTokenBalances(address20: owner)
                    blockscoutCooldownUntil = nil
                    cache[addrKey] = fetched
                    blockscoutBalances = fetched
                } catch let err as NSError where err.domain == "HTTP" && (err.code == 403 || err.code == 429) {
                    blockscoutCooldownUntil = Date().addingTimeInterval(600)
                } catch {
                    // Fall through to Multicall3 RPC fallback.
                }
            } else {
                return ([], [])
            }
        }

        if let balances = blockscoutBalances {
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

        // Multicall3 RPC fallback: fetch all 9 verified mainnet ERC-20 balances in a single eth_call.
        guard (try? await ethApi.chainId()) == 1 else { return ([], []) }
        let entries = TokenCatalog.ethTokens.compactMap { entry -> (TokenCatalog.Entry, [UInt8])? in
            guard entry.contract.lowercased() != excluded,
                  let bytes = ETHAddress.parse(entry.contract) else { return nil }
            return (entry, bytes)
        }
        guard !entries.isEmpty,
              let batch = try? await ethApi.multicall3ERC20Balances(contracts: entries.map(\.1), owner: owner),
              batch.count == entries.count else {
            return ([], [])
        }
        var holdings: [TokenHolding] = []
        for (pair, maybeRaw) in zip(entries, batch) {
            guard let raw = maybeRaw, !raw.isZero else { continue }
            let entry = pair.0
            holdings.append(TokenHolding(
                id: entry.contract.lowercased(),
                contract: entry.contract,
                symbol: entry.symbol,
                decimals: entry.decimals,
                balanceRaw: raw,
                balanceDisplay: raw.toDouble(decimals: entry.decimals),
                priceId: entry.priceId,
                usdPrice: nil,
                isKnown: true
            ))
        }
        return (holdings, [])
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

    // MARK: - Threshold evaluation & auto-transfer

    func resetAutoTransferFailures(walletID: String) {
        loggedNotReadyByWalletID.removeValue(forKey: walletID)
        if var rt = runtimesByID[walletID] {
            rt.consecutiveAutoFailures = 0
            runtimesByID[walletID] = rt
            onStateChange?()
        }
    }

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
            rt.pendingAutoTransferApproval = false
        }
        runtimesByID[walletID] = rt

        // Auto-transfer gating.
        guard settings.autoSweepMaster, rt.config.sweepEnabled else {
            if rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[walletID] = rt
            }
            return
        }
        guard rt.isAboveThreshold else { return }
        guard rt.consecutiveTriggers >= max(1, settings.minConsecutiveTriggers) else { return }

        let readiness = Self.evaluateAutoTransferReadiness(
            rt: rt,
            settings: settings,
            allWallets: config.wallets,
            addressBook: config.addressBook
        )
        guard readiness.isReady, let target = readiness.resolvedTarget else {
            let reason = readiness.issues.first ?? "自动转账配置未就绪"
            if loggedNotReadyByWalletID[walletID] != reason {
                loggedNotReadyByWalletID[walletID] = reason
                eventLog.log("warn", "跳过自动转账 [\(rt.displayName)]：\(reason)")
            }
            if rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[walletID] = rt
            }
            return
        }
        loggedNotReadyByWalletID.removeValue(forKey: walletID)

        if settings.autoTransferMode == .confirmNotify {
            if !rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = true
                rt.status = .ready
                runtimesByID[walletID] = rt
                let label = readiness.resolvedTargetLabel ?? Format.shortAddress(target)
                eventLog.log("info", "达到自动转账阈值，待人工确认 [\(rt.displayName)] → \(label)")
                if settings.notifyEnabled {
                    Notifier.shared.notify(
                        title: "CryptoSweep 待确认转出",
                        body: "\(rt.displayName) 已达阈值，点击菜单栏卡片确认转出至 \(label)"
                    )
                }
                onStateChange?()
            }
            return
        }

        if let last = rt.lastSweepAt, Date().timeIntervalSince(last) < Double(settings.clampedInterval) * 2 {
            return // cooldown: wait for the balance to settle
        }

        await performAutoTransfer(walletID: walletID, target: target, manual: false)
    }

    /// CLI / explicit trigger (legacy `--sweep` compatibility) — requires a valid pre-bound target.
    func manualSweep(walletID: String) async {
        guard let rt = runtimesByID[walletID] else { return }
        let readiness = Self.evaluateAutoTransferReadiness(
            rt: rt,
            settings: config.settings,
            allWallets: config.wallets,
            addressBook: config.addressBook
        )
        guard let target = readiness.resolvedTarget, readiness.issues.filter({ !$0.contains("阈值") }).isEmpty else {
            let reason = readiness.issues.first ?? "未绑定有效的收款目标钱包"
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：\(reason)")
            return
        }
        await performAutoTransfer(walletID: walletID, target: target, manual: true)
    }

    // MARK: - Transfer ordering, saved destinations & readiness evaluation

    /// Enforces safe transfer ordering: tokens (ERC20/TRC20) ALWAYS before native coin (ETH/TRX/BTC),
    /// descending fiat value within each group, so gas coin is never drained before tokens leave.
    static nonisolated func orderedForTransfer<T>(
        _ items: [T],
        isNative: (T) -> Bool,
        value: (T) -> Double?
    ) -> [T] {
        items.sorted { lhs, rhs in
            let ln = isNative(lhs)
            let rn = isNative(rhs)
            if ln != rn { return !ln } // tokens first, native last
            let lv = value(lhs) ?? -1
            let rv = value(rhs) ?? -1
            return lv > rv
        }
    }

    private static nonisolated func normalizedAddressKey(_ address: String, baseChain: Chain) -> String {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if baseChain == .eth, let bytes = ETHAddress.parse(trimmed) {
            return ("0x" + Hex.encode(bytes)).lowercased()
        }
        if baseChain == .tron, let bytes = TRONAddress.parse(trimmed), let b58 = TRONAddress.toBase58Check(bytes) {
            return b58
        }
        return trimmed
    }

    /// Lists all saved same-chain destinations (local saved wallets + address book), excluding the source address.
    /// Sorted: verified vault wallets → other saved wallets → address book contacts.
    static nonisolated func savedDestinations(
        for baseChain: Chain,
        excludingSource sourceAddress: String,
        wallets: [WalletConfig],
        addressBook: [AddressBookEntry],
        testnet: Bool
    ) -> [SavedDestination] {
        let srcKey = sourceAddress.isEmpty ? "" : normalizedAddressKey(sourceAddress, baseChain: baseChain)
        var seen: Set<String> = []
        var walletDests: [SavedDestination] = []

        for w in wallets where WalletGenerator.baseChain(for: w.chain) == baseChain {
            let resolved = WalletResolver.resolve(w, testnet: testnet)
            guard resolved.error == nil, !resolved.address.isEmpty else { continue }
            let key = normalizedAddressKey(resolved.address, baseChain: baseChain)
            guard key != srcKey, !seen.contains(key) else { continue }
            seen.insert(key)
            let displayLabel = w.name.isEmpty ? Format.shortAddress(resolved.address) : w.name
            walletDests.append(SavedDestination(
                id: "wallet-\(w.id)",
                label: displayLabel,
                address: resolved.address,
                baseChain: baseChain,
                source: .savedWallet(walletID: w.id, isVault: w.isVault || w.generated, verified: w.verifiedLocally)
            ))
        }

        walletDests.sort { lhs, rhs in
            if lhs.isVault != rhs.isVault { return lhs.isVault }
            if lhs.isVerified != rhs.isVerified { return lhs.isVerified }
            return lhs.label < rhs.label
        }

        var contactDests: [SavedDestination] = []
        for c in addressBook where c.chain == baseChain {
            let addr = c.address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !addr.isEmpty else { continue }
            let check = validateRecipient(addr, baseChain: baseChain, sourceAddress: sourceAddress, testnet: testnet)
            guard check.isValid, !check.isSelfTransfer else { continue }
            let key = normalizedAddressKey(addr, baseChain: baseChain)
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            contactDests.append(SavedDestination(
                id: "contact-\(c.id)",
                label: c.label.isEmpty ? Format.shortAddress(addr) : c.label,
                address: addr,
                baseChain: baseChain,
                source: .addressBook(contactID: c.id)
            ))
        }

        return walletDests + contactDests
    }

    /// Evaluates whether a wallet is ready for threshold-triggered automatic transfers.
    static nonisolated func evaluateAutoTransferReadiness(
        rt: WalletRuntime,
        settings: Settings,
        allWallets: [WalletConfig],
        addressBook: [AddressBookEntry] = []
    ) -> AutoTransferReadiness {
        var issues: [String] = []
        var warnings: [String] = []
        var resolvedTarget: String?
        var resolvedTargetLabel: String?

        if rt.config.isVault {
            issues.append("收款冷钱包默认禁止自动转出（防止循环互转）")
        }
        if rt.resolved.error != nil {
            issues.append("钱包配置无效，请先修复")
        } else if !rt.resolved.canSweep {
            issues.append("仅查询钱包（无私钥），无法自动转出")
        }
        if rt.config.threshold <= 0 {
            issues.append("未设置触发阈值（需大于 0）")
        }

        let targetTrim = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if targetTrim.isEmpty {
            issues.append("未绑定收款目标钱包（请先选择已有钱包或创建并验证新冷钱包）")
        } else {
            let v = validateRecipient(targetTrim, baseChain: rt.baseChain, sourceAddress: rt.resolved.address, testnet: settings.testnet)
            if !v.isValid {
                issues.append("收款目标地址无效：\(v.message)")
            } else if v.isSelfTransfer {
                issues.append("收款目标地址与源钱包相同，已拦截自转")
            } else {
                resolvedTarget = targetTrim
                let targetKey = normalizedAddressKey(targetTrim, baseChain: rt.baseChain)
                for other in allWallets where other.id != rt.config.id && WalletGenerator.baseChain(for: other.chain) == rt.baseChain {
                    let otherRes = WalletResolver.resolve(other, testnet: settings.testnet)
                    if otherRes.error == nil && normalizedAddressKey(otherRes.address, baseChain: rt.baseChain) == targetKey {
                        resolvedTargetLabel = other.name.isEmpty ? Format.shortAddress(otherRes.address) : other.name
                        if other.sweepEnabled {
                            issues.append("目标钱包「\(resolvedTargetLabel ?? "")」也开启了自动转出，存在循环转账风险")
                        }
                        break
                    }
                }
                if resolvedTargetLabel == nil {
                    if let contact = addressBook.first(where: {
                        $0.chain == rt.baseChain && normalizedAddressKey($0.address, baseChain: rt.baseChain) == targetKey
                    }) {
                        resolvedTargetLabel = contact.label
                    }
                }
            }
        }

        if let paused = rt.config.autoTransferPausedReason, !paused.isEmpty {
            warnings.append(paused)
        }
        if rt.config.chain == .trc20 || (rt.config.chain == .tron && rt.config.includeExtraTokensOnAutoTransfer) {
            if settings.tronFeeLimitSun == 0 {
                warnings.append("TRON 手续费上限为 0 sun，若可用能量不足 65,000 将跳过自动转出")
            }
        }
        if rt.config.chain == .erc20 {
            if let ethExtra = rt.extraHoldings.first(where: { $0.id == "native" }), ethExtra.balanceRaw.isZero {
                warnings.append("当前地址 ETH 余额为 0，无法支付 ERC20 Gas")
            } else if rt.lastChecked != nil && !rt.extraHoldings.contains(where: { $0.id == "native" }) {
                warnings.append("当前地址 ETH 余额为 0，无法支付 ERC20 Gas")
            }
        }
        if (rt.config.chain == .eth || rt.config.chain == .tron) && rt.config.includeExtraTokensOnAutoTransfer && rt.config.nativeGasReserve <= 0 && rt.config.sweepMode == .all {
            warnings.append("建议设置原生币保底 Gas 留存，防止后续新到账代币缺少燃料")
        }

        return AutoTransferReadiness(
            isReady: issues.isEmpty,
            issues: issues,
            warnings: warnings,
            resolvedTarget: resolvedTarget,
            resolvedTargetLabel: resolvedTargetLabel
        )
    }

    /// Builds the full list of recognized assets + transfer eligibility for a wallet (shared by Detail & Wizard).
    static nonisolated func buildWalletTransferAssets(
        rt: WalletRuntime,
        snapshot: AddressLookupResult?,
        tronFeeLimitSun: Int
    ) -> [WalletTransferAssetEntry] {
        let primaryContract = rt.config.token?.contract.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let primaryContractLower = primaryContract.lowercased()
        let baseChain = rt.baseChain
        let isBusy = (rt.status == .sweeping)
        let hasConfigError = (rt.resolved.error != nil)

        if let snap = snapshot {
            let nativeRaw: U256? = snap.holdings.first(where: { $0.id == "native" })?.balanceRaw ?? .zero
            return snap.holdings.map { h in
                let isNative = (h.id == "native")
                let isPrimary: Bool
                if isNative {
                    isPrimary = (rt.config.chain == .btc || rt.config.chain == .eth || rt.config.chain == .tron)
                } else {
                    isPrimary = !primaryContractLower.isEmpty && h.contract.lowercased() == primaryContractLower
                }
                let asset = TransferAsset(
                    id: h.id, baseChain: baseChain, symbol: h.symbol, contract: h.contract,
                    decimals: h.decimals, balanceRaw: h.balanceRaw, balanceDisplay: h.balanceDisplay,
                    priceCNY: h.priceCNY, isNative: isNative, isKnown: h.isKnown
                )
                let elig = evaluateTransferEligibility(
                    canSweep: rt.resolved.canSweep, isBusy: isBusy, hasConfigError: hasConfigError,
                    asset: asset, nativeBalanceRaw: isNative ? h.balanceRaw : nativeRaw, tronFeeLimitSun: tronFeeLimitSun
                )
                return WalletTransferAssetEntry(asset: asset, eligibility: elig, isPrimary: isPrimary)
            }
        }

        let primaryIsNative = (rt.config.chain == .btc || rt.config.chain == .eth || rt.config.chain == .tron)
        let nativeRaw: U256? = {
            if primaryIsNative { return rt.balanceRaw }
            if let nativeExtra = rt.extraHoldings.first(where: { $0.id == "native" }) { return nativeExtra.balanceRaw }
            return rt.lastChecked != nil ? .zero : nil
        }()

        let primaryAsset = TransferAsset(
            id: primaryIsNative ? "native" : primaryContractLower,
            baseChain: baseChain, symbol: rt.resolved.symbol,
            contract: primaryIsNative ? "" : primaryContract,
            decimals: rt.decimals, balanceRaw: rt.balanceRaw, balanceDisplay: rt.balanceDisplay,
            priceCNY: rt.priceCNY, isNative: primaryIsNative, isKnown: true
        )
        let primaryElig = evaluateTransferEligibility(
            canSweep: rt.resolved.canSweep, isBusy: isBusy, hasConfigError: hasConfigError,
            asset: primaryAsset, nativeBalanceRaw: primaryIsNative ? rt.balanceRaw : nativeRaw, tronFeeLimitSun: tronFeeLimitSun
        )
        var list: [WalletTransferAssetEntry] = [
            WalletTransferAssetEntry(asset: primaryAsset, eligibility: primaryElig, isPrimary: true)
        ]

        for h in rt.extraHoldings {
            let isNative = (h.id == "native")
            let asset = TransferAsset(
                id: h.id, baseChain: baseChain, symbol: h.symbol, contract: h.contract,
                decimals: h.decimals, balanceRaw: h.balanceRaw, balanceDisplay: h.balanceDisplay,
                priceCNY: h.priceCNY, isNative: isNative, isKnown: h.isKnown
            )
            let elig = evaluateTransferEligibility(
                canSweep: rt.resolved.canSweep, isBusy: isBusy, hasConfigError: hasConfigError,
                asset: asset, nativeBalanceRaw: isNative ? h.balanceRaw : nativeRaw, tronFeeLimitSun: tronFeeLimitSun
            )
            list.append(WalletTransferAssetEntry(asset: asset, eligibility: elig, isPrimary: false))
        }
        return list
    }

    // MARK: - Create & verify vault wallet (closed-loop)

    /// Generates a new receiving vault wallet, persists it locally, verifies cryptographic derivation
    /// + sign/verify/public-key recovery + disk read-back, and runs a non-blocking read-only node check.
    func createAndVerifyVaultWallet(
        baseChain: Chain,
        name: String? = nil,
        forSourceWalletID: String? = nil
    ) async -> WalletGenerator.VerificationReport {
        let chain = WalletGenerator.baseChain(for: baseChain)
        let testnet = config.settings.testnet
        guard let generated = WalletGenerator.generate(baseChain: chain, testnet: testnet) else {
            return WalletGenerator.VerificationReport(
                wallet: WalletConfig(),
                address: "",
                steps: [
                    WalletGenerator.VerificationStep(
                        id: "generate",
                        title: "生成新钱包",
                        passed: false,
                        isAdvisory: false,
                        detail: "密码学密钥生成失败"
                    )
                ],
                warning: nil
            )
        }

        let trimmedName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let chainTag: String = {
            switch chain {
            case .btc: return "BTC"
            case .eth, .erc20: return "ETH"
            case .tron, .trc20: return "TRON"
            }
        }()

        var newWallet = WalletConfig()
        newWallet.name = trimmedName.isEmpty ? "\(chainTag) 收款冷钱包 \(Self.shortTimestamp.string(from: Date()))" : trimmedName
        newWallet.chain = generated.chain
        newWallet.mnemonic = generated.mnemonic
        newWallet.privateKey = generated.privateKeyHex
        newWallet.derivationPath = generated.derivationPath
        newWallet.isVault = true
        newWallet.sweepEnabled = false
        newWallet.verifiedLocally = false
        newWallet.generated = true
        newWallet.generatedBy = forSourceWalletID ?? ""
        newWallet.generatedAt = Self.isoFormatter.string(from: Date())
        newWallet.enabled = true

        // Steps 1 & 2: Cryptographic derivation + Secp256k1 sign/verify/recover self-check.
        var steps = WalletGenerator.verifyCryptographically(
            wallet: newWallet,
            expectedAddress: generated.address,
            testnet: testnet
        )
        guard steps.allSatisfy(\.passed) else {
            eventLog.log("error", "新建冷钱包密码学校验失败，已中止保存")
            return WalletGenerator.VerificationReport(wallet: newWallet, address: generated.address, steps: steps, warning: nil)
        }

        // Persist locally & Step 3: Real disk read-back verification.
        let previousConfig = config
        var persistedConfig = config
        persistedConfig.upsert(newWallet)
        do {
            try persistedConfig.save()
        } catch {
            steps.append(WalletGenerator.VerificationStep(
                id: "disk",
                title: "本地持久化回读校验",
                passed: false,
                isAdvisory: false,
                detail: "写入本地配置失败：\(error.localizedDescription)"
            ))
            eventLog.log("error", "保存新建冷钱包失败: \(error.localizedDescription)")
            return WalletGenerator.VerificationReport(wallet: newWallet, address: generated.address, steps: steps, warning: nil)
        }

        let diskStep = WalletGenerator.verifyPersistedOnDisk(
            walletID: newWallet.id,
            expectedAddress: generated.address,
            testnet: testnet
        )
        steps.append(diskStep)

        guard diskStep.passed else {
            // Roll back disk file to previous good config if read-back failed.
            try? previousConfig.save()
            eventLog.log("error", "新建冷钱包磁盘回读校验失败，已回滚配置")
            return WalletGenerator.VerificationReport(wallet: newWallet, address: generated.address, steps: steps, warning: nil)
        }

        // Mark verifiedLocally = true and commit to active engine state.
        newWallet.verifiedLocally = true
        persistedConfig.upsert(newWallet)
        do {
            try persistedConfig.save()
        } catch {
            // Non-fatal: wallet is already verified on disk, keep flag in memory too.
            eventLog.log("warn", "更新冷钱包验证标记失败: \(error.localizedDescription)")
        }
        config = persistedConfig
        rebuildRuntimes()
        onConfigChange?()
        eventLog.log("info", "已创建并验证收款冷钱包「\(newWallet.name)」: \(generated.address)")

        // Step 4 (advisory): Read-only on-chain check & TRON activation guidance.
        var advisoryWarning: String?
        let chainStep: WalletGenerator.VerificationStep
        switch chain {
        case .btc:
            do {
                let utxos = try await btcApi.utxos(address: generated.address)
                chainStep = WalletGenerator.VerificationStep(
                    id: "chain",
                    title: "链上只读连通性检查",
                    passed: true,
                    isAdvisory: true,
                    detail: utxos.isEmpty ? "BTC 节点可达，新地址为空（0 UTXO），可安全接收" : "BTC 节点可达（已有 \(utxos.count) 个 UTXO）"
                )
            } catch {
                chainStep = WalletGenerator.VerificationStep(
                    id: "chain",
                    title: "链上只读连通性检查",
                    passed: false,
                    isAdvisory: true,
                    detail: "本地验证已全部通过，但节点暂不可达：\(error.localizedDescription)"
                )
            }
        case .eth, .erc20:
            if let ethBytes = ETHAddress.parse(generated.address) {
                do {
                    let bal = try await ethApi.balance(address: ethBytes)
                    chainStep = WalletGenerator.VerificationStep(
                        id: "chain",
                        title: "链上只读连通性检查",
                        passed: true,
                        isAdvisory: true,
                        detail: bal.isZero ? "EVM 节点可达，新地址余额为 0 ETH，可直接接收 ETH / ERC20" : "EVM 节点可达，地址可正常查询"
                    )
                } catch {
                    chainStep = WalletGenerator.VerificationStep(
                        id: "chain",
                        title: "链上只读连通性检查",
                        passed: false,
                        isAdvisory: true,
                        detail: "本地验证已全部通过，但 RPC 暂不可达：\(error.localizedDescription)"
                    )
                }
            } else {
                chainStep = WalletGenerator.VerificationStep(id: "chain", title: "链上只读连通性检查", passed: false, isAdvisory: true, detail: "地址解析异常")
            }
        case .tron, .trc20:
            do {
                let ov = try await tronApi.accountOverview(address: generated.address)
                if !ov.isActivated {
                    advisoryWarning = "新建 TRON 地址尚未激活：首笔转入 TRX 会额外扣除约 1 TRX 激活费；若直接转入 USDT (TRC20) 消耗能量约翻倍（≈13 万能量），建议先小额转入 TRX 激活。"
                }
                chainStep = WalletGenerator.VerificationStep(
                    id: "chain",
                    title: "链上只读连通性检查",
                    passed: true,
                    isAdvisory: true,
                    detail: ov.isActivated ? "TRON 节点可达，地址已激活" : "TRON 节点可达，地址合法（新地址未激活，可接收首笔转入）"
                )
            } catch {
                advisoryWarning = "新建 TRON 地址首笔转入 TRX 会扣除约 1 TRX 激活费；首笔直接转入 TRC20 消耗能量约翻倍。"
                chainStep = WalletGenerator.VerificationStep(
                    id: "chain",
                    title: "链上只读连通性检查",
                    passed: false,
                    isAdvisory: true,
                    detail: "本地验证已全部通过，但 TRON 节点暂不可达：\(error.localizedDescription)"
                )
            }
        }
        steps.append(chainStep)

        return WalletGenerator.VerificationReport(
            wallet: newWallet,
            address: generated.address,
            steps: steps,
            warning: advisoryWarning
        )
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
            return .unavailable(reason: "正在执行转账，请稍候")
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

    /// Estimates network fee / Energy / Bandwidth prior to confirming a manual transfer.
    func estimateTransferFee(
        walletID: String,
        asset: TransferAsset,
        amountMode: TransferAmountMode,
        recipient: String?,
        nativeGasReserveRaw: U256 = .zero
    ) async -> TransferFeeEstimate? {
        guard let rt = runtimesByID[walletID] else { return nil }
        let nativePrice: Double? = {
            if asset.isNative { return asset.priceCNY }
            switch asset.baseChain {
            case .eth, .erc20:
                return rt.extraHoldings.first(where: { $0.id == "native" })?.priceCNY
            case .tron, .trc20:
                return rt.extraHoldings.first(where: { $0.id == "native" })?.priceCNY
            case .btc:
                return rt.priceCNY
            }
        }()
        return await TxService.estimateFee(
            rt: rt,
            asset: asset,
            amountMode: amountMode,
            recipient: recipient,
            settings: config.settings,
            btcApi: btcApi,
            ethApi: ethApi,
            tronApi: tronApi,
            nativePriceFiat: nativePrice,
            nativeGasReserveRaw: nativeGasReserveRaw
        )
    }

    /// Queries TRON Energy / Bandwidth for display in WalletDetailView.
    func fetchTronResource(address: String) async -> TronApi.AccountResource? {
        try? await tronApi.accountResource(address: address)
    }

    /// Executes an explicit user-initiated transfer of either the primary coin or any verified token on the wallet.
    func manualTransfer(
        walletID: String,
        asset: TransferAsset,
        recipient: String,
        amountMode: TransferAmountMode
    ) async throws -> TransferOutcome {
        guard !sweepingIDs.contains(walletID) else {
            throw engineError("钱包正在执行转账，请稍候")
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
                outcome = try await TxService.sendBTC(
                    rt: rt, target: trimmedTarget, symbol: asset.symbol,
                    plan: TxService.BTCPlan(mode: amountMode, reserveThresholdSats: .zero, isExcessSweep: false),
                    settings: config.settings, btcApi: btcApi, dryRun: dryRun,
                    logTag: "转账", eventLog: eventLog
                )
            case .eth:
                outcome = try await TxService.sendETH(
                    rt: rt, isToken: !asset.isNative, contractAddress: asset.contract,
                    symbol: asset.symbol, decimals: asset.decimals, target: trimmedTarget,
                    amountMode: amountMode, excessReserveRaw: nil,
                    ethApi: ethApi, dryRun: dryRun, logTag: "转账", eventLog: eventLog
                )
            case .tron:
                outcome = try await TxService.sendTRON(
                    rt: rt, isToken: !asset.isNative, contractAddress: asset.contract,
                    symbol: asset.symbol, decimals: asset.decimals, target: trimmedTarget,
                    amountMode: amountMode, excessReserveRaw: nil,
                    settings: config.settings, tronApi: tronApi, dryRun: dryRun,
                    logTag: "转账", eventLog: eventLog
                )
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

    /// Executes one or more user-selected asset transfers in safe order (tokens FIRST, native coin LAST).
    func manualTransferBatch(
        walletID: String,
        items: [BatchTransferPlanItem],
        recipient: String,
        onItemUpdate: ((Int, BatchTransferOutcomeItem) -> Void)? = nil
    ) async -> [BatchTransferOutcomeItem] {
        let ordered = Self.orderedForTransfer(
            items,
            isNative: { $0.asset.isNative },
            value: { item in item.asset.priceCNY.map { item.asset.balanceDisplay * $0 } }
        )
        guard !ordered.isEmpty else { return [] }
        guard !sweepingIDs.contains(walletID) else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: "钱包正在执行转账，请稍候") }
        }
        guard var rt = runtimesByID[walletID] else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: "未找到该钱包") }
        }
        guard rt.resolved.error == nil else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: "钱包配置无效，无法转账") }
        }
        guard rt.resolved.canSweep else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: "仅查询钱包（无私钥），无法发起转账") }
        }
        let trimmedTarget = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let validation = Self.validateRecipient(
            trimmedTarget,
            baseChain: rt.baseChain,
            sourceAddress: rt.resolved.address,
            testnet: config.settings.testnet
        )
        guard validation.isValid else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: validation.message) }
        }

        sweepingIDs.insert(walletID)
        defer { sweepingIDs.remove(walletID) }

        rt.status = .sweeping
        rt.lastError = nil
        runtimesByID[walletID] = rt
        onStateChange?()

        let dryRun = config.settings.sweepDryRun
        var results: [BatchTransferOutcomeItem] = []
        var tokenFailed = false
        var lastTxid: String?

        for (idx, item) in ordered.enumerated() {
            if item.asset.isNative && tokenFailed {
                let skipped = BatchTransferOutcomeItem(
                    id: item.id,
                    asset: item.asset,
                    outcome: nil,
                    error: "前置代币转出失败，已自动跳过原生币转出以保留 Gas/能量"
                )
                results.append(skipped)
                onItemUpdate?(idx, skipped)
                continue
            }
            do {
                let outcome: TransferOutcome
                let reserve = (item.asset.isNative && item.mode == .all) ? item.nativeGasReserveRaw : nil
                switch item.asset.baseChain {
                case .btc:
                    outcome = try await TxService.sendBTC(
                        rt: rt, target: trimmedTarget, symbol: item.asset.symbol,
                        plan: TxService.BTCPlan(mode: item.mode, reserveThresholdSats: .zero, isExcessSweep: false),
                        settings: config.settings, btcApi: btcApi, dryRun: dryRun,
                        logTag: "转出", eventLog: eventLog
                    )
                case .eth:
                    outcome = try await TxService.sendETH(
                        rt: rt, isToken: !item.asset.isNative, contractAddress: item.asset.contract,
                        symbol: item.asset.symbol, decimals: item.asset.decimals, target: trimmedTarget,
                        amountMode: item.mode, excessReserveRaw: reserve,
                        ethApi: ethApi, dryRun: dryRun, logTag: "转出", eventLog: eventLog
                    )
                case .tron:
                    outcome = try await TxService.sendTRON(
                        rt: rt, isToken: !item.asset.isNative, contractAddress: item.asset.contract,
                        symbol: item.asset.symbol, decimals: item.asset.decimals, target: trimmedTarget,
                        amountMode: item.mode, excessReserveRaw: reserve,
                        settings: config.settings, tronApi: tronApi, dryRun: dryRun,
                        logTag: "转出", eventLog: eventLog
                    )
                default:
                    throw engineError("不支持的链类型")
                }
                lastTxid = outcome.txid
                let res = BatchTransferOutcomeItem(id: item.id, asset: item.asset, outcome: outcome, error: nil)
                results.append(res)
                onItemUpdate?(idx, res)
                eventLog.log("sweep", "\(dryRun ? "[dry-run] " : "")转出成功 [\(rt.displayName)]: \(outcome.sentAmountText) → \(trimmedTarget) (\(outcome.txid))")
                if !dryRun && idx < ordered.count - 1 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            } catch {
                if !item.asset.isNative { tokenFailed = true }
                let res = BatchTransferOutcomeItem(id: item.id, asset: item.asset, outcome: nil, error: error.localizedDescription)
                results.append(res)
                onItemUpdate?(idx, res)
                eventLog.log("error", "转出失败 [\(rt.displayName)] \(item.asset.symbol): \(error.localizedDescription)")
            }
        }

        let anySuccess = results.contains(where: \.succeeded)
        let firstError = results.first(where: { $0.error != nil })?.error
        if anySuccess && !dryRun {
            recentTronOverviews.removeValue(forKey: rt.resolved.address)
        }
        if var updated = runtimesByID[walletID] {
            if let tx = lastTxid {
                updated.lastSweepTx = tx
                updated.lastSweepAt = Date()
            }
            if anySuccess {
                updated.pendingAutoTransferApproval = false
                updated.consecutiveAutoFailures = 0
                updated.status = .idle
                updated.lastError = nil
            } else if let err = firstError {
                updated.status = .error
                updated.lastError = "转出失败: \(err)"
            } else {
                updated.status = .idle
            }
            runtimesByID[walletID] = updated
        }
        if anySuccess && config.settings.notifyEnabled {
            let count = results.filter(\.succeeded).count
            Notifier.shared.notify(
                title: dryRun ? "CryptoSweep 模拟转出完成" : "CryptoSweep 转出已广播",
                body: "\(rt.displayName)：完成 \(count) 笔转出 → \(Format.shortAddress(trimmedTarget))"
            )
        }
        onStateChange?()
        return results
    }

    /// Pre-flight on-chain fuel check before automatic broadcast (prevents blind OUT_OF_ENERGY burns).
    private func preflightAutoTransferOnChain(
        rt: WalletRuntime,
        includesTRC20: Bool,
        includesERC20: Bool
    ) async throws {
        if includesTRC20 {
            if let res = try? await tronApi.accountResource(address: rt.resolved.address) {
                if res.energyAvailable < 65_000 {
                    if config.settings.tronFeeLimitSun == 0 {
                        throw engineError("TRON 可用能量不足（\(res.energyAvailable) < 65,000）且 fee_limit = 0，已跳过避免链上失败")
                    }
                    let trxSun = (try? await tronApi.trxBalance(address: rt.resolved.address)) ?? 0
                    let minBurnSun = UInt64(min(config.settings.tronFeeLimitSun, 15_000_000))
                    if trxSun < minBurnSun {
                        throw engineError("TRON 能量不足且 TRX 余额不足燃烧费（需约 \(String(format: "%.2f", Double(minBurnSun) / 1e6)) TRX），已跳过避免白烧手续费")
                    }
                }
            }
        }
        if includesERC20, let ethAddr = rt.resolved.ethAddress {
            let ethBal = try await ethApi.balance(address: ethAddr)
            if ethBal.isZero {
                throw engineError("ETH 余额为 0，无法支付 ERC20 Gas，已跳过自动转账")
            }
        }
    }

    private func performAutoTransfer(walletID: String, target: String, manual: Bool) async {
        guard !sweepingIDs.contains(walletID) else {
            eventLog.log("warn", "钱包正在转账中，已忽略重复触发")
            return
        }
        guard var rt = runtimesByID[walletID] else { return }
        guard rt.resolved.error == nil else {
            eventLog.log("error", "钱包「\(rt.displayName)」配置无效，无法自动转账")
            return
        }
        sweepingIDs.insert(walletID)
        defer { sweepingIDs.remove(walletID) }

        rt.status = .sweeping
        rt.lastError = nil
        runtimesByID[walletID] = rt
        onStateChange?()

        let tag = manual ? "手动触发转账" : "自动转账"
        eventLog.log("sweep", "\(tag)开始 [\(rt.displayName)] → \(target)")

        do {
            let dryRun = config.settings.sweepDryRun

            // Determine extra recognized tokens to send BEFORE primary native coin when enabled.
            let extraTokensToSend: [TokenHolding] = {
                guard rt.config.includeExtraTokensOnAutoTransfer,
                      rt.config.chain == .eth || rt.config.chain == .tron else { return [] }
                return rt.extraHoldings.filter { $0.id != "native" && $0.isKnown && !$0.balanceRaw.isZero }
            }()

            let includesTRC20 = (rt.config.chain == .trc20) || (rt.config.chain == .tron && !extraTokensToSend.isEmpty)
            let includesERC20 = (rt.config.chain == .erc20) || (rt.config.chain == .eth && !extraTokensToSend.isEmpty)
            try await preflightAutoTransferOnChain(rt: rt, includesTRC20: includesTRC20, includesERC20: includesERC20)

            var txids: [String] = []

            // 1. Send recognized extra tokens FIRST (so gas coin isn't drained first).
            for token in extraTokensToSend {
                if rt.config.chain == .eth {
                    let out = try await TxService.sendETH(
                        rt: rt, isToken: true, contractAddress: token.contract,
                        symbol: token.symbol, decimals: token.decimals, target: target,
                        amountMode: .all, excessReserveRaw: nil,
                        ethApi: ethApi, dryRun: dryRun, logTag: "自动转账", eventLog: eventLog
                    )
                    txids.append(out.txid)
                } else if rt.config.chain == .tron {
                    let out = try await TxService.sendTRON(
                        rt: rt, isToken: true, contractAddress: token.contract,
                        symbol: token.symbol, decimals: token.decimals, target: target,
                        amountMode: .all, excessReserveRaw: nil,
                        settings: config.settings, tronApi: tronApi, dryRun: dryRun,
                        logTag: "自动转账", eventLog: eventLog
                    )
                    txids.append(out.txid)
                }
                if !dryRun {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            }

            // 2. Send primary monitored asset (respecting threshold reserve and nativeGasReserve).
            let primaryTxid: String
            switch rt.config.chain {
            case .btc:
                primaryTxid = try await sweepBTC(rt, target: target, dryRun: dryRun)
            case .eth, .erc20:
                primaryTxid = try await sweepETH(rt, target: target, dryRun: dryRun)
            case .tron, .trc20:
                primaryTxid = try await sweepTRON(rt, target: target, dryRun: dryRun)
            }
            txids.append(primaryTxid)

            if !dryRun {
                recentTronOverviews.removeValue(forKey: rt.resolved.address)
            }
            guard var updated = runtimesByID[walletID] else {
                onStateChange?()
                return
            }
            updated.lastSweepTx = primaryTxid
            updated.lastSweepAt = Date()
            updated.status = .idle
            updated.consecutiveTriggers = 0
            updated.consecutiveAutoFailures = 0
            updated.pendingAutoTransferApproval = false
            runtimesByID[walletID] = updated
            if let idx = config.wallets.firstIndex(where: { $0.id == walletID }), config.wallets[idx].autoTransferPausedReason != nil {
                config.wallets[idx].autoTransferPausedReason = nil
                try? config.save()
                onConfigChange?()
            }
            let summaryTx = txids.count > 1 ? "\(txids.count) 笔交易（末笔 \(primaryTxid)）" : primaryTxid
            eventLog.log("sweep", "\(dryRun ? "[dry-run] " : "")\(tag)成功 [\(updated.displayName)]: \(summaryTx)")
            if config.settings.notifyEnabled {
                Notifier.shared.notify(
                    title: dryRun ? "CryptoSweep 模拟自动转账完成" : "CryptoSweep 自动转账成功",
                    body: "\(updated.displayName) 已转出：\(summaryTx)"
                )
            }
        } catch {
            guard var updated = runtimesByID[walletID] else {
                onStateChange?()
                return
            }
            updated.status = .error
            updated.lastError = "自动转账失败: \(error.localizedDescription)"
            if !manual {
                updated.consecutiveAutoFailures += 1
            }
            runtimesByID[walletID] = updated
            eventLog.log("error", "\(tag)失败 [\(rt.displayName)]: \(error.localizedDescription)")

            // Circuit breaker: pause per-wallet auto-transfer after repeated consecutive failures.
            let maxFailures = max(1, config.settings.maxConsecutiveAutoTransferFailures)
            if !manual && updated.consecutiveAutoFailures >= maxFailures {
                let pauseMsg = "连续失败 \(updated.consecutiveAutoFailures) 次已自动暂停：\(error.localizedDescription)"
                if let idx = config.wallets.firstIndex(where: { $0.id == walletID }) {
                    config.wallets[idx].sweepEnabled = false
                    config.wallets[idx].autoTransferPausedReason = pauseMsg
                    try? config.save()
                    rebuildRuntimes()
                    onConfigChange?()
                }
                eventLog.log("warn", "自动转账已熔断暂停 [\(rt.displayName)]：\(pauseMsg)")
                if config.settings.notifyEnabled {
                    Notifier.shared.notify(
                        title: "CryptoSweep 自动转账已熔断暂停",
                        body: "\(rt.displayName) \(pauseMsg)"
                    )
                }
            } else if config.settings.notifyEnabled {
                Notifier.shared.notify(
                    title: "CryptoSweep 自动转账失败",
                    body: "\(rt.displayName): \(error.localizedDescription)"
                )
            }
        }
        onStateChange?()
    }

    // MARK: - Chain transfer helpers for auto-transfer

    private func effectiveNativeReserve(rt: WalletRuntime, decimals: Int) throws -> U256? {
        var reserve: U256 = .zero
        if rt.config.sweepMode == .excess && rt.config.threshold > 0 {
            reserve = try requiredThresholdRaw(rt.config.threshold, decimals: decimals)
        }
        if rt.config.nativeGasReserve > 0 {
            let gasBuf = try requiredThresholdRaw(rt.config.nativeGasReserve, decimals: decimals)
            if gasBuf > reserve { reserve = gasBuf }
        }
        return reserve.isZero ? nil : reserve
    }

    private func sweepBTC(_ rt: WalletRuntime, target: String, dryRun: Bool) async throws -> String {
        let isExcess = (rt.config.sweepMode == .excess)
        let reserve = isExcess ? (try requiredThresholdRaw(rt.config.threshold, decimals: 8)) : .zero
        return try await TxService.sendBTC(
            rt: rt, target: target, symbol: rt.resolved.symbol,
            plan: TxService.BTCPlan(mode: .all, reserveThresholdSats: reserve, isExcessSweep: isExcess),
            settings: config.settings, btcApi: btcApi, dryRun: dryRun,
            logTag: "自动转账", eventLog: eventLog
        ).txid
    }

    private func sweepETH(_ rt: WalletRuntime, target: String, dryRun: Bool) async throws -> String {
        let isToken = (rt.config.chain == .erc20)
        let decimals = isToken ? (rt.config.token?.decimals ?? 18) : 18
        let reserve: U256?
        if isToken {
            reserve = (rt.config.sweepMode == .excess) ? (try requiredThresholdRaw(rt.config.threshold, decimals: decimals)) : nil
        } else {
            reserve = try effectiveNativeReserve(rt: rt, decimals: 18)
        }
        let contract = isToken ? (rt.config.token?.contract ?? "") : ""
        let walletID = rt.configID
        return try await TxService.sendETH(
            rt: rt, isToken: isToken, contractAddress: contract,
            symbol: rt.resolved.symbol, decimals: decimals, target: target,
            amountMode: .all, excessReserveRaw: reserve,
            ethApi: ethApi, dryRun: dryRun, logTag: "自动转账", eventLog: eventLog,
            onLiveBalance: { [weak self] liveRaw in
                guard let self, var latest = self.runtimesByID[walletID] else { return }
                latest.balanceRaw = liveRaw
                latest.balanceDisplay = liveRaw.toDouble(decimals: decimals)
                self.runtimesByID[walletID] = latest
            }
        ).txid
    }

    private func sweepTRON(_ rt: WalletRuntime, target: String, dryRun: Bool) async throws -> String {
        let isToken = (rt.config.chain == .trc20)
        let decimals = isToken ? (rt.config.token?.decimals ?? 6) : 6
        let reserve: U256?
        if isToken {
            reserve = (rt.config.sweepMode == .excess) ? (try requiredThresholdRaw(rt.config.threshold, decimals: decimals)) : nil
        } else {
            reserve = try effectiveNativeReserve(rt: rt, decimals: 6)
        }
        let contract = isToken ? (rt.config.token?.contract ?? "") : ""
        let walletID = rt.configID
        return try await TxService.sendTRON(
            rt: rt, isToken: isToken, contractAddress: contract,
            symbol: rt.resolved.symbol, decimals: decimals, target: target,
            amountMode: .all, excessReserveRaw: reserve,
            settings: config.settings, tronApi: tronApi, dryRun: dryRun,
            logTag: "自动转账", eventLog: eventLog,
            onLiveBalance: { [weak self] liveRaw in
                guard let self, var latest = self.runtimesByID[walletID] else { return }
                latest.balanceRaw = liveRaw
                latest.balanceDisplay = liveRaw.toDouble(decimals: decimals)
                self.runtimesByID[walletID] = latest
            }
        ).txid
    }

    // MARK: - Total value trigger

    private func checkTotalValueTrigger() {
        guard let trigger = config.settings.totalValueTriggerCNY, trigger > 0 else { return }
        let total = totalCNY
        let sym = config.settings.fiatCurrency.symbol
        if total >= trigger {
            if !totalTriggerNotified {
                totalTriggerNotified = true
                eventLog.log("info", String(format: "组合总价值 %@%.2f 达到提醒线 %@%.2f", sym, total, sym, trigger))
                if config.settings.notifyEnabled {
                    Notifier.shared.notify(title: "CryptoSweep 总值提醒",
                                           body: String(format: "监测组合总价值 %@%.2f 已达 %@%.2f", sym, total, sym, trigger))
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