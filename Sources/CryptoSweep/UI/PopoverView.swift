import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Sheet routing

enum ActiveSheet: Identifiable {
    case detail(String)
    case transfer(walletID: String, preselectedAssetID: String?, jumpToConfirm: Bool, initialSnapshot: AddressLookupResult? = nil)
    case editor(WalletConfig?, initialNotice: String? = nil)
    case lookup
    case settings(SettingsView.Tab = .general)
    case events
    case about
    case cloudConflict
    case restoreFromICloud

    var id: String {
        switch self {
        case .detail(let walletID): return "detail-\(walletID)"
        case .transfer(let walletID, let assetID, let jump, _): return "transfer-\(walletID)-\(assetID ?? "all")-\(jump)"
        case .editor(let cfg, _): return "editor-\(cfg?.id ?? "new")"
        case .lookup: return "lookup"
        case .settings(let tab): return "settings-\(tab.rawValue)"
        case .events: return "events"
        case .about: return "about"
        case .cloudConflict: return "cloudConflict"
        case .restoreFromICloud: return "restoreFromICloud"
        }
    }
}

// MARK: - Popover root

struct PopoverRootView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    @State private var activeSheet: ActiveSheet?
    @State private var pendingSheet: ActiveSheet?
    @State private var listContentHeight: CGFloat = 128
    @State private var groupByChain = false
    @State private var draggingWalletID: String?
    @State private var dragOrderIDs: [String]?
    @State private var activeDropZoneIDs: Set<String> = []

    private var displayedRuntimes: [WalletRuntime] {
        guard let dragOrderIDs else { return model.runtimes }
        let byID = Dictionary(model.runtimes.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        var ordered: [WalletRuntime] = []
        var seen: Set<String> = []
        for id in dragOrderIDs where !seen.contains(id) {
            if let rt = byID[id] {
                ordered.append(rt)
                seen.insert(id)
            }
        }
        for rt in model.runtimes where !seen.contains(rt.id) {
            ordered.append(rt)
        }
        return ordered
    }

    private var enabledCount: Int {
        model.runtimes.filter { $0.config.enabled }.count
    }

    private var fiat: FiatCurrency { model.fiatCurrency }

    private var showAutoWarningBanner: Bool {
        model.effectiveAutoSweepActive && model.readyAutoTransferRuntimes.isEmpty
    }

    /// Reduces max scroll viewport height when stacked banners are shown so the bottom toolbar is never clipped.
    private var maxWalletScrollHeight: CGFloat {
        var deduction: CGFloat = 0
        if showAutoWarningBanner { deduction += 68 }
        if model.localAutoSweepGuardActive && model.config.settings.autoSweepMaster { deduction += 68 }
        if model.pendingCloudConflict != nil { deduction += 68 }
        if model.refreshNotice != nil { deduction += 34 }
        if model.configLoadError != nil { deduction += 68 }
        return max(180, 410 - deduction)
    }

    var body: some View {
        let _ = localeState.revision
        VStack(spacing: 0) {
            header
            Divider()

            if model.isLocked {
                LockedVaultPopoverView(model: model) {
                    activeSheet = .restoreFromICloud
                }
                lockedFooter
            } else {
                portfolioHero
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 8)

                if model.localAutoSweepGuardActive && model.config.settings.autoSweepMaster {
                    BannerCard(
                        style: .warning,
                        title: L("popover.guard_title"),
                        message: L("popover.guard_msg"),
                        selectable: false
                    ) {
                        Button(L("popover.guard_allow")) {
                            model.approveLocalAutoSweepAfterSync()
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }

                if model.pendingCloudConflict != nil {
                    BannerCard(
                        style: .warning,
                        title: L("popover.conflict_title"),
                        message: model.cloudSyncError ?? L("popover.conflict_msg"),
                        selectable: false
                    ) {
                        Button(L("popover.conflict_action")) {
                            activeSheet = .cloudConflict
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }

                if model.effectiveAutoSweepActive && model.readyAutoTransferRuntimes.isEmpty {
                    let targetWallet = model.firstConfigurableSpendableWallet
                    let msg: String = {
                        if model.runtimes.isEmpty {
                            return L("popover.auto_not_ready_no_wallets")
                        }
                        if targetWallet != nil {
                            return L("popover.auto_not_ready_need_config")
                        }
                        return L("popover.auto_not_ready_no_spendable")
                    }()
                    BannerCard(style: .warning, title: L("popover.auto_not_ready_title"), message: msg, selectable: false) {
                        Button(targetWallet != nil ? L("popover.go_configure") : L("popover.add_wallet")) {
                            if let targetWallet {
                                activeSheet = .editor(targetWallet.config)
                            } else {
                                activeSheet = .editor(nil)
                            }
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }

                if let notice = model.refreshNotice {
                    ToastPill(message: notice)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let loadErr = model.configLoadError {
                    BannerCard(style: .warning, title: L("popover.config_load_error"), message: loadErr) {
                        Button(L("common.reload")) { model.reloadConfigFromDisk() }
                            .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                }

                walletSection
                footer
            }
        }
        .animation(.easeInOut(duration: 0.16), value: model.refreshNotice)
        .frame(width: 460)
        .onChange(of: model.isLocked) { locked in
            draggingWalletID = nil
            dragOrderIDs = nil
            activeDropZoneIDs.removeAll()
            if locked {
                pendingSheet = nil
                switch activeSheet {
                case .lookup, .about, .restoreFromICloud, .none:
                    break
                default:
                    activeSheet = nil
                }
            }
        }
        .onChange(of: model.runtimes.map(\.id)) { _ in
            draggingWalletID = nil
            dragOrderIDs = nil
            activeDropZoneIDs.removeAll()
        }
        .onChange(of: model.runtimes.isEmpty) { isEmpty in
            if isEmpty { listContentHeight = 128 }
        }
        .onChange(of: groupByChain) { _ in
            draggingWalletID = nil
            dragOrderIDs = nil
            activeDropZoneIDs.removeAll()
        }
        .onDisappear {
            draggingWalletID = nil
            dragOrderIDs = nil
            activeDropZoneIDs.removeAll()
        }
        .onDrop(
            of: [UTType.text],
            delegate: WalletOutsideCancelDropDelegate(
                draggingID: $draggingWalletID,
                onZoneEnter: { activeDropZoneIDs.insert("outside") },
                onZoneExit: { handleDropZoneExit("outside") },
                onCancel: {
                    activeDropZoneIDs.removeAll()
                    draggingWalletID = nil
                    dragOrderIDs = nil
                }
            )
        )
        // Invisible shortcut buttons (active only while popover itself is key without an open sheet)
        .background(shortcutButtons)
        .sheet(item: $activeSheet, onDismiss: {
            if let next = pendingSheet {
                pendingSheet = nil
                activeSheet = next
            }
        }) { sheet in
            switch sheet {
            case .detail(let walletID):
                WalletDetailView(
                    model: model,
                    walletID: walletID,
                    onEdit: { cfg in
                        pendingSheet = .editor(cfg)
                        activeSheet = nil
                    },
                    onTransfer: { assetID, snapshot in
                        pendingSheet = .transfer(walletID: walletID, preselectedAssetID: assetID, jumpToConfirm: false, initialSnapshot: snapshot)
                        activeSheet = nil
                    }
                )
            case .transfer(let walletID, let assetID, let jump, let snapshot):
                TransferWizardView(
                    model: model,
                    walletID: walletID,
                    preselectedAssetID: assetID,
                    jumpToConfirmIfReady: jump,
                    initialSnapshot: snapshot
                )
            case .editor(let wallet, let notice):
                WalletEditorView(model: model, existing: wallet, initialNotice: notice)
            case .lookup:
                AddressLookupView(model: model) { suggested in
                    guard !model.isLocked else {
                        activeSheet = nil
                        return
                    }
                    pendingSheet = .editor(suggested)
                    activeSheet = nil
                }
            case .settings(let tab):
                SettingsView(model: model, initialTab: tab)
            case .events:
                EventsView(model: model)
            case .about:
                AboutView(model: model)
            case .cloudConflict:
                CloudConflictSheet(model: model)
            case .restoreFromICloud:
                RestoreFromICloudSheet(model: model)
            }
        }
    }

    private var shortcutButtons: some View {
        ZStack {
            if activeSheet == nil && !model.isLocked {
                Button("") { model.refresh() }.keyboardShortcut("r", modifiers: .command)
                Button("") { activeSheet = .lookup }.keyboardShortcut("f", modifiers: .command)
                Button("") { activeSheet = .editor(nil) }.keyboardShortcut("n", modifiers: .command)
                Button("") { activeSheet = .settings(.general) }.keyboardShortcut(",", modifiers: .command)
                Button("") { activeSheet = .events }.keyboardShortcut("e", modifiers: .command)
            } else if activeSheet == nil && model.isLocked {
                Button("") { activeSheet = .lookup }.keyboardShortcut("f", modifiers: .command)
            }
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 9) {
            IconWell(
                systemName: model.isLocked ? "lock.fill" : "bitcoinsign.circle.fill",
                color: model.isLocked ? .accentColor : .orange,
                size: 26,
                iconScale: 0.62
            )

            HStack(spacing: 6) {
                Text("CryptoSweep")
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if model.isLocked {
                    PillTag(text: L("popover.locked_tag"), color: .accentColor)
                } else if model.config.settings.testnet {
                    PillTag(text: L("common.testnet"), color: .orange)
                }
                if model.hasVisibleUpdateBadge, let rel = model.availableUpdate {
                    Button {
                        activeSheet = model.isLocked ? .about : .settings(.about)
                    } label: {
                        PillTag(
                            text: L("popover.update_pill", rel.tagName),
                            color: .accentColor,
                            icon: "arrow.down.circle.fill",
                            filled: true
                        )
                    }
                    .buttonStyle(.plain)
                    .help(L("popover.update_pill_help", rel.tagName))
                }
            }

            Spacer(minLength: 2)

            HStack(spacing: 2) {
                if !model.isLocked && model.storageConfig.iCloudSyncEnabled {
                    let cloudIcon: String = {
                        if model.isSyncingCloud { return "arrow.clockwise.icloud" }
                        if model.pendingCloudConflict != nil || model.cloudSyncError != nil { return "exclamationmark.icloud" }
                        return "checkmark.icloud"
                    }()
                    let cloudHelp = model.pendingCloudConflict != nil
                        ? L("popover.icloud_conflict_help")
                        : (model.cloudSyncError ?? model.cloudSyncStatusText ?? L("popover.icloud_sync_now_help"))
                    ToolbarIconButton(
                        systemName: cloudIcon,
                        help: cloudHelp,
                        isDisabled: model.isSyncingCloud,
                        action: {
                            if model.pendingCloudConflict != nil {
                                activeSheet = .cloudConflict
                            } else {
                                Task { await model.syncWithICloudNow() }
                            }
                        }
                    )
                }
                if !model.isLocked && model.storageConfig.encryptionEnabled {
                    ToolbarIconButton(
                        systemName: "lock",
                        help: L("popover.lock_now_help"),
                        isDisabled: model.isTransferBusy,
                        action: { model.lockVault() }
                    )
                }
                ToolbarIconButton(
                    systemName: "magnifyingglass",
                    help: L("popover.lookup_help"),
                    action: { activeSheet = .lookup }
                )
                if !model.isLocked {
                    ToolbarIconButton(
                        systemName: "arrow.clockwise",
                        help: L("popover.refresh_help", Int(Settings.manualRefreshCooldownSeconds)),
                        isDisabled: model.isRefreshing,
                        isSpinning: model.isRefreshing,
                        action: { model.refresh() }
                    )
                }
                ToolbarIconButton(
                    systemName: "info.circle",
                    help: L("popover.about_help"),
                    action: { activeSheet = .about }
                )
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private var portfolioAllocation: [AllocationBar.Segment] {
        guard model.totalCNY > 0 else { return [] }
        // Deduplicate by (baseChain, address, contract) just like MonitorEngine.computeTotalCNY.
        var seen: [String: (symbol: String, chain: Chain, value: Double)] = [:]
        for rt in model.runtimes where rt.config.enabled {
            let pKey = TokenCatalog.portfolioAssetKey(baseChain: rt.baseChain, address: rt.resolved.address, contract: rt.primaryContractKey)
            if let v = rt.valueCNY, v > 0, (rt.lastError == nil || seen[pKey] == nil) {
                seen[pKey] = (rt.displaySymbol, rt.baseChain, v)
            }
            for h in rt.extraHoldings {
                let eKey = TokenCatalog.portfolioAssetKey(baseChain: rt.baseChain, address: rt.resolved.address, contract: h.contract)
                if let v = h.valueCNY, v > 0, seen[eKey] == nil {
                    seen[eKey] = (h.symbol, rt.baseChain, v)
                }
            }
        }
        var bySymbol: [String: (chain: Chain, value: Double)] = [:]
        for item in seen.values {
            let prev = bySymbol[item.symbol]?.value ?? 0
            bySymbol[item.symbol] = (item.chain, prev + item.value)
        }
        let sum = bySymbol.values.reduce(0.0) { $0 + $1.value }
        guard sum > 0 else { return [] }
        return bySymbol
            .sorted { $0.value.value > $1.value.value }
            .map { sym, info in
                let fallback = ChainStyle.forChain(info.chain).color
                return AllocationBar.Segment(
                    id: sym,
                    symbol: sym,
                    share: info.value / sum,
                    color: ChainStyle.tokenColor(symbol: sym, fallback: fallback)
                )
            }
    }

    private var portfolioHero: some View {
        let allocation = portfolioAllocation
        let readyAutoCount = model.readyAutoTransferRuntimes.count
        let isLiveAuto = model.effectiveAutoSweepActive && !model.config.settings.sweepDryRun && readyAutoCount > 0
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(L("popover.total_value"))
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.secondary)
                        PillTag(text: fiat.rawValue, color: .secondary)
                    }
                    Text(Format.fiat(model.totalCNY, currency: fiat))
                        .font(.system(size: 27, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(model.hasAnyError ? Color.red : (model.hasAnyPendingApproval ? Color.orange : Color.green))
                            .frame(width: 6, height: 6)
                        Text(L("popover.enabled_count", enabledCount))
                        if let updated = model.lastUpdated {
                            Text("·")
                            Text(L("popover.updated_at", Format.timeAgo(updated)))
                        }
                    }
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 6) {
                    Toggle(isOn: masterBinding) {
                        Text(L("popover.auto_transfer"))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .toggleStyle(AppSwitchStyle(compact: true, expand: false))
                    .help(L("popover.auto_transfer_help"))

                    if model.config.settings.sweepDryRun {
                        PillTag(text: L("popover.dry_run_tag"), color: .orange, icon: "testtube.2")
                    } else if model.localAutoSweepGuardActive && model.config.settings.autoSweepMaster {
                        PillTag(text: L("popover.guard_paused_tag"), color: .orange, icon: "icloud")
                    } else if model.config.settings.autoSweepMaster {
                        if readyAutoCount == 0 {
                            PillTag(text: L("popover.pending_config_tag"), color: .orange, icon: "exclamationmark.triangle.fill")
                        } else if model.config.settings.autoTransferMode == .confirmNotify {
                            PillTag(text: L("common.notify_confirm"), color: .orange, icon: "bell.badge.fill")
                        } else {
                            PillTag(text: L("common.auto_broadcast"), color: .green, icon: "bolt.fill")
                        }
                    } else {
                        PillTag(text: L("popover.paused_tag"), color: .secondary, icon: "pause.fill")
                    }
                }
            }

            if allocation.count > 1 {
                Divider().opacity(0.55)
                AllocationBar(segments: allocation)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .surfaceCard(
            cornerRadius: 12,
            fillOpacity: 0.84,
            tint: isLiveAuto ? Color.green.opacity(0.03) : nil,
            borderColor: isLiveAuto ? Color.green.opacity(0.32) : Color.primary.opacity(0.08)
        )
    }

    private var masterBinding: Binding<Bool> {
        Binding(
            get: { model.effectiveAutoSweepActive },
            set: { newValue in
                if newValue && model.localAutoSweepGuardActive && model.config.settings.autoSweepMaster {
                    model.approveLocalAutoSweepAfterSync()
                    return
                }
                if newValue {
                    if model.runtimes.isEmpty {
                        let msg = L("popover.need_wallet_first")
                        model.showRefreshNotice(msg)
                        activeSheet = .editor(nil, initialNotice: msg)
                        return
                    }
                    if model.readyAutoTransferRuntimes.isEmpty {
                        if let target = model.firstConfigurableSpendableWallet {
                            let msg = L("popover.need_config_target", target.displayName)
                            model.showRefreshNotice(msg)
                            activeSheet = .editor(target.config, initialNotice: msg)
                        } else {
                            let msg = L("popover.no_spendable_wallet")
                            model.showRefreshNotice(msg)
                            activeSheet = .editor(nil, initialNotice: msg)
                        }
                        return
                    }
                }
                var settings = model.config.settings
                settings.autoSweepMaster = newValue
                model.updateSettings(settings)
            }
        )
    }

    @ViewBuilder
    private var walletSection: some View {
        if model.runtimes.isEmpty {
            emptyState
                .padding(.horizontal, 12)
                .padding(.top, 2)
                .padding(.bottom, 12)
        } else {
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Text(L("popover.monitored_wallets"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    PillTag(text: "\(model.runtimes.count)", color: .secondary)
                    Spacer()
                    if model.runtimes.count > 1 {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                groupByChain.toggle()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: groupByChain ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                                    .font(.system(size: 10))
                                Text(groupByChain ? L("popover.group_by_chain") : L("popover.drag_sort"))
                            }
                            .foregroundColor(groupByChain ? .accentColor : nil)
                        }
                        .buttonStyle(AppButtonStyle(.subtle, size: .mini))
                        .help(groupByChain ? L("popover.switch_to_drag_help") : L("popover.switch_to_group_help"))
                    } else {
                        Text(L("popover.click_card_hint"))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 6)

                ScrollView(.vertical, showsIndicators: listContentHeight > maxWalletScrollHeight) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if groupByChain {
                            groupedWalletList
                        } else {
                            ForEach(displayedRuntimes) { rt in
                                WalletRowView(
                                    rt: rt,
                                    model: model,
                                    onSelect: { activeSheet = .detail(rt.id) },
                                    onTransfer: { jump in
                                        activeSheet = .transfer(walletID: rt.id, preselectedAssetID: nil, jumpToConfirm: jump)
                                    },
                                    onEdit: { notice in
                                        activeSheet = .editor(rt.config, initialNotice: notice)
                                    }
                                )
                                .onDrag {
                                    dragOrderIDs = model.runtimes.map(\.id)
                                    draggingWalletID = rt.id
                                    activeDropZoneIDs.removeAll()
                                    return NSItemProvider(object: rt.id as NSString)
                                }
                                .onDrop(
                                    of: [UTType.text],
                                    delegate: WalletDropDelegate(
                                        targetID: rt.id,
                                        draggingID: $draggingWalletID,
                                        onZoneEnter: { activeDropZoneIDs.insert("row-\(rt.id)") },
                                        onZoneExit: { handleDropZoneExit("row-\(rt.id)") },
                                        onMovePreview: { fromID, toID in
                                            withAnimation(.easeInOut(duration: 0.16)) {
                                                var ids = dragOrderIDs ?? model.runtimes.map(\.id)
                                                guard let fromIdx = ids.firstIndex(of: fromID),
                                                      let toIdx = ids.firstIndex(of: toID),
                                                      fromIdx != toIdx else { return }
                                                let moved = ids.remove(at: fromIdx)
                                                ids.insert(moved, at: toIdx)
                                                dragOrderIDs = ids
                                            }
                                        },
                                        onCommitOrder: {
                                            commitPendingDragOrder()
                                        }
                                    )
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .background(
                        GeometryReader { proxy in
                            Color.clear.preference(key: ContentHeightKey.self, value: proxy.size.height)
                        }
                    )
                }
                .onDrop(
                    of: [UTType.text],
                    delegate: WalletContainerDropDelegate(
                        draggingID: $draggingWalletID,
                        onZoneEnter: { activeDropZoneIDs.insert("container") },
                        onZoneExit: { handleDropZoneExit("container") },
                        onCommitOrder: { commitPendingDragOrder() }
                    )
                )
                .frame(height: min(max(listContentHeight, 96), maxWalletScrollHeight))
                .onPreferenceChange(ContentHeightKey.self) { height in
                    guard height > 0, abs(height - listContentHeight) > 0.5 else { return }
                    listContentHeight = height
                }
            }
        }
    }

    @ViewBuilder
    private var groupedWalletList: some View {
        let chainOrder: [Chain] = [.btc, .eth, .tron]
        ForEach(chainOrder, id: \.self) { base in
            let items = model.runtimes.filter { $0.baseChain == base }
            if !items.isEmpty {
                let style = ChainStyle.forChain(base)
                HStack(spacing: 5) {
                    Circle().fill(style.color).frame(width: 6, height: 6)
                    Text(style.displayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.secondary)
                    PillTag(text: "\(items.count)", color: style.color)
                }
                .padding(.top, 2)
                ForEach(items) { rt in
                    WalletRowView(
                        rt: rt,
                        model: model,
                        onSelect: { activeSheet = .detail(rt.id) },
                        onTransfer: { jump in
                            activeSheet = .transfer(walletID: rt.id, preselectedAssetID: nil, jumpToConfirm: jump)
                        },
                        onEdit: { notice in
                            activeSheet = .editor(rt.config, initialNotice: notice)
                        }
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            IconWell(systemName: "wallet.pass", color: .secondary, size: 42, iconScale: 0.46)
            VStack(spacing: 3) {
                Text(L("popover.empty_title"))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.primary)
                Text(L("popover.empty_subtitle"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                Button {
                    activeSheet = .editor(nil)
                } label: {
                    Label(L("popover.add_wallet"), systemImage: "plus")
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))

                Button {
                    activeSheet = .lookup
                } label: {
                    Label(L("popover.lookup_balance"), systemImage: "magnifyingglass")
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .regular))
            }
            .padding(.top, 2)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
        .padding(.vertical, 24)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )
    }

    private func handleDropZoneExit(_ zoneID: String) {
        activeDropZoneIDs.remove(zoneID)
        // Defer cancellation by one main-loop turn so synchronous exit->enter handoffs between
        // nested popover/list/row drop delegates never abort an in-progress drag, while leaving the
        // popover window completely (even directly from a row) cleanly resets preview state.
        DispatchQueue.main.async {
            if activeDropZoneIDs.isEmpty && draggingWalletID != nil {
                draggingWalletID = nil
                dragOrderIDs = nil
            }
        }
    }

    private func commitPendingDragOrder() {
        let pending = dragOrderIDs
        activeDropZoneIDs.removeAll()
        draggingWalletID = nil
        dragOrderIDs = nil
        if let pending {
            _ = model.applyWalletOrder(pending)
        }
    }

    private var quitBlocked: Bool {
        model.isTransferBusy || model.isVaultMutationBusy || model.isUpdateDownloadOrInstallActive
    }

    private var lockedFooter: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 2) {
                FooterActionButton(title: L("popover.footer_lookup"), systemName: "magnifyingglass") {
                    activeSheet = .lookup
                }
                .help(L("popover.footer_lookup_locked_help"))
                FooterActionButton(title: L("popover.footer_about"), systemName: "info.circle") {
                    activeSheet = .about
                }
                Spacer(minLength: 4)
                FooterActionButton(title: L("popover.footer_quit"), systemName: "power", isSubtle: true) {
                    NSApplication.shared.terminate(nil)
                }
                .disabled(quitBlocked)
                .opacity(quitBlocked ? 0.45 : 1.0)
                .help(quitBlocked ? L("popover.footer_quit_busy_help") : L("popover.footer_quit_help"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(.ultraThinMaterial)
        }
    }

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 2) {
                FooterActionButton(title: L("popover.add_wallet"), systemName: "plus.circle.fill", tint: .accentColor) {
                    activeSheet = .editor(nil)
                }
                .help(L("popover.footer_add_help"))
                FooterActionButton(title: L("popover.footer_lookup"), systemName: "magnifyingglass") {
                    activeSheet = .lookup
                }
                .help(L("popover.lookup_help"))
                FooterActionButton(title: L("popover.footer_settings"), systemName: "gearshape") {
                    activeSheet = .settings(.general)
                }
                .help(L("popover.footer_settings_help"))
                FooterActionButton(title: L("popover.footer_events"), systemName: "list.bullet.rectangle") {
                    activeSheet = .events
                }
                .help(L("popover.footer_events_help"))
                Spacer(minLength: 4)
                FooterActionButton(title: L("popover.footer_quit"), systemName: "power", isSubtle: true) {
                    NSApplication.shared.terminate(nil)
                }
                .disabled(quitBlocked)
                .opacity(quitBlocked ? 0.45 : 1.0)
                .help(quitBlocked ? L("popover.footer_quit_busy_help") : L("popover.footer_quit_help"))
            }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(.ultraThinMaterial)
        }
    }
}

private struct WalletDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    let onZoneEnter: () -> Void
    let onZoneExit: () -> Void
    let onMovePreview: (String, String) -> Void
    let onCommitOrder: () -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingID != nil
    }

    func dropEntered(info: DropInfo) {
        guard let draggingID else { return }
        onZoneEnter()
        if draggingID != targetID {
            onMovePreview(draggingID, targetID)
        }
    }

    func dropExited(info: DropInfo) {
        guard draggingID != nil else { return }
        onZoneExit()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        draggingID != nil ? DropProposal(operation: .move) : nil
    }

    func performDrop(info: DropInfo) -> Bool {
        guard draggingID != nil else { return false }
        onCommitOrder()
        return true
    }
}

private struct WalletContainerDropDelegate: DropDelegate {
    @Binding var draggingID: String?
    let onZoneEnter: () -> Void
    let onZoneExit: () -> Void
    let onCommitOrder: () -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingID != nil
    }

    func dropEntered(info: DropInfo) {
        guard draggingID != nil else { return }
        onZoneEnter()
    }

    func dropExited(info: DropInfo) {
        guard draggingID != nil else { return }
        onZoneExit()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        draggingID != nil ? DropProposal(operation: .move) : nil
    }

    func performDrop(info: DropInfo) -> Bool {
        guard draggingID != nil else { return false }
        onCommitOrder()
        return true
    }
}

/// Resets drag preview state if a drag is released on non-list areas (header/hero/footer) or leaves the popover.
private struct WalletOutsideCancelDropDelegate: DropDelegate {
    @Binding var draggingID: String?
    let onZoneEnter: () -> Void
    let onZoneExit: () -> Void
    let onCancel: () -> Void

    func validateDrop(info: DropInfo) -> Bool {
        draggingID != nil
    }

    func dropEntered(info: DropInfo) {
        guard draggingID != nil else { return }
        onZoneEnter()
    }

    func dropExited(info: DropInfo) {
        guard draggingID != nil else { return }
        onZoneExit()
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        // Return `.move` (not `.cancel`) so releasing a drag over header/hero/footer reliably
        // invokes `performDrop` -> `onCancel()` and clears preview state instead of sticking!
        draggingID != nil ? DropProposal(operation: .move) : nil
    }

    func performDrop(info: DropInfo) -> Bool {
        guard draggingID != nil else { return false }
        onCancel()
        return true
    }
}

// MARK: - Wallet row card

struct WalletRowView: View {
    let rt: WalletRuntime
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    let onSelect: () -> Void
    let onTransfer: (Bool) -> Void
    let onEdit: (String?) -> Void
    @State private var showingHistory = false
    @State private var confirmDelete = false
    @State private var isHovered = false

    private var chainStyle: ChainStyle { ChainStyle.forChain(rt.config.chain) }
    private var fiat: FiatCurrency { model.fiatCurrency }
    private var readiness: AutoTransferReadiness { model.autoTransferReadiness(for: rt) }

    var body: some View {
        let _ = localeState.revision
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 10) {
                ChainBadge(
                    chain: rt.config.chain,
                    symbol: rt.displaySymbol,
                    size: 34,
                    statusColor: statusColor
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(rt.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .layoutPriority(1)
                        PillTag(
                            text: rt.displaySymbol,
                            color: ChainStyle.tokenColor(symbol: rt.displaySymbol, fallback: chainStyle.color)
                        )
                    }

                    HStack(spacing: 6) {
                        if !rt.resolved.address.isEmpty {
                            CopyAddressPill(
                                textToCopy: rt.resolved.address,
                                displayText: Format.shortAddress(rt.resolved.address)
                            )
                            .padding(.leading, -5)
                        } else {
                            Text(L("wallet.address_unresolved"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.red.opacity(0.8))
                        }

                        if rt.config.threshold > 0 {
                            Text(L("wallet.threshold_tag", formatThreshold(rt.config.threshold)))
                                .font(.system(size: 10, weight: rt.isAboveThreshold ? .semibold : .regular))
                                .foregroundColor(rt.isAboveThreshold ? .orange : .secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    }

                    if rt.config.isVault || !rt.config.enabled || !rt.resolved.canSweep {
                        HStack(spacing: 4) {
                            if rt.config.isVault {
                                PillTag(
                                    text: rt.config.verifiedLocally ? L("common.verified_vault") : L("common.cold_vault"),
                                    color: rt.config.verifiedLocally ? .green : .indigo
                                )
                            }
                            if !rt.config.enabled {
                                PillTag(text: L("common.disabled"), color: .secondary)
                            } else if !rt.resolved.canSweep {
                                PillTag(text: L("common.query_only"), color: .secondary)
                            }
                        }
                        .padding(.top, 1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(rt.balanceText)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if let value = rt.valueCNY {
                        Text("≈ " + Format.fiat(value, currency: fiat))
                            .font(.system(size: 11, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    } else if rt.config.enabled {
                        Text(L("common.no_price"))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.75))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(isHovered ? .primary.opacity(0.55) : .secondary.opacity(0.32))
            }
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }
            .help(L("wallet.click_detail_help"))

            if !rt.extraHoldings.isEmpty || rt.unpricedTokenCount > 0 {
                extraHoldingsView
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect() }
                    .help(L("wallet.click_tokens_help"))
            }

            if let err = rt.lastError, rt.status == .error {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.octagon.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(.red)
                        .padding(.top, 1)
                    Text(err)
                        .font(.system(size: 10.5))
                        .foregroundColor(.red.opacity(0.95))
                        .lineLimit(2)
                        .help(err)
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.red.opacity(0.08))
                )
            } else if let paused = rt.config.autoTransferPausedReason, !paused.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(.orange)
                    Text(paused)
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button(L("common.edit")) { onEdit(nil) }
                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.orange.opacity(0.08))
                )
            } else if rt.config.sweepEnabled && !readiness.isReady {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                    Text(L("wallet.auto_not_ready_inline", readiness.issues.first ?? ""))
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button(L("popover.go_configure")) { onEdit(readiness.issues.first) }
                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.orange.opacity(0.08))
                )
            }

            Divider()
                .opacity(0.55)

            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    if rt.status == .sweeping {
                        ProgressView().controlSize(.mini)
                    } else {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6, height: 6)
                    }
                    Text(compactStatusText)
                        .font(.system(size: 11, weight: rt.pendingAutoTransferApproval ? .medium : .regular))
                        .foregroundColor(statusTextColor)
                        .lineLimit(1)
                        .help(statusText)
                }

                Spacer(minLength: 6)

                if rt.resolved.canSweep {
                    if !rt.config.isVault {
                        Toggle(isOn: sweepBinding) {
                            Text(L("wallet.auto_toggle_label"))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        .toggleStyle(AppSwitchStyle(compact: true, expand: false))
                        .help(readiness.isReady
                              ? L("wallet.auto_toggle_ready_help")
                              : L("wallet.auto_toggle_incomplete_help", readiness.issues.joined(separator: "; ")))
                    }

                    if rt.pendingAutoTransferApproval {
                        Button(L("wallet.confirm_transfer")) { onTransfer(true) }
                            .buttonStyle(AppButtonStyle(.primary, size: .mini, accent: .orange))
                            .help(L("wallet.confirm_transfer_help"))
                    } else {
                        Button(L("wallet.transfer")) { onTransfer(false) }
                            .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                            .help(L("wallet.transfer_help"))
                    }

                    Rectangle()
                        .fill(Color.primary.opacity(0.10))
                        .frame(width: 0.75, height: 14)
                        .padding(.horizontal, 1)
                }

                HStack(spacing: 1) {
                    ToolbarIconButton(
                        systemName: "clock.arrow.circlepath",
                        help: showingHistory ? L("wallet.collapse_history_help") : L("wallet.expand_history_help"),
                        size: 22,
                        isActive: showingHistory,
                        action: {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showingHistory.toggle()
                            }
                            if showingHistory && !rt.historyLoaded {
                                model.loadHistory(id: rt.id)
                            }
                        }
                    )
                    ToolbarIconButton(
                        systemName: "pencil",
                        help: L("wallet.edit_help"),
                        size: 22,
                        action: { onEdit(nil) }
                    )
                    ToolbarIconButton(
                        systemName: "trash",
                        help: L("wallet.delete_help"),
                        hoverTint: .red,
                        size: 22,
                        action: { confirmDelete = true }
                    )
                }
            }

            if showingHistory {
                historyList
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .surfaceCard(
            cornerRadius: 11,
            fillOpacity: isHovered ? 0.94 : 0.80,
            borderColor: rt.status == .error
                ? Color.red.opacity(0.32)
                : (rt.pendingAutoTransferApproval
                   ? Color.orange.opacity(0.40)
                   : (isHovered ? Color.primary.opacity(0.15) : Color.primary.opacity(0.08))),
            elevated: isHovered
        )
        .opacity(rt.config.enabled ? 1.0 : 0.72)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .confirmationDialog(L("wallet.delete_title", rt.displayName), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(L("wallet.delete_confirm"), role: .destructive) { model.deleteWallet(id: rt.id) }
            Button(L("common.cancel"), role: .cancel) {}
        } message: {
            let dependents = model.walletsTargeting(walletID: rt.id)
            if !dependents.isEmpty {
                let names = dependents.map { $0.name.isEmpty ? $0.id : $0.name }.joined(separator: ", ")
                Text(L("wallet.delete_msg_referenced", names))
            } else if rt.config.isVault {
                Text(L("wallet.delete_msg_vault"))
            } else {
                Text(L("wallet.delete_msg_default"))
            }
        }
    }

    private var extraHoldingsView: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rt.extraHoldings) { holding in
                HStack(spacing: 6) {
                    Circle()
                        .fill(ChainStyle.tokenColor(symbol: holding.symbol, fallback: chainStyle.color))
                        .frame(width: 6, height: 6)
                    Text(holding.symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.primary.opacity(0.88))
                    Text(String(format: "%.8g", holding.balanceDisplay))
                        .font(.system(size: 11, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.secondary)
                    Spacer()
                    if let val = holding.valueCNY {
                        Text("≈ " + Format.fiat(val, currency: fiat))
                            .font(.system(size: 11, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    } else {
                        Text(L("common.no_price"))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                }
            }

            if rt.unpricedTokenCount > 0 || rt.extraValueCNY > 0 {
                Divider().opacity(0.45)
                HStack(spacing: 6) {
                    if rt.unpricedTokenCount > 0 {
                        HStack(spacing: 3) {
                            Image(systemName: "questionmark.circle")
                                .font(.system(size: 9.5))
                            Text(L("wallet.unpriced_extra", rt.unpricedTokenCount))
                                .font(.system(size: 10))
                        }
                        .foregroundColor(.secondary.opacity(0.85))
                    }
                    Spacer()
                    if rt.extraValueCNY > 0 {
                        Text(L("wallet.address_subtotal") + Format.fiat(rt.combinedValueCNY, currency: fiat))
                            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.primary.opacity(0.82))
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    private var historyList: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L("wallet.recent_txs"))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if rt.historyLoading {
                    ProgressView().controlSize(.mini)
                }
            }

            if rt.historyLoading && rt.history.isEmpty {
                Text(L("common.loading"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 4)
            } else if rt.history.isEmpty {
                Text(L("wallet.no_txs"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 4)
            } else {
                ForEach(rt.history.prefix(8), id: \.hash) { tx in
                    HStack(spacing: 4) {
                        CopyAddressPill(
                            textToCopy: tx.hash,
                            displayText: String(tx.hash.prefix(12)) + "…",
                            showIcon: false,
                            font: .system(size: 10.5, design: .monospaced),
                            copiedText: L("wallet.copied_hash"),
                            helpText: L("wallet.click_copy_hash")
                        )
                        .padding(.leading, -5)
                        ExplorerLinkButton(
                            url: ExplorerURL.transaction(
                                tx.hash,
                                baseChain: rt.baseChain,
                                testnet: model.config.settings.testnet,
                                evmChainId: model.effectiveEvmChainId
                            ),
                            help: L("wallet.view_tx_explorer")
                        )
                        Spacer()
                        if let ts = tx.timestamp {
                            Text(Format.dateTime(ts))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                        }
                        if let v = tx.valueDisplay {
                            Text(v)
                                .font(.system(size: 10.5, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.primary.opacity(0.85))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.5)
        )
    }

    private var sweepBinding: Binding<Bool> {
        Binding(
            get: { rt.config.sweepEnabled },
            set: { newValue in
                let result = model.setWalletSweep(id: rt.id, enabled: newValue)
                if newValue && !result.allowed {
                    onEdit(result.reason ?? L("wallet.prereq_fallback"))
                }
            }
        )
    }

    private var statusColor: Color {
        if rt.pendingAutoTransferApproval { return .orange }
        switch rt.status {
        case .idle: return .green
        case .ready: return .orange
        case .sweeping: return .blue
        case .error: return .red
        case .queryOnly, .disabled: return .gray
        }
    }

    private var statusTextColor: Color {
        if rt.pendingAutoTransferApproval { return .orange }
        switch rt.status {
        case .error: return .red
        case .ready: return .orange
        case .sweeping: return .blue
        default: return .secondary
        }
    }

    private var compactStatusText: String {
        if rt.pendingAutoTransferApproval { return L("wallet.status_pending") }
        switch rt.status {
        case .error: return L("wallet.status_error")
        case .queryOnly: return L("wallet.status_query_only")
        case .disabled: return L("wallet.status_disabled")
        case .ready: return rt.config.sweepEnabled ? L("wallet.status_threshold") : L("wallet.status_threshold_auto_off")
        case .sweeping: return L("wallet.status_transferring")
        case .idle:
            if let checked = rt.lastChecked {
                return L("wallet.status_ok_prefix") + Format.timeAgo(checked)
            }
            return L("wallet.status_waiting")
        }
    }

    private var statusText: String {
        if rt.pendingAutoTransferApproval { return L("wallet.status_pending_full") }
        switch rt.status {
        case .error: return rt.lastError ?? L("wallet.status_error_short")
        case .queryOnly: return L("wallet.status_query_only_full")
        case .disabled: return L("wallet.status_disabled")
        case .ready: return L("wallet.status_threshold") + (rt.config.sweepEnabled ? "" : L("wallet.status_threshold_auto_off_suffix"))
        case .sweeping: return L("wallet.status_transferring")
        case .idle:
            if let checked = rt.lastChecked {
                return L("wallet.status_ok_prefix") + Format.timeAgo(checked)
            }
            return L("wallet.status_waiting_first")
        }
    }

    private func formatThreshold(_ t: Double) -> String {
        String(format: "%.6g", t)
    }
}
