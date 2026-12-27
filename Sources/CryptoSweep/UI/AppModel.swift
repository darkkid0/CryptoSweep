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

    var isTransferBusy: Bool { engine.isAnyTransferRunning }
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

    /// Called after every state sync (used to refresh the menu bar title).
    var onSync: (() -> Void)?

    private var configWatcher: DispatchSourceFileSystemObject?
    private var watcherDebounce: DispatchWorkItem?
    private var watcherRearmRetry: DispatchWorkItem?
    private var needsWatcherRearm = false
    private var lastManualRefreshAt: Date?
    private var noticeResetTask: Task<Void, Never>?
    private weak var activeExportPanel: NSSavePanel?

    init(enableConfigWatcher: Bool = true, createConfigIfMissing: Bool = true) {
        let config = AppConfig.loadOrCreate(createIfMissing: createConfigIfMissing)
        self.config = config
        self.configLoadError = AppConfig.lastLoadError
        self.eventLog = EventLog()
        if let err = AppConfig.lastLoadError {
            self.eventLog.log("error", err)
        }
        self.engine = MonitorEngine(config: config, eventLog: eventLog)
        engine.onStateChange = { [weak self] in
            self?.syncFromEngine()
        }
        engine.onConfigChange = { [weak self] in
            guard let self else { return }
            self.config = self.engine.config
            self.syncFromEngine()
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
    }

    func start() {
        engine.start()
        applyLaunchAtLogin(config.settings.launchAtLogin)
    }

    func refresh() {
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
        Task { [weak self] in
            await self?.engine.refreshNow()
            self?.isRefreshing = false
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
        eventLog.clear()
        events = eventLog.snapshot()
    }

    /// Presents an `NSSavePanel` above active popover sheets (or attached to the open sheet)
    /// and prevents opening overlapping panels concurrently.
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
        if let hostSheet = NSApp.windows.first(where: { $0.isVisible && ($0.isSheet || $0.sheetParent != nil) && !($0 is NSSavePanel) }) {
            NSApp.activate(ignoringOtherApps: true)
            panel.beginSheetModal(for: hostSheet, completionHandler: handleResponse)
        } else {
            panel.level = .statusBar
            NSApp.activate(ignoringOtherApps: true)
            panel.begin(completionHandler: handleResponse)
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func exportEvents() {
        let text = eventLog.exportText()
        let panel = NSSavePanel()
        panel.title = "导出事件日志"
        panel.nameFieldStringValue = "cryptosweep-events.log"
        panel.canCreateDirectories = true
        presentSavePanel(panel) { [weak self] response, url in
            guard let self, response == .OK, let url else { return }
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
            testnet: config.settings.testnet
        )
    }

    func autoTransferReadiness(for rt: WalletRuntime) -> AutoTransferReadiness {
        MonitorEngine.evaluateAutoTransferReadiness(
            rt: rt,
            settings: config.settings,
            allWallets: config.wallets,
            addressBook: config.addressBook
        )
    }

    func createAndVerifyVaultWallet(
        baseChain: Chain,
        name: String? = nil,
        forSourceWalletID: String? = nil
    ) async -> WalletGenerator.VerificationReport {
        await engine.createAndVerifyVaultWallet(
            baseChain: baseChain,
            name: name,
            forSourceWalletID: forSourceWalletID
        )
    }

    func loadHistory(id: String) {
        Task { [weak self] in
            await self?.engine.loadHistory(walletID: id)
        }
    }

    // MARK: - Settings / providers

    @discardableResult
    func updateSettings(_ settings: Settings) -> Bool {
        var newConfig = config
        newConfig.settings = settings
        if writeConfig(newConfig) {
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

    @discardableResult
    private func writeConfig(_ newConfig: AppConfig) -> Bool {
        if let keychainErr = AppConfig.lastKeychainError {
            lastSaveError = keychainErr
            eventLog.log("error", "已拦截保存：\(keychainErr)")
            showRefreshNotice("钥匙串读取异常，已锁定保存（请在设置中从磁盘重载）")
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
                if AppConfig.verifyPlaintextReadback(expectedWallets: saved.wallets) {
                    for w in saved.wallets {
                        KeychainHelper.delete(walletID: w.id)
                    }
                } else {
                    eventLog.log("warn", "明文回读校验未完全匹配，已保留 macOS 钥匙串副本以防密钥丢失")
                }
            }
            config = saved
            configLoadError = nil
            lastSaveError = nil
            engine.refreshConfig(saved)
            return true
        } catch {
            lastSaveError = error.localizedDescription
            eventLog.log("error", "配置保存失败: \(error.localizedDescription)")
            showRefreshNotice("保存失败：\(error.localizedDescription)")
            return false
        }
    }

    // MARK: - External config edits

    @discardableResult
    private func startConfigWatcher() -> Bool {
        watcherRearmRetry?.cancel()
        watcherRearmRetry = nil
        configWatcher?.cancel()
        configWatcher = nil
        let url = AppConfig.configURL
        let fd = open(url.path, O_EVTONLY)
        guard fd >= 0 else {
            scheduleWatcherRearmRetry()
            return false
        }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete, .extend],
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
        needsWatcherRearm = false
        return true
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
        let url = AppConfig.configURL
        guard let data = try? Data(contentsOf: url) else { return }
        let hash = AppConfig.hashOf(data)
        if hash == AppConfig.lastSavedHash { return } // our own write
        do {
            let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
            let (hydrated, keychainErr) = decoded.hydratedFromKeychainWithError(configURL: url)
            if let keychainErr {
                // Keep working in-memory hydrated wallets intact while locking saves & clearing stale approvals.
                AppConfig.lastKeychainError = keychainErr
                AppConfig.lastLoadError = keychainErr
                self.configLoadError = keychainErr
                self.eventLog.log("error", keychainErr)
                self.engine.prunePendingApprovals()
                return
            }
            AppConfig.lastKeychainError = nil
            AppConfig.lastLoadError = nil
            self.configLoadError = nil
            self.config = hydrated.sanitized()
            self.engine.refreshConfig(self.config)
            // Mark this content as known so a later revert to it is not reprocessed.
            AppConfig.lastSavedHash = hash
            self.eventLog.log("info", "检测到配置文件外部修改，已重新加载")
        } catch {
            let msg = "检测到配置文件外部修改，但解析失败，已忽略: \(error.localizedDescription)"
            self.eventLog.log("warn", msg)
        }
    }

    func reloadConfigFromDisk() {
        let url = AppConfig.configURL
        do {
            let data = try Data(contentsOf: url)
            let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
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
                AppConfig.lastLoadError = nil
                configLoadError = nil
                lastSaveError = nil
            }
            config = hydrated.sanitized()
            AppConfig.lastSavedHash = AppConfig.hashOf(data)
            engine.refreshConfig(config)
            startConfigWatcher()
            eventLog.log("info", "已从磁盘重新加载配置")
        } catch {
            let msg = "从磁盘加载配置失败: \(error.localizedDescription)"
            AppConfig.lastLoadError = msg
            configLoadError = msg
            eventLog.log("error", msg)
        }
    }

    func openConfigFile() {
        NSWorkspace.shared.open(AppConfig.configURL)
    }

    func revealConfigInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([AppConfig.configURL])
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

    private static let backupStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    /// Exports a wallet's credentials (mnemonic / private key / address) to a
    /// user-chosen file via a save panel. File is written with 0600 permissions.
    func exportWalletBackup(_ wallet: WalletConfig) {
        let resolved = WalletResolver.resolve(wallet, testnet: config.settings.testnet)
        let stamp = Self.backupStampFormatter.string(from: Date())
        let panel = NSSavePanel()
        panel.title = "导出钱包备份文件"
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "CryptoSweep-Backup-\(stamp)-\(String(wallet.id.prefix(6))).txt"
        presentSavePanel(panel) { [weak self] response, url in
            guard let self, response == .OK, let url else { return }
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