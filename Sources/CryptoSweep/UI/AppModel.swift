import Foundation
import SwiftUI
import AppKit
import ServiceManagement

extension WalletRuntime: Identifiable {
    var id: String { configID }
}

/// Main-actor view model bridging the monitor engine and the SwiftUI UI.
@MainActor
final class AppModel: ObservableObject {
    @Published var config: AppConfig
    @Published var runtimes: [WalletRuntime] = []
    @Published var events: [EventLog.Event] = []
    @Published var isRefreshing = false
    @Published var refreshNotice: String?
    @Published var lastUpdated: Date?
    @Published var totalCNY: Double = 0
    @Published var configLoadError: String?
    @Published var lastSaveError: String?
    @Published var isExportPanelOpen = false
    @Published var recentLookupAddresses: [String] = []

    // Vault encryption & iCloud Drive sync state
    @Published var isLocked = false
    @Published var lockedEnvelope: EncryptedConfigEnvelope?
    @Published var storageConfig: StorageConfig
    @Published var cloudSyncStatusText: String?
    @Published var cloudSyncError: String?
    @Published var isSyncingCloud = false
    @Published var pendingCloudConflict: CloudSyncService.ConflictInfo?
    @Published var localAutoSweepGuardActive = false
    @Published var isAuthenticatingBiometrics = false
    @Published var isUnlockingVault = false
    @Published var cloudPullEpoch: UInt64 = 0
    @Published private(set) var biometryDisplayName = "系统密码"
    @Published private(set) var biometrySystemImage = "key.fill"

    /// Pure metadata check — NEVER reads secret key bytes from Keychain on render/keystroke while locked.
    /// Requires a valid parsed `lockedEnvelope` so corrupt/future-v2 envelopes never offer Touch ID.
    var canUnlockWithBiometrics: Bool {
        guard storageConfig.rememberUnlockInKeychain,
              !storageConfig.rememberedSalt.isEmpty,
              storageConfig.rememberedIterations > 0,
              let env = lockedEnvelope else {
            return false
        }
        return storageConfig.rememberedSalt == env.salt
            && storageConfig.rememberedIterations == env.iterations
    }

    var effectiveAutoSweepActive: Bool {
        config.settings.autoSweepMaster && !localAutoSweepGuardActive
    }

    var isTransferBusy: Bool { engine.isAnyTransferRunning }
    var isVaultMutationBusy: Bool { isVaultMutationInProgress }
    var effectiveEvmChainId: Int? { engine.effectiveEvmChainId }

    var fiatCurrency: FiatCurrency { config.settings.fiatCurrency }
    var hasAnyError: Bool { runtimes.contains { $0.config.enabled && $0.status == .error } }
    var hasAnyReady: Bool { runtimes.contains { $0.config.enabled && ($0.status == .ready || $0.pendingAutoTransferApproval) } }
    var hasAnyPendingApproval: Bool { runtimes.contains { $0.config.enabled && $0.pendingAutoTransferApproval } }

    var readyAutoTransferRuntimes: [WalletRuntime] {
        runtimes.filter { rt in
            rt.config.enabled && rt.config.sweepEnabled && autoTransferReadiness(for: rt).isReady
        }
    }

    var firstConfigurableSpendableWallet: WalletRuntime? {
        // Prefer an enabled wallet with sweepEnabled that isn't ready yet, then any enabled non-vault spendable wallet.
        if let pending = runtimes.first(where: { $0.config.enabled && !$0.config.isVault && $0.resolved.canSweep && $0.config.sweepEnabled && !autoTransferReadiness(for: $0).isReady }) {
            return pending
        }
        return runtimes.first(where: { $0.config.enabled && !$0.config.isVault && $0.resolved.canSweep })
    }

    let engine: MonitorEngine
    let eventLog: EventLog

    /// Called synchronously on `@MainActor` after every state sync (used to refresh the menu bar title).
    var onSync: (@MainActor () -> Void)?

    private enum CloudSyncRequest: Int {
        case push = 1
        case pullOrPush = 2
        case forceOverwritePush = 3
    }

    private var configWatcher: DispatchSourceFileSystemObject?
    private var watcherDebounce: DispatchWorkItem?
    private var watcherRearmRetry: DispatchWorkItem?
    private var needsWatcherRearm = false
    private var cloudWatcher: DispatchSourceFileSystemObject?
    private var cloudWatcherDebounce: DispatchWorkItem?
    private var cloudWatcherRearmRetry: DispatchWorkItem?
    private var needsCloudWatcherRearm = false
    private var cloudSyncTask: Task<Void, Never>?
    private var cloudSyncTaskGeneration: UInt64 = 0
    private var pendingCloudRequest: CloudSyncRequest?
    private var pendingForceExpectedRemoteHash: String?
    private var cloudSyncGeneration: UInt64 = 0
    private var vaultLifecycleEpoch: UInt64 = 0
    @Published private var isVaultMutationInProgress = false
    private var pendingExternalConfigReload = false
    private var pendingCloudSyncAfterMutation = false
    private var pendingRelockReason: String?
    private var pendingRelockSpeculativePlaintext = false
    private var lockedSpeculativelyFromPlaintext = false
    private var isLockingVault = false
    private var pendingCloudResyncAfterTransfer = false
    private var idleAutoLockTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var refreshGeneration: UInt64 = 0
    private var lastUserActivityAt = Date()
    private var lastManualRefreshAt: Date?
    private var noticeResetTask: Task<Void, Never>?
    private weak var activeExportPanel: NSSavePanel?
    private let configWatcherEnabled: Bool
    private var watchedConfigURL: URL?

    init(enableConfigWatcher: Bool = true, createConfigIfMissing: Bool = true) {
        self.configWatcherEnabled = enableConfigWatcher
        // Load/migrate config.json (+ legacy storage.json & events.log) BEFORE loading StorageConfig
        // so migrated legacy storage metadata (autoLockMinutes, localAutoSweepGuardActive, iCloud, Touch ID) is preserved!
        let config = AppConfig.loadOrCreate(createIfMissing: createConfigIfMissing)
        let storageOutcome = StorageConfig.loadStrict()
        var loadedStorage: StorageConfig = {
            switch storageOutcome {
            case .loaded(let s): return s
            case .notFound: return StorageConfig()
            case .failed(let storageErr):
                var fallback = StorageConfig()
                // Fail safe on unreadable storage.json for an encrypted vault so dual-Mac guard is never silently bypassed.
                if AppConfig.isLocked || ConfigVaultSession.shared.isUnlocked {
                    fallback.localAutoSweepGuardActive = true
                    if !AppConfig.isLocked && ConfigVaultSession.shared.isUnlocked {
                        // Already unlocked at init (e.g. headless `--tick` / `--sweep`): surface corrupt storage.json
                        // explicitly so headless runs fail closed just like plaintext mode instead of silently exiting 0.
                        let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已中止操作以防破坏安全配置。"
                        AppConfig.lastStorageError = sMsg
                        if AppConfig.lastLoadError == nil {
                            AppConfig.lastLoadError = sMsg
                        }
                    }
                }
                return fallback
            }
        }()
        if AppConfig.isLocked || ConfigVaultSession.shared.isUnlocked {
            loadedStorage.encryptionEnabled = true
        } else if loadedStorage.encryptionEnabled {
            // Never allow split-brain `storageConfig.encryptionEnabled == true && !isLocked && !sessionUnlocked`.
            loadedStorage.encryptionEnabled = false
            loadedStorage.iCloudSyncEnabled = false
            loadedStorage.rememberUnlockInKeychain = false
            loadedStorage.rememberedSalt = ""
            loadedStorage.rememberedIterations = 0
            loadedStorage.autoLockMinutes = 0
            loadedStorage.localAutoSweepGuardActive = false
            if AppConfig.lastLoadError == nil && AppConfig.lastStorageError == nil {
                if createConfigIfMissing {
                    _ = ConfigCrypto.clearRememberedUnlockKey()
                    do {
                        try loadedStorage.save()
                    } catch {
                        let sMsg = "未能将 storage.json 同步为明文模式（\(error.localizedDescription)），已暂停保存以防状态不一致。"
                        AppConfig.lastStorageError = sMsg
                        AppConfig.lastLoadError = sMsg
                    }
                } else if AppConfig.pathExistsOrInaccessible(AppConfig.effectiveReadURL().path) {
                    // Read-only headless mode (--tick/--sweep) must NOT mutate Keychain or silently run
                    // against a mismatched storage.json (encryptionEnabled=true alongside plaintext config.json).
                    let sMsg = "检测到 storage.json 标记为加密模式，但配置文件为明文。请在图形界面中点击「从磁盘重载」同步存储状态。"
                    AppConfig.lastStorageError = sMsg
                    AppConfig.lastLoadError = sMsg
                }
            }
        }
        self.storageConfig = loadedStorage
        self.isLocked = AppConfig.isLocked
        self.lockedEnvelope = AppConfig.lockedEnvelopeInfo
        self.localAutoSweepGuardActive = loadedStorage.localAutoSweepGuardActive
        let bio = ConfigCrypto.queryBiometryPresentation()
        self.biometryDisplayName = bio.displayName
        self.biometrySystemImage = bio.systemImage
        self.config = config
        self.configLoadError = AppConfig.lastLoadError
        self.eventLog = EventLog()
        if let err = AppConfig.lastLoadError {
            self.eventLog.log("error", err)
        }
        self.engine = MonitorEngine(
            config: config,
            eventLog: eventLog,
            suppressAutoSweepLocally: loadedStorage.localAutoSweepGuardActive
        )
        engine.onStateChange = { [weak self] in
            self?.syncFromEngine()
        }
        engine.onConfigChange = { [weak self] in
            guard let self else { return }
            self.config = self.engine.config
            self.rearmConfigWatcherIfEffectivePathChanged()
            self.syncFromEngine()
            self.scheduleCloudPushIfEnabled()
        }
        syncFromEngine()
        if enableConfigWatcher {
            startConfigWatcher()
        }
    }

    func syncFromEngine() {
        runtimes = engine.runtimes
        totalCNY = engine.totalCNY
        events = eventLog.snapshot()
        lastUpdated = Date()
        onSync?()
        guard !isLockingVault else { return }
        if let reason = pendingRelockReason, !isTransferBusy {
            let speculative = pendingRelockSpeculativePlaintext
            pendingRelockReason = nil
            pendingRelockSpeculativePlaintext = false
            pendingCloudResyncAfterTransfer = false
            lockVault(reason: reason, speculativePlaintext: speculative)
        } else if !isLocked && AppConfig.isLocked && pendingRelockReason == nil {
            // Reconcile immediately (even if isTransferBusy) so open export panels are dismissed
            // and pendingRelockReason is armed while an in-flight transfer finishes.
            reconcileExternalVaultLock(reason: "检测到加密配置已在外部变更并锁定，请重新解锁")
        } else {
            if pendingExternalConfigReload, !isTransferBusy, !isVaultMutationInProgress {
                pendingExternalConfigReload = false
                reloadConfigIfChanged()
            }
            if pendingCloudResyncAfterTransfer, !isTransferBusy, !isLocked, !isVaultMutationInProgress {
                pendingCloudResyncAfterTransfer = false
                enqueueCloudSync(.pullOrPush)
            }
        }
    }

    private func finishVaultMutationAndDrainPending() {
        isVaultMutationInProgress = false
        if pendingExternalConfigReload && !isTransferBusy {
            pendingExternalConfigReload = false
            reloadConfigIfChanged()
        }
        let needCloudSync = pendingCloudSyncAfterMutation
        pendingCloudSyncAfterMutation = false
        if needCloudSync && !isLocked && storageConfig.iCloudSyncEnabled && storageConfig.encryptionEnabled {
            enqueueCloudSync(.pullOrPush)
        }
    }

    func start() {
        guard !isLocked else {
            onSync?()
            return
        }
        engine.start()
        applyLaunchAtLogin(config.settings.launchAtLogin)
        restartIdleAutoLockTimer()
        if storageConfig.iCloudSyncEnabled && storageConfig.encryptionEnabled {
            startCloudWatcher()
            enqueueCloudSync(.pullOrPush)
        }
    }

    /// Dismisses any active `NSSavePanel` / `NSOpenPanel` so plaintext backups/logs or storage
    /// directory changes cannot complete after locking or while a relock is pending.
    private func dismissActiveExportPanel() {
        if let panel = activeExportPanel {
            if let parent = panel.sheetParent {
                parent.endSheet(panel, returnCode: .cancel)
            } else {
                panel.cancel(nil)
            }
        }
    }

    /// Arms a deferred relock while a transfer is in progress and immediately cancels any open export panel.
    private func armPendingRelock(_ reason: String, overwrite: Bool = false, speculativePlaintext: Bool = false) {
        if overwrite || pendingRelockReason == nil {
            pendingRelockReason = reason
            pendingRelockSpeculativePlaintext = speculativePlaintext
        }
        dismissActiveExportPanel()
    }

    /// Checks whether the configured idle auto-lock timeout has already elapsed (including across
    /// macOS sleep/wake). Returns `true` if the vault was locked now or is already locked.
    @discardableResult
    func enforceIdleAutoLockIfExpired(reason: String? = nil) -> Bool {
        if isLocked { return true }
        let url = AppConfig.configURL
        if let prevStorageErr = AppConfig.lastStorageError,
           ConfigVaultSession.shared.isUnlocked(for: url),
           case .loaded(let diskStorage) = StorageConfig.loadStrict(for: url) {
            adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr, lockReason: reason)
            if isLocked || pendingRelockReason != nil {
                return true
            }
        }
        guard storageConfig.encryptionEnabled,
              storageConfig.autoLockMinutes > 0 else {
            return false
        }
        let idle = Date().timeIntervalSince(lastUserActivityAt)
        if idle >= Double(storageConfig.autoLockMinutes) * 60.0 {
            let lockReason = reason ?? "空闲超过 \(storageConfig.autoLockMinutes) 分钟自动锁定"
            if isTransferBusy {
                armPendingRelock(lockReason)
                return true
            }
            lockVault(reason: lockReason)
            return true
        }
        return false
    }

    func handleSystemWillSleep() {
        let url = AppConfig.configURL
        if !isLocked,
           let prevStorageErr = AppConfig.lastStorageError,
           ConfigVaultSession.shared.isUnlocked(for: url),
           case .loaded(let diskStorage) = StorageConfig.loadStrict(for: url) {
            adoptRecoveredStorage(
                diskStorage,
                at: url,
                prevStorageErr: prevStorageErr,
                lockReason: "系统休眠自动锁定",
                startWatchers: diskStorage.autoLockMinutes == 0
            )
        }
        var sleepAutoLockEnabled = storageConfig.encryptionEnabled && storageConfig.autoLockMinutes > 0
        if !sleepAutoLockEnabled && isLocked && storageConfig.encryptionEnabled {
            if case .loaded(let diskStorage) = StorageConfig.loadStrict(for: url),
               diskStorage.autoLockMinutes > 0 {
                sleepAutoLockEnabled = true
            }
        }
        // Advance lifecycle epoch unconditionally when sleep auto-lock is enabled (even if ALREADY locked)
        // so an in-flight Touch ID / PBKDF2 unlock or iCloud restore started before sleep can NEVER
        // complete and activate the vault key across/after macOS sleep!
        if sleepAutoLockEnabled {
            vaultLifecycleEpoch &+= 1
        }
        guard storageConfig.encryptionEnabled,
              !isLocked,
              storageConfig.autoLockMinutes > 0 else { return }
        if isTransferBusy {
            armPendingRelock("系统休眠自动锁定", overwrite: true)
            return
        }
        lockVault(reason: "系统休眠自动锁定")
    }

    func handleSystemDidWake() {
        if enforceIdleAutoLockIfExpired(reason: "休眠唤醒超时自动锁定") {
            return
        }
        if !isLocked && pendingRelockReason == nil {
            engine.refreshAfterWake()
        }
    }

    func recordUserActivity() {
        if enforceIdleAutoLockIfExpired() { return }
        guard pendingRelockReason == nil else { return }
        lastUserActivityAt = Date()
    }

    func refresh() {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        guard !isRefreshing else { return }
        if let last = lastManualRefreshAt {
            let elapsed = Date().timeIntervalSince(last)
            let cooldown = Settings.manualRefreshCooldownSeconds
            if elapsed < cooldown {
                let wait = Int(ceil(cooldown - elapsed))
                let msg = "刷新过快，请在 \(wait) 秒后再试（避免触发限流）"
                showRefreshNotice(msg)
                eventLog.log("info", msg)
                events = eventLog.snapshot()
                return
            }
        }
        refreshNotice = nil
        lastManualRefreshAt = Date()
        isRefreshing = true
        refreshGeneration &+= 1
        let gen = refreshGeneration
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            await self?.engine.refreshNow()
            guard let self, self.refreshGeneration == gen else { return }
            self.isRefreshing = false
            self.refreshTask = nil
        }
    }

    func showRefreshNotice(_ message: String) {
        noticeResetTask?.cancel()
        refreshNotice = message
        noticeResetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self?.refreshNotice = nil
            }
        }
    }

    // MARK: - Wallet reordering & Address Book

    /// Persists a new wallet order atomically only on drop commit (never mutates config during hover).
    @discardableResult
    func applyWalletOrder(_ orderedIDs: [String]) -> Bool {
        var newConfig = config
        let byID = Dictionary(newConfig.wallets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var reordered: [WalletConfig] = []
        var seen: Set<String> = []
        for id in orderedIDs where !seen.contains(id) {
            if let w = byID[id] {
                reordered.append(w)
                seen.insert(id)
            }
        }
        for w in newConfig.wallets where !seen.contains(w.id) {
            reordered.append(w)
        }
        guard reordered.map(\.id) != newConfig.wallets.map(\.id) else { return true }
        newConfig.wallets = reordered
        return writeConfig(newConfig)
    }

    func moveWallet(fromID: String, toID: String) {
        var newConfig = config
        newConfig.moveWallet(fromID: fromID, toID: toID)
        writeConfig(newConfig)
    }

    func saveContact(_ entry: AddressBookEntry) {
        var newConfig = config
        newConfig.upsertContact(entry)
        if writeConfig(newConfig) {
            eventLog.log("info", "保存常用地址「\(entry.label.isEmpty ? Format.shortAddress(entry.address) : entry.label)」")
        }
    }

    func deleteContact(id: String) {
        var newConfig = config
        newConfig.removeContact(id: id)
        writeConfig(newConfig)
    }

    // MARK: - Logs

    func clearEvents() {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        eventLog.clear()
        events = eventLog.snapshot()
    }

    /// Presents an `NSSavePanel` / `NSOpenPanel` attached to the topmost LEAF visible sheet
    /// (never queuing behind an already-attached child sheet) and prevents overlapping panels.
    private func presentSavePanel(
        _ panel: NSSavePanel,
        completion: @escaping @MainActor (NSApplication.ModalResponse, URL?) -> Void
    ) {
        if isExportPanelOpen {
            NSApp.activate(ignoringOtherApps: true)
            activeExportPanel?.makeKeyAndOrderFront(nil)
            return
        }
        isExportPanelOpen = true
        activeExportPanel = panel
        let handleResponse: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            let selectedURL = panel.url
            Task { @MainActor in
                guard let self else { return }
                self.isExportPanelOpen = false
                self.activeExportPanel = nil
                completion(response, selectedURL)
            }
        }
        // Walk attachedSheet chain from any visible popover/sheet window using NSApp.windows
        // (NSApp.orderedWindows omits NSPanel subclasses).
        let visibleSheets = NSApp.windows.filter {
            $0.isVisible && ($0.isSheet || $0.sheetParent != nil) && !($0 is NSSavePanel)
        }
        var hostSheet = visibleSheets.first(where: { $0.attachedSheet == nil }) ?? visibleSheets.first
        while let next = hostSheet?.attachedSheet, next.isVisible, !(next is NSSavePanel) {
            hostSheet = next
        }
        if let hostSheet {
            NSApp.activate(ignoringOtherApps: true)
            panel.beginSheetModal(for: hostSheet, completionHandler: handleResponse)
        } else {
            panel.level = .statusBar
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: handleResponse)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    /// Pure directory picker that NEVER mutates `storage.json` (used by `RestoreFromICloudSheet`
    /// so picking a directory and clicking Cancel or picking while locked has zero side effects).
    func chooseDirectoryPanel(completion: @escaping @MainActor (URL?) -> Void) {
        let panel = NSOpenPanel()
        panel.title = "选择 iCloud Drive 同步目录"
        panel.prompt = "选择目录"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if CloudSyncService.isDefaultICloudDriveAvailable {
            panel.directoryURL = CloudSyncService.defaultICloudDriveRoot
        }
        presentSavePanel(panel) { response, url in
            completion(response == .OK ? url : nil)
        }
    }

    /// Re-activates this `.accessory` app and makes the popover window key after a system
    /// authentication dialog (Touch ID) dismisses, preventing master passwords from typing into a background app.
    func reactivatePopoverForPasswordInput() {
        NSApp.activate(ignoringOtherApps: true)
        if let popWin = NSApp.windows.first(where: {
            $0.isVisible && $0.canBecomeKey && !($0 is NSSavePanel) && $0.sheetParent == nil
                && String(describing: type(of: $0)).contains("Popover")
        }) {
            popWin.makeKeyAndOrderFront(nil)
        } else if let visWin = NSApp.windows.first(where: {
            $0.isVisible && $0.canBecomeKey && !($0 is NSSavePanel) && $0.sheetParent == nil
        }) {
            visWin.makeKeyAndOrderFront(nil)
        }
    }

    func exportEvents() {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        let text = eventLog.exportText()
        let panel = NSSavePanel()
        panel.title = "导出事件日志"
        panel.nameFieldStringValue = "cryptosweep-events.log"
        panel.canCreateDirectories = true
        presentSavePanel(panel) { [weak self] response, url in
            guard let self,
                  !self.enforceIdleAutoLockIfExpired(),
                  !self.isLocked,
                  self.pendingRelockReason == nil,
                  response == .OK,
                  let url else { return }
            do {
                try SecureFile.writeAtomic(Data(text.utf8), to: url)
                self.eventLog.log("info", "已导出事件日志: \(url.path)")
                self.events = self.eventLog.snapshot()
                self.showRefreshNotice("已导出事件日志")
            } catch {
                self.eventLog.log("error", "导出事件日志失败: \(error.localizedDescription)")
                self.events = self.eventLog.snapshot()
                self.showRefreshNotice("导出失败: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Wallet CRUD

    @discardableResult
    func saveWallet(_ wallet: WalletConfig) -> Bool {
        var newConfig = config
        newConfig.upsert(wallet)
        if writeConfig(newConfig) {
            eventLog.log("info", "保存钱包「\(wallet.name.isEmpty ? wallet.id : wallet.name)」")
            return true
        }
        return false
    }

    func walletsTargeting(walletID: String) -> [WalletConfig] {
        config.walletsTargeting(walletID: walletID, testnet: config.settings.testnet)
    }

    func deleteWallet(id: String) {
        var newConfig = config
        let wasKeychain = config.settings.useKeychainForSecrets
        let name = newConfig.wallet(id: id)?.name ?? id
        let affected = newConfig.removeAndDetachDependents(id: id, testnet: config.settings.testnet)
        if writeConfig(newConfig) {
            if wasKeychain {
                KeychainHelper.delete(walletID: id)
            }
            eventLog.log("info", "删除钱包「\(name)」")
            if !affected.isEmpty {
                let joined = affected.joined(separator: "、")
                eventLog.log("warn", "因收款钱包「\(name)」被删除，已自动暂停并清空以下钱包的自动转账目标：\(joined)")
                showRefreshNotice("已自动暂停「\(joined)」的自动转账（原收款钱包已删除）")
            }
        }
    }

    @discardableResult
    func setWalletSweep(id: String, enabled: Bool) -> (allowed: Bool, reason: String?) {
        var newConfig = config
        guard let idx = newConfig.wallets.firstIndex(where: { $0.id == id }) else { return (false, "未找到钱包") }
        if enabled {
            if let rt = runtimes.first(where: { $0.id == id }) {
                let readiness = autoTransferReadiness(for: rt)
                if !readiness.isReady {
                    let reason = readiness.issues.first ?? "请先完善自动转账配置（阈值与收款钱包）"
                    showRefreshNotice("无法开启自动转账：\(reason)")
                    return (false, reason)
                }
            } else if newConfig.wallets[idx].isVault {
                let reason = "收款冷钱包默认禁止自动转出（可在编辑页取消勾选）"
                showRefreshNotice(reason)
                return (false, reason)
            }
        }
        newConfig.wallets[idx].sweepEnabled = enabled
        if enabled {
            newConfig.wallets[idx].autoTransferPausedReason = nil
        }
        if writeConfig(newConfig) {
            if enabled {
                engine.resetAutoTransferFailures(walletID: id)
            }
            return (true, nil)
        }
        return (false, "配置保存失败")
    }

    func setWalletTarget(walletID: String, targetAddress: String) {
        var newConfig = config
        guard let idx = newConfig.wallets.firstIndex(where: { $0.id == walletID }) else { return }
        newConfig.wallets[idx].targetAddress = targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        newConfig.wallets[idx].autoTransferPausedReason = nil
        if writeConfig(newConfig) {
            eventLog.log("info", "已更新钱包「\(newConfig.wallets[idx].name.isEmpty ? walletID : newConfig.wallets[idx].name)」的默认收款目标")
        }
    }

    func savedDestinations(for baseChain: Chain, excludingSource sourceAddress: String) -> [SavedDestination] {
        MonitorEngine.savedDestinations(
            for: baseChain,
            excludingSource: sourceAddress,
            wallets: config.wallets,
            addressBook: config.addressBook,
            testnet: config.settings.testnet,
            resolvedByID: engine.resolvedWalletsByID
        )
    }

    func autoTransferReadiness(for rt: WalletRuntime) -> AutoTransferReadiness {
        MonitorEngine.evaluateAutoTransferReadiness(
            rt: rt,
            settings: config.settings,
            allWallets: config.wallets,
            addressBook: config.addressBook,
            resolvedByID: engine.resolvedWalletsByID
        )
    }

    func createAndVerifyVaultWallet(
        baseChain: Chain,
        name: String? = nil,
        forSourceWalletID: String? = nil
    ) async -> WalletGenerator.VerificationReport {
        recordUserActivity()
        if isLocked || AppConfig.isLocked || pendingRelockReason != nil || isVaultMutationInProgress {
            return WalletGenerator.VerificationReport(
                wallet: WalletConfig(),
                address: "",
                steps: [
                    WalletGenerator.VerificationStep(
                        id: "guard",
                        title: "配置安全检查",
                        passed: false,
                        isAdvisory: false,
                        detail: "当前配置已锁定或正在执行安全存储变更，已中止新建钱包"
                    )
                ],
                warning: nil
            )
        }
        if let storageErr = validateLiveStorageBeforeWrite(showNotice: false) {
            return WalletGenerator.VerificationReport(
                wallet: WalletConfig(),
                address: "",
                steps: [
                    WalletGenerator.VerificationStep(
                        id: "guard",
                        title: "存储元数据检查",
                        passed: false,
                        isAdvisory: false,
                        detail: storageErr
                    )
                ],
                warning: nil
            )
        }
        let report = await engine.createAndVerifyVaultWallet(
            baseChain: baseChain,
            name: name,
            forSourceWalletID: forSourceWalletID
        )
        if !isLocked && AppConfig.isLocked {
            reconcileExternalVaultLock(reason: "检测到配置文件已在外部变更并锁定，请重新解锁")
        }
        return report
    }

    /// Reconciles `AppModel` + `MonitorEngine` whenever a fail-closed `AppConfig.save()` locks
    /// the underlying vault session outside `AppModel` (preventing split-brain unlocked state).
    private func reconcileExternalVaultLock(reason: String) {
        let url = AppConfig.configURL
        let readURL = AppConfig.effectiveReadURL(for: url)
        var validDiskEnv = AppConfig.lockedEnvelopeInfo
        var isEncryptedMarkerOnDisk = (validDiskEnv != nil)
        var readableNonEncryptedOnDisk = false
        do {
            if let diskData = try AppConfig.readExistingData(at: readURL), !diskData.isEmpty {
                if ConfigCrypto.isEncryptedEnvelope(diskData) {
                    isEncryptedMarkerOnDisk = true
                    if validDiskEnv == nil {
                        validDiskEnv = try? ConfigCrypto.inspectEnvelope(diskData)
                    }
                } else {
                    readableNonEncryptedOnDisk = true
                }
            }
        } catch {
            // Unreadable (EACCES / dangling symlink / EIO) -> keep flags false so plaintext stays recoverable.
        }
        let storageIsPlaintextOnDisk: Bool = {
            switch StorageConfig.loadStrict(for: url) {
            case .notFound: return true
            case .loaded(let s): return !s.encryptionEnabled
            case .failed: return false
            }
        }()
        let isSpeculativePlaintext = !storageConfig.encryptionEnabled
            && validDiskEnv == nil
            && !isEncryptedMarkerOnDisk
            && storageIsPlaintextOnDisk

        if validDiskEnv != nil && !storageConfig.encryptionEnabled {
            syncStorageOnExternalEncryptedDetect(at: url)
        }
        if let env = validDiskEnv,
           !storageConfig.rememberedSalt.isEmpty,
           (env.salt != storageConfig.rememberedSalt || env.iterations != storageConfig.rememberedIterations) {
            _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
            clearRememberedSaltMetadataOnDisk(at: url)
        } else if !storageConfig.encryptionEnabled {
            var updated = storageConfig
            updated.encryptionEnabled = true
            storageConfig = updated
        }
        if isSpeculativePlaintext && readableNonEncryptedOnDisk {
            pendingExternalConfigReload = true
        }
        if isTransferBusy {
            armPendingRelock("\(reason)（转账完成后自动锁定）", speculativePlaintext: isSpeculativePlaintext)
        } else {
            lockVault(reason: reason, speculativePlaintext: isSpeculativePlaintext)
        }
    }

    func loadHistory(id: String) {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        Task { [weak self] in
            await self?.engine.loadHistory(walletID: id)
        }
    }

    // MARK: - Settings / providers

    @discardableResult
    func updateSettings(_ settings: Settings) -> Bool {
        recordUserActivity()
        var newConfig = config
        newConfig.settings = settings
        if writeConfig(newConfig) {
            if settings.autoSweepMaster && localAutoSweepGuardActive {
                // Only clear the dual-Mac guard AFTER writeConfig actually succeeds!
                clearLocalAutoSweepGuard()
                engine.refreshConfig(config, triggerRefresh: false)
            }
            applyLaunchAtLogin(settings.launchAtLogin)
            return true
        }
        return false
    }

    @discardableResult
    func updateSettingsAndProviders(
        _ settings: Settings,
        providers: ProviderConfig,
        addressBook: [AddressBookEntry]? = nil
    ) -> Bool {
        recordUserActivity()
        var newConfig = config
        newConfig.settings = settings
        newConfig.providers = providers
        if let addressBook {
            newConfig.addressBook = addressBook
        }
        if writeConfig(newConfig) {
            applyLaunchAtLogin(settings.launchAtLogin)
            return true
        }
        return false
    }

    /// Adopts a freshly recovered/repaired on-disk `StorageConfig` into memory, reconciles
    /// `localAutoSweepGuardActive` / idle auto-lock (WITHOUT resetting user activity!) / iCloud watcher,
    /// and clears stale storage errors.
    private func adoptRecoveredStorage(
        _ diskStorage: StorageConfig,
        at url: URL,
        prevStorageErr: String?,
        lockReason: String? = nil,
        startWatchers: Bool = true
    ) {
        let prevAutoLockMinutes = storageConfig.autoLockMinutes
        let prevCloudEnabled = storageConfig.iCloudSyncEnabled
        let prevCustomDir = storageConfig.customICloudDirectoryPath

        var adopted = diskStorage
        if AppConfig.isLocked || ConfigVaultSession.shared.isUnlocked(for: url) {
            adopted.encryptionEnabled = true
        }
        storageConfig = adopted
        localAutoSweepGuardActive = adopted.localAutoSweepGuardActive
        engine.setSuppressAutoSweepLocally(localAutoSweepGuardActive, recordPendingReset: false)
        AppConfig.lastStorageError = nil
        if let prevStorageErr {
            if AppConfig.lastLoadError == prevStorageErr { AppConfig.lastLoadError = nil }
            if configLoadError == prevStorageErr { configLoadError = nil }
        }
        if !isLocked && ConfigVaultSession.shared.isUnlocked(for: url) {
            if prevAutoLockMinutes != adopted.autoLockMinutes || (adopted.autoLockMinutes > 0 && idleAutoLockTask == nil) {
                restartIdleAutoLockTimer(resetActivity: false)
            }
            if adopted.autoLockMinutes > 0 {
                _ = enforceIdleAutoLockIfExpired(reason: lockReason)
            }
            if startWatchers && !isLocked && pendingRelockReason == nil && (prevCloudEnabled != adopted.iCloudSyncEnabled
                || prevCustomDir != adopted.customICloudDirectoryPath
                || (adopted.iCloudSyncEnabled && cloudWatcher == nil)) {
                if adopted.iCloudSyncEnabled {
                    startCloudWatcher()
                } else {
                    stopCloudWatcher()
                }
            }
        }
    }

    /// Re-checks live `storage.json` before any config persistence (`writeConfig` and `createAndVerifyVaultWallet`),
    /// preventing `.corrupt-*.bak` mislabeling, phantom `deviceID` seals, and `lockedEnvelope == nil` lockouts.
    private func validateLiveStorageBeforeWrite(showNotice: Bool) -> String? {
        let url = AppConfig.configURL
        switch StorageConfig.loadStrict(for: url) {
        case .failed(let storageErr):
            let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已锁定保存。"
            if let prevStorageErr = AppConfig.lastStorageError {
                if AppConfig.lastLoadError == prevStorageErr { AppConfig.lastLoadError = sMsg }
                if configLoadError == prevStorageErr { configLoadError = sMsg }
            }
            AppConfig.lastStorageError = sMsg
            lastSaveError = sMsg
            eventLog.log("error", "已拦截保存：\(sMsg)")
            if showNotice { showRefreshNotice("storage.json 元数据异常，已锁定保存") }
            return sMsg
        case .loaded(let diskStorage) where diskStorage.encryptionEnabled && !storageConfig.encryptionEnabled && !ConfigVaultSession.shared.isUnlocked(for: url):
            let sMsg = "检测到 storage.json 标记为加密模式，但当前配置文件为明文。请在设置中点击「从磁盘重载」同步存储状态后再保存。"
            let prevStorageErr = AppConfig.lastStorageError
            if AppConfig.lastLoadError == nil || AppConfig.lastLoadError == prevStorageErr {
                AppConfig.lastLoadError = sMsg
            }
            if configLoadError == nil || configLoadError == prevStorageErr {
                configLoadError = sMsg
            }
            AppConfig.lastStorageError = sMsg
            lastSaveError = sMsg
            eventLog.log("error", "已拦截保存：\(sMsg)")
            if showNotice { showRefreshNotice("存储状态不一致，请先点击「从磁盘重载」") }
            return sMsg
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageError {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            if isLocked || pendingRelockReason != nil {
                let msg = ConfigCryptoError.vaultLocked.localizedDescription
                lastSaveError = msg
                if showNotice { showRefreshNotice("配置已锁定，请解锁后再保存") }
                return msg
            }
            return nil
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageError {
                AppConfig.lastStorageError = nil
                if AppConfig.lastLoadError == prevStorageErr { AppConfig.lastLoadError = nil }
                if configLoadError == prevStorageErr { configLoadError = nil }
            }
            return nil
        }
    }

    @discardableResult
    private func writeConfig(_ newConfig: AppConfig) -> Bool {
        recordUserActivity()
        if isLocked || AppConfig.isLocked || pendingRelockReason != nil || isVaultMutationInProgress {
            let msg = ConfigCryptoError.vaultLocked.localizedDescription
            lastSaveError = msg
            showRefreshNotice("配置已锁定或正在变更，请稍后再保存")
            return false
        }
        if let keychainErr = AppConfig.lastKeychainError {
            lastSaveError = keychainErr
            eventLog.log("error", "已拦截保存：\(keychainErr)")
            showRefreshNotice("钥匙串读取异常，已锁定保存（请在设置中从磁盘重载）")
            return false
        }
        if validateLiveStorageBeforeWrite(showNotice: true) != nil {
            return false
        }
        if configLoadError != nil {
            // Preserve the unreadable original file before allowing an explicit UI save to replace it.
            AppConfig.backupCorruptFile()
        }
        let wasKeychain = config.settings.useKeychainForSecrets
        let sanitized = newConfig.sanitized()
        do {
            let saved = try sanitized.save()
            if wasKeychain && !saved.settings.useKeychainForSecrets {
                // Only delete Keychain items AFTER reading config.json back from disk and
                // verifying every wallet's plaintext secrets survived intact!
                if !ConfigVaultSession.shared.isUnlocked && AppConfig.verifyPlaintextReadback(expectedWallets: saved.wallets) {
                    for w in saved.wallets {
                        KeychainHelper.delete(walletID: w.id)
                    }
                } else if !ConfigVaultSession.shared.isUnlocked {
                    eventLog.log("warn", "明文回读校验未完全匹配，已保留 macOS 钥匙串副本以防密钥丢失")
                }
            }
            config = saved
            configLoadError = nil
            lastSaveError = nil
            rearmConfigWatcherIfEffectivePathChanged()
            engine.refreshConfig(saved)
            scheduleCloudPushIfEnabled()
            return true
        } catch {
            lastSaveError = error.localizedDescription
            eventLog.log("error", "配置保存失败: \(error.localizedDescription)")
            showRefreshNotice("保存失败：\(error.localizedDescription)")
            // If fail-closed save() locked the underlying vault (e.g. external password rotation or v2 envelope),
            // synchronize AppModel + MonitorEngine immediately so UI & engine never stay split-brain unlocked!
            if AppConfig.isLocked || (error as? ConfigCryptoError) == .vaultLocked {
                reconcileExternalVaultLock(reason: "检测到配置文件已在外部变更，请重新解锁")
            }
            return false
        }
    }

    // MARK: - Vault Encryption, Locking & Biometric Unlock

    func unlock(password: String) async -> String? {
        guard !password.isEmpty else { return "请输入主密码" }
        guard !isVaultMutationInProgress else { return "正在执行安全存储操作，请稍候" }
        isVaultMutationInProgress = true
        isUnlockingVault = true
        let startEpoch = vaultLifecycleEpoch
        defer {
            isUnlockingVault = false
            finishVaultMutationAndDrainPending()
        }

        let url = AppConfig.configURL
        // Pure off-actor PBKDF2 + AES-GCM decryption — NEVER touches AppConfig statics off MainActor.
        let result: Result<(AppConfig, EncryptedConfigEnvelope, SecureKeyBox, Data, Data, URL), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let dec = try AppConfig.decryptConfigOnDisk(password: password, at: url)
                return .success((dec.config, dec.envelope, dec.keyBox, dec.salt, dec.rawData, dec.readURL))
            } catch {
                return .failure(error)
            }
        }.value

        switch result {
        case .success(let (unlockedConfig, envelope, keyBox, salt, rawData, readURL)):
            defer { keyBox.wipe() }
            guard vaultLifecycleEpoch == startEpoch else {
                return "系统在解锁期间已休眠或锁定，请重新输入主密码解锁"
            }
            let expectedHash = AppConfig.hashOf(rawData)
            guard AppConfig.effectiveReadURL(for: url) == readURL,
                  (try? Data(contentsOf: readURL)).map(AppConfig.hashOf) == expectedHash else {
                pendingExternalConfigReload = true
                return "配置文件在解锁期间已被外部修改，请重新输入主密码解锁"
            }
            ConfigVaultSession.shared.activate(
                keyBox: keyBox,
                salt: salt,
                iterations: envelope.iterations,
                revision: envelope.revision,
                configURL: url
            )
            AppConfig.isLocked = false
            AppConfig.lockedEnvelopeInfo = nil
            AppConfig.lastLoadError = nil
            AppConfig.lastKeychainError = nil
            AppConfig.lastStorageError = nil
            AppConfig.lastSavedHash = expectedHash
            // Release mutation flag BEFORE finishUnlock() so initial iCloud sync (.pullOrPush) is NOT dropped!
            isVaultMutationInProgress = false
            finishUnlock(config: unlockedConfig, envelope: envelope, usedPasswordUnlock: true)
            return nil
        case .failure(let err):
            if watchedConfigURL != AppConfig.effectiveReadURL(for: url) {
                pendingExternalConfigReload = true
            }
            return err.localizedDescription
        }
    }

    func unlockWithBiometrics() async -> String? {
        guard !isVaultMutationInProgress else { return "正在执行安全存储操作，请稍候" }
        guard storageConfig.rememberUnlockInKeychain, lockedEnvelope != nil else {
            return "未启用生物识别记住解锁密钥"
        }
        isVaultMutationInProgress = true
        isAuthenticatingBiometrics = true
        let startEpoch = vaultLifecycleEpoch
        defer {
            isAuthenticatingBiometrics = false
            finishVaultMutationAndDrainPending()
        }

        // Authenticate the Mac owner FIRST — NEVER load raw 256-bit key bytes from Keychain before Touch ID passes!
        let authOutcome = await ConfigCrypto.authenticateOwner(reason: "解锁 CryptoSweep 加密钱包配置")
        switch authOutcome {
        case .cancelled:
            // Silent fallback to password input; re-activate popover window so master password never types into a background app.
            reactivatePopoverForPasswordInput()
            return nil
        case .failed(let msg):
            reactivatePopoverForPasswordInput()
            return msg
        case .authenticated:
            break
        }
        guard vaultLifecycleEpoch == startEpoch else {
            reactivatePopoverForPasswordInput()
            return "系统在验证期间已休眠或锁定，请重新验证"
        }

        let url = AppConfig.configURL
        let record: ConfigCrypto.RememberedUnlockRecord
        switch ConfigCrypto.loadRememberedUnlockRecordResult(configURL: url) {
        case .found(let rec):
            record = rec
        case .error(let status):
            // Transient Keychain lock / ACL cancel: DO NOT wipe storage.json metadata!
            reactivatePopoverForPasswordInput()
            return "读取 macOS 钥匙串失败（错误码 \(status)），请确认系统钥匙串已解锁或改用主密码解锁"
        case .notFound:
            clearRememberedSaltMetadataOnDisk(at: url)
            reactivatePopoverForPasswordInput()
            return "本机钥匙串中未找到已记住的解锁密钥，请使用主密码解锁"
        }
        do {
            let (unlockedConfig, envelope) = try AppConfig.unlockWithRememberedRecord(record, at: url)
            // Release mutation flag BEFORE finishUnlock() so initial iCloud sync (.pullOrPush) is NOT dropped!
            isVaultMutationInProgress = false
            finishUnlock(config: unlockedConfig, envelope: envelope, usedPasswordUnlock: false)
            return nil
        } catch ConfigCryptoError.invalidPasswordOrTampered {
            // Distinguish genuine password rotation (salt/iterations changed) from same-salt ciphertext corruption!
            let readURL = AppConfig.effectiveReadURL(for: url)
            if watchedConfigURL != readURL {
                pendingExternalConfigReload = true
            }
            let diskEnv = (try? Data(contentsOf: readURL)).flatMap { try? ConfigCrypto.inspectEnvelope($0) }
            let isSaltOrIterChanged = diskEnv.map { $0.salt != record.salt || $0.iterations != record.iterations } ?? false
            reactivatePopoverForPasswordInput()
            if isSaltOrIterChanged {
                _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                clearRememberedSaltMetadataOnDisk(at: url)
                pendingExternalConfigReload = true
                return "已记住的解锁密钥已失效（可能在其他设备修改了主密码），请输入新主密码解锁"
            }
            return "加密配置文件认证校验失败（疑似文件损坏或被篡改），已保留钥匙串记录，请检查备份或使用主密码重试"
        } catch {
            pendingExternalConfigReload = true
            reactivatePopoverForPasswordInput()
            return "解锁失败：\(error.localizedDescription)"
        }
    }

    /// Merges newer CLI-written `storage.json` iCloud sync baseline when its hash matches `currentDiskHash`,
    /// preventing GUI from clobbering CLI's checkpoint or reporting false sync conflicts.
    private func mergeDiskCloudBaseline(into target: inout StorageConfig, matchingHash currentDiskHash: String?, at url: URL) {
        guard let currentDiskHash else { return }
        let diskStorage = StorageConfig.load(for: url)
        if AppConfig.hashMatches(diskStorage.lastSyncedEnvelopeHash, currentDiskHash)
            && diskStorage.lastSyncedRevision >= target.lastSyncedRevision {
            target.lastSyncedRevision = diskStorage.lastSyncedRevision
            target.lastSyncedEnvelopeHash = currentDiskHash
            target.lastSyncedAt = diskStorage.lastSyncedAt
        }
    }

    private func finishUnlock(config unlockedConfig: AppConfig, envelope: EncryptedConfigEnvelope, usedPasswordUnlock: Bool) {
        let url = AppConfig.configURL
        lastUserActivityAt = Date()
        pendingRelockReason = nil
        pendingRelockSpeculativePlaintext = false
        lockedSpeculativelyFromPlaintext = false
        isLocked = false
        lockedEnvelope = nil
        configLoadError = nil
        lastSaveError = nil
        config = unlockedConfig

        // Inspect live storage.json strictly before writing so a corrupt/dangling/chmod-000 storage.json
        // is NEVER clobbered on unlock with a synthetic fallback StorageConfig(deviceID: random).
        let storageOutcome = StorageConfig.loadStrict(for: url)
        var updatedStorage: StorageConfig
        var shouldSaveStorage = false
        var storageLoadFailed = false
        switch storageOutcome {
        case .loaded(var diskStorage):
            if !diskStorage.encryptionEnabled {
                diskStorage.encryptionEnabled = true
                shouldSaveStorage = true
            }
            updatedStorage = diskStorage
            AppConfig.lastStorageError = nil
        case .notFound:
            updatedStorage = storageConfig
            updatedStorage.encryptionEnabled = true
            shouldSaveStorage = true
            AppConfig.lastStorageError = nil
        case .failed(let storageErr):
            storageLoadFailed = true
            updatedStorage = storageConfig
            updatedStorage.encryptionEnabled = true
            updatedStorage.localAutoSweepGuardActive = true
            let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已保留原文件未覆盖，并保持本机自动转账保护暂停状态。"
            AppConfig.lastStorageError = sMsg
            AppConfig.lastLoadError = sMsg
            configLoadError = sMsg
            eventLog.log("error", sMsg)
        }
        if !storageLoadFailed {
            mergeDiskCloudBaseline(into: &updatedStorage, matchingHash: AppConfig.lastSavedHash, at: url)
            // Refresh Keychain remembered key + non-sensitive metadata if user unlocked with a newly rotated password while opted in.
            if usedPasswordUnlock && updatedStorage.rememberUnlockInKeychain,
               let exported = ConfigVaultSession.shared.exportKeyForKeychain() {
                defer { exported.keyBox.wipe() }
                if ConfigCrypto.storeRememberedUnlockKey(
                    keyBox: exported.keyBox,
                    salt: exported.salt,
                    iterations: exported.iterations,
                    configURL: url
                ) {
                    updatedStorage.rememberedSalt = exported.salt.base64EncodedString()
                    updatedStorage.rememberedIterations = exported.iterations
                    shouldSaveStorage = true
                }
            }
            if shouldSaveStorage {
                try? updatedStorage.save(for: url)
            }
        }
        storageConfig = updatedStorage
        localAutoSweepGuardActive = updatedStorage.localAutoSweepGuardActive

        let bio = ConfigCrypto.queryBiometryPresentation()
        biometryDisplayName = bio.displayName
        biometrySystemImage = bio.systemImage

        engine.setSuppressAutoSweepLocally(localAutoSweepGuardActive, recordPendingReset: false)
        // Pass triggerRefresh: false because engine.start() runs one immediate tick (avoiding double-tick on unlock),
        // and recordPendingReset: false because hydrating from the locked empty placeholder is not a user policy change.
        engine.refreshConfig(unlockedConfig, triggerRefresh: false, recordPendingReset: false)
        engine.start()
        rearmConfigWatcherIfEffectivePathChanged()
        applyLaunchAtLogin(unlockedConfig.settings.launchAtLogin)
        restartIdleAutoLockTimer()
        eventLog.log("info", "已解锁加密配置文件（rev #\(envelope.revision)）")
        syncFromEngine()
        if !storageLoadFailed && storageConfig.iCloudSyncEnabled {
            startCloudWatcher()
            enqueueCloudSync(.pullOrPush)
        }
    }

    func lockVault(reason: String = "用户手动锁定", speculativePlaintext: Bool = false) {
        guard storageConfig.encryptionEnabled, !isLocked else { return }
        if isTransferBusy {
            showRefreshNotice("正在执行转账，完成后才可锁定")
            return
        }
        vaultLifecycleEpoch &+= 1
        cloudSyncGeneration &+= 1
        pendingCloudRequest = nil
        pendingForceExpectedRemoteHash = nil
        pendingCloudResyncAfterTransfer = false
        pendingCloudSyncAfterMutation = false
        cloudSyncTask?.cancel()
        cloudSyncTask = nil
        isSyncingCloud = false
        pendingRelockReason = nil
        pendingRelockSpeculativePlaintext = false
        refreshGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
        recentLookupAddresses = []

        // Cancel any open save/open panel so plaintext backups/logs cannot be written after locking.
        dismissActiveExportPanel()

        stopIdleAutoLockTimer()
        stopCloudWatcher()
        // CRITICAL: Mark BOTH `self.isLocked = true` AND `AppConfig.isLocked = true`, set `isLockingVault = true`,
        // and wipe the 256-bit key BEFORE calling `engine.stop()` (which synchronously invokes `onStateChange?()`
        // -> `syncFromEngine()`), preventing re-entrant lock recursion or premature `pendingExternalConfigReload`
        // draining mid-`engine.stop()` before `runtimesByID.removeAll()` completes!
        isLockingVault = true
        isLocked = true
        AppConfig.isLocked = true
        ConfigVaultSession.shared.lock()
        let readURL = AppConfig.effectiveReadURL()
        rearmConfigWatcherIfEffectivePathChanged()
        let rawData = try? Data(contentsOf: readURL)
        let isEncryptedOnDisk = rawData.map(ConfigCrypto.isEncryptedEnvelope) ?? false
        let env = rawData.flatMap { try? ConfigCrypto.inspectEnvelope($0) }
        lockedSpeculativelyFromPlaintext = speculativePlaintext && (env == nil) && !isEncryptedOnDisk
        if lockedSpeculativelyFromPlaintext, let rawData, !rawData.isEmpty {
            pendingExternalConfigReload = true
        }
        if env != nil {
            if speculativePlaintext {
                syncStorageOnExternalEncryptedDetect(at: AppConfig.configURL)
            }
            AppConfig.lastLoadError = nil
            AppConfig.lastKeychainError = nil
            configLoadError = nil
        }
        AppConfig.lockedEnvelopeInfo = env
        AppConfig.lastSavedHash = (env != nil) ? rawData.map(AppConfig.hashOf) : nil
        config = AppConfig()
        runtimes = []
        totalCNY = 0
        lockedEnvelope = env
        pendingCloudConflict = nil
        engine.stop()
        let bio = ConfigCrypto.queryBiometryPresentation()
        biometryDisplayName = bio.displayName
        biometrySystemImage = bio.systemImage
        eventLog.log("info", "已锁定配置文件（\(reason)）")
        events = eventLog.snapshot()
        onSync?()
        isLockingVault = false
        if pendingExternalConfigReload, !isTransferBusy, !isVaultMutationInProgress {
            pendingExternalConfigReload = false
            reloadConfigIfChanged()
        }
    }

    func enableEncryption(password: String, rememberInKeychain: Bool, autoLockMinutes: Int) async -> String? {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return ConfigCryptoError.vaultLocked.localizedDescription }
        guard !isVaultMutationInProgress else { return "正在执行安全存储操作，请稍候" }
        guard !isTransferBusy else { return "正在执行转账，请稍后再启用加密" }
        // Re-check live storage.json BEFORE reading cached storage errors so repairing/removing a corrupt
        // storage.json immediately unblocks enabling encryption and reloads real deviceID/customDir.
        let url = AppConfig.configURL
        switch StorageConfig.loadStrict(for: url) {
        case .failed(let storageErr):
            return "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），请先修复或移除后再启用加密"
        case .loaded(let diskStorage) where diskStorage.encryptionEnabled && !storageConfig.encryptionEnabled && !ConfigVaultSession.shared.isUnlocked(for: url):
            return "检测到 storage.json 标记为加密模式，但当前配置文件为明文。请在设置中点击「从磁盘重载」同步存储状态后再启用加密"
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageError {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            if isLocked || pendingRelockReason != nil {
                return ConfigCryptoError.vaultLocked.localizedDescription
            }
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageError {
                AppConfig.lastStorageError = nil
                if AppConfig.lastLoadError == prevStorageErr { AppConfig.lastLoadError = nil }
                if configLoadError == prevStorageErr { configLoadError = nil }
            }
        }
        if let err = AppConfig.lastKeychainError ?? AppConfig.lastLoadError {
            return err
        }
        guard password.count >= ConfigCrypto.minimumPasswordLength else {
            return ConfigCryptoError.weakPassword(minLength: ConfigCrypto.minimumPasswordLength).localizedDescription
        }

        isVaultMutationInProgress = true
        defer { finishVaultMutationAndDrainPending() }

        let readURL = AppConfig.effectiveReadURL(for: url)
        let prevRawData: Data?
        do {
            prevRawData = try AppConfig.readExistingData(at: readURL)
        } catch {
            return "无法读取现有配置文件，已中止启用加密以防覆盖：\(error.localizedDescription)"
        }
        if let prevRawData, ConfigCrypto.isEncryptedEnvelope(prevRawData) {
            return "检测到配置文件在磁盘上已处于加密状态，已中止操作以防覆盖"
        }
        let prevHash = prevRawData.map(AppConfig.hashOf)
        if let prevRawData, !prevRawData.isEmpty, let prevHash {
            if let savedHash = AppConfig.lastSavedHash {
                guard AppConfig.hashMatches(prevHash, savedHash) else {
                    return "检测到配置文件已在外部修改，已中止启用加密以防覆盖新数据，请先在设置中点击「从磁盘重载」"
                }
            } else {
                return "检测到磁盘上存在尚未加载的配置文件，已中止启用加密以防覆盖，请先在设置中点击「从磁盘重载」"
            }
        }
        let primaryPrevData: Data? = (readURL == url) ? prevRawData : nil
        let hadKeychainSecrets = config.settings.useKeychainForSecrets
        var toWrite = config.sanitized()
        toWrite.settings.useKeychainForSecrets = false
        for i in toWrite.wallets.indices {
            let resolved = WalletResolver.resolve(toWrite.wallets[i], testnet: toWrite.settings.testnet)
            if resolved.error == nil, !resolved.address.isEmpty {
                toWrite.wallets[i].cachedAddress = resolved.address
            }
        }
        let deviceID = ConfigCrypto.sanitizeDeviceID(storageConfig.deviceID)
        let encResult: Result<(EncryptedConfigEnvelope, Data, SecureKeyBox, Data), Error> = await Task.detached(priority: .userInitiated) {
            do {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                var plaintext = try encoder.encode(toWrite)
                defer { wipeDataBuffer(&plaintext) }
                let res = try ConfigCrypto.encryptWithNewPassword(
                    plaintext: plaintext,
                    password: password,
                    revision: 1,
                    deviceID: deviceID
                )
                return .success((res.envelope, res.encoded, res.keyBox, res.salt))
            } catch {
                return .failure(error)
            }
        }.value

        switch encResult {
        case .failure(let err):
            return err.localizedDescription
        case .success(let (envelope, encodedData, keyBox, salt)):
            defer { keyBox.wipe() }
            // Post-await state validation: abort cleanly if state or disk file mutated during PBKDF2.
            guard !isLocked, pendingRelockReason == nil, !isTransferBusy, !storageConfig.encryptionEnabled else {
                return "配置状态在加密期间发生变化，已中止启用加密"
            }
            let currentDiskHash: String?
            do {
                currentDiskHash = try AppConfig.readExistingData(at: readURL).map(AppConfig.hashOf)
            } catch {
                return "加密期间无法读取配置文件，已中止启用加密以防覆盖：\(error.localizedDescription)"
            }
            guard currentDiskHash == prevHash else {
                return "配置文件在加密期间已被外部修改，已中止操作以防覆盖"
            }
            if readURL != url {
                let primaryCurrent: Data?
                do {
                    primaryCurrent = try AppConfig.readExistingData(at: url)
                } catch {
                    return "加密期间目标配置路径变为不可读，已中止启用加密以防覆盖：\(error.localizedDescription)"
                }
                guard primaryCurrent == nil else {
                    return "加密期间目标路径已出现新的配置文件，已中止启用加密以防覆盖"
                }
            }
            switch StorageConfig.loadStrict(for: url) {
            case .failed(let storageErr):
                return "存储元数据 storage.json 在加密期间变为不可读（\(storageErr.localizedDescription)），已中止启用加密以防覆盖"
            case .loaded(let diskStorage) where diskStorage.encryptionEnabled:
                return "检测到 storage.json 在加密期间已变为加密模式，已中止操作以防冲突"
            case .loaded, .notFound:
                break
            }

            do {
                try SecureFile.writeAtomic(encodedData, to: url)
                guard AppConfig.verifyEncryptedReadback(
                    expectedWallets: toWrite.wallets,
                    keyBox: keyBox,
                    salt: salt,
                    iterations: envelope.iterations,
                    at: url
                ) else {
                    let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
                    if rolledBack && readURL != url {
                        AppConfig.lastSavedHash = prevHash
                    }
                    return rolledBack
                        ? "加密写入回读自检未通过，已自动回滚原明文配置文件"
                        : "加密写入回读自检未通过，且回滚原明文文件失败，请立即手动检查 \(url.path)"
                }

                var newStorage = storageConfig
                newStorage.deviceID = deviceID
                newStorage.encryptionEnabled = true
                newStorage.autoLockMinutes = max(0, autoLockMinutes)
                // Reset any stale prior sync history so first sync after enabling encryption checks cleanly for conflicts.
                newStorage.lastSyncedRevision = 0
                newStorage.lastSyncedEnvelopeHash = ""
                newStorage.lastSyncedAt = ""
                newStorage.rememberUnlockInKeychain = false
                newStorage.rememberedSalt = ""
                newStorage.rememberedIterations = 0
                // Persist storage.json BEFORE mutating Keychain, ConfigVaultSession, or AppConfig.lastSavedHash
                // so a storage write failure rolls back cleanly without corrupting Keychain or blinding watchers!
                try newStorage.save(for: url)

                if rememberInKeychain {
                    let stored = ConfigCrypto.storeRememberedUnlockKey(
                        keyBox: keyBox,
                        salt: salt,
                        iterations: envelope.iterations,
                        configURL: url
                    )
                    newStorage.rememberUnlockInKeychain = stored
                    newStorage.rememberedSalt = stored ? salt.base64EncodedString() : ""
                    newStorage.rememberedIterations = stored ? envelope.iterations : 0
                    if stored {
                        try? newStorage.save(for: url)
                    } else {
                        eventLog.log("warn", "加密已启用，但写入钥匙串解锁密钥失败，将使用主密码解锁")
                    }
                } else {
                    _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                }

                ConfigVaultSession.shared.activate(
                    keyBox: keyBox,
                    salt: salt,
                    iterations: envelope.iterations,
                    revision: envelope.revision,
                    configURL: url
                )
                AppConfig.lastSavedHash = AppConfig.hashOf(encodedData)
                AppConfig.isLocked = false
                AppConfig.lockedEnvelopeInfo = nil
                AppConfig.lastLoadError = nil
                AppConfig.lastStorageError = nil
                configLoadError = nil
                lastSaveError = nil
                lockedSpeculativelyFromPlaintext = false
                pendingRelockSpeculativePlaintext = false
                storageConfig = newStorage

                // Clean up old per-wallet Keychain copies ONLY after verified encrypted readback & storage.json save.
                if hadKeychainSecrets {
                    for w in toWrite.wallets {
                        KeychainHelper.delete(walletID: w.id, configURL: url)
                    }
                }
                config = toWrite
                rearmConfigWatcherIfEffectivePathChanged()
                engine.refreshConfig(toWrite)
                restartIdleAutoLockTimer()
                eventLog.log("info", "已启用本地配置文件 AES-256-GCM 整文件加密（PBKDF2 600,000 轮）")
                showRefreshNotice("已启用本地加密")
                return nil
            } catch {
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
                if rolledBack && readURL != url {
                    AppConfig.lastSavedHash = prevHash
                }
                return rolledBack
                    ? "启用加密保存失败，已回滚原文件：\(error.localizedDescription)"
                    : "启用加密保存失败，且回滚原文件失败（请检查 \(url.path)）：\(error.localizedDescription)"
            }
        }
    }

    func changeMasterPassword(currentPassword: String, newPassword: String) async -> String? {
        recordUserActivity()
        let url = AppConfig.configURL
        guard storageConfig.encryptionEnabled,
              !isLocked,
              pendingRelockReason == nil,
              ConfigVaultSession.shared.isUnlocked(for: url) else {
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        guard !isVaultMutationInProgress else { return "正在执行安全存储操作，请稍候" }
        guard !isTransferBusy else { return "正在执行转账，请稍后再修改主密码" }
        guard newPassword.count >= ConfigCrypto.minimumPasswordLength else {
            return ConfigCryptoError.weakPassword(minLength: ConfigCrypto.minimumPasswordLength).localizedDescription
        }
        if let storageErr = guardStorageWritableForMutation(at: url) {
            return storageErr
        }
        let readURL = AppConfig.effectiveReadURL(for: url)
        let prevRawData: Data
        do {
            guard let existing = try AppConfig.readExistingData(at: readURL), !existing.isEmpty else {
                return "无法读取当前配置文件"
            }
            prevRawData = existing
        } catch {
            ConfigVaultSession.shared.lock()
            AppConfig.isLocked = true
            AppConfig.lockedEnvelopeInfo = nil
            reconcileExternalVaultLock(reason: "检测到配置文件无法读取或为无效符号链接，已锁定保护原文件")
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        let existingEnv: EncryptedConfigEnvelope
        do {
            existingEnv = try ConfigCrypto.inspectEnvelope(prevRawData)
        } catch {
            ConfigVaultSession.shared.lock()
            AppConfig.isLocked = true
            AppConfig.lockedEnvelopeInfo = nil
            reconcileExternalVaultLock(reason: "检测到配置文件格式不受支持或已损坏，已锁定保护原文件")
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        if ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: existingEnv) {
            ConfigVaultSession.shared.lock()
            AppConfig.isLocked = true
            AppConfig.lockedEnvelopeInfo = existingEnv
            reconcileExternalVaultLock(reason: "检测到配置文件主密码已在外部变更，请重新解锁")
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        if existingEnv.revision > ConfigVaultSession.shared.revision {
            return "检测到磁盘上的加密配置已被外部更新（rev #\(existingEnv.revision)），已中止更换主密码以防丢失钱包，请稍候或在设置中点击「从磁盘重载」"
        }
        let prevHash = AppConfig.hashOf(prevRawData)
        if let savedHash = AppConfig.lastSavedHash {
            guard AppConfig.hashMatches(prevHash, savedHash) else {
                return "检测到配置文件已在外部修改，已中止更换主密码以防丢失数据，请先在设置中点击「从磁盘重载」"
            }
        } else {
            return "检测到配置文件尚未完成重载校验，已中止更换主密码以防覆盖，请先在设置中点击「从磁盘重载」"
        }

        isVaultMutationInProgress = true
        defer { finishVaultMutationAndDrainPending() }

        let primaryPrevData: Data? = (readURL == url) ? prevRawData : nil
        var toWrite = config.sanitized()
        toWrite.settings.useKeychainForSecrets = false
        for i in toWrite.wallets.indices {
            let resolved = WalletResolver.resolve(toWrite.wallets[i], testnet: toWrite.settings.testnet)
            if resolved.error == nil, !resolved.address.isEmpty {
                toWrite.wallets[i].cachedAddress = resolved.address
            }
        }
        let baseRevision = ConfigVaultSession.shared.revision
        guard baseRevision < EncryptedConfigEnvelope.maxRevision else {
            return "配置修订号已达上限，请先关闭并重新启用本地加密以重置修订号"
        }
        let nextRevision = baseRevision + 1
        let deviceID = ConfigCrypto.sanitizeDeviceID(storageConfig.deviceID)

        let rekeyResult: Result<(EncryptedConfigEnvelope, Data, SecureKeyBox, Data), Error> = await Task.detached(priority: .userInitiated) {
            do {
                var (oldPlain, _, oldKeyBox, _) = try ConfigCrypto.decrypt(envelopeData: prevRawData, password: currentPassword)
                wipeDataBuffer(&oldPlain)
                oldKeyBox.wipe()

                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                var plaintext = try encoder.encode(toWrite)
                defer { wipeDataBuffer(&plaintext) }
                let res = try ConfigCrypto.encryptWithNewPassword(
                    plaintext: plaintext,
                    password: newPassword,
                    revision: nextRevision,
                    deviceID: deviceID
                )
                return .success((res.envelope, res.encoded, res.keyBox, res.salt))
            } catch {
                return .failure(error)
            }
        }.value

        switch rekeyResult {
        case .failure(let err):
            return err.localizedDescription
        case .success(let (envelope, encodedData, keyBox, salt)):
            defer { keyBox.wipe() }
            guard !isLocked, pendingRelockReason == nil, !isTransferBusy, storageConfig.encryptionEnabled else {
                return "配置状态在改密期间发生变化，已中止操作"
            }
            let currentDiskHash: String?
            do {
                currentDiskHash = try AppConfig.readExistingData(at: readURL).map(AppConfig.hashOf)
            } catch {
                return "改密期间无法读取配置文件，已中止操作以防覆盖：\(error.localizedDescription)"
            }
            guard currentDiskHash == prevHash else {
                return "配置文件在改密期间已被外部修改，请重试"
            }
            if readURL != url {
                let primaryCurrent: Data?
                do {
                    primaryCurrent = try AppConfig.readExistingData(at: url)
                } catch {
                    return "改密期间目标配置路径变为不可读，已中止操作以防覆盖：\(error.localizedDescription)"
                }
                guard primaryCurrent == nil else {
                    return "改密期间目标路径已出现新的配置文件，已中止操作以防覆盖"
                }
            }
            if case .failed(let storageErr) = StorageConfig.loadStrict(for: url) {
                return "存储元数据 storage.json 在改密期间变为不可读（\(storageErr.localizedDescription)），已中止操作以防覆盖"
            }
            let primaryStorageURL = StorageConfig.fileURL(for: url)
            let effectiveStorageURL = StorageConfig.effectiveReadURL(for: url)
            let needsLegacyStoragePairing = !AppConfig.pathExistsOrInaccessible(url.path)
                && effectiveStorageURL != primaryStorageURL
                && !AppConfig.pathExistsOrInaccessible(primaryStorageURL.path)
            do {
                let legacyStorageData: Data? = needsLegacyStoragePairing ? (try Data(contentsOf: effectiveStorageURL)) : nil
                try SecureFile.writeAtomic(encodedData, to: url)
                guard AppConfig.verifyEncryptedReadback(
                    expectedWallets: toWrite.wallets,
                    keyBox: keyBox,
                    salt: salt,
                    iterations: envelope.iterations,
                    at: url
                ) else {
                    let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
                    if rolledBack && readURL != url {
                        AppConfig.lastSavedHash = prevHash
                    }
                    return rolledBack
                        ? "新密码回读自检失败，已回滚原文件"
                        : "新密码回读自检失败，且回滚原文件失败，请立即检查 \(url.path)"
                }
                if let legacyStorageData {
                    try SecureFile.writeAtomic(legacyStorageData, to: primaryStorageURL)
                }
                ConfigVaultSession.shared.activate(
                    keyBox: keyBox,
                    salt: salt,
                    iterations: envelope.iterations,
                    revision: envelope.revision,
                    configURL: url
                )
                AppConfig.lastSavedHash = AppConfig.hashOf(encodedData)
                lastSaveError = nil
                var updatedStorage = storageConfig
                if updatedStorage.rememberUnlockInKeychain {
                    if ConfigCrypto.storeRememberedUnlockKey(
                        keyBox: keyBox,
                        salt: salt,
                        iterations: envelope.iterations,
                        configURL: url
                    ) {
                        updatedStorage.rememberedSalt = salt.base64EncodedString()
                        updatedStorage.rememberedIterations = envelope.iterations
                    } else {
                        _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                        updatedStorage.rememberUnlockInKeychain = false
                        updatedStorage.rememberedSalt = ""
                        updatedStorage.rememberedIterations = 0
                        eventLog.log("warn", "主密码已更换，但更新钥匙串解锁密钥失败，已关闭记住解锁密钥")
                    }
                    try? updatedStorage.save(for: url)
                    storageConfig = updatedStorage
                }
                rearmConfigWatcherIfEffectivePathChanged()
                // Invalidate any pre-rekey in-flight cloud sync task before scheduling the new ciphertext push.
                cloudSyncGeneration &+= 1
                pendingCloudRequest = nil
                pendingForceExpectedRemoteHash = nil
                pendingCloudResyncAfterTransfer = false
                pendingCloudSyncAfterMutation = false
                cloudSyncTask?.cancel()
                cloudSyncTask = nil
                isSyncingCloud = false

                eventLog.log("info", "已更换配置文件主密码（rev #\(envelope.revision)）")
                showRefreshNotice("主密码已更换")
                // Release mutation flag BEFORE scheduling iCloud push so the re-keyed ciphertext is actually pushed!
                isVaultMutationInProgress = false
                scheduleCloudPushIfEnabled()
                return nil
            } catch {
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
                if rolledBack && readURL != url {
                    AppConfig.lastSavedHash = prevHash
                }
                return rolledBack
                    ? "更换主密码写入失败，已回滚原文件：\(error.localizedDescription)"
                    : "更换主密码写入失败，且回滚原文件失败（请检查 \(url.path)）：\(error.localizedDescription)"
            }
        }
    }

    func disableEncryption(currentPassword: String, deleteCloudCopy: Bool) async -> String? {
        recordUserActivity()
        let url = AppConfig.configURL
        guard storageConfig.encryptionEnabled,
              !isLocked,
              pendingRelockReason == nil,
              ConfigVaultSession.shared.isUnlocked(for: url) else {
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        guard !isVaultMutationInProgress else { return "正在执行安全存储操作，请稍候" }
        guard !isTransferBusy else { return "正在执行转账，请稍后再关闭加密" }
        if let storageErr = guardStorageWritableForMutation(at: url) {
            return storageErr
        }
        let readURL = AppConfig.effectiveReadURL(for: url)
        let prevRawData: Data
        do {
            guard let existing = try AppConfig.readExistingData(at: readURL), !existing.isEmpty else {
                return "无法读取当前配置文件"
            }
            prevRawData = existing
        } catch {
            ConfigVaultSession.shared.lock()
            AppConfig.isLocked = true
            AppConfig.lockedEnvelopeInfo = nil
            reconcileExternalVaultLock(reason: "检测到配置文件无法读取或为无效符号链接，已锁定保护原文件")
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        let existingEnv: EncryptedConfigEnvelope
        do {
            existingEnv = try ConfigCrypto.inspectEnvelope(prevRawData)
        } catch {
            ConfigVaultSession.shared.lock()
            AppConfig.isLocked = true
            AppConfig.lockedEnvelopeInfo = nil
            reconcileExternalVaultLock(reason: "检测到配置文件格式不受支持或已损坏，已锁定保护原文件")
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        if ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: existingEnv) {
            ConfigVaultSession.shared.lock()
            AppConfig.isLocked = true
            AppConfig.lockedEnvelopeInfo = existingEnv
            reconcileExternalVaultLock(reason: "检测到配置文件主密码已在外部变更，请重新解锁")
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        if existingEnv.revision > ConfigVaultSession.shared.revision {
            return "检测到磁盘上的加密配置已被外部更新（rev #\(existingEnv.revision)），已中止关闭加密以防丢失钱包，请稍候或在设置中点击「从磁盘重载」"
        }
        let prevHash = AppConfig.hashOf(prevRawData)
        if let savedHash = AppConfig.lastSavedHash {
            guard AppConfig.hashMatches(prevHash, savedHash) else {
                return "检测到配置文件已在外部修改，已中止关闭加密以防丢失数据，请先在设置中点击「从磁盘重载」"
            }
        } else {
            return "检测到配置文件尚未完成重载校验，已中止关闭加密以防覆盖，请先在设置中点击「从磁盘重载」"
        }

        isVaultMutationInProgress = true
        defer { finishVaultMutationAndDrainPending() }

        let primaryPrevData: Data? = (readURL == url) ? prevRawData : nil
        // Snapshot wallets/config BEFORE awaiting PBKDF2 so no concurrent state change can empty it.
        var plainConfig = config.sanitized()
        plainConfig.settings.useKeychainForSecrets = false
        for i in plainConfig.wallets.indices {
            let resolved = WalletResolver.resolve(plainConfig.wallets[i], testnet: plainConfig.settings.testnet)
            if resolved.error == nil, !resolved.address.isEmpty {
                plainConfig.wallets[i].cachedAddress = resolved.address
            }
        }

        let verifyResult: Result<Void, Error> = await Task.detached(priority: .userInitiated) {
            do {
                var (oldPlain, _, keyBox, _) = try ConfigCrypto.decrypt(envelopeData: prevRawData, password: currentPassword)
                wipeDataBuffer(&oldPlain)
                keyBox.wipe()
                return .success(())
            } catch {
                return .failure(error)
            }
        }.value

        if case .failure(let err) = verifyResult {
            return err.localizedDescription
        }
        guard !isLocked, pendingRelockReason == nil, !isTransferBusy, storageConfig.encryptionEnabled else {
            return "配置状态在验证期间发生变化，已中止关闭加密"
        }
        let currentDiskHash: String?
        do {
            currentDiskHash = try AppConfig.readExistingData(at: readURL).map(AppConfig.hashOf)
        } catch {
            return "验证期间无法读取配置文件，已中止关闭加密以防覆盖：\(error.localizedDescription)"
        }
        guard currentDiskHash == prevHash else {
            return "配置文件在验证期间已被外部修改，已中止关闭加密以防覆盖"
        }
        if readURL != url {
            let primaryCurrent: Data?
            do {
                primaryCurrent = try AppConfig.readExistingData(at: url)
            } catch {
                return "验证期间目标配置路径变为不可读，已中止关闭加密以防覆盖：\(error.localizedDescription)"
            }
            guard primaryCurrent == nil else {
                return "验证期间目标路径已出现新的配置文件，已中止关闭加密以防覆盖"
            }
        }
        if case .failed(let storageErr) = StorageConfig.loadStrict(for: url) {
            return "存储元数据 storage.json 在验证期间变为不可读（\(storageErr.localizedDescription)），已中止关闭加密以防覆盖"
        }

        let prevStorage = storageConfig
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            var plainData = try encoder.encode(plainConfig)
            defer { wipeDataBuffer(&plainData) }
            try SecureFile.writeAtomic(plainData, to: url)
            guard AppConfig.verifyPlaintextReadback(expectedWallets: plainConfig.wallets, at: url) else {
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
                if rolledBack && readURL != url {
                    AppConfig.lastSavedHash = prevHash
                }
                return rolledBack
                    ? "明文回读自检未通过，已保留加密配置"
                    : "明文回读自检未通过，且回滚原加密文件失败，请立即检查 \(url.path)"
            }

            var newStorage = storageConfig
            newStorage.encryptionEnabled = false
            newStorage.iCloudSyncEnabled = false
            newStorage.rememberUnlockInKeychain = false
            newStorage.rememberedSalt = ""
            newStorage.rememberedIterations = 0
            newStorage.autoLockMinutes = 0
            newStorage.localAutoSweepGuardActive = false
            newStorage.lastSyncedRevision = 0
            newStorage.lastSyncedEnvelopeHash = ""
            newStorage.lastSyncedAt = ""
            // Persist storage.json BEFORE locking session so any storage write error rolls back cleanly.
            try newStorage.save(for: url)

            cloudSyncGeneration &+= 1
            pendingCloudRequest = nil
            pendingForceExpectedRemoteHash = nil
            pendingCloudResyncAfterTransfer = false
            pendingCloudSyncAfterMutation = false
            let inFlightSync = cloudSyncTask
            cloudSyncTask?.cancel()
            cloudSyncTask = nil
            isSyncingCloud = false

            stopCloudWatcher()
            stopIdleAutoLockTimer()
            ConfigVaultSession.shared.lock()
            if !ConfigCrypto.clearRememberedUnlockKey(configURL: url) {
                eventLog.log("warn", "明文配置已恢复，但清理钥匙串中的旧解锁密钥失败")
            }
            let prevStorageErr = AppConfig.lastStorageError
            AppConfig.lastSavedHash = AppConfig.hashOf(plainData)
            AppConfig.isLocked = false
            AppConfig.lockedEnvelopeInfo = nil
            AppConfig.lastStorageError = nil
            if let prevStorageErr {
                if AppConfig.lastLoadError == prevStorageErr { AppConfig.lastLoadError = nil }
                if configLoadError == prevStorageErr { configLoadError = nil }
            }
            lastSaveError = nil

            storageConfig = newStorage
            localAutoSweepGuardActive = false
            engine.suppressAutoSweepLocally = false
            pendingCloudConflict = nil
            cloudSyncStatusText = nil
            cloudSyncError = nil

            // Update live config & engine BEFORE awaiting potentially slow iCloud deletion
            // so background engine ticks during deletion never get overwritten by stale plainConfig.
            config = plainConfig
            rearmConfigWatcherIfEffectivePathChanged()
            engine.refreshConfig(plainConfig)

            if deleteCloudCopy {
                // Drain any in-flight detached push BEFORE deleting the cloud copy (including evicted .icloud placeholders).
                await inFlightSync?.value
                let delErr = await Task.detached(priority: .utility) {
                    CloudSyncService.deleteCloudCopy(for: prevStorage)
                }.value
                if let delErr {
                    eventLog.log("warn", "明文配置已恢复，但删除 iCloud Drive 云端副本失败：\(delErr)")
                    showRefreshNotice("已恢复明文，但删除 iCloud 云端副本失败")
                    return nil
                }
            }

            eventLog.log("info", "已关闭本地配置加密并恢复明文保存（iCloud 同步已自动关闭）")
            showRefreshNotice("已关闭加密，恢复明文配置")
            return nil
        } catch {
            let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
            if rolledBack && readURL != url {
                AppConfig.lastSavedHash = prevHash
            }
            return rolledBack
                ? "恢复明文保存失败，已回滚加密文件：\(error.localizedDescription)"
                : "恢复明文保存失败，且回滚加密文件失败（请检查 \(url.path)）：\(error.localizedDescription)"
        }
    }

    /// Guards `storage.json` mutations so a corrupt, dangling-symlink, or `chmod 000` `storage.json`
    /// is NEVER overwritten with a synthetic fallback `StorageConfig`, and automatically reloads the
    /// real on-disk `StorageConfig` if a previously failed `storage.json` was repaired by the user.
    private func guardStorageWritableForMutation(at url: URL = AppConfig.configURL) -> String? {
        switch StorageConfig.loadStrict(for: url) {
        case .failed(let storageErr):
            let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已中止修改以防覆盖原文件。"
            let prevStorageErr = AppConfig.lastStorageError
            if AppConfig.lastLoadError == nil || AppConfig.lastLoadError == prevStorageErr {
                AppConfig.lastLoadError = sMsg
            }
            if configLoadError == nil || configLoadError == prevStorageErr {
                configLoadError = sMsg
            }
            AppConfig.lastStorageError = sMsg
            eventLog.log("error", sMsg)
            return sMsg
        case .loaded(let diskStorage) where diskStorage.encryptionEnabled && !storageConfig.encryptionEnabled && !ConfigVaultSession.shared.isUnlocked(for: url):
            let sMsg = "检测到 storage.json 标记为加密模式，但当前配置文件为明文。请在设置中点击「从磁盘重载」同步存储状态后再修改。"
            let prevStorageErr = AppConfig.lastStorageError
            if AppConfig.lastLoadError == nil || AppConfig.lastLoadError == prevStorageErr {
                AppConfig.lastLoadError = sMsg
            }
            if configLoadError == nil || configLoadError == prevStorageErr {
                configLoadError = sMsg
            }
            AppConfig.lastStorageError = sMsg
            eventLog.log("error", sMsg)
            return sMsg
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageError {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            if isLocked || pendingRelockReason != nil {
                return ConfigCryptoError.vaultLocked.localizedDescription
            }
            return nil
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageError {
                AppConfig.lastStorageError = nil
                if AppConfig.lastLoadError == prevStorageErr { AppConfig.lastLoadError = nil }
                if configLoadError == prevStorageErr { configLoadError = nil }
            }
            return nil
        }
    }

    @discardableResult
    func setRememberUnlockInKeychain(_ enabled: Bool) -> String? {
        recordUserActivity()
        guard storageConfig.encryptionEnabled, !isLocked, pendingRelockReason == nil, ConfigVaultSession.shared.isUnlocked else {
            return "请先解锁加密配置"
        }
        let url = AppConfig.configURL
        if let storageErr = guardStorageWritableForMutation(at: url) { return storageErr }
        var updated = storageConfig
        if enabled {
            guard let exported = ConfigVaultSession.shared.exportKeyForKeychain() else {
                return "当前会话未就绪，请重新解锁后再试"
            }
            defer { exported.keyBox.wipe() }
            guard ConfigCrypto.storeRememberedUnlockKey(
                keyBox: exported.keyBox,
                salt: exported.salt,
                iterations: exported.iterations,
                configURL: url
            ) else {
                return "写入 macOS 钥匙串失败，请检查钥匙串权限"
            }
            updated.rememberUnlockInKeychain = true
            updated.rememberedSalt = exported.salt.base64EncodedString()
            updated.rememberedIterations = exported.iterations
            do {
                try updated.save(for: url)
                storageConfig = updated
                return nil
            } catch {
                _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                return "保存存储配置失败：\(error.localizedDescription)"
            }
        } else {
            guard ConfigCrypto.clearRememberedUnlockKey(configURL: url) else {
                return "从 macOS 钥匙串删除解锁密钥失败，请先解锁系统钥匙串后重试"
            }
            updated.rememberUnlockInKeychain = false
            updated.rememberedSalt = ""
            updated.rememberedIterations = 0
            do {
                try updated.save(for: url)
                storageConfig = updated
                return nil
            } catch {
                return "保存存储配置失败：\(error.localizedDescription)"
            }
        }
    }

    func setAutoLockMinutes(_ minutes: Int) {
        recordUserActivity()
        guard storageConfig.encryptionEnabled, !isLocked, pendingRelockReason == nil, ConfigVaultSession.shared.isUnlocked else { return }
        if guardStorageWritableForMutation() != nil {
            if !isLocked && pendingRelockReason == nil {
                showRefreshNotice("storage.json 异常，已中止修改自动锁定")
            }
            return
        }
        var updated = storageConfig
        updated.autoLockMinutes = max(0, minutes)
        try? updated.save()
        storageConfig = updated
        restartIdleAutoLockTimer()
    }

    private func restartIdleAutoLockTimer(resetActivity: Bool = true) {
        stopIdleAutoLockTimer()
        let minutes = storageConfig.autoLockMinutes
        guard storageConfig.encryptionEnabled, !isLocked, minutes > 0 else { return }
        if resetActivity {
            lastUserActivityAt = Date()
        }
        idleAutoLockTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled, let self else { break }
                guard self.storageConfig.encryptionEnabled, !self.isLocked, self.storageConfig.autoLockMinutes > 0 else {
                    break
                }
                if self.enforceIdleAutoLockIfExpired() {
                    break
                }
            }
        }
    }

    private func stopIdleAutoLockTimer() {
        idleAutoLockTask?.cancel()
        idleAutoLockTask = nil
    }

    // MARK: - iCloud Drive Encrypted Sync (Serialized Coordinator)

    func setICloudSyncEnabled(_ enabled: Bool) async -> String? {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else {
            return ConfigCryptoError.vaultLocked.localizedDescription
        }
        if let storageErr = guardStorageWritableForMutation() {
            return storageErr
        }
        if enabled {
            guard storageConfig.encryptionEnabled, !isLocked, ConfigVaultSession.shared.isUnlocked else {
                return "出于安全要求，开启 iCloud 同步前必须先启用并解锁本地配置加密"
            }
            guard CloudSyncService.syncFileURL(for: storageConfig) != nil else {
                return "未检测到 iCloud Drive 目录（请在 macOS 系统设置登录并开启 iCloud 云盘，或点击「选择目录…」手动指定）"
            }
            var updated = storageConfig
            updated.iCloudSyncEnabled = true
            do {
                try updated.save()
                storageConfig = updated
            } catch {
                return "保存同步设置失败：\(error.localizedDescription)"
            }
            startCloudWatcher()
            await syncWithICloudNow()
            // Sync errors are already shown cleanly via `model.cloudSyncError` (avoid duplicating into `storageNotice`).
            return nil
        } else {
            cloudSyncGeneration &+= 1
            pendingCloudRequest = nil
            pendingForceExpectedRemoteHash = nil
            pendingCloudResyncAfterTransfer = false
            pendingCloudSyncAfterMutation = false
            cloudSyncTask?.cancel()
            cloudSyncTask = nil
            isSyncingCloud = false
            stopCloudWatcher()
            var updated = storageConfig
            updated.iCloudSyncEnabled = false
            try? updated.save()
            storageConfig = updated
            pendingCloudConflict = nil
            cloudSyncError = nil
            cloudSyncStatusText = nil
            eventLog.log("info", "已关闭 iCloud Drive 加密同步（本地加密配置保留不变）")
            return nil
        }
    }

    func chooseCustomICloudDirectory(completion: @escaping @MainActor (String?) -> Void) {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else {
            completion("请先解锁加密配置后再修改同步目录")
            return
        }
        chooseDirectoryPanel { [weak self] url in
            guard let self,
                  !self.enforceIdleAutoLockIfExpired(),
                  !self.isLocked,
                  self.pendingRelockReason == nil else {
                completion(nil)
                return
            }
            guard let url else {
                completion(nil)
                return
            }
            let validated = CloudSyncService.validateCustomDirectoryPath(url.path)
            if let pathErr = validated.error {
                completion(pathErr)
                return
            }
            if let storageErr = self.guardStorageWritableForMutation() {
                completion((self.isLocked || self.pendingRelockReason != nil) ? nil : storageErr)
                return
            }
            self.cloudSyncGeneration &+= 1
            self.pendingCloudRequest = nil
            self.pendingForceExpectedRemoteHash = nil
            self.cloudSyncTask?.cancel()
            self.cloudSyncTask = nil
            self.isSyncingCloud = false
            self.pendingCloudConflict = nil
            self.cloudSyncError = nil

            var updated = self.storageConfig
            updated.customICloudDirectoryPath = url.path
            updated.lastSyncedRevision = 0
            updated.lastSyncedEnvelopeHash = ""
            updated.lastSyncedAt = ""
            do {
                try updated.save()
                self.storageConfig = updated
                if updated.iCloudSyncEnabled && updated.encryptionEnabled && !self.isLocked {
                    self.startCloudWatcher()
                    self.enqueueCloudSync(.pullOrPush)
                }
                completion(nil)
            } catch {
                completion("保存同步目录失败：\(error.localizedDescription)")
            }
        }
    }

    func resetCustomICloudDirectory() {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        if guardStorageWritableForMutation() != nil {
            if !isLocked && pendingRelockReason == nil {
                showRefreshNotice("storage.json 异常，已中止修改同步目录")
            }
            return
        }
        cloudSyncGeneration &+= 1
        pendingCloudRequest = nil
        pendingForceExpectedRemoteHash = nil
        pendingCloudResyncAfterTransfer = false
        pendingCloudSyncAfterMutation = false
        cloudSyncTask?.cancel()
        cloudSyncTask = nil
        isSyncingCloud = false
        pendingCloudConflict = nil
        cloudSyncError = nil

        var updated = storageConfig
        updated.customICloudDirectoryPath = ""
        updated.lastSyncedRevision = 0
        updated.lastSyncedEnvelopeHash = ""
        updated.lastSyncedAt = ""
        try? updated.save()
        storageConfig = updated
        if updated.iCloudSyncEnabled && updated.encryptionEnabled && !isLocked {
            startCloudWatcher()
            enqueueCloudSync(.pullOrPush)
        }
    }

    func revealCloudFolderInFinder() {
        guard let dir = CloudSyncService.syncDirectoryURL(for: storageConfig) else { return }
        if let file = CloudSyncService.syncFileURL(for: storageConfig),
           FileManager.default.fileExists(atPath: file.path) {
            NSWorkspace.shared.activateFileViewerSelecting([file])
        } else {
            NSWorkspace.shared.open(dir)
        }
    }

    func approveLocalAutoSweepAfterSync() {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        if guardStorageWritableForMutation() != nil {
            if !isLocked && pendingRelockReason == nil {
                showRefreshNotice("storage.json 损坏或无法读取，请先修复后再恢复本机自动转账")
            }
            return
        }
        clearLocalAutoSweepGuard()
        eventLog.log("info", "已在本机确认允许自动转账总开关生效")
        showRefreshNotice("已恢复本机自动转账总开关")
        engine.refreshConfig(config)
    }

    private func clearLocalAutoSweepGuard() {
        guard localAutoSweepGuardActive else { return }
        guard guardStorageWritableForMutation() == nil else { return }
        localAutoSweepGuardActive = false
        engine.suppressAutoSweepLocally = false
        var updated = storageConfig
        updated.localAutoSweepGuardActive = false
        try? updated.save()
        storageConfig = updated
    }

    private func scheduleCloudPushIfEnabled() {
        enqueueCloudSync(.push)
    }

    private func enqueueCloudSync(_ request: CloudSyncRequest) {
        guard storageConfig.iCloudSyncEnabled,
              storageConfig.encryptionEnabled,
              !isLocked,
              pendingRelockReason == nil,
              ConfigVaultSession.shared.isUnlocked else { return }
        if isVaultMutationInProgress {
            pendingCloudSyncAfterMutation = true
            return
        }
        if cloudSyncTask != nil {
            if let existing = pendingCloudRequest {
                if request.rawValue > existing.rawValue {
                    pendingCloudRequest = request
                }
            } else {
                pendingCloudRequest = request
            }
            return
        }
        let myGen = cloudSyncGeneration
        cloudSyncTaskGeneration = myGen
        cloudSyncTask = Task { [weak self] in
            await self?.runCloudSyncLoop(initial: request, generation: myGen)
        }
    }

    /// Awaits any in-flight or queued iCloud push (used by headless `--tick`/`--sweep` before `exit`).
    func flushPendingCloudPush() async {
        await cloudSyncTask?.value
    }

    func syncWithICloudNow() async {
        recordUserActivity()
        guard storageConfig.iCloudSyncEnabled,
              storageConfig.encryptionEnabled,
              !isLocked,
              pendingRelockReason == nil,
              !isVaultMutationInProgress else { return }
        enqueueCloudSync(.pullOrPush)
        await cloudSyncTask?.value
    }

    private func runCloudSyncLoop(initial: CloudSyncRequest, generation myGen: UInt64) async {
        // Bail out BEFORE flipping `isSyncingCloud = true` if superseded/cancelled prior to starting
        // (prevents a lower-priority cancelled task from stranding `isSyncingCloud == true`).
        guard myGen == cloudSyncGeneration, cloudSyncTaskGeneration == myGen, !Task.isCancelled else {
            return
        }
        var nextRequest: CloudSyncRequest? = initial
        isSyncingCloud = true
        defer {
            // Only the CURRENT generation may clear task/sync state so a superseded detached task
            // returning late can NEVER clobber a newer generation's cloudSyncTask or pendingCloudRequest!
            if cloudSyncTaskGeneration == myGen {
                isSyncingCloud = false
                cloudSyncTask = nil
            }
        }

        while let request = nextRequest, !Task.isCancelled {
            nextRequest = nil
            guard myGen == cloudSyncGeneration,
                  storageConfig.iCloudSyncEnabled,
                  storageConfig.encryptionEnabled,
                  !isLocked,
                  pendingRelockReason == nil,
                  ConfigVaultSession.shared.isUnlocked else {
                break
            }
            if isVaultMutationInProgress {
                pendingCloudSyncAfterMutation = true
                pendingCloudRequest = nil
                pendingForceExpectedRemoteHash = nil
                break
            }

            switch request {
            case .push:
                await performSinglePush(forceOverwrite: false, generation: myGen)
            case .forceOverwritePush:
                await performSinglePush(forceOverwrite: true, generation: myGen)
            case .pullOrPush:
                await performSinglePullOrPush(generation: myGen)
            }

            guard myGen == cloudSyncGeneration else { break }
            if isLocked || pendingRelockReason != nil || !storageConfig.iCloudSyncEnabled || !storageConfig.encryptionEnabled {
                pendingCloudRequest = nil
                pendingForceExpectedRemoteHash = nil
                break
            }
            if let queued = pendingCloudRequest {
                pendingCloudRequest = nil
                nextRequest = queued
            }
        }
    }

    /// Persists updated cloud-sync metadata (`lastSynced*` / `localAutoSweepGuardActive`) WITHOUT
    /// clobbering a corrupt/dangling/`chmod 000` `storage.json` or overwriting concurrent disk edits.
    private func persistCloudSyncStorageMetadata(
        revision: Int,
        envelopeHash: String,
        syncedAt: String?,
        setLocalAutoSweepGuard: Bool = false,
        at url: URL = AppConfig.configURL
    ) {
        switch StorageConfig.loadStrict(for: url) {
        case .failed(let storageErr):
            let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已保留原文件未覆盖。"
            let prevStorageErr = AppConfig.lastStorageError
            if AppConfig.lastLoadError == nil || AppConfig.lastLoadError == prevStorageErr {
                AppConfig.lastLoadError = sMsg
            }
            if configLoadError == nil || configLoadError == prevStorageErr {
                configLoadError = sMsg
            }
            AppConfig.lastStorageError = sMsg
            eventLog.log("error", sMsg)
        case .loaded(var diskStorage):
            diskStorage.encryptionEnabled = true
            diskStorage.lastSyncedRevision = revision
            diskStorage.lastSyncedEnvelopeHash = envelopeHash
            if let syncedAt { diskStorage.lastSyncedAt = syncedAt }
            if setLocalAutoSweepGuard { diskStorage.localAutoSweepGuardActive = true }
            try? diskStorage.save(for: url)
            storageConfig = diskStorage
            localAutoSweepGuardActive = diskStorage.localAutoSweepGuardActive
            engine.setSuppressAutoSweepLocally(localAutoSweepGuardActive, recordPendingReset: false)
        case .notFound:
            var updated = storageConfig
            updated.encryptionEnabled = true
            updated.lastSyncedRevision = revision
            updated.lastSyncedEnvelopeHash = envelopeHash
            if let syncedAt { updated.lastSyncedAt = syncedAt }
            if setLocalAutoSweepGuard { updated.localAutoSweepGuardActive = true }
            try? updated.save(for: url)
            storageConfig = updated
        }
    }

    /// Validates live `storage.json` before cloud push/pull operations so we NEVER push or pull
    /// when `storage.json` is `.failed` (and adopt any repaired `storage.json` beforehand).
    private func checkStorageHealthyForCloudSync(at url: URL) -> Bool {
        switch StorageConfig.loadStrict(for: url) {
        case .failed(let storageErr):
            let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已暂停 iCloud 同步以防状态不一致。"
            let prevStorageErr = AppConfig.lastStorageError
            if AppConfig.lastLoadError == nil || AppConfig.lastLoadError == prevStorageErr {
                AppConfig.lastLoadError = sMsg
            }
            if configLoadError == nil || configLoadError == prevStorageErr {
                configLoadError = sMsg
            }
            AppConfig.lastStorageError = sMsg
            cloudSyncError = sMsg
            eventLog.log("error", sMsg)
            return false
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageError {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            return storageConfig.iCloudSyncEnabled && storageConfig.encryptionEnabled && !isLocked && pendingRelockReason == nil
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageError {
                AppConfig.lastStorageError = nil
                if AppConfig.lastLoadError == prevStorageErr { AppConfig.lastLoadError = nil }
                if configLoadError == prevStorageErr { configLoadError = nil }
            }
            return storageConfig.iCloudSyncEnabled && storageConfig.encryptionEnabled && !isLocked && pendingRelockReason == nil
        }
    }

    private func performSinglePush(forceOverwrite: Bool, generation: UInt64) async {
        let localURL = AppConfig.configURL
        guard checkStorageHealthyForCloudSync(at: localURL) else { return }
        let readURL = AppConfig.effectiveReadURL(for: localURL)
        guard let localData = try? Data(contentsOf: readURL) else { return }
        let localHashBefore = AppConfig.hashOf(localData)
        let storageSnapshot = storageConfig
        let expectedRemoteHash = forceOverwrite ? pendingForceExpectedRemoteHash : nil
        if forceOverwrite {
            pendingForceExpectedRemoteHash = nil
        }
        let result = await Task.detached(priority: .utility) {
            CloudSyncService.push(
                localEnvelopeData: localData,
                storage: storageSnapshot,
                forceOverwrite: forceOverwrite,
                expectedRemoteHash: expectedRemoteHash
            )
        }.value

        guard generation == cloudSyncGeneration,
              !isLocked,
              storageConfig.iCloudSyncEnabled,
              storageConfig.encryptionEnabled else { return }
        if isVaultMutationInProgress {
            pendingCloudSyncAfterMutation = true
            return
        }

        switch result {
        case .pushed(let rev, let hash, let syncedAt):
            persistCloudSyncStorageMetadata(revision: rev, envelopeHash: hash, syncedAt: syncedAt, at: localURL)
            pendingCloudConflict = nil
            cloudSyncError = nil
            cloudSyncStatusText = "已同步至 iCloud（rev #\(rev)）"
            // If another local write occurred while we were pushing, queue a follow-up push.
            if pendingRelockReason == nil {
                let currentReadURL = AppConfig.effectiveReadURL(for: localURL)
                if let currentData = try? Data(contentsOf: currentReadURL),
                   AppConfig.hashOf(currentData) != localHashBefore {
                    if pendingCloudRequest == nil {
                        pendingCloudRequest = .push
                    }
                }
            }
        case .unchanged:
            pendingCloudConflict = nil
            cloudSyncError = nil
            // Keep in-memory & on-disk sync baseline aligned (e.g. after CLI.generate --save pushed while GUI ran).
            if let env = try? ConfigCrypto.inspectEnvelope(localData) {
                if storageConfig.lastSyncedRevision != env.revision || storageConfig.lastSyncedEnvelopeHash != localHashBefore {
                    persistCloudSyncStorageMetadata(revision: env.revision, envelopeHash: localHashBefore, syncedAt: nil, at: localURL)
                }
                cloudSyncStatusText = "已与 iCloud 同步（rev #\(env.revision)）"
            } else {
                cloudSyncStatusText = "已与 iCloud 同步"
            }
        case .downloadingPlaceholder:
            cloudSyncStatusText = "等待 iCloud 下载云端配置…"
            cloudSyncError = "iCloud 云端配置尚未下载到本地，已暂停推送以防覆盖"
        case .conflict(let info):
            pendingCloudConflict = info
            cloudSyncError = "检测到另一台设备或外部操作修改了 iCloud 配置（本地 rev #\(info.localRevision) vs 云端 rev #\(info.remoteRevision)），请选择保留版本"
            eventLog.log("warn", cloudSyncError!)
        case .unavailable(let msg), .failed(let msg):
            cloudSyncError = msg
            eventLog.log("warn", "iCloud 同步提示：\(msg)")
        }
    }

    private func performSinglePullOrPush(generation: UInt64) async {
        let localURL = AppConfig.configURL
        guard !enforceIdleAutoLockIfExpired(), !isLocked, pendingRelockReason == nil else { return }
        guard checkStorageHealthyForCloudSync(at: localURL) else { return }
        let readURL = AppConfig.effectiveReadURL(for: localURL)
        let localData: Data?
        do {
            localData = try AppConfig.readExistingData(at: readURL)
        } catch {
            cloudSyncError = "读取本地配置文件失败，已暂停自动拉取以防覆盖：\(error.localizedDescription)"
            eventLog.log("error", cloudSyncError!)
            return
        }
        let localHashBefore = localData.map(AppConfig.hashOf)
        let storageSnapshot = storageConfig
        let pullRes = await Task.detached(priority: .utility) {
            CloudSyncService.pull(localConfigData: localData, storage: storageSnapshot)
        }.value

        guard generation == cloudSyncGeneration,
              !enforceIdleAutoLockIfExpired(),
              !isLocked,
              pendingRelockReason == nil,
              storageConfig.iCloudSyncEnabled,
              storageConfig.encryptionEnabled else { return }
        if isVaultMutationInProgress {
            pendingCloudSyncAfterMutation = true
            return
        }

        // If local config.json changed while pull was running, discard stale pull decision and re-evaluate
        // WITHOUT downgrading a queued higher-priority `.forceOverwritePush`!
        let currentLocalHash: String?
        do {
            currentLocalHash = try AppConfig.readExistingData(at: readURL).map(AppConfig.hashOf)
        } catch {
            cloudSyncError = "拉取校验时读取本地配置文件失败，已中止覆盖：\(error.localizedDescription)"
            eventLog.log("error", cloudSyncError!)
            return
        }
        var localChanged = (currentLocalHash != localHashBefore)
        if !localChanged && readURL != localURL {
            do {
                if try AppConfig.readExistingData(at: localURL) != nil {
                    localChanged = true
                }
            } catch {
                cloudSyncError = "拉取校验时目标配置路径不可读，已中止覆盖：\(error.localizedDescription)"
                eventLog.log("error", cloudSyncError!)
                return
            }
        }
        if localChanged {
            if let existing = pendingCloudRequest {
                if CloudSyncRequest.pullOrPush.rawValue > existing.rawValue {
                    pendingCloudRequest = .pullOrPush
                }
            } else {
                pendingCloudRequest = .pullOrPush
            }
            return
        }

        switch pullRes {
        case .upToDate:
            pendingCloudConflict = nil
            cloudSyncError = nil
            if let localData, let env = try? ConfigCrypto.inspectEnvelope(localData) {
                let hash = AppConfig.hashOf(localData)
                // Only write storage.json when revision/hash actually changed (prevents self-watcher loops).
                if storageConfig.lastSyncedRevision != env.revision || storageConfig.lastSyncedEnvelopeHash != hash {
                    persistCloudSyncStorageMetadata(revision: env.revision, envelopeHash: hash, syncedAt: nil, at: localURL)
                }
                cloudSyncStatusText = "已与 iCloud 同步（rev #\(env.revision)）"
            } else {
                cloudSyncStatusText = "已与 iCloud 同步"
            }
        case .noRemoteFile, .localAhead:
            await performSinglePush(forceOverwrite: false, generation: generation)
        case .downloadingPlaceholder:
            cloudSyncStatusText = "正在从 iCloud 下载配置…"
            cloudSyncError = "云端文件处于 iCloud 占位态，已触发下载，请稍候重试"
        case .conflict(let info):
            pendingCloudConflict = info
            cloudSyncError = "检测到本地（rev #\(info.localRevision)）与 iCloud（rev #\(info.remoteRevision)）存在并发修改冲突"
            eventLog.log("warn", cloudSyncError!)
        case .unavailable(let msg), .failed(let msg):
            cloudSyncError = msg
            eventLog.log("warn", "iCloud 拉取失败：\(msg)")
        case .pulled(let envelope, let remoteData, let remoteHash, let fromDifferentDevice):
            _ = applyPulledCloudEnvelope(
                envelope: envelope,
                remoteData: remoteData,
                remoteHash: remoteHash,
                fromDifferentDevice: fromDifferentDevice,
                backupLocalFirst: false
            )
        }
    }

    /// True when the pending iCloud conflict envelope uses a different salt/iterations from the
    /// active unlocked session and therefore requires explicit master-password authentication.
    var conflictRequiresRemotePassword: Bool {
        guard let conflict = pendingCloudConflict,
              let env = try? ConfigCrypto.inspectEnvelope(conflict.remoteData) else {
            return false
        }
        return ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: env)
    }

    /// Authenticates a rekeyed / foreign-salt iCloud conflict envelope with `password` BEFORE
    /// touching local `config.json` or Keychain credentials.
    func resolveCloudConflictWithRemotePassword(password: String) async -> String? {
        recordUserActivity()
        guard let conflict = pendingCloudConflict else { return nil }
        guard !password.isEmpty else { return "请输入云端加密配置的主密码" }
        guard !isLocked, pendingRelockReason == nil, !isVaultMutationInProgress, ConfigVaultSession.shared.isUnlocked else {
            return "当前处于锁定或安全存储变更状态，请稍后再处理冲突"
        }
        guard !isTransferBusy else {
            return "正在执行转账，请等待转账完成后再处理同步冲突"
        }
        if let storageErr = guardStorageWritableForMutation(at: AppConfig.configURL) {
            return storageErr
        }
        isVaultMutationInProgress = true
        let startEpoch = vaultLifecycleEpoch
        defer { finishVaultMutationAndDrainPending() }

        let remoteData = conflict.remoteData
        let decResult: Result<(AppConfig, EncryptedConfigEnvelope, SecureKeyBox, Data), Error> = await Task.detached(priority: .userInitiated) {
            do {
                var (plain, env, keyBox, salt) = try ConfigCrypto.decrypt(envelopeData: remoteData, password: password)
                defer { wipeDataBuffer(&plain) }
                do {
                    let decoded = try JSONDecoder().decode(AppConfig.self, from: plain).sanitized()
                    return .success((decoded, env, keyBox, salt))
                } catch {
                    keyBox.wipe()
                    throw error
                }
            } catch {
                return .failure(error)
            }
        }.value

        switch decResult {
        case .failure(let err):
            return err.localizedDescription
        case .success(let (decoded, env, keyBox, salt)):
            defer { keyBox.wipe() }
            guard vaultLifecycleEpoch == startEpoch, !isLocked, pendingRelockReason == nil, !isTransferBusy else {
                return "系统在验证期间已休眠、锁定或开始转账，已中止覆盖本机配置"
            }
            let localURL = AppConfig.configURL
            let readURL = AppConfig.effectiveReadURL(for: localURL)
            let prevSavedHash = AppConfig.lastSavedHash
            let prevLocalData: Data?
            do {
                prevLocalData = try AppConfig.readExistingData(at: readURL)
            } catch {
                return "无法读取本机配置文件，已取消覆盖：\(error.localizedDescription)"
            }
            let primaryPrevData: Data? = (readURL == localURL) ? prevLocalData : nil
            var updatedStorage: StorageConfig
            switch StorageConfig.loadStrict(for: localURL) {
            case .failed(let storageErr):
                return "存储元数据 storage.json 在验证期间变为不可读（\(storageErr.localizedDescription)），已中止覆盖本机配置"
            case .loaded(let diskStorage):
                updatedStorage = diskStorage
            case .notFound:
                updatedStorage = storageConfig
            }
            updatedStorage.encryptionEnabled = true
            if let oldLocal = prevLocalData, !oldLocal.isEmpty {
                guard CloudSyncService.saveConflictBackup(oldLocal, in: localURL.deletingLastPathComponent(), label: "pre-rekey") != nil else {
                    return "本机旧配置备份写入失败，已取消覆盖以防数据丢失"
                }
            }
            let remoteHash = AppConfig.hashOf(remoteData)
            let fromDifferentDevice = env.deviceID != updatedStorage.deviceID
            updatedStorage.lastSyncedRevision = env.revision
            updatedStorage.lastSyncedEnvelopeHash = remoteHash
            updatedStorage.lastSyncedAt = ISO8601DateFormatter().string(from: Date())
            if fromDifferentDevice && decoded.settings.autoSweepMaster {
                updatedStorage.localAutoSweepGuardActive = true
            }
            do {
                // Persist config.json AND storage.json BEFORE touching Keychain so a storage write failure
                // rolls back cleanly without corrupting biometric unlock credentials!
                try SecureFile.writeAtomic(remoteData, to: localURL)
                try updatedStorage.save(for: localURL)

                if updatedStorage.rememberUnlockInKeychain {
                    if ConfigCrypto.storeRememberedUnlockKey(
                        keyBox: keyBox,
                        salt: salt,
                        iterations: env.iterations,
                        configURL: localURL
                    ) {
                        updatedStorage.rememberedSalt = salt.base64EncodedString()
                        updatedStorage.rememberedIterations = env.iterations
                    } else {
                        _ = ConfigCrypto.clearRememberedUnlockKey(configURL: localURL)
                        updatedStorage.rememberUnlockInKeychain = false
                        updatedStorage.rememberedSalt = ""
                        updatedStorage.rememberedIterations = 0
                    }
                    try? updatedStorage.save(for: localURL)
                } else {
                    _ = ConfigCrypto.clearRememberedUnlockKey(configURL: localURL)
                    if !updatedStorage.rememberedSalt.isEmpty || updatedStorage.rememberedIterations != 0 {
                        updatedStorage.rememberedSalt = ""
                        updatedStorage.rememberedIterations = 0
                        try? updatedStorage.save(for: localURL)
                    }
                }

                // Invalidate any pre-rekey in-flight cloud sync task before activating the adopted remote vault.
                cloudSyncGeneration &+= 1
                pendingCloudRequest = nil
                pendingForceExpectedRemoteHash = nil
                pendingCloudResyncAfterTransfer = false
                pendingCloudSyncAfterMutation = false
                cloudSyncTask?.cancel()
                cloudSyncTask = nil
                isSyncingCloud = false

                ConfigVaultSession.shared.activate(
                    keyBox: keyBox,
                    salt: salt,
                    iterations: env.iterations,
                    revision: env.revision,
                    configURL: localURL
                )
                AppConfig.lastSavedHash = remoteHash
                AppConfig.lastLoadError = nil
                AppConfig.lastKeychainError = nil
                AppConfig.lastStorageError = nil
                configLoadError = nil
                lastSaveError = nil
                storageConfig = updatedStorage
                localAutoSweepGuardActive = updatedStorage.localAutoSweepGuardActive
                engine.suppressAutoSweepLocally = localAutoSweepGuardActive
                restartIdleAutoLockTimer(resetActivity: false)
                pendingCloudConflict = nil
                cloudSyncError = nil
                cloudSyncStatusText = "已验证并同步 iCloud 配置（rev #\(env.revision)）"
                config = decoded
                cloudPullEpoch &+= 1
                rearmConfigWatcherIfEffectivePathChanged()
                engine.refreshConfig(decoded)
                eventLog.log("info", "已验证新主密码并采用 iCloud 云端加密配置（rev #\(env.revision)）")
                showRefreshNotice("已采用验证通过的 iCloud 配置")
                return nil
            } catch {
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: localURL)
                if rolledBack && readURL != localURL {
                    AppConfig.lastSavedHash = prevSavedHash
                }
                return rolledBack
                    ? "采用云端配置失败，已回滚本机文件：\(error.localizedDescription)"
                    : "采用云端配置失败且回滚失败（请检查 \(localURL.path)）：\(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    func resolveCloudConflict(useRemote: Bool) -> String? {
        recordUserActivity()
        guard let conflict = pendingCloudConflict else { return nil }
        guard !isLocked, pendingRelockReason == nil, !isVaultMutationInProgress, ConfigVaultSession.shared.isUnlocked else {
            return "当前处于锁定或安全存储变更状态，请稍后再处理冲突"
        }
        guard !isTransferBusy else {
            return "正在执行转账，请等待转账完成后再处理同步冲突"
        }
        if let storageErr = guardStorageWritableForMutation(at: AppConfig.configURL) {
            if !isLocked && pendingRelockReason == nil {
                cloudSyncError = storageErr
            }
            return storageErr
        }
        if useRemote {
            guard let env = try? ConfigCrypto.inspectEnvelope(conflict.remoteData) else {
                return "云端冲突配置文件格式无效，无法应用"
            }
            let err = applyPulledCloudEnvelope(
                envelope: env,
                remoteData: conflict.remoteData,
                remoteHash: AppConfig.hashOf(conflict.remoteData),
                fromDifferentDevice: env.deviceID != storageConfig.deviceID,
                backupLocalFirst: true
            )
            if err == nil {
                cloudSyncGeneration &+= 1
                pendingCloudRequest = nil
                pendingForceExpectedRemoteHash = nil
                pendingCloudResyncAfterTransfer = false
                pendingCloudSyncAfterMutation = false
                cloudSyncTask?.cancel()
                cloudSyncTask = nil
                isSyncingCloud = false
            }
            return err
        } else {
            // Fail-closed live on-disk config.json check BEFORE sealing & overwriting (matching AppConfig.save()):
            // never clobber a dangling symlink, chmod 000 file, corrupt/v2/plaintext file, salt-rotated file,
            // or higher-revision envelope written externally (e.g. CLI generate --save).
            let localURL = AppConfig.configURL
            let readURL = AppConfig.effectiveReadURL(for: localURL)
            let existingData: Data?
            do {
                existingData = try AppConfig.readExistingData(at: readURL)
            } catch {
                ConfigVaultSession.shared.lock()
                AppConfig.isLocked = true
                AppConfig.lockedEnvelopeInfo = nil
                reconcileExternalVaultLock(reason: "检测到配置文件无法读取或为无效符号链接，已锁定保护原文件")
                return ConfigCryptoError.vaultLocked.localizedDescription
            }
            if let existingData, !existingData.isEmpty {
                let existingEnv: EncryptedConfigEnvelope
                do {
                    existingEnv = try ConfigCrypto.inspectEnvelope(existingData)
                } catch {
                    ConfigVaultSession.shared.lock()
                    AppConfig.isLocked = true
                    AppConfig.lockedEnvelopeInfo = nil
                    reconcileExternalVaultLock(reason: "检测到配置文件格式不受支持或已损坏，已锁定保护原文件")
                    return ConfigCryptoError.vaultLocked.localizedDescription
                }
                if ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: existingEnv) {
                    ConfigVaultSession.shared.lock()
                    AppConfig.isLocked = true
                    AppConfig.lockedEnvelopeInfo = existingEnv
                    reconcileExternalVaultLock(reason: "检测到配置文件主密码已在外部变更，请重新解锁")
                    return ConfigCryptoError.vaultLocked.localizedDescription
                }
                if existingEnv.revision > ConfigVaultSession.shared.revision {
                    let msg = "检测到磁盘上的加密配置已被外部更新（rev #\(existingEnv.revision)），已中止覆盖以防丢失钱包，请稍候或在设置中点击「从磁盘重载」"
                    cloudSyncError = msg
                    return msg
                }
                let existingHash = AppConfig.hashOf(existingData)
                if let savedHash = AppConfig.lastSavedHash {
                    guard AppConfig.hashMatches(existingHash, savedHash) else {
                        let msg = "检测到配置文件已在外部修改，已中止覆盖以防丢失数据，请先在设置中点击「从磁盘重载」"
                        cloudSyncError = msg
                        return msg
                    }
                } else {
                    let msg = "检测到配置文件尚未完成重载校验，已中止覆盖，请先在设置中点击「从磁盘重载」"
                    cloudSyncError = msg
                    return msg
                }
            }

            // Bump local revision strictly ABOVE max(local, authenticated remote) so other Macs pull
            // this winner cleanly. NEVER adopt an unauthenticated or maxRevision-saturating remote
            // revision header (blocks unauthenticated remote DoS saturation at Int.max/2).
            var toWrite = config.sanitized()
            toWrite.settings.useKeychainForSecrets = false
            for i in toWrite.wallets.indices {
                let resolved = WalletResolver.resolve(toWrite.wallets[i], testnet: toWrite.settings.testnet)
                if resolved.error == nil, !resolved.address.isEmpty {
                    toWrite.wallets[i].cachedAddress = resolved.address
                }
            }
            var trustedRemoteRev = 0
            if let remoteEnv = try? ConfigCrypto.inspectEnvelope(conflict.remoteData),
               remoteEnv.revision < EncryptedConfigEnvelope.maxRevision,
               var remotePlain = try? ConfigVaultSession.shared.decrypt(envelope: remoteEnv) {
                wipeDataBuffer(&remotePlain)
                trustedRemoteRev = remoteEnv.revision
            }
            let maxRev = max(ConfigVaultSession.shared.revision, max(conflict.localRevision, trustedRemoteRev))
            guard maxRev < EncryptedConfigEnvelope.maxRevision else {
                let msg = "配置修订号已达上限，无法继续递增，请先关闭并重新启用本地加密以重置修订号"
                cloudSyncError = msg
                return msg
            }
            let bumpedRev = maxRev + 1
            let primaryStorageURL = StorageConfig.fileURL(for: localURL)
            let effectiveStorageURL = StorageConfig.effectiveReadURL(for: localURL)
            let needsLegacyStoragePairing = !AppConfig.pathExistsOrInaccessible(localURL.path)
                && effectiveStorageURL != primaryStorageURL
                && !AppConfig.pathExistsOrInaccessible(primaryStorageURL.path)
            do {
                let legacyStorageData: Data? = needsLegacyStoragePairing ? (try Data(contentsOf: effectiveStorageURL)) : nil
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                var plaintext = try encoder.encode(toWrite)
                defer { wipeDataBuffer(&plaintext) }
                // Seal WITHOUT committing revision until atomic write succeeds!
                let (sealedEnv, envelopeData) = try ConfigVaultSession.shared.seal(
                    plaintext: plaintext,
                    deviceID: storageConfig.deviceID,
                    nextRevisionOverride: bumpedRev
                )
                try SecureFile.writeAtomic(envelopeData, to: localURL)
                if let legacyStorageData {
                    do {
                        try SecureFile.writeAtomic(legacyStorageData, to: primaryStorageURL)
                    } catch {
                        try? FileManager.default.removeItem(at: localURL)
                        throw error
                    }
                }
                ConfigVaultSession.shared.updateRevision(sealedEnv.revision)
                AppConfig.lastSavedHash = AppConfig.hashOf(envelopeData)
                rearmConfigWatcherIfEffectivePathChanged()
                cloudSyncGeneration &+= 1
                pendingCloudRequest = nil
                pendingCloudResyncAfterTransfer = false
                pendingCloudSyncAfterMutation = false
                cloudSyncTask?.cancel()
                cloudSyncTask = nil
                isSyncingCloud = false
                pendingCloudConflict = nil
                pendingForceExpectedRemoteHash = AppConfig.hashOf(conflict.remoteData)
                enqueueCloudSync(.forceOverwritePush)
                return nil
            } catch {
                let msg = "重新封装本机配置以覆盖 iCloud 失败：\(error.localizedDescription)"
                cloudSyncError = msg
                return msg
            }
        }
    }

    @discardableResult
    private func applyPulledCloudEnvelope(
        envelope: EncryptedConfigEnvelope,
        remoteData: Data,
        remoteHash: String,
        fromDifferentDevice: Bool,
        backupLocalFirst: Bool
    ) -> String? {
        if enforceIdleAutoLockIfExpired() || isLocked || pendingRelockReason != nil {
            return nil
        }
        // Never overwrite local config mid-transfer (prevents split-brain session on remote rekey);
        // arm `pendingCloudResyncAfterTransfer` so syncFromEngine() auto-resyncs as soon as transfer ends.
        if isTransferBusy {
            pendingCloudResyncAfterTransfer = true
            let msg = "正在执行转账，完成后将自动重新同步 iCloud 配置"
            cloudSyncError = msg
            return msg
        }
        let localURL = AppConfig.configURL
        let readURL = AppConfig.effectiveReadURL(for: localURL)
        // Fail closed BEFORE overwriting config.json if storage.json is unreadable/corrupt,
        // so dual-Mac `localAutoSweepGuardActive` and `lastSynced*` baseline are always durably persisted!
        if let storageErr = guardStorageWritableForMutation(at: localURL) {
            if isLocked || pendingRelockReason != nil {
                return nil
            }
            cloudSyncError = storageErr
            return storageErr
        }
        let effectiveFromDifferentDevice = (envelope.deviceID != storageConfig.deviceID)
        _ = fromDifferentDevice
        let primaryStorageURL = StorageConfig.fileURL(for: localURL)
        let effectiveStorageURL = StorageConfig.effectiveReadURL(for: localURL)
        let needsLegacyStoragePairing = !AppConfig.pathExistsOrInaccessible(localURL.path)
            && effectiveStorageURL != primaryStorageURL
            && !AppConfig.pathExistsOrInaccessible(primaryStorageURL.path)
        do {
            var plaintext = try ConfigVaultSession.shared.decrypt(envelope: envelope)
            defer { wipeDataBuffer(&plaintext) }
            let decoded = try JSONDecoder().decode(AppConfig.self, from: plaintext).sanitized()
            let legacyStorageData: Data? = needsLegacyStoragePairing ? (try Data(contentsOf: effectiveStorageURL)) : nil
            if backupLocalFirst {
                let oldLocal: Data?
                do {
                    oldLocal = try AppConfig.readExistingData(at: readURL)
                } catch {
                    let msg = "无法读取本机旧配置以创建备份，已取消覆盖本地配置：\(error.localizedDescription)"
                    cloudSyncError = msg
                    return msg
                }
                if let oldLocal, !oldLocal.isEmpty {
                    guard CloudSyncService.saveConflictBackup(oldLocal, in: localURL.deletingLastPathComponent(), label: "local") != nil else {
                        let msg = "本机旧配置备份写入失败，已取消覆盖本地配置以防数据丢失"
                        cloudSyncError = msg
                        return msg
                    }
                }
            }
            try SecureFile.writeAtomic(remoteData, to: localURL)
            if let legacyStorageData {
                do {
                    try SecureFile.writeAtomic(legacyStorageData, to: primaryStorageURL)
                } catch {
                    try? FileManager.default.removeItem(at: localURL)
                    throw error
                }
            }
            AppConfig.lastSavedHash = remoteHash
            ConfigVaultSession.shared.updateRevision(envelope.revision)
            AppConfig.lastLoadError = nil
            AppConfig.lastKeychainError = nil
            AppConfig.lastStorageError = nil
            configLoadError = nil
            lastSaveError = nil

            let armGuard = effectiveFromDifferentDevice && decoded.settings.autoSweepMaster
            if armGuard {
                localAutoSweepGuardActive = true
                engine.suppressAutoSweepLocally = true
            }
            persistCloudSyncStorageMetadata(
                revision: envelope.revision,
                envelopeHash: remoteHash,
                syncedAt: ISO8601DateFormatter().string(from: Date()),
                setLocalAutoSweepGuard: armGuard,
                at: localURL
            )

            pendingCloudConflict = nil
            cloudSyncError = nil
            cloudSyncStatusText = "已从 iCloud 同步（rev #\(envelope.revision)）"
            config = decoded
            cloudPullEpoch &+= 1
            rearmConfigWatcherIfEffectivePathChanged()
            engine.refreshConfig(decoded)
            eventLog.log("info", "已从 iCloud Drive 拉取最新加密配置（rev #\(envelope.revision)）")
            if effectiveFromDifferentDevice && decoded.settings.autoSweepMaster {
                showRefreshNotice("已从另一台 Mac 同步配置，已暂停本机自动转账防双机并发")
            } else {
                showRefreshNotice("已从 iCloud 同步最新配置")
            }
            return nil
        } catch ConfigCryptoError.invalidPasswordOrTampered {
            // NEVER auto-overwrite local config.json, wipe Keychain, or lock out the user based on an
            // unauthenticated remote envelope (prevents unauthenticated cloud DoS / lockout).
            // Distinguish genuine salt/iterations mismatch (other Mac rotated master password or separate vault)
            // from same-salt GCM tag corruption, and keep local config intact until authenticated!
            guard ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: envelope) else {
                let msg = "iCloud 云端密文认证校验失败（疑似损坏或被篡改），已拒绝覆盖本地配置"
                cloudSyncError = msg
                eventLog.log("error", msg)
                return msg
            }
            let localEnv = (try? Data(contentsOf: readURL)).flatMap { try? ConfigCrypto.inspectEnvelope($0) }
            let cloudURL = CloudSyncService.syncFileURL(for: storageConfig) ?? localURL
            pendingCloudConflict = CloudSyncService.ConflictInfo(
                localRevision: localEnv?.revision ?? ConfigVaultSession.shared.revision,
                localUpdatedAt: localEnv?.updatedAt ?? "",
                localDeviceID: localEnv?.deviceID ?? storageConfig.deviceID,
                remoteRevision: envelope.revision,
                remoteUpdatedAt: envelope.updatedAt,
                remoteDeviceID: envelope.deviceID,
                remoteData: remoteData,
                cloudURL: cloudURL
            )
            let msg = "检测到 iCloud 云端加密配置使用了不同的主密码或盐值（rev #\(envelope.revision)），已保留本机配置未覆盖；请在处理冲突或「从 iCloud 恢复…」中输入云端主密码验证后采用"
            cloudSyncError = msg
            eventLog.log("warn", msg)
            return msg
        } catch {
            let msg = "解析 iCloud 配置失败：\(error.localizedDescription)"
            cloudSyncError = msg
            eventLog.log("error", msg)
            return msg
        }
    }

    /// Restores an existing encrypted config from iCloud Drive onto this Mac (works both unlocked and while locked).
    /// Accepts an optional `customDirectoryPath` override so `RestoreFromICloudSheet` NEVER mutates
    /// `storage.json` before password verification & restore actually succeed.
    func restoreFromICloud(password: String, customDirectoryPath: String? = nil) async -> String? {
        guard !isVaultMutationInProgress else { return "正在执行安全存储操作，请稍候" }
        guard !isTransferBusy else { return "正在执行转账，请稍后再恢复" }
        guard !password.isEmpty else { return "请输入 iCloud 加密配置的主密码" }

        let preLocalURL = AppConfig.configURL
        var probeStorage: StorageConfig
        switch StorageConfig.loadStrict(for: preLocalURL) {
        case .failed(let storageErr):
            return "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），请先修复或移除后再从 iCloud 恢复"
        case .loaded(let diskStorage):
            probeStorage = diskStorage
        case .notFound:
            probeStorage = storageConfig
        }
        let trimmedCustomDir = customDirectoryPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trimmedCustomDir {
            if !trimmedCustomDir.isEmpty {
                let check = CloudSyncService.validateCustomDirectoryPath(trimmedCustomDir)
                if let err = check.error {
                    return err
                }
            }
            probeStorage.customICloudDirectoryPath = trimmedCustomDir
        }
        guard let cloudURL = CloudSyncService.syncFileURL(for: probeStorage) else {
            return "未检测到 iCloud Drive 同步目录，请先确认已开启 iCloud 云盘或手动选择目录"
        }
        if CloudSyncService.isEvictedPlaceholder(at: cloudURL) {
            return "iCloud 配置文件正在从云端下载，请几秒后重试"
        }

        isVaultMutationInProgress = true
        let startEpoch = vaultLifecycleEpoch
        let startedLocked = isLocked
        defer { finishVaultMutationAndDrainPending() }

        // Coordinated read + PBKDF2 decryption off MainActor.
        let decResult: Result<(AppConfig, EncryptedConfigEnvelope, SecureKeyBox, Data, Data), Error> = await Task.detached(priority: .userInitiated) {
            do {
                guard let remoteData = try CloudSyncService.coordinatedRead(at: cloudURL) else {
                    throw NSError(domain: "CloudSync", code: -1, userInfo: [NSLocalizedDescriptionKey: "未在 \(cloudURL.path) 找到加密配置文件"])
                }
                var (plain, env, keyBox, salt) = try ConfigCrypto.decrypt(envelopeData: remoteData, password: password)
                defer { wipeDataBuffer(&plain) }
                do {
                    let decoded = try JSONDecoder().decode(AppConfig.self, from: plain).sanitized()
                    return .success((decoded, env, keyBox, salt, remoteData))
                } catch {
                    keyBox.wipe()
                    throw error
                }
            } catch {
                return .failure(error)
            }
        }.value

        switch decResult {
        case .failure(let err):
            return err.localizedDescription
        case .success(let (decoded, env, keyBox, salt, remoteData)):
            defer { keyBox.wipe() }
            guard vaultLifecycleEpoch == startEpoch, (startedLocked || !isLocked) else {
                return "系统在恢复期间已休眠或锁定，已中止覆盖本地配置"
            }
            guard !isTransferBusy else { return "正在执行转账，已中止恢复" }

            let localURL = AppConfig.configURL
            let readURL = AppConfig.effectiveReadURL(for: localURL)
            let prevLocalData: Data?
            do {
                prevLocalData = try AppConfig.readExistingData(at: readURL)
            } catch {
                return "无法读取现有本地配置文件，已中止恢复以防覆盖：\(error.localizedDescription)"
            }
            let primaryPrevData: Data? = (readURL == localURL) ? prevLocalData : nil
            let prevSavedHash = AppConfig.lastSavedHash
            let prevLocked = AppConfig.isLocked
            let prevLockedEnv = AppConfig.lockedEnvelopeInfo
            let prevLoadErr = AppConfig.lastLoadError
            let prevKeychainErr = AppConfig.lastKeychainError
            let prevStorageErr = AppConfig.lastStorageError
            let prevSessionExport = ConfigVaultSession.shared.exportKeyForKeychain()
            let prevSessionRev = ConfigVaultSession.shared.revision
            defer { prevSessionExport?.keyBox.wipe() }

            var updatedStorage: StorageConfig
            switch StorageConfig.loadStrict(for: localURL) {
            case .failed(let storageErr):
                return "存储元数据 storage.json 在恢复期间变为不可读（\(storageErr.localizedDescription)），已中止覆盖本地配置"
            case .loaded(let diskStorage):
                updatedStorage = diskStorage
            case .notFound:
                updatedStorage = storageConfig
            }
            if let existingLocal = prevLocalData, !existingLocal.isEmpty {
                guard CloudSyncService.saveConflictBackup(existingLocal, in: localURL.deletingLastPathComponent(), label: "pre-restore") != nil else {
                    return "备份本机现有配置失败，已取消从 iCloud 恢复以防数据丢失"
                }
            }
            do {
                let remoteHash = AppConfig.hashOf(remoteData)
                if let trimmedCustomDir {
                    updatedStorage.customICloudDirectoryPath = trimmedCustomDir
                }
                updatedStorage.encryptionEnabled = true
                updatedStorage.iCloudSyncEnabled = true
                updatedStorage.lastSyncedRevision = env.revision
                updatedStorage.lastSyncedEnvelopeHash = remoteHash
                updatedStorage.lastSyncedAt = ISO8601DateFormatter().string(from: Date())
                if env.deviceID != updatedStorage.deviceID && decoded.settings.autoSweepMaster {
                    updatedStorage.localAutoSweepGuardActive = true
                }
                // Perform disk writes BEFORE touching macOS Keychain so any disk write failure rolls
                // back cleanly with ZERO mutation to existing Keychain unlock credentials!
                try SecureFile.writeAtomic(remoteData, to: localURL)
                try updatedStorage.save(for: localURL)

                if updatedStorage.rememberUnlockInKeychain {
                    if ConfigCrypto.storeRememberedUnlockKey(
                        keyBox: keyBox,
                        salt: salt,
                        iterations: env.iterations,
                        configURL: localURL
                    ) {
                        updatedStorage.rememberedSalt = salt.base64EncodedString()
                        updatedStorage.rememberedIterations = env.iterations
                    } else {
                        _ = ConfigCrypto.clearRememberedUnlockKey(configURL: localURL)
                        updatedStorage.rememberUnlockInKeychain = false
                        updatedStorage.rememberedSalt = ""
                        updatedStorage.rememberedIterations = 0
                    }
                    try? updatedStorage.save(for: localURL)
                } else {
                    _ = ConfigCrypto.clearRememberedUnlockKey(configURL: localURL)
                    if !updatedStorage.rememberedSalt.isEmpty || updatedStorage.rememberedIterations != 0 {
                        updatedStorage.rememberedSalt = ""
                        updatedStorage.rememberedIterations = 0
                        try? updatedStorage.save(for: localURL)
                    }
                }

                cloudSyncGeneration &+= 1
                pendingCloudRequest = nil
                pendingForceExpectedRemoteHash = nil
                pendingCloudResyncAfterTransfer = false
                pendingCloudSyncAfterMutation = false
                cloudSyncTask?.cancel()
                cloudSyncTask = nil
                isSyncingCloud = false

                ConfigVaultSession.shared.activate(
                    keyBox: keyBox,
                    salt: salt,
                    iterations: env.iterations,
                    revision: env.revision,
                    configURL: localURL
                )
                AppConfig.lastSavedHash = remoteHash
                AppConfig.isLocked = false
                AppConfig.lockedEnvelopeInfo = nil
                AppConfig.lastLoadError = nil
                AppConfig.lastKeychainError = nil
                AppConfig.lastStorageError = nil

                storageConfig = updatedStorage
                localAutoSweepGuardActive = updatedStorage.localAutoSweepGuardActive
                engine.setSuppressAutoSweepLocally(localAutoSweepGuardActive, recordPendingReset: !prevLocked)
                lastUserActivityAt = Date()
                pendingRelockReason = nil
                pendingRelockSpeculativePlaintext = false
                lockedSpeculativelyFromPlaintext = false
                isLocked = false
                lockedEnvelope = nil
                configLoadError = nil
                lastSaveError = nil
                pendingCloudConflict = nil
                cloudSyncError = nil
                cloudSyncStatusText = "已从 iCloud 恢复（rev #\(env.revision)）"
                config = decoded
                cloudPullEpoch &+= 1
                let wasRunning = !prevLocked
                engine.refreshConfig(decoded, triggerRefresh: wasRunning, recordPendingReset: !prevLocked)
                engine.start()
                rearmConfigWatcherIfEffectivePathChanged()
                applyLaunchAtLogin(decoded.settings.launchAtLogin)
                startCloudWatcher()
                restartIdleAutoLockTimer()
                eventLog.log("info", "已从 iCloud Drive 恢复加密配置（rev #\(env.revision)，共 \(decoded.wallets.count) 个钱包）")
                showRefreshNotice("已从 iCloud 恢复配置")
                return nil
            } catch {
                // Full rollback on partial failure (Keychain was never touched before disk writes succeeded).
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: localURL)
                AppConfig.lastSavedHash = prevSavedHash
                AppConfig.isLocked = prevLocked
                AppConfig.lockedEnvelopeInfo = prevLockedEnv
                AppConfig.lastLoadError = prevLoadErr
                AppConfig.lastKeychainError = prevKeychainErr
                AppConfig.lastStorageError = prevStorageErr
                if let prevSessionExport {
                    ConfigVaultSession.shared.activate(
                        keyBox: prevSessionExport.keyBox,
                        salt: prevSessionExport.salt,
                        iterations: prevSessionExport.iterations,
                        revision: prevSessionRev,
                        configURL: localURL
                    )
                } else {
                    ConfigVaultSession.shared.lock()
                }
                return rolledBack
                    ? "写入本地配置失败，已回滚：\(error.localizedDescription)"
                    : "写入本地配置失败，且回滚原文件失败（请立即检查 \(localURL.path)）：\(error.localizedDescription)"
            }
        }
    }

    @discardableResult
    private func startCloudWatcher() -> Bool {
        stopCloudWatcher()
        guard storageConfig.iCloudSyncEnabled,
              storageConfig.encryptionEnabled,
              !isLocked,
              let dir = CloudSyncService.syncDirectoryURL(for: storageConfig) else { return false }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let fd = open(dir.path, O_EVTONLY)
        guard fd >= 0 else {
            scheduleCloudWatcherRearmRetry()
            return false
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let flags = source.data
            let replaced = flags.contains(.rename) || flags.contains(.delete)
            self.handleCloudDirChanged(rearmWatcher: replaced)
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        cloudWatcher = source
        needsCloudWatcherRearm = false
        return true
    }

    private func scheduleCloudWatcherRearmRetry() {
        cloudWatcherRearmRetry?.cancel()
        let retry = DispatchWorkItem { [weak self] in
            guard let self, self.storageConfig.iCloudSyncEnabled, self.storageConfig.encryptionEnabled, !self.isLocked else { return }
            if self.startCloudWatcher() {
                self.enqueueCloudSync(.pullOrPush)
            }
        }
        cloudWatcherRearmRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0, execute: retry)
    }

    private func stopCloudWatcher() {
        cloudWatcherDebounce?.cancel()
        cloudWatcherDebounce = nil
        cloudWatcherRearmRetry?.cancel()
        cloudWatcherRearmRetry = nil
        cloudWatcher?.cancel()
        cloudWatcher = nil
        needsCloudWatcherRearm = false
    }

    private func handleCloudDirChanged(rearmWatcher: Bool = false) {
        if rearmWatcher {
            needsCloudWatcherRearm = true
        }
        cloudWatcherDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.storageConfig.iCloudSyncEnabled, !self.isLocked else { return }
            if self.needsCloudWatcherRearm {
                self.startCloudWatcher()
            }
            if self.isVaultMutationInProgress {
                self.pendingCloudSyncAfterMutation = true
                return
            }
            self.enqueueCloudSync(.pullOrPush)
        }
        cloudWatcherDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    // MARK: - External config edits

    @discardableResult
    private func startConfigWatcher() -> Bool {
        guard configWatcherEnabled else { return false }
        watcherRearmRetry?.cancel()
        watcherRearmRetry = nil
        configWatcher?.cancel()
        configWatcher = nil
        watchedConfigURL = nil
        let watchURL = AppConfig.effectiveReadURL(for: AppConfig.configURL)
        let fd = open(watchURL.path, O_EVTONLY)
        guard fd >= 0 else {
            scheduleWatcherRearmRetry()
            return false
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend, .attrib],
            queue: .main
        )
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source else { return }
            let flags = source.data
            let replaced = flags.contains(.rename) || flags.contains(.delete)
            self.handleExternalConfigChange(rearmWatcher: replaced)
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        configWatcher = source
        watchedConfigURL = watchURL
        needsWatcherRearm = false
        return true
    }

    private func rearmConfigWatcherIfEffectivePathChanged() {
        guard configWatcherEnabled else { return }
        if watchedConfigURL != AppConfig.effectiveReadURL(for: AppConfig.configURL) {
            startConfigWatcher()
        }
    }

    private func scheduleWatcherRearmRetry() {
        watcherRearmRetry?.cancel()
        let retry = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.startConfigWatcher() {
                self.reloadConfigIfChanged()
            }
        }
        watcherRearmRetry = retry
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: retry)
    }

    private func handleExternalConfigChange(rearmWatcher: Bool) {
        if rearmWatcher {
            needsWatcherRearm = true
        }
        watcherDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if self.needsWatcherRearm {
                self.startConfigWatcher()
            }
            self.reloadConfigIfChanged()
        }
        watcherDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func reloadConfigIfChanged() {
        if isVaultMutationInProgress || isTransferBusy {
            pendingExternalConfigReload = true
            return
        }
        let url = AppConfig.configURL
        let readURL = AppConfig.effectiveReadURL(for: url)
        if watchedConfigURL != readURL {
            rearmConfigWatcherIfEffectivePathChanged()
        }
        guard let data = try? Data(contentsOf: readURL) else { return }
        let hash = AppConfig.hashOf(data)
        if let savedHash = AppConfig.lastSavedHash, AppConfig.hashMatches(hash, savedHash) { return } // our own write
        if ConfigCrypto.isEncryptedEnvelope(data) {
            let wasSpeculativePlaintextLock = lockedSpeculativelyFromPlaintext
            lockedSpeculativelyFromPlaintext = false
            guard let env = try? ConfigCrypto.inspectEnvelope(data) else {
                // Fail closed on externally written future-v2 or corrupt encrypted envelope so `save()`
                // can NEVER silently downgrade/clobber it! Clear lastSavedHash so restoring the prior
                // valid v1 config.json is always detected by the watcher.
                AppConfig.lastSavedHash = nil
                let msg = "检测到外部修改的加密配置文件格式不受支持或已损坏，已锁定保护原文件"
                AppConfig.lastLoadError = msg
                configLoadError = msg
                eventLog.log("error", msg)
                if !storageConfig.encryptionEnabled {
                    var updated = storageConfig
                    updated.encryptionEnabled = true
                    storageConfig = updated
                }
                if isLocked {
                    lockedEnvelope = nil
                    AppConfig.lockedEnvelopeInfo = nil
                } else if isTransferBusy {
                    ConfigVaultSession.shared.lock()
                    AppConfig.isLocked = true
                    armPendingRelock(msg, overwrite: true)
                } else {
                    lockVault(reason: msg)
                }
                return
            }
            if isLocked {
                if wasSpeculativePlaintextLock {
                    syncStorageOnExternalEncryptedDetect(at: url)
                }
                lockedEnvelope = env
                AppConfig.lockedEnvelopeInfo = env
                AppConfig.lastLoadError = nil
                AppConfig.lastKeychainError = nil
                configLoadError = nil
                AppConfig.lastSavedHash = hash
                return
            }
            if !ConfigVaultSession.shared.isUnlocked(for: url) {
                // Plaintext app detected an externally encrypted config.json -> reconcile storage without clobbering disk metadata, then lock!
                syncStorageOnExternalEncryptedDetect(at: url)
                if isTransferBusy {
                    AppConfig.isLocked = true
                    armPendingRelock("检测到配置文件已在外部加密，转账完成后自动锁定", overwrite: true)
                    AppConfig.lockedEnvelopeInfo = env
                    lockedEnvelope = env
                } else {
                    AppConfig.lastLoadError = nil
                    AppConfig.lastKeychainError = nil
                    configLoadError = nil
                    lockVault(reason: "检测到配置文件已在外部加密，请解锁")
                }
                return
            }
            if enforceIdleAutoLockIfExpired() || pendingRelockReason != nil {
                return
            }
            do {
                let (decoded, _) = try AppConfig.decodeConfigData(data, configURL: url)
                AppConfig.lastKeychainError = nil
                switch StorageConfig.loadStrict(for: url) {
                case .failed(let storageErr):
                    let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已暂停保存以防破坏安全配置。"
                    AppConfig.lastStorageError = sMsg
                    AppConfig.lastLoadError = sMsg
                    self.configLoadError = sMsg
                    self.eventLog.log("error", sMsg)
                case .loaded(var diskStorage):
                    diskStorage.encryptionEnabled = true
                    mergeDiskCloudBaseline(into: &diskStorage, matchingHash: hash, at: url)
                    adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: AppConfig.lastStorageError)
                    if isLocked || pendingRelockReason != nil {
                        return
                    }
                    AppConfig.lastLoadError = nil
                    self.configLoadError = nil
                case .notFound:
                    var merged = storageConfig
                    mergeDiskCloudBaseline(into: &merged, matchingHash: hash, at: url)
                    if merged != storageConfig { storageConfig = merged }
                    AppConfig.lastStorageError = nil
                    AppConfig.lastLoadError = nil
                    self.configLoadError = nil
                }
                guard !isLocked, pendingRelockReason == nil else { return }
                ConfigVaultSession.shared.updateRevision(env.revision)
                self.config = decoded.sanitized()
                self.cloudPullEpoch &+= 1
                self.engine.refreshConfig(self.config)
                AppConfig.lastSavedHash = hash
                self.eventLog.log("info", "检测到加密配置文件外部修改，已重新加载（rev #\(env.revision)）")
                if AppConfig.lastStorageError == nil {
                    self.enqueueCloudSync(.pullOrPush)
                }
            } catch ConfigCryptoError.invalidPasswordOrTampered {
                guard ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: env) else {
                    let msg = "检测到外部修改的加密配置认证校验失败（疑似损坏或被篡改），已保留当前会话与钥匙串记录"
                    AppConfig.lastSavedHash = nil
                    AppConfig.lastLoadError = msg
                    configLoadError = msg
                    eventLog.log("error", msg)
                    return
                }
                _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                clearRememberedSaltMetadataOnDisk(at: url)
                if isTransferBusy {
                    ConfigVaultSession.shared.lock()
                    AppConfig.isLocked = true
                    armPendingRelock("检测到外部更改了主密码，转账完成后自动锁定", overwrite: true)
                } else {
                    AppConfig.lastLoadError = nil
                    AppConfig.lastKeychainError = nil
                    configLoadError = nil
                    lockVault(reason: "检测到外部更改了主密码，请重新解锁")
                }
            } catch {
                self.eventLog.log("warn", "检测到加密配置文件外部修改，但解析失败，已忽略: \(error.localizedDescription)")
            }
            return
        }
        var recoveredFromSpeculativeLock = false
        if isLocked || storageConfig.encryptionEnabled {
            let canRecoverSpeculativePlaintext: Bool = {
                guard isLocked && lockedSpeculativelyFromPlaintext else { return false }
                switch StorageConfig.loadStrict(for: url) {
                case .notFound: return true
                case .loaded(let s): return !s.encryptionEnabled
                case .failed: return false
                }
            }()
            guard canRecoverSpeculativePlaintext else {
                // Do not silently auto-downgrade an encrypted app to plaintext from a background file change.
                eventLog.log("warn", "检测到外部明文配置文件，当前为加密模式，已忽略自动重载（如需切换请手动点击「从磁盘重载」）")
                return
            }
            recoveredFromSpeculativeLock = true
        }
        do {
            let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
            if recoveredFromSpeculativeLock {
                lockedSpeculativelyFromPlaintext = false
                pendingRelockSpeculativePlaintext = false
                var plainStorage = storageConfig
                plainStorage.encryptionEnabled = false
                storageConfig = plainStorage
                isLocked = false
                AppConfig.isLocked = false
                lockedEnvelope = nil
                AppConfig.lockedEnvelopeInfo = nil
                lastSaveError = nil
            }
            let (hydrated, keychainErr) = decoded.hydratedFromKeychainWithError(configURL: url)
            if let keychainErr {
                // Keep working in-memory hydrated wallets intact while locking saves & clearing stale approvals.
                AppConfig.lastKeychainError = keychainErr
                AppConfig.lastLoadError = keychainErr
                self.configLoadError = keychainErr
                self.eventLog.log("error", keychainErr)
                if !recoveredFromSpeculativeLock {
                    self.engine.prunePendingApprovals()
                    return
                }
            } else {
                AppConfig.lastKeychainError = nil
                // Re-check live storage.json so corrupt storage metadata is never silently cleared on reload.
                switch StorageConfig.loadStrict(for: url) {
                case .failed(let storageErr):
                    let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已暂停保存以防破坏安全配置。"
                    AppConfig.lastStorageError = sMsg
                    AppConfig.lastLoadError = sMsg
                    self.configLoadError = sMsg
                case .loaded(let s):
                    if s.encryptionEnabled {
                        let sMsg = "检测到 storage.json 仍标记为加密模式，但配置文件为明文。请在设置中点击「从磁盘重载」以同步存储状态。"
                        AppConfig.lastStorageError = sMsg
                        AppConfig.lastLoadError = sMsg
                        self.configLoadError = sMsg
                    } else {
                        AppConfig.lastStorageError = nil
                        AppConfig.lastLoadError = nil
                        self.configLoadError = nil
                        self.storageConfig = s
                    }
                case .notFound:
                    AppConfig.lastStorageError = nil
                    AppConfig.lastLoadError = nil
                    self.configLoadError = nil
                }
            }
            self.config = hydrated.sanitized()
            self.cloudPullEpoch &+= 1
            // Mark this content as known so a later revert to it is not reprocessed.
            AppConfig.lastSavedHash = hash
            if recoveredFromSpeculativeLock {
                self.engine.refreshConfig(self.config, triggerRefresh: false, recordPendingReset: false)
                self.engine.start()
                self.applyLaunchAtLogin(self.config.settings.launchAtLogin)
                self.eventLog.log("info", "明文配置文件已恢复可读，已自动解除临时锁定并恢复监测")
            } else {
                self.engine.refreshConfig(self.config)
                self.eventLog.log("info", "检测到配置文件外部修改，已重新加载")
            }
        } catch {
            let msg = "检测到配置文件外部修改，但解析失败，已忽略: \(error.localizedDescription)"
            self.eventLog.log("warn", msg)
        }
    }

    /// Reconciles `storageConfig` without clobbering real/corrupt/dangling on-disk `storage.json`
    /// when an externally encrypted `config.json` is detected.
    private func syncStorageOnExternalEncryptedDetect(at url: URL) {
        switch StorageConfig.loadStrict(for: url) {
        case .loaded(var diskStorage):
            if !diskStorage.encryptionEnabled {
                diskStorage.encryptionEnabled = true
                try? diskStorage.save(for: url)
            }
            storageConfig = diskStorage
            localAutoSweepGuardActive = diskStorage.localAutoSweepGuardActive
            engine.setSuppressAutoSweepLocally(localAutoSweepGuardActive, recordPendingReset: false)
        case .notFound:
            var updated = storageConfig
            updated.encryptionEnabled = true
            try? updated.save(for: url)
            storageConfig = updated
        case .failed:
            var updated = storageConfig
            updated.encryptionEnabled = true
            updated.localAutoSweepGuardActive = true
            storageConfig = updated
            localAutoSweepGuardActive = true
            engine.setSuppressAutoSweepLocally(true, recordPendingReset: false)
        }
    }

    /// Clears stale `rememberedSalt`/`rememberedIterations` on disk ONLY if `storage.json` is readable,
    /// always keeping `encryptionEnabled = true` so subsequent `lockVault()` calls can never no-op.
    private func clearRememberedSaltMetadataOnDisk(at url: URL) {
        switch StorageConfig.loadStrict(for: url) {
        case .loaded(var diskStorage):
            diskStorage.encryptionEnabled = true
            diskStorage.rememberedSalt = ""
            diskStorage.rememberedIterations = 0
            try? diskStorage.save(for: url)
            storageConfig = diskStorage
            localAutoSweepGuardActive = diskStorage.localAutoSweepGuardActive
            engine.setSuppressAutoSweepLocally(localAutoSweepGuardActive, recordPendingReset: false)
        case .notFound:
            var updated = storageConfig
            updated.encryptionEnabled = true
            updated.rememberedSalt = ""
            updated.rememberedIterations = 0
            try? updated.save(for: url)
            storageConfig = updated
        case .failed:
            var updated = storageConfig
            updated.encryptionEnabled = true
            updated.rememberedSalt = ""
            updated.rememberedIterations = 0
            storageConfig = updated
        }
    }

    func reloadConfigFromDisk() {
        if isVaultMutationInProgress || isTransferBusy {
            showRefreshNotice("正在执行转账或安全存储操作，请完成后再从磁盘重载")
            return
        }
        if !isLocked && storageConfig.encryptionEnabled && enforceIdleAutoLockIfExpired() {
            return
        }
        if pendingRelockReason != nil {
            return
        }
        let url = AppConfig.configURL
        let readURL = AppConfig.effectiveReadURL(for: url)
        rearmConfigWatcherIfEffectivePathChanged()
        do {
            let data = try Data(contentsOf: readURL)
            if ConfigCrypto.isEncryptedEnvelope(data) {
                lockedSpeculativelyFromPlaintext = false
                pendingRelockSpeculativePlaintext = false
                let env: EncryptedConfigEnvelope
                do {
                    env = try ConfigCrypto.inspectEnvelope(data)
                } catch {
                    AppConfig.lastSavedHash = nil
                    let msg = "加密配置文件格式不受支持或已损坏，已锁定保护原文件：\(error.localizedDescription)"
                    AppConfig.lastLoadError = msg
                    configLoadError = msg
                    eventLog.log("error", msg)
                    if !storageConfig.encryptionEnabled {
                        var updated = storageConfig
                        updated.encryptionEnabled = true
                        storageConfig = updated
                    }
                    if isLocked {
                        lockedEnvelope = nil
                        AppConfig.lockedEnvelopeInfo = nil
                    } else if isTransferBusy {
                        ConfigVaultSession.shared.lock()
                        AppConfig.isLocked = true
                        armPendingRelock(msg, overwrite: true)
                    } else {
                        lockVault(reason: msg)
                    }
                    return
                }
                guard ConfigVaultSession.shared.isUnlocked(for: url) else {
                    syncStorageOnExternalEncryptedDetect(at: url)
                    if isLocked {
                        lockedEnvelope = env
                        AppConfig.lockedEnvelopeInfo = env
                        AppConfig.lastLoadError = nil
                        AppConfig.lastKeychainError = nil
                        configLoadError = nil
                        AppConfig.lastSavedHash = AppConfig.hashOf(data)
                    } else if isTransferBusy {
                        AppConfig.isLocked = true
                        armPendingRelock("检测到配置文件已加密，转账完成后自动锁定", overwrite: true)
                    } else {
                        AppConfig.lastLoadError = nil
                        AppConfig.lastKeychainError = nil
                        configLoadError = nil
                        lockVault(reason: "检测到配置文件已加密，请先解锁")
                    }
                    return
                }
                do {
                    let (decoded, _) = try AppConfig.decodeConfigData(data, configURL: url)
                    let diskHash = AppConfig.hashOf(data)
                    AppConfig.lastKeychainError = nil
                    lastSaveError = nil
                    switch StorageConfig.loadStrict(for: url) {
                    case .failed(let storageErr):
                        let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已暂停保存以防破坏安全配置。"
                        AppConfig.lastStorageError = sMsg
                        AppConfig.lastLoadError = sMsg
                        configLoadError = sMsg
                        eventLog.log("error", sMsg)
                    case .loaded(var diskStorage):
                        diskStorage.encryptionEnabled = true
                        mergeDiskCloudBaseline(into: &diskStorage, matchingHash: diskHash, at: url)
                        adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: AppConfig.lastStorageError)
                        if isLocked || pendingRelockReason != nil {
                            return
                        }
                        AppConfig.lastLoadError = nil
                        configLoadError = nil
                    case .notFound:
                        var merged = storageConfig
                        mergeDiskCloudBaseline(into: &merged, matchingHash: diskHash, at: url)
                        if merged != storageConfig { storageConfig = merged }
                        AppConfig.lastStorageError = nil
                        AppConfig.lastLoadError = nil
                        configLoadError = nil
                    }
                    guard !isLocked, pendingRelockReason == nil else { return }
                    ConfigVaultSession.shared.updateRevision(env.revision)
                    config = decoded.sanitized()
                    cloudPullEpoch &+= 1
                    AppConfig.lastSavedHash = diskHash
                    engine.refreshConfig(config)
                    startConfigWatcher()
                    eventLog.log("info", "已从磁盘重新加载加密配置（rev #\(env.revision)）")
                    if AppConfig.lastStorageError == nil {
                        enqueueCloudSync(.pullOrPush)
                    }
                } catch ConfigCryptoError.invalidPasswordOrTampered {
                    guard ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: env) else {
                        let msg = "磁盘加密配置认证校验失败（疑似损坏或被篡改），已保留当前会话与钥匙串记录"
                        AppConfig.lastSavedHash = nil
                        AppConfig.lastLoadError = msg
                        configLoadError = msg
                        eventLog.log("error", msg)
                        return
                    }
                    _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                    clearRememberedSaltMetadataOnDisk(at: url)
                    if isTransferBusy {
                        ConfigVaultSession.shared.lock()
                        AppConfig.isLocked = true
                        armPendingRelock("配置文件主密码已变更，转账完成后自动锁定", overwrite: true)
                    } else {
                        AppConfig.lastLoadError = nil
                        AppConfig.lastKeychainError = nil
                        configLoadError = nil
                        lockVault(reason: "配置文件主密码已变更，请重新输入主密码解锁")
                    }
                }
                return
            }
            let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
            let wasLocked = isLocked
            // Explicit user reload of a verified plaintext file when either in-memory state OR disk
            // `storage.json` claims encryption -> full encryption teardown & storage reconciliation,
            // NEVER overwriting a `.failed` / dangling / `chmod 000` `storage.json` on disk.
            let preTeardownStorageOutcome = StorageConfig.loadStrict(for: url)
            let diskStorageClaimsEncrypted: Bool = {
                if case .loaded(let s) = preTeardownStorageOutcome {
                    return s.encryptionEnabled
                }
                return false
            }()
            var teardownStorageSaveError: Error?
            if storageConfig.encryptionEnabled || ConfigVaultSession.shared.isUnlocked(for: url) || diskStorageClaimsEncrypted || wasLocked {
                cloudSyncGeneration &+= 1
                pendingCloudRequest = nil
                pendingForceExpectedRemoteHash = nil
                pendingCloudResyncAfterTransfer = false
                pendingCloudSyncAfterMutation = false
                cloudSyncTask?.cancel()
                cloudSyncTask = nil
                isSyncingCloud = false
                stopCloudWatcher()
                stopIdleAutoLockTimer()
                ConfigVaultSession.shared.lock()
                _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                let baseStorage: StorageConfig = {
                    if case .loaded(let diskStorage) = preTeardownStorageOutcome { return diskStorage }
                    return storageConfig
                }()
                var cleared = baseStorage
                cleared.encryptionEnabled = false
                cleared.iCloudSyncEnabled = false
                cleared.rememberUnlockInKeychain = false
                cleared.rememberedSalt = ""
                cleared.rememberedIterations = 0
                cleared.autoLockMinutes = 0
                cleared.localAutoSweepGuardActive = false
                cleared.lastSyncedRevision = 0
                cleared.lastSyncedEnvelopeHash = ""
                cleared.lastSyncedAt = ""
                if case .failed = preTeardownStorageOutcome {
                    // Preserve corrupt/dangling storage.json on disk; post-teardown check will surface the error.
                } else {
                    do {
                        let storageTargetConfigURL = StorageConfig.effectiveReadURL(for: url)
                            .deletingLastPathComponent()
                            .appendingPathComponent("config.json")
                        try cleared.save(for: storageTargetConfigURL)
                    } catch {
                        teardownStorageSaveError = error
                    }
                }
                storageConfig = cleared
                localAutoSweepGuardActive = false
                engine.suppressAutoSweepLocally = false
                pendingCloudConflict = nil
                cloudSyncStatusText = nil
                cloudSyncError = nil
                lockedSpeculativelyFromPlaintext = false
                pendingRelockSpeculativePlaintext = false
                isLocked = false
                lockedEnvelope = nil
                AppConfig.isLocked = false
                AppConfig.lockedEnvelopeInfo = nil
            }
            let (hydrated, keychainErr) = decoded.hydratedFromKeychainWithError(configURL: url)
            if let keychainErr {
                AppConfig.lastKeychainError = keychainErr
                AppConfig.lastLoadError = keychainErr
                configLoadError = keychainErr
                eventLog.log("error", keychainErr)
                if self.config.wallets.contains(where: { !$0.isQueryOnly }) {
                    // Do not clobber already-hydrated signing keys when Keychain is temporarily locked,
                    // but immediately clear any stale pending auto-transfer approvals.
                    engine.prunePendingApprovals()
                    return
                }
            } else {
                AppConfig.lastKeychainError = nil
                lastSaveError = nil
                if let saveErr = teardownStorageSaveError {
                    let sMsg = "未能更新 storage.json 为明文模式（\(saveErr.localizedDescription)），已暂停保存以防状态不一致。"
                    AppConfig.lastStorageError = sMsg
                    AppConfig.lastLoadError = sMsg
                    configLoadError = sMsg
                    eventLog.log("error", sMsg)
                } else {
                    // Re-check live storage.json so corrupt or still-encrypted storage metadata is never silently cleared.
                    switch StorageConfig.loadStrict(for: url) {
                    case .failed(let storageErr):
                        let sMsg = "存储元数据 storage.json 已损坏或无法读取（\(storageErr.localizedDescription)），已暂停保存以防破坏安全配置。"
                        AppConfig.lastStorageError = sMsg
                        AppConfig.lastLoadError = sMsg
                        configLoadError = sMsg
                        eventLog.log("error", sMsg)
                    case .loaded(let s):
                        if s.encryptionEnabled {
                            let sMsg = "storage.json 仍处于加密模式且与明文配置不一致，已暂停保存。"
                            AppConfig.lastStorageError = sMsg
                            AppConfig.lastLoadError = sMsg
                            configLoadError = sMsg
                            eventLog.log("error", sMsg)
                        } else {
                            AppConfig.lastStorageError = nil
                            AppConfig.lastLoadError = nil
                            configLoadError = nil
                            storageConfig = s
                        }
                    case .notFound:
                        AppConfig.lastStorageError = nil
                        AppConfig.lastLoadError = nil
                        configLoadError = nil
                    }
                }
            }
            config = hydrated.sanitized()
            cloudPullEpoch &+= 1
            AppConfig.lastSavedHash = AppConfig.hashOf(data)
            engine.refreshConfig(config, triggerRefresh: !wasLocked, recordPendingReset: !wasLocked)
            if wasLocked {
                engine.start()
                applyLaunchAtLogin(config.settings.launchAtLogin)
            }
            startConfigWatcher()
            eventLog.log("info", "已从磁盘重新加载配置")
        } catch {
            let msg = "从磁盘加载配置失败: \(error.localizedDescription)"
            AppConfig.lastSavedHash = nil
            AppConfig.lastLoadError = msg
            configLoadError = msg
            eventLog.log("error", msg)
        }
    }

    func openConfigFile() {
        NSWorkspace.shared.open(AppConfig.effectiveReadURL())
    }

    func revealConfigInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([AppConfig.effectiveReadURL()])
    }

    // MARK: - Launch at login

    func applyLaunchAtLogin(_ enabled: Bool) {
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    if SMAppService.mainApp.status != .enabled {
                        try SMAppService.mainApp.register()
                    }
                } else {
                    if SMAppService.mainApp.status == .enabled {
                        try SMAppService.mainApp.unregister()
                    }
                }
            } catch {
                eventLog.log("warn", "登录项设置失败: \(error.localizedDescription)")
            }
        }
    }

    // MARK: - Editor support

    func recordRecentLookup(_ address: String) {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        recentLookupAddresses.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        recentLookupAddresses.insert(trimmed, at: 0)
        if recentLookupAddresses.count > 5 {
            recentLookupAddresses.removeLast(recentLookupAddresses.count - 5)
        }
    }

    // MARK: - Wallet backup export

    private static func makeBackupStampFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }

    /// Exports a wallet's credentials (mnemonic / private key / address) to a
    /// user-chosen file via a save panel. File is written with 0600 permissions.
    func exportWalletBackup(_ wallet: WalletConfig) {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        let resolved = WalletResolver.resolve(wallet, testnet: config.settings.testnet)
        let stamp = Self.makeBackupStampFormatter().string(from: Date())
        let panel = NSSavePanel()
        panel.title = "导出钱包备份文件"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "CryptoSweep-Backup-\(stamp)-\(String(wallet.id.prefix(6))).txt"
        presentSavePanel(panel) { [weak self] response, url in
            guard let self,
                  !self.enforceIdleAutoLockIfExpired(),
                  !self.isLocked,
                  self.pendingRelockReason == nil,
                  response == .OK,
                  let url else { return }
            var lines: [String] = []
            lines.append("CryptoSweep 钱包备份")
            lines.append("====================")
            lines.append("网络: \(Format.chainName(wallet.chain))")
            lines.append("名称: \(wallet.name)")
            lines.append("地址: \(resolved.error == nil ? resolved.address : "(解析失败: \(resolved.error!)")")
            if !wallet.mnemonic.isEmpty {
                lines.append("助记词: \(wallet.mnemonic)")
                if !wallet.mnemonicPassphrase.isEmpty {
                    lines.append("助记词口令: \(wallet.mnemonicPassphrase)")
                }
            }
            if !wallet.xprv.isEmpty { lines.append("xprv: \(wallet.xprv)") }
            if !wallet.privateKey.isEmpty { lines.append("私钥: \(wallet.privateKey)") }
            if !wallet.derivationPath.isEmpty { lines.append("派生路径: \(wallet.derivationPath)") }
            if wallet.generated {
                lines.append("来源: 自动生成（源钱包 ID: \(wallet.generatedBy)）")
                lines.append("生成时间: \(wallet.generatedAt)")
            }
            lines.append("备份时间: \(Date())")
            lines.append("")
            lines.append("⚠️ 警告：本文件包含可动用全部资产的敏感信息。")
            lines.append("⚠️ 请离线保存（打印或加密存储），切勿泄露，切勿存入云盘或聊天工具。")
            let content = lines.joined(separator: "\n") + "\n"
            do {
                try SecureFile.writeAtomic(Data(content.utf8), to: url)
                self.eventLog.log("info", "已导出钱包备份: \(url.path)")
                self.events = self.eventLog.snapshot()
                self.showRefreshNotice("已导出钱包备份（0600 权限）")
            } catch {
                self.eventLog.log("error", "导出备份失败: \(error.localizedDescription)")
                self.events = self.eventLog.snapshot()
                self.showRefreshNotice("导出备份失败：\(error.localizedDescription)")
            }
        }
    }
}

// MARK: - Formatting helpers

enum Format {
    static func fiat(_ value: Double, currency: FiatCurrency = .cny) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 2
        formatter.minimumFractionDigits = 2
        let s = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
        return currency.symbol + s
    }

    /// Formats a token unit price cleanly without scientific notation (e.g. ¥654,321.00 or ¥0.000125).
    static func unitPrice(_ value: Double, currency: FiatCurrency = .cny) -> String {
        guard value.isFinite else { return "—" }
        let absVal = abs(value)
        if absVal == 0 { return currency.symbol + "0.00" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = absVal >= 1000
        if absVal >= 1 {
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 2
        } else if absVal >= 0.01 {
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 4
        } else {
            formatter.minimumFractionDigits = 4
            formatter.maximumFractionDigits = 8
        }
        let s = formatter.string(from: NSNumber(value: value)) ?? String(format: "%.6f", value)
        return currency.symbol + s
    }

    /// Compact fiat for the menu bar title (¥1.2万 / $12.3k style).
    static func fiatCompact(_ value: Double, currency: FiatCurrency = .cny) -> String {
        if currency == .usd {
            if value >= 1_000_000 { return String(format: "$%.1fM", value / 1_000_000) }
            if value >= 1_000 { return String(format: "$%.1fk", value / 1_000) }
            return String(format: "$%.0f", value)
        }
        if value >= 100_000_000 {
            return String(format: "¥%.1f亿", value / 100_000_000)
        }
        if value >= 10_000 {
            return String(format: "¥%.1f万", value / 10_000)
        }
        return String(format: "¥%.0f", value)
    }

    static func shortAddress(_ address: String) -> String {
        guard address.count > 14 else { return address }
        return String(address.prefix(8)) + "…" + String(address.suffix(6))
    }

    static func chainName(_ chain: Chain) -> String {
        switch chain {
        case .btc: return "Bitcoin (BTC)"
        case .eth: return "Ethereum (ETH)"
        case .erc20: return "ERC20 代币 (Ethereum)"
        case .tron: return "TRON (TRX)"
        case .trc20: return "TRC20 代币 (TRON)"
        }
    }

    static func timeAgo(_ date: Date?) -> String {
        guard let date else { return "—" }
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return "刚刚" }
        if interval < 3600 { return "\(Int(interval / 60)) 分钟前" }
        if interval < 86400 { return "\(Int(interval / 3600)) 小时前" }
        return "\(Int(interval / 86400)) 天前"
    }

    static func dateTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}