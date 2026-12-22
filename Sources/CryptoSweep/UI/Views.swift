import SwiftUI
import AppKit

// MARK: - Sheet routing

enum ActiveSheet: Identifiable {
    case detail(String)
    case editor(WalletConfig?)
    case lookup
    case settings
    case events

    var id: String {
        switch self {
        case .detail(let walletID): return "detail-\(walletID)"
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

    private var enabledCount: Int {
        model.runtimes.filter { $0.config.enabled }.count
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            portfolioHero
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 8)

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
        .frame(width: 420)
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
                    }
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
                    help: "查询任意地址余额",
                    action: { activeSheet = .lookup }
                )
                ToolbarIconButton(
                    systemName: "arrow.clockwise",
                    help: "立即刷新余额（至少间隔 \(Int(Settings.manualRefreshCooldownSeconds)) 秒）",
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
                Text("总资产估值")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.secondary)
                Text(Format.cny(model.totalCNY))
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
                    Text("自动归集")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("开启后，达到阈值且开启单钱包归集的钱包会自动执行归集")

                if model.config.settings.sweepDryRun {
                    PillTag(text: "DRY-RUN 模拟", color: .orange)
                } else if model.config.settings.autoSweepMaster {
                    PillTag(text: "实时广播", color: .green)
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
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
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
                HStack {
                    Text("监测钱包")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    PillTag(text: "\(model.runtimes.count)", color: .secondary)
                    Spacer()
                    Text("点击地址复制")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary.opacity(0.75))
                }
                .padding(.horizontal, 14)
                .padding(.top, 2)
                .padding(.bottom, 6)

                ScrollView(.vertical, showsIndicators: listContentHeight > 410) {
                    LazyVStack(spacing: 8) {
                        ForEach(model.runtimes) { rt in
                            WalletRowView(
                                rt: rt,
                                model: model,
                                onSelect: { activeSheet = .detail(rt.id) },
                                onEdit: { activeSheet = .editor(rt.config) }
                            )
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
                FooterActionButton(title: "查地址", systemName: "magnifyingglass") {
                    activeSheet = .lookup
                }
                FooterActionButton(title: "设置", systemName: "gearshape") {
                    activeSheet = .settings
                }
                FooterActionButton(title: "事件", systemName: "list.bullet.rectangle") {
                    activeSheet = .events
                }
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

// MARK: - Wallet row card

struct WalletRowView: View {
    let rt: WalletRuntime
    @ObservedObject var model: AppModel
    let onSelect: () -> Void
    let onEdit: () -> Void
    @State private var showingHistory = false
    @State private var confirmDelete = false
    @State private var confirmSweep = false
    @State private var isHovered = false

    private var chainStyle: ChainStyle { ChainStyle.forChain(rt.config.chain) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Main identity & balance row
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
                        Text("≈ " + Format.cny(value))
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
            .help("点击查看该地址全部币种详情与完整地址")

            if !rt.extraHoldings.isEmpty || rt.unpricedTokenCount > 0 {
                extraHoldingsView
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect() }
                    .help("点击查看全部币种与合约地址详情")
            }

            Divider()
                .opacity(0.55)

            // Status & action row
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    if rt.status == .sweeping {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(statusText)
                        .font(.system(size: 11))
                        .foregroundColor(statusTextColor)
                        .lineLimit(2)
                        .help(statusText)
                }

                Spacer(minLength: 6)

                if rt.resolved.canSweep {
                    Toggle(isOn: sweepBinding) {
                        Text("归集")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .help("余额达到阈值时自动归集（需打开总开关）")

                    Button("立即归集") { confirmSweep = true }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                        .help("手动触发一次归集")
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
        .confirmationDialog(sweepConfirmTitle, isPresented: $confirmSweep, titleVisibility: .visible) {
            Button(
                model.config.settings.sweepDryRun ? "执行 dry-run 归集" : "确认广播归集",
                role: model.config.settings.sweepDryRun ? nil : .destructive
            ) {
                model.manualSweep(id: rt.id)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(sweepConfirmMessage)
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
                        Text("≈ " + Format.cny(val))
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
                        Text("地址合计 ≈ " + Format.cny(rt.combinedValueCNY))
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
                    HStack(spacing: 6) {
                        CopyAddressPill(
                            textToCopy: tx.hash,
                            displayText: String(tx.hash.prefix(12)) + "…",
                            showIcon: false,
                            font: .system(size: 10.5, design: .monospaced)
                        )
                        .padding(.leading, -5)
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

    private var sweepConfirmTitle: String {
        model.config.settings.sweepDryRun ? "确认模拟归集「\(rt.displayName)」？" : "确认立即归集「\(rt.displayName)」？"
    }

    private var sweepConfirmMessage: String {
        let target = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let targetText = !target.isEmpty ? target : (rt.config.autoGenerateTarget ? "自动生成新冷钱包" : "（未设置）")
        let modeText = rt.config.sweepMode == .all ? "全部归集" : "保留阈值 \(formatThreshold(rt.config.threshold))，归集超出部分"
        let warn = model.config.settings.sweepDryRun ? "当前为 dry-run 模式，不会真正广播。" : "交易一旦广播不可撤回，请核对目标地址。"
        return "模式：\(modeText)\n目标：\(targetText)\n\(warn)"
    }

    private var sweepBinding: Binding<Bool> {
        Binding(
            get: { rt.config.sweepEnabled },
            set: { model.setWalletSweep(id: rt.id, enabled: $0) }
        )
    }

    private var statusColor: Color {
        switch rt.status {
        case .idle: return .green
        case .ready: return .orange
        case .sweeping: return .blue
        case .error: return .red
        case .queryOnly: return .gray
        case .disabled: return .gray
        }
    }

    private var statusTextColor: Color {
        switch rt.status {
        case .error: return .red
        case .ready: return .orange
        case .sweeping: return .blue
        default: return .secondary
        }
    }

    private var statusText: String {
        switch rt.status {
        case .error: return rt.lastError ?? "错误"
        case .queryOnly: return "仅查询（无私钥）"
        case .disabled: return "已停用"
        case .ready: return "已达阈值" + (rt.config.sweepEnabled ? "" : "（未开启归集）")
        case .sweeping: return "归集中…"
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

// MARK: - Wallet detail sheet

struct WalletDetailView: View {
    @ObservedObject var model: AppModel
    let walletID: String
    let onEdit: (WalletConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var isRequerying = false
    @State private var liveSnapshot: AddressLookupResult?
    @State private var queryError: String?
    @State private var queryTask: Task<Void, Never>?

    // Transfer panel state (inline navigation avoids macOS 13 nested-sheet quirks)
    @State private var activeTransferAsset: TransferAsset?
    @State private var recipientInput = ""
    @State private var sendAll = false
    @State private var amountInput = ""
    @State private var confirmTransfer = false
    @State private var isSending = false
    @State private var transferError: String?
    @State private var transferOutcome: TransferOutcome?

    private var runtime: WalletRuntime? {
        model.runtimes.first(where: { $0.id == walletID })
    }

    private struct DisplayHolding: Identifiable {
        let id: String
        let symbol: String
        let typeLabel: String
        let contract: String
        let balanceText: String
        let priceCNY: Double?
        let valueCNY: Double?
        let isPrimary: Bool
        let asset: TransferAsset
        let eligibility: TransferEligibility
    }

    var body: some View {
        VStack(spacing: 0) {
            if let rt = runtime {
                let holdings = buildHoldings(for: rt)
                if let asset = activeTransferAsset {
                    transferPanel(rt: rt, selectedAsset: asset, holdings: holdings)
                } else {
                    detailPanel(rt: rt, holdings: holdings)
                }
            } else {
                SheetHeader(icon: "wallet.pass", tint: .secondary, title: "钱包详情")
                Text("未找到该钱包（可能已被删除）")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                SheetFooter {
                    Spacer()
                    Button("关闭") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(width: 580)
        .frame(minHeight: 480, maxHeight: 700)
        .onDisappear {
            queryTask?.cancel()
        }
    }

    @ViewBuilder
    private func detailPanel(rt: WalletRuntime, holdings: [DisplayHolding]) -> some View {
        let baseChain = rt.baseChain
        let baseStyle = ChainStyle.forChain(baseChain)
        let unpriced = liveSnapshot?.unpricedItems ?? rt.unpricedTokens
        let totalCNY = liveSnapshot?.totalCNY ?? rt.combinedValueCNY
        let isTestnet = liveSnapshot?.isTestnet ?? model.config.settings.testnet
        let updatedAt = liveSnapshot?.queriedAt ?? rt.lastChecked
        let transferableHoldings = holdings.filter { $0.eligibility.isAvailable }
        let footerDisableReason = transferableHoldings.isEmpty
            ? (holdings.first?.eligibility.reason ?? "当前没有可转账的资产")
            : nil

        SheetHeader(
            icon: "wallet.pass.fill",
            tint: ChainStyle.tokenColor(symbol: rt.resolved.symbol, fallback: baseStyle.color),
            title: rt.displayName,
            subtitle: Format.chainName(rt.config.chain)
        ) {
            Button {
                requeryAddress(rt.resolved.address)
            } label: {
                if isRequerying {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("查询中")
                    }
                } else {
                    Label("重新查询", systemImage: "arrow.clockwise")
                }
            }
            .controlSize(.small)
            .disabled(isRequerying)
            .help("向链上接口重新拉取该地址全部币种余额与实时报价")
        }

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Hero card with full untruncated address & total value
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        ChainBadge(
                            chain: rt.config.chain,
                            symbol: rt.resolved.symbol,
                            size: 36,
                            statusColor: statusColor(for: rt)
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                PillTag(text: baseStyle.shortLabel, color: baseStyle.color)
                                if liveSnapshot != nil {
                                    PillTag(text: "实时快照", color: .green)
                                }
                                if isTestnet {
                                    PillTag(text: "测试网", color: .orange)
                                }
                                if !rt.config.enabled {
                                    PillTag(text: "停用", color: .secondary)
                                } else if !rt.resolved.canSweep {
                                    PillTag(text: "仅查询", color: .secondary)
                                }
                                if let activated = liveSnapshot?.isActivated, !activated {
                                    PillTag(text: "未激活", color: .orange)
                                }
                            }
                            HStack(spacing: 6) {
                                Text(statusText(for: rt))
                                    .font(.system(size: 11))
                                    .foregroundColor(rt.status == .error ? .red : .secondary)
                                if let updatedAt {
                                    Text("· " + Format.dateTime(updatedAt))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(.secondary.opacity(0.85))
                                }
                            }
                        }
                        Spacer(minLength: 4)
                    }

                    // Full address box
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("完整地址")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            CopyIconButton(textToCopy: rt.resolved.address, help: "复制完整地址")
                        }
                        Text(rt.resolved.address)
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundColor(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
                    )

                    Divider()

                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("地址总估值（已识别币种）")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.secondary)
                            Text(unpriced.isEmpty
                                 ? "共 \(holdings.count) 个已识别币种"
                                 : "共 \(holdings.count) 个已识别 · \(unpriced.count) 个未识别/未定价")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary.opacity(0.85))
                        }
                        Spacer()
                        Text(isTestnet ? "测试网（无真实市值）" : Format.cny(totalCNY))
                            .font(.system(size: isTestnet ? 14 : 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(isTestnet ? .secondary : .primary)
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.82))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                if let err = rt.lastError, liveSnapshot == nil {
                    BannerCard(style: .error, title: "最近查询异常", message: err)
                }
                if let queryError {
                    BannerCard(style: .error, title: "重新查询失败", message: queryError)
                }
                if let warning = liveSnapshot?.priceWarning {
                    BannerCard(style: .warning, message: warning)
                }
                if let note = liveSnapshot?.note {
                    BannerCard(style: .info, message: note)
                }

                // Sweep / threshold info (when configured)
                if rt.config.threshold > 0 || !rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rt.config.autoGenerateTarget {
                    sweepSummaryCard(for: rt)
                }

                // All recognized holdings
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("全部已识别持仓")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                        PillTag(text: "\(holdings.count)", color: .secondary)
                        Spacer()
                        if !isTestnet && totalCNY > 0 {
                            Text("按价值降序")
                                .font(.system(size: 10))
                                .foregroundColor(.secondary.opacity(0.75))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 8)

                    Divider()

                    ForEach(Array(holdings.enumerated()), id: \.element.id) { idx, item in
                        holdingRow(item, baseChain: baseChain, totalCNY: totalCNY, isTestnet: isTestnet)
                        if idx < holdings.count - 1 {
                            Divider().padding(.leading, 50)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.70))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                // Unpriced / unknown tokens (expanded so every contract address is visible)
                if !unpriced.isEmpty {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 6) {
                            Image(systemName: "questionmark.diamond.fill")
                                .font(.system(size: 12.5))
                                .foregroundColor(.orange)
                            Text("未识别 / 未定价代币")
                                .font(.system(size: 12, weight: .semibold))
                            PillTag(text: "\(unpriced.count)", color: .orange)
                            Spacer()
                            Text("不计入总市值")
                                .font(.system(size: 10))
                                .foregroundColor(.orange)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 4)

                        Text("谨防空投或仿盘假币，以下合约资产未纳入人民币总值计算。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 8)

                        Divider().opacity(0.6)

                        ForEach(Array(unpriced.enumerated()), id: \.element.id) { idx, item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    if let sym = item.symbol, !sym.isEmpty {
                                        PillTag(text: sym, color: .secondary)
                                    } else {
                                        PillTag(text: "未知合约", color: .orange)
                                    }
                                    Text(item.amountText)
                                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.primary.opacity(0.88))
                                    Spacer()
                                    Text("暂无估值")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                    Button("转账") {}
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(true)
                                        .help("未识别合约或缺少小数位，暂不支持转账")
                                }
                                HStack(alignment: .top, spacing: 6) {
                                    Text("合约")
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(.secondary)
                                        .padding(.top, 1)
                                    Text(item.contract)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    CopyIconButton(textToCopy: item.contract, help: "复制完整合约地址")
                                }
                                Text("不可转账：未识别合约或缺少小数位")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary.opacity(0.85))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)

                            if idx < unpriced.count - 1 {
                                Divider().padding(.leading, 12).opacity(0.55)
                            }
                        }
                    }
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.orange.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.22), lineWidth: 0.75)
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }

        SheetFooter {
            Button {
                queryTask?.cancel()
                onEdit(rt.config)
            } label: {
                Label("编辑钱包", systemImage: "pencil")
            }

            if let reason = footerDisableReason {
                HStack(spacing: 6) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Text(reason)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .help(reason)
                }
            }

            Spacer(minLength: 8)

            Button {
                if let first = transferableHoldings.first {
                    openTransfer(asset: first.asset)
                }
            } label: {
                Label("转账到指定地址", systemImage: "paperplane.fill")
            }
            .buttonStyle(.borderedProminent)
            .disabled(transferableHoldings.isEmpty)
            .help(footerDisableReason ?? "向指定公开地址发起转账")

            Button("关闭") {
                queryTask?.cancel()
                dismiss()
            }
            .keyboardShortcut(.cancelAction)
        }
    }

    private func holdingRow(_ item: DisplayHolding, baseChain: Chain, totalCNY: Double, isTestnet: Bool) -> some View {
        let baseStyle = ChainStyle.forChain(baseChain)
        let color = ChainStyle.tokenColor(symbol: item.symbol, fallback: baseStyle.color)
        let share: Double? = (!isTestnet && totalCNY > 0 && (item.valueCNY ?? 0) > 0)
            ? min(max((item.valueCNY ?? 0) / totalCNY, 0), 1)
            : nil

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                ChainBadge(symbol: item.symbol, chain: baseChain, size: 28)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(item.symbol)
                            .font(.system(size: 13, weight: .semibold))
                        if item.isPrimary {
                            PillTag(text: "主监测", color: .accentColor)
                        }
                        PillTag(text: item.typeLabel, color: item.typeLabel == "原生" ? baseStyle.color : .secondary)
                    }
                    HStack(spacing: 6) {
                        if let price = item.priceCNY {
                            Text(String(format: "单价 ¥%.4g", price))
                                .font(.system(size: 10.5, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                        if let share {
                            Text(String(format: "占比 %.1f%%", share * 100))
                                .font(.system(size: 10.5, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary.opacity(0.85))
                        }
                    }
                }

                Spacer(minLength: 8)

                VStack(alignment: .trailing, spacing: 2) {
                    Text(item.balanceText)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.primary)
                    if let val = item.valueCNY {
                        Text("≈ " + Format.cny(val))
                            .font(.system(size: 11.5, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.secondary)
                    } else if !isTestnet {
                        Text("暂无报价")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                }
            }

            if let share {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(color.opacity(0.72))
                            .frame(width: max(3, proxy.size.width * share))
                    }
                }
                .frame(height: 3)
                .padding(.leading, 38)
            }

            if !item.contract.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Text("合约")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.top, 1)
                    Text(item.contract)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    CopyIconButton(textToCopy: item.contract, help: "复制完整合约地址")
                }
                .padding(.leading, 38)
            }

            HStack(spacing: 6) {
                switch item.eligibility {
                case .available(let warning):
                    if let warning {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                        Text(warning)
                            .font(.system(size: 10))
                            .foregroundColor(.orange)
                            .lineLimit(2)
                    } else {
                        Text("支持直接转出到指定地址")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                    Spacer(minLength: 8)
                    Button {
                        openTransfer(asset: item.asset)
                    } label: {
                        Label("转账", systemImage: "paperplane")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("将 \(item.symbol) 转账到指定地址")
                case .unavailable(let reason):
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text("不可转账：\(reason)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button {
                    } label: {
                        Label("转账", systemImage: "paperplane")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(true)
                    .help(reason)
                }
            }
            .padding(.leading, 38)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    // MARK: - Inline Transfer Panel

    @ViewBuilder
    private func transferPanel(rt: WalletRuntime, selectedAsset: TransferAsset, holdings: [DisplayHolding]) -> some View {
        let baseChain = rt.baseChain
        let baseStyle = ChainStyle.forChain(baseChain)
        let currentHolding = holdings.first(where: { $0.asset.id == selectedAsset.id })
        let liveAsset = currentHolding?.asset ?? selectedAsset
        let eligibility = currentHolding?.eligibility ?? MonitorEngine.evaluateTransferEligibility(
            canSweep: rt.resolved.canSweep,
            isBusy: rt.status == .sweeping,
            hasConfigError: rt.resolved.error != nil,
            asset: liveAsset,
            nativeBalanceRaw: nil,
            tronFeeLimitSun: model.config.settings.tronFeeLimitSun
        )
        let recipientValidation = MonitorEngine.validateRecipient(
            recipientInput,
            baseChain: baseChain,
            sourceAddress: rt.resolved.address,
            testnet: model.config.settings.testnet
        )
        let amountCheck = parseTransferAmount(for: liveAsset)
        let canSubmit = transferOutcome == nil
            && !isSending
            && eligibility.isAvailable
            && recipientValidation.isValid
            && amountCheck.mode != nil

        SheetHeader(
            icon: "paperplane.fill",
            tint: ChainStyle.tokenColor(symbol: liveAsset.symbol, fallback: baseStyle.color),
            title: "转账 · \(liveAsset.symbol)",
            subtitle: "从「\(rt.displayName)」转出至指定地址"
        ) {
            Button {
                activeTransferAsset = nil
                transferError = nil
                transferOutcome = nil
            } label: {
                Label("返回详情", systemImage: "chevron.left")
            }
            .controlSize(.small)
            .disabled(isSending)
        }

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.config.settings.sweepDryRun {
                    BannerCard(style: .warning, title: "DRY-RUN 模拟模式", message: "当前开启了模拟模式，确认后仅记录日志与签名结果，不会真正广播上链。", selectable: false)
                }

                if let outcome = transferOutcome {
                    VStack(alignment: .leading, spacing: 8) {
                        BannerCard(
                            style: .success,
                            title: outcome.dryRun ? "模拟转账完成（未广播）" : "转账已广播至链上",
                            message: "数量：\(outcome.sentAmountText)\n目标：\(outcome.recipient)",
                            selectable: true
                        )
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(outcome.dryRun ? "交易摘要 / 标记" : "交易哈希 (txid)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                CopyIconButton(textToCopy: outcome.txid, help: "复制交易哈希")
                            }
                            Text(outcome.txid)
                                .font(.system(size: 11.5, design: .monospaced))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.8))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                    }
                } else {
                    // Asset selection
                    VStack(alignment: .leading, spacing: 8) {
                        Text("选择转出币种")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                        VStack(spacing: 6) {
                            ForEach(holdings) { h in
                                let isPicked = h.asset.id == liveAsset.id
                                Button {
                                    activeTransferAsset = h.asset
                                    transferError = nil
                                    amountInput = ""
                                } label: {
                                    HStack(spacing: 9) {
                                        ChainBadge(symbol: h.symbol, chain: baseChain, size: 24)
                                        VStack(alignment: .leading, spacing: 1) {
                                            HStack(spacing: 5) {
                                                Text(h.symbol)
                                                    .font(.system(size: 12, weight: .semibold))
                                                    .foregroundColor(h.eligibility.isAvailable ? .primary : .secondary)
                                                PillTag(text: h.typeLabel, color: h.typeLabel == "原生" ? baseStyle.color : .secondary)
                                            }
                                            if let r = h.eligibility.reason {
                                                Text(r)
                                                    .font(.system(size: 10))
                                                    .foregroundColor(.secondary)
                                            }
                                        }
                                        Spacer()
                                        Text(h.balanceText)
                                            .font(.system(size: 12, weight: .medium, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundColor(h.eligibility.isAvailable ? .primary : .secondary)
                                        Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 14))
                                            .foregroundColor(isPicked ? .accentColor : .secondary.opacity(0.45))
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(isPicked ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.025))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder(isPicked ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: isPicked ? 1 : 0.75)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .disabled(!h.eligibility.isAvailable)
                                .opacity(h.eligibility.isAvailable ? 1.0 : 0.62)
                                .help(h.eligibility.reason ?? "选择转出 \(h.symbol)")
                            }
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.70))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )

                    if let warning = eligibility.warning {
                        BannerCard(style: .warning, title: "注意", message: warning, selectable: false)
                    } else if let reason = eligibility.reason {
                        BannerCard(style: .error, title: "当前无法转账", message: reason, selectable: false)
                    }

                    // Recipient address input
                    VStack(alignment: .leading, spacing: 7) {
                        Text("接收地址")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)

                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                TextField(recipientPlaceholder(for: baseChain), text: $recipientInput)
                                    .font(.system(size: 12, design: .monospaced))
                                    .textFieldStyle(.plain)
                                if !recipientInput.isEmpty {
                                    Button {
                                        recipientInput = ""
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(Color(nsColor: .textBackgroundColor))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(
                                        recipientInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                            ? Color.primary.opacity(0.16)
                                            : (recipientValidation.isValid ? Color.green.opacity(0.45) : Color.red.opacity(0.45)),
                                        lineWidth: 0.75
                                    )
                            )

                            Button {
                                if let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                                   !str.isEmpty {
                                    recipientInput = str
                                }
                            } label: {
                                Label("粘贴", systemImage: "doc.on.clipboard")
                            }
                            .controlSize(.small)
                        }

                        HStack(spacing: 5) {
                            if recipientInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text(recipientValidation.message)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                            } else if recipientValidation.isSelfTransfer {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.orange)
                                Text(recipientValidation.message)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.orange)
                            } else if recipientValidation.isValid {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.green)
                                Text(recipientValidation.message)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.green)
                            } else {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.red)
                                Text(recipientValidation.message)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.red)
                            }
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.70))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )

                    // Amount input
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("转账金额")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Picker("", selection: $sendAll) {
                                Text("指定金额").tag(false)
                                Text("全部转出").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 170)
                        }

                        if sendAll {
                            HStack {
                                Text("可用余额：\(liveAsset.balanceText)")
                                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                Spacer()
                                if liveAsset.isNative && (baseChain == .btc || baseChain == .eth) {
                                    Text("将自动扣除矿工费 / gas")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                }
                            }
                        } else {
                            HStack(spacing: 8) {
                                TextField("输入 \(liveAsset.symbol) 数量", text: $amountInput)
                                    .textFieldStyle(.roundedBorder)
                                    .font(.system(size: 12.5, design: .rounded))
                                    .monospacedDigit()
                                Text(liveAsset.symbol)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.secondary)
                                Button("最大") {
                                    sendAll = true
                                }
                                .controlSize(.small)
                            }

                            HStack {
                                if let errMsg = amountCheck.error, !amountInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(errMsg)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.red)
                                } else {
                                    Text("可用：\(liveAsset.balanceText)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                if let estCNY = amountCheck.estimatedCNY {
                                    Text("≈ " + Format.cny(estCNY))
                                        .font(.system(size: 11, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.70))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )

                    if let transferError {
                        BannerCard(style: .error, title: "转账失败", message: transferError)
                    }

                    if !model.config.settings.sweepDryRun {
                        Text("提示：区块链交易一旦广播不可撤回，请务必核对接收地址与币种网络。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 2)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }

        SheetFooter {
            if transferOutcome != nil {
                Spacer()
                Button("返回详情") {
                    activeTransferAsset = nil
                    transferOutcome = nil
                    transferError = nil
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            } else {
                Button("返回详情") {
                    activeTransferAsset = nil
                    transferError = nil
                }
                .disabled(isSending)

                Spacer()

                Button("取消") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .disabled(isSending)

                Button {
                    confirmTransfer = true
                } label: {
                    if isSending {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("发送中…")
                        }
                    } else {
                        Text(model.config.settings.sweepDryRun ? "模拟转账" : "确认转账")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canSubmit)
            }
        }
        .confirmationDialog(
            model.config.settings.sweepDryRun ? "确认模拟转出 \(liveAsset.symbol)？" : "确认立即转出 \(liveAsset.symbol)？",
            isPresented: $confirmTransfer,
            titleVisibility: .visible
        ) {
            Button(
                model.config.settings.sweepDryRun ? "执行 dry-run 模拟" : "确认广播转账",
                role: model.config.settings.sweepDryRun ? nil : .destructive
            ) {
                executeTransfer(rt: rt, asset: liveAsset)
            }
            Button("取消", role: .cancel) {}
        } message: {
            let trimmedTo = recipientInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let amountText = sendAll
                ? "全部可用余额（\(liveAsset.balanceText)\(liveAsset.isNative && (baseChain == .btc || baseChain == .eth) ? "，扣除手续费" : "")）"
                : "\(amountInput.trimmingCharacters(in: .whitespacesAndNewlines)) \(liveAsset.symbol)"
            let warn = model.config.settings.sweepDryRun
                ? "当前为 dry-run 模式，不会真正广播。"
                : "交易一旦广播不可撤回，请核对目标地址。"
            Text("币种：\(liveAsset.symbol)\n数量：\(amountText)\n目标：\(trimmedTo)\n\(warn)")
        }
    }

    private func openTransfer(asset: TransferAsset) {
        activeTransferAsset = asset
        recipientInput = ""
        sendAll = false
        amountInput = ""
        transferError = nil
        transferOutcome = nil
    }

    private func recipientPlaceholder(for baseChain: Chain) -> String {
        switch baseChain {
        case .btc: return model.config.settings.testnet ? "tb1… / m… / n… / 2…" : "bc1… / 1… / 3…"
        case .eth: return "0x…"
        case .tron: return "T… 或 41… hex"
        default: return "输入目标地址"
        }
    }

    private func parseTransferAmount(for asset: TransferAsset) -> (mode: TransferAmountMode?, error: String?, estimatedCNY: Double?) {
        if sendAll {
            return (.all, nil, asset.priceCNY.map { asset.balanceDisplay * $0 })
        }
        let trimmed = amountInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (nil, "请输入转账金额", nil)
        }
        guard let value = Double(trimmed), value.isFinite, value > 0 else {
            return (nil, "金额必须是大于 0 的数字", nil)
        }
        guard let raw = U256.fromDisplay(value, decimals: asset.decimals), !raw.isZero else {
            return (nil, "金额超出精度或范围", nil)
        }
        if raw > asset.balanceRaw {
            return (nil, "超过可用余额（\(asset.balanceText)）", nil)
        }
        if asset.baseChain == .btc && asset.isNative && raw < U256(546) {
            return (nil, "BTC 转账金额不能低于 546 sat (0.00000546 BTC)", nil)
        }
        return (.exact(raw), nil, asset.priceCNY.map { value * $0 })
    }

    private func executeTransfer(rt: WalletRuntime, asset: TransferAsset) {
        guard let mode = parseTransferAmount(for: asset).mode else { return }
        let target = recipientInput.trimmingCharacters(in: .whitespacesAndNewlines)
        isSending = true
        transferError = nil
        Task {
            do {
                let outcome = try await model.engine.manualTransfer(
                    walletID: rt.id,
                    asset: asset,
                    recipient: target,
                    amountMode: mode
                )
                isSending = false
                transferOutcome = outcome
                if !outcome.dryRun {
                    liveSnapshot = nil
                    Task {
                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                        await model.engine.refreshNow()
                    }
                }
            } catch {
                isSending = false
                transferError = error.localizedDescription
            }
        }
    }

    private func sweepSummaryCard(for rt: WalletRuntime) -> some View {
        let target = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right.circle")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Text("监测与归集配置")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                Spacer()
                Text(rt.config.sweepMode == .all ? "全部归集" : "保留阈值，归集超出部分")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            if rt.config.threshold > 0 {
                HStack {
                    Text("归集阈值")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(String(format: "%.6g", rt.config.threshold)) \(rt.resolved.symbol)")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(rt.isAboveThreshold ? .orange : .primary)
                }
            }

            if !target.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("目标地址")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        Spacer()
                        CopyIconButton(textToCopy: target, help: "复制完整目标地址")
                    }
                    Text(target)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.primary.opacity(0.9))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if rt.config.autoGenerateTarget {
                HStack {
                    Text("目标地址")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("达到阈值时自动生成新冷钱包")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
        )
    }

    private func buildHoldings(for rt: WalletRuntime) -> [DisplayHolding] {
        let primaryContract = rt.config.token?.contract.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let primaryContractLower = primaryContract.lowercased()
        let baseChain = rt.baseChain
        let tokenTypeLabel = (baseChain == .tron) ? "TRC20" : "ERC20"
        let isBusy = (rt.status == .sweeping)
        let hasConfigError = (rt.resolved.error != nil)
        let tronFeeLimit = model.config.settings.tronFeeLimitSun

        if let snap = liveSnapshot {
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
                    id: h.id,
                    baseChain: baseChain,
                    symbol: h.symbol,
                    contract: h.contract,
                    decimals: h.decimals,
                    balanceRaw: h.balanceRaw,
                    balanceDisplay: h.balanceDisplay,
                    priceCNY: h.priceCNY,
                    isNative: isNative,
                    isKnown: h.isKnown
                )
                let elig = MonitorEngine.evaluateTransferEligibility(
                    canSweep: rt.resolved.canSweep,
                    isBusy: isBusy,
                    hasConfigError: hasConfigError,
                    asset: asset,
                    nativeBalanceRaw: isNative ? h.balanceRaw : nativeRaw,
                    tronFeeLimitSun: tronFeeLimit
                )
                return DisplayHolding(
                    id: h.id,
                    symbol: h.symbol,
                    typeLabel: isNative ? "原生" : tokenTypeLabel,
                    contract: h.contract,
                    balanceText: h.balanceText,
                    priceCNY: h.priceCNY,
                    valueCNY: h.valueCNY,
                    isPrimary: isPrimary,
                    asset: asset,
                    eligibility: elig
                )
            }.sorted { lhs, rhs in
                let lv = lhs.valueCNY ?? -1
                let rv = rhs.valueCNY ?? -1
                if lv != rv { return lv > rv }
                return lhs.isPrimary && !rhs.isPrimary
            }
        }

        let primaryIsNative = (rt.config.chain == .btc || rt.config.chain == .eth || rt.config.chain == .tron)
        let nativeRaw: U256?
        if primaryIsNative {
            nativeRaw = rt.balanceRaw
        } else if let nativeExtra = rt.extraHoldings.first(where: { $0.id == "native" }) {
            nativeRaw = nativeExtra.balanceRaw
        } else if rt.lastChecked != nil {
            nativeRaw = .zero
        } else {
            nativeRaw = nil
        }

        let primaryAsset = TransferAsset(
            id: primaryIsNative ? "native" : primaryContractLower,
            baseChain: baseChain,
            symbol: rt.resolved.symbol,
            contract: primaryIsNative ? "" : primaryContract,
            decimals: rt.decimals,
            balanceRaw: rt.balanceRaw,
            balanceDisplay: rt.balanceDisplay,
            priceCNY: rt.priceCNY,
            isNative: primaryIsNative,
            isKnown: true
        )
        let primaryElig = MonitorEngine.evaluateTransferEligibility(
            canSweep: rt.resolved.canSweep,
            isBusy: isBusy,
            hasConfigError: hasConfigError,
            asset: primaryAsset,
            nativeBalanceRaw: primaryIsNative ? rt.balanceRaw : nativeRaw,
            tronFeeLimitSun: tronFeeLimit
        )
        var list: [DisplayHolding] = [
            DisplayHolding(
                id: primaryIsNative ? "native" : "primary-\(primaryContractLower)",
                symbol: rt.resolved.symbol,
                typeLabel: primaryIsNative ? "原生" : tokenTypeLabel,
                contract: primaryIsNative ? "" : primaryContract,
                balanceText: rt.balanceText,
                priceCNY: rt.priceCNY,
                valueCNY: rt.valueCNY,
                isPrimary: true,
                asset: primaryAsset,
                eligibility: primaryElig
            )
        ]

        for h in rt.extraHoldings {
            let isNative = (h.id == "native")
            let asset = TransferAsset(
                id: h.id,
                baseChain: baseChain,
                symbol: h.symbol,
                contract: h.contract,
                decimals: h.decimals,
                balanceRaw: h.balanceRaw,
                balanceDisplay: h.balanceDisplay,
                priceCNY: h.priceCNY,
                isNative: isNative,
                isKnown: h.isKnown
            )
            let elig = MonitorEngine.evaluateTransferEligibility(
                canSweep: rt.resolved.canSweep,
                isBusy: isBusy,
                hasConfigError: hasConfigError,
                asset: asset,
                nativeBalanceRaw: isNative ? h.balanceRaw : nativeRaw,
                tronFeeLimitSun: tronFeeLimit
            )
            list.append(DisplayHolding(
                id: "extra-\(h.id)",
                symbol: h.symbol,
                typeLabel: isNative ? "原生" : tokenTypeLabel,
                contract: h.contract,
                balanceText: h.balanceText,
                priceCNY: h.priceCNY,
                valueCNY: h.valueCNY,
                isPrimary: false,
                asset: asset,
                eligibility: elig
            ))
        }

        return list.sorted { lhs, rhs in
            let lv = lhs.valueCNY ?? -1
            let rv = rhs.valueCNY ?? -1
            if lv != rv { return lv > rv }
            return lhs.isPrimary && !rhs.isPrimary
        }
    }

    private func requeryAddress(_ address: String) {
        queryTask?.cancel()
        queryError = nil
        isRequerying = true
        let providers = model.config.providers
        let priceService = model.engine.priceService
        queryTask = Task {
            do {
                let res = try await AddressLookupService.lookup(
                    rawAddress: address,
                    providers: providers,
                    priceService: priceService
                )
                guard !Task.isCancelled else { return }
                isRequerying = false
                liveSnapshot = res
            } catch {
                guard !Task.isCancelled else { return }
                isRequerying = false
                queryError = error.localizedDescription
            }
        }
    }

    private func statusColor(for rt: WalletRuntime) -> Color {
        switch rt.status {
        case .idle: return .green
        case .ready: return .orange
        case .sweeping: return .blue
        case .error: return .red
        case .queryOnly, .disabled: return .gray
        }
    }

    private func statusText(for rt: WalletRuntime) -> String {
        switch rt.status {
        case .error: return "查询异常"
        case .queryOnly: return "仅查询（无私钥）"
        case .disabled: return "已停用"
        case .ready: return "已达阈值" + (rt.config.sweepEnabled ? "" : "（未开启归集）")
        case .sweeping: return "归集中…"
        case .idle: return "监测正常"
        }
    }
}

// MARK: - Wallet editor

struct WalletEditorView: View {
    @ObservedObject var model: AppModel
    let existing: WalletConfig?
    @Environment(\.dismiss) private var dismiss

    @State private var wallet: WalletConfig
    @State private var rawInput: String
    @State private var customDerivationPath: String
    @State private var detection: WalletDetectionResult
    @State private var selectedCandidateID: String?
    @State private var tokenPreset = "custom"
    @State private var validationError: String?
    @State private var isProbingBalances = false
    @State private var detectTask: Task<Void, Never>?
    @State private var probeTask: Task<Void, Never>?
    @State private var detectToken = 0
    @State private var userManuallyPickedCandidate = false
    @State private var pasteNotice: String?

    private var isNewWallet: Bool {
        guard let existing else { return true }
        return !model.config.wallets.contains(where: { $0.id == existing.id })
    }

    init(model: AppModel, existing: WalletConfig?) {
        self.model = model
        self.existing = existing
        let testnet = model.config.settings.testnet
        if let existing {
            _wallet = State(initialValue: existing)
            let initialInput = Self.initialInput(for: existing)
            let initialPath = existing.derivationPath
            _rawInput = State(initialValue: initialInput)
            _customDerivationPath = State(initialValue: initialPath)
            let initialDetection = WalletAutoDetector.detect(
                input: initialInput,
                passphrase: existing.mnemonicPassphrase,
                customDerivationPath: initialPath,
                testnet: testnet
            )
            _detection = State(initialValue: initialDetection)
            _selectedCandidateID = State(initialValue: Self.matchingCandidateID(for: existing, in: initialDetection.candidates))
            if let token = existing.token {
                let c = token.contract.lowercased()
                if c == TokenConfig.usdt.contract.lowercased() || c == TokenConfig.tronUsdt.contract.lowercased() {
                    _tokenPreset = State(initialValue: "usdt")
                } else if c == TokenConfig.usdc.contract.lowercased() {
                    _tokenPreset = State(initialValue: "usdc")
                } else {
                    _tokenPreset = State(initialValue: "custom")
                }
            }
        } else {
            _wallet = State(initialValue: WalletConfig())
            _rawInput = State(initialValue: "")
            _customDerivationPath = State(initialValue: "")
            _detection = State(initialValue: WalletAutoDetector.detect(input: "", testnet: testnet))
            _selectedCandidateID = State(initialValue: nil)
        }
    }

    private static func initialInput(for wallet: WalletConfig) -> String {
        if !wallet.mnemonic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return wallet.mnemonic }
        if !wallet.xprv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return wallet.xprv }
        if !wallet.privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return wallet.privateKey }
        return wallet.addressOverride
    }

    private static func matchingCandidateID(for wallet: WalletConfig, in candidates: [WalletCandidate]) -> String? {
        guard !candidates.isEmpty else { return nil }
        if wallet.chain == .btc {
            if !wallet.btcAddressType.isEmpty,
               let exact = candidates.first(where: { $0.chain == .btc && $0.btcAddressType?.rawValue == wallet.btcAddressType }) {
                return exact.id
            }
            return candidates.first(where: { $0.chain == .btc })?.id ?? candidates.first?.id
        }
        return candidates.first(where: { $0.chain == wallet.chain })?.id ?? candidates.first?.id
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: isNewWallet ? "plus.circle.fill" : "pencil.circle.fill",
                tint: .accentColor,
                title: isNewWallet ? "添加钱包" : "编辑钱包",
                subtitle: "粘贴私钥、助记词或公开地址，自动推断钱包类型与链"
            )

            Form {
                Section("基本信息") {
                    TextField("名称（可选）", text: $wallet.name, prompt: Text("留空则自动用地址前几位"))
                }

                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField(
                            "私钥 / 助记词 / xprv / 地址",
                            text: $rawInput,
                            prompt: Text("粘贴 WIF、64 位 hex 私钥、助记词、xprv 或公开地址…"),
                            axis: .vertical
                        )
                        .labelsHidden()
                        .font(.system(size: 12.5, design: .monospaced))
                        .lineLimit(2...4)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: rawInput) { _ in
                            pasteNotice = nil
                            scheduleDetect(immediate: false)
                        }

                        HStack(spacing: 8) {
                            Button {
                                pasteFromClipboard()
                            } label: {
                                Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                            }
                            .controlSize(.small)

                            if !rawInput.isEmpty {
                                Button("清空") {
                                    rawInput = ""
                                    customDerivationPath = ""
                                    pasteNotice = nil
                                    scheduleDetect(immediate: true)
                                }
                                .controlSize(.small)
                            }

                            if detection.candidates.count > 1 {
                                Button {
                                    startProbeBalances(forceAutoSelect: true)
                                } label: {
                                    if isProbingBalances {
                                        HStack(spacing: 5) {
                                            ProgressView().controlSize(.mini)
                                            Text("识别中…")
                                        }
                                    } else {
                                        Label("联网查余额识别", systemImage: "magnifyingglass")
                                    }
                                }
                                .controlSize(.small)
                                .disabled(isProbingBalances)
                                .help("仅向节点发送推导出的公开地址，不上传私钥或助记词")
                            }

                            Spacer()
                        }

                        if let pasteNotice {
                            BannerCard(style: .warning, message: pasteNotice, selectable: false)
                        }

                        detectionBanner
                    }
                    .padding(.vertical, 2)

                    if detection.isMnemonic {
                        TextField("助记词口令（可选）", text: $wallet.mnemonicPassphrase)
                            .onChange(of: wallet.mnemonicPassphrase) { _ in
                                scheduleDetect(immediate: false)
                            }
                    }
                    if detection.supportsDerivationPath {
                        TextField(
                            "派生路径（可选）",
                            text: $customDerivationPath,
                            prompt: Text(detection.isMnemonic ? "留空按钱包类型自动选择默认路径" : "留空使用 xprv 本身，或填如 0/0")
                        )
                        .font(.system(size: 12, design: .monospaced))
                        .onChange(of: customDerivationPath) { _ in
                            scheduleDetect(immediate: false)
                        }
                    }
                } header: {
                    Text("导入钱包（无需先选链，仅保存在本地）")
                }

                if !detection.candidates.isEmpty {
                    Section("钱包类型与链（已自动推断）") {
                        VStack(spacing: 6) {
                            ForEach(detection.candidates) { candidate in
                                CandidateOptionRow(
                                    candidate: candidate,
                                    isSelected: selectedCandidateID == candidate.id
                                ) {
                                    userManuallyPickedCandidate = true
                                    selectedCandidateID = candidate.id
                                    applyCandidate(candidate, preserveExistingToken: false)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }

                if wallet.chain == .erc20 || wallet.chain == .trc20 {
                    Section("代币信息") {
                        Picker("预设", selection: $tokenPreset) {
                            if wallet.chain == .trc20 {
                                Text("USDT (TRC20)").tag("usdt")
                            } else {
                                Text("USDT (ERC20)").tag("usdt")
                                Text("USDC (ERC20)").tag("usdc")
                            }
                            Text("自定义").tag("custom")
                        }
                        .onChange(of: tokenPreset) { preset in
                            applyTokenPreset(preset)
                        }
                        TextField("符号", text: tokenSymbolBinding)
                        TextField("合约地址", text: tokenContractBinding,
                                  prompt: Text(wallet.chain == .trc20 ? "TR7… 或 41… hex" : "0x…"))
                            .font(.system(size: 12, design: .monospaced))
                        TextField("小数位", value: tokenDecimalsBinding, formatter: integerFormatter)
                        TextField("价格 ID（CoinGecko，可选）", text: tokenPriceIdBinding)
                    }
                }

                Section("监测与归集") {
                    LabeledContent("阈值（币本位）") {
                        TextField("", value: $wallet.threshold, formatter: decimalFormatter, prompt: Text("0 = 不触发"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 160)
                    }
                    TextField("归集目标地址", text: $wallet.targetAddress,
                              prompt: Text(targetPrompt(for: wallet.chain)))
                        .font(.system(size: 12, design: .monospaced))
                    Toggle("自动生成新钱包作为归集目标", isOn: $wallet.autoGenerateTarget)
                    if wallet.autoGenerateTarget {
                        Text(wallet.targetAddress.trimmingCharacters(in: .whitespaces).isEmpty
                             ? "触发阈值时自动新建\(Format.chainName(wallet.chain))冷钱包并转入；助记词/私钥自动保存到配置文件并加入监测列表。"
                             : "已填写目标地址：将优先使用目标地址（不会自动生成）。清空目标地址可启用自动生成。")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    Picker("归集模式", selection: $wallet.sweepMode) {
                        Text("全部归集").tag(SweepMode.all)
                        Text("保留阈值，归集超出部分").tag(SweepMode.excess)
                    }
                    Toggle("启用本钱包自动归集", isOn: $wallet.sweepEnabled)
                    Toggle("启用监测", isOn: $wallet.enabled)
                    TextField("价格 ID 覆盖（可选）", text: $wallet.priceId, prompt: Text("如 bitcoin / ethereum / tether"))
                }

                if detection.inputMode != .addressOnly && (detection.isRecognized || wallet.generated) {
                    Section("凭证备份") {
                        if wallet.generated {
                            Text("此钱包由系统自动生成（\(wallet.generatedAt)），助记词/私钥已保存。")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                        }
                        HStack {
                            Button {
                                syncWalletFromSelection()
                                model.exportWalletBackup(wallet)
                            } label: {
                                Label("导出备份文件…", systemImage: "square.and.arrow.up")
                            }
                            Spacer()
                        }
                        BannerCard(
                            style: .warning,
                            message: "助记词/私钥以明文保存在本机配置文件（权限 0600），请另行离线备份，切勿泄露。",
                            selectable: false
                        )
                    }
                }
            }
            .formStyle(.grouped)

            SheetFooter {
                if let error = validationError {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(.red)
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundColor(.red)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Button("取消") {
                    detectTask?.cancel()
                    probeTask?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(isNewWallet ? "添加" : "保存") {
                    saveWallet()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 520)
        .frame(minHeight: 520, maxHeight: 700)
        .onDisappear {
            detectTask?.cancel()
            probeTask?.cancel()
        }
    }

    // MARK: - Auto-detection UI

    private var detectionBanner: some View {
        let style: BannerStyle
        switch detection.sourceKind {
        case .empty:
            style = .info
        case .unknown:
            style = .error
        default:
            style = .success
        }
        return BannerCard(
            style: style,
            title: detection.badgeText,
            message: detection.hintText ?? (detection.sourceKind == .empty ? "支持粘贴 WIF、64 位 hex 私钥、BIP39 助记词、xprv 或公开地址" : ""),
            selectable: false
        )
    }

    // MARK: - Paste & detection actions

    private func pasteFromClipboard() {
        guard let str = NSPasteboard.general.string(forType: .string), !str.isEmpty else {
            pasteNotice = "剪贴板中没有文本内容"
            return
        }
        pasteNotice = nil
        rawInput = str.trimmingCharacters(in: .whitespacesAndNewlines)
        scheduleDetect(immediate: true)
    }

    private func scheduleDetect(immediate: Bool) {
        detectTask?.cancel()
        probeTask?.cancel()
        isProbingBalances = false
        detectToken += 1
        let myToken = detectToken
        let inputSnapshot = rawInput
        let passphraseSnapshot = wallet.mnemonicPassphrase
        let pathSnapshot = customDerivationPath
        let testnet = model.config.settings.testnet
        let previousKind = detection.sourceKind
        let previousSelection = selectedCandidateID
        let shouldAutoProbe = existing == nil || inputSnapshot.trimmingCharacters(in: .whitespacesAndNewlines) != Self.initialInput(for: existing!).trimmingCharacters(in: .whitespacesAndNewlines)

        detectTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            guard !Task.isCancelled else { return }
            let result = await Task.detached(priority: .userInitiated) {
                WalletAutoDetector.detect(
                    input: inputSnapshot,
                    passphrase: passphraseSnapshot,
                    customDerivationPath: pathSnapshot,
                    testnet: testnet
                )
            }.value
            guard !Task.isCancelled, myToken == detectToken else { return }
            detection = result
            validationError = nil

            guard !result.candidates.isEmpty else {
                selectedCandidateID = nil
                return
            }

            let kindChanged = previousKind != result.sourceKind
            if kindChanged || (shouldAutoProbe && result.normalizedInput != detection.normalizedInput) {
                userManuallyPickedCandidate = false
            }
            if !kindChanged, let prev = previousSelection,
               let keep = result.candidates.first(where: { $0.id == prev }) {
                selectedCandidateID = keep.id
                applyCandidate(keep, preserveExistingToken: true)
            } else {
                let chosen = result.candidates.first!
                selectedCandidateID = chosen.id
                applyCandidate(chosen, preserveExistingToken: existing != nil && !kindChanged)
            }

            if shouldAutoProbe && result.candidates.count > 1 && !userManuallyPickedCandidate {
                startProbeBalances(forceAutoSelect: false)
            }
        }
    }

    private func startProbeBalances(forceAutoSelect: Bool) {
        guard !detection.candidates.isEmpty else { return }
        if forceAutoSelect {
            userManuallyPickedCandidate = false
        }
        probeTask?.cancel()
        let startToken = detectToken
        let snapshotCandidates = detection.candidates
        let providers = model.config.providers
        let currentSourceKind = detection.sourceKind
        let currentInputMode = detection.inputMode
        let currentNormalized = detection.normalizedInput
        let currentBadge = detection.badgeText

        isProbingBalances = true
        detection = WalletDetectionResult(
            sourceKind: currentSourceKind,
            inputMode: currentInputMode,
            normalizedInput: currentNormalized,
            candidates: snapshotCandidates,
            badgeText: currentBadge,
            hintText: "正在联网查询各链公开地址余额以自动识别钱包类型…"
        )

        probeTask = Task {
            let probed = await WalletAutoDetector.probeBalances(
                candidates: snapshotCandidates,
                providers: providers
            )
            guard !Task.isCancelled, startToken == detectToken else { return }
            isProbingBalances = false
            detection = WalletDetectionResult(
                sourceKind: currentSourceKind,
                inputMode: currentInputMode,
                normalizedInput: currentNormalized,
                candidates: probed.candidates,
                badgeText: currentBadge,
                hintText: probed.summaryHint
            )
            if (forceAutoSelect || !userManuallyPickedCandidate),
               let bestID = probed.bestCandidateID,
               let best = probed.candidates.first(where: { $0.id == bestID }) {
                selectedCandidateID = bestID
                applyCandidate(best, preserveExistingToken: false)
                if best.chain == .erc20, let tok = probed.tokenOverrideForERC20 {
                    wallet.token = tok
                    tokenPreset = tokenPresetFor(tok)
                } else if best.chain == .trc20, let tok = probed.tokenOverrideForTRC20 {
                    wallet.token = tok
                    tokenPreset = tokenPresetFor(tok)
                }
            }
        }
    }

    private func applyCandidate(_ candidate: WalletCandidate, preserveExistingToken: Bool) {
        wallet.chain = candidate.chain
        wallet.btcAddressType = (candidate.chain == .btc) ? (candidate.btcAddressType?.rawValue ?? "") : ""
        switch candidate.chain {
        case .erc20:
            if !preserveExistingToken || wallet.token == nil || TRONAddress.parse(wallet.token?.contract ?? "") != nil {
                wallet.token = candidate.token ?? TokenConfig.usdt
                tokenPreset = tokenPresetFor(wallet.token)
            }
        case .trc20:
            if !preserveExistingToken || wallet.token == nil || ETHAddress.parse(wallet.token?.contract ?? "") != nil {
                wallet.token = candidate.token ?? TokenConfig.tronUsdt
                tokenPreset = tokenPresetFor(wallet.token)
            }
        case .btc, .eth, .tron:
            wallet.token = nil
            tokenPreset = "custom"
        }
        syncWalletFromSelection()
    }

    private func syncWalletFromSelection() {
        let mode = detection.inputMode
        let input = detection.normalizedInput
        wallet.mnemonic = ""
        wallet.xprv = ""
        wallet.privateKey = ""
        wallet.addressOverride = ""
        switch mode {
        case .mnemonic:
            wallet.mnemonic = input
            if !customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                wallet.derivationPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
            } else if let cand = detection.candidates.first(where: { $0.id == selectedCandidateID }) {
                wallet.derivationPath = cand.derivationPath
            }
        case .xprv:
            wallet.xprv = input
            wallet.derivationPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        case .privateKey:
            wallet.privateKey = input
            wallet.derivationPath = ""
        case .addressOnly:
            wallet.addressOverride = input
            wallet.derivationPath = ""
        case .none:
            break
        }
    }

    private func saveWallet() {
        let latest = WalletAutoDetector.detect(
            input: rawInput,
            passphrase: wallet.mnemonicPassphrase,
            customDerivationPath: customDerivationPath,
            testnet: model.config.settings.testnet
        )
        detection = latest
        guard latest.isRecognized else {
            validationError = latest.badgeText
            return
        }
        if let selID = selectedCandidateID,
           let cand = latest.candidates.first(where: { $0.id == selID }) {
            applyCandidate(cand, preserveExistingToken: true)
        } else if let first = latest.candidates.first {
            selectedCandidateID = first.id
            applyCandidate(first, preserveExistingToken: true)
        }
        if let error = WalletResolver.validate(wallet, testnet: model.config.settings.testnet) {
            validationError = error
            return
        }
        detectTask?.cancel()
        model.saveWallet(wallet)
        dismiss()
    }

    private func tokenPresetFor(_ token: TokenConfig?) -> String {
        guard let c = token?.contract.lowercased() else { return "custom" }
        if c == TokenConfig.usdt.contract.lowercased() || c == TokenConfig.tronUsdt.contract.lowercased() { return "usdt" }
        if c == TokenConfig.usdc.contract.lowercased() { return "usdc" }
        return "custom"
    }

    // MARK: token bindings

    private var tokenSymbolBinding: Binding<String> {
        Binding(get: { wallet.token?.symbol ?? "" },
                set: { newValue in
                    var token = wallet.token ?? TokenConfig()
                    token.symbol = newValue
                    wallet.token = token
                })
    }

    private var tokenContractBinding: Binding<String> {
        Binding(get: { wallet.token?.contract ?? "" },
                set: { newValue in
                    var token = wallet.token ?? TokenConfig()
                    token.contract = newValue
                    wallet.token = token
                })
    }

    private var tokenDecimalsBinding: Binding<Int> {
        Binding(get: { wallet.token?.decimals ?? 6 },
                set: { newValue in
                    var token = wallet.token ?? TokenConfig()
                    token.decimals = newValue
                    wallet.token = token
                })
    }

    private var tokenPriceIdBinding: Binding<String> {
        Binding(get: { wallet.token?.priceId ?? "" },
                set: { newValue in
                    var token = wallet.token ?? TokenConfig()
                    token.priceId = newValue
                    wallet.token = token
                })
    }

    private func targetPrompt(for chain: Chain) -> String {
        switch chain {
        case .btc:
            let sample = model.config.settings.testnet ? "tb1… / m… / n… / 2…" : "bc1… / 1… / 3…"
            return "\(sample)（留空并开启自动生成亦可）"
        case .eth, .erc20: return "0x…（留空并开启自动生成亦可）"
        case .tron, .trc20: return "T…（留空并开启自动生成亦可）"
        }
    }

    private func applyTokenPreset(_ preset: String) {
        switch preset {
        case "usdt":
            wallet.token = wallet.chain == .trc20 ? TokenConfig.tronUsdt : TokenConfig.usdt
        case "usdc":
            wallet.token = TokenConfig.usdc
        default:
            var token = wallet.token ?? TokenConfig()
            token.symbol = token.symbol.isEmpty ? "TOKEN" : token.symbol
            wallet.token = token
        }
    }

    private let integerFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .none
        f.minimum = 0
        f.maximum = 18
        return f
    }()

    private let decimalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 18
        f.usesGroupingSeparator = false
        return f
    }()
}

private struct CandidateOptionRow: View {
    let candidate: WalletCandidate
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: 10) {
                ChainBadge(
                    chain: candidate.chain,
                    symbol: candidate.token?.symbol,
                    size: 28
                )

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(candidate.title)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundColor(.primary)
                        Spacer(minLength: 4)
                        if let bal = candidate.detectedBalance {
                            PillTag(
                                text: bal,
                                color: candidate.hasBalance ? .green : .secondary
                            )
                        }
                    }
                    Text(candidate.subtitle)
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                    Text(candidate.address)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary.opacity(0.9))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 15))
                    .foregroundColor(isSelected ? .accentColor : .secondary.opacity(0.5))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.10)
                            : (isHovered ? Color.primary.opacity(0.05) : Color.primary.opacity(0.025))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 1.0 : 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var settings: Settings
    @State private var providers: ProviderConfig
    @State private var totalTriggerText: String
    @State private var chainIdInput: String
    @State private var validationError: String?

    init(model: AppModel) {
        self.model = model
        _settings = State(initialValue: model.config.settings)
        _providers = State(initialValue: model.config.providers)
        _totalTriggerText = State(initialValue: model.config.settings.totalValueTriggerCNY.map { String($0) } ?? "")
        _chainIdInput = State(initialValue: model.config.providers.ethChainId.map(String.init) ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "gearshape.fill",
                tint: .gray,
                title: "设置",
                subtitle: "监测频率、归集参数与区块链节点接口"
            )

            Form {
                Section("监测与提醒") {
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("检查频率") {
                            HStack(spacing: 6) {
                                TextField("", value: $settings.checkIntervalSeconds, formatter: intervalFormatter, prompt: Text("\(Settings.minCheckInterval)–\(Settings.maxCheckInterval)"))
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                    .frame(width: 96)
                                Text("秒")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Text("最低 \(Settings.minCheckInterval) 秒（默认 \(Settings.defaultCheckInterval) 秒）；请求公共节点时会自动限速并重试，避免触发 429。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    LabeledContent("最小连续触发次数") {
                        HStack(spacing: 6) {
                            Text("\(settings.minConsecutiveTriggers) 次")
                                .monospacedDigit()
                                .foregroundColor(.primary)
                            Stepper("", value: $settings.minConsecutiveTriggers, in: 1...10)
                                .labelsHidden()
                        }
                    }
                    LabeledContent("组合总值提醒线") {
                        HStack(spacing: 6) {
                            Text("¥")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                            TextField("", text: $totalTriggerText, prompt: Text("可选"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 112)
                        }
                    }
                    Toggle("桌面通知", isOn: $settings.notifyEnabled)
                    Toggle("菜单栏显示总价值", isOn: $settings.showValueInMenuBar)
                    Toggle("登录时启动", isOn: $settings.launchAtLogin)
                    Toggle("余额变动声音提醒", isOn: $settings.soundAlertEnabled)
                    LabeledContent("提醒声音") {
                        HStack(spacing: 8) {
                            Picker("", selection: $settings.soundAlertName) {
                                ForEach(soundOptions, id: \.self) { name in
                                    Text(name).tag(name)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 130)
                            .onChange(of: settings.soundAlertName) { newValue in
                                previewSound(newValue)
                            }
                            Button("试听") {
                                previewSound(settings.soundAlertName)
                            }
                            .controlSize(.small)
                            .help("播放当前选择的声音")
                        }
                    }
                }

                Section("归集与网络") {
                    Toggle("dry-run（只记录，不真正广播交易）", isOn: $settings.sweepDryRun)
                    LabeledContent("BTC 手续费安全系数") {
                        HStack(spacing: 6) {
                            TextField("", value: $settings.feeSafetyFactor, formatter: factorFormatter, prompt: Text("1.15"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 96)
                            Text("倍")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    LabeledContent("BTC 备用费率") {
                        HStack(spacing: 6) {
                            Text("\(settings.feeRateSatPerVByte) sat/vB")
                                .monospacedDigit()
                                .foregroundColor(.primary)
                            Stepper("", value: $settings.feeRateSatPerVByte, in: 1...200)
                                .labelsHidden()
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("TRON 手续费上限") {
                            HStack(spacing: 6) {
                                TextField("", value: $settings.tronFeeLimitSun, formatter: sunFormatter, prompt: Text("0 = 仅靠能量"))
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                    .frame(width: 132)
                                Text("sun")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Text("1 TRX = 1,000,000 sun；默认 30,000,000（30 TRX），仅用于 TRC20 合约调用。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("使用测试网地址", isOn: $settings.testnet)
                }

                Section("数据接口（留空使用公共接口）") {
                    TextField("BTC API", text: $providers.btcApiBase, prompt: Text("https://mempool.space/api"))
                    TextField("ETH RPC", text: $providers.ethRpc, prompt: Text("https://ethereum-rpc.publicnode.com"))
                    LabeledContent("ETH Chain ID 覆盖") {
                        TextField("", text: $chainIdInput, prompt: Text("留空自动检测"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 132)
                    }
                    TextField("浏览器 API Key", text: $providers.explorerApiKey, prompt: Text("可选，如 Etherscan"))
                    TextField("TRON API", text: $providers.tronApiBase, prompt: Text("https://api.trongrid.io"))
                    TextField("TRON API Key", text: $providers.tronApiKey, prompt: Text("可选，TRON-PRO-API-KEY"))
                    TextField("价格 API", text: $providers.priceApiBase, prompt: Text("https://api.coingecko.com/api/v3"))
                    TextField("价格 API Key", text: $providers.priceApiKey, prompt: Text("可选，CoinGecko demo/pro"))
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("价格缓存") {
                            HStack(spacing: 6) {
                                Text("\(providers.priceCacheSeconds) 秒")
                                    .monospacedDigit()
                                    .foregroundColor(.primary)
                                Stepper("", value: $providers.priceCacheSeconds, in: ProviderConfig.minPriceCacheSeconds...ProviderConfig.maxPriceCacheSeconds, step: 30)
                                    .labelsHidden()
                            }
                        }
                        Text("最低 \(ProviderConfig.minPriceCacheSeconds) 秒（默认 \(ProviderConfig.defaultPriceCacheSeconds) 秒），防止 CoinGecko 报价接口限流。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("配置文件与存储") {
                    HStack(spacing: 8) {
                        Button {
                            model.openConfigFile()
                        } label: {
                            Label("打开配置文件", systemImage: "doc.text")
                        }
                        Button {
                            model.revealConfigInFinder()
                        } label: {
                            Label("在访达中显示", systemImage: "folder")
                        }
                        Spacer()
                        Button {
                            model.reloadConfigFromDisk()
                            dismiss()
                        } label: {
                            Label("从磁盘重载", systemImage: "arrow.clockwise")
                        }
                    }
                    .controlSize(.small)

                    BannerCard(
                        style: .warning,
                        message: "私钥/助记词以明文保存在本地配置文件（~/Library/Application Support/CryptoSweep/config.json，权限 0600），请妥善保管设备与备份。",
                        selectable: false
                    )
                }
            }
            .formStyle(.grouped)

            SheetFooter {
                if let error = validationError {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(.red)
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundColor(.red)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    if save() {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 520)
        .frame(minHeight: 540, maxHeight: 720)
    }

    private func save() -> Bool {
        let triggerTrim = totalTriggerText.trimmingCharacters(in: .whitespaces)
        var parsedTrigger: Double?
        if !triggerTrim.isEmpty {
            guard let v = Double(triggerTrim), v.isFinite, v >= 0 else {
                validationError = "组合总值提醒线必须是大于等于 0 的数字"
                return false
            }
            parsedTrigger = v > 0 ? v : nil
        }

        let chainTrim = chainIdInput.trimmingCharacters(in: .whitespaces)
        var parsedChainId: Int?
        if !chainTrim.isEmpty {
            guard let id = Int(chainTrim), id > 0 else {
                validationError = "ETH Chain ID 必须是正整数"
                return false
            }
            parsedChainId = id
        }

        guard settings.checkIntervalSeconds >= Settings.minCheckInterval else {
            validationError = "检查频率最低 \(Settings.minCheckInterval) 秒，避免触发公共 API 限流"
            return false
        }

        var newSettings = settings
        newSettings.checkIntervalSeconds = min(max(newSettings.checkIntervalSeconds, Settings.minCheckInterval), Settings.maxCheckInterval)
        newSettings.totalValueTriggerCNY = parsedTrigger
        var newProviders = providers
        newProviders.ethChainId = parsedChainId
        newProviders.priceCacheSeconds = min(max(newProviders.priceCacheSeconds, ProviderConfig.minPriceCacheSeconds), ProviderConfig.maxPriceCacheSeconds)
        validationError = nil
        model.updateSettingsAndProviders(newSettings, providers: newProviders)
        return true
    }

    private let intervalFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .none
        f.minimum = Settings.minCheckInterval as NSNumber
        f.maximum = Settings.maxCheckInterval as NSNumber
        return f
    }()

    private let factorFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 2
        f.usesGroupingSeparator = false
        return f
    }()

    private let sunFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .none
        f.minimum = 0
        return f
    }()

    /// Real macOS system sounds (from /System/Library/Sounds).
    private let soundOptions = [
        "Ping", "Glass", "Tink", "Pop", "Frog", "Morse", "Purr", "Sosumi",
        "Hero", "Basso", "Funk", "Bottle", "Submarine", "Blow",
    ]

    private func previewSound(_ name: String) {
        NSSound(named: NSSound.Name(name))?.play()
    }
}

// MARK: - Events

struct EventsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var selectedFilter = "all"

    private let filters: [(id: String, label: String, color: Color)] = [
        ("all", "全部", .accentColor),
        ("error", "错误", .red),
        ("warn", "警告", .orange),
        ("sweep", "归集", .blue),
        ("info", "信息", .secondary),
    ]

    private var filteredEvents: [EventLog.Event] {
        guard selectedFilter != "all" else { return model.events }
        return model.events.filter { entry in
            switch selectedFilter {
            case "info":
                return entry.level != "error" && entry.level != "warn" && entry.level != "sweep"
            default:
                return entry.level == selectedFilter
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "list.bullet.rectangle.portrait.fill",
                tint: .accentColor,
                title: "最近事件",
                subtitle: "共 \(model.events.count) 条日志记录"
            )

            if !model.events.isEmpty {
                HStack(spacing: 6) {
                    ForEach(filters, id: \.id) { filter in
                        let isSelected = selectedFilter == filter.id
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                selectedFilter = filter.id
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(filter.label)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                                Text("\(count(for: filter.id))")
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .opacity(isSelected ? 0.9 : 0.65)
                            }
                            .foregroundColor(isSelected ? .white : .primary.opacity(0.8))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(isSelected ? filter.color : Color.primary.opacity(0.06))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                Divider()
            }

            if filteredEvents.isEmpty {
                VStack(spacing: 8) {
                    IconWell(
                        systemName: model.events.isEmpty ? "tray" : "line.3.horizontal.decrease.circle",
                        color: .secondary,
                        size: 40,
                        iconScale: 0.48
                    )
                    Text(model.events.isEmpty ? "暂无事件记录" : "当前筛选下无匹配事件")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.vertical, 36)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(filteredEvents.enumerated()), id: \.element.id) { idx, event in
                            HStack(alignment: .top, spacing: 10) {
                                Text(Format.dateTime(event.time))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .frame(width: 96, alignment: .leading)
                                    .padding(.top, 1)

                                PillTag(text: levelLabel(event.level), color: levelColor(event.level))
                                    .frame(width: 44, alignment: .center)

                                Text(event.message)
                                    .font(.system(size: 12))
                                    .foregroundColor(.primary)
                                    .textSelection(.enabled)
                                    .fixedSize(horizontal: false, vertical: true)

                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 20)
                            .padding(.vertical, 8)
                            .background(idx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.025))

                            if idx < filteredEvents.count - 1 {
                                Divider().padding(.leading, 20)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }

            SheetFooter {
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 560)
        .frame(minHeight: 360, maxHeight: 580)
    }

    private func count(for filterID: String) -> Int {
        switch filterID {
        case "all": return model.events.count
        case "info":
            return model.events.filter { $0.level != "error" && $0.level != "warn" && $0.level != "sweep" }.count
        default:
            return model.events.filter { $0.level == filterID }.count
        }
    }

    private func levelLabel(_ level: String) -> String {
        switch level {
        case "error": return "错误"
        case "warn": return "警告"
        case "sweep": return "归集"
        default: return "信息"
        }
    }

    private func levelColor(_ level: String) -> Color {
        switch level {
        case "error": return .red
        case "warn": return .orange
        case "sweep": return .blue
        default: return .secondary
        }
    }
}

// MARK: - Direct address balance lookup

struct AddressLookupView: View {
    @ObservedObject var model: AppModel
    let onAddToMonitor: (WalletConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var addressInput = ""
    @State private var isLoading = false
    @State private var result: AddressLookupResult?
    @State private var errorMessage: String?
    @State private var showUnpriced = false
    @State private var lookupTask: Task<Void, Never>?
    @State private var lookupToken = 0

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "magnifyingglass.circle.fill",
                tint: .accentColor,
                title: "查询地址余额",
                subtitle: "查看 BTC / ETH / TRON 公开地址的全部持仓与人民币估值"
            ) {
                HStack(spacing: 4) {
                    PillTag(text: "BTC", color: ChainStyle.forChain(.btc).color)
                    PillTag(text: "ETH", color: ChainStyle.forChain(.eth).color)
                    PillTag(text: "TRON", color: ChainStyle.forChain(.tron).color)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                // Search bar
                HStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                        TextField("输入任意 BTC / ETH / TRON 地址…", text: $addressInput)
                            .font(.system(size: 12.5, design: .monospaced))
                            .textFieldStyle(.plain)
                            .onSubmit { startLookup() }
                        if !addressInput.isEmpty {
                            Button {
                                addressInput = ""
                                errorMessage = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help("清空输入")
                        }
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75)
                    )

                    Button {
                        pasteAndLookup()
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                    }
                    .controlSize(.regular)

                    Button {
                        startLookup()
                    } label: {
                        if isLoading {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text("查询中")
                            }
                        } else {
                            Text("查询")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isLoading || addressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !model.recentLookupAddresses.isEmpty && result == nil && !isLoading {
                    HStack(spacing: 6) {
                        Text("最近")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(model.recentLookupAddresses, id: \.self) { addr in
                                    Button {
                                        addressInput = addr
                                        startLookup()
                                    } label: {
                                        Text(Format.shortAddress(addr))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundColor(.primary.opacity(0.85))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 3)
                                            .background(
                                                Capsule()
                                                    .fill(Color.primary.opacity(0.06))
                                            )
                                            .overlay(
                                                Capsule()
                                                    .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.5)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                if let errorMessage {
                    BannerCard(style: .error, message: errorMessage)
                }

                if isLoading {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.regular)
                        Text("正在查询链上余额与人民币报价…")
                            .font(.system(size: 12))
                            .foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 32)
                } else if let res = result {
                    resultView(res)
                } else if errorMessage == nil {
                    VStack(spacing: 10) {
                        IconWell(systemName: "magnifyingglass", color: .accentColor, size: 44, iconScale: 0.45)
                        VStack(spacing: 4) {
                            Text("输入或粘贴公开地址查看全部持仓")
                                .font(.system(size: 13.5, weight: .semibold))
                            Text("支持自动识别 BTC / ETH / TRON 链，并汇总已知代币的人民币总价值")
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        Text("仅向区块链节点发送公开地址，不保存也不上传私钥。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 28)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            SheetFooter {
                if let res = result {
                    Button {
                        lookupTask?.cancel()
                        onAddToMonitor(res.suggestedMonitorWallet)
                    } label: {
                        Label("加入监测", systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                Button("关闭") {
                    lookupTask?.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 520)
        .frame(minHeight: 400, maxHeight: 650)
        .onDisappear {
            lookupTask?.cancel()
        }
    }

    @ViewBuilder
    private func resultView(_ res: AddressLookupResult) -> some View {
        let baseStyle = ChainStyle.forChain(res.baseChain)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                // Hero summary card
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        ChainBadge(chain: res.baseChain, size: 34)

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                PillTag(text: res.chainLabel, color: baseStyle.color)
                                if let activated = res.isActivated, !activated {
                                    PillTag(text: "未激活", color: .orange)
                                }
                                Spacer()
                                Text(Format.dateTime(res.queriedAt))
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                            }
                            HStack(spacing: 4) {
                                Text(res.address)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                CopyIconButton(textToCopy: res.address, help: "复制完整地址")
                            }
                        }
                    }

                    Divider()

                    HStack(alignment: .firstTextBaseline) {
                        Text("总市值（已知币种）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(res.isTestnet ? "测试网（无真实市值）" : Format.cny(res.totalCNY))
                            .font(.system(size: res.isTestnet ? 14 : 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(res.isTestnet ? .secondary : .primary)
                    }
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.78))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                if let warning = res.priceWarning {
                    BannerCard(style: .warning, message: warning)
                }
                if let note = res.note {
                    BannerCard(style: .info, message: note)
                }

                // Holdings table card
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("持仓明细")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.secondary)
                        PillTag(text: "\(res.holdings.count)", color: .secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 10)
                    .padding(.bottom, 6)

                    Divider()

                    ForEach(Array(res.holdings.enumerated()), id: \.element.id) { idx, h in
                        HStack(alignment: .center, spacing: 10) {
                            ChainBadge(symbol: h.symbol, chain: res.baseChain, size: 26)

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(h.symbol)
                                        .font(.system(size: 12.5, weight: .semibold))
                                    PillTag(
                                        text: h.id == "native" ? "原生" : (res.baseChain == .tron ? "TRC20" : "ERC20"),
                                        color: h.id == "native" ? baseStyle.color : .secondary
                                    )
                                }
                                if let unitPrice = h.priceCNY {
                                    Text(String(format: "单价 ¥%.4g", unitPrice))
                                        .font(.system(size: 10.5, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                }
                            }

                            Spacer()

                            VStack(alignment: .trailing, spacing: 2) {
                                Text(h.balanceText)
                                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                if let v = h.valueCNY {
                                    Text("≈ " + Format.cny(v))
                                        .font(.system(size: 11, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                } else if !res.isTestnet {
                                    Text("暂无报价")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary.opacity(0.75))
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if idx < res.holdings.count - 1 {
                            Divider().padding(.leading, 48)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                // Unpriced / unknown tokens card
                if !res.unpricedItems.isEmpty {
                    DisclosureGroup(isExpanded: $showUnpriced) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("谨防空投或仿盘假币，以下资产未纳入人民币总值。")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .padding(.top, 4)

                            ForEach(res.unpricedItems) { item in
                                HStack(spacing: 6) {
                                    if let sym = item.symbol {
                                        PillTag(text: sym, color: .secondary)
                                    }
                                    Text(item.contract)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .textSelection(.enabled)
                                    Spacer()
                                    Text(item.amountText)
                                        .font(.system(size: 10.5, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                        .padding(.top, 2)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "questionmark.diamond.fill")
                                .font(.system(size: 12))
                                .foregroundColor(.orange)
                            Text("未识别 / 未定价代币（\(res.unpricedItems.count) 项，不计入总市值）")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.orange.opacity(0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.2), lineWidth: 0.75)
                    )
                }
            }
            .padding(.bottom, 4)
        }
    }

    private func pasteAndLookup() {
        guard let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !str.isEmpty else {
            errorMessage = "剪贴板中没有文本内容"
            return
        }
        addressInput = str
        startLookup()
    }

    private func startLookup() {
        let trimmed = addressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "请输入钱包地址"
            result = nil
            return
        }
        lookupTask?.cancel()
        lookupToken += 1
        let myToken = lookupToken
        errorMessage = nil
        result = nil
        showUnpriced = false
        isLoading = true

        let providers = model.config.providers
        let priceService = model.engine.priceService
        lookupTask = Task {
            do {
                let res = try await AddressLookupService.lookup(
                    rawAddress: trimmed,
                    providers: providers,
                    priceService: priceService
                )
                guard !Task.isCancelled, myToken == lookupToken else { return }
                isLoading = false
                result = res
                model.recordRecentLookup(res.address)
            } catch {
                guard !Task.isCancelled, myToken == lookupToken else { return }
                isLoading = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
