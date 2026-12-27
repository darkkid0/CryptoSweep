import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Sheet routing

enum ActiveSheet: Identifiable {
    case detail(String)
    case transfer(walletID: String, preselectedAssetID: String?, jumpToConfirm: Bool)
    case editor(WalletConfig?)
    case lookup
    case settings
    case events

    var id: String {
        switch self {
        case .detail(let walletID): return "detail-\(walletID)"
        case .transfer(let walletID, let assetID, let jump): return "transfer-\(walletID)-\(assetID ?? "all")-\(jump)"
        case .editor: return "editor"
        case .lookup: return "lookup"
        case .settings: return "settings"
        case .events: return "events"
        }
    }
}

// MARK: - Popover root

struct PopoverRootView: View {
    @ObservedObject var model: AppModel
    @State private var activeSheet: ActiveSheet?
    @State private var listContentHeight: CGFloat = 128
    @State private var groupByChain = false
    @State private var draggingWalletID: String?

    private var enabledCount: Int {
        model.runtimes.filter { $0.config.enabled }.count
    }

    private var fiat: FiatCurrency { model.fiatCurrency }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            portfolioHero
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 8)

            if let notice = model.refreshNotice {
                ToastPill(message: notice)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 6)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if let loadErr = model.configLoadError {
                BannerCard(style: .warning, title: "配置加载异常", message: loadErr) {
                    Button("重载") { model.reloadConfigFromDisk() }
                        .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }

            walletSection
            footer
        }
        .animation(.easeInOut(duration: 0.16), value: model.refreshNotice)
        .frame(width: 420)
        // Invisible shortcut buttons (active while popover window is key)
        .background(shortcutButtons)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .detail(let walletID):
                WalletDetailView(
                    model: model,
                    walletID: walletID,
                    onEdit: { cfg in
                        activeSheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            activeSheet = .editor(cfg)
                        }
                    },
                    onTransfer: { assetID in
                        activeSheet = nil
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                            activeSheet = .transfer(walletID: walletID, preselectedAssetID: assetID, jumpToConfirm: false)
                        }
                    }
                )
            case .transfer(let walletID, let assetID, let jump):
                TransferWizardView(
                    model: model,
                    walletID: walletID,
                    preselectedAssetID: assetID,
                    jumpToConfirmIfReady: jump
                )
            case .editor(let wallet):
                WalletEditorView(model: model, existing: wallet)
            case .lookup:
                AddressLookupView(model: model) { suggested in
                    activeSheet = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        activeSheet = .editor(suggested)
                    }
                }
            case .settings:
                SettingsView(model: model)
            case .events:
                EventsView(model: model)
            }
        }
    }

    private var shortcutButtons: some View {
        ZStack {
            Button("") { model.refresh() }.keyboardShortcut("r", modifiers: .command)
            Button("") { activeSheet = .lookup }.keyboardShortcut("f", modifiers: .command)
            Button("") { activeSheet = .editor(nil) }.keyboardShortcut("n", modifiers: .command)
            Button("") { activeSheet = .settings }.keyboardShortcut(",", modifiers: .command)
            Button("") { activeSheet = .events }.keyboardShortcut("e", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var header: some View {
        HStack(spacing: 9) {
            IconWell(systemName: "bitcoinsign.circle.fill", color: .orange, size: 26, iconScale: 0.62)

            HStack(spacing: 6) {
                Text("CryptoSweep")
                    .font(.system(size: 13.5, weight: .semibold))
                if model.config.settings.testnet {
                    PillTag(text: "测试网", color: .orange)
                }
            }

            Spacer()

            HStack(spacing: 2) {
                ToolbarIconButton(
                    systemName: "magnifyingglass",
                    help: "查询任意地址余额 (⌘F)",
                    action: { activeSheet = .lookup }
                )
                ToolbarIconButton(
                    systemName: "arrow.clockwise",
                    help: "立即刷新余额 (⌘R，间隔 ≥ \(Int(Settings.manualRefreshCooldownSeconds)) 秒)",
                    isDisabled: model.isRefreshing,
                    isSpinning: model.isRefreshing,
                    action: { model.refresh() }
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
    }

    private var portfolioHero: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("总资产估值（\(fiat.rawValue)）")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                Text(Format.fiat(model.totalCNY, currency: fiat))
                    .font(.system(size: 24, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                HStack(spacing: 4) {
                    Text("\(enabledCount) 个启用")
                    if let updated = model.lastUpdated {
                        Text("·")
                        Text("更新于 " + Format.timeAgo(updated))
                    }
                }
                .font(.system(size: 10.5))
                .foregroundColor(.secondary)
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 5) {
                Toggle(isOn: masterBinding) {
                    Text("自动转账")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("开启后，达到阈值且配置就绪的钱包将按策略执行自动转账")

                if model.config.settings.sweepDryRun {
                    PillTag(text: "DRY-RUN 模拟", color: .orange)
                } else if model.config.settings.autoSweepMaster {
                    if model.config.settings.autoTransferMode == .confirmNotify {
                        PillTag(text: "达阈值通知确认", color: .orange)
                    } else {
                        PillTag(text: "全自动广播", color: .green)
                    }
                } else {
                    PillTag(text: "已暂停", color: .secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    (model.config.settings.autoSweepMaster && !model.config.settings.sweepDryRun)
                        ? Color.green.opacity(0.32)
                        : Color.primary.opacity(0.08),
                    lineWidth: 0.75
                )
        )
    }

    private var masterBinding: Binding<Bool> {
        Binding(
            get: { model.config.settings.autoSweepMaster },
            set: { newValue in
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
                    Text("监测钱包")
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
                            HStack(spacing: 3) {
                                Image(systemName: groupByChain ? "square.stack.3d.up.fill" : "square.stack.3d.up")
                                    .font(.system(size: 9.5))
                                Text(groupByChain ? "按链分组" : "拖拽排序")
                                    .font(.system(size: 10))
                            }
                            .foregroundColor(groupByChain ? .accentColor : .secondary.opacity(0.8))
                        }
                        .buttonStyle(.plain)
                        .help(groupByChain ? "点击切换回自定义拖拽排序" : "点击按基础链分组显示")
                    } else {
                        Text("点击卡片查看详情")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 6)

                ScrollView(.vertical, showsIndicators: listContentHeight > 410) {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if groupByChain {
                            groupedWalletList
                        } else {
                            ForEach(model.runtimes) { rt in
                                WalletRowView(
                                    rt: rt,
                                    model: model,
                                    onSelect: { activeSheet = .detail(rt.id) },
                                    onTransfer: { jump in
                                        activeSheet = .transfer(walletID: rt.id, preselectedAssetID: nil, jumpToConfirm: jump)
                                    },
                                    onEdit: { activeSheet = .editor(rt.config) }
                                )
                                .onDrag {
                                    draggingWalletID = rt.id
                                    return NSItemProvider(object: rt.id as NSString)
                                }
                                .onDrop(
                                    of: [UTType.text],
                                    delegate: WalletDropDelegate(
                                        targetID: rt.id,
                                        draggingID: $draggingWalletID,
                                        onMove: { fromID, toID in
                                            withAnimation(.easeInOut(duration: 0.16)) {
                                                model.moveWallet(fromID: fromID, toID: toID)
                                            }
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
                .frame(height: min(max(listContentHeight, 96), 410))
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
                        onEdit: { activeSheet = .editor(rt.config) }
                    )
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            IconWell(systemName: "wallet.pass", color: .secondary, size: 42, iconScale: 0.46)
            VStack(spacing: 3) {
                Text("还没有监测钱包")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(.primary)
                Text("粘贴私钥、助记词或公开地址即可自动识别链与余额")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 8) {
                Button {
                    activeSheet = .editor(nil)
                } label: {
                    Label("添加钱包", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)

                Button {
                    activeSheet = .lookup
                } label: {
                    Label("查询地址余额", systemImage: "magnifyingglass")
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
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

    private var footer: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 2) {
                FooterActionButton(title: "添加钱包", systemName: "plus.circle.fill", tint: .accentColor) {
                    activeSheet = .editor(nil)
                }
                .help("添加新钱包 (⌘N)")
                FooterActionButton(title: "查地址", systemName: "magnifyingglass") {
                    activeSheet = .lookup
                }
                .help("查询任意地址余额 (⌘F)")
                FooterActionButton(title: "设置", systemName: "gearshape") {
                    activeSheet = .settings
                }
                .help("打开设置 (⌘,)")
                FooterActionButton(title: "事件", systemName: "list.bullet.rectangle") {
                    activeSheet = .events
                }
                .help("查看事件日志 (⌘E)")
                Spacer(minLength: 4)
                FooterActionButton(title: "退出", systemName: "power", isSubtle: true) {
                    NSApplication.shared.terminate(nil)
                }
                .help("退出 CryptoSweep (⌘Q)")
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.35))
        }
    }
}

private struct WalletDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    let onMove: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        guard let draggingID, draggingID != targetID else { return }
        onMove(draggingID, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        return true
    }
}

// MARK: - Wallet row card

struct WalletRowView: View {
    let rt: WalletRuntime
    @ObservedObject var model: AppModel
    let onSelect: () -> Void
    let onTransfer: (Bool) -> Void
    let onEdit: () -> Void
    @State private var showingHistory = false
    @State private var confirmDelete = false
    @State private var isHovered = false

    private var chainStyle: ChainStyle { ChainStyle.forChain(rt.config.chain) }
    private var fiat: FiatCurrency { model.fiatCurrency }
    private var readiness: AutoTransferReadiness { model.autoTransferReadiness(for: rt) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                ChainBadge(
                    chain: rt.config.chain,
                    symbol: rt.resolved.symbol,
                    size: 32,
                    statusColor: statusColor
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(rt.displayName)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        PillTag(
                            text: rt.resolved.symbol,
                            color: ChainStyle.tokenColor(symbol: rt.resolved.symbol, fallback: chainStyle.color)
                        )
                        if rt.config.isVault {
                            PillTag(text: rt.config.verifiedLocally ? "已验证冷钱包" : "收款冷钱包", color: rt.config.verifiedLocally ? .green : .indigo)
                        }
                        if !rt.config.enabled {
                            PillTag(text: "停用", color: .secondary)
                        } else if !rt.resolved.canSweep {
                            PillTag(text: "仅查询", color: .secondary)
                        }
                    }

                    HStack(spacing: 6) {
                        CopyAddressPill(
                            textToCopy: rt.resolved.address,
                            displayText: Format.shortAddress(rt.resolved.address)
                        )
                        .padding(.leading, -5)

                        if rt.config.threshold > 0 {
                            Text("阈值 \(formatThreshold(rt.config.threshold))")
                                .font(.system(size: 10, weight: rt.isAboveThreshold ? .semibold : .regular))
                                .foregroundColor(rt.isAboveThreshold ? .orange : .secondary)
                                .monospacedDigit()
                        }
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(rt.balanceText)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    if let value = rt.valueCNY {
                        Text("≈ " + Format.fiat(value, currency: fiat))
                            .font(.system(size: 11, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    } else if rt.config.enabled {
                        Text("暂无报价")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(isHovered ? .primary.opacity(0.55) : .secondary.opacity(0.32))
            }
            .contentShape(Rectangle())
            .onTapGesture { onSelect() }
            .help("点击查看该地址全部币种详情、完整地址与转账入口")

            if !rt.extraHoldings.isEmpty || rt.unpricedTokenCount > 0 {
                extraHoldingsView
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect() }
                    .help("点击查看全部币种与合约地址详情")
            }

            if let paused = rt.config.autoTransferPausedReason, !paused.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "pause.circle.fill")
                        .font(.system(size: 10.5))
                        .foregroundColor(.orange)
                    Text(paused)
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("编辑") { onEdit() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.accentColor)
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
                    Text("自动转账未就绪：\(readiness.issues.first ?? "")")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button("去配置") { onEdit() }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(.accentColor)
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
                    }
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundColor(statusTextColor)
                        .lineLimit(2)
                        .help(statusText)
                }

                Spacer(minLength: 6)

                if rt.resolved.canSweep {
                    if !rt.config.isVault {
                        Toggle(isOn: sweepBinding) {
                            Text("自动")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                        .help(readiness.isReady
                              ? "余额达到阈值时按策略自动转账（需打开顶部总开关）"
                              : "开启自动转账（当前待补全：\(readiness.issues.joined(separator: "；"))）")
                    }

                    if rt.pendingAutoTransferApproval {
                        Button("确认转出") { onTransfer(true) }
                            .buttonStyle(.borderedProminent)
                            .tint(.orange)
                            .controlSize(.mini)
                            .help("已达阈值，点击核对信息并确认转出")
                    } else {
                        Button("转出") { onTransfer(false) }
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                            .help("诊断可转币种，选择已保存收款钱包或新建冷钱包后转出")
                    }
                }

                HStack(spacing: 1) {
                    ToolbarIconButton(
                        systemName: "clock.arrow.circlepath",
                        help: showingHistory ? "收起交易历史" : "查看交易历史",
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
                        help: "编辑钱包",
                        size: 22,
                        action: onEdit
                    )
                    ToolbarIconButton(
                        systemName: "trash",
                        help: "删除钱包",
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
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(isHovered ? 0.92 : 0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    rt.status == .error
                        ? Color.red.opacity(0.32)
                        : (isHovered ? Color.primary.opacity(0.14) : Color.primary.opacity(0.08)),
                    lineWidth: 0.75
                )
        )
        .opacity(rt.config.enabled ? 1.0 : 0.72)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
        .confirmationDialog("删除钱包「\(rt.displayName)」？", isPresented: $confirmDelete) {
            Button("删除", role: .destructive) { model.deleteWallet(id: rt.id) }
            Button("取消", role: .cancel) {}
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
                        Text("暂无报价")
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
                            Text("另含 \(rt.unpricedTokenCount) 个未识别/未定价代币")
                                .font(.system(size: 10))
                        }
                        .foregroundColor(.secondary.opacity(0.85))
                    }
                    Spacer()
                    if rt.extraValueCNY > 0 {
                        Text("地址合计 ≈ " + Format.fiat(rt.combinedValueCNY, currency: fiat))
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
                Text("近期交易")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                if rt.historyLoading {
                    ProgressView().controlSize(.mini)
                }
            }

            if rt.historyLoading && rt.history.isEmpty {
                Text("加载中…")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.vertical, 4)
            } else if rt.history.isEmpty {
                Text("暂无交易记录")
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
                            font: .system(size: 10.5, design: .monospaced)
                        )
                        .padding(.leading, -5)
                        ExplorerLinkButton(
                            url: ExplorerURL.transaction(
                                tx.hash,
                                baseChain: rt.baseChain,
                                testnet: model.config.settings.testnet,
                                evmChainId: model.config.providers.ethChainId
                            ),
                            help: "在区块浏览器中查看该交易"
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
            set: { model.setWalletSweep(id: rt.id, enabled: $0) }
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

    private var statusText: String {
        if rt.pendingAutoTransferApproval { return "已达阈值 · 待确认转出" }
        switch rt.status {
        case .error: return rt.lastError ?? "错误"
        case .queryOnly: return "仅查询（无私钥）"
        case .disabled: return "已停用"
        case .ready: return "已达阈值" + (rt.config.sweepEnabled ? "" : "（未开启自动转账）")
        case .sweeping: return "转账中…"
        case .idle:
            if let checked = rt.lastChecked {
                return "正常 · " + Format.timeAgo(checked)
            }
            return "等待首次查询…"
        }
    }

    private func formatThreshold(_ t: Double) -> String {
        String(format: "%.6g", t)
    }
}
