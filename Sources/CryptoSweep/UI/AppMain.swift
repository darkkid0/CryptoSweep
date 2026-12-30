import AppKit
import SwiftUI

/// Menu bar (status item) application delegate.
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private static let statusBarFont = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
    // NSStatusBarButtonCell places titleRect ~1pt above the optical center of SF Symbol icons;
    // offsetting the baseline by -1pt centers digits with the icon and menu bar while omitting
    // .foregroundColor preserves native vibrancy, highlight, and inactive-display dimming.
    private static let statusBarBaselineOffset: CGFloat = -1.0

    var tickMode = false
    var sweepWalletID: String?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover!
    private var model: AppModel!
    private var globalClickMonitor: Any?
    private var localActivityMonitor: Any?
    private var lastActivityMonitorStamp: TimeInterval = 0
    private var wakeObserver: NSObjectProtocol?
    private var sleepObserver: NSObjectProtocol?

    deinit {
        removeGlobalClickMonitor()
        removeLocalActivityMonitor()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        if let sleepObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(sleepObserver)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // background agent, no Dock icon

        if tickMode {
            // Unlock encrypted config BEFORE constructing AppModel so headless --tick / --sweep
            // loads decrypted wallets cleanly.
            if !CLI.ensureUnlockedIfNeeded() {
                exit(1)
            }
        } else {
            // Clean any orphaned staging directories or old-version backup bundles left by a crash.
            UpdateService.cleanupStaleUpdateArtifacts()
        }

        model = AppModel(enableConfigWatcher: !tickMode, createConfigIfMissing: !tickMode)
        model.onSync = { [weak self] in
            self?.updateStatusTitle()
        }
        if !tickMode {
            AppLocaleState.shared.onLanguageChange = { [weak self] in
                guard let self else { return }
                self.setupMainMenu()
                self.updateStatusTitle()
            }
        }

        setupMainMenu()

        if tickMode {
            // Headless single-tick / --sweep mode: run one pass, print, flush logs, wipe session key, exit with accurate status.
            Task { @MainActor in
                @MainActor func finishAndExit(_ code: Int32) -> Never {
                    ConfigVaultSession.shared.lock()
                    model.eventLog.flush()
                    exit(code)
                }
                if let loadErr = model.configLoadError {
                    FileHandle.standardError.write(Data("⚠️ \(loadErr)\n".utf8))
                    finishAndExit(1)
                }
                if AppConfig.isLocked {
                    FileHandle.standardError.write(Data("⚠️ 配置文件已加密且未解锁。\n".utf8))
                    finishAndExit(1)
                }
                var exitCode: Int32 = 0
                if let id = sweepWalletID {
                    // Read-only balance pass so --sweep <id> NEVER triggers auto-transfers on other wallets.
                    await model.engine.runReadOnlyTick()
                    let swept = await model.engine.manualSweep(walletID: id)
                    if !swept {
                        FileHandle.standardError.write(Data("✗ --sweep \(id) 未能完成（详情见事件日志）\n".utf8))
                        exitCode = 1
                    }
                } else {
                    await model.engine.refreshNow()
                    if model.engine.lastTickSkippedDueToProcessLock {
                        FileHandle.standardError.write(Data("✗ 检测到另一 CryptoSweep 进程正占用运行锁，本次 --tick 已跳过以防并发冲突\n".utf8))
                        finishAndExit(1)
                    }
                    if model.localAutoSweepGuardActive && model.config.settings.autoSweepMaster {
                        print("ℹ️ 提示：由于此配置来自其他 Mac 的 iCloud 同步，本机自动转账保护开关处于暂停状态（需在图形界面确认后恢复自动转账）。")
                    }
                    if model.runtimes.contains(where: { $0.config.enabled && ($0.resolved.error != nil || $0.lastError != nil) }) {
                        exitCode = 1
                    }
                }
                let fiat = model.fiatCurrency
                for rt in model.runtimes {
                    var line = "\(rt.displayName): \(rt.balanceText)"
                    if let v = rt.valueCNY {
                        line += " ≈ " + Format.fiat(v, currency: fiat)
                    }
                    if let err = rt.lastError {
                        line += " [错误: \(err)]"
                    }
                    print(line)
                    for h in rt.extraHoldings {
                        let hv = h.valueCNY.map { " ≈ " + Format.fiat($0, currency: fiat) } ?? " (暂无报价)"
                        print("  + \(h.balanceText)\(hv)")
                    }
                    if rt.unpricedTokenCount > 0 {
                        print("  （另含 \(rt.unpricedTokenCount) 个未识别/未定价代币）")
                    }
                }
                print("总计 ≈ " + Format.fiat(model.totalCNY, currency: fiat))
                fflush(stdout)
                await model.flushPendingCloudPush()
                finishAndExit(exitCode)
            }
            return
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: PopoverRootView(model: model))

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            let image = NSImage(systemSymbolName: "bitcoinsign.circle", accessibilityDescription: "CryptoSweep")
            image?.isTemplate = true
            button.image = image
            button.font = Self.statusBarFont
            // Omit NSStatusBarButton.toolTip: AppKit's NSToolTipPanel frequently gets
            // mispositioned or orphaned on variable-length menu bar items across macOS versions.
            button.toolTip = nil
            button.setAccessibilityLabel("CryptoSweep")
            button.action = #selector(statusItemClicked(_:))
            button.target = self
        }

        model.start()
        sleepObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            // Execute synchronously on main queue BEFORE returning to NSWorkspace so the 256-bit
            // session key is wiped from RAM before macOS suspends/hibernates.
            MainActor.assumeIsolated {
                self?.model.handleSystemWillSleep()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.model.handleSystemDidWake()
            }
        }
        updateStatusTitle()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu (gives Cmd+Q and standard responder structure).
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: L("menu.quit_app"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+Z/X/C/V/A in TextFields inside LSUIElement popovers and sheets).
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: L("menu.edit"))
        editMenu.addItem(withTitle: L("menu.undo"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: L("menu.redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: L("menu.cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L("menu.copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L("menu.paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: L("menu.select_all"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            if hasOpenSheetOrModal() {
                // Keep active sheet / backup save panel / alert / live transfer intact and surface the topmost modal window.
                // Note: NSApp.orderedWindows omits NSPanel subclasses (NSSavePanel/NSOpenPanel/_NSAlertPanel),
                // so inspect NSApp.modalWindow, NSApp.windows, and the popover's attachedSheet chain directly.
                NSApp.activate(ignoringOtherApps: true)
                if let modalWin = NSApp.modalWindow, modalWin.isVisible {
                    modalWin.makeKeyAndOrderFront(nil)
                } else if let savePanel = NSApp.windows.first(where: { $0 is NSSavePanel && $0.isVisible }) {
                    savePanel.makeKeyAndOrderFront(nil)
                } else if var top = popover.contentViewController?.view.window {
                    while let next = top.attachedSheet, next.isVisible {
                        top = next
                    }
                    top.makeKeyAndOrderFront(nil)
                } else if let visibleSheet = NSApp.windows.first(where: { ($0.isSheet || $0.sheetParent != nil) && $0.isVisible }) {
                    visibleSheet.makeKeyAndOrderFront(nil)
                }
                return
            }
            popover.performClose(sender)
        } else {
            // Check idle auto-lock synchronously BEFORE showing the popover so an expired unlocked
            // portfolio never flashes on screen for even a single frame.
            if let model {
                MainActor.assumeIsolated {
                    _ = model.enforceIdleAutoLockIfExpired()
                }
            }
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @MainActor
    private func updateStatusTitle() {
        guard let button = statusItem?.button else { return }
        if model.isLocked {
            let lockedLabel = L("menu.status_locked")
            let image = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: lockedLabel)
            image?.isTemplate = true
            button.image = image
            button.toolTip = nil
            button.setAccessibilityLabel(lockedLabel)
            if !button.attributedTitle.string.isEmpty || !button.title.isEmpty {
                button.attributedTitle = NSAttributedString()
                button.title = ""
            }
            if button.imagePosition != .imageOnly { button.imagePosition = .imageOnly }
            return
        }
        let symbolName: String
        let statusHint: String
        if model.hasAnyError {
            symbolName = "exclamationmark.circle"
            statusHint = L("menu.status_error")
        } else if model.hasAnyPendingApproval {
            symbolName = "arrow.up.circle.fill"
            statusHint = L("menu.status_pending")
        } else if model.hasAnyReady {
            symbolName = "arrow.up.circle.fill"
            statusHint = L("menu.status_threshold")
        } else {
            symbolName = "bitcoinsign.circle"
            statusHint = ""
        }
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "CryptoSweep\(statusHint)")
        image?.isTemplate = true
        button.image = image
        button.toolTip = nil
        button.setAccessibilityLabel("CryptoSweep\(statusHint)")

        let newTitle: String
        let newPosition: NSControl.ImagePosition
        if model.config.settings.showValueInMenuBar && model.totalCNY > 0 {
            newTitle = " " + Format.fiatCompact(model.totalCNY, currency: model.fiatCurrency)
            newPosition = .imageLeading
        } else {
            newTitle = ""
            newPosition = .imageOnly
        }
        if newTitle.isEmpty {
            if !button.attributedTitle.string.isEmpty || !button.title.isEmpty {
                button.attributedTitle = NSAttributedString()
            }
        } else if button.attributedTitle.string != newTitle {
            button.attributedTitle = NSAttributedString(
                string: newTitle,
                attributes: [
                    .font: Self.statusBarFont,
                    .baselineOffset: Self.statusBarBaselineOffset
                ]
            )
        }
        if button.imagePosition != newPosition {
            button.imagePosition = newPosition
        }
    }

    func applicationDidResignActive(_ notification: Notification) {
        closePopoverIfAllowed()
    }

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        !hasOpenSheetOrModal()
    }

    func popoverDidShow(_ notification: Notification) {
        installGlobalClickMonitor()
        installLocalActivityMonitor()
        Task { @MainActor in
            self.model?.recordUserActivity()
        }
    }

    func popoverDidClose(_ notification: Notification) {
        removeGlobalClickMonitor()
        removeLocalActivityMonitor()
    }

    private func installLocalActivityMonitor() {
        removeLocalActivityMonitor()
        localActivityMonitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .keyDown, .scrollWheel]
        ) { [weak self] event in
            if let self {
                let now = ProcessInfo.processInfo.systemUptime
                if now - self.lastActivityMonitorStamp >= 5.0 {
                    self.lastActivityMonitorStamp = now
                    Task { @MainActor in
                        self.model?.recordUserActivity()
                    }
                }
            }
            return event
        }
    }

    private func removeLocalActivityMonitor() {
        if let monitor = localActivityMonitor {
            NSEvent.removeMonitor(monitor)
            localActivityMonitor = nil
        }
    }

    private func installGlobalClickMonitor() {
        removeGlobalClickMonitor()
        globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                self?.closePopoverIfAllowed()
            }
        }
    }

    private func removeGlobalClickMonitor() {
        if let monitor = globalClickMonitor {
            NSEvent.removeMonitor(monitor)
            globalClickMonitor = nil
        }
    }

    private func hasOpenSheetOrModal() -> Bool {
        if let model {
            let busyModal = MainActor.assumeIsolated {
                model.isExportPanelOpen || model.isAuthenticatingBiometrics || model.isUnlockingVault
            }
            if busyModal { return true }
        }
        if NSApp.modalWindow != nil { return true }
        if let popWindow = popover?.contentViewController?.view.window {
            if popWindow.attachedSheet != nil || !popWindow.sheets.isEmpty {
                return true
            }
        }
        return NSApp.windows.contains { ($0.isSheet || $0.sheetParent != nil || $0 is NSSavePanel) && $0.isVisible }
    }

    private func closePopoverIfAllowed() {
        guard popover != nil, popover.isShown, !hasOpenSheetOrModal() else { return }
        popover.performClose(nil)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model else { return .terminateNow }
        let busyReason: String? = MainActor.assumeIsolated {
            if model.isTransferBusy {
                return L("menu.quit_blocked_transfer")
            }
            if model.isVaultMutationBusy {
                return L("menu.quit_blocked_vault")
            }
            if model.isUpdateDownloadOrInstallActive && !model.isInstallingVerifiedUpdate {
                return L("menu.quit_blocked_update")
            }
            return nil
        }
        if let busyReason {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("menu.quit_blocked_title")
            alert.informativeText = busyReason
            alert.addButton(withTitle: L("menu.quit_wait"))
            alert.runModal()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        ConfigVaultSession.shared.lock()
        model?.eventLog.flush()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }
}

func runApp(tickMode: Bool = false, sweepWalletID: String? = nil) {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    delegate.tickMode = tickMode
    delegate.sweepWalletID = sweepWalletID
    app.delegate = delegate
    app.run()
}