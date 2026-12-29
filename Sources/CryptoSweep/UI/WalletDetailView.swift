import SwiftUI
import AppKit

// MARK: - Wallet detail sheet

struct WalletDetailView: View {
    @ObservedObject var model: AppModel
    let walletID: String
    let onEdit: (WalletConfig) -> Void
    let onTransfer: (String?, AddressLookupResult?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var isRequerying = false
    @State private var liveSnapshot: AddressLookupResult?
    @State private var queryError: String?
    @State private var queryTask: Task<Void, Never>?
    @State private var resourceTask: Task<Void, Never>?
    @State private var tronResource: TronApi.AccountResource?

    private var runtime: WalletRuntime? {
        model.runtimes.first(where: { $0.id == walletID })
    }

    private var fiat: FiatCurrency { model.fiatCurrency }
    private var displayFiat: FiatCurrency { liveSnapshot?.fiat ?? fiat }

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
                detailPanel(rt: rt, holdings: holdings)
            } else {
                SheetHeader(icon: "wallet.pass", tint: .secondary, title: "钱包详情")
                Text("未找到该钱包（可能已被删除）")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                SheetFooter {
                    Spacer()
                    Button("关闭") { dismiss() }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(width: 600)
        .frame(minHeight: 500, maxHeight: 730)
        .onAppear {
            loadTronResourceIfNeeded()
        }
        .onChange(of: model.fiatCurrency) { newFiat in
            if let snap = liveSnapshot, snap.fiat != newFiat {
                liveSnapshot = nil
            }
        }
        .onDisappear {
            queryTask?.cancel()
            resourceTask?.cancel()
        }
    }

    @ViewBuilder
    private func detailPanel(rt: WalletRuntime, holdings: [DisplayHolding]) -> some View {
        let baseChain = rt.baseChain
        let baseStyle = ChainStyle.forChain(baseChain)
        let unpriced: [UnpricedTokenItem] = {
            let items = liveSnapshot?.unpricedItems ?? rt.unpricedTokens
            guard !rt.primaryContractKey.isEmpty else { return items }
            return items.filter {
                TokenCatalog.canonicalContract($0.contract, baseChain: baseChain) != rt.primaryContractKey
            }
        }()
        let totalFiat = holdings.reduce(0.0) { $0 + ($1.valueCNY ?? 0) }
        let activeEvmChainId = liveSnapshot?.chainId ?? model.effectiveEvmChainId
        let isTestnet: Bool = {
            if let snap = liveSnapshot,
               snap.baseChain == baseChain,
               !rt.resolved.address.isEmpty,
               TokenCatalog.canonicalAddressKey(snap.address, baseChain: baseChain) == TokenCatalog.canonicalAddressKey(rt.resolved.address, baseChain: baseChain) {
                return snap.isTestnet
            }
            if baseChain == .eth {
                if let cid = activeEvmChainId {
                    let meta = EVMNetworkPreset.metadata(for: cid)
                    return meta.isTestnet || (model.config.settings.testnet && cid != 1 && EVMNetworkPreset.byChainId(cid) == nil)
                }
                return model.config.settings.testnet
            }
            return model.config.settings.testnet
        }()
        let updatedAt = liveSnapshot?.queriedAt ?? rt.lastChecked
        let transferableHoldings = holdings.filter { $0.eligibility.isAvailable }
        let footerDisableReason = transferableHoldings.isEmpty
            ? (holdings.first?.eligibility.reason ?? "当前没有可转出的资产")
            : nil

        SheetHeader(
            icon: "wallet.pass.fill",
            tint: ChainStyle.tokenColor(symbol: rt.displaySymbol, fallback: baseStyle.color),
            title: rt.displayName,
            subtitle: Format.chainName(rt.config.chain)
        ) {
            Button {
                requeryAddress(rt: rt)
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
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))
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
                            symbol: rt.displaySymbol,
                            size: 36,
                            statusColor: statusColor(for: rt)
                        )
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                PillTag(text: baseStyle.shortLabel, color: baseStyle.color)
                                if rt.config.isVault {
                                    PillTag(text: rt.config.verifiedLocally ? "已验证冷钱包" : "收款冷钱包", color: rt.config.verifiedLocally ? .green : .indigo)
                                }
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
                        HStack(spacing: 2) {
                            Text("完整地址")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            if !rt.resolved.address.isEmpty {
                                CopyIconButton(textToCopy: rt.resolved.address, help: "复制完整地址")
                                ExplorerLinkButton(
                                    url: ExplorerURL.address(
                                        rt.resolved.address,
                                        baseChain: baseChain,
                                        testnet: isTestnet,
                                        evmChainId: activeEvmChainId
                                    ),
                                    help: "在区块浏览器中查看该地址"
                                )
                            }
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

                    // TRON Energy / Bandwidth resource telemetry
                    if baseChain == .tron, let res = tronResource {
                        let energyRatio = res.energyLimit > 0 ? Double(res.energyAvailable) / Double(res.energyLimit) : 0
                        let energyColor: Color = res.energyAvailable >= 65_000 ? .green : .orange
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 12) {
                                HStack(spacing: 5) {
                                    Image(systemName: "bolt.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(energyColor)
                                    Text("能量 \(res.energyAvailable) / \(res.energyLimit)")
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .monospacedDigit()
                                }
                                HStack(spacing: 5) {
                                    Image(systemName: "waveform.path")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.accentColor)
                                    Text("单笔可用带宽 \(res.singleTxBandwidthAvailable)")
                                        .font(.system(size: 11, design: .rounded))
                                        .monospacedDigit()
                                }
                                Spacer()
                                if res.energyAvailable >= 65_000 {
                                    PillTag(text: "能量充足", color: .green)
                                }
                            }
                            if res.energyLimit > 0 {
                                MetricBar(ratio: energyRatio, color: energyColor, height: 3.5)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.03))
                        )
                        .foregroundColor(.secondary)
                    }

                    Divider()

                    HStack(alignment: .firstTextBaseline) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("地址总估值（已识别币种 · \(displayFiat.rawValue)）")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.secondary)
                            Text(unpriced.isEmpty
                                 ? "共 \(holdings.count) 个已识别币种"
                                 : "共 \(holdings.count) 个已识别 · \(unpriced.count) 个未识别/未定价")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary.opacity(0.85))
                        }
                        Spacer()
                        Text(isTestnet ? "测试网（无真实市值）" : Format.fiat(totalFiat, currency: displayFiat))
                            .font(.system(size: isTestnet ? 14 : 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(isTestnet ? .secondary : .primary)
                    }
                }
                .padding(14)
                .surfaceCard(cornerRadius: 12, fillOpacity: 0.85)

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

                if !rt.config.isVault && (rt.config.threshold > 0 || !rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rt.config.sweepEnabled || rt.config.autoTransferPausedReason != nil) {
                    autoTransferSummaryCard(for: rt, isTestnet: isTestnet)
                }

                // All recognized holdings
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("全部已识别持仓")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                        PillTag(text: "\(holdings.count)", color: .secondary)
                        Spacer()
                        if !isTestnet && totalFiat > 0 {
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
                        holdingRow(item, baseChain: baseChain, totalFiat: totalFiat, isTestnet: isTestnet)
                        if idx < holdings.count - 1 {
                            Divider().padding(.leading, 50)
                        }
                    }
                }
                .surfaceCard(cornerRadius: 11, fillOpacity: 0.78)

                // Unpriced / unknown tokens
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

                        Text("谨防空投或仿盘假币，以下合约资产未纳入总市值计算。")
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
                                    Button("转出") {}
                                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                                        .disabled(true)
                                        .help("未识别合约或缺少小数位，暂不支持转出")
                                }
                                HStack(alignment: .top, spacing: 4) {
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
                                    ExplorerLinkButton(
                                        url: ExplorerURL.contract(item.contract, baseChain: baseChain, testnet: isTestnet, evmChainId: activeEvmChainId),
                                        help: "在区块浏览器中查看该合约"
                                    )
                                }
                                Text("不可转出：未识别合约或缺少小数位")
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
        .background(Color(nsColor: .windowBackgroundColor))

        SheetFooter {
            Button {
                queryTask?.cancel()
                onEdit(rt.config)
            } label: {
                Label("编辑钱包", systemImage: "pencil")
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .regular))

            if let reason = footerDisableReason {
                HStack(spacing: 5) {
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
                queryTask?.cancel()
                onTransfer(nil, liveSnapshot)
            } label: {
                Label("转出资产…", systemImage: "paperplane.fill")
            }
            .buttonStyle(AppButtonStyle(.primary, size: .regular))
            .disabled(transferableHoldings.isEmpty)
            .help(footerDisableReason ?? "进入 4 步转出向导：选择币种 → 选择或创建收款钱包 → 确认转入")

            Button("关闭") {
                queryTask?.cancel()
                dismiss()
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .regular))
            .keyboardShortcut(.cancelAction)
        }
    }

    private func holdingRow(_ item: DisplayHolding, baseChain: Chain, totalFiat: Double, isTestnet: Bool) -> some View {
        let baseStyle = ChainStyle.forChain(baseChain)
        let color = ChainStyle.tokenColor(symbol: item.symbol, fallback: baseStyle.color)
        let share: Double? = (!isTestnet && totalFiat > 0 && (item.valueCNY ?? 0) > 0)
            ? min(max((item.valueCNY ?? 0) / totalFiat, 0), 1)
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
                        if !isTestnet, let price = item.priceCNY {
                            Text("单价 " + Format.unitPrice(price, currency: displayFiat))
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
                    if !isTestnet, let val = item.valueCNY {
                        Text("≈ " + Format.fiat(val, currency: displayFiat))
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
                MetricBar(ratio: share, color: color, height: 3.5)
                    .padding(.leading, 38)
            }

            if !item.contract.isEmpty {
                HStack(alignment: .top, spacing: 4) {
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
                    ExplorerLinkButton(
                        url: ExplorerURL.contract(
                            item.contract,
                            baseChain: baseChain,
                            testnet: isTestnet,
                            evmChainId: liveSnapshot?.chainId ?? model.effectiveEvmChainId
                        ),
                        help: "在区块浏览器中查看该合约"
                    )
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
                        Text("支持转出到已保存钱包或新冷钱包")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                    Spacer(minLength: 8)
                    Button {
                        queryTask?.cancel()
                        onTransfer(item.asset.id, liveSnapshot)
                    } label: {
                        Label("转出", systemImage: "paperplane")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                    .help("将 \(item.symbol) 转出到收款钱包")
                case .unavailable(let reason):
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text("不可转出：\(reason)")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button {} label: {
                        Label("转出", systemImage: "paperplane")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                    .disabled(true)
                    .help(reason)
                }
            }
            .padding(.leading, 38)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private func autoTransferSummaryCard(for rt: WalletRuntime, isTestnet: Bool) -> some View {
        let target = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let readiness = model.autoTransferReadiness(for: rt)
        let isPaused = !(rt.config.autoTransferPausedReason?.isEmpty ?? true)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right.circle")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                Text("达阈值自动转账配置")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                PillTag(
                    text: isPaused ? "已熔断暂停" : (readiness.isReady ? "已就绪" : "待补全"),
                    color: isPaused ? .orange : (readiness.isReady ? .green : .orange)
                )
                Spacer()
                Text(rt.config.sweepMode == .all ? "全部转出" : "保留阈值，转出超出部分")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            if rt.config.threshold > 0 {
                HStack {
                    Text("触发阈值")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(String(format: "%.6g", rt.config.threshold)) \(rt.displaySymbol)")
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(rt.isAboveThreshold ? .orange : .primary)
                }
            }

            if rt.config.nativeGasReserve > 0 && (rt.config.chain == .eth || rt.config.chain == .tron) {
                HStack {
                    Text("原生币保底 Gas 留存")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(String(format: "%.6g", rt.config.nativeGasReserve)) \(rt.displaySymbol)")
                        .font(.system(size: 11, design: .rounded))
                        .monospacedDigit()
                }
            }

            if rt.config.includeExtraTokensOnAutoTransfer && (rt.config.chain == .eth || rt.config.chain == .tron) {
                Text("顺带转出同地址已识别代币（执行顺序：先代币，后原生币）")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            if !target.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text("收款目标")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        if let label = readiness.resolvedTargetLabel {
                            PillTag(text: label, color: .accentColor)
                        }
                        Spacer()
                        CopyIconButton(textToCopy: target, help: "复制完整收款地址")
                        ExplorerLinkButton(
                            url: ExplorerURL.address(
                                target,
                                baseChain: rt.baseChain,
                                testnet: isTestnet,
                                evmChainId: liveSnapshot?.chainId ?? model.effectiveEvmChainId
                            ),
                            help: "在区块浏览器中查看收款地址"
                        )
                    }
                    Text(target)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(.primary.opacity(0.9))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if let paused = rt.config.autoTransferPausedReason, !paused.isEmpty {
                Text("熔断暂停：\(paused)")
                    .font(.system(size: 10.5))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !readiness.issues.isEmpty {
                Text("未就绪：\(readiness.issues.joined(separator: "；"))")
                    .font(.system(size: 10.5))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let extraWarnings = readiness.warnings.filter { $0 != rt.config.autoTransferPausedReason }
            if !extraWarnings.isEmpty {
                Text("提示：\(extraWarnings.joined(separator: "；"))")
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
        let baseChain = rt.baseChain
        let tokenTypeLabel = (baseChain == .tron) ? "TRC20" : "ERC20"
        let entries = MonitorEngine.buildWalletTransferAssets(
            rt: rt,
            snapshot: liveSnapshot,
            tronFeeLimitSun: model.config.settings.tronFeeLimitSun
        )
        return entries.map { entry in
            let asset = entry.asset
            let valueFiat = asset.priceCNY.map { asset.balanceDisplay * $0 }
            return DisplayHolding(
                id: asset.id,
                symbol: asset.symbol,
                typeLabel: asset.isNative ? "原生" : tokenTypeLabel,
                contract: asset.contract,
                balanceText: asset.balanceText,
                priceCNY: asset.priceCNY,
                valueCNY: valueFiat,
                isPrimary: entry.isPrimary,
                asset: asset,
                eligibility: entry.eligibility
            )
        }.sorted { lhs, rhs in
            let lv = lhs.valueCNY ?? -1
            let rv = rhs.valueCNY ?? -1
            if lv != rv { return lv > rv }
            return lhs.isPrimary && !rhs.isPrimary
        }
    }

    private func loadTronResourceIfNeeded() {
        guard let rt = runtime, rt.baseChain == .tron, !rt.resolved.address.isEmpty else { return }
        let address = rt.resolved.address
        resourceTask?.cancel()
        resourceTask = Task {
            if let res = await model.engine.fetchTronResource(address: address), !Task.isCancelled {
                tronResource = res
            }
        }
    }

    private func requeryAddress(rt: WalletRuntime) {
        let address = rt.resolved.address
        let baseChain = rt.baseChain
        let primaryHint: AddressLookupService.PrimaryTokenHint? = {
            guard (rt.config.chain == .erc20 || rt.config.chain == .trc20),
                  let token = rt.config.token else { return nil }
            return AddressLookupService.PrimaryTokenHint(
                chain: rt.config.chain,
                token: token,
                priceIdOverride: rt.config.priceId
            )
        }()
        queryTask?.cancel()
        queryError = nil
        isRequerying = true
        let providers = model.config.providers
        let priceService = model.engine.priceService
        let activeFiat = model.fiatCurrency
        let isTestnet = model.config.settings.testnet
        queryTask = Task {
            do {
                let res = try await AddressLookupService.lookup(
                    rawAddress: address,
                    providers: providers,
                    priceService: priceService,
                    fiat: activeFiat,
                    testnet: isTestnet,
                    primaryToken: primaryHint
                )
                guard !Task.isCancelled else { return }
                isRequerying = false
                liveSnapshot = res
                if baseChain == .tron, let r = await model.engine.fetchTronResource(address: address) {
                    tronResource = r
                }
            } catch {
                guard !Task.isCancelled else { return }
                isRequerying = false
                queryError = error.localizedDescription
            }
        }
    }

    private func statusColor(for rt: WalletRuntime) -> Color {
        if rt.pendingAutoTransferApproval { return .orange }
        switch rt.status {
        case .idle: return .green
        case .ready: return .orange
        case .sweeping: return .blue
        case .error: return .red
        case .queryOnly, .disabled: return .gray
        }
    }

    private func statusText(for rt: WalletRuntime) -> String {
        if rt.pendingAutoTransferApproval { return "已达阈值 · 待确认转出" }
        switch rt.status {
        case .error: return "查询异常"
        case .queryOnly: return "仅查询（无私钥）"
        case .disabled: return "已停用"
        case .ready: return "已达阈值" + (rt.config.sweepEnabled ? "" : "（未开启自动转账）")
        case .sweeping: return "转账中…"
        case .idle: return "监测正常"
        }
    }
}
