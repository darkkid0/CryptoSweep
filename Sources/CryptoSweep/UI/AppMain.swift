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
    private var wakeObserver: NSObjectProtocol?

    deinit {
        removeGlobalClickMonitor()
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory) // background agent, no Dock icon

        model = AppModel(enableConfigWatcher: !tickMode, createConfigIfMissing: !tickMode)
        model.onSync = { [weak self] in
            Task { @MainActor in
                self?.updateStatusTitle()
            }
        }

        setupMainMenu()

        if tickMode {
            // Headless single-tick / --sweep mode: run one pass, print, flush logs, exit with accurate status.
            Task {
                if let loadErr = model.configLoadError {
                    print("⚠️ \(loadErr)")
                    fflush(stdout)
                    model.eventLog.flush()
                    exit(1)
                }
                var exitCode: Int32 = 0
                if let id = sweepWalletID {
                    // Read-only balance pass so --sweep <id> NEVER triggers auto-transfers on other wallets.
                    await model.engine.runReadOnlyTick()
                    let swept = await model.engine.manualSweep(walletID: id)
                    if !swept {
                        print("✗ --sweep \(id) 未能完成（详情见事件日志）")
                        exitCode = 1
                    }
                } else {
                    await model.engine.refreshNow()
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
                model.eventLog.flush()
                exit(exitCode)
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
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.model.engine.refreshAfterWake()
            }
        }
        updateStatusTitle()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu (gives Cmd+Q and standard responder structure).
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "退出 CryptoSweep", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables Cmd+Z/X/C/V/A in TextFields inside LSUIElement popovers and sheets).
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = editMenu.addItem(withTitle: "重做", action: Selector(("redo:")), keyEquivalent: "Z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            if hasOpenSheetOrModal() {
                // Keep active sheet / backup save panel / live transfer intact and surface the topmost modal window.
                NSApp.activate(ignoringOtherApps: true)
                if let savePanel = NSApp.windows.first(where: { $0 is NSSavePanel && $0.isVisible }) {
                    savePanel.makeKeyAndOrderFront(nil)
                } else if let sheet = NSApp.windows.first(where: { ($0.isSheet || $0.sheetParent != nil) && $0.isVisible }) {
                    sheet.makeKeyAndOrderFront(nil)
                } else {
                    popover.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
                }
                return
            }
            popover.performClose(sender)
        } else {
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @MainActor
    private func updateStatusTitle() {
        guard let button = statusItem?.button else { return }
        let symbolName: String
        let statusHint: String
        if model.hasAnyError {
            symbolName = "exclamationmark.circle"
            statusHint = "（存在查询异常）"
        } else if model.hasAnyPendingApproval {
            symbolName = "arrow.up.circle.fill"
            statusHint = "（有钱包待确认转出）"
        } else if model.hasAnyReady {
            symbolName = "arrow.up.circle.fill"
            statusHint = "（有钱包已达阈值）"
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
    }

    func popoverDidClose(_ notification: Notification) {
        removeGlobalClickMonitor()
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
            let exporting = MainActor.assumeIsolated {
                model.isExportPanelOpen
            }
            if exporting { return true }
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