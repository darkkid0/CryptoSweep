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
    @Published var config: AppConfig {
        didSet {
            if !isLocked {
                LocalizationManager.shared.setLanguage(
                    config.settings.language,
                    persistToDefaults: configWatcherEnabled
                )
            }
        }
    }
    @Published var runtimes: [WalletRuntime] = []
    @Published var events: [EventLog.Event] = []
    @Published var isRefreshing = false
    @Published var refreshNotice: String?
    @Published var lastUpdated: Date?
    @Published var totalCNY: Double = 0
    @Published private var configLoadErrorBanner: LocalizedBanner?
    var configLoadError: String? {
        get { configLoadErrorBanner?.text }
        set { configLoadErrorBanner = newValue.map { .raw($0) } }
    }
    @Published private var lastSaveErrorBanner: LocalizedBanner?
    var lastSaveError: String? {
        get { lastSaveErrorBanner?.text }
        set { lastSaveErrorBanner = newValue.map { .raw($0) } }
    }
    @Published var isExportPanelOpen = false
    @Published var recentLookupAddresses: [String] = []

    // Vault encryption & iCloud Drive sync state
    @Published var isLocked = false
    @Published var lockedEnvelope: EncryptedConfigEnvelope?
    @Published var storageConfig: StorageConfig
    enum LocalizedBanner: Equatable {
        case key(String, [String] = [])
        case message(LocalizedMessage)
        case raw(String)

        var text: String {
            switch self {
            case .key(let k, let args): return LocalizationManager.shared.string(k, args: args)
            case .message(let m): return m.text
            case .raw(let s): return s
            }
        }
    }

    @Published private var cloudSyncStatusBanner: LocalizedBanner?
    @Published private var cloudSyncErrorBanner: LocalizedBanner?
    var cloudSyncStatusText: String? { cloudSyncStatusBanner?.text }
    var cloudSyncError: String? { cloudSyncErrorBanner?.text }
    @Published var isSyncingCloud = false
    @Published var pendingCloudConflict: CloudSyncService.ConflictInfo?
    @Published var localAutoSweepGuardActive = false
    @Published var isAuthenticatingBiometrics = false
    @Published var isUnlockingVault = false
    @Published var cloudPullEpoch: UInt64 = 0
    @Published private(set) var biometryKind: ConfigCrypto.BiometryKind = .passcode
    var biometryDisplayName: String { biometryKind.displayName }
    var biometrySystemImage: String { biometryKind.systemImage }

    // GitHub release update state
    private static let ignoredUpdateTagDefaultsKey = "cryptosweep.updater.ignoredTag"
    private static let lastUpdateCheckDefaultsKey = "cryptosweep.updater.lastCheckAt"
    @Published var updateState: UpdateService.UpdateState = .idle
    @Published var availableUpdate: UpdateService.ReleaseInfo?
    @Published var ignoredUpdateTag: String = ""
    @Published var lastUpdateCheckAt: Date?
    @Published var isInstallingVerifiedUpdate = false

    var isUpdatingApp: Bool { updateState.isBusy }
    var isUpdateDownloadOrInstallActive: Bool {
        switch updateState {
        case .downloading, .verifying, .installing: return true
        default: return false
        }
    }
    var hasVisibleUpdateBadge: Bool {
        guard let rel = availableUpdate else { return false }
        return rel.tagName != ignoredUpdateTag
    }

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
    private var updateTask: Task<Void, Never>?
    private var autoUpdateCheckTask: Task<Void, Never>?
    private var updateTaskGeneration: UInt64 = 0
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
                        let msg = LocalizedMessage("vault.op.storage_corrupt_abort", storageErr.localizedDescription)
                        AppConfig.lastStorageErrorMessage = msg
                        if AppConfig.lastLoadErrorMessage == nil {
                            AppConfig.lastLoadErrorMessage = msg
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
            if AppConfig.lastLoadErrorMessage == nil && AppConfig.lastStorageErrorMessage == nil {
                if createConfigIfMissing {
                    _ = ConfigCrypto.clearRememberedUnlockKey()
                    do {
                        try loadedStorage.save()
                    } catch {
                        let msg = LocalizedMessage("config.err.sync_storage_plaintext_failed", error.localizedDescription)
                        AppConfig.lastStorageErrorMessage = msg
                        AppConfig.lastLoadErrorMessage = msg
                    }
                } else if AppConfig.pathExistsOrInaccessible(AppConfig.effectiveReadURL().path) {
                    // Read-only headless mode (--tick/--sweep) must NOT mutate Keychain or silently run
                    // against a mismatched storage.json (encryptionEnabled=true alongside plaintext config.json).
                    let msg = LocalizedMessage("vault.op.storage_mode_mismatch_save")
                    AppConfig.lastStorageErrorMessage = msg
                    AppConfig.lastLoadErrorMessage = msg
                }
            }
        }
        self.storageConfig = loadedStorage
        self.isLocked = AppConfig.isLocked
        self.lockedEnvelope = AppConfig.lockedEnvelopeInfo
        self.localAutoSweepGuardActive = loadedStorage.localAutoSweepGuardActive
        self.biometryKind = ConfigCrypto.queryBiometryKind()
        self.config = config
        if !AppConfig.isLocked && AppConfig.lastLoadError == nil {
            LocalizationManager.shared.setLanguage(
                config.settings.language,
                persistToDefaults: enableConfigWatcher
            )
        }
        if enableConfigWatcher {
            self.ignoredUpdateTag = UserDefaults.standard.string(forKey: Self.ignoredUpdateTagDefaultsKey) ?? ""
            let ts = UserDefaults.standard.double(forKey: Self.lastUpdateCheckDefaultsKey)
            if ts > 0 {
                self.lastUpdateCheckAt = Date(timeIntervalSince1970: ts)
            }
        }
        self.configLoadErrorBanner = AppConfig.lastLoadErrorMessage.map { .message($0) }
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
        guard !isInstallingVerifiedUpdate else { return }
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
        scheduleAutoUpdateCheckIfEnabled()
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
        if let prevStorageErr = AppConfig.lastStorageErrorMessage,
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
           let prevStorageErr = AppConfig.lastStorageErrorMessage,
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
                let msg = L("notice.refresh_too_fast", wait)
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

    func saveContact(_ entry: AddressBookEntry) {
        var newConfig = config
        newConfig.upsertContact(entry)
        if writeConfig(newConfig) {
            eventLog.log("info", "保存常用地址「\(entry.label.isEmpty ? Format.shortAddress(entry.address) : entry.label)」")
        }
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
        panel.title = L("panel.choose_icloud_title")
        panel.prompt = L("panel.choose_dir_prompt")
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
        panel.title = L("panel.export_events_title")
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
                self.showRefreshNotice(L("notice.events_exported"))
            } catch {
                self.eventLog.log("error", "导出事件日志失败: \(error.localizedDescription)")
                self.events = self.eventLog.snapshot()
                self.showRefreshNotice(L("notice.export_failed", error.localizedDescription))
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
                let joined = affected.joined(separator: ", ")
                eventLog.log("warn", "因收款钱包「\(name)」被删除，已自动暂停并清空以下钱包的自动转账目标：\(joined)")
                showRefreshNotice(L("notice.auto_paused_target_deleted", joined))
            }
        }
    }

    @discardableResult
    func setWalletSweep(id: String, enabled: Bool) -> (allowed: Bool, reason: String?) {
        var newConfig = config
        guard let idx = newConfig.wallets.firstIndex(where: { $0.id == id }) else { return (false, L("notice.wallet_not_found")) }
        if enabled {
            if let rt = runtimes.first(where: { $0.id == id }) {
                let readiness = autoTransferReadiness(for: rt)
                if !readiness.isReady {
                    let reason = readiness.issues.first ?? L("notice.auto_need_config")
                    showRefreshNotice(L("notice.auto_enable_failed", reason))
                    return (false, reason)
                }
            } else if newConfig.wallets[idx].isVault {
                let reason = L("notice.vault_auto_disabled")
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
        return (false, L("notice.config_save_failed"))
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
                        title: L("vault.guard.config_security_title"),
                        passed: false,
                        isAdvisory: false,
                        detail: L("vault.guard.locked_or_busy_abort")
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
                        title: L("vault.guard.storage_metadata_title"),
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
            if settings.autoCheckUpdates {
                scheduleAutoUpdateCheckIfEnabled()
            } else {
                autoUpdateCheckTask?.cancel()
                autoUpdateCheckTask = nil
            }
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
            if settings.autoCheckUpdates {
                scheduleAutoUpdateCheckIfEnabled()
            } else {
                autoUpdateCheckTask?.cancel()
                autoUpdateCheckTask = nil
            }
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
        prevStorageErr: LocalizedMessage?,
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
        AppConfig.lastStorageErrorMessage = nil
        if let prevStorageErr {
            if AppConfig.lastLoadErrorMessage == prevStorageErr { AppConfig.lastLoadErrorMessage = nil }
            if configLoadErrorBanner == .message(prevStorageErr) { configLoadErrorBanner = nil }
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
            let sMsg = LocalizedMessage("vault.op.storage_corrupt_save", storageErr.localizedDescription)
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                if AppConfig.lastLoadErrorMessage == prevStorageErr { AppConfig.lastLoadErrorMessage = sMsg }
                if configLoadErrorBanner == .message(prevStorageErr) { configLoadErrorBanner = .message(sMsg) }
            }
            AppConfig.lastStorageErrorMessage = sMsg
            lastSaveErrorBanner = .message(sMsg)
            eventLog.log("error", "已拦截保存：\(sMsg.text)")
            if showNotice { showRefreshNotice(L("notice.storage_error_save_locked")) }
            return sMsg.text
        case .loaded(let diskStorage) where diskStorage.encryptionEnabled && !storageConfig.encryptionEnabled && !ConfigVaultSession.shared.isUnlocked(for: url):
            let sMsg = LocalizedMessage("vault.op.storage_mode_mismatch_save")
            let prevStorageErr = AppConfig.lastStorageErrorMessage
            if AppConfig.lastLoadErrorMessage == nil || AppConfig.lastLoadErrorMessage == prevStorageErr {
                AppConfig.lastLoadErrorMessage = sMsg
            }
            if configLoadErrorBanner == nil || (prevStorageErr != nil && configLoadErrorBanner == .message(prevStorageErr!)) {
                configLoadErrorBanner = .message(sMsg)
            }
            AppConfig.lastStorageErrorMessage = sMsg
            lastSaveErrorBanner = .message(sMsg)
            eventLog.log("error", "已拦截保存：\(sMsg.text)")
            if showNotice { showRefreshNotice(L("notice.storage_mismatch_reload")) }
            return sMsg.text
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            if isLocked || pendingRelockReason != nil {
                let msg = LocalizedMessage("vault.err.vault_locked")
                lastSaveErrorBanner = .message(msg)
                if showNotice { showRefreshNotice(L("notice.config_locked_save")) }
                return msg.text
            }
            return nil
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                AppConfig.lastStorageErrorMessage = nil
                if AppConfig.lastLoadErrorMessage == prevStorageErr { AppConfig.lastLoadErrorMessage = nil }
                if configLoadErrorBanner == .message(prevStorageErr) { configLoadErrorBanner = nil }
            }
            return nil
        }
    }

    @discardableResult
    private func writeConfig(_ newConfig: AppConfig) -> Bool {
        recordUserActivity()
        if isLocked || AppConfig.isLocked || pendingRelockReason != nil || isVaultMutationInProgress {
            let msg = LocalizedMessage("vault.err.vault_locked")
            lastSaveErrorBanner = .message(msg)
            showRefreshNotice(L("notice.config_locked_or_busy"))
            return false
        }
        if let keychainErr = AppConfig.lastKeychainErrorMessage {
            lastSaveErrorBanner = .message(keychainErr)
            eventLog.log("error", "已拦截保存：\(keychainErr.text)")
            showRefreshNotice(L("notice.keychain_error_save_locked"))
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
            showRefreshNotice(L("notice.save_failed", error.localizedDescription))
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
        guard !password.isEmpty else { return L("vault.op.enter_master_password") }
        guard !isVaultMutationInProgress else { return L("vault.op.storage_busy") }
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
                return L("vault.op.unlock_interrupted_sleep")
            }
            let expectedHash = AppConfig.hashOf(rawData)
            guard AppConfig.effectiveReadURL(for: url) == readURL,
                  (try? Data(contentsOf: readURL)).map(AppConfig.hashOf) == expectedHash else {
                pendingExternalConfigReload = true
                return L("vault.op.unlock_external_changed")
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
        guard !isVaultMutationInProgress else { return L("vault.op.storage_busy") }
        guard storageConfig.rememberUnlockInKeychain, lockedEnvelope != nil else {
            return L("vault.bio_err.not_enabled")
        }
        isVaultMutationInProgress = true
        isAuthenticatingBiometrics = true
        let startEpoch = vaultLifecycleEpoch
        defer {
            isAuthenticatingBiometrics = false
            finishVaultMutationAndDrainPending()
        }

        // Authenticate the Mac owner FIRST — NEVER load raw 256-bit key bytes from Keychain before Touch ID passes!
        let authOutcome = await ConfigCrypto.authenticateOwner(reason: L("vault.bio_unlock_reason"))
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
            return L("vault.op.bio_interrupted_sleep")
        }

        let url = AppConfig.configURL
        let record: ConfigCrypto.RememberedUnlockRecord
        switch ConfigCrypto.loadRememberedUnlockRecordResult(configURL: url) {
        case .found(let rec):
            record = rec
        case .error(let status):
            // Transient Keychain lock / ACL cancel: DO NOT wipe storage.json metadata!
            reactivatePopoverForPasswordInput()
            return L("vault.op.keychain_read_failed", status)
        case .notFound:
            clearRememberedSaltMetadataOnDisk(at: url)
            reactivatePopoverForPasswordInput()
            return L("vault.op.keychain_not_found")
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
                return L("vault.op.keychain_stale_rekey")
            }
            return L("vault.op.auth_failed_tampered")
        } catch {
            pendingExternalConfigReload = true
            reactivatePopoverForPasswordInput()
            return L("vault.op.unlock_failed", error.localizedDescription)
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
            let msg = LocalizedMessage("config.err.storage_corrupt_guard_paused", storageErr.localizedDescription)
            AppConfig.lastStorageErrorMessage = msg
            AppConfig.lastLoadErrorMessage = msg
            configLoadErrorBanner = .message(msg)
            eventLog.log("error", msg.text)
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

        biometryKind = ConfigCrypto.queryBiometryKind()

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
        scheduleAutoUpdateCheckIfEnabled()
    }

    func lockVault(reason: String = "用户手动锁定", speculativePlaintext: Bool = false) {
        guard storageConfig.encryptionEnabled, !isLocked else { return }
        if isTransferBusy {
            showRefreshNotice(L("notice.lock_blocked_transfer"))
            return
        }
        if isInstallingVerifiedUpdate {
            return
        }
        if isUpdatingApp {
            cancelUpdate()
        }
        autoUpdateCheckTask?.cancel()
        autoUpdateCheckTask = nil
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
        biometryKind = ConfigCrypto.queryBiometryKind()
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
        guard !isVaultMutationInProgress else { return L("vault.op.storage_busy") }
        guard !isTransferBusy else { return L("vault.op.transfer_busy_enable_enc") }
        // Re-check live storage.json BEFORE reading cached storage errors so repairing/removing a corrupt
        // storage.json immediately unblocks enabling encryption and reloads real deviceID/customDir.
        let url = AppConfig.configURL
        switch StorageConfig.loadStrict(for: url) {
        case .failed(let storageErr):
            return L("vault.op.storage_corrupt_enable_enc", storageErr.localizedDescription)
        case .loaded(let diskStorage) where diskStorage.encryptionEnabled && !storageConfig.encryptionEnabled && !ConfigVaultSession.shared.isUnlocked(for: url):
            return L("vault.op.storage_mode_mismatch_enable_enc")
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            if isLocked || pendingRelockReason != nil {
                return ConfigCryptoError.vaultLocked.localizedDescription
            }
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                AppConfig.lastStorageErrorMessage = nil
                if AppConfig.lastLoadErrorMessage == prevStorageErr { AppConfig.lastLoadErrorMessage = nil }
                if configLoadErrorBanner == .message(prevStorageErr) { configLoadErrorBanner = nil }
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
            return L("vault.op.read_existing_failed_abort", error.localizedDescription)
        }
        if let prevRawData, ConfigCrypto.isEncryptedEnvelope(prevRawData) {
            return L("vault.op.already_encrypted_on_disk")
        }
        let prevHash = prevRawData.map(AppConfig.hashOf)
        if let prevRawData, !prevRawData.isEmpty, let prevHash {
            if let savedHash = AppConfig.lastSavedHash {
                guard AppConfig.hashMatches(prevHash, savedHash) else {
                    return L("vault.op.external_changed_reload")
                }
            } else {
                return L("vault.op.unloaded_file_reload")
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
                return L("vault.op.state_changed_abort")
            }
            let currentDiskHash: String?
            do {
                currentDiskHash = try AppConfig.readExistingData(at: readURL).map(AppConfig.hashOf)
            } catch {
                return L("vault.op.read_during_op_failed", error.localizedDescription)
            }
            guard currentDiskHash == prevHash else {
                return L("vault.op.external_changed_during_op")
            }
            if readURL != url {
                let primaryCurrent: Data?
                do {
                    primaryCurrent = try AppConfig.readExistingData(at: url)
                } catch {
                    return L("vault.op.target_unreadable_during_op", error.localizedDescription)
                }
                guard primaryCurrent == nil else {
                    return L("vault.op.target_appeared_during_op")
                }
            }
            switch StorageConfig.loadStrict(for: url) {
            case .failed(let storageErr):
                return L("vault.op.storage_unreadable_during_op", storageErr.localizedDescription)
            case .loaded(let diskStorage) where diskStorage.encryptionEnabled:
                return L("vault.op.storage_became_encrypted")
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
                        ? L("vault.op.enc_readback_rolled_back")
                        : L("vault.op.enc_readback_rollback_failed", url.path)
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
                showRefreshNotice(L("notice.encryption_enabled"))
                return nil
            } catch {
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
                if rolledBack && readURL != url {
                    AppConfig.lastSavedHash = prevHash
                }
                return rolledBack
                    ? L("vault.op.save_failed_rolled_back", error.localizedDescription)
                    : L("vault.op.save_failed_rollback_failed", url.path, error.localizedDescription)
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
        guard !isVaultMutationInProgress else { return L("vault.op.storage_busy") }
        guard !isTransferBusy else { return L("vault.op.transfer_busy_change_pwd") }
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
                return L("vault.op.read_current_failed")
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
            return L("vault.op.external_newer_rev_reload", existingEnv.revision)
        }
        let prevHash = AppConfig.hashOf(prevRawData)
        if let savedHash = AppConfig.lastSavedHash {
            guard AppConfig.hashMatches(prevHash, savedHash) else {
                return L("vault.op.external_changed_reload")
            }
        } else {
            return L("vault.op.unverified_reload_first")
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
            return L("vault.err.detail.revision_max")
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
                return L("vault.op.state_changed_abort")
            }
            let currentDiskHash: String?
            do {
                currentDiskHash = try AppConfig.readExistingData(at: readURL).map(AppConfig.hashOf)
            } catch {
                return L("vault.op.read_during_op_failed", error.localizedDescription)
            }
            guard currentDiskHash == prevHash else {
                return L("vault.op.external_changed_during_op")
            }
            if readURL != url {
                let primaryCurrent: Data?
                do {
                    primaryCurrent = try AppConfig.readExistingData(at: url)
                } catch {
                    return L("vault.op.target_unreadable_during_op", error.localizedDescription)
                }
                guard primaryCurrent == nil else {
                    return L("vault.op.target_appeared_during_op")
                }
            }
            if case .failed(let storageErr) = StorageConfig.loadStrict(for: url) {
                return L("vault.op.storage_unreadable_during_op", storageErr.localizedDescription)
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
                        ? L("vault.op.rekey_readback_rolled_back")
                        : L("vault.op.rekey_readback_rollback_failed", url.path)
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
                showRefreshNotice(L("notice.password_changed"))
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
                    ? L("vault.op.save_failed_rolled_back", error.localizedDescription)
                    : L("vault.op.save_failed_rollback_failed", url.path, error.localizedDescription)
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
        guard !isVaultMutationInProgress else { return L("vault.op.storage_busy") }
        guard !isTransferBusy else { return L("vault.op.transfer_busy_disable_enc") }
        if let storageErr = guardStorageWritableForMutation(at: url) {
            return storageErr
        }
        let readURL = AppConfig.effectiveReadURL(for: url)
        let prevRawData: Data
        do {
            guard let existing = try AppConfig.readExistingData(at: readURL), !existing.isEmpty else {
                return L("vault.op.read_current_failed")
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
            return L("vault.op.external_newer_rev_reload", existingEnv.revision)
        }
        let prevHash = AppConfig.hashOf(prevRawData)
        if let savedHash = AppConfig.lastSavedHash {
            guard AppConfig.hashMatches(prevHash, savedHash) else {
                return L("vault.op.external_changed_reload")
            }
        } else {
            return L("vault.op.unverified_reload_first")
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
            return L("vault.op.state_changed_abort")
        }
        let currentDiskHash: String?
        do {
            currentDiskHash = try AppConfig.readExistingData(at: readURL).map(AppConfig.hashOf)
        } catch {
            return L("vault.op.read_during_op_failed", error.localizedDescription)
        }
        guard currentDiskHash == prevHash else {
            return L("vault.op.external_changed_during_op")
        }
        if readURL != url {
            let primaryCurrent: Data?
            do {
                primaryCurrent = try AppConfig.readExistingData(at: url)
            } catch {
                return L("vault.op.target_unreadable_during_op", error.localizedDescription)
            }
            guard primaryCurrent == nil else {
                return L("vault.op.target_appeared_during_op")
            }
        }
        if case .failed(let storageErr) = StorageConfig.loadStrict(for: url) {
            return L("vault.op.storage_unreadable_during_op", storageErr.localizedDescription)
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
                    ? L("vault.op.plain_readback_rolled_back")
                    : L("vault.op.plain_readback_rollback_failed", url.path)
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
            let prevStorageErr = AppConfig.lastStorageErrorMessage
            AppConfig.lastSavedHash = AppConfig.hashOf(plainData)
            AppConfig.isLocked = false
            AppConfig.lockedEnvelopeInfo = nil
            AppConfig.lastStorageErrorMessage = nil
            if let prevStorageErr {
                if AppConfig.lastLoadErrorMessage == prevStorageErr { AppConfig.lastLoadErrorMessage = nil }
                if configLoadErrorBanner == .message(prevStorageErr) { configLoadErrorBanner = nil }
            }
            lastSaveError = nil

            storageConfig = newStorage
            localAutoSweepGuardActive = false
            engine.suppressAutoSweepLocally = false
            pendingCloudConflict = nil
            cloudSyncStatusBanner = nil
            cloudSyncErrorBanner = nil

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
                    showRefreshNotice(L("notice.plaintext_cloud_delete_failed"))
                    return nil
                }
            }

            eventLog.log("info", "已关闭本地配置加密并恢复明文保存（iCloud 同步已自动关闭）")
            showRefreshNotice(L("notice.encryption_disabled"))
            return nil
        } catch {
            let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: url)
            if rolledBack && readURL != url {
                AppConfig.lastSavedHash = prevHash
            }
            return rolledBack
                ? L("vault.op.save_failed_rolled_back", error.localizedDescription)
                : L("vault.op.save_failed_rollback_failed", url.path, error.localizedDescription)
        }
    }

    /// Guards `storage.json` mutations so a corrupt, dangling-symlink, or `chmod 000` `storage.json`
    /// is NEVER overwritten with a synthetic fallback `StorageConfig`, and automatically reloads the
    /// real on-disk `StorageConfig` if a previously failed `storage.json` was repaired by the user.
    private func guardStorageWritableForMutationMessage(at url: URL = AppConfig.configURL) -> LocalizedMessage? {
        switch StorageConfig.loadStrict(for: url) {
        case .failed(let storageErr):
            let sMsg = LocalizedMessage("vault.op.storage_corrupt_abort", storageErr.localizedDescription)
            let prevStorageErr = AppConfig.lastStorageErrorMessage
            if AppConfig.lastLoadErrorMessage == nil || AppConfig.lastLoadErrorMessage == prevStorageErr {
                AppConfig.lastLoadErrorMessage = sMsg
            }
            if configLoadErrorBanner == nil || (prevStorageErr != nil && configLoadErrorBanner == .message(prevStorageErr!)) {
                configLoadErrorBanner = .message(sMsg)
            }
            AppConfig.lastStorageErrorMessage = sMsg
            eventLog.log("error", sMsg.text)
            return sMsg
        case .loaded(let diskStorage) where diskStorage.encryptionEnabled && !storageConfig.encryptionEnabled && !ConfigVaultSession.shared.isUnlocked(for: url):
            let sMsg = LocalizedMessage("vault.op.storage_mode_mismatch_save")
            let prevStorageErr = AppConfig.lastStorageErrorMessage
            if AppConfig.lastLoadErrorMessage == nil || AppConfig.lastLoadErrorMessage == prevStorageErr {
                AppConfig.lastLoadErrorMessage = sMsg
            }
            if configLoadErrorBanner == nil || (prevStorageErr != nil && configLoadErrorBanner == .message(prevStorageErr!)) {
                configLoadErrorBanner = .message(sMsg)
            }
            AppConfig.lastStorageErrorMessage = sMsg
            eventLog.log("error", sMsg.text)
            return sMsg
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            if isLocked || pendingRelockReason != nil {
                return LocalizedMessage("vault.err.vault_locked")
            }
            return nil
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                AppConfig.lastStorageErrorMessage = nil
                if AppConfig.lastLoadErrorMessage == prevStorageErr { AppConfig.lastLoadErrorMessage = nil }
                if configLoadErrorBanner == .message(prevStorageErr) { configLoadErrorBanner = nil }
            }
            return nil
        }
    }

    private func guardStorageWritableForMutation(at url: URL = AppConfig.configURL) -> String? {
        guardStorageWritableForMutationMessage(at: url)?.text
    }

    @discardableResult
    func setRememberUnlockInKeychain(_ enabled: Bool) -> String? {
        recordUserActivity()
        guard storageConfig.encryptionEnabled, !isLocked, pendingRelockReason == nil, ConfigVaultSession.shared.isUnlocked else {
            return L("vault.op.unlock_first")
        }
        let url = AppConfig.configURL
        if let storageErr = guardStorageWritableForMutation(at: url) { return storageErr }
        var updated = storageConfig
        if enabled {
            guard let exported = ConfigVaultSession.shared.exportKeyForKeychain() else {
                return L("vault.op.session_not_ready")
            }
            defer { exported.keyBox.wipe() }
            guard ConfigCrypto.storeRememberedUnlockKey(
                keyBox: exported.keyBox,
                salt: exported.salt,
                iterations: exported.iterations,
                configURL: url
            ) else {
                return L("vault.op.keychain_write_failed")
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
                return L("vault.op.save_storage_failed", error.localizedDescription)
            }
        } else {
            guard ConfigCrypto.clearRememberedUnlockKey(configURL: url) else {
                return L("vault.op.keychain_delete_failed")
            }
            updated.rememberUnlockInKeychain = false
            updated.rememberedSalt = ""
            updated.rememberedIterations = 0
            do {
                try updated.save(for: url)
                storageConfig = updated
                return nil
            } catch {
                return L("vault.op.save_storage_failed", error.localizedDescription)
            }
        }
    }

    func setAutoLockMinutes(_ minutes: Int) {
        recordUserActivity()
        guard storageConfig.encryptionEnabled, !isLocked, pendingRelockReason == nil, ConfigVaultSession.shared.isUnlocked else { return }
        if guardStorageWritableForMutation() != nil {
            if !isLocked && pendingRelockReason == nil {
                showRefreshNotice(L("notice.storage_error_autolock"))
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
                return L("cloud.op.require_encryption")
            }
            guard CloudSyncService.syncFileURL(for: storageConfig) != nil else {
                return L("cloud.op.dir_not_found")
            }
            var updated = storageConfig
            updated.iCloudSyncEnabled = true
            do {
                try updated.save()
                storageConfig = updated
            } catch {
                return L("cloud.op.save_sync_failed", error.localizedDescription)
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
            cloudSyncErrorBanner = nil
            cloudSyncStatusBanner = nil
            eventLog.log("info", "已关闭 iCloud Drive 加密同步（本地加密配置保留不变）")
            return nil
        }
    }

    func chooseCustomICloudDirectory(completion: @escaping @MainActor (String?) -> Void) {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else {
            completion(L("cloud.op.unlock_before_dir"))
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
            self.cloudSyncErrorBanner = nil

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
                completion(L("cloud.op.save_dir_failed", error.localizedDescription))
            }
        }
    }

    func resetCustomICloudDirectory() {
        recordUserActivity()
        guard !isLocked, pendingRelockReason == nil else { return }
        if guardStorageWritableForMutation() != nil {
            if !isLocked && pendingRelockReason == nil {
                showRefreshNotice(L("notice.storage_error_sync_dir"))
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
        cloudSyncErrorBanner = nil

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
                showRefreshNotice(L("notice.storage_error_guard"))
            }
            return
        }
        clearLocalAutoSweepGuard()
        eventLog.log("info", "已在本机确认允许自动转账总开关生效")
        showRefreshNotice(L("notice.guard_approved"))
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
            let msg = LocalizedMessage("config.err.storage_unreadable", storageErr.localizedDescription)
            let prevStorageErr = AppConfig.lastStorageErrorMessage
            if AppConfig.lastLoadErrorMessage == nil || AppConfig.lastLoadErrorMessage == prevStorageErr {
                AppConfig.lastLoadErrorMessage = msg
            }
            if configLoadErrorBanner == nil || (prevStorageErr != nil && configLoadErrorBanner == .message(prevStorageErr!)) {
                configLoadErrorBanner = .message(msg)
            }
            AppConfig.lastStorageErrorMessage = msg
            eventLog.log("error", msg.text)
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
            let sMsg = LocalizedMessage("cloud.err.storage_corrupt_paused", storageErr.localizedDescription)
            let prevStorageErr = AppConfig.lastStorageErrorMessage
            if AppConfig.lastLoadErrorMessage == nil || AppConfig.lastLoadErrorMessage == prevStorageErr {
                AppConfig.lastLoadErrorMessage = sMsg
            }
            if configLoadErrorBanner == nil || (prevStorageErr != nil && configLoadErrorBanner == .message(prevStorageErr!)) {
                configLoadErrorBanner = .message(sMsg)
            }
            AppConfig.lastStorageErrorMessage = sMsg
            cloudSyncErrorBanner = .message(sMsg)
            eventLog.log("error", sMsg.text)
            return false
        case .loaded(let diskStorage):
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: prevStorageErr)
            }
            return storageConfig.iCloudSyncEnabled && storageConfig.encryptionEnabled && !isLocked && pendingRelockReason == nil
        case .notFound:
            if let prevStorageErr = AppConfig.lastStorageErrorMessage {
                AppConfig.lastStorageErrorMessage = nil
                if AppConfig.lastLoadErrorMessage == prevStorageErr { AppConfig.lastLoadErrorMessage = nil }
                if configLoadErrorBanner == .message(prevStorageErr) { configLoadErrorBanner = nil }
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
            cloudSyncErrorBanner = nil
            cloudSyncStatusBanner = .key("cloud.status.pushed", ["\(rev)"])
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
            cloudSyncErrorBanner = nil
            // Keep in-memory & on-disk sync baseline aligned (e.g. after CLI.generate --save pushed while GUI ran).
            if let env = try? ConfigCrypto.inspectEnvelope(localData) {
                if storageConfig.lastSyncedRevision != env.revision || storageConfig.lastSyncedEnvelopeHash != localHashBefore {
                    persistCloudSyncStorageMetadata(revision: env.revision, envelopeHash: localHashBefore, syncedAt: nil, at: localURL)
                }
                cloudSyncStatusBanner = .key("cloud.status.synced_rev", ["\(env.revision)"])
            } else {
                cloudSyncStatusBanner = .key("cloud.status.synced")
            }
        case .downloadingPlaceholder:
            cloudSyncStatusBanner = .key("cloud.status.waiting_download")
            cloudSyncErrorBanner = .key("cloud.err.placeholder_push_paused")
        case .conflict(let info):
            pendingCloudConflict = info
            cloudSyncErrorBanner = .key("cloud.err.conflict_push", ["\(info.localRevision)", "\(info.remoteRevision)"])
            eventLog.log("warn", cloudSyncError ?? "")
        case .unavailable(let msg), .failed(let msg):
            cloudSyncErrorBanner = .message(msg)
            eventLog.log("warn", "iCloud 同步提示：\(msg.text)")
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
            cloudSyncErrorBanner = .key("cloud.err.read_local_pull_paused", [error.localizedDescription])
            eventLog.log("error", cloudSyncError ?? "")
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
            cloudSyncErrorBanner = .key("cloud.err.read_local_verify_abort", [error.localizedDescription])
            eventLog.log("error", cloudSyncError ?? "")
            return
        }
        var localChanged = (currentLocalHash != localHashBefore)
        if !localChanged && readURL != localURL {
            do {
                if try AppConfig.readExistingData(at: localURL) != nil {
                    localChanged = true
                }
            } catch {
                cloudSyncErrorBanner = .key("cloud.err.target_unreadable_verify_abort", [error.localizedDescription])
                eventLog.log("error", cloudSyncError ?? "")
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
            cloudSyncErrorBanner = nil
            if let localData, let env = try? ConfigCrypto.inspectEnvelope(localData) {
                let hash = AppConfig.hashOf(localData)
                // Only write storage.json when revision/hash actually changed (prevents self-watcher loops).
                if storageConfig.lastSyncedRevision != env.revision || storageConfig.lastSyncedEnvelopeHash != hash {
                    persistCloudSyncStorageMetadata(revision: env.revision, envelopeHash: hash, syncedAt: nil, at: localURL)
                }
                cloudSyncStatusBanner = .key("cloud.status.synced_rev", ["\(env.revision)"])
            } else {
                cloudSyncStatusBanner = .key("cloud.status.synced")
            }
        case .noRemoteFile, .localAhead:
            await performSinglePush(forceOverwrite: false, generation: generation)
        case .downloadingPlaceholder:
            cloudSyncStatusBanner = .key("cloud.status.downloading")
            cloudSyncErrorBanner = .key("cloud.err.placeholder_pull_triggered")
        case .conflict(let info):
            pendingCloudConflict = info
            cloudSyncErrorBanner = .key("cloud.err.conflict_pull", ["\(info.localRevision)", "\(info.remoteRevision)"])
            eventLog.log("warn", cloudSyncError ?? "")
        case .unavailable(let msg), .failed(let msg):
            cloudSyncErrorBanner = .message(msg)
            eventLog.log("warn", "iCloud 拉取失败：\(msg.text)")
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
        guard !password.isEmpty else { return L("cloud.op.enter_remote_password") }
        guard !isLocked, pendingRelockReason == nil, !isVaultMutationInProgress, ConfigVaultSession.shared.isUnlocked else {
            return L("cloud.op.conflict_locked_or_busy")
        }
        guard !isTransferBusy else {
            return L("cloud.op.conflict_transfer_busy")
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
                return L("cloud.op.verify_interrupted_abort")
            }
            let localURL = AppConfig.configURL
            let readURL = AppConfig.effectiveReadURL(for: localURL)
            let prevSavedHash = AppConfig.lastSavedHash
            let prevLocalData: Data?
            do {
                prevLocalData = try AppConfig.readExistingData(at: readURL)
            } catch {
                return L("cloud.op.read_local_cancel_overwrite", error.localizedDescription)
            }
            let primaryPrevData: Data? = (readURL == localURL) ? prevLocalData : nil
            var updatedStorage: StorageConfig
            switch StorageConfig.loadStrict(for: localURL) {
            case .failed(let storageErr):
                return L("vault.op.storage_unreadable_during_op", storageErr.localizedDescription)
            case .loaded(let diskStorage):
                updatedStorage = diskStorage
            case .notFound:
                updatedStorage = storageConfig
            }
            updatedStorage.encryptionEnabled = true
            if let oldLocal = prevLocalData, !oldLocal.isEmpty {
                guard CloudSyncService.saveConflictBackup(oldLocal, in: localURL.deletingLastPathComponent(), label: "pre-rekey") != nil else {
                    return L("cloud.op.backup_local_failed")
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
                cloudSyncErrorBanner = nil
                cloudSyncStatusBanner = .key("cloud.status.verified_synced", ["\(env.revision)"])
                config = decoded
                cloudPullEpoch &+= 1
                rearmConfigWatcherIfEffectivePathChanged()
                engine.refreshConfig(decoded)
                eventLog.log("info", "已验证新主密码并采用 iCloud 云端加密配置（rev #\(env.revision)）")
                showRefreshNotice(L("notice.cloud_verified_adopted"))
                return nil
            } catch {
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: localURL)
                if rolledBack && readURL != localURL {
                    AppConfig.lastSavedHash = prevSavedHash
                }
                return rolledBack
                    ? L("vault.op.save_failed_rolled_back", error.localizedDescription)
                    : L("vault.op.save_failed_rollback_failed", localURL.path, error.localizedDescription)
            }
        }
    }

    @discardableResult
    func resolveCloudConflict(useRemote: Bool) -> String? {
        recordUserActivity()
        guard let conflict = pendingCloudConflict else { return nil }
        guard !isLocked, pendingRelockReason == nil, !isVaultMutationInProgress, ConfigVaultSession.shared.isUnlocked else {
            return L("cloud.op.conflict_locked_or_busy")
        }
        guard !isTransferBusy else {
            return L("cloud.op.conflict_transfer_busy")
        }
        if let storageErr = guardStorageWritableForMutationMessage(at: AppConfig.configURL) {
            if !isLocked && pendingRelockReason == nil {
                cloudSyncErrorBanner = .message(storageErr)
            }
            return storageErr.text
        }
        if useRemote {
            guard let env = try? ConfigCrypto.inspectEnvelope(conflict.remoteData) else {
                return L("cloud.op.remote_invalid")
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
                    cloudSyncErrorBanner = .key("vault.op.external_newer_rev_reload", ["\(existingEnv.revision)"])
                    return cloudSyncError
                }
                let existingHash = AppConfig.hashOf(existingData)
                if let savedHash = AppConfig.lastSavedHash {
                    guard AppConfig.hashMatches(existingHash, savedHash) else {
                        cloudSyncErrorBanner = .key("vault.op.external_changed_reload")
                        return cloudSyncError
                    }
                } else {
                    cloudSyncErrorBanner = .key("vault.op.unverified_reload_first")
                    return cloudSyncError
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
                cloudSyncErrorBanner = .key("vault.err.detail.revision_max")
                return cloudSyncError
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
                cloudSyncErrorBanner = .key("cloud.err.reseal_overwrite_failed", [error.localizedDescription])
                return cloudSyncError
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
            cloudSyncErrorBanner = .key("cloud.err.transfer_resync_later")
            return cloudSyncError
        }
        let localURL = AppConfig.configURL
        let readURL = AppConfig.effectiveReadURL(for: localURL)
        // Fail closed BEFORE overwriting config.json if storage.json is unreadable/corrupt,
        // so dual-Mac `localAutoSweepGuardActive` and `lastSynced*` baseline are always durably persisted!
        if let storageErr = guardStorageWritableForMutationMessage(at: localURL) {
            if isLocked || pendingRelockReason != nil {
                return nil
            }
            cloudSyncErrorBanner = .message(storageErr)
            return storageErr.text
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
                    cloudSyncErrorBanner = .key("cloud.op.read_local_cancel_overwrite", [error.localizedDescription])
                    return cloudSyncError
                }
                if let oldLocal, !oldLocal.isEmpty {
                    guard CloudSyncService.saveConflictBackup(oldLocal, in: localURL.deletingLastPathComponent(), label: "local") != nil else {
                        cloudSyncErrorBanner = .key("cloud.op.backup_local_failed")
                        return cloudSyncError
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
            cloudSyncErrorBanner = nil
            cloudSyncStatusBanner = .key("cloud.status.pulled", ["\(envelope.revision)"])
            config = decoded
            cloudPullEpoch &+= 1
            rearmConfigWatcherIfEffectivePathChanged()
            engine.refreshConfig(decoded)
            eventLog.log("info", "已从 iCloud Drive 拉取最新加密配置（rev #\(envelope.revision)）")
            if effectiveFromDifferentDevice && decoded.settings.autoSweepMaster {
                showRefreshNotice(L("notice.cloud_pulled_guard_paused"))
            } else {
                showRefreshNotice(L("notice.cloud_pulled_latest"))
            }
            return nil
        } catch ConfigCryptoError.invalidPasswordOrTampered {
            // NEVER auto-overwrite local config.json, wipe Keychain, or lock out the user based on an
            // unauthenticated remote envelope (prevents unauthenticated cloud DoS / lockout).
            // Distinguish genuine salt/iterations mismatch (other Mac rotated master password or separate vault)
            // from same-salt GCM tag corruption, and keep local config intact until authenticated!
            guard ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: envelope) else {
                cloudSyncErrorBanner = .key("cloud.err.remote_auth_tampered")
                eventLog.log("error", cloudSyncError ?? "")
                return cloudSyncError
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
            cloudSyncErrorBanner = .key("cloud.err.remote_rekeyed", ["\(envelope.revision)"])
            eventLog.log("warn", cloudSyncError ?? "")
            return cloudSyncError
        } catch {
            cloudSyncErrorBanner = .key("cloud.err.parse_failed", [error.localizedDescription])
            eventLog.log("error", cloudSyncError ?? "")
            return cloudSyncError
        }
    }

    /// Restores an existing encrypted config from iCloud Drive onto this Mac (works both unlocked and while locked).
    /// Accepts an optional `customDirectoryPath` override so `RestoreFromICloudSheet` NEVER mutates
    /// `storage.json` before password verification & restore actually succeed.
    func restoreFromICloud(password: String, customDirectoryPath: String? = nil) async -> String? {
        guard !isVaultMutationInProgress else { return L("vault.op.storage_busy") }
        guard !isTransferBusy else { return L("cloud.op.transfer_busy_restore") }
        guard !password.isEmpty else { return L("cloud.op.enter_remote_password") }

        let preLocalURL = AppConfig.configURL
        var probeStorage: StorageConfig
        switch StorageConfig.loadStrict(for: preLocalURL) {
        case .failed(let storageErr):
            return L("vault.op.storage_corrupt_abort", storageErr.localizedDescription)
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
            return L("cloud.op.dir_not_found")
        }
        if CloudSyncService.isEvictedPlaceholder(at: cloudURL) {
            return L("cloud.op.downloading_retry")
        }

        isVaultMutationInProgress = true
        let startEpoch = vaultLifecycleEpoch
        let startedLocked = isLocked
        defer { finishVaultMutationAndDrainPending() }

        // Coordinated read + PBKDF2 decryption off MainActor.
        let decResult: Result<(AppConfig, EncryptedConfigEnvelope, SecureKeyBox, Data, Data), Error> = await Task.detached(priority: .userInitiated) {
            do {
                guard let remoteData = try CloudSyncService.coordinatedRead(at: cloudURL) else {
                    throw NSError(domain: "CloudSync", code: -1, userInfo: [NSLocalizedDescriptionKey: L("cloud.op.file_not_found", cloudURL.path)])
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
                return L("cloud.op.restore_interrupted_sleep")
            }
            guard !isTransferBusy else { return L("cloud.op.transfer_busy_restore") }

            let localURL = AppConfig.configURL
            let readURL = AppConfig.effectiveReadURL(for: localURL)
            let prevLocalData: Data?
            do {
                prevLocalData = try AppConfig.readExistingData(at: readURL)
            } catch {
                return L("cloud.op.read_local_cancel_overwrite", error.localizedDescription)
            }
            let primaryPrevData: Data? = (readURL == localURL) ? prevLocalData : nil
            let prevSavedHash = AppConfig.lastSavedHash
            let prevLocked = AppConfig.isLocked
            let prevLockedEnv = AppConfig.lockedEnvelopeInfo
            let prevLoadErr = AppConfig.lastLoadErrorMessage
            let prevKeychainErr = AppConfig.lastKeychainErrorMessage
            let prevStorageErr = AppConfig.lastStorageErrorMessage
            let prevSessionExport = ConfigVaultSession.shared.exportKeyForKeychain()
            let prevSessionRev = ConfigVaultSession.shared.revision
            defer { prevSessionExport?.keyBox.wipe() }

            var updatedStorage: StorageConfig
            switch StorageConfig.loadStrict(for: localURL) {
            case .failed(let storageErr):
                return L("vault.op.storage_unreadable_during_op", storageErr.localizedDescription)
            case .loaded(let diskStorage):
                updatedStorage = diskStorage
            case .notFound:
                updatedStorage = storageConfig
            }
            if let existingLocal = prevLocalData, !existingLocal.isEmpty {
                guard CloudSyncService.saveConflictBackup(existingLocal, in: localURL.deletingLastPathComponent(), label: "pre-restore") != nil else {
                    return L("cloud.op.backup_local_failed")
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
                cloudSyncErrorBanner = nil
                cloudSyncStatusBanner = .key("cloud.status.restored", ["\(env.revision)"])
                config = decoded
                cloudPullEpoch &+= 1
                let wasRunning = !prevLocked
                engine.refreshConfig(decoded, triggerRefresh: wasRunning, recordPendingReset: !prevLocked)
                engine.start()
                rearmConfigWatcherIfEffectivePathChanged()
                applyLaunchAtLogin(decoded.settings.launchAtLogin)
                startCloudWatcher()
                restartIdleAutoLockTimer()
                scheduleAutoUpdateCheckIfEnabled()
                eventLog.log("info", "已从 iCloud Drive 恢复加密配置（rev #\(env.revision)，共 \(decoded.wallets.count) 个钱包）")
                showRefreshNotice(L("notice.cloud_restored"))
                return nil
            } catch {
                // Full rollback on partial failure (Keychain was never touched before disk writes succeeded).
                let rolledBack = AppConfig.restoreRawConfigFile(primaryPrevData, at: localURL)
                AppConfig.lastSavedHash = prevSavedHash
                AppConfig.isLocked = prevLocked
                AppConfig.lockedEnvelopeInfo = prevLockedEnv
                AppConfig.lastLoadErrorMessage = prevLoadErr
                AppConfig.lastKeychainErrorMessage = prevKeychainErr
                AppConfig.lastStorageErrorMessage = prevStorageErr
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
                    ? L("vault.op.save_failed_rolled_back", error.localizedDescription)
                    : L("vault.op.save_failed_rollback_failed", localURL.path, error.localizedDescription)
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
                let msg = LocalizedMessage("config.err.external_enc_corrupt_locked")
                AppConfig.lastLoadErrorMessage = msg
                configLoadErrorBanner = .message(msg)
                eventLog.log("error", msg.text)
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
                    armPendingRelock(msg.text, overwrite: true)
                } else {
                    lockVault(reason: msg.text)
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
                    let msg = LocalizedMessage("config.err.storage_corrupt_save_paused", storageErr.localizedDescription)
                    AppConfig.lastStorageErrorMessage = msg
                    AppConfig.lastLoadErrorMessage = msg
                    self.configLoadErrorBanner = .message(msg)
                    self.eventLog.log("error", msg.text)
                case .loaded(var diskStorage):
                    diskStorage.encryptionEnabled = true
                    mergeDiskCloudBaseline(into: &diskStorage, matchingHash: hash, at: url)
                    adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: AppConfig.lastStorageErrorMessage)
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
                    let msg = LocalizedMessage("config.err.external_enc_auth_tampered")
                    AppConfig.lastSavedHash = nil
                    AppConfig.lastLoadErrorMessage = msg
                    configLoadErrorBanner = .message(msg)
                    eventLog.log("error", msg.text)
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
                AppConfig.lastKeychainErrorMessage = keychainErr
                AppConfig.lastLoadErrorMessage = keychainErr
                self.configLoadErrorBanner = .message(keychainErr)
                self.eventLog.log("error", keychainErr.text)
                if !recoveredFromSpeculativeLock {
                    self.engine.prunePendingApprovals()
                    return
                }
            } else {
                AppConfig.lastKeychainErrorMessage = nil
                // Re-check live storage.json so corrupt storage metadata is never silently cleared on reload.
                switch StorageConfig.loadStrict(for: url) {
                case .failed(let storageErr):
                    let msg = LocalizedMessage("config.err.storage_corrupt_save_paused", storageErr.localizedDescription)
                    AppConfig.lastStorageErrorMessage = msg
                    AppConfig.lastLoadErrorMessage = msg
                    self.configLoadErrorBanner = .message(msg)
                case .loaded(let s):
                    if s.encryptionEnabled {
                        let msg = LocalizedMessage("vault.op.storage_mode_mismatch_save")
                        AppConfig.lastStorageErrorMessage = msg
                        AppConfig.lastLoadErrorMessage = msg
                        self.configLoadErrorBanner = .message(msg)
                    } else {
                        AppConfig.lastStorageErrorMessage = nil
                        AppConfig.lastLoadErrorMessage = nil
                        self.configLoadErrorBanner = nil
                        self.storageConfig = s
                    }
                case .notFound:
                    AppConfig.lastStorageErrorMessage = nil
                    AppConfig.lastLoadErrorMessage = nil
                    self.configLoadErrorBanner = nil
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
            showRefreshNotice(L("notice.reload_blocked_busy"))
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
                    let msg = LocalizedMessage("config.err.enc_corrupt_locked_detail", error.localizedDescription)
                    AppConfig.lastLoadErrorMessage = msg
                    configLoadErrorBanner = .message(msg)
                    eventLog.log("error", msg.text)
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
                        armPendingRelock(msg.text, overwrite: true)
                    } else {
                        lockVault(reason: msg.text)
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
                        let msg = LocalizedMessage("config.err.storage_corrupt_save_paused", storageErr.localizedDescription)
                        AppConfig.lastStorageErrorMessage = msg
                        AppConfig.lastLoadErrorMessage = msg
                        configLoadErrorBanner = .message(msg)
                        eventLog.log("error", msg.text)
                    case .loaded(var diskStorage):
                        diskStorage.encryptionEnabled = true
                        mergeDiskCloudBaseline(into: &diskStorage, matchingHash: diskHash, at: url)
                        adoptRecoveredStorage(diskStorage, at: url, prevStorageErr: AppConfig.lastStorageErrorMessage)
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
                        let msg = LocalizedMessage("config.err.disk_enc_auth_tampered")
                        AppConfig.lastSavedHash = nil
                        AppConfig.lastLoadErrorMessage = msg
                        configLoadErrorBanner = .message(msg)
                        eventLog.log("error", msg.text)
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
                cloudSyncStatusBanner = nil
                cloudSyncErrorBanner = nil
                lockedSpeculativelyFromPlaintext = false
                pendingRelockSpeculativePlaintext = false
                isLocked = false
                lockedEnvelope = nil
                AppConfig.isLocked = false
                AppConfig.lockedEnvelopeInfo = nil
            }
            let (hydrated, keychainErr) = decoded.hydratedFromKeychainWithError(configURL: url)
            if let keychainErr {
                AppConfig.lastKeychainErrorMessage = keychainErr
                AppConfig.lastLoadErrorMessage = keychainErr
                configLoadErrorBanner = .message(keychainErr)
                eventLog.log("error", keychainErr.text)
                if self.config.wallets.contains(where: { !$0.isQueryOnly }) {
                    // Do not clobber already-hydrated signing keys when Keychain is temporarily locked,
                    // but immediately clear any stale pending auto-transfer approvals.
                    engine.prunePendingApprovals()
                    return
                }
            } else {
                AppConfig.lastKeychainErrorMessage = nil
                lastSaveErrorBanner = nil
                if let saveErr = teardownStorageSaveError {
                    let msg = LocalizedMessage("config.err.sync_storage_plaintext_failed", saveErr.localizedDescription)
                    AppConfig.lastStorageErrorMessage = msg
                    AppConfig.lastLoadErrorMessage = msg
                    configLoadErrorBanner = .message(msg)
                    eventLog.log("error", msg.text)
                } else {
                    // Re-check live storage.json so corrupt or still-encrypted storage metadata is never silently cleared.
                    switch StorageConfig.loadStrict(for: url) {
                    case .failed(let storageErr):
                        let msg = LocalizedMessage("config.err.storage_corrupt_save_paused", storageErr.localizedDescription)
                        AppConfig.lastStorageErrorMessage = msg
                        AppConfig.lastLoadErrorMessage = msg
                        configLoadErrorBanner = .message(msg)
                        eventLog.log("error", msg.text)
                    case .loaded(let s):
                        if s.encryptionEnabled {
                            let msg = LocalizedMessage("vault.op.storage_mode_mismatch_save")
                            AppConfig.lastStorageErrorMessage = msg
                            AppConfig.lastLoadErrorMessage = msg
                            configLoadErrorBanner = .message(msg)
                            eventLog.log("error", msg.text)
                        } else {
                            AppConfig.lastStorageErrorMessage = nil
                            AppConfig.lastLoadErrorMessage = nil
                            configLoadErrorBanner = nil
                            storageConfig = s
                        }
                    case .notFound:
                        AppConfig.lastStorageErrorMessage = nil
                        AppConfig.lastLoadErrorMessage = nil
                        configLoadErrorBanner = nil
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
            let msg = LocalizedMessage("config.err.reload_failed", error.localizedDescription)
            AppConfig.lastSavedHash = nil
            AppConfig.lastLoadErrorMessage = msg
            configLoadErrorBanner = .message(msg)
            eventLog.log("error", msg.text)
        }
    }

    func openConfigFile() {
        NSWorkspace.shared.open(AppConfig.effectiveReadURL())
    }

    func revealConfigInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([AppConfig.effectiveReadURL()])
    }

    // MARK: - GitHub Release Updates (Optional One-Click + Clean Swap)

    func scheduleAutoUpdateCheckIfEnabled() {
        guard configWatcherEnabled, !isLocked, config.settings.autoCheckUpdates else { return }
        guard autoUpdateCheckTask == nil, !updateState.isBusy else { return }
        if let last = lastUpdateCheckAt,
           Date().timeIntervalSince(last) < UpdateService.autoCheckIntervalSeconds {
            return
        }
        autoUpdateCheckTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self else { return }
                self.autoUpdateCheckTask = nil
                guard !self.isLocked, self.config.settings.autoCheckUpdates, !self.updateState.isBusy else { return }
                self.checkForUpdates(manual: false)
            }
        }
    }

    func checkForUpdates(manual: Bool) {
        if manual {
            recordUserActivity()
        }
        guard !isUpdateDownloadOrInstallActive else { return }
        if case .checking = updateState { return }
        autoUpdateCheckTask?.cancel()
        autoUpdateCheckTask = nil
        updateTask?.cancel()
        updateTaskGeneration &+= 1
        let gen = updateTaskGeneration
        updateState = .checking
        let currentVersion = AppInfo.shortVersion

        updateTask = Task { [weak self] in
            do {
                let outcome = try await UpdateService.checkLatestRelease(currentVersionString: currentVersion)
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    guard let self, self.updateTaskGeneration == gen else { return }
                    self.updateTask = nil
                    let now = Date()
                    self.lastUpdateCheckAt = now
                    if self.configWatcherEnabled {
                        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: Self.lastUpdateCheckDefaultsKey)
                    }
                    switch outcome {
                    case .upToDate:
                        self.availableUpdate = nil
                        self.updateState = .upToDate(now)
                    case .updateAvailable(let info):
                        self.availableUpdate = info
                        if manual && self.ignoredUpdateTag == info.tagName {
                            self.ignoredUpdateTag = ""
                            if self.configWatcherEnabled {
                                UserDefaults.standard.removeObject(forKey: Self.ignoredUpdateTagDefaultsKey)
                            }
                        }
                        self.updateState = .available(info)
                        self.eventLog.log("info", "发现 GitHub 新版本 \(info.tagName)")
                        self.events = self.eventLog.snapshot()
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard let self, self.updateTaskGeneration == gen else { return }
                    self.updateTask = nil
                    if manual {
                        self.updateState = .failed(UpdateService.localizedMessage(for: error), canRetryInstall: false)
                        self.eventLog.log("warn", "检查更新失败: \(error.localizedDescription)")
                        self.events = self.eventLog.snapshot()
                    } else {
                        self.updateState = self.availableUpdate.map { .available($0) } ?? .idle
                    }
                }
            }
        }
    }

    func startOneClickUpdate() {
        recordUserActivity()
        guard let release = availableUpdate else { return }
        guard !isUpdateDownloadOrInstallActive else { return }
        if isTransferBusy || isVaultMutationInProgress || isSyncingCloud {
            updateState = .failed(LocalizedMessage("update.busy_guard"), canRetryInstall: true)
            return
        }
        let preEligibility = UpdateService.evaluateInstallTarget()
        guard case .eligible(let initialTargetURL) = preEligibility else {
            if case .ineligible(let reason) = preEligibility {
                updateState = .failed(reason, canRetryInstall: false)
            }
            return
        }
        guard release.canOneClickInstall else {
            updateState = .failed(LocalizedMessage("update.error.missing_assets"), canRetryInstall: false)
            return
        }

        autoUpdateCheckTask?.cancel()
        autoUpdateCheckTask = nil
        updateTask?.cancel()
        updateTaskGeneration &+= 1
        let gen = updateTaskGeneration
        let currentVersion = AppInfo.shortVersion
        updateState = .downloading(release, progress: 0)

        updateTask = Task { [weak self] in
            do {
                let staged = try await UpdateService.downloadAndStageUpdate(
                    release,
                    targetAppURL: initialTargetURL,
                    currentVersionString: currentVersion,
                    onProgress: { [weak self] frac in
                        Task { @MainActor [weak self] in
                            guard let self, self.updateTaskGeneration == gen else { return }
                            if case .downloading(let rel, let cur) = self.updateState {
                                let clamped = max(cur, min(0.99, frac))
                                self.updateState = .downloading(rel, progress: clamped)
                            }
                        }
                    },
                    onPhase: { [weak self] phase in
                        Task { @MainActor [weak self] in
                            guard let self, self.updateTaskGeneration == gen else { return }
                            if case .verifying = phase, case .downloading = self.updateState {
                                self.updateState = .verifying(release)
                            }
                        }
                    }
                )
                guard !Task.isCancelled else {
                    UpdateService.removeOwnedDirectoryRecursively(staged.stageDir)
                    return
                }
                await MainActor.run {
                    guard let self, self.updateTaskGeneration == gen else {
                        UpdateService.removeOwnedDirectoryRecursively(staged.stageDir)
                        return
                    }
                    // Bump generation immediately on terminal handoff so zero late progress tasks can mutate state.
                    self.updateTaskGeneration &+= 1
                    self.updateTask = nil
                    if self.isTransferBusy || self.isVaultMutationInProgress || self.isSyncingCloud {
                        UpdateService.removeOwnedDirectoryRecursively(staged.stageDir)
                        self.updateState = .failed(LocalizedMessage("update.busy_guard"), canRetryInstall: true)
                        return
                    }
                    let eligibility = UpdateService.evaluateInstallTarget()
                    guard case .eligible(let targetAppURL) = eligibility else {
                        UpdateService.removeOwnedDirectoryRecursively(staged.stageDir)
                        if case .ineligible(let reason) = eligibility {
                            self.updateState = .failed(reason, canRetryInstall: false)
                        }
                        return
                    }
                    self.updateState = .installing(release)
                    do {
                        try UpdateService.launchAtomicSwapAndRelaunch(staged: staged, targetAppURL: targetAppURL)
                        self.terminateForVerifiedUpdate(tagName: release.tagName)
                    } catch {
                        UpdateService.removeOwnedDirectoryRecursively(staged.stageDir)
                        self.updateState = .failed(UpdateService.localizedMessage(for: error), canRetryInstall: true)
                        self.eventLog.log("error", "一键更新失败: \(error.localizedDescription)")
                        self.events = self.eventLog.snapshot()
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    guard let self, self.updateTaskGeneration == gen else { return }
                    self.updateTaskGeneration &+= 1
                    self.updateTask = nil
                    self.updateState = .failed(UpdateService.localizedMessage(for: error), canRetryInstall: true)
                    self.eventLog.log("error", "下载或校验更新失败: \(error.localizedDescription)")
                    self.events = self.eventLog.snapshot()
                }
            }
        }
    }

    /// Deterministically flushes state, wipes in-memory vault keys, closes SwiftUI sheets/modals
    /// (which otherwise cause macOS `NSApp.terminate(nil)` to silently no-op), and exits cleanly so
    /// the detached atomic swap helper can immediately swap and relaunch the verified update.
    private func terminateForVerifiedUpdate(tagName: String) {
        isInstallingVerifiedUpdate = true
        ConfigVaultSession.shared.lock()
        stopIdleAutoLockTimer()
        stopCloudWatcher()
        watcherDebounce?.cancel()
        watcherDebounce = nil
        watcherRearmRetry?.cancel()
        watcherRearmRetry = nil
        configWatcher?.cancel()
        configWatcher = nil
        engine.stop()
        eventLog.log("info", "已校验并启动更新 \(tagName)，正在重启并清理旧版本")
        eventLog.flush()

        if NSApp.modalWindow != nil {
            NSApp.abortModal()
        }
        for win in NSApp.windows {
            var top: NSWindow = win
            var stack: [NSWindow] = []
            while let sheet = top.attachedSheet {
                stack.append(sheet)
                top = sheet
            }
            for sheet in stack.reversed() {
                sheet.sheetParent?.endSheet(sheet)
            }
        }
        NSApp.terminate(nil)
        // Fallback if AppKit deferred termination due to SwiftUI sheet teardown animation.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in
            ConfigVaultSession.shared.lock()
            self?.eventLog.flush()
            Darwin.exit(0)
        }
    }

    func cancelUpdate() {
        guard !isInstallingVerifiedUpdate else { return }
        updateTaskGeneration &+= 1
        updateTask?.cancel()
        updateTask = nil
        updateState = availableUpdate.map { .available($0) } ?? .idle
    }

    func ignoreAvailableUpdate() {
        guard let rel = availableUpdate else { return }
        ignoredUpdateTag = rel.tagName
        if configWatcherEnabled {
            UserDefaults.standard.set(rel.tagName, forKey: Self.ignoredUpdateTagDefaultsKey)
        }
    }

    func openReleasePage() {
        let target = availableUpdate?.htmlURL ?? AppInfo.releasesURL
        guard UpdateService.isAllowedGitHubURL(target) else { return }
        NSWorkspace.shared.open(target)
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
        panel.title = L("panel.export_backup_title")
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
            lines.append(L("backup.header"))
            lines.append("====================")
            lines.append(L("backup.network", Format.chainName(wallet.chain)))
            lines.append(L("backup.name", wallet.name))
            lines.append(L("backup.address", resolved.error == nil ? resolved.address : L("backup.address_error", resolved.error!)))
            if !wallet.mnemonic.isEmpty {
                lines.append(L("backup.mnemonic", wallet.mnemonic))
                if !wallet.mnemonicPassphrase.isEmpty {
                    lines.append(L("backup.passphrase", wallet.mnemonicPassphrase))
                }
            }
            if !wallet.xprv.isEmpty { lines.append("xprv: \(wallet.xprv)") }
            if !wallet.privateKey.isEmpty { lines.append(L("backup.private_key", wallet.privateKey)) }
            if !wallet.derivationPath.isEmpty { lines.append(L("backup.derivation_path", wallet.derivationPath)) }
            if wallet.generated {
                lines.append(L("backup.source_generated", wallet.generatedBy))
                lines.append(L("backup.generated_at", wallet.generatedAt))
            }
            lines.append(L("backup.exported_at", "\(Date())"))
            lines.append("")
            lines.append(L("backup.warning_1"))
            lines.append(L("backup.warning_2"))
            let content = lines.joined(separator: "\n") + "\n"
            do {
                try SecureFile.writeAtomic(Data(content.utf8), to: url)
                self.eventLog.log("info", "已导出钱包备份: \(url.path)")
                self.events = self.eventLog.snapshot()
                self.showRefreshNotice(L("notice.backup_exported"))
            } catch {
                self.eventLog.log("error", "导出备份失败: \(error.localizedDescription)")
                self.events = self.eventLog.snapshot()
                self.showRefreshNotice(L("notice.backup_export_failed", error.localizedDescription))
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
        let activeLang = LocalizationManager.shared.activeLanguageCode
        if activeLang.hasPrefix("zh") {
            let isHant = activeLang.lowercased().contains("hant")
            if value >= 100_000_000 {
                return String(format: isHant ? "¥%.1f億" : "¥%.1f亿", value / 100_000_000)
            }
            if value >= 10_000 {
                return String(format: isHant ? "¥%.1f萬" : "¥%.1f万", value / 10_000)
            }
            return String(format: "¥%.0f", value)
        }
        if value >= 1_000_000 { return String(format: "¥%.1fM", value / 1_000_000) }
        if value >= 1_000 { return String(format: "¥%.1fk", value / 1_000) }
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
        case .erc20: return L("common.chain_erc20_name")
        case .tron: return "TRON (TRX)"
        case .trc20: return L("common.chain_trc20_name")
        }
    }

    static func timeAgo(_ date: Date?) -> String {
        guard let date else { return "—" }
        let interval = Date().timeIntervalSince(date)
        if interval < 60 { return L("common.ago_just_now") }
        if interval < 3600 { return L("common.ago_minutes", Int(interval / 60)) }
        if interval < 86400 { return L("common.ago_hours", Int(interval / 3600)) }
        return L("common.ago_days", Int(interval / 86400))
    }

    static func dateTime(_ date: Date?) -> String {
        guard let date else { return "—" }
        let formatter = DateFormatter()
        formatter.dateFormat = "MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }
}