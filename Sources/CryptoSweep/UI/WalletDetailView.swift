import SwiftUI
import AppKit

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
    @State private var tronResource: TronApi.AccountResource?

    // Transfer panel state (inline navigation avoids macOS 13 nested-sheet quirks)
    @State private var activeTransferAsset: TransferAsset?
    @State private var recipientInput = ""
    @State private var sendAll = false
    @State private var amountInput = ""
    @State private var confirmTransfer = false
    @State private var isSending = false
    @State private var transferError: String?
    @State private var transferOutcome: TransferOutcome?
    @State private var feeEstimate: TransferFeeEstimate?
    @State private var feeEstimateAssetID: String?
    @State private var feeEstimateWasSendAll = false
    @State private var isEstimatingFee = false
    @State private var estimateTask: Task<Void, Never>?
    @State private var recipientEstimateDebounce: Task<Void, Never>?
    @State private var savedContactNotice: String?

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
        .frame(width: 590)
        .frame(minHeight: 490, maxHeight: 720)
        .onAppear {
            loadTronResourceIfNeeded()
        }
        .onDisappear {
            queryTask?.cancel()
            estimateTask?.cancel()
            recipientEstimateDebounce?.cancel()
        }
    }

    @ViewBuilder
    private func detailPanel(rt: WalletRuntime, holdings: [DisplayHolding]) -> some View {
        let baseChain = rt.baseChain
        let baseStyle = ChainStyle.forChain(baseChain)
        let unpriced = liveSnapshot?.unpricedItems ?? rt.unpricedTokens
        let totalFiat = liveSnapshot?.totalCNY ?? rt.combinedValueCNY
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
                requeryAddress(rt.resolved.address, baseChain: baseChain)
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
                        HStack(spacing: 2) {
                            Text("完整地址")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            CopyIconButton(textToCopy: rt.resolved.address, help: "复制完整地址")
                            ExplorerLinkButton(
                                url: ExplorerURL.address(
                                    rt.resolved.address,
                                    baseChain: baseChain,
                                    testnet: isTestnet,
                                    evmChainId: model.config.providers.ethChainId
                                ),
                                help: "在区块浏览器中查看该地址"
                            )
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

                    // TRON Energy / Bandwidth resource bar
                    if baseChain == .tron, let res = tronResource {
                        HStack(spacing: 12) {
                            HStack(spacing: 5) {
                                Image(systemName: "bolt.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(res.energyAvailable >= 65_000 ? .green : .orange)
                                Text("能量 \(res.energyAvailable) / \(res.energyLimit)")
                                    .font(.system(size: 11, design: .rounded))
                                    .monospacedDigit()
                            }
                            HStack(spacing: 5) {
                                Image(systemName: "waveform.path")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.accentColor)
                                Text("带宽 \(res.bandwidthAvailable)")
                                    .font(.system(size: 11, design: .rounded))
                                    .monospacedDigit()
                            }
                            Spacer()
                        }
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

                if rt.config.threshold > 0 || !rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || rt.config.autoGenerateTarget {
                    sweepSummaryCard(for: rt, isTestnet: isTestnet)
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
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.70))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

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
                                    Button("转账") {}
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        .disabled(true)
                                        .help("未识别合约或缺少小数位，暂不支持转账")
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
                                        url: ExplorerURL.contract(item.contract, baseChain: baseChain, evmChainId: model.config.providers.ethChainId),
                                        help: "在区块浏览器中查看该合约"
                                    )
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
                if let first = transferableHoldings.first {
                    openTransfer(rt: rt, asset: first.asset)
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
                        if let price = item.priceCNY {
                            Text(String(format: "单价 %@%.4g", displayFiat.symbol, price))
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
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.06))
                        Capsule().fill(color.opacity(0.72)).frame(width: max(3, proxy.size.width * share))
                    }
                }
                .frame(height: 3)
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
                        url: ExplorerURL.contract(item.contract, baseChain: baseChain, evmChainId: model.config.providers.ethChainId),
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
                        Text("支持直接转出到指定地址")
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                    Spacer(minLength: 8)
                    Button {
                        if let rt = runtime { openTransfer(rt: rt, asset: item.asset) }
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
                    Button {} label: {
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
        let contacts = model.config.addressBook.filter { $0.chain == baseChain }
        let amountCheck = parseTransferAmount(for: liveAsset)
        let estimateMatches = (feeEstimateAssetID == liveAsset.id && feeEstimateWasSendAll == sendAll)
        let displayedFeeEstimate = (feeEstimateAssetID == liveAsset.id) ? feeEstimate : nil
        let displayedNetReceiveText: String? = {
            if sendAll {
                if liveAsset.isNative && (baseChain == .btc || baseChain == .eth) {
                    return estimateMatches ? displayedFeeEstimate?.netReceiveText : nil
                }
                return liveAsset.balanceText
            }
            if case .exact(let raw) = amountCheck.mode {
                return String(format: "%.8g %@", raw.toDouble(decimals: liveAsset.decimals), liveAsset.symbol)
            }
            return nil
        }()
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
                estimateTask?.cancel()
                recipientEstimateDebounce?.cancel()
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
                            HStack(spacing: 2) {
                                Text(outcome.dryRun ? "交易摘要 / 标记" : "交易哈希 (txid)")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(.secondary)
                                Spacer()
                                CopyIconButton(textToCopy: outcome.txid, help: "复制交易哈希")
                                if !outcome.dryRun {
                                    ExplorerLinkButton(
                                        url: ExplorerURL.transaction(
                                            outcome.txid,
                                            baseChain: baseChain,
                                            testnet: model.config.settings.testnet,
                                            evmChainId: model.config.providers.ethChainId
                                        ),
                                        help: "在区块浏览器中查看该交易"
                                    )
                                }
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
                                    recipientEstimateDebounce?.cancel()
                                    transferError = nil
                                    amountInput = ""
                                    feeEstimate = nil
                                    feeEstimateAssetID = nil
                                    refreshFeeEstimate(rt: rt, asset: h.asset)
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

                    // Recipient address input + Address Book quick picker
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text("接收地址")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            if recipientValidation.isValid && !recipientValidation.isSelfTransfer {
                                let trimmed = recipientInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                let isDuplicate = model.config.addressBook.contains { entry in
                                    guard entry.chain == baseChain else { return false }
                                    return baseChain == .eth
                                        ? entry.address.lowercased() == trimmed.lowercased()
                                        : entry.address == trimmed
                                }
                                if !isDuplicate {
                                    Button {
                                        let entry = AddressBookEntry(label: Format.shortAddress(trimmed), chain: baseChain, address: trimmed)
                                        model.saveContact(entry)
                                        savedContactNotice = "已存入常用地址簿"
                                    } label: {
                                        Label("存为常用", systemImage: "bookmark")
                                            .font(.system(size: 10.5))
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundColor(.accentColor)
                                }
                            }
                            if let savedContactNotice {
                                Text(savedContactNotice)
                                    .font(.system(size: 10))
                                    .foregroundColor(.green)
                            }
                        }

                        if !contacts.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    Text("常用：")
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                    ForEach(contacts) { c in
                                        Button {
                                            recipientInput = c.address
                                            savedContactNotice = nil
                                            refreshFeeEstimate(rt: rt, asset: liveAsset)
                                        } label: {
                                            HStack(spacing: 3) {
                                                Image(systemName: "bookmark.fill")
                                                    .font(.system(size: 8.5))
                                                Text(c.label)
                                                    .font(.system(size: 10.5))
                                            }
                                            .foregroundColor(.primary.opacity(0.85))
                                            .padding(.horizontal, 7)
                                            .padding(.vertical, 3)
                                            .background(Capsule().fill(Color.primary.opacity(0.06)))
                                        }
                                        .buttonStyle(.plain)
                                        .help(c.address)
                                    }
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            HStack(spacing: 6) {
                                TextField(recipientPlaceholder(for: baseChain), text: $recipientInput)
                                    .font(.system(size: 12, design: .monospaced))
                                    .textFieldStyle(.plain)
                                    .onChange(of: recipientInput) { newValue in
                                        savedContactNotice = nil
                                        recipientEstimateDebounce?.cancel()
                                        if baseChain == .eth && !liveAsset.isNative {
                                            let check = MonitorEngine.validateRecipient(
                                                newValue,
                                                baseChain: baseChain,
                                                sourceAddress: rt.resolved.address,
                                                testnet: model.config.settings.testnet
                                            )
                                            if check.isValid {
                                                recipientEstimateDebounce = Task {
                                                    try? await Task.sleep(nanoseconds: 500_000_000)
                                                    guard !Task.isCancelled else { return }
                                                    await MainActor.run {
                                                        refreshFeeEstimate(rt: rt, asset: liveAsset)
                                                    }
                                                }
                                            }
                                        }
                                    }
                                if !recipientInput.isEmpty {
                                    Button {
                                        recipientInput = ""
                                        savedContactNotice = nil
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
                                    savedContactNotice = nil
                                    refreshFeeEstimate(rt: rt, asset: liveAsset)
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
                            .onChange(of: sendAll) { _ in
                                refreshFeeEstimate(rt: rt, asset: liveAsset)
                            }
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
                                if let estFiat = amountCheck.estimatedFiat {
                                    Text("≈ " + Format.fiat(estFiat, currency: displayFiat))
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

                    // Live fee / energy estimate card
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "gauge.medium")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                            Text("预估网络费用 / 资源")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            if isEstimatingFee {
                                ProgressView().controlSize(.mini)
                            } else {
                                Button("刷新估算") {
                                    refreshFeeEstimate(rt: rt, asset: liveAsset)
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 10))
                                .foregroundColor(.accentColor)
                            }
                        }

                        if let est = displayedFeeEstimate {
                            HStack {
                                Text(est.feeText)
                                    .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                Spacer()
                                if let feeFiat = est.feeFiat {
                                    Text("≈ " + Format.fiat(feeFiat, currency: displayFiat))
                                        .font(.system(size: 11, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                }
                            }
                            if let net = displayedNetReceiveText {
                                Text("预计实到：\(net)")
                                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundColor(.primary.opacity(0.85))
                            }
                            if let note = est.detailNote {
                                Text(note)
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            Text(isEstimatingFee ? "正在向节点估算实时费率与资源…" : "点击「刷新估算」查看链上预估费用")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                    )

                    if let transferError {
                        BannerCard(style: .error, title: "转账失败", message: transferError)
                    }

                    if !model.config.settings.sweepDryRun {
                        Text("提示：区块链交易一旦广播不可撤回，请务必核对接收地址、币种网络与预估费用。")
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
                    estimateTask?.cancel()
                    recipientEstimateDebounce?.cancel()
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
            let feeLine = displayedFeeEstimate.map {
                "\n预估费用：\($0.feeText)" + ($0.feeFiat.map { " (≈ \(Format.fiat($0, currency: displayFiat)))" } ?? "")
            } ?? ""
            let netLine = displayedNetReceiveText.map { "\n预计实到：\($0)" } ?? ""
            let warn = model.config.settings.sweepDryRun
                ? "当前为 dry-run 模式，不会真正广播。"
                : "交易一旦广播不可撤回，请核对目标地址。"
            Text("币种：\(liveAsset.symbol)\n数量：\(amountText)\(feeLine)\(netLine)\n目标：\(trimmedTo)\n\(warn)")
        }
    }

    private func openTransfer(rt: WalletRuntime, asset: TransferAsset) {
        recipientEstimateDebounce?.cancel()
        activeTransferAsset = asset
        recipientInput = ""
        sendAll = false
        amountInput = ""
        transferError = nil
        transferOutcome = nil
        savedContactNotice = nil
        feeEstimate = nil
        feeEstimateAssetID = nil
        feeEstimateWasSendAll = false
        refreshFeeEstimate(rt: rt, asset: asset)
    }

    private func refreshFeeEstimate(rt: WalletRuntime, asset: TransferAsset) {
        estimateTask?.cancel()
        let requestedSendAll = sendAll
        let mode = parseTransferAmount(for: asset).mode ?? (requestedSendAll ? .all : .exact(asset.balanceRaw))
        let to = recipientInput.trimmingCharacters(in: .whitespacesAndNewlines)
        isEstimatingFee = true
        estimateTask = Task {
            let est = await model.engine.estimateTransferFee(
                walletID: rt.id,
                asset: asset,
                amountMode: mode,
                recipient: to.isEmpty ? nil : to
            )
            guard !Task.isCancelled else { return }
            isEstimatingFee = false
            feeEstimate = est
            feeEstimateAssetID = asset.id
            feeEstimateWasSendAll = requestedSendAll
            if let r = est?.tronResource {
                tronResource = r
            }
        }
    }

    private func loadTronResourceIfNeeded() {
        guard let rt = runtime, rt.baseChain == .tron else { return }
        let address = rt.resolved.address
        Task {
            if let res = await model.engine.fetchTronResource(address: address) {
                tronResource = res
            }
        }
    }

    private func recipientPlaceholder(for baseChain: Chain) -> String {
        switch baseChain {
        case .btc: return model.config.settings.testnet ? "tb1… / m… / n… / 2…" : "bc1… / 1… / 3…"
        case .eth: return "0x…"
        case .tron: return "T… 或 41… hex"
        default: return "输入目标地址"
        }
    }

    private func parseTransferAmount(for asset: TransferAsset) -> (mode: TransferAmountMode?, error: String?, estimatedFiat: Double?) {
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

    private func sweepSummaryCard(for rt: WalletRuntime, isTestnet: Bool) -> some View {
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
                    HStack(spacing: 2) {
                        Text("目标地址")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        Spacer()
                        CopyIconButton(textToCopy: target, help: "复制完整目标地址")
                        ExplorerLinkButton(
                            url: ExplorerURL.address(target, baseChain: rt.baseChain, testnet: isTestnet, evmChainId: model.config.providers.ethChainId),
                            help: "在区块浏览器中查看目标地址"
                        )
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
                    id: h.id, baseChain: baseChain, symbol: h.symbol, contract: h.contract,
                    decimals: h.decimals, balanceRaw: h.balanceRaw, balanceDisplay: h.balanceDisplay,
                    priceCNY: h.priceCNY, isNative: isNative, isKnown: h.isKnown
                )
                let elig = MonitorEngine.evaluateTransferEligibility(
                    canSweep: rt.resolved.canSweep, isBusy: isBusy, hasConfigError: hasConfigError,
                    asset: asset, nativeBalanceRaw: isNative ? h.balanceRaw : nativeRaw, tronFeeLimitSun: tronFeeLimit
                )
                return DisplayHolding(
                    id: h.id, symbol: h.symbol, typeLabel: isNative ? "原生" : tokenTypeLabel,
                    contract: h.contract, balanceText: h.balanceText, priceCNY: h.priceCNY,
                    valueCNY: h.valueCNY, isPrimary: isPrimary, asset: asset, eligibility: elig
                )
            }.sorted { lhs, rhs in
                let lv = lhs.valueCNY ?? -1
                let rv = rhs.valueCNY ?? -1
                if lv != rv { return lv > rv }
                return lhs.isPrimary && !rhs.isPrimary
            }
        }

        let primaryIsNative = (rt.config.chain == .btc || rt.config.chain == .eth || rt.config.chain == .tron)
        let nativeRaw: U256? = {
            if primaryIsNative { return rt.balanceRaw }
            if let nativeExtra = rt.extraHoldings.first(where: { $0.id == "native" }) { return nativeExtra.balanceRaw }
            return rt.lastChecked != nil ? .zero : nil
        }()

        let primaryAsset = TransferAsset(
            id: primaryIsNative ? "native" : primaryContractLower,
            baseChain: baseChain, symbol: rt.resolved.symbol,
            contract: primaryIsNative ? "" : primaryContract,
            decimals: rt.decimals, balanceRaw: rt.balanceRaw, balanceDisplay: rt.balanceDisplay,
            priceCNY: rt.priceCNY, isNative: primaryIsNative, isKnown: true
        )
        let primaryElig = MonitorEngine.evaluateTransferEligibility(
            canSweep: rt.resolved.canSweep, isBusy: isBusy, hasConfigError: hasConfigError,
            asset: primaryAsset, nativeBalanceRaw: primaryIsNative ? rt.balanceRaw : nativeRaw, tronFeeLimitSun: tronFeeLimit
        )
        var list: [DisplayHolding] = [
            DisplayHolding(
                id: primaryIsNative ? "native" : "primary-\(primaryContractLower)",
                symbol: rt.resolved.symbol, typeLabel: primaryIsNative ? "原生" : tokenTypeLabel,
                contract: primaryIsNative ? "" : primaryContract,
                balanceText: rt.balanceText, priceCNY: rt.priceCNY, valueCNY: rt.valueCNY,
                isPrimary: true, asset: primaryAsset, eligibility: primaryElig
            )
        ]

        for h in rt.extraHoldings {
            let isNative = (h.id == "native")
            let asset = TransferAsset(
                id: h.id, baseChain: baseChain, symbol: h.symbol, contract: h.contract,
                decimals: h.decimals, balanceRaw: h.balanceRaw, balanceDisplay: h.balanceDisplay,
                priceCNY: h.priceCNY, isNative: isNative, isKnown: h.isKnown
            )
            let elig = MonitorEngine.evaluateTransferEligibility(
                canSweep: rt.resolved.canSweep, isBusy: isBusy, hasConfigError: hasConfigError,
                asset: asset, nativeBalanceRaw: isNative ? h.balanceRaw : nativeRaw, tronFeeLimitSun: tronFeeLimit
            )
            list.append(DisplayHolding(
                id: "extra-\(h.id)", symbol: h.symbol, typeLabel: isNative ? "原生" : tokenTypeLabel,
                contract: h.contract, balanceText: h.balanceText, priceCNY: h.priceCNY,
                valueCNY: h.valueCNY, isPrimary: false, asset: asset, eligibility: elig
            ))
        }

        return list.sorted { lhs, rhs in
            let lv = lhs.valueCNY ?? -1
            let rv = rhs.valueCNY ?? -1
            if lv != rv { return lv > rv }
            return lhs.isPrimary && !rhs.isPrimary
        }
    }

    private func requeryAddress(_ address: String, baseChain: Chain) {
        queryTask?.cancel()
        queryError = nil
        isRequerying = true
        let providers = model.config.providers
        let priceService = model.engine.priceService
        let activeFiat = model.fiatCurrency
        queryTask = Task {
            do {
                let res = try await AddressLookupService.lookup(
                    rawAddress: address,
                    providers: providers,
                    priceService: priceService,
                    fiat: activeFiat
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
