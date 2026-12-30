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
    /// Set to `true` when extra-token discovery (e.g. ETH Blockscout + Multicall3 fallback or `eth_chainId`)
    /// failed on the latest balance tick, so auto-transfer fails closed instead of draining native gas.
    var extraHoldingsDiscoveryFailed: Bool = false
    /// Set to `true` on `.erc20` wallets when `eth_getBalance` failed transiently and no prior native gas
    /// entry exists, so manual ERC-20 transfer is not falsely disabled as "0 ETH".
    var ethNativeBalanceUnknown: Bool = false
    /// Active EVM chain native coin symbol (e.g. "POL", "BNB", "SepoliaETH") synchronized from `effectiveEvmChainId`.
    var evmNativeSymbol: String? = nil
    var unpricedTokenCount: Int { unpricedTokens.count }
    var lastChecked: Date? = nil
    var lastError: String? = nil
    /// Non-nil ONLY for balance-query failures (never transfer/broadcast errors),
    /// so accelerated 30s error-recovery polling never triggers rapid transfer retries.
    var lastQueryError: String? = nil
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
    /// Fails closed (`false`) if `config.threshold > 0` cannot be represented as a positive raw `U256`
    /// (e.g. sub-atomic dust below `10^-decimals`).
    /// In `.excess` mode, balance must be strictly greater than threshold so equal
    /// balance does not repeatedly trigger alerts and fail with "低于保留阈值".
    var isAboveThreshold: Bool {
        guard config.threshold > 0, let rawThresh = thresholdRaw, !rawThresh.isZero else { return false }
        return config.sweepMode == .excess ? (balanceRaw > rawThresh) : (balanceRaw >= rawThresh)
    }

    var displaySymbol: String {
        config.chain == .eth ? (evmNativeSymbol ?? resolved.symbol) : resolved.symbol
    }

    var balanceText: String {
        String(format: "%.8g", balanceDisplay) + " " + displaySymbol
    }

    var baseChain: Chain { WalletGenerator.baseChain(for: config.chain) }

    var primaryContractKey: String {
        switch config.chain {
        case .btc, .eth, .tron: return ""
        case .erc20, .trc20:
            return TokenCatalog.canonicalContract(config.token?.contract ?? "", baseChain: baseChain)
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
    let liveBalanceRaw: U256?
    let ethUsedNonce: UInt64?
    let ethMaxGasCostWei: U256?
    let tronEstimatedBurnSun: UInt64?
    let liveEthBalanceWei: U256?
    let liveTrxBalanceSun: UInt64?
    let tronEstimatedEnergyUsed: Int64?
    let tronEstimatedBandwidthUsed: Int64?
    let liveTronEnergyAvailable: Int64?
    let liveTronBandwidthAvailable: Int64?

    init(
        txid: String,
        dryRun: Bool,
        sentAmountText: String,
        recipient: String,
        liveBalanceRaw: U256? = nil,
        ethUsedNonce: UInt64? = nil,
        ethMaxGasCostWei: U256? = nil,
        tronEstimatedBurnSun: UInt64? = nil,
        liveEthBalanceWei: U256? = nil,
        liveTrxBalanceSun: UInt64? = nil,
        tronEstimatedEnergyUsed: Int64? = nil,
        tronEstimatedBandwidthUsed: Int64? = nil,
        liveTronEnergyAvailable: Int64? = nil,
        liveTronBandwidthAvailable: Int64? = nil
    ) {
        self.txid = txid
        self.dryRun = dryRun
        self.sentAmountText = sentAmountText
        self.recipient = recipient
        self.liveBalanceRaw = liveBalanceRaw
        self.ethUsedNonce = ethUsedNonce
        self.ethMaxGasCostWei = ethMaxGasCostWei
        self.tronEstimatedBurnSun = tronEstimatedBurnSun
        self.liveEthBalanceWei = liveEthBalanceWei
        self.liveTrxBalanceSun = liveTrxBalanceSun
        self.tronEstimatedEnergyUsed = tronEstimatedEnergyUsed
        self.tronEstimatedBandwidthUsed = tronEstimatedBandwidthUsed
        self.liveTronEnergyAvailable = liveTronEnergyAvailable
        self.liveTronBandwidthAvailable = liveTronBandwidthAvailable
    }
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
            if isVault { return verified ? L("common.verified_vault") : L("common.cold_vault") }
            return L("common.saved_wallet")
        case .addressBook:
            return L("settings.tab.address_book")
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
    let btcExcessReserveSats: U256?

    init(
        asset: TransferAsset,
        mode: TransferAmountMode,
        nativeGasReserveRaw: U256?,
        btcExcessReserveSats: U256? = nil
    ) {
        self.asset = asset
        self.mode = mode
        self.nativeGasReserveRaw = nativeGasReserveRaw
        self.btcExcessReserveSats = btcExcessReserveSats
    }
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

    /// `UNUserNotificationCenter.current()` raises an uncaught Obj-C `NSInternalInconsistencyException`
    /// (`bundleProxyForCurrentProcess is nil`) when invoked from an unbundled executable (e.g. `swift run`
    /// or `.build/release/cryptosweep --tick`). Only touch UserNotifications inside a real `.app` bundle.
    private var isAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func requestIfNeeded(enabled: Bool) async {
        guard isAppBundle, enabled, !permissionRequested else { return }
        permissionRequested = true
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    func notify(title: String, body: String) {
        guard isAppBundle else { return }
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
    private enum AutoTransferRunOutcome {
        case succeededReal
        case succeededDryRun
        case failedAfterAttempt
        case failedPreAttempt
        case skipped
    }

    private struct TransferAbortedByConfigChange: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    /// Non-blocking cross-process advisory `flock` (`engine.lock`, `O_NOFOLLOW`, `0600`) serializing
    /// GUI + CLI `--tick` / `--sweep` ticks and broadcasts so concurrent processes never double-broadcast.
    private final class EngineProcessLock {
        private var fd: Int32

        private init(fd: Int32) {
            self.fd = fd
        }

        static func tryAcquire(at url: URL) -> EngineProcessLock? {
            let dir = url.deletingLastPathComponent()
            var dirSt = stat()
            if lstat(dir.path, &dirSt) == 0 {
                guard (dirSt.st_mode & S_IFMT) == S_IFDIR else { return nil }
            } else {
                do {
                    try FileManager.default.createDirectory(
                        at: dir,
                        withIntermediateDirectories: true,
                        attributes: [.posixPermissions: 0o700]
                    )
                } catch {
                    return nil
                }
            }
            let fd = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { return nil }
            var st = stat()
            guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else {
                close(fd)
                return nil
            }
            fchmod(fd, 0o600)
            while flock(fd, LOCK_EX | LOCK_NB) != 0 {
                if errno == EINTR { continue }
                close(fd)
                return nil
            }
            return EngineProcessLock(fd: fd)
        }

        func release() {
            guard fd >= 0 else { return }
            _ = flock(fd, LOCK_UN)
            close(fd)
            fd = -1
        }

        deinit {
            release()
        }
    }

    private struct PersistedWalletCounter: Codable {
        var count: Int
        var fingerprint: String
    }

    /// Local machine-only runtime state persisted beside `config.json` (excluded from iCloud sync)
    /// so CLI `--tick` / `--sweep` and GUI restarts honor address cooldowns, hysteresis, and circuit breakers.
    private struct PersistedEngineState: Codable {
        var version: Int
        var lastSweepAtByAddress: [String: TimeInterval]
        var triggerCountersByID: [String: PersistedWalletCounter]
        var failureCountersByID: [String: PersistedWalletCounter]

        private enum CodingKeys: String, CodingKey {
            case version, lastSweepAtByAddress, triggerCountersByID, failureCountersByID
        }

        init(
            version: Int = 2,
            lastSweepAtByAddress: [String: TimeInterval] = [:],
            triggerCountersByID: [String: PersistedWalletCounter] = [:],
            failureCountersByID: [String: PersistedWalletCounter] = [:]
        ) {
            self.version = version
            self.lastSweepAtByAddress = lastSweepAtByAddress
            self.triggerCountersByID = triggerCountersByID
            self.failureCountersByID = failureCountersByID
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let decodedVersion = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
            version = decodedVersion
            lastSweepAtByAddress = try c.decodeIfPresent([String: TimeInterval].self, forKey: .lastSweepAtByAddress) ?? [:]
            if decodedVersion >= 2 {
                triggerCountersByID = try c.decodeIfPresent([String: PersistedWalletCounter].self, forKey: .triggerCountersByID) ?? [:]
                failureCountersByID = try c.decodeIfPresent([String: PersistedWalletCounter].self, forKey: .failureCountersByID) ?? [:]
            } else {
                triggerCountersByID = [:]
                failureCountersByID = [:]
            }
        }
    }

    private(set) var config: AppConfig
    private var runtimesByID: [String: WalletRuntime] = [:]
    private var processLock: EngineProcessLock?
    private var processLockDepth = 0
    /// Monotonic epoch incremented on `stop()` so pre-lock ticks can never persist stale empty state or run Phase 2 post-unlock.
    private var lifecycleEpoch: UInt64 = 0
    private var processLockEpoch: UInt64 = 0
    /// True when the most recent `runSingleTick(allowAutoTransfer: true)` skipped execution due to cross-process lock contention.
    private(set) var lastTickSkippedDueToProcessLock = false
    /// Pending local counter resets triggered while `engine.lock` was not held, applied authoritatively on next disk load.
    private var pendingResetAllTriggers = false
    private var pendingTriggerResetIDs: Set<String> = []
    private var pendingFailureResetIDs: Set<String> = []
    private var loopTask: Task<Void, Never>?
    private var sleepTask: Task<Void, Never>?
    private var totalTriggerNotified = false
    private var isTicking = false
    private var pendingTick = false
    private var startedFullTickEpoch: UInt64 = 0
    private var completedFullTickEpoch: UInt64 = 0
    private var tickWaiters: [CheckedContinuation<Void, Never>] = []
    private var sweepingIDs: Set<String> = []
    private var sweepingAddressKeys: Set<String> = []
    /// Address-level cooldown timestamps (keyed by `addressLockKey`) so sibling wallets sharing
    /// the same address cannot double-broadcast across consecutive ticks or right after manual transfers.
    private var lastSweepAtByAddress: [String: Date] = [:]
    private var loggedNotReadyByWalletID: [String: String] = [:]
    private var historyTokenByWalletID: [String: UUID] = [:]
    private var configRevision = 0
    private var priceFetchToken: UInt64 = 0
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
    private(set) var detectedEvmChainId: Int? {
        didSet { syncEvmNativeSymbols() }
    }

    var effectiveEvmChainId: Int? {
        config.providers.ethChainId ?? detectedEvmChainId
    }

    private func syncEvmNativeSymbols() {
        let sym = effectiveEvmChainId.map { EVMNetworkPreset.metadata(for: $0).nativeSymbol }
        for id in runtimesByID.keys {
            if var rt = runtimesByID[id], rt.config.chain == .eth, rt.evmNativeSymbol != sym {
                rt.evmNativeSymbol = sym
                runtimesByID[id] = rt
            }
        }
    }

    var isAnyTransferRunning: Bool { !sweepingIDs.isEmpty }

    private static func addressLockKey(baseChain: Chain, address: String) -> String {
        "\(baseChain.rawValue)|\(TokenCatalog.canonicalAddressKey(address, baseChain: baseChain))"
    }

    private func isWalletOrAddressBusy(walletID: String, rt: WalletRuntime) -> Bool {
        if sweepingIDs.contains(walletID) { return true }
        guard !rt.resolved.address.isEmpty else { return false }
        return sweepingAddressKeys.contains(Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address))
    }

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

    private static func makeISOFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }

    private static func makeShortTimestampFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm"
        return f
    }

    private var engineLockURL: URL {
        AppConfig.configURL.deletingLastPathComponent().appendingPathComponent("engine.lock")
    }

    private var runtimeStateURL: URL {
        AppConfig.configURL.deletingLastPathComponent().appendingPathComponent("runtime_state.json")
    }

    private func triggerFingerprint(for rt: WalletRuntime) -> String {
        let addr = TokenCatalog.canonicalAddressKey(rt.resolved.address, baseChain: rt.baseChain)
        let target = TokenCatalog.canonicalAddressKey(rt.config.targetAddress, baseChain: rt.baseChain)
        let raw = [
            rt.config.chain.rawValue,
            addr,
            rt.primaryContractKey,
            String(rt.decimals),
            String(rt.config.threshold.bitPattern),
            rt.config.sweepMode.rawValue,
            target,
            String(rt.config.nativeGasReserve.bitPattern),
            rt.config.includeExtraTokensOnAutoTransfer ? "1" : "0",
            rt.config.sweepEnabled ? "1" : "0",
            rt.config.enabled ? "1" : "0",
            rt.config.autoTransferPausedReason == nil ? "0" : "1",
            config.settings.autoTransferMode.rawValue,
            config.settings.autoSweepMaster ? "1" : "0",
            config.settings.sweepDryRun ? "1" : "0",
            config.settings.testnet ? "1" : "0",
            config.providers.btcApiBase,
            config.providers.ethRpc,
            config.providers.ethChainId.map(String.init) ?? "",
            config.providers.tronApiBase,
            suppressAutoSweepLocally ? "1" : "0",
        ].joined(separator: "|")
        return Hex.encode(Hashing.sha256(Array(raw.utf8)))
    }

    private func failureFingerprint(for rt: WalletRuntime) -> String {
        let addr = TokenCatalog.canonicalAddressKey(rt.resolved.address, baseChain: rt.baseChain)
        let target = TokenCatalog.canonicalAddressKey(rt.config.targetAddress, baseChain: rt.baseChain)
        let raw = [
            rt.config.chain.rawValue,
            addr,
            rt.primaryContractKey,
            String(rt.decimals),
            target,
            rt.config.sweepEnabled ? "1" : "0",
            rt.config.autoTransferPausedReason == nil ? "0" : "1",
            config.settings.testnet ? "1" : "0",
            config.providers.btcApiBase,
            config.providers.ethRpc,
            config.providers.ethChainId.map(String.init) ?? "",
            config.providers.tronApiBase,
        ].joined(separator: "|")
        return Hex.encode(Hashing.sha256(Array(raw.utf8)))
    }

    private func recordAddressCooldownAndPersist(_ addrLock: String, at date: Date = Date()) {
        lastSweepAtByAddress[addrLock] = date
        persistRuntimeState()
    }

    /// Re-entrant same-process acquisition of the cross-process `engine.lock`.
    /// Returns `true` when this process now owns the exclusive lock (or when running non-persistent tests).
    private func acquireProcessLockIfNeeded() -> Bool {
        guard eventLog.isPersistent else { return true }
        if processLockDepth > 0 {
            processLockDepth += 1
            if processLockEpoch != lifecycleEpoch {
                processLockEpoch = lifecycleEpoch
                loadPersistedRuntimeState()
            }
            return true
        }
        guard let lock = EngineProcessLock.tryAcquire(at: engineLockURL) else {
            return false
        }
        processLock = lock
        processLockDepth = 1
        processLockEpoch = lifecycleEpoch
        loadPersistedRuntimeState()
        return true
    }

    private func releaseProcessLockIfNeeded() {
        guard eventLog.isPersistent, processLockDepth > 0 else { return }
        processLockDepth -= 1
        if processLockDepth == 0 {
            if processLockEpoch == lifecycleEpoch && !(Task.isCancelled && runtimesByID.isEmpty) {
                persistRuntimeState()
            }
            processLock?.release()
            processLock = nil
        }
    }

    private func loadPersistedRuntimeState() {
        guard eventLog.isPersistent else { return }
        let url = runtimeStateURL
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_size > 0, st.st_size <= 262_144 else {
            return
        }
        var data = Data(count: Int(st.st_size))
        let readBytes = data.withUnsafeMutableBytes { ptr -> Int in
            guard let base = ptr.baseAddress else { return -1 }
            var offset = 0
            while offset < ptr.count {
                let n = Darwin.read(fd, base.advanced(by: offset), ptr.count - offset)
                if n < 0 {
                    if errno == EINTR { continue }
                    return -1
                }
                if n == 0 { break }
                offset += n
            }
            return offset
        }
        guard readBytes > 0 else { return }
        data.count = readBytes
        guard let persisted = try? JSONDecoder().decode(PersistedEngineState.self, from: data) else { return }
        let cutoff = Date().timeIntervalSince1970 - 86_400
        for (addrKey, ts) in persisted.lastSweepAtByAddress where ts >= cutoff {
            let diskDate = Date(timeIntervalSince1970: ts)
            if let existing = lastSweepAtByAddress[addrKey] {
                if diskDate > existing { lastSweepAtByAddress[addrKey] = diskDate }
            } else {
                lastSweepAtByAddress[addrKey] = diskDate
            }
        }
        guard persisted.version >= 2 else { return }
        for id in Array(runtimesByID.keys) {
            guard var rt = runtimesByID[id] else { continue }
            if pendingResetAllTriggers || pendingTriggerResetIDs.contains(id) {
                rt.consecutiveTriggers = 0
            } else if let tc = persisted.triggerCountersByID[id],
                      tc.count > 0,
                      tc.fingerprint == triggerFingerprint(for: rt) {
                rt.consecutiveTriggers = tc.count
            } else {
                rt.consecutiveTriggers = 0
            }
            if pendingFailureResetIDs.contains(id) {
                rt.consecutiveAutoFailures = 0
            } else if let fc = persisted.failureCountersByID[id],
                      fc.count > 0,
                      fc.fingerprint == failureFingerprint(for: rt) {
                rt.consecutiveAutoFailures = fc.count
            } else {
                rt.consecutiveAutoFailures = 0
            }
            runtimesByID[id] = rt
        }
    }

    private func persistRuntimeState() {
        guard eventLog.isPersistent, !AppConfig.isLocked else { return }
        let cutoff = Date().timeIntervalSince1970 - 86_400
        var state = PersistedEngineState(version: 2)
        for (addrKey, date) in lastSweepAtByAddress {
            let ts = date.timeIntervalSince1970
            if ts >= cutoff {
                state.lastSweepAtByAddress[addrKey] = ts
            }
        }
        for (id, rt) in runtimesByID {
            if rt.consecutiveTriggers > 0 {
                state.triggerCountersByID[id] = PersistedWalletCounter(
                    count: rt.consecutiveTriggers,
                    fingerprint: triggerFingerprint(for: rt)
                )
            }
            if rt.consecutiveAutoFailures > 0 {
                state.failureCountersByID[id] = PersistedWalletCounter(
                    count: rt.consecutiveAutoFailures,
                    fingerprint: failureFingerprint(for: rt)
                )
            }
        }
        guard let data = try? JSONEncoder().encode(state) else { return }
        if (try? SecureFile.writeAtomic(data, to: runtimeStateURL)) != nil {
            pendingResetAllTriggers = false
            pendingTriggerResetIDs.removeAll()
            pendingFailureResetIDs.removeAll()
        }
    }

    /// Snapshot of pre-resolved wallet metadata for O(1) lookup from UI/readiness without re-running PBKDF2.
    var resolvedWalletsByID: [String: ResolvedWallet] {
        var map: [String: ResolvedWallet] = [:]
        map.reserveCapacity(runtimesByID.count)
        for (id, rt) in runtimesByID {
            map[id] = rt.resolved
        }
        return map
    }

    init(config: AppConfig, eventLog: EventLog, suppressAutoSweepLocally: Bool = false) {
        self.config = config
        self.eventLog = eventLog
        self._suppressAutoSweepLocally = suppressAutoSweepLocally
        self.priceService = PriceService(providers: config.providers)
        self.btcApi = BtcApi(base: config.providers.btcApiBase, testnet: config.settings.testnet)
        self.ethApi = EthApi(rpc: config.providers.ethRpc, chainIdOverride: config.providers.ethChainId)
        self.explorerApi = ExplorerApi(explorerApiKey: config.providers.explorerApiKey)
        self.tronApi = TronApi(base: config.providers.tronApiBase, apiKey: config.providers.tronApiKey, testnet: config.settings.testnet)
        rebuildRuntimes(recordPendingResets: false)
    }

    private func invalidateTronOverviewCache(for address: String) {
        let suffix = "|\(address)"
        recentTronOverviews = recentTronOverviews.filter { !$0.key.hasSuffix(suffix) }
    }

    private func isSameTransferContext(
        _ rt: WalletRuntime,
        address: String,
        chain: Chain? = nil,
        contractKey: String? = nil,
        decimals: Int? = nil,
        providers: ProviderConfig,
        testnet: Bool
    ) -> Bool {
        guard rt.resolved.address == address,
              config.providers == providers,
              config.settings.testnet == testnet else { return false }
        if let chain, rt.config.chain != chain { return false }
        if let contractKey, rt.primaryContractKey != contractKey { return false }
        if let decimals, rt.decimals != decimals { return false }
        return true
    }

    private func restoredStatus(for rt: WalletRuntime) -> WalletStatus {
        if !rt.config.enabled { return .disabled }
        if rt.resolved.error != nil { return .error }
        if rt.config.isQueryOnly && !rt.isAboveThreshold { return .queryOnly }
        return rt.isAboveThreshold ? .ready : .idle
    }

    private func candidateAddressKeys(for rt: WalletRuntime) -> Set<String> {
        if rt.resolved.error == nil, !rt.resolved.address.isEmpty {
            return [Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address)]
        }
        var keys: Set<String> = []
        for raw in [rt.config.cachedAddress, rt.config.addressOverride] {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                keys.insert(Self.addressLockKey(baseChain: rt.baseChain, address: trimmed))
            }
        }
        return keys
    }

    /// Re-evaluates `pendingAutoTransferApproval` across all runtimes (e.g. immediately when
    /// Keychain locks on reload) and notifies the UI.
    func prunePendingApprovals() {
        for id in runtimesByID.keys {
            if var rt = runtimesByID[id], rt.pendingAutoTransferApproval, !canKeepPendingApproval(for: rt) {
                rt.pendingAutoTransferApproval = false
                runtimesByID[id] = rt
            }
        }
        onStateChange?()
    }

    private func clearPendingApprovals(forAddressKey addrKey: String) {
        for id in runtimesByID.keys {
            if var rt = runtimesByID[id], rt.pendingAutoTransferApproval,
               candidateAddressKeys(for: rt).contains(addrKey) {
                rt.pendingAutoTransferApproval = false
                runtimesByID[id] = rt
            }
        }
    }

    private func prunePendingApprovals(forAddressKey addrKey: String) {
        for id in runtimesByID.keys {
            if var rt = runtimesByID[id], rt.pendingAutoTransferApproval,
               candidateAddressKeys(for: rt).contains(addrKey),
               !canKeepPendingApproval(for: rt) {
                rt.pendingAutoTransferApproval = false
                runtimesByID[id] = rt
            }
        }
    }

    /// Machine-local guard set when pulling an iCloud-synced config authored by another Mac
    /// whose `autoSweepMaster` is enabled — prevents dual-Mac concurrent sweeps without mutating
    /// the shared config file or bouncing writes back to iCloud.
    private var _suppressAutoSweepLocally = false
    var suppressAutoSweepLocally: Bool {
        get { _suppressAutoSweepLocally }
        set { setSuppressAutoSweepLocally(newValue, recordPendingReset: true) }
    }

    func setSuppressAutoSweepLocally(_ newValue: Bool, recordPendingReset: Bool = true) {
        let oldValue = _suppressAutoSweepLocally
        _suppressAutoSweepLocally = newValue
        if newValue != oldValue {
            if recordPendingReset {
                pendingResetAllTriggers = true
            }
            for id in runtimesByID.keys {
                if var rt = runtimesByID[id] {
                    rt.consecutiveTriggers = 0
                    if newValue {
                        rt.pendingAutoTransferApproval = false
                    }
                    runtimesByID[id] = rt
                }
            }
        }
        if newValue {
            prunePendingApprovals()
        }
    }

    private func canKeepPendingApproval(for rt: WalletRuntime) -> Bool {
        guard !AppConfig.isLocked,
              !suppressAutoSweepLocally,
              AppConfig.lastKeychainError == nil,
              rt.config.enabled,
              rt.config.sweepEnabled,
              !rt.config.isQueryOnly,
              !rt.config.isVault,
              rt.resolved.error == nil,
              rt.lastChecked != nil,
              rt.lastQueryError == nil,
              rt.isAboveThreshold,
              rt.consecutiveTriggers >= max(1, config.settings.minConsecutiveTriggers),
              config.settings.autoSweepMaster,
              config.settings.autoTransferMode == .confirmNotify else {
            return false
        }
        if rt.config.includeExtraTokensOnAutoTransfer
            && (rt.config.chain == .eth || rt.config.chain == .tron)
            && rt.extraHoldingsDiscoveryFailed {
            return false
        }
        if !config.settings.sweepDryRun
            && (rt.config.chain == .eth || rt.config.chain == .tron)
            && !rt.resolved.address.isEmpty {
            let addrKey = Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address)
            if hasBlockingSiblingTokenWallet(addressKey: addrKey, excludingWalletID: rt.configID) {
                return false
            }
        }
        return Self.evaluateAutoTransferReadiness(
            rt: rt,
            settings: config.settings,
            allWallets: config.wallets,
            addressBook: config.addressBook
        ).isReady
    }

    private func hasBlockingSiblingTokenWallet(addressKey: String, excludingWalletID: String) -> Bool {
        runtimesByID.values.contains { rt in
            guard rt.configID != excludingWalletID,
                  rt.config.enabled,
                  !rt.config.isVault,
                  rt.config.threshold > 0,
                  rt.config.chain == .erc20 || rt.config.chain == .trc20,
                  candidateAddressKeys(for: rt).contains(addressKey) else {
                return false
            }
            let isAutoPaused = !(rt.config.autoTransferPausedReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            guard rt.config.sweepEnabled || isAutoPaused else { return false }
            return rt.resolved.error != nil || rt.lastQueryError != nil || rt.lastChecked == nil || rt.isAboveThreshold
        }
    }

    private func isEvmTestnet(chainId: Int?) -> Bool {
        if let cid = chainId {
            let meta = EVMNetworkPreset.metadata(for: cid)
            return meta.isTestnet || (config.settings.testnet && cid != 1 && EVMNetworkPreset.byChainId(cid) == nil)
        }
        return config.settings.testnet
    }

    // MARK: - State access

    var runtimes: [WalletRuntime] {
        var seen: Set<String> = []
        var result: [WalletRuntime] = []
        for wallet in config.wallets where seen.insert(wallet.id).inserted {
            if let rt = runtimesByID[wallet.id] {
                result.append(rt)
            }
        }
        return result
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
        runtimesByID.values.contains { $0.config.enabled && $0.resolved.error == nil && $0.lastQueryError != nil }
    }

    func start() {
        guard loopTask == nil else { return }
        eventLog.log("info", "监测引擎启动（间隔 \(config.settings.clampedInterval)s，钱包 \(config.wallets.count) 个）")
        Task { await Notifier.shared.requestIfNeeded(enabled: config.settings.notifyEnabled) }
        loopTask = Task { [weak self] in
            await self?.loop(runImmediately: true)
        }
    }

    /// Stops periodic monitoring, cancels idle sleep & wake refresh, clears sensitive in-memory runtime keys,
    /// and prevents further ticks until `start()` is called again (e.g. after vault unlock).
    func stop() {
        lifecycleEpoch &+= 1
        lastTickSkippedDueToProcessLock = false
        loopTask?.cancel()
        loopTask = nil
        sleepTask?.cancel()
        sleepTask = nil
        wakeRefreshTask?.cancel()
        wakeRefreshTask = nil
        pendingRefreshTask?.cancel()
        pendingRefreshTask = nil
        pendingTick = false
        sleepInterruptedForReschedule = false
        priceFetchToken += 1
        refreshConfig(AppConfig(), triggerRefresh: false, recordPendingReset: false)
        runtimesByID.removeAll()
        onStateChange?()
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
            let wasRecoverySleep = hasTransientWalletError && errorRecoveryAttempts < maxErrorRecoveryAttempts
            let sleepSeconds = wasRecoverySleep ? min(errorRecoveryIntervalSeconds, baseInterval) : baseInterval
            let sleeper = Task<Void, Never> {
                _ = try? await Task.sleep(nanoseconds: UInt64(sleepSeconds) * 1_000_000_000)
            }
            sleepTask = sleeper
            await sleeper.value
            if sleepTask == sleeper {
                sleepTask = nil
            }
            if Task.isCancelled { break }
            // If `rescheduleSleepOnly()` interrupted the sleep early solely to apply a new interval
            // without wanting an immediate tick, loop back and sleep for the updated interval.
            if sleepInterruptedForReschedule {
                sleepInterruptedForReschedule = false
                continue
            }
            if wasRecoverySleep {
                errorRecoveryAttempts += 1
            }
            await tick()
            if !hasTransientWalletError {
                errorRecoveryAttempts = 0
            }
        }
    }

    private var sleepInterruptedForReschedule = false
    private var wakeRefreshTask: Task<Void, Never>?
    private var pendingRefreshTask: Task<Void, Never>?

    /// Interrupts ONLY an active idle sleep timer (never cancels an in-flight `tick()` and never
    /// arms a dangling flag when not currently sleeping), so the loop picks up updated intervals cleanly.
    private func rescheduleSleepOnly() {
        guard loopTask != nil, let activeSleep = sleepTask else { return }
        sleepInterruptedForReschedule = true
        activeSleep.cancel()
    }

    /// Trigger a delayed refresh after macOS wakes from sleep so stale balances/errors recover automatically.
    func refreshAfterWake() {
        guard !AppConfig.isLocked, loopTask != nil else { return }
        let now = Date()
        if let last = lastWakeRefreshAt, now.timeIntervalSince(last) < wakeRefreshCooldownSeconds {
            return
        }
        lastWakeRefreshAt = now
        errorRecoveryAttempts = 0
        recentTronOverviews.removeAll()
        blockscoutCooldownUntil = nil
        if isAnyTransferRunning || isTicking {
            pendingTick = true
            return
        }
        wakeRefreshTask?.cancel()
        wakeRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard let self, !Task.isCancelled, !AppConfig.isLocked, self.loopTask != nil else { return }
            await self.tick()
            if !self.hasTransientWalletError {
                self.errorRecoveryAttempts = 0
            }
            self.rescheduleSleepOnly()
        }
    }

    /// Apply a new config (external file change or UI edit). Resets per-wallet
    /// cached balance/history when identity fields (chain/address/token) change,
    /// and only triggers an immediate balance tick when network/wallet data actually changed
    /// AND the monitoring loop is actively running (preventing double-ticks on unlock or stop).
    func refreshConfig(_ newConfig: AppConfig, triggerRefresh: Bool = true, recordPendingReset: Bool = true) {
        let oldConfig = self.config
        let sanitized = newConfig.sanitized()
        let oldWalletMap = Dictionary(oldConfig.wallets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })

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
        let autoModeChanged = oldConfig.settings.autoTransferMode != sanitized.settings.autoTransferMode
            || oldConfig.settings.autoSweepMaster != sanitized.settings.autoSweepMaster
            || oldConfig.settings.sweepDryRun != sanitized.settings.sweepDryRun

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
                TokenCatalog.canonicalContract(old.token?.contract ?? "", baseChain: old.chain) != TokenCatalog.canonicalContract(wallet.token?.contract ?? "", baseChain: wallet.chain) ||
                old.token?.decimals != wallet.token?.decimals ||
                old.token?.symbol != wallet.token?.symbol ||
                old.token?.priceId != wallet.token?.priceId ||
                old.priceId != wallet.priceId
        }

        if oldConfig.providers.tronApiBase != sanitized.providers.tronApiBase ||
            oldConfig.providers.tronApiKey != sanitized.providers.tronApiKey ||
            testnetChanged {
            recentTronOverviews.removeAll()
        }
        if oldConfig.providers.ethRpc != sanitized.providers.ethRpc ||
            oldConfig.providers.ethChainId != sanitized.providers.ethChainId {
            detectedEvmChainId = nil
        }
        if endpointProvidersChanged || testnetChanged {
            blockscoutCooldownUntil = nil
        }

        var resetNetworkChains: Set<Chain> = []
        if oldConfig.providers.btcApiBase != sanitized.providers.btcApiBase || testnetChanged {
            resetNetworkChains.insert(.btc)
        }
        if oldConfig.providers.ethRpc != sanitized.providers.ethRpc
            || oldConfig.providers.ethChainId != sanitized.providers.ethChainId
            || testnetChanged {
            resetNetworkChains.insert(.eth)
        }
        if oldConfig.providers.tronApiBase != sanitized.providers.tronApiBase || testnetChanged {
            resetNetworkChains.insert(.tron)
        }

        self.config = sanitized
        configRevision += 1
        if fiatChanged || priceProviderChanged || endpointProvidersChanged || testnetChanged || needsWalletRefresh {
            priceFetchToken &+= 1
        }
        priceService.updateProviders(self.config.providers)
        btcApi = BtcApi(base: self.config.providers.btcApiBase, testnet: self.config.settings.testnet)
        ethApi = EthApi(rpc: self.config.providers.ethRpc, chainIdOverride: self.config.providers.ethChainId)
        explorerApi = ExplorerApi(explorerApiKey: self.config.providers.explorerApiKey)
        tronApi = TronApi(base: self.config.providers.tronApiBase, apiKey: self.config.providers.tronApiKey, testnet: self.config.settings.testnet)
        rebuildRuntimes(
            resetHistory: endpointProvidersChanged || testnetChanged,
            resetNetworkChains: resetNetworkChains,
            recordPendingResets: recordPendingReset
        )
        if autoModeChanged {
            if recordPendingReset {
                pendingResetAllTriggers = true
            }
            for id in runtimesByID.keys {
                if var rt = runtimesByID[id] {
                    rt.pendingAutoTransferApproval = false
                    rt.consecutiveTriggers = 0
                    runtimesByID[id] = rt
                }
            }
        }
        for id in runtimesByID.keys {
            if var rt = runtimesByID[id], !rt.config.sweepEnabled && rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[id] = rt
            }
        }
        if fiatChanged {
            totalTriggerNotified = false
            for id in runtimesByID.keys {
                guard var rt = runtimesByID[id] else { continue }
                rt.priceCNY = nil
                rt.valueCNY = rt.balanceRaw.isZero ? 0 : nil
                for i in rt.extraHoldings.indices {
                    rt.extraHoldings[i].priceCNY = nil
                    rt.extraHoldings[i].valueCNY = rt.extraHoldings[i].balanceRaw.isZero ? 0 : nil
                }
                runtimesByID[id] = rt
            }
            applyPricesFromCache(fiat: sanitized.settings.fiatCurrency)
        }
        if intervalChanged {
            rescheduleSleepOnly()
        }
        onStateChange?()
        guard triggerRefresh, loopTask != nil, !AppConfig.isLocked else { return }
        if endpointProvidersChanged || priceProviderChanged || testnetChanged || needsWalletRefresh {
            if isAnyTransferRunning || isTicking {
                pendingTick = true
            } else {
                pendingRefreshTask?.cancel()
                pendingRefreshTask = Task { [weak self] in
                    guard let self, !Task.isCancelled, !AppConfig.isLocked else { return }
                    await self.tick()
                }
            }
        } else if fiatChanged {
            // Never cancel an active full-tick refresh or transfer for a price-only fiat switch.
            if isAnyTransferRunning || isTicking {
                pendingTick = true
            } else {
                pendingRefreshTask?.cancel()
                pendingRefreshTask = Task { [weak self] in
                    guard let self, !Task.isCancelled, !AppConfig.isLocked else { return }
                    await self.refreshPricesOnly()
                }
            }
        }
    }

    private func applyPricesFromCache(fiat: FiatCurrency) {
        let snapshotIDs = config.wallets.map(\.id)
        var priceIDs: Set<String> = []
        var needsTetherFX = false
        for id in snapshotIDs {
            guard let rt = runtimesByID[id], rt.config.enabled, rt.resolved.error == nil else { continue }
            if let pid = priceID(for: rt) { priceIDs.insert(pid) }
            for holding in rt.extraHoldings {
                if let pid = holding.priceId, !pid.isEmpty { priceIDs.insert(pid) }
                if holding.usdPrice != nil && fiat == .cny { needsTetherFX = true }
            }
        }
        if needsTetherFX { priceIDs.insert("tether") }
        let cached = priceService.cachedPrices(ids: Array(priceIDs), fiat: fiat)
        applyQuoteMap(cached, fiat: fiat, snapshotIDs: snapshotIDs)
    }

    private func refreshPricesOnly() async {
        priceFetchToken &+= 1
        let myToken = priceFetchToken
        let activeFiat = config.settings.fiatCurrency
        let startPriceBase = config.providers.priceApiBase
        let startPriceKey = config.providers.priceApiKey
        let startTestnet = config.settings.testnet
        let snapshotIDs = config.wallets.map(\.id)
        var priceIDs: Set<String> = []
        var needsTetherFX = false
        for id in snapshotIDs {
            guard let rt = runtimesByID[id], rt.config.enabled, rt.resolved.error == nil else { continue }
            if let pid = priceID(for: rt) { priceIDs.insert(pid) }
            for holding in rt.extraHoldings {
                if let pid = holding.priceId, !pid.isEmpty { priceIDs.insert(pid) }
                if holding.usdPrice != nil && activeFiat == .cny { needsTetherFX = true }
            }
        }
        if needsTetherFX { priceIDs.insert("tether") }
        let prices = await priceService.prices(ids: Array(priceIDs), fiat: activeFiat)
        guard myToken == priceFetchToken,
              config.settings.fiatCurrency == activeFiat,
              config.providers.priceApiBase == startPriceBase,
              config.providers.priceApiKey == startPriceKey,
              config.settings.testnet == startTestnet else { return }
        applyQuoteMap(prices, fiat: activeFiat, snapshotIDs: config.wallets.map(\.id))
        checkTotalValueTrigger()
        onStateChange?()
    }

    private func applyQuoteMap(_ prices: [String: Double], fiat: FiatCurrency, snapshotIDs: [String]) {
        let tetherFiat = prices["tether"]
        for id in snapshotIDs {
            guard var rt = runtimesByID[id], rt.config.enabled, rt.resolved.error == nil else { continue }
            if rt.lastQueryError == nil, rt.lastChecked != nil {
                if let pid = priceID(for: rt), let price = prices[pid] {
                    rt.priceCNY = price
                    rt.valueCNY = rt.balanceDisplay * price
                } else {
                    rt.priceCNY = nil
                    rt.valueCNY = rt.balanceRaw.isZero ? 0 : nil
                }
            }
            if !rt.extraHoldings.isEmpty {
                for i in rt.extraHoldings.indices {
                    let h = rt.extraHoldings[i]
                    if let pid = h.priceId, !pid.isEmpty, let p = prices[pid] {
                        rt.extraHoldings[i].priceCNY = p
                        rt.extraHoldings[i].valueCNY = h.balanceDisplay * p
                    } else if let usd = h.usdPrice {
                        if fiat == .usd {
                            rt.extraHoldings[i].priceCNY = usd
                            rt.extraHoldings[i].valueCNY = h.balanceDisplay * usd
                        } else if let fx = tetherFiat {
                            let cnyRate = usd * fx
                            rt.extraHoldings[i].priceCNY = cnyRate
                            rt.extraHoldings[i].valueCNY = h.balanceDisplay * cnyRate
                        } else {
                            rt.extraHoldings[i].priceCNY = nil
                            rt.extraHoldings[i].valueCNY = h.balanceRaw.isZero ? 0 : nil
                        }
                    } else {
                        rt.extraHoldings[i].priceCNY = nil
                        rt.extraHoldings[i].valueCNY = h.balanceRaw.isZero ? 0 : nil
                    }
                }
            }
            runtimesByID[id] = rt
        }
    }

    private func rebuildRuntimes(
        resetHistory: Bool = false,
        resetNetworkChains: Set<Chain> = [],
        recordPendingResets: Bool = true
    ) {
        let currentEvmSym = effectiveEvmChainId.map { EVMNetworkPreset.metadata(for: $0).nativeSymbol }
        var new: [String: WalletRuntime] = [:]
        for wallet in config.wallets {
            let resolved = WalletResolver.resolve(wallet, testnet: config.settings.testnet)
            let baseChain = WalletGenerator.baseChain(for: wallet.chain)
            let networkChanged = resetNetworkChains.contains(baseChain)
            if var existing = runtimesByID[wallet.id] {
                let oldConfig = existing.config
                let oldContract = TokenCatalog.canonicalContract(oldConfig.token?.contract ?? "", baseChain: oldConfig.chain)
                let newContract = TokenCatalog.canonicalContract(wallet.token?.contract ?? "", baseChain: wallet.chain)
                let identityChanged = networkChanged
                    || oldConfig.chain != wallet.chain
                    || existing.resolved.address != resolved.address
                    || existing.resolved.btcType != resolved.btcType
                    || existing.resolved.btcCompressed != resolved.btcCompressed
                    || oldContract != newContract
                    || oldConfig.token?.decimals != wallet.token?.decimals
                    || existing.resolved.error != resolved.error
                if identityChanged {
                    if recordPendingResets {
                        pendingTriggerResetIDs.insert(wallet.id)
                        pendingFailureResetIDs.insert(wallet.id)
                    }
                    var fresh = WalletRuntime(configID: wallet.id, resolved: resolved)
                    fresh.evmNativeSymbol = (wallet.chain == .eth) ? currentEvmSym : nil
                    if !networkChanged && oldConfig.chain == wallet.chain && existing.resolved.address == resolved.address {
                        fresh.lastSweepTx = existing.lastSweepTx
                        fresh.lastSweepAt = existing.lastSweepAt
                    }
                    historyTokenByWalletID.removeValue(forKey: wallet.id)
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
                    existing.evmNativeSymbol = (wallet.chain == .eth) ? currentEvmSym : nil
                    if resetHistory {
                        existing.history = []
                        existing.historyLoaded = false
                        existing.historyLoading = false
                        historyTokenByWalletID.removeValue(forKey: wallet.id)
                    }
                    if !wallet.enabled {
                        existing.status = .disabled
                    } else if existing.status != .sweeping && existing.status != .error {
                        existing.status = restoredStatus(for: existing)
                    }
                    if oldConfig.threshold != wallet.threshold
                        || oldConfig.sweepMode != wallet.sweepMode
                        || oldConfig.enabled != wallet.enabled
                        || oldConfig.sweepEnabled != wallet.sweepEnabled
                        || oldConfig.targetAddress != wallet.targetAddress
                        || oldConfig.nativeGasReserve != wallet.nativeGasReserve
                        || oldConfig.includeExtraTokensOnAutoTransfer != wallet.includeExtraTokensOnAutoTransfer {
                        existing.consecutiveTriggers = 0
                        existing.pendingAutoTransferApproval = false
                        if recordPendingResets {
                            pendingTriggerResetIDs.insert(wallet.id)
                        }
                    }
                    if oldConfig.priceId != wallet.priceId
                        || oldConfig.token?.priceId != wallet.token?.priceId
                        || oldConfig.token?.symbol != wallet.token?.symbol {
                        existing.priceCNY = nil
                        existing.valueCNY = existing.balanceRaw.isZero ? 0 : nil
                    }
                    if oldConfig.targetAddress != wallet.targetAddress
                        || oldConfig.sweepEnabled != wallet.sweepEnabled
                        || (oldConfig.autoTransferPausedReason != nil && wallet.autoTransferPausedReason == nil) {
                        existing.consecutiveAutoFailures = 0
                        loggedNotReadyByWalletID.removeValue(forKey: wallet.id)
                        if recordPendingResets {
                            pendingFailureResetIDs.insert(wallet.id)
                        }
                    }
                    new[wallet.id] = existing
                }
            } else {
                var rt = WalletRuntime(configID: wallet.id, resolved: resolved)
                rt.evmNativeSymbol = (wallet.chain == .eth) ? currentEvmSym : nil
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
        if recordPendingResets {
            for removedID in runtimesByID.keys where new[removedID] == nil {
                pendingTriggerResetIDs.insert(removedID)
                pendingFailureResetIDs.insert(removedID)
            }
        }
        runtimesByID = new
        // Post-pass after installing rebuilt runtimes so sibling-token / readiness checks evaluate live state.
        for id in runtimesByID.keys {
            if var rt = runtimesByID[id], rt.pendingAutoTransferApproval, !canKeepPendingApproval(for: rt) {
                rt.pendingAutoTransferApproval = false
                runtimesByID[id] = rt
            }
        }
    }

    // MARK: - Refresh cycle

    func refreshNow() async {
        // Explicit user refresh should not reuse short cross-tick TRON snapshots or Blockscout cooldown.
        errorRecoveryAttempts = 0
        recentTronOverviews.removeAll()
        blockscoutCooldownUntil = nil
        await tick()
        if !hasTransientWalletError {
            errorRecoveryAttempts = 0
        }
        rescheduleSleepOnly()
    }

    /// Schedules a tracked delayed refresh stored in `pendingRefreshTask` so `stop()` / `lockVault()`
    /// always cancels it cleanly (unlike detached untracked Tasks).
    func scheduleDelayedRefresh(seconds: UInt64) {
        pendingRefreshTask?.cancel()
        let startEpoch = lifecycleEpoch
        pendingRefreshTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard let self, !Task.isCancelled, !AppConfig.isLocked, self.lifecycleEpoch == startEpoch else { return }
            await self.refreshNow()
        }
    }

    /// Runs a strictly read-only balance + price discovery pass (NO Phase 2 auto-transfers).
    /// Serialized through `isTicking` so it can never overlap concurrently with a full `tick()`.
    func runReadOnlyTick() async {
        let startEpoch = lifecycleEpoch
        while isTicking {
            await withCheckedContinuation { cont in
                tickWaiters.append(cont)
            }
        }
        guard !Task.isCancelled, lifecycleEpoch == startEpoch else { return }
        isTicking = true
        defer {
            isTicking = false
            let waiters = tickWaiters
            tickWaiters.removeAll()
            for w in waiters { w.resume() }
        }
        recentTronOverviews.removeAll()
        await runSingleTick(allowAutoTransfer: false, expectedEpoch: startEpoch)
    }

    /// Runs a single read-only balance + price discovery pass and returns runtimes + deduplicated total.
    func runReadOnlySnapshot() async -> ([WalletRuntime], Double) {
        await runReadOnlyTick()
        return (runtimes, totalCNY)
    }

    func tick() async {
        let startEpoch = lifecycleEpoch
        let requiredEpoch = startedFullTickEpoch &+ 1
        if isTicking {
            pendingTick = true
            while isTicking {
                await withCheckedContinuation { cont in
                    tickWaiters.append(cont)
                }
            }
            if completedFullTickEpoch >= requiredEpoch || Task.isCancelled || lifecycleEpoch != startEpoch {
                return
            }
        }
        isTicking = true
        defer {
            isTicking = false
            let waiters = tickWaiters
            tickWaiters.removeAll()
            for w in waiters { w.resume() }
        }

        repeat {
            pendingTick = false
            startedFullTickEpoch &+= 1
            await runSingleTick(allowAutoTransfer: true, expectedEpoch: startEpoch)
            if lifecycleEpoch == startEpoch && !Task.isCancelled {
                completedFullTickEpoch = startedFullTickEpoch
            }
        } while pendingTick && !Task.isCancelled && lifecycleEpoch == startEpoch
    }

    private func runSingleTick(allowAutoTransfer: Bool, expectedEpoch: UInt64? = nil) async {
        let tickEpoch = expectedEpoch ?? lifecycleEpoch
        if allowAutoTransfer {
            lastTickSkippedDueToProcessLock = false
        }
        guard !config.wallets.isEmpty else {
            onStateChange?()
            return
        }

        let startBtcBase = config.providers.btcApiBase
        let startEthRpc = config.providers.ethRpc
        let startEthChainId = config.providers.ethChainId
        let startTronBase = config.providers.tronApiBase
        let startTestnet = config.settings.testnet
        let startDryRun = config.settings.sweepDryRun

        if allowAutoTransfer {
            guard acquireProcessLockIfNeeded() else {
                lastTickSkippedDueToProcessLock = true
                eventLog.log("warn", "检测到另一 CryptoSweep 进程正在执行监测/自动转账，已跳过本次轮询以防并发重复广播")
                return
            }
        }
        defer {
            if allowAutoTransfer {
                releaseProcessLockIfNeeded()
            }
        }

        // Phase 1: refresh primary balances + discover other token holdings on each address first,
        // so sweep decisions see fresh data and all CoinGecko IDs can be fetched in a single batch.
        var tronOverviewCache: [String: (overview: TronApi.AccountOverview, fetchedAt: Date)] = [:]
        var ethTokenCache: [String: (balances: [BlockscoutTokenBalance], fetchedAt: Date)] = [:]
        var seenSnapshotIDs: Set<String> = []
        let snapshotIDs = config.wallets.map(\.id).filter { seenSnapshotIDs.insert($0).inserted }
        for id in snapshotIDs {
            if Task.isCancelled || lifecycleEpoch != tickEpoch { return }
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
            await updateBalance(
                walletID: id,
                expectedEpoch: tickEpoch,
                tronOverviewCache: &tronOverviewCache,
                ethTokenCache: &ethTokenCache
            )
        }
        if Task.isCancelled || lifecycleEpoch != tickEpoch { return }

        // Phase 1b: batch-fetch CoinGecko fiat quotes for primary assets + verified extra holdings.
        priceFetchToken &+= 1
        let myPriceToken = priceFetchToken
        let startPriceBase = config.providers.priceApiBase
        let startPriceKey = config.providers.priceApiKey
        let activeFiat = config.settings.fiatCurrency
        var priceIDs: Set<String> = []
        var needsTetherFX = false
        for id in snapshotIDs {
            guard let rt = runtimesByID[id], rt.config.enabled, rt.resolved.error == nil else { continue }
            if let pid = priceID(for: rt) { priceIDs.insert(pid) }
            for holding in rt.extraHoldings {
                if let pid = holding.priceId, !pid.isEmpty {
                    priceIDs.insert(pid)
                }
                if holding.usdPrice != nil && activeFiat == .cny {
                    needsTetherFX = true
                }
            }
        }
        if needsTetherFX { priceIDs.insert("tether") }
        let prices = await priceService.prices(ids: Array(priceIDs), fiat: activeFiat)
        if Task.isCancelled || lifecycleEpoch != tickEpoch { return }

        // Guard against stale fiat currency, price provider switches, or superseded price fetches.
        let priceContextValid = config.settings.fiatCurrency == activeFiat
            && config.providers.priceApiBase == startPriceBase
            && config.providers.priceApiKey == startPriceKey
            && myPriceToken == priceFetchToken
        if priceContextValid {
            applyQuoteMap(prices, fiat: activeFiat, snapshotIDs: snapshotIDs)
        } else if config.settings.fiatCurrency != activeFiat {
            applyPricesFromCache(fiat: config.settings.fiatCurrency)
        }

        let networkSwitchedMidTick = config.providers.btcApiBase != startBtcBase
            || config.providers.ethRpc != startEthRpc
            || config.providers.ethChainId != startEthChainId
            || config.providers.tronApiBase != startTronBase
            || config.settings.testnet != startTestnet

        if allowAutoTransfer && !networkSwitchedMidTick && !Task.isCancelled && lifecycleEpoch == tickEpoch {
            // Phase 2: evaluate thresholds and sweep (strictly against primary asset).
            // Order token wallets BEFORE native wallets so gas coin is never drained before sibling tokens leave.
            let phase2IDs = snapshotIDs.sorted { lhsID, rhsID in
                let lhsNative = runtimesByID[lhsID].map { $0.config.chain == .btc || $0.config.chain == .eth || $0.config.chain == .tron } ?? true
                let rhsNative = runtimesByID[rhsID].map { $0.config.chain == .btc || $0.config.chain == .eth || $0.config.chain == .tron } ?? true
                if lhsNative != rhsNative { return !lhsNative }
                return false
            }
            var sweptAddressKeysInTick: Set<String> = []
            var blockedNativeAddressKeysInTick: Set<String> = []
            for id in phase2IDs {
                if Task.isCancelled || lifecycleEpoch != tickEpoch { break }
                // Abort remainder of Phase 2 if dry-run or network/RPC endpoints toggled mid-loop,
                // so a tick that began in dry-run (or on another network) never silently pivots to live broadcasts.
                if config.settings.sweepDryRun != startDryRun
                    || config.providers.btcApiBase != startBtcBase
                    || config.providers.ethRpc != startEthRpc
                    || config.providers.ethChainId != startEthChainId
                    || config.providers.tronApiBase != startTronBase
                    || config.settings.testnet != startTestnet {
                    break
                }
                let preRT = runtimesByID[id]
                let preAddrKey: String? = preRT.flatMap { rt in
                    rt.resolved.address.isEmpty ? nil : Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address)
                }
                let isNative = preRT.map { $0.config.chain == .btc || $0.config.chain == .eth || $0.config.chain == .tron } ?? true
                // Include enabled non-vault token wallets that are either actively sweep-enabled OR
                // auto-paused (circuit-breaker / deleted-vault detach), so a sibling native wallet
                // never drains gas while stranded auto-paused tokens still sit above threshold.
                let protectsSiblingNativeGas = preRT.map {
                    let isAutoPaused = !($0.config.autoTransferPausedReason?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
                    return !isNative && $0.config.enabled && !$0.config.isVault && $0.config.threshold > 0
                        && ($0.config.sweepEnabled || isAutoPaused)
                } ?? false
                let addressSweptInTick = preAddrKey.map { sweptAddressKeysInTick.contains($0) } ?? false
                let keychainDegraded = (AppConfig.lastKeychainError != nil)
                let nativeGasBlocked = isNative && !config.settings.sweepDryRun && (preAddrKey.map {
                    blockedNativeAddressKeysInTick.contains($0) || hasBlockingSiblingTokenWallet(addressKey: $0, excludingWalletID: id)
                } ?? false)
                // If a sibling auto-transfer/auto-paused token wallet on the same address failed its
                // Phase 1 balance query (or has no baseline yet), block native gas draining for this tick.
                if protectsSiblingNativeGas,
                   (preRT?.lastQueryError != nil || preRT?.lastChecked == nil),
                   let preAddrKey {
                    blockedNativeAddressKeysInTick.insert(preAddrKey)
                }
                let outcome = await evaluateAndMaybeSweep(
                    walletID: id,
                    blockAutoTransfer: addressSweptInTick || nativeGasBlocked || keychainDegraded,
                    clearPendingApprovalWhenBlocked: nativeGasBlocked || keychainDegraded
                )
                if (outcome == .succeededReal || outcome == .failedAfterAttempt), let preAddrKey {
                    sweptAddressKeysInTick.insert(preAddrKey)
                }
                // Preserve native ETH/TRX gas whenever a sibling token wallet on the same address failed
                // pre-broadcast or remains above threshold waiting to sweep (minConsecutiveTriggers / confirmNotify / auto-paused).
                if protectsSiblingNativeGas,
                   let preAddrKey,
                   (outcome == .failedPreAttempt || (runtimesByID[id]?.isAboveThreshold == true && outcome != .succeededReal)) {
                    blockedNativeAddressKeysInTick.insert(preAddrKey)
                }
            }

            if priceContextValid
                && config.settings.fiatCurrency == activeFiat
                && config.providers.priceApiBase == startPriceBase
                && config.providers.priceApiKey == startPriceKey
                && myPriceToken == priceFetchToken {
                checkTotalValueTrigger()
            }
        }
        onStateChange?()
    }

    private func priceID(for rt: WalletRuntime) -> String? {
        let explicitOverride = rt.config.priceId.trimmingCharacters(in: .whitespacesAndNewlines)
        switch rt.config.chain {
        case .btc:
            if config.settings.testnet && explicitOverride.isEmpty { return nil }
            return PriceService.coingeckoID(symbol: "BTC", priceIdOverride: explicitOverride.isEmpty ? nil : explicitOverride)
        case .eth:
            if !explicitOverride.isEmpty { return explicitOverride }
            guard let cid = effectiveEvmChainId, !isEvmTestnet(chainId: cid) else { return nil }
            return EVMNetworkPreset.metadata(for: cid).nativePriceId
        case .tron:
            if config.settings.testnet && explicitOverride.isEmpty { return nil }
            return PriceService.coingeckoID(symbol: "TRX", priceIdOverride: explicitOverride.isEmpty ? nil : explicitOverride)
        case .erc20:
            if explicitOverride.isEmpty {
                guard let cid = effectiveEvmChainId, !isEvmTestnet(chainId: cid) else { return nil }
            }
            let token = rt.config.token
            let override = !explicitOverride.isEmpty ? explicitOverride
                : (token?.priceId.isEmpty == false ? token?.priceId : nil)
            return PriceService.coingeckoID(symbol: token?.symbol ?? "", priceIdOverride: override)
        case .trc20:
            if config.settings.testnet && explicitOverride.isEmpty { return nil }
            let token = rt.config.token
            let override = !explicitOverride.isEmpty ? explicitOverride
                : (token?.priceId.isEmpty == false ? token?.priceId : nil)
            return PriceService.coingeckoID(symbol: token?.symbol ?? "", priceIdOverride: override)
        }
    }

    private func updateBalance(
        walletID: String,
        expectedEpoch: UInt64,
        tronOverviewCache: inout [String: (overview: TronApi.AccountOverview, fetchedAt: Date)],
        ethTokenCache: inout [String: (balances: [BlockscoutTokenBalance], fetchedAt: Date)]
    ) async {
        guard let initial = runtimesByID[walletID] else { return }
        let startRevision = configRevision
        let startProviders = config.providers
        let startTestnet = config.settings.testnet
        let startLastSweepAt = initial.lastSweepAt
        let previousRaw = initial.balanceRaw
        let hadBaseline = initial.lastChecked != nil
        let targetAddress = initial.resolved.address
        let addrKey = Self.addressLockKey(baseChain: initial.baseChain, address: targetAddress)
        let startAddrSweepAt = lastSweepAtByAddress[addrKey]
        let chain = initial.config.chain
        let expectedContractKey = initial.primaryContractKey
        let expectedDecimals = initial.decimals
        do {
            let newRaw: U256
            let newDisplay: Double
            var discoveredExtras: [TokenHolding] = []
            var discoveredUnpriced: [UnpricedTokenItem] = []
            var ethDiscoveryFailed = false
            var erc20NativeBalanceResult: U256? = nil
            var erc20NativeHolding: TokenHolding? = nil
            var newlyFetchedTronOverview: (overview: TronApi.AccountOverview, fetchedAt: Date)?

            switch chain {
            case .btc:
                let utxos = try await btcApi.utxos(address: targetAddress)
                var total: U256 = .zero
                for u in utxos { total = total.adding(U256(u.valueSats)) }
                newRaw = total
                newDisplay = total.toDouble(decimals: 8)
            case .eth:
                guard let addr = initial.resolved.ethAddress else { throw engineError(L("mon.err.missing_eth_addr")) }
                let wei = try await ethApi.balance(address: addr)
                guard !AppConfig.isLocked, !Task.isCancelled else { return }
                if detectedEvmChainId == nil && config.providers.ethChainId == nil,
                   let cid = try? await ethApi.chainId(),
                   config.providers.ethRpc == startProviders.ethRpc && config.providers.ethChainId == startProviders.ethChainId {
                    detectedEvmChainId = cid
                }
                guard !AppConfig.isLocked, !Task.isCancelled else { return }
                newRaw = wei
                newDisplay = wei.toDouble(decimals: 18)
                let (extras, unknown, failed) = await fetchEthExtraHoldings(owner: addr, excludingContract: nil, cache: &ethTokenCache)
                discoveredExtras = extras
                discoveredUnpriced = unknown
                ethDiscoveryFailed = failed
            case .erc20:
                guard let addr = initial.resolved.ethAddress,
                      let token = initial.config.token,
                      let contract = ETHAddress.parse(token.contract) else {
                    throw engineError(L("mon.err.missing_erc20_contract"))
                }
                let raw = try await ethApi.erc20Balance(contract: contract, owner: addr)
                guard !AppConfig.isLocked, !Task.isCancelled else { return }
                newRaw = raw
                newDisplay = raw.toDouble(decimals: token.decimals)
                var extras: [TokenHolding] = []
                if let nativeWei = try? await ethApi.balance(address: addr) {
                    guard !AppConfig.isLocked, !Task.isCancelled else { return }
                    erc20NativeBalanceResult = nativeWei
                    if !nativeWei.isZero {
                        let sameProvider = config.providers.ethRpc == startProviders.ethRpc && config.providers.ethChainId == startProviders.ethChainId
                        var resolvedCid = startProviders.ethChainId ?? (sameProvider ? detectedEvmChainId : nil)
                        if resolvedCid == nil, let fetchedCid = try? await ethApi.chainId() {
                            if config.providers.ethRpc == startProviders.ethRpc && config.providers.ethChainId == startProviders.ethChainId {
                                detectedEvmChainId = fetchedCid
                            }
                            resolvedCid = fetchedCid
                        }
                        let meta = resolvedCid.map { EVMNetworkPreset.metadata(for: $0) }
                        let nativeIsTestnet = resolvedCid.map { cid in
                            let m = EVMNetworkPreset.metadata(for: cid)
                            return m.isTestnet || (startTestnet && cid != 1 && EVMNetworkPreset.byChainId(cid) == nil)
                        } ?? startTestnet
                        let nativeHolding = TokenHolding(
                            id: "native",
                            contract: "",
                            symbol: meta?.nativeSymbol ?? "ETH",
                            decimals: 18,
                            balanceRaw: nativeWei,
                            balanceDisplay: nativeWei.toDouble(decimals: 18),
                            priceId: (resolvedCid != nil && !nativeIsTestnet) ? meta?.nativePriceId : nil,
                            usdPrice: nil,
                            isKnown: true
                        )
                        erc20NativeHolding = nativeHolding
                        extras.append(nativeHolding)
                    }
                }
                guard !AppConfig.isLocked, !Task.isCancelled else { return }
                let (ercExtras, unknown, failed) = await fetchEthExtraHoldings(owner: addr, excludingContract: token.contract, cache: &ethTokenCache)
                extras += ercExtras
                discoveredExtras = extras
                discoveredUnpriced = unknown
                ethDiscoveryFailed = failed
            case .tron:
                let effectiveTronBase = TronApi.effectiveBase(configured: startProviders.tronApiBase, testnet: startTestnet)
                let tronCacheKey = "\(effectiveTronBase)|\(targetAddress)"
                let overview: TronApi.AccountOverview
                if let cached = tronOverviewCache[tronCacheKey],
                   lastSweepAtByAddress[addrKey].map({ $0 >= cached.fetchedAt }) != true {
                    overview = cached.overview
                } else if let recent = recentTronOverviews[tronCacheKey],
                          Date().timeIntervalSince(recent.fetchedAt) < tronOverviewReuseTTL,
                          lastSweepAtByAddress[addrKey].map({ $0 >= recent.fetchedAt }) != true {
                    tronOverviewCache[tronCacheKey] = recent
                    overview = recent.overview
                } else {
                    let fetchStartedAt = Date()
                    let fetched = try await tronApi.accountOverview(address: targetAddress)
                    newlyFetchedTronOverview = (fetched, fetchStartedAt)
                    overview = fetched
                }
                newRaw = U256(overview.trxSun)
                newDisplay = Double(overview.trxSun) / 1e6
                let (extras, unknown) = Self.extractTronExtraHoldings(from: overview, includeNative: false, excludingContract: nil, testnet: startTestnet)
                discoveredExtras = extras
                discoveredUnpriced = unknown
            case .trc20:
                guard let tronRaw = initial.resolved.tronRaw,
                      let token = initial.config.token,
                      let contract = TRONAddress.parse(token.contract) else {
                    throw engineError(L("mon.err.missing_trc20_contract"))
                }
                let targetContractKey = TokenCatalog.canonicalContract(token.contract, baseChain: .tron)
                let effectiveTronBase = TronApi.effectiveBase(configured: startProviders.tronApiBase, testnet: startTestnet)
                let tronCacheKey = "\(effectiveTronBase)|\(targetAddress)"
                let overview: TronApi.AccountOverview?
                if let cached = tronOverviewCache[tronCacheKey],
                   lastSweepAtByAddress[addrKey].map({ $0 >= cached.fetchedAt }) != true {
                    overview = cached.overview
                } else if let recent = recentTronOverviews[tronCacheKey],
                          Date().timeIntervalSince(recent.fetchedAt) < tronOverviewReuseTTL,
                          lastSweepAtByAddress[addrKey].map({ $0 >= recent.fetchedAt }) != true {
                    tronOverviewCache[tronCacheKey] = recent
                    overview = recent.overview
                } else {
                    do {
                        let fetchStartedAt = Date()
                        let fetched = try await tronApi.accountOverview(address: targetAddress)
                        newlyFetchedTronOverview = (fetched, fetchStartedAt)
                        overview = fetched
                    } catch is CancellationError {
                        throw CancellationError()
                    } catch let err as NSError where err.domain == "HTTP" && err.code == 429 {
                        throw err // Do not spend another credit on fallback when already rate-limited.
                    } catch {
                        // Transient /v1/accounts error: fall back to direct TRC-20 balanceOf but mark
                        // extra-holdings discovery failed so prior TRX/TRC-20 holdings are not wiped.
                        ethDiscoveryFailed = true
                        overview = nil
                    }
                }
                guard !AppConfig.isLocked, !Task.isCancelled else { return }
                if let overview, overview.isActivated {
                    let found = overview.trc20Balances.first {
                        TokenCatalog.canonicalContract($0.contract, baseChain: .tron) == targetContractKey
                    }
                    newRaw = found?.raw ?? .zero
                    newDisplay = newRaw.toDouble(decimals: token.decimals)
                    let (extras, unknown) = Self.extractTronExtraHoldings(from: overview, includeNative: true, excludingContract: token.contract, testnet: startTestnet)
                    discoveredExtras = extras
                    discoveredUnpriced = unknown
                } else {
                    // Unactivated TRON accounts return `data: []` from `/v1/accounts` even when they
                    // hold TRC-20 balances (e.g. USDT sent to a new address), so query the contract directly.
                    let ownerTvm = Array(tronRaw[1...])
                    let raw = try await tronApi.trc20Balance(contract21: contract, ownerTvm20: ownerTvm)
                    newRaw = raw
                    newDisplay = raw.toDouble(decimals: token.decimals)
                }
            }
            try Task.checkCancellation()
            guard !AppConfig.isLocked, lifecycleEpoch == expectedEpoch else { return }
            // Full stale-context guard: reject results if wallet identity, token contract/decimals,
            // RPC/providers, testnet flag, or transfer activity changed while the balance query was in flight.
            guard var latest = runtimesByID[walletID] else { return }
            let contextUnchanged = (startRevision == configRevision) || (
                latest.config.chain == chain
                && latest.resolved.address == targetAddress
                && latest.primaryContractKey == expectedContractKey
                && latest.decimals == expectedDecimals
                && config.settings.testnet == startTestnet
                && config.providers == startProviders
            )
            guard contextUnchanged else { return }
            if isWalletOrAddressBusy(walletID: walletID, rt: latest) {
                return // do not overwrite live balance/status while a transfer is running
            }
            // Discard pre-transfer snapshots if a broadcast happened while this query was in flight.
            if latest.lastSweepAt != startLastSweepAt || lastSweepAtByAddress[addrKey] != startAddrSweepAt {
                return
            }
            if let newlyFetchedTronOverview {
                let effectiveTronBase = TronApi.effectiveBase(configured: startProviders.tronApiBase, testnet: startTestnet)
                let tronCacheKey = "\(effectiveTronBase)|\(targetAddress)"
                tronOverviewCache[tronCacheKey] = newlyFetchedTronOverview
                recentTronOverviews[tronCacheKey] = newlyFetchedTronOverview
            }
            latest.balanceRaw = newRaw
            latest.balanceDisplay = newDisplay
            if chain == .erc20 {
                if !ethDiscoveryFailed {
                    var merged = discoveredExtras
                    if erc20NativeBalanceResult == nil,
                       let priorNative = latest.extraHoldings.first(where: { $0.id == "native" }) {
                        merged.insert(priorNative, at: 0)
                    }
                    latest.extraHoldings = merged
                    latest.unpricedTokens = discoveredUnpriced
                } else if erc20NativeBalanceResult != nil {
                    // Extra-token discovery failed, but native gas balance succeeded:
                    // update ONLY the "native" entry while preserving prior non-native ERC-20 entries.
                    var updatedExtras = latest.extraHoldings.filter { $0.id != "native" }
                    if let nativeHolding = erc20NativeHolding {
                        updatedExtras.insert(nativeHolding, at: 0)
                    }
                    latest.extraHoldings = updatedExtras
                }
                latest.ethNativeBalanceUnknown = (erc20NativeBalanceResult == nil)
                    && !latest.extraHoldings.contains(where: { $0.id == "native" })
            } else {
                if !ethDiscoveryFailed {
                    latest.extraHoldings = discoveredExtras
                    latest.unpricedTokens = discoveredUnpriced
                }
                latest.ethNativeBalanceUnknown = false
            }
            latest.extraHoldingsDiscoveryFailed = ethDiscoveryFailed
            latest.lastError = nil
            latest.lastQueryError = nil
            latest.lastChecked = Date()
            if !latest.config.enabled {
                latest.status = .disabled
            } else if latest.config.isQueryOnly && !latest.isAboveThreshold {
                latest.status = .queryOnly
            } else {
                latest.status = latest.isAboveThreshold ? .ready : .idle
            }
            if !latest.isAboveThreshold {
                latest.consecutiveTriggers = 0
                latest.pendingAutoTransferApproval = false
            }
            runtimesByID[walletID] = latest
            prunePendingApprovals(forAddressKey: addrKey)
            // Balance-change sound alert (primary asset only).
            if hadBaseline && previousRaw != newRaw {
                announceBalanceChange(latest, from: previousRaw)
            }
        } catch is CancellationError {
            return
        } catch let urlErr as URLError where urlErr.code == .cancelled {
            return
        } catch let nsErr as NSError where nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
            return
        } catch {
            guard !Task.isCancelled, !AppConfig.isLocked, lifecycleEpoch == expectedEpoch else { return }
            guard var latest = runtimesByID[walletID] else { return }
            let contextUnchanged = (startRevision == configRevision) || (
                latest.config.chain == chain
                && latest.resolved.address == targetAddress
                && latest.primaryContractKey == expectedContractKey
                && latest.decimals == expectedDecimals
                && config.settings.testnet == startTestnet
                && config.providers == startProviders
            )
            guard contextUnchanged else { return }
            guard latest.config.enabled else { return }
            if isWalletOrAddressBusy(walletID: walletID, rt: latest) {
                return
            }
            if latest.lastSweepAt != startLastSweepAt || lastSweepAtByAddress[addrKey] != startAddrSweepAt {
                return
            }
            latest.lastError = error.localizedDescription
            latest.lastQueryError = error.localizedDescription
            latest.consecutiveTriggers = 0
            latest.pendingAutoTransferApproval = false
            latest.status = .error
            runtimesByID[walletID] = latest
            prunePendingApprovals(forAddressKey: addrKey)
            eventLog.log("error", "余额查询失败 [\(latest.displayName)]: \(error.localizedDescription)")
        }
    }

    private func fetchEthExtraHoldings(
        owner: [UInt8],
        excludingContract: String?,
        cache: inout [String: (balances: [BlockscoutTokenBalance], fetchedAt: Date)]
    ) async -> (holdings: [TokenHolding], unpriced: [UnpricedTokenItem], discoveryFailed: Bool) {
        let startEthRpc = config.providers.ethRpc
        let startEthChainId = config.providers.ethChainId
        let cacheKey = "\(startEthRpc)|\(startEthChainId ?? -1)|\(Hex.encode(owner))"
        let ethAddrKey = Self.addressLockKey(baseChain: .eth, address: "0x" + Hex.encode(owner))
        let excluded = excludingContract.map { TokenCatalog.canonicalContract($0, baseChain: .eth) }

        // Try Blockscout first (when not cooling down after 403/429 and not invalidated by a concurrent transfer).
        var blockscoutBalances: [BlockscoutTokenBalance]?
        if let cached = cache[cacheKey],
           lastSweepAtByAddress[ethAddrKey].map({ $0 >= cached.fetchedAt }) != true {
            blockscoutBalances = cached.balances
        } else {
            let resolvedCid = try? await ethApi.chainId()
            let sameProvider = config.providers.ethRpc == startEthRpc && config.providers.ethChainId == startEthChainId
            if let resolvedCid, sameProvider {
                detectedEvmChainId = resolvedCid
            }
            guard let cid = resolvedCid else {
                return ([], [], true)
            }
            guard cid == 1 else {
                return ([], [], false)
            }
            if blockscoutCooldownUntil.map({ Date() >= $0 }) ?? true {
                do {
                    let fetchStartedAt = Date()
                    let fetched = try await explorerApi.ethTokenBalances(address20: owner)
                    if config.providers.ethRpc == startEthRpc && config.providers.ethChainId == startEthChainId {
                        blockscoutCooldownUntil = nil
                        cache[cacheKey] = (fetched, fetchStartedAt)
                    }
                    blockscoutBalances = fetched
                } catch let err as NSError where err.domain == "HTTP" && (err.code == 403 || err.code == 429) {
                    if config.providers.ethRpc == startEthRpc && config.providers.ethChainId == startEthChainId {
                        blockscoutCooldownUntil = Date().addingTimeInterval(600)
                    }
                } catch {
                    // Fall through to Multicall3 RPC fallback.
                }
            }
        }

        if let balances = blockscoutBalances {
            var holdings: [TokenHolding] = []
            var unpriced: [UnpricedTokenItem] = []
            for item in balances {
                let key = TokenCatalog.canonicalContract(item.contract, baseChain: .eth)
                if let excluded, !excluded.isEmpty, key == excluded { continue }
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
            return (holdings, unpriced, false)
        }

        // Multicall3 RPC fallback (only reached for Ethereum mainnet when Blockscout failed or is cooling down).
        let entries = TokenCatalog.ethTokens.compactMap { entry -> (TokenCatalog.Entry, [UInt8])? in
            let canonical = TokenCatalog.canonicalContract(entry.contract, baseChain: .eth)
            guard canonical != excluded,
                  let bytes = ETHAddress.parse(entry.contract) else { return nil }
            return (entry, bytes)
        }
        guard !entries.isEmpty else { return ([], [], false) }
        guard let batch = try? await ethApi.multicall3ERC20Balances(contracts: entries.map(\.1), owner: owner),
              batch.count == entries.count,
              !batch.contains(where: { $0 == nil }) else {
            return ([], [], true)
        }
        var holdings: [TokenHolding] = []
        for (pair, maybeRaw) in zip(entries, batch) {
            guard let raw = maybeRaw, !raw.isZero else { continue }
            let entry = pair.0
            holdings.append(TokenHolding(
                id: TokenCatalog.canonicalContract(entry.contract, baseChain: .eth),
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
        return (holdings, [], false)
    }

    static nonisolated func extractTronExtraHoldings(
        from overview: TronApi.AccountOverview,
        includeNative: Bool,
        excludingContract: String?,
        testnet: Bool = false
    ) -> ([TokenHolding], [UnpricedTokenItem]) {
        let excluded = excludingContract.map { TokenCatalog.canonicalContract($0, baseChain: .tron) }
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
                priceId: testnet ? nil : "tron",
                usdPrice: nil,
                isKnown: true
            ))
        }
        for item in overview.trc20Balances {
            let key = TokenCatalog.canonicalContract(item.contract, baseChain: .tron)
            if let excluded, !excluded.isEmpty, key == excluded { continue }
            if let known = TokenCatalog.lookupTron(contract: item.contract) {
                holdings.append(TokenHolding(
                    id: key,
                    contract: known.contract,
                    symbol: known.symbol,
                    decimals: known.decimals,
                    balanceRaw: item.raw,
                    balanceDisplay: item.raw.toDouble(decimals: known.decimals),
                    priceId: testnet ? nil : known.priceId,
                    usdPrice: nil,
                    isKnown: true
                ))
            } else {
                let displayContract = TRONAddress.canonical(item.contract) ?? item.contract
                unpriced.append(UnpricedTokenItem(
                    id: key,
                    contract: displayContract,
                    symbol: nil,
                    amountText: L("mon.raw_units", item.raw.decimalString)
                ))
            }
        }
        return (holdings, unpriced)
    }

    /// Logs and (optionally) sounds an alert when a monitored balance changed.
    private func announceBalanceChange(_ rt: WalletRuntime, from previous: U256) {
        let decimals = rt.decimals
        let oldText = String(format: "%.6f", previous.toDouble(decimals: decimals))
        let newText = String(format: "%.6f", rt.balanceRaw.toDouble(decimals: decimals))
        eventLog.log("info", "余额变动 [\(rt.displayName)]: \(oldText) → \(newText) \(rt.displaySymbol)")
        if config.settings.soundAlertEnabled {
            let sound = NSSound(named: NSSound.Name(config.settings.soundAlertName))
            sound?.play()
        }
    }

    // MARK: - Threshold evaluation & auto-transfer

    func resetAutoTransferFailures(walletID: String) {
        loggedNotReadyByWalletID.removeValue(forKey: walletID)
        pendingFailureResetIDs.insert(walletID)
        if var rt = runtimesByID[walletID] {
            rt.consecutiveAutoFailures = 0
            runtimesByID[walletID] = rt
            onStateChange?()
        }
    }

    /// Evaluates threshold & auto-transfer for one wallet. Returns structured outcome so Phase 2
    /// only records same-address tick cooldowns for real broadcast attempts (never dry-run).
    @discardableResult
    private func evaluateAndMaybeSweep(
        walletID: String,
        blockAutoTransfer: Bool = false,
        clearPendingApprovalWhenBlocked: Bool = false
    ) async -> AutoTransferRunOutcome {
        guard var rt = runtimesByID[walletID] else { return .skipped }
        guard !isWalletOrAddressBusy(walletID: walletID, rt: rt) else {
            return .skipped
        }
        guard rt.config.enabled,
              rt.resolved.error == nil,
              rt.lastQueryError == nil,
              rt.lastChecked != nil else {
            if rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[walletID] = rt
            }
            return .skipped
        }
        let settings = config.settings
        let cooldownWindow = Double(settings.clampedInterval) * 2
        let now = Date()
        let inWalletCooldown = rt.lastSweepAt.map { now.timeIntervalSince($0) < cooldownWindow } ?? false
        let inAddressCooldown: Bool = {
            guard !rt.resolved.address.isEmpty else { return false }
            let addrKey = Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address)
            return lastSweepAtByAddress[addrKey].map { now.timeIntervalSince($0) < cooldownWindow } ?? false
        }()
        let inCooldown = inWalletCooldown || inAddressCooldown

        if !rt.isAboveThreshold {
            rt.consecutiveTriggers = 0
            rt.pendingAutoTransferApproval = false
            runtimesByID[walletID] = rt
            return .skipped
        }
        // Cooldown applies to BOTH wallet-level and address-level timestamps BEFORE incrementing
        // hysteresis or firing threshold alerts so freshly broadcasted / confirming transfers
        // never burn minConsecutiveTriggers, spam duplicate notifications, or double-broadcast.
        if inCooldown {
            if rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
            }
            runtimesByID[walletID] = rt
            return .skipped
        }

        rt.consecutiveTriggers += 1
        if rt.consecutiveTriggers == max(1, settings.minConsecutiveTriggers) {
            eventLog.log("info", "阈值触发 [\(rt.displayName)]: 余额 \(rt.balanceText) ≥ 阈值 \(rt.config.threshold)")
            if settings.notifyEnabled {
                Notifier.shared.notify(
                    title: L("notify.threshold.title"),
                    body: L("notify.threshold.body", rt.displayName, String(format: "%.6f", rt.balanceDisplay), rt.config.threshold)
                )
            }
        }
        runtimesByID[walletID] = rt

        // Auto-transfer gating.
        guard !AppConfig.isLocked, !suppressAutoSweepLocally, settings.autoSweepMaster, rt.config.sweepEnabled else {
            if rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[walletID] = rt
            }
            return .skipped
        }
        if blockAutoTransfer {
            if clearPendingApprovalWhenBlocked && rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[walletID] = rt
            }
            return .skipped
        }
        guard rt.consecutiveTriggers >= max(1, settings.minConsecutiveTriggers) else { return .skipped }

        let readiness = Self.evaluateAutoTransferReadiness(
            rt: rt,
            settings: settings,
            allWallets: config.wallets,
            addressBook: config.addressBook,
            resolvedByID: resolvedWalletsByID
        )
        guard readiness.isReady, let target = readiness.resolvedTarget else {
            let reason = readiness.issues.first ?? L("mon.auto_not_ready")
            if loggedNotReadyByWalletID[walletID] != reason {
                loggedNotReadyByWalletID[walletID] = reason
                eventLog.log("warn", "跳过自动转账 [\(rt.displayName)]：\(reason)")
            }
            if rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[walletID] = rt
            }
            return .skipped
        }
        // Fail closed when extra-token discovery failed on this tick: never drain native ETH/TRX
        // gas without confirming whether tokens remain on the address (and do NOT trip the circuit breaker).
        if rt.config.includeExtraTokensOnAutoTransfer
            && (rt.config.chain == .eth || rt.config.chain == .tron)
            && rt.extraHoldingsDiscoveryFailed {
            let reason = L("mon.extra_token_discovery_failed_skip")
            if loggedNotReadyByWalletID[walletID] != reason {
                loggedNotReadyByWalletID[walletID] = reason
                eventLog.log("warn", "跳过自动转账 [\(rt.displayName)]：\(reason)")
            }
            if rt.pendingAutoTransferApproval {
                rt.pendingAutoTransferApproval = false
                runtimesByID[walletID] = rt
            }
            return .skipped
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
                        title: L("notify.pending_approval.title"),
                        body: L("notify.pending_approval.body", rt.displayName, label)
                    )
                }
                onStateChange?()
            }
            return .skipped
        }

        return await performAutoTransfer(walletID: walletID, target: target, manual: false)
    }

    /// CLI / explicit trigger (`--sweep <id>`) — requires an enabled wallet with a valid pre-bound target.
    /// Returns `true` on success, `false` on validation error or transfer failure.
    @discardableResult
    func manualSweep(walletID: String) async -> Bool {
        guard let rt = runtimesByID[walletID] else {
            eventLog.log("error", "无法转出：未找到钱包 \(walletID)")
            return false
        }
        guard rt.config.enabled else {
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：钱包当前已停用")
            return false
        }
        guard !rt.config.isVault else {
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：收款冷钱包默认禁止直接执行 --sweep，请在 GUI 向导中手动操作")
            return false
        }
        guard rt.resolved.error == nil, rt.resolved.canSweep else {
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：\(rt.resolved.error ?? "仅查询钱包（无私钥）")")
            return false
        }
        if rt.config.sweepMode == .excess && rt.config.threshold <= 0 {
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：超额转出模式需要设置大于 0 的保留阈值")
            return false
        }
        let targetTrim = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let validation = Self.validateRecipient(
            targetTrim,
            baseChain: rt.baseChain,
            sourceAddress: rt.resolved.address,
            testnet: config.settings.testnet
        )
        guard !targetTrim.isEmpty, validation.isValid, !validation.isSelfTransfer else {
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：未绑定有效的收款目标钱包（\(validation.message)）")
            return false
        }
        // Prevent sweeping into another auto-sweeping wallet (loop risk) or draining native gas needed by sibling token wallets.
        let targetKey = Self.normalizedAddressKey(targetTrim, baseChain: rt.baseChain)
        let resolvedMap = resolvedWalletsByID
        for other in config.wallets where other.id != rt.config.id && other.sweepEnabled && WalletGenerator.baseChain(for: other.chain) == rt.baseChain {
            let otherAddr = resolvedMap[other.id]?.address ?? WalletResolver.resolve(other, testnet: config.settings.testnet).address
            if !otherAddr.isEmpty && Self.normalizedAddressKey(otherAddr, baseChain: rt.baseChain) == targetKey {
                let otherLabel = other.name.isEmpty ? Format.shortAddress(otherAddr) : other.name
                eventLog.log("warn", "无法转出 [\(rt.displayName)]：目标钱包「\(otherLabel)」开启了自动转出，已拦截以防循环转账")
                return false
            }
        }
        if !config.settings.sweepDryRun && (rt.config.chain == .eth || rt.config.chain == .tron) && !rt.resolved.address.isEmpty {
            let addrKey = Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address)
            if hasBlockingSiblingTokenWallet(addressKey: addrKey, excludingWalletID: walletID) {
                eventLog.log("warn", "无法转出 [\(rt.displayName)]：同地址存在待转出或状态未确认的代币钱包，已中止原生币转出以避免抽干 Gas/能量")
                return false
            }
        }
        if rt.config.includeExtraTokensOnAutoTransfer && (rt.config.chain == .eth || rt.config.chain == .tron) {
            guard rt.lastChecked != nil, rt.lastQueryError == nil, !rt.extraHoldingsDiscoveryFailed else {
                eventLog.log("warn", "无法转出 [\(rt.displayName)]：余额或同地址附属代币发现查询失败，已中止原生币转出以避免抽干 Gas/能量")
                return false
            }
        }
        if (rt.config.chain == .eth || rt.config.chain == .tron) && rt.config.nativeGasReserve > 0 && rt.config.nativeGasReserve >= rt.balanceDisplay && rt.lastChecked != nil {
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：余额低于或等于原生币保底 Gas 留存")
            return false
        }
        guard acquireProcessLockIfNeeded() else {
            eventLog.log("warn", "无法转出 [\(rt.displayName)]：检测到另一 CryptoSweep 进程正在执行转账，已跳过以防重复广播")
            return false
        }
        defer { releaseProcessLockIfNeeded() }
        let outcome = await performAutoTransfer(walletID: walletID, target: targetTrim, manual: true)
        return outcome == .succeededReal || outcome == .succeededDryRun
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
        TokenCatalog.canonicalAddressKey(address, baseChain: baseChain)
    }

    /// Lists all saved same-chain destinations (local saved wallets + address book), excluding the source address.
    /// Sorted: verified vault wallets → other saved wallets → address book contacts.
    static nonisolated func savedDestinations(
        for baseChain: Chain,
        excludingSource sourceAddress: String,
        wallets: [WalletConfig],
        addressBook: [AddressBookEntry],
        testnet: Bool,
        resolvedByID: [String: ResolvedWallet]? = nil
    ) -> [SavedDestination] {
        let srcKey = sourceAddress.isEmpty ? "" : normalizedAddressKey(sourceAddress, baseChain: baseChain)
        var seen: Set<String> = []
        var walletDests: [SavedDestination] = []

        for w in wallets where WalletGenerator.baseChain(for: w.chain) == baseChain {
            let resolved = resolvedByID?[w.id] ?? WalletResolver.resolve(w, testnet: testnet)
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
        addressBook: [AddressBookEntry] = [],
        resolvedByID: [String: ResolvedWallet]? = nil,
        previewCanSign: Bool? = nil
    ) -> AutoTransferReadiness {
        var issues: [String] = []
        var warnings: [String] = []
        var resolvedTarget: String?
        var resolvedTargetLabel: String?

        if rt.config.isVault {
            issues.append(L("readiness.issue_vault_source"))
        }
        let effectiveCanSweep = previewCanSign ?? rt.resolved.canSweep
        if rt.resolved.error != nil {
            issues.append(L("readiness.issue_invalid_config"))
        } else if !effectiveCanSweep {
            issues.append(L("readiness.issue_query_only"))
        }
        if rt.config.threshold <= 0 {
            issues.append(L("readiness.issue_no_threshold"))
        } else if let threshRaw = rt.thresholdRaw, !threshRaw.isZero {
            if rt.config.chain == .btc && rt.config.sweepMode == .excess && threshRaw < U256(TxService.btcDustSats) {
                issues.append(L("readiness.issue_btc_dust"))
            }
            if rt.config.chain == .eth || rt.config.chain == .tron {
                let nativeDecimals = (rt.config.chain == .eth) ? 18 : 6
                if rt.config.nativeGasReserve > 0 {
                    if let reserveRaw = U256.fromDisplay(rt.config.nativeGasReserve, decimals: nativeDecimals) {
                        if rt.config.nativeGasReserve >= rt.config.threshold || reserveRaw >= threshRaw {
                            issues.append(L("readiness.issue_gas_ge_threshold", String(format: "%g", rt.config.nativeGasReserve), String(format: "%g", rt.config.threshold)))
                        }
                    } else {
                        issues.append(L("readiness.issue_gas_too_small"))
                    }
                }
            }
        } else {
            issues.append(L("readiness.issue_threshold_too_small"))
        }

        // Prevent incoming-target loop: if another auto-transfer wallet already sends to THIS wallet.
        if !rt.resolved.address.isEmpty {
            let myKey = normalizedAddressKey(rt.resolved.address, baseChain: rt.baseChain)
            for other in allWallets where other.id != rt.config.id && other.sweepEnabled && WalletGenerator.baseChain(for: other.chain) == rt.baseChain {
                let otherTarget = other.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                if !otherTarget.isEmpty && normalizedAddressKey(otherTarget, baseChain: rt.baseChain) == myKey {
                    let otherName = other.name.isEmpty ? other.id : other.name
                    issues.append(L("readiness.issue_incoming_loop", otherName))
                    break
                }
            }
        }

        let targetTrim = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        if targetTrim.isEmpty {
            issues.append(L("readiness.issue_no_target"))
        } else {
            let v = validateRecipient(targetTrim, baseChain: rt.baseChain, sourceAddress: rt.resolved.address, testnet: settings.testnet)
            if !v.isValid {
                issues.append(L("readiness.issue_invalid_target", v.message))
            } else if v.isSelfTransfer {
                issues.append(L("readiness.issue_self_transfer"))
            } else {
                resolvedTarget = targetTrim
                let targetKey = normalizedAddressKey(targetTrim, baseChain: rt.baseChain)
                for other in allWallets where other.id != rt.config.id && WalletGenerator.baseChain(for: other.chain) == rt.baseChain {
                    let otherRes = resolvedByID?[other.id] ?? WalletResolver.resolve(other, testnet: settings.testnet)
                    var candidateAddrs: [String] = []
                    if otherRes.error == nil, !otherRes.address.isEmpty {
                        candidateAddrs.append(otherRes.address)
                    } else {
                        let cachedTrim = other.cachedAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !cachedTrim.isEmpty { candidateAddrs.append(cachedTrim) }
                        let overrideTrim = other.addressOverride.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !overrideTrim.isEmpty { candidateAddrs.append(overrideTrim) }
                    }
                    guard let matchedAddr = candidateAddrs.first(where: {
                        normalizedAddressKey($0, baseChain: rt.baseChain) == targetKey
                    }) else {
                        continue
                    }
                    let otherLabel = other.name.isEmpty ? Format.shortAddress(matchedAddr) : other.name
                    if resolvedTargetLabel == nil {
                        resolvedTargetLabel = otherLabel
                    }
                    if other.sweepEnabled {
                        issues.append(L("readiness.issue_target_loop", otherLabel))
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
                issues.append(L("readiness.issue_tron_fee_zero"))
            }
        }
        if rt.config.chain == .erc20 {
            if let ethExtra = rt.extraHoldings.first(where: { $0.id == "native" }), ethExtra.balanceRaw.isZero {
                warnings.append(L("readiness.warn_eth_zero_gas"))
            } else if rt.lastChecked != nil && !rt.ethNativeBalanceUnknown && !rt.extraHoldings.contains(where: { $0.id == "native" }) {
                warnings.append(L("readiness.warn_eth_zero_gas"))
            }
        }
        if (rt.config.chain == .eth || rt.config.chain == .tron) && rt.config.includeExtraTokensOnAutoTransfer && rt.config.nativeGasReserve <= 0 && rt.config.sweepMode == .all {
            warnings.append(L("readiness.warn_recommend_gas_reserve"))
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
        let baseChain = rt.baseChain
        let primaryCanonical = TokenCatalog.canonicalContract(primaryContract, baseChain: baseChain)
        let isBusy = (rt.status == .sweeping)
        let hasConfigError = (rt.resolved.error != nil)

        if let snap = snapshot,
           snap.baseChain == baseChain,
           !rt.resolved.address.isEmpty,
           TokenCatalog.canonicalAddressKey(snap.address, baseChain: baseChain) == TokenCatalog.canonicalAddressKey(rt.resolved.address, baseChain: baseChain) {
            let nativeRaw: U256? = snap.holdings.first(where: { $0.id == "native" })?.balanceRaw ?? .zero
            var entries: [WalletTransferAssetEntry] = snap.holdings.map { h in
                let isNative = (h.id == "native")
                let isPrimary: Bool
                if isNative {
                    isPrimary = (rt.config.chain == .btc || rt.config.chain == .eth || rt.config.chain == .tron)
                } else {
                    isPrimary = !primaryCanonical.isEmpty && TokenCatalog.canonicalContract(h.contract, baseChain: baseChain) == primaryCanonical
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
            // Preserve a configured custom / L2 primary token when the live lookup (e.g. non-mainnet EVM
            // or unindexed token) did not return it.
            if (rt.config.chain == .erc20 || rt.config.chain == .trc20),
               !primaryCanonical.isEmpty,
               !entries.contains(where: \.isPrimary) {
                let primaryAsset = TransferAsset(
                    id: primaryCanonical,
                    baseChain: baseChain,
                    symbol: rt.resolved.symbol,
                    contract: primaryContract,
                    decimals: rt.decimals,
                    balanceRaw: rt.balanceRaw,
                    balanceDisplay: rt.balanceDisplay,
                    priceCNY: rt.priceCNY,
                    isNative: false,
                    isKnown: true
                )
                let elig = evaluateTransferEligibility(
                    canSweep: rt.resolved.canSweep, isBusy: isBusy, hasConfigError: hasConfigError,
                    asset: primaryAsset, nativeBalanceRaw: nativeRaw, tronFeeLimitSun: tronFeeLimitSun
                )
                entries.insert(WalletTransferAssetEntry(asset: primaryAsset, eligibility: elig, isPrimary: true), at: 0)
            }
            return entries
        }

        let primaryIsNative = (rt.config.chain == .btc || rt.config.chain == .eth || rt.config.chain == .tron)
        let nativeRaw: U256? = {
            if primaryIsNative { return rt.balanceRaw }
            if let nativeExtra = rt.extraHoldings.first(where: { $0.id == "native" }) { return nativeExtra.balanceRaw }
            let nativeUnknown = rt.ethNativeBalanceUnknown || (rt.config.chain == .trc20 && rt.extraHoldingsDiscoveryFailed)
            return (rt.lastChecked != nil && !nativeUnknown) ? .zero : nil
        }()

        let primaryAsset = TransferAsset(
            id: primaryIsNative ? "native" : primaryCanonical,
            baseChain: baseChain, symbol: rt.displaySymbol,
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
        if AppConfig.isLocked {
            return WalletGenerator.VerificationReport(
                wallet: WalletConfig(),
                address: "",
                steps: [
                    WalletGenerator.VerificationStep(
                        id: "guard",
                        title: L("vault.verify.guard_title"),
                        passed: false,
                        isAdvisory: false,
                        detail: ConfigCryptoError.vaultLocked.localizedDescription
                    )
                ],
                warning: nil
            )
        }
        if let loadErr = AppConfig.lastKeychainError ?? AppConfig.lastLoadError {
            return WalletGenerator.VerificationReport(
                wallet: WalletConfig(),
                address: "",
                steps: [
                    WalletGenerator.VerificationStep(
                        id: "guard",
                        title: L("vault.verify.guard_title"),
                        passed: false,
                        isAdvisory: false,
                        detail: L("vault.verify.guard_locked_detail", loadErr)
                    )
                ],
                warning: nil
            )
        }
        let chain = WalletGenerator.baseChain(for: baseChain)
        let testnet = config.settings.testnet
        guard let generated = WalletGenerator.generate(baseChain: chain, testnet: testnet) else {
            return WalletGenerator.VerificationReport(
                wallet: WalletConfig(),
                address: "",
                steps: [
                    WalletGenerator.VerificationStep(
                        id: "generate",
                        title: L("vault.verify.gen_title"),
                        passed: false,
                        isAdvisory: false,
                        detail: L("vault.verify.gen_failed")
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
        newWallet.name = trimmedName.isEmpty ? L("vault.verify.default_name", chainTag, Self.makeShortTimestampFormatter().string(from: Date())) : trimmedName
        newWallet.chain = generated.chain
        newWallet.mnemonic = generated.mnemonic
        newWallet.privateKey = generated.privateKeyHex
        newWallet.derivationPath = generated.derivationPath
        newWallet.isVault = true
        newWallet.sweepEnabled = false
        newWallet.verifiedLocally = false
        newWallet.generated = true
        newWallet.generatedBy = forSourceWalletID ?? ""
        newWallet.generatedAt = Self.makeISOFormatter().string(from: Date())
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

        // Persist locally & Step 3: Real disk read-back verification (fail closed on non-ENOENT read errors!).
        let prevRawData: Data?
        do {
            prevRawData = try AppConfig.readExistingData(at: AppConfig.configURL)
        } catch {
            steps.append(WalletGenerator.VerificationStep(
                id: "disk",
                title: L("vgen.disk.title"),
                passed: false,
                isAdvisory: false,
                detail: L("vault.verify.disk_read_orig_failed", error.localizedDescription)
            ))
            eventLog.log("error", "保存新建冷钱包失败（无法读取原配置）: \(error.localizedDescription)")
            return WalletGenerator.VerificationReport(wallet: newWallet, address: generated.address, steps: steps, warning: nil)
        }
        var persistedConfig = config
        persistedConfig.upsert(newWallet)
        do {
            persistedConfig = try persistedConfig.save()
        } catch {
            steps.append(WalletGenerator.VerificationStep(
                id: "disk",
                title: L("vgen.disk.title"),
                passed: false,
                isAdvisory: false,
                detail: L("vault.verify.disk_write_failed", error.localizedDescription)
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
            // Roll back disk file (via raw bytes without touching Keychain again) and remove newly stored Keychain item.
            if persistedConfig.settings.useKeychainForSecrets {
                KeychainHelper.delete(walletID: newWallet.id)
            }
            if AppConfig.restoreRawConfigFile(prevRawData) {
                eventLog.log("error", "新建冷钱包磁盘回读校验失败，已回滚配置文件")
            } else {
                eventLog.log("error", "新建冷钱包磁盘回读校验失败，且回滚原配置文件失败，请检查 \(AppConfig.configURL.path)")
            }
            return WalletGenerator.VerificationReport(wallet: newWallet, address: generated.address, steps: steps, warning: nil)
        }

        // Mark verifiedLocally = true and commit to active engine state.
        newWallet.verifiedLocally = true
        newWallet.cachedAddress = generated.address
        persistedConfig.upsert(newWallet)
        do {
            persistedConfig = try persistedConfig.save()
        } catch {
            // Non-fatal: wallet is already verified on disk, keep flag in memory too.
            eventLog.log("warn", "更新冷钱包验证标记失败: \(error.localizedDescription)")
        }
        config = persistedConfig
        configRevision += 1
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
                    title: L("vault.verify.chain_title"),
                    passed: true,
                    isAdvisory: true,
                    detail: utxos.isEmpty ? L("vault.verify.btc_ok_empty") : L("vault.verify.btc_ok_utxos", utxos.count)
                )
            } catch {
                chainStep = WalletGenerator.VerificationStep(
                    id: "chain",
                    title: L("vault.verify.chain_title"),
                    passed: false,
                    isAdvisory: true,
                    detail: L("vault.verify.node_unreachable", error.localizedDescription)
                )
            }
        case .eth, .erc20:
            if let ethBytes = ETHAddress.parse(generated.address) {
                do {
                    let bal = try await ethApi.balance(address: ethBytes)
                    chainStep = WalletGenerator.VerificationStep(
                        id: "chain",
                        title: L("vault.verify.chain_title"),
                        passed: true,
                        isAdvisory: true,
                        detail: bal.isZero ? L("vault.verify.evm_ok_empty") : L("vault.verify.evm_ok")
                    )
                } catch {
                    chainStep = WalletGenerator.VerificationStep(
                        id: "chain",
                        title: L("vault.verify.chain_title"),
                        passed: false,
                        isAdvisory: true,
                        detail: L("vault.verify.rpc_unreachable", error.localizedDescription)
                    )
                }
            } else {
                chainStep = WalletGenerator.VerificationStep(id: "chain", title: L("vault.verify.chain_title"), passed: false, isAdvisory: true, detail: L("vault.verify.addr_parse_err"))
            }
        case .tron, .trc20:
            do {
                let ov = try await tronApi.accountOverview(address: generated.address)
                if !ov.isActivated {
                    advisoryWarning = L("vault.verify.tron_unactivated_warn")
                }
                chainStep = WalletGenerator.VerificationStep(
                    id: "chain",
                    title: L("vault.verify.chain_title"),
                    passed: true,
                    isAdvisory: true,
                    detail: ov.isActivated ? L("vault.verify.tron_ok_activated") : L("vault.verify.tron_ok_unactivated")
                )
            } catch {
                advisoryWarning = L("vault.verify.tron_unreachable_warn")
                chainStep = WalletGenerator.VerificationStep(
                    id: "chain",
                    title: L("vault.verify.chain_title"),
                    passed: false,
                    isAdvisory: true,
                    detail: L("vault.verify.tron_unreachable", error.localizedDescription)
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
            return .unavailable(reason: L("elig.invalid_config"))
        }
        if !canSweep {
            return .unavailable(reason: L("elig.query_only"))
        }
        if isBusy {
            return .unavailable(reason: L("elig.transfer_busy"))
        }
        if !asset.isKnown {
            return .unavailable(reason: L("elig.unknown_token"))
        }
        if !asset.isNative {
            switch asset.baseChain {
            case .eth, .erc20:
                if ETHAddress.parse(asset.contract) == nil {
                    return .unavailable(reason: L("elig.invalid_erc20"))
                }
            case .tron, .trc20:
                if TRONAddress.parse(asset.contract) == nil {
                    return .unavailable(reason: L("elig.invalid_trc20"))
                }
            case .btc:
                return .unavailable(reason: L("elig.btc_no_tokens"))
            }
        }
        if asset.balanceRaw.isZero {
            return .unavailable(reason: L("elig.zero_balance", asset.symbol))
        }
        if asset.baseChain == .btc && asset.isNative && asset.balanceRaw < U256(546) {
            return .unavailable(reason: L("elig.btc_below_dust"))
        }
        if asset.baseChain == .eth && !asset.isNative {
            if let native = nativeBalanceRaw, native.isZero {
                return .unavailable(reason: L("elig.eth_zero_gas"))
            }
        }
        if asset.baseChain == .tron && !asset.isNative {
            if tronFeeLimitSun == 0 {
                return .unavailable(reason: L("elig.tron_fee_limit_zero"))
            }
            if let native = nativeBalanceRaw, native.isZero {
                return .available(warning: L("elig.trx_zero_energy_warn"))
            }
        }
        return .available(warning: nil)
    }

    /// Validates a recipient address against the source wallet's base chain and network.
    /// Supports BTC P2PKH / P2SH / P2WPKH / P2WSH / Taproot P2TR + uppercase Bech32,
    /// ETH checksum/hex/bare-hex, and TRON Base58Check/41-hex with canonical self-transfer detection.
    static nonisolated func validateRecipient(
        _ rawAddress: String,
        baseChain: Chain,
        sourceAddress: String,
        testnet: Bool
    ) -> (isValid: Bool, message: String, isSelfTransfer: Bool) {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (false, L("recipient.empty"), false)
        }
        let targetKey: String
        switch baseChain {
        case .btc:
            guard let parsed = BTCAddress.parseRecipient(trimmed, testnet: testnet) else {
                return (false, testnet ? L("recipient.invalid_btc_testnet") : L("recipient.invalid_btc_mainnet"), false)
            }
            targetKey = parsed.canonicalAddress
        case .eth:
            guard let bytes = ETHAddress.parse(trimmed) else {
                return (false, L("recipient.invalid_eth"), false)
            }
            targetKey = "0x" + Hex.encode(bytes)
        case .tron:
            guard let bytes = TRONAddress.parse(trimmed) else {
                return (false, L("recipient.invalid_tron"), false)
            }
            targetKey = TRONAddress.hexForm(bytes)
        default:
            return (false, L("recipient.unsupported_chain"), false)
        }
        let srcKey = sourceAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? ""
            : TokenCatalog.canonicalAddressKey(sourceAddress, baseChain: baseChain)
        let isSelf = !srcKey.isEmpty && (targetKey == srcKey)
        if isSelf {
            return (true, L("recipient.self_transfer_fee"), true)
        }
        let netText = (baseChain == .btc)
            ? (testnet ? L("recipient.net_btc_testnet") : L("recipient.net_btc_mainnet"))
            : (baseChain == .eth ? "Ethereum" : "TRON")
        return (true, L("recipient.valid", netText), false)
    }

    /// Estimates network fee / Energy / Bandwidth prior to confirming a manual transfer.
    func estimateTransferFee(
        walletID: String,
        asset: TransferAsset,
        amountMode: TransferAmountMode,
        recipient: String?,
        nativeGasReserveRaw: U256 = .zero,
        btcExcessReserveSats: U256 = .zero
    ) async -> TransferFeeEstimate? {
        guard let rt = runtimesByID[walletID] else { return nil }
        let evmChainId: Int?
        if asset.baseChain == .eth || asset.baseChain == .erc20 {
            if let existing = effectiveEvmChainId {
                evmChainId = existing
            } else {
                let startRpc = config.providers.ethRpc
                let startOverride = config.providers.ethChainId
                let fetched = try? await ethApi.chainId()
                if let fetched, config.providers.ethRpc == startRpc && config.providers.ethChainId == startOverride {
                    detectedEvmChainId = fetched
                    onStateChange?()
                }
                evmChainId = fetched
            }
        } else {
            evmChainId = nil
        }
        let nativePrice: Double? = {
            let isTestnet: Bool = {
                switch asset.baseChain {
                case .btc, .tron, .trc20:
                    return config.settings.testnet
                case .eth, .erc20:
                    return isEvmTestnet(chainId: evmChainId)
                }
            }()
            if isTestnet { return nil }
            if asset.isNative, let p = asset.priceCNY { return p }
            if let fromExtras = rt.extraHoldings.first(where: { $0.id == "native" })?.priceCNY {
                return fromExtras
            }
            if rt.config.chain == asset.baseChain, let p = rt.priceCNY {
                return p
            }
            let pid: String?
            switch asset.baseChain {
            case .btc:
                pid = "bitcoin"
            case .eth, .erc20:
                pid = evmChainId.flatMap { EVMNetworkPreset.metadata(for: $0).nativePriceId }
            case .tron, .trc20:
                pid = "tron"
            }
            if let pid {
                return priceService.cachedPrices(ids: [pid], fiat: config.settings.fiatCurrency)[pid]
            }
            return nil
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
            nativeGasReserveRaw: nativeGasReserveRaw,
            btcExcessReserveSats: btcExcessReserveSats
        )
    }

    /// Queries TRON Energy / Bandwidth for display in WalletDetailView.
    func fetchTronResource(address: String) async -> TronApi.AccountResource? {
        try? await tronApi.accountResource(address: address)
    }

    /// Executes one or more user-selected asset transfers in safe order (tokens FIRST, native coin LAST).
    /// Locks by `(walletID, canonicalAddress)`, tracks monotonic ETH nonce + pending gas/TRX burn deductions,
    /// re-validates live config across every `await`, and keeps `dryRun` strictly free of persistent side effects.
    func manualTransferBatch(
        walletID: String,
        items: [BatchTransferPlanItem],
        recipient: String,
        expectedDryRun: Bool? = nil,
        expectedAddress: String? = nil,
        expectedChain: Chain? = nil,
        expectedContractKey: String? = nil,
        expectedDecimals: Int? = nil,
        expectedProviders: ProviderConfig? = nil,
        expectedTestnet: Bool? = nil,
        onItemUpdate: ((Int, BatchTransferOutcomeItem) -> Void)? = nil
    ) async -> [BatchTransferOutcomeItem] {
        let ordered = Self.orderedForTransfer(
            items,
            isNative: { $0.asset.isNative },
            value: { item in item.asset.priceCNY.map { item.asset.balanceDisplay * $0 } }
        )
        guard !ordered.isEmpty else { return [] }
        guard let rt = runtimesByID[walletID] else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: L("batch.err.wallet_not_found")) }
        }
        // Fail closed if the wallet, RPC provider, testnet flag, or dry-run mode changed
        // between UI confirmation and entering the async Task (TOCTOU guard).
        let contextMismatch =
            (expectedDryRun != nil && config.settings.sweepDryRun != expectedDryRun)
            || (expectedTestnet != nil && config.settings.testnet != expectedTestnet)
            || (expectedProviders != nil && config.providers != expectedProviders)
            || (expectedAddress != nil && rt.resolved.address != expectedAddress)
            || (expectedChain != nil && rt.config.chain != expectedChain)
            || (expectedContractKey != nil && rt.primaryContractKey != expectedContractKey)
            || (expectedDecimals != nil && rt.decimals != expectedDecimals)
        if contextMismatch {
            return ordered.map {
                BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: L("batch.err.context_changed_before"))
            }
        }
        guard !isWalletOrAddressBusy(walletID: walletID, rt: rt) else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: L("batch.err.wallet_or_addr_busy")) }
        }
        guard rt.resolved.error == nil else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: L("batch.err.invalid_config")) }
        }
        guard rt.resolved.canSweep else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: L("elig.query_only")) }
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
        guard acquireProcessLockIfNeeded() else {
            return ordered.map { BatchTransferOutcomeItem(id: $0.id, asset: $0.asset, outcome: nil, error: L("batch.err.other_process_busy")) }
        }

        let addrLock = Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address)
        let initialAddress = rt.resolved.address
        let initialChain = rt.config.chain
        let initialContractKey = rt.primaryContractKey
        let initialDecimals = rt.decimals
        let initialDryRun = config.settings.sweepDryRun
        let initialProviders = config.providers
        let initialTestnet = config.settings.testnet
        sweepingIDs.insert(walletID)
        sweepingAddressKeys.insert(addrLock)
        // LIFO defer order: (1) remove busy locks, (2) persist final counters & release process lock,
        // (3) notify AppModel via onStateChange?() — so if syncFromEngine() synchronously runs lockVault()/stop(),
        // all final cooldowns and reset counters are ALREADY durably flushed to runtime_state.json!
        defer { onStateChange?() }
        defer {
            if !initialDryRun && processLockDepth > 1 && processLockEpoch == lifecycleEpoch {
                persistRuntimeState()
            }
            releaseProcessLockIfNeeded()
        }
        defer {
            sweepingIDs.remove(walletID)
            sweepingAddressKeys.remove(addrLock)
        }

        if var live = runtimesByID[walletID] {
            live.status = .sweeping
            live.lastError = nil
            if !initialDryRun {
                live.pendingAutoTransferApproval = false
            }
            runtimesByID[walletID] = live
        }
        onStateChange?()

        var results: [BatchTransferOutcomeItem] = []
        var tokenFailed = false
        var ethNonceUncertain = false
        var tronBroadcastUncertain = false
        var lastTxid: String?
        var attemptedRealBroadcast = false
        var nextEthNonce: UInt64? = nil
        var reservedEthWei: U256 = .zero
        var initialEthBalanceWei: U256? = nil
        var reservedTrxSun: UInt64 = 0
        var initialTrxBalanceSun: UInt64? = nil
        var reservedTronEnergy: Int64 = 0
        var reservedTronBandwidth: Int64 = 0
        var initialTronEnergyAvailable: Int64? = nil
        var initialTronBandwidthAvailable: Int64? = nil

        for (idx, item) in ordered.enumerated() {
            // Re-validate live wallet identity, chain/token metadata, network/RPC endpoints, testnet flag & dryRun mode across awaits.
            guard let liveRT = runtimesByID[walletID],
                  liveRT.resolved.error == nil,
                  liveRT.resolved.canSweep,
                  isSameTransferContext(
                      liveRT,
                      address: initialAddress,
                      chain: initialChain,
                      contractKey: initialContractKey,
                      decimals: initialDecimals,
                      providers: initialProviders,
                      testnet: initialTestnet
                  ),
                  config.settings.sweepDryRun == initialDryRun else {
                let aborted = BatchTransferOutcomeItem(
                    id: item.id,
                    asset: item.asset,
                    outcome: nil,
                    error: L("batch.err.context_changed_during")
                )
                results.append(aborted)
                onItemUpdate?(idx, aborted)
                continue
            }
            if item.asset.baseChain == .eth && ethNonceUncertain {
                let skipped = BatchTransferOutcomeItem(
                    id: item.id,
                    asset: item.asset,
                    outcome: nil,
                    error: L("batch.err.eth_nonce_uncertain")
                )
                results.append(skipped)
                onItemUpdate?(idx, skipped)
                continue
            }
            if item.asset.baseChain == .tron && tronBroadcastUncertain {
                let skipped = BatchTransferOutcomeItem(
                    id: item.id,
                    asset: item.asset,
                    outcome: nil,
                    error: L("batch.err.tron_broadcast_uncertain")
                )
                results.append(skipped)
                onItemUpdate?(idx, skipped)
                continue
            }
            if item.asset.isNative && tokenFailed {
                let skipped = BatchTransferOutcomeItem(
                    id: item.id,
                    asset: item.asset,
                    outcome: nil,
                    error: L("batch.err.prev_token_failed_skip_native")
                )
                results.append(skipped)
                onItemUpdate?(idx, skipped)
                continue
            }
            var itemAttemptedBroadcast = false
            let manualBeforeBroadcast: @MainActor () throws -> Void = { [self] in
                guard let currentRT = self.runtimesByID[walletID],
                      currentRT.resolved.error == nil,
                      currentRT.resolved.canSweep,
                      self.isSameTransferContext(
                          currentRT,
                          address: initialAddress,
                          chain: initialChain,
                          contractKey: initialContractKey,
                          decimals: initialDecimals,
                          providers: initialProviders,
                          testnet: initialTestnet
                      ),
                      self.config.settings.sweepDryRun == initialDryRun else {
                    throw TransferAbortedByConfigChange(message: L("batch.err.context_changed_broadcast"))
                }
                attemptedRealBroadcast = true
                itemAttemptedBroadcast = true
            }
            do {
                let outcome: TransferOutcome
                let reserve = (item.asset.isNative && item.mode == .all) ? item.nativeGasReserveRaw : nil
                switch item.asset.baseChain {
                case .btc:
                    let btcExcess = (item.mode == .all) ? (item.btcExcessReserveSats ?? .zero) : .zero
                    let isBtcExcess = !btcExcess.isZero
                    outcome = try await TxService.sendBTC(
                        rt: liveRT, target: trimmedTarget, symbol: item.asset.symbol,
                        plan: TxService.BTCPlan(mode: item.mode, reserveThresholdSats: btcExcess, isExcessSweep: isBtcExcess),
                        settings: config.settings, btcApi: btcApi, dryRun: initialDryRun,
                        logTag: L("tx.tag.transfer"), eventLog: eventLog,
                        beforeBroadcast: manualBeforeBroadcast
                    )
                case .eth:
                    outcome = try await TxService.sendETH(
                        rt: liveRT, isToken: !item.asset.isNative, contractAddress: item.asset.contract,
                        symbol: item.asset.symbol, decimals: item.asset.decimals, target: trimmedTarget,
                        amountMode: item.mode, excessReserveRaw: reserve,
                        ethApi: ethApi, dryRun: initialDryRun, logTag: L("tx.tag.transfer"), eventLog: eventLog,
                        nonceOverride: nextEthNonce,
                        reservedEthWei: reservedEthWei,
                        initialEthBalanceWei: initialEthBalanceWei,
                        beforeBroadcast: manualBeforeBroadcast
                    )
                    if initialEthBalanceWei == nil, let liveEth = outcome.liveEthBalanceWei {
                        initialEthBalanceWei = liveEth
                    }
                    if let usedNonce = outcome.ethUsedNonce {
                        nextEthNonce = usedNonce &+ 1
                    }
                    if let gasCost = outcome.ethMaxGasCostWei {
                        reservedEthWei = reservedEthWei.adding(gasCost)
                    }
                case .tron:
                    outcome = try await TxService.sendTRON(
                        rt: liveRT, isToken: !item.asset.isNative, contractAddress: item.asset.contract,
                        symbol: item.asset.symbol, decimals: item.asset.decimals, target: trimmedTarget,
                        amountMode: item.mode, excessReserveRaw: reserve,
                        settings: config.settings, tronApi: tronApi, dryRun: initialDryRun,
                        logTag: L("tx.tag.transfer"), eventLog: eventLog,
                        reservedTrxSun: reservedTrxSun,
                        initialTrxBalanceSun: initialTrxBalanceSun,
                        reservedTronEnergy: reservedTronEnergy,
                        reservedTronBandwidth: reservedTronBandwidth,
                        initialTronEnergyAvailable: initialTronEnergyAvailable,
                        initialTronBandwidthAvailable: initialTronBandwidthAvailable,
                        beforeBroadcast: manualBeforeBroadcast
                    )
                    if initialTrxBalanceSun == nil, let liveTrx = outcome.liveTrxBalanceSun {
                        initialTrxBalanceSun = liveTrx
                    }
                    if initialTronEnergyAvailable == nil, let liveEnergy = outcome.liveTronEnergyAvailable {
                        initialTronEnergyAvailable = liveEnergy
                    }
                    if initialTronBandwidthAvailable == nil, let liveBw = outcome.liveTronBandwidthAvailable {
                        initialTronBandwidthAvailable = liveBw
                    }
                    if let burnSun = outcome.tronEstimatedBurnSun {
                        reservedTrxSun = TxService.safeAddUInt64(reservedTrxSun, burnSun) ?? UInt64.max
                    }
                    if let energyUsed = outcome.tronEstimatedEnergyUsed, energyUsed > 0 {
                        let (sum, ov) = reservedTronEnergy.addingReportingOverflow(energyUsed)
                        reservedTronEnergy = ov ? Int64.max : sum
                    }
                    if let bwUsed = outcome.tronEstimatedBandwidthUsed, bwUsed > 0 {
                        let (sum, ov) = reservedTronBandwidth.addingReportingOverflow(bwUsed)
                        reservedTronBandwidth = ov ? Int64.max : sum
                    }
                default:
                    throw engineError(L("mon.err.unsupported_chain"))
                }
                lastTxid = outcome.txid
                if !initialDryRun {
                    let now = Date()
                    recordAddressCooldownAndPersist(addrLock, at: now)
                    invalidateTronOverviewCache(for: initialAddress)
                    if var live = runtimesByID[walletID],
                       isSameTransferContext(
                           live,
                           address: initialAddress,
                           chain: initialChain,
                           contractKey: initialContractKey,
                           decimals: initialDecimals,
                           providers: initialProviders,
                           testnet: initialTestnet
                       ) {
                        live.lastSweepTx = outcome.txid
                        live.lastSweepAt = now
                        runtimesByID[walletID] = live
                    }
                }
                let res = BatchTransferOutcomeItem(id: item.id, asset: item.asset, outcome: outcome, error: nil)
                results.append(res)
                onItemUpdate?(idx, res)
                eventLog.log("sweep", "\(initialDryRun ? "[dry-run] " : "")转出成功 [\(liveRT.displayName)]: \(outcome.sentAmountText) → \(outcome.recipient) (\(outcome.txid))")
                if !initialDryRun && idx < ordered.count - 1 {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                }
            } catch {
                if !item.asset.isNative { tokenFailed = true }
                if !initialDryRun && item.asset.baseChain == .eth && itemAttemptedBroadcast {
                    ethNonceUncertain = true
                }
                if !initialDryRun && item.asset.baseChain == .tron && itemAttemptedBroadcast {
                    tronBroadcastUncertain = true
                }
                let res = BatchTransferOutcomeItem(id: item.id, asset: item.asset, outcome: nil, error: error.localizedDescription)
                results.append(res)
                onItemUpdate?(idx, res)
                eventLog.log("error", "转出失败 [\(liveRT.displayName)] \(item.asset.symbol): \(error.localizedDescription)")
            }
        }

        let anySuccess = results.contains(where: \.succeeded)
        let firstError = results.first(where: { $0.error != nil })?.error
        if !initialDryRun && (anySuccess || attemptedRealBroadcast) {
            invalidateTronOverviewCache(for: initialAddress)
            recordAddressCooldownAndPersist(addrLock)
            clearPendingApprovals(forAddressKey: addrLock)
        }
        if var updated = runtimesByID[walletID] {
            let sameContext = isSameTransferContext(
                updated,
                address: initialAddress,
                chain: initialChain,
                contractKey: initialContractKey,
                decimals: initialDecimals,
                providers: initialProviders,
                testnet: initialTestnet
            )
            if initialDryRun {
                if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                updated.pendingAutoTransferApproval = updated.pendingAutoTransferApproval && sameContext && canKeepPendingApproval(for: updated)
            } else {
                if sameContext {
                    if let tx = lastTxid {
                        updated.lastSweepTx = tx
                        updated.lastSweepAt = Date()
                    } else if attemptedRealBroadcast {
                        // Record cooldown on real broadcast error/timeout to avoid rapid double-sends.
                        updated.lastSweepAt = Date()
                    }
                }
                if !sameContext || !updated.config.enabled || updated.resolved.error != nil || !updated.resolved.canSweep {
                    if updated.status == .sweeping {
                        updated.status = restoredStatus(for: updated)
                    }
                } else if anySuccess {
                    updated.pendingAutoTransferApproval = false
                    updated.consecutiveTriggers = 0
                    updated.consecutiveAutoFailures = 0
                    updated.status = .idle
                    updated.lastError = nil
                } else if config.settings.sweepDryRun != initialDryRun {
                    if updated.status == .sweeping {
                        updated.status = restoredStatus(for: updated)
                    }
                } else if let err = firstError {
                    updated.status = .error
                    updated.lastError = L("mon.err.transfer_failed_prefix", err)
                } else {
                    updated.status = restoredStatus(for: updated)
                }
            }
            runtimesByID[walletID] = updated
        }
        if anySuccess && config.settings.notifyEnabled {
            let count = results.filter(\.succeeded).count
            Notifier.shared.notify(
                title: initialDryRun ? L("notify.transfer_dryrun.title") : L("notify.transfer_broadcast.title"),
                body: L("notify.transfer.body", rt.displayName, count, Format.shortAddress(trimmedTarget))
            )
        }
        onStateChange?()
        return results
    }

    /// Fail-closed pre-flight on-chain fuel check before automatic broadcast.
    /// Exact TRON energy/shortfall/TRX affordability is verified fail-closed per-tx inside
    /// `TxService.sendTRON` via `estimateTRC20Energy` + `evaluateTronTRC20Affordability` so
    /// partial staked energy is never falsely rejected by a hardcoded heuristic.
    private func preflightAutoTransferOnChain(
        rt: WalletRuntime,
        includesTRC20: Bool,
        includesERC20: Bool
    ) async throws {
        if includesTRC20 {
            if config.settings.tronFeeLimitSun == 0 {
                throw engineError(L("mon.err.auto_tron_fee_limit_zero"))
            }
        }
        if includesERC20, let ethAddr = rt.resolved.ethAddress {
            let ethBal = try await ethApi.balance(address: ethAddr)
            if ethBal.isZero {
                throw engineError(L("mon.err.auto_eth_zero_gas"))
            }
        }
    }

    private struct AutoTransferGuardSnapshot {
        let initialAddress: String
        let initialChain: Chain
        let initialContractKey: String
        let initialDecimals: Int
        let expectedTargetKey: String
        let initialDryRun: Bool
        let initialProviders: ProviderConfig
        let initialTestnet: Bool
        let initialThreshold: Double
        let initialSweepMode: SweepMode
        let initialNativeGasReserve: Double
        let initialIncludeExtraTokens: Bool
    }

    /// Re-verifies after every `await` that wallet identity, chain/contract/decimals, network RPC,
    /// policy, target, and `dryRun` are unchanged. Throws `TransferAbortedByConfigChange` so
    /// intentional user toggles/edits abort cleanly without tripping the failure circuit breaker.
    private func validateAutoTransferStillAuthorized(
        walletID: String,
        snapshot: AutoTransferGuardSnapshot,
        manual: Bool
    ) throws -> WalletRuntime {
        guard let latest = runtimesByID[walletID],
              latest.resolved.error == nil,
              latest.resolved.canSweep,
              latest.resolved.address == snapshot.initialAddress,
              latest.config.chain == snapshot.initialChain,
              latest.primaryContractKey == snapshot.initialContractKey,
              latest.decimals == snapshot.initialDecimals,
              latest.config.enabled,
              !latest.config.isVault else {
            throw TransferAbortedByConfigChange(message: L("mon.abort.wallet_changed"))
        }
        guard config.providers == snapshot.initialProviders,
              config.settings.testnet == snapshot.initialTestnet else {
            throw TransferAbortedByConfigChange(message: L("mon.abort.network_changed"))
        }
        guard config.settings.sweepDryRun == snapshot.initialDryRun else {
            throw TransferAbortedByConfigChange(message: L("mon.abort.dryrun_changed"))
        }
        let liveTarget = latest.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let liveTargetKey = liveTarget.isEmpty ? "" : TokenCatalog.canonicalAddressKey(liveTarget, baseChain: latest.baseChain)
        guard liveTargetKey == snapshot.expectedTargetKey else {
            throw TransferAbortedByConfigChange(message: L("mon.abort.target_changed"))
        }
        if !manual {
            guard AppConfig.lastKeychainError == nil else {
                throw TransferAbortedByConfigChange(message: L("mon.abort.keychain_error"))
            }
            guard !AppConfig.isLocked,
                  !suppressAutoSweepLocally,
                  config.settings.autoSweepMaster
                    && latest.config.sweepEnabled
                    && config.settings.autoTransferMode == .autoBroadcast else {
                throw TransferAbortedByConfigChange(message: L("mon.abort.policy_changed"))
            }
            guard latest.config.threshold == snapshot.initialThreshold,
                  latest.config.sweepMode == snapshot.initialSweepMode,
                  latest.config.nativeGasReserve == snapshot.initialNativeGasReserve,
                  latest.config.includeExtraTokensOnAutoTransfer == snapshot.initialIncludeExtraTokens else {
                throw TransferAbortedByConfigChange(message: L("mon.abort.params_changed"))
            }
            if !snapshot.initialDryRun && (latest.config.chain == .eth || latest.config.chain == .tron) && !latest.resolved.address.isEmpty {
                let addrKey = Self.addressLockKey(baseChain: latest.baseChain, address: latest.resolved.address)
                if hasBlockingSiblingTokenWallet(addressKey: addrKey, excludingWalletID: walletID) {
                    throw TransferAbortedByConfigChange(message: L("mon.abort.sibling_token_blocking"))
                }
            }
        }
        return latest
    }

    @discardableResult
    private func performAutoTransfer(walletID: String, target: String, manual: Bool) async -> AutoTransferRunOutcome {
        guard var rt = runtimesByID[walletID] else { return .skipped }
        guard !isWalletOrAddressBusy(walletID: walletID, rt: rt) else {
            eventLog.log("warn", "钱包或同地址正在转账中，已忽略重复触发")
            return .skipped
        }
        guard rt.resolved.error == nil else {
            eventLog.log("error", "钱包「\(rt.displayName)」配置无效，无法自动转账")
            return .skipped
        }
        let addrLock = Self.addressLockKey(baseChain: rt.baseChain, address: rt.resolved.address)
        let initialAddress = rt.resolved.address
        let dryRun = config.settings.sweepDryRun
        let guardSnapshot = AutoTransferGuardSnapshot(
            initialAddress: initialAddress,
            initialChain: rt.config.chain,
            initialContractKey: rt.primaryContractKey,
            initialDecimals: rt.decimals,
            expectedTargetKey: TokenCatalog.canonicalAddressKey(target, baseChain: rt.baseChain),
            initialDryRun: dryRun,
            initialProviders: config.providers,
            initialTestnet: config.settings.testnet,
            initialThreshold: rt.config.threshold,
            initialSweepMode: rt.config.sweepMode,
            initialNativeGasReserve: rt.config.nativeGasReserve,
            initialIncludeExtraTokens: rt.config.includeExtraTokensOnAutoTransfer
        )

        sweepingIDs.insert(walletID)
        sweepingAddressKeys.insert(addrLock)
        // LIFO defer order: (1) remove busy locks & persist final trigger/failure counters BEFORE
        // onStateChange?() can synchronously trigger pending lockVault()/stop(), (2) notify AppModel.
        defer { onStateChange?() }
        defer {
            sweepingIDs.remove(walletID)
            sweepingAddressKeys.remove(addrLock)
            if !dryRun && processLockDepth > 0 && processLockEpoch == lifecycleEpoch {
                persistRuntimeState()
            }
        }

        rt.status = .sweeping
        rt.lastError = nil
        if !dryRun {
            rt.pendingAutoTransferApproval = false
        }
        runtimesByID[walletID] = rt
        onStateChange?()

        let tag = manual ? "手动触发转账" : "自动转账"
        eventLog.log("sweep", "\(dryRun ? "[dry-run] " : "")\(tag)开始 [\(rt.displayName)] → \(target)")

        var nextEthNonce: UInt64? = nil
        var reservedEthWei: U256 = .zero
        var initialEthBalanceWei: U256? = nil
        var reservedTrxSun: UInt64 = 0
        var initialTrxBalanceSun: UInt64? = nil
        var reservedTronEnergy: Int64 = 0
        var reservedTronBandwidth: Int64 = 0
        var initialTronEnergyAvailable: Int64? = nil
        var initialTronBandwidthAvailable: Int64? = nil
        var broadcastedTxids: [String] = []
        var attemptedRealBroadcast = false

        let autoBeforeBroadcast: @MainActor () throws -> Void = { [self] in
            _ = try self.validateAutoTransferStillAuthorized(
                walletID: walletID,
                snapshot: guardSnapshot,
                manual: manual
            )
            attemptedRealBroadcast = true
        }

        do {
            // Defense-in-depth: fail closed when extra-token discovery did not confirm holdings on
            // ETH/TRON native wallets with `includeExtraTokensOnAutoTransfer`, so Gas is never drained
            // while tokens may still reside on the address.
            if rt.config.includeExtraTokensOnAutoTransfer && (rt.config.chain == .eth || rt.config.chain == .tron) {
                guard rt.lastChecked != nil, rt.lastQueryError == nil, !rt.extraHoldingsDiscoveryFailed else {
                    throw engineError(L("mon.err.extra_token_unconfirmed"))
                }
            }
            // ONLY auto-transfer TokenCatalog-verified extra tokens (never arbitrary Blockscout airdrop contracts!),
            // deterministically sorted by descending fiat value.
            let extraTokensToSend: [TokenHolding] = {
                guard rt.config.includeExtraTokensOnAutoTransfer,
                      rt.config.chain == .eth || rt.config.chain == .tron else { return [] }
                let verified = rt.extraHoldings.filter { holding in
                    guard holding.id != "native", holding.isKnown, !holding.balanceRaw.isZero else { return false }
                    if rt.config.chain == .eth {
                        return TokenCatalog.lookupEth(contract: holding.contract) != nil
                    } else {
                        return TokenCatalog.lookupTron(contract: holding.contract) != nil
                    }
                }
                return Self.orderedForTransfer(verified, isNative: { _ in false }, value: { $0.valueCNY })
            }()

            // Phase 1 -> Phase 2 live threshold verification for BOTH `.all` and `.excess` auto-transfers
            // BEFORE on-chain fuel preflight and BEFORE sweeping extra tokens: prevents dropping to 0 ETH/TRX
            // from tripping fuel-preflight failure penalties and prevents sweeping tokens below threshold.
            let liveMinThreshold: U256? = !manual ? rt.thresholdRaw : nil
            let liveMinThresholdStrict = (rt.config.sweepMode == .excess)
            if let minThresh = liveMinThreshold, !minThresh.isZero, !extraTokensToSend.isEmpty {
                let livePrimaryRaw: U256
                if rt.config.chain == .eth, let ethAddr = rt.resolved.ethAddress {
                    livePrimaryRaw = try await ethApi.balance(address: ethAddr)
                } else if rt.config.chain == .tron {
                    livePrimaryRaw = U256(try await tronApi.trxBalance(address: rt.resolved.address))
                } else {
                    livePrimaryRaw = rt.balanceRaw
                }
                let below = liveMinThresholdStrict ? (livePrimaryRaw <= minThresh) : (livePrimaryRaw < minThresh)
                if below {
                    throw TxBelowThresholdError(message: L("tx.err.below_threshold", rt.displaySymbol, L("tx.tag.auto_transfer")))
                }
            }

            let includesTRC20 = (rt.config.chain == .trc20) || (rt.config.chain == .tron && !extraTokensToSend.isEmpty)
            let includesERC20 = (rt.config.chain == .erc20) || (rt.config.chain == .eth && !extraTokensToSend.isEmpty)
            try await preflightAutoTransferOnChain(rt: rt, includesTRC20: includesTRC20, includesERC20: includesERC20)

            // 1. Send catalog-verified extra tokens FIRST (so gas coin isn't drained first).
            for token in extraTokensToSend {
                let liveRT = try validateAutoTransferStillAuthorized(
                    walletID: walletID,
                    snapshot: guardSnapshot,
                    manual: manual
                )
                do {
                    if liveRT.config.chain == .eth {
                        let out = try await TxService.sendETH(
                            rt: liveRT, isToken: true, contractAddress: token.contract,
                            symbol: token.symbol, decimals: token.decimals, target: target,
                            amountMode: .all, excessReserveRaw: nil,
                            ethApi: ethApi, dryRun: dryRun, logTag: L("tx.tag.auto_transfer"), eventLog: eventLog,
                            nonceOverride: nextEthNonce,
                            reservedEthWei: reservedEthWei,
                            initialEthBalanceWei: initialEthBalanceWei,
                            beforeBroadcast: autoBeforeBroadcast
                        )
                        if initialEthBalanceWei == nil, let liveEth = out.liveEthBalanceWei {
                            initialEthBalanceWei = liveEth
                        }
                        if let usedNonce = out.ethUsedNonce {
                            nextEthNonce = usedNonce &+ 1
                        }
                        if let gasCost = out.ethMaxGasCostWei {
                            reservedEthWei = reservedEthWei.adding(gasCost)
                        }
                        broadcastedTxids.append(out.txid)
                        eventLog.log("sweep", "\(dryRun ? "[dry-run] " : "")\(tag)附属代币已广播 [\(liveRT.displayName)] \(out.sentAmountText) → \(out.recipient) (\(out.txid))")
                        if !dryRun {
                            let now = Date()
                            recordAddressCooldownAndPersist(addrLock, at: now)
                            invalidateTronOverviewCache(for: initialAddress)
                            if var cur = runtimesByID[walletID],
                               isSameTransferContext(
                                   cur,
                                   address: initialAddress,
                                   chain: guardSnapshot.initialChain,
                                   contractKey: guardSnapshot.initialContractKey,
                                   decimals: guardSnapshot.initialDecimals,
                                   providers: guardSnapshot.initialProviders,
                                   testnet: guardSnapshot.initialTestnet
                               ) {
                                cur.lastSweepTx = out.txid
                                cur.lastSweepAt = now
                                runtimesByID[walletID] = cur
                            }
                        }
                    } else if liveRT.config.chain == .tron {
                        let out = try await TxService.sendTRON(
                            rt: liveRT, isToken: true, contractAddress: token.contract,
                            symbol: token.symbol, decimals: token.decimals, target: target,
                            amountMode: .all, excessReserveRaw: nil,
                            settings: config.settings, tronApi: tronApi, dryRun: dryRun,
                            logTag: L("tx.tag.auto_transfer"), eventLog: eventLog,
                            reservedTrxSun: reservedTrxSun,
                            initialTrxBalanceSun: initialTrxBalanceSun,
                            reservedTronEnergy: reservedTronEnergy,
                            reservedTronBandwidth: reservedTronBandwidth,
                            initialTronEnergyAvailable: initialTronEnergyAvailable,
                            initialTronBandwidthAvailable: initialTronBandwidthAvailable,
                            beforeBroadcast: autoBeforeBroadcast
                        )
                        if initialTrxBalanceSun == nil, let liveTrx = out.liveTrxBalanceSun {
                            initialTrxBalanceSun = liveTrx
                        }
                        if initialTronEnergyAvailable == nil, let liveEnergy = out.liveTronEnergyAvailable {
                            initialTronEnergyAvailable = liveEnergy
                        }
                        if initialTronBandwidthAvailable == nil, let liveBw = out.liveTronBandwidthAvailable {
                            initialTronBandwidthAvailable = liveBw
                        }
                        if let burnSun = out.tronEstimatedBurnSun {
                            reservedTrxSun = TxService.safeAddUInt64(reservedTrxSun, burnSun) ?? UInt64.max
                        }
                        if let energyUsed = out.tronEstimatedEnergyUsed, energyUsed > 0 {
                            let (sum, ov) = reservedTronEnergy.addingReportingOverflow(energyUsed)
                            reservedTronEnergy = ov ? Int64.max : sum
                        }
                        if let bwUsed = out.tronEstimatedBandwidthUsed, bwUsed > 0 {
                            let (sum, ov) = reservedTronBandwidth.addingReportingOverflow(bwUsed)
                            reservedTronBandwidth = ov ? Int64.max : sum
                        }
                        broadcastedTxids.append(out.txid)
                        eventLog.log("sweep", "\(dryRun ? "[dry-run] " : "")\(tag)附属代币已广播 [\(liveRT.displayName)] \(out.sentAmountText) → \(out.recipient) (\(out.txid))")
                        if !dryRun {
                            let now = Date()
                            recordAddressCooldownAndPersist(addrLock, at: now)
                            invalidateTronOverviewCache(for: initialAddress)
                            if var cur = runtimesByID[walletID],
                               isSameTransferContext(
                                   cur,
                                   address: initialAddress,
                                   chain: guardSnapshot.initialChain,
                                   contractKey: guardSnapshot.initialContractKey,
                                   decimals: guardSnapshot.initialDecimals,
                                   providers: guardSnapshot.initialProviders,
                                   testnet: guardSnapshot.initialTestnet
                               ) {
                                cur.lastSweepTx = out.txid
                                cur.lastSweepAt = now
                                runtimesByID[walletID] = cur
                            }
                        }
                    }
                    if !dryRun {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                    }
                } catch let emptyErr as TxEmptyBalanceError {
                    // Indexed explorer lagged behind on-chain head: extra token is already empty -> skip cleanly.
                    eventLog.log("info", "[\(liveRT.displayName)] 附属代币 \(token.symbol) 链上实时余额为 0（索引延迟），已跳过：\(emptyErr.message)")
                    continue
                }
            }

            // 2. Re-validate live authorization, then send primary monitored asset.
            let liveRT = try validateAutoTransferStillAuthorized(
                walletID: walletID,
                snapshot: guardSnapshot,
                manual: manual
            )
            let primaryTxid: String
            switch liveRT.config.chain {
            case .btc:
                primaryTxid = try await sweepBTC(
                    liveRT, target: target, dryRun: dryRun, manual: manual,
                    minThresholdRaw: liveMinThreshold,
                    minThresholdStrict: liveMinThresholdStrict,
                    beforeBroadcast: autoBeforeBroadcast
                )
            case .eth, .erc20:
                primaryTxid = try await sweepETH(
                    liveRT, target: target, dryRun: dryRun,
                    nonceOverride: nextEthNonce, reservedEthWei: reservedEthWei,
                    initialEthBalanceWei: initialEthBalanceWei,
                    startProviders: guardSnapshot.initialProviders,
                    startTestnet: guardSnapshot.initialTestnet,
                    minThresholdRaw: liveMinThreshold,
                    minThresholdStrict: liveMinThresholdStrict,
                    beforeBroadcast: autoBeforeBroadcast
                )
            case .tron, .trc20:
                primaryTxid = try await sweepTRON(
                    liveRT, target: target, dryRun: dryRun,
                    reservedTrxSun: reservedTrxSun,
                    initialTrxBalanceSun: initialTrxBalanceSun,
                    reservedTronEnergy: reservedTronEnergy,
                    reservedTronBandwidth: reservedTronBandwidth,
                    initialTronEnergyAvailable: initialTronEnergyAvailable,
                    initialTronBandwidthAvailable: initialTronBandwidthAvailable,
                    startProviders: guardSnapshot.initialProviders,
                    startTestnet: guardSnapshot.initialTestnet,
                    minThresholdRaw: liveMinThreshold,
                    minThresholdStrict: liveMinThresholdStrict,
                    beforeBroadcast: autoBeforeBroadcast
                )
            }
            broadcastedTxids.append(primaryTxid)

            if !dryRun {
                invalidateTronOverviewCache(for: initialAddress)
                recordAddressCooldownAndPersist(addrLock)
                clearPendingApprovals(forAddressKey: addrLock)
            }
            guard var updated = runtimesByID[walletID] else {
                onStateChange?()
                return dryRun ? .succeededDryRun : .succeededReal
            }
            let sameContext = isSameTransferContext(
                updated,
                address: initialAddress,
                chain: guardSnapshot.initialChain,
                contractKey: guardSnapshot.initialContractKey,
                decimals: guardSnapshot.initialDecimals,
                providers: guardSnapshot.initialProviders,
                testnet: guardSnapshot.initialTestnet
            )
            if dryRun {
                // Dry-run MUST have zero persistent side effects (no cooldown, no disk write, no circuit-breaker change).
                if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                updated.pendingAutoTransferApproval = updated.pendingAutoTransferApproval && sameContext && canKeepPendingApproval(for: updated)
                runtimesByID[walletID] = updated
            } else {
                if sameContext {
                    updated.lastSweepTx = primaryTxid
                    updated.lastSweepAt = Date()
                    updated.consecutiveTriggers = 0
                    updated.consecutiveAutoFailures = 0
                    updated.pendingAutoTransferApproval = false
                    updated.status = (updated.config.enabled && updated.resolved.error == nil && updated.resolved.canSweep) ? .idle : restoredStatus(for: updated)
                } else if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                runtimesByID[walletID] = updated
                let liveTarget = updated.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
                let liveTargetKey = liveTarget.isEmpty ? "" : TokenCatalog.canonicalAddressKey(liveTarget, baseChain: updated.baseChain)
                if sameContext && updated.config.enabled && !updated.config.isVault
                    && liveTargetKey == guardSnapshot.expectedTargetKey,
                   let idx = config.wallets.firstIndex(where: { $0.id == walletID }),
                   config.wallets[idx].autoTransferPausedReason != nil {
                    config.wallets[idx].autoTransferPausedReason = nil
                    if AppConfig.lastKeychainError == nil && AppConfig.lastLoadError == nil,
                       let saved = try? config.save() {
                        config = saved
                    }
                    rebuildRuntimes()
                    onConfigChange?()
                }
            }
            let summaryTx = broadcastedTxids.count > 1 ? L("notify.auto_multi_tx", broadcastedTxids.count, primaryTxid) : primaryTxid
            eventLog.log("sweep", "\(dryRun ? "[dry-run] " : "")\(tag)成功 [\(updated.displayName)]: \(summaryTx)")
            if config.settings.notifyEnabled {
                Notifier.shared.notify(
                    title: dryRun ? L("notify.auto_dryrun.title") : L("notify.auto_success.title"),
                    body: L("notify.auto_success.body", updated.displayName, summaryTx)
                )
            }
            onStateChange?()
            return dryRun ? .succeededDryRun : .succeededReal
        } catch let belowErr as TxBelowThresholdError {
            // Primary asset dropped below threshold between Phase 1 and Phase 2: abort cleanly without circuit breaker.
            if !dryRun && attemptedRealBroadcast {
                invalidateTronOverviewCache(for: initialAddress)
                recordAddressCooldownAndPersist(addrLock)
                clearPendingApprovals(forAddressKey: addrLock)
            }
            eventLog.log("info", "\(tag)已跳过 [\(rt.displayName)]：\(belowErr.message)")
            if var updated = runtimesByID[walletID] {
                updated.consecutiveTriggers = 0
                updated.pendingAutoTransferApproval = false
                if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                runtimesByID[walletID] = updated
            }
            onStateChange?()
            return (!dryRun && attemptedRealBroadcast) ? .failedAfterAttempt : .skipped
        } catch is CancellationError {
            if !dryRun && attemptedRealBroadcast {
                invalidateTronOverviewCache(for: initialAddress)
                recordAddressCooldownAndPersist(addrLock)
                clearPendingApprovals(forAddressKey: addrLock)
            }
            eventLog.log("info", "\(tag)已取消 [\(rt.displayName)]")
            if var updated = runtimesByID[walletID] {
                if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                runtimesByID[walletID] = updated
            }
            onStateChange?()
            return (!dryRun && attemptedRealBroadcast) ? .failedAfterAttempt : .skipped
        } catch let abortErr as TransferAbortedByConfigChange {
            // Intentional user/external config change mid-flight: abort cleanly WITHOUT incrementing
            // `consecutiveAutoFailures` or tripping the permanent circuit breaker.
            if !dryRun && attemptedRealBroadcast {
                invalidateTronOverviewCache(for: initialAddress)
                recordAddressCooldownAndPersist(addrLock)
                clearPendingApprovals(forAddressKey: addrLock)
            }
            eventLog.log("info", "\(tag)已中止 [\(rt.displayName)]：\(abortErr.message)")
            if var updated = runtimesByID[walletID] {
                let sameContext = isSameTransferContext(
                    updated,
                    address: initialAddress,
                    chain: guardSnapshot.initialChain,
                    contractKey: guardSnapshot.initialContractKey,
                    decimals: guardSnapshot.initialDecimals,
                    providers: guardSnapshot.initialProviders,
                    testnet: guardSnapshot.initialTestnet
                )
                if !dryRun && attemptedRealBroadcast && sameContext {
                    updated.lastSweepAt = Date()
                    if let lastOk = broadcastedTxids.last {
                        updated.lastSweepTx = lastOk
                    }
                }
                if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                if dryRun {
                    updated.pendingAutoTransferApproval = updated.pendingAutoTransferApproval && sameContext && canKeepPendingApproval(for: updated)
                }
                runtimesByID[walletID] = updated
            }
            onStateChange?()
            return (!dryRun && attemptedRealBroadcast) ? .failedAfterAttempt : .skipped
        } catch {
            if !dryRun && attemptedRealBroadcast {
                invalidateTronOverviewCache(for: initialAddress)
                recordAddressCooldownAndPersist(addrLock)
                clearPendingApprovals(forAddressKey: addrLock)
            }
            guard var updated = runtimesByID[walletID] else {
                onStateChange?()
                return (!dryRun && attemptedRealBroadcast) ? .failedAfterAttempt : (dryRun ? .skipped : .failedPreAttempt)
            }
            let sameContext = isSameTransferContext(
                updated,
                address: initialAddress,
                chain: guardSnapshot.initialChain,
                contractKey: guardSnapshot.initialContractKey,
                decimals: guardSnapshot.initialDecimals,
                providers: guardSnapshot.initialProviders,
                testnet: guardSnapshot.initialTestnet
            )
            if dryRun {
                eventLog.log("error", "[dry-run] \(tag)失败 [\(rt.displayName)]: \(error.localizedDescription)")
                // Dry-run failure must NOT trip the real circuit breaker, write config.json, or set cooldown.
                if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                updated.pendingAutoTransferApproval = updated.pendingAutoTransferApproval && sameContext && canKeepPendingApproval(for: updated)
                runtimesByID[walletID] = updated
                onStateChange?()
                return .skipped
            }
            let stillAuthorized = (try? validateAutoTransferStillAuthorized(
                walletID: walletID,
                snapshot: guardSnapshot,
                manual: manual
            )) != nil
            if !stillAuthorized {
                // Config, wallet identity, target, network, or policy changed while the failing RPC
                // was in flight: do NOT increment failure counts, clobber status, or trip circuit breaker.
                eventLog.log("info", "\(tag)期间配置已变更，忽略过时异常 [\(rt.displayName)]：\(error.localizedDescription)")
                if attemptedRealBroadcast && sameContext {
                    updated.lastSweepAt = Date()
                    if let lastOk = broadcastedTxids.last {
                        updated.lastSweepTx = lastOk
                    }
                }
                if updated.status == .sweeping {
                    updated.status = restoredStatus(for: updated)
                }
                runtimesByID[walletID] = updated
                onStateChange?()
                return attemptedRealBroadcast ? .failedAfterAttempt : .skipped
            }
            eventLog.log("error", "\(tag)失败 [\(rt.displayName)]: \(error.localizedDescription)")
            // Record cooldown on real broadcast attempt/failure so timeouts/indexer lag NEVER cause rapid double-broadcasts.
            if attemptedRealBroadcast {
                updated.lastSweepAt = Date()
                if let lastOk = broadcastedTxids.last {
                    updated.lastSweepTx = lastOk
                }
            }
            updated.status = .error
            updated.lastError = L("mon.err.auto_failed_prefix", error.localizedDescription)
            if !manual {
                updated.consecutiveAutoFailures += 1
            }
            runtimesByID[walletID] = updated

            // Circuit breaker: pause per-wallet auto-transfer after repeated consecutive failures.
            let maxFailures = max(1, config.settings.maxConsecutiveAutoTransferFailures)
            if !manual && updated.consecutiveAutoFailures >= maxFailures {
                let pauseMsg = L("mon.auto_paused_reason", updated.consecutiveAutoFailures, error.localizedDescription)
                if let idx = config.wallets.firstIndex(where: { $0.id == walletID }) {
                    config.wallets[idx].sweepEnabled = false
                    config.wallets[idx].autoTransferPausedReason = pauseMsg
                    if AppConfig.lastKeychainError == nil && AppConfig.lastLoadError == nil,
                       let saved = try? config.save() {
                        config = saved
                    }
                    rebuildRuntimes()
                    onConfigChange?()
                }
                eventLog.log("warn", "自动转账已熔断暂停 [\(rt.displayName)]：\(pauseMsg)")
                if config.settings.notifyEnabled {
                    Notifier.shared.notify(
                        title: L("notify.auto_paused.title"),
                        body: "\(rt.displayName) \(pauseMsg)"
                    )
                }
            } else if config.settings.notifyEnabled {
                Notifier.shared.notify(
                    title: L("notify.auto_failed.title"),
                    body: "\(rt.displayName): \(error.localizedDescription)"
                )
            }
            onStateChange?()
            return attemptedRealBroadcast ? .failedAfterAttempt : .failedPreAttempt
        }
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

    private func sweepBTC(
        _ rt: WalletRuntime,
        target: String,
        dryRun: Bool,
        manual: Bool,
        minThresholdRaw: U256? = nil,
        minThresholdStrict: Bool = false,
        beforeBroadcast: (@MainActor () throws -> Void)? = nil
    ) async throws -> String {
        let isExcess = (rt.config.sweepMode == .excess)
        let reserve = isExcess ? (try requiredThresholdRaw(rt.config.threshold, decimals: 8)) : .zero
        return try await TxService.sendBTC(
            rt: rt, target: target, symbol: rt.resolved.symbol,
            plan: TxService.BTCPlan(mode: .all, reserveThresholdSats: reserve, isExcessSweep: isExcess),
            settings: config.settings, btcApi: btcApi, dryRun: dryRun,
            logTag: L("tx.tag.auto_transfer"), eventLog: eventLog,
            maxFeeRateSatPerVByte: manual ? nil : max(TxService.maxAutoBTCFeeRateSatPerVByte, config.settings.feeRateSatPerVByte),
            minThresholdRaw: minThresholdRaw,
            minThresholdStrict: minThresholdStrict,
            beforeBroadcast: beforeBroadcast
        ).txid
    }

    private func sweepETH(
        _ rt: WalletRuntime,
        target: String,
        dryRun: Bool,
        nonceOverride: UInt64? = nil,
        reservedEthWei: U256 = .zero,
        initialEthBalanceWei: U256? = nil,
        startProviders: ProviderConfig? = nil,
        startTestnet: Bool? = nil,
        minThresholdRaw: U256? = nil,
        minThresholdStrict: Bool = false,
        beforeBroadcast: (@MainActor () throws -> Void)? = nil
    ) async throws -> String {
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
        let outcome = try await TxService.sendETH(
            rt: rt, isToken: isToken, contractAddress: contract,
            symbol: rt.displaySymbol, decimals: decimals, target: target,
            amountMode: .all, excessReserveRaw: reserve,
            ethApi: ethApi, dryRun: dryRun, logTag: L("tx.tag.auto_transfer"), eventLog: eventLog,
            nonceOverride: nonceOverride,
            reservedEthWei: reservedEthWei,
            initialEthBalanceWei: initialEthBalanceWei,
            minThresholdRaw: minThresholdRaw,
            minThresholdStrict: minThresholdStrict,
            beforeBroadcast: beforeBroadcast
        )
        if let liveRaw = outcome.liveBalanceRaw,
           var latest = runtimesByID[walletID],
           isSameTransferContext(
               latest,
               address: rt.resolved.address,
               chain: rt.config.chain,
               contractKey: rt.primaryContractKey,
               decimals: decimals,
               providers: startProviders ?? config.providers,
               testnet: startTestnet ?? config.settings.testnet
           ) {
            latest.balanceRaw = liveRaw
            latest.balanceDisplay = liveRaw.toDouble(decimals: decimals)
            runtimesByID[walletID] = latest
        }
        return outcome.txid
    }

    private func sweepTRON(
        _ rt: WalletRuntime,
        target: String,
        dryRun: Bool,
        reservedTrxSun: UInt64 = 0,
        initialTrxBalanceSun: UInt64? = nil,
        reservedTronEnergy: Int64 = 0,
        reservedTronBandwidth: Int64 = 0,
        initialTronEnergyAvailable: Int64? = nil,
        initialTronBandwidthAvailable: Int64? = nil,
        startProviders: ProviderConfig? = nil,
        startTestnet: Bool? = nil,
        minThresholdRaw: U256? = nil,
        minThresholdStrict: Bool = false,
        beforeBroadcast: (@MainActor () throws -> Void)? = nil
    ) async throws -> String {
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
        let outcome = try await TxService.sendTRON(
            rt: rt, isToken: isToken, contractAddress: contract,
            symbol: rt.resolved.symbol, decimals: decimals, target: target,
            amountMode: .all, excessReserveRaw: reserve,
            settings: config.settings, tronApi: tronApi, dryRun: dryRun,
            logTag: L("tx.tag.auto_transfer"), eventLog: eventLog,
            reservedTrxSun: reservedTrxSun,
            initialTrxBalanceSun: initialTrxBalanceSun,
            reservedTronEnergy: reservedTronEnergy,
            reservedTronBandwidth: reservedTronBandwidth,
            initialTronEnergyAvailable: initialTronEnergyAvailable,
            initialTronBandwidthAvailable: initialTronBandwidthAvailable,
            minThresholdRaw: minThresholdRaw,
            minThresholdStrict: minThresholdStrict,
            beforeBroadcast: beforeBroadcast
        )
        if let liveRaw = outcome.liveBalanceRaw,
           var latest = runtimesByID[walletID],
           isSameTransferContext(
               latest,
               address: rt.resolved.address,
               chain: rt.config.chain,
               contractKey: rt.primaryContractKey,
               decimals: decimals,
               providers: startProviders ?? config.providers,
               testnet: startTestnet ?? config.settings.testnet
           ) {
            latest.balanceRaw = liveRaw
            latest.balanceDisplay = liveRaw.toDouble(decimals: decimals)
            runtimesByID[walletID] = latest
        }
        return outcome.txid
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
                    Notifier.shared.notify(
                        title: L("notify.total_value.title"),
                        body: L("notify.total_value.body", sym, String(format: "%.2f", total), sym, String(format: "%.2f", trigger))
                    )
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
        let startProviders = config.providers
        let startTestnet = config.settings.testnet
        let chain = rt.config.chain
        let address = rt.resolved.address
        let ethAddress = rt.resolved.ethAddress
        let requestToken = UUID()
        historyTokenByWalletID[walletID] = requestToken
        rt.historyLoading = true
        runtimesByID[walletID] = rt
        onStateChange?()
        defer {
            if historyTokenByWalletID[walletID] == requestToken {
                historyTokenByWalletID.removeValue(forKey: walletID)
                if var latest = runtimesByID[walletID], latest.historyLoading {
                    latest.historyLoading = false
                    runtimesByID[walletID] = latest
                }
                onStateChange?()
            }
        }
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
                guard let addr = ethAddress else { throw engineError(L("mon.err.missing_address")) }
                let resolvedChainId = try await ethApi.chainId()
                if config.providers.ethRpc == startProviders.ethRpc && config.providers.ethChainId == startProviders.ethChainId {
                    detectedEvmChainId = resolvedChainId
                }
                fetched = try await explorerApi.ethHistory(address20: addr, chainId: resolvedChainId)
            case .tron, .trc20:
                fetched = try await tronApi.txHistory(address: address)
            }
            guard var latest = runtimesByID[walletID] else { return }
            let contextUnchanged = (startRevision == configRevision) || (
                latest.config.chain == chain
                && latest.resolved.address == address
                && config.settings.testnet == startTestnet
                && config.providers == startProviders
            )
            guard contextUnchanged else { return }
            latest.history = fetched
            latest.historyLoaded = true
            latest.historyLoading = false
            runtimesByID[walletID] = latest
        } catch is CancellationError {
            return
        } catch {
            guard let latest = runtimesByID[walletID] else { return }
            let contextUnchanged = (startRevision == configRevision) || (
                latest.config.chain == chain
                && latest.resolved.address == address
                && config.settings.testnet == startTestnet
                && config.providers == startProviders
            )
            guard contextUnchanged else { return }
            eventLog.log("error", "历史查询失败 [\(latest.displayName)]: \(error.localizedDescription)")
        }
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
            throw engineError(L("mon.err.invalid_threshold", display))
        }
        return raw
    }
}