import SwiftUI
import AppKit

// MARK: - Unified 4-Step Guided Transfer Wizard

struct TransferWizardView: View {
    enum Step: Int, CaseIterable {
        case selectAssets = 0
        case selectTarget = 1
        case confirm = 2
        case execute = 3

        var title: String {
            switch self {
            case .selectAssets: return "选择币种"
            case .selectTarget: return "收款钱包"
            case .confirm: return "确认转入"
            case .execute: return "执行结果"
            }
        }
    }

    @ObservedObject var model: AppModel
    let walletID: String
    let preselectedAssetID: String?
    let jumpToConfirmIfReady: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var step: Step = .selectAssets
    @State private var initialized = false

    // Step 1: asset snapshot & selection
    @State private var isRequerying = false
    @State private var liveSnapshot: AddressLookupResult?
    @State private var queryError: String?
    @State private var queryTask: Task<Void, Never>?
    @State private var selectedAssetIDs: Set<String> = []
    @State private var sendAllByAsset: [String: Bool] = [:]
    @State private var amountTextByAsset: [String: String] = [:]
    @State private var nativeGasReserveInput = ""
    @State private var btcExcessReserveSats: U256? = nil

    // Step 2: destination & inline create-and-verify vault flow
    @State private var useManualAddress = false
    @State private var selectedDestinationID: String?
    @State private var manualAddressInput = ""
    @State private var saveAsDefaultTarget = false
    @State private var savedContactNotice: String?
    @State private var showCreateVaultPanel = false
    @State private var newVaultNameInput = ""
    @State private var isCreatingVault = false
    @State private var createVaultTask: Task<Void, Never>?
    @State private var vaultReport: WalletGenerator.VerificationReport?

    // Step 3: live fee estimates
    @State private var feeEstimates: [String: TransferFeeEstimate] = [:]
    @State private var isEstimatingFees = false
    @State private var estimateTask: Task<Void, Never>?
    @State private var estimateToken = 0
    @State private var tronResource: TronApi.AccountResource?

    // Step 4: batch execution state (frozen at startExecution so mid-flight edits or wallet deletion cannot wipe txids)
    @State private var executionStarted = false
    @State private var executionPlan: [BatchTransferPlanItem] = []
    @State private var executionResults: [String: BatchTransferOutcomeItem] = [:]
    @State private var executedTargetAddress: String = ""
    @State private var executedDryRun: Bool = false
    @State private var executedBaseChain: Chain = .btc
    @State private var executedDisplayName: String = ""
    @State private var executedTestnet: Bool = false
    @State private var executedEvmChainId: Int? = nil
    @State private var executionFinished = false

    init(
        model: AppModel,
        walletID: String,
        preselectedAssetID: String?,
        jumpToConfirmIfReady: Bool,
        initialSnapshot: AddressLookupResult? = nil
    ) {
        self.model = model
        self.walletID = walletID
        self.preselectedAssetID = preselectedAssetID
        self.jumpToConfirmIfReady = jumpToConfirmIfReady
        _liveSnapshot = State(initialValue: initialSnapshot)
    }

    private var runtime: WalletRuntime? {
        model.runtimes.first(where: { $0.id == walletID })
    }

    private var fiat: FiatCurrency { model.fiatCurrency }
    private var displayFiat: FiatCurrency { liveSnapshot?.fiat ?? fiat }

    var body: some View {
        VStack(spacing: 0) {
            if step == .execute && executionStarted {
                SheetHeader(
                    icon: "paperplane.fill",
                    tint: ChainStyle.forChain(executedBaseChain).color,
                    title: "转出资产 · \(executedDisplayName)",
                    subtitle: "正在执行 / 展示本次转出结果"
                )
                stepIndicatorBar
                Divider()
                step4ExecuteFrozen()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
                SheetFooter {
                    Spacer()
                    Button(executionFinished ? "完成" : "发送中…") {
                        dismiss()
                    }
                    .buttonStyle(AppButtonStyle(.primary, size: .regular))
                    .disabled(!executionFinished)
                    .keyboardShortcut(.defaultAction)
                }
            } else if let rt = runtime {
                let entries = MonitorEngine.buildWalletTransferAssets(
                    rt: rt,
                    snapshot: liveSnapshot,
                    tronFeeLimitSun: model.config.settings.tronFeeLimitSun
                )
                let destinations = model.savedDestinations(for: rt.baseChain, excludingSource: rt.resolved.address)

                wizardHeader(rt: rt)
                stepIndicatorBar
                Divider()

                Group {
                    switch step {
                    case .selectAssets:
                        step1SelectAssets(rt: rt, entries: entries)
                    case .selectTarget:
                        step2SelectTarget(rt: rt, destinations: destinations)
                    case .confirm:
                        step3Confirm(rt: rt, entries: entries, destinations: destinations)
                    case .execute:
                        step4ExecuteFrozen()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))

                wizardFooter(rt: rt, entries: entries, destinations: destinations)
            } else {
                SheetHeader(icon: "paperplane.fill", tint: .secondary, title: "转出资产")
                Text("未找到该钱包（可能已被删除）")
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
                SheetFooter {
                    Spacer()
                    Button("关闭") { dismiss() }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .frame(width: 610)
        .frame(minHeight: 540, maxHeight: 740)
        .interactiveDismissDisabled((step == .execute && !executionFinished) || isCreatingVault)
        .onAppear {
            initializeIfNeeded()
        }
        .onChange(of: model.fiatCurrency) { newFiat in
            if let snap = liveSnapshot, snap.fiat != newFiat {
                liveSnapshot = nil
            }
        }
        .onChange(of: runtime?.balanceRaw) { _ in
            if step == .confirm, liveSnapshot == nil, !executionStarted, let rt = runtime {
                let entries = MonitorEngine.buildWalletTransferAssets(
                    rt: rt, snapshot: nil, tronFeeLimitSun: model.config.settings.tronFeeLimitSun
                )
                let dests = model.savedDestinations(for: rt.baseChain, excludingSource: rt.resolved.address)
                refreshAllFeeEstimates(rt: rt, entries: entries, destinations: dests)
            }
        }
        .onDisappear {
            queryTask?.cancel()
            estimateTask?.cancel()
            createVaultTask?.cancel()
        }
    }

    // MARK: - Initialization

    private func initializeIfNeeded() {
        guard !initialized, let rt = runtime else { return }
        initialized = true

        let entries = MonitorEngine.buildWalletTransferAssets(
            rt: rt,
            snapshot: liveSnapshot,
            tronFeeLimitSun: model.config.settings.tronFeeLimitSun
        )
        let eligible = entries.filter { $0.eligibility.isAvailable }

        if let preID = preselectedAssetID,
           let match = eligible.first(where: { $0.asset.id == preID }) {
            selectedAssetIDs = [match.asset.id]
            sendAllByAsset[match.asset.id] = false
        } else if jumpToConfirmIfReady {
            // Pre-select primary (respecting `.excess` threshold!) plus TokenCatalog-verified extra tokens when configured.
            var picked: Set<String> = []
            var pickedPrimary = false
            var canJumpDirectly = true
            for item in eligible {
                if item.isPrimary {
                    pickedPrimary = true
                    picked.insert(item.asset.id)
                    if rt.config.sweepMode == .excess && rt.config.threshold > 0 {
                        if let threshRaw = rt.thresholdRaw, item.asset.balanceRaw > threshRaw {
                            if item.asset.isNative && (item.asset.baseChain == .eth || item.asset.baseChain == .tron) {
                                // Keep native `.all` + reserve so network gas/activation fees never raid the threshold.
                                sendAllByAsset[item.asset.id] = true
                                var reserveRaw = threshRaw
                                if rt.config.nativeGasReserve > 0,
                                   let gasBuf = U256.fromDisplay(rt.config.nativeGasReserve, decimals: item.asset.decimals),
                                   gasBuf > reserveRaw {
                                    reserveRaw = gasBuf
                                }
                                nativeGasReserveInput = Self.formatExactDecimal(reserveRaw, decimals: item.asset.decimals)
                            } else if item.asset.isNative && item.asset.baseChain == .btc {
                                if threshRaw >= U256(TxService.btcDustSats) {
                                    sendAllByAsset[item.asset.id] = true
                                    btcExcessReserveSats = threshRaw
                                } else {
                                    sendAllByAsset[item.asset.id] = false
                                    amountTextByAsset[item.asset.id] = ""
                                    canJumpDirectly = false
                                }
                            } else {
                                // ERC-20 / TRC-20 network fees come from ETH/TRX, so exact(balance - threshold) preserves threshold.
                                let excessRaw = item.asset.balanceRaw.subtracting(threshRaw)
                                sendAllByAsset[item.asset.id] = false
                                amountTextByAsset[item.asset.id] = Self.formatExactDecimal(excessRaw, decimals: item.asset.decimals)
                            }
                        } else {
                            // Balance no longer strictly exceeds threshold — stay on Step 1 instead of arming full drain!
                            sendAllByAsset[item.asset.id] = false
                            amountTextByAsset[item.asset.id] = ""
                            canJumpDirectly = false
                        }
                    } else {
                        sendAllByAsset[item.asset.id] = true
                    }
                } else if rt.config.includeExtraTokensOnAutoTransfer && !item.asset.isNative {
                    let catalogVerified = (rt.baseChain == .eth && TokenCatalog.lookupEth(contract: item.asset.contract) != nil)
                        || (rt.baseChain == .tron && TokenCatalog.lookupTron(contract: item.asset.contract) != nil)
                    if catalogVerified {
                        picked.insert(item.asset.id)
                        sendAllByAsset[item.asset.id] = true
                    }
                }
            }
            if !pickedPrimary {
                canJumpDirectly = false
            }
            if picked.isEmpty, let first = eligible.first {
                picked.insert(first.asset.id)
                sendAllByAsset[first.asset.id] = true
                canJumpDirectly = false
            }
            selectedAssetIDs = picked
            if !canJumpDirectly {
                // Keep user on Step 1 to inspect amounts cleanly.
                if (rt.config.chain == .eth || rt.config.chain == .tron),
                   nativeGasReserveInput.isEmpty,
                   rt.config.nativeGasReserve > 0,
                   let resRaw = U256.fromDisplay(rt.config.nativeGasReserve, decimals: rt.decimals) {
                    nativeGasReserveInput = Self.formatExactDecimal(resRaw, decimals: rt.decimals)
                }
                bindInitialTarget(rt: rt)
                return
            }
        } else {
            // Default: select all eligible assets if primary is eligible (or first eligible), defaulting to send-all.
            if let primary = eligible.first(where: \.isPrimary) {
                selectedAssetIDs.insert(primary.asset.id)
                sendAllByAsset[primary.asset.id] = true
                if rt.config.includeExtraTokensOnAutoTransfer {
                    for item in eligible where !item.asset.isNative {
                        let catalogVerified = (rt.baseChain == .eth && TokenCatalog.lookupEth(contract: item.asset.contract) != nil)
                            || (rt.baseChain == .tron && TokenCatalog.lookupTron(contract: item.asset.contract) != nil)
                        if catalogVerified {
                            selectedAssetIDs.insert(item.asset.id)
                            sendAllByAsset[item.asset.id] = true
                        }
                    }
                }
            } else if let first = eligible.first {
                selectedAssetIDs.insert(first.asset.id)
                sendAllByAsset[first.asset.id] = true
            }
        }

        if (rt.config.chain == .eth || rt.config.chain == .tron),
           nativeGasReserveInput.isEmpty,
           rt.config.nativeGasReserve > 0,
           let resRaw = U256.fromDisplay(rt.config.nativeGasReserve, decimals: rt.decimals) {
            nativeGasReserveInput = Self.formatExactDecimal(resRaw, decimals: rt.decimals)
        }

        let destinations = bindInitialTarget(rt: rt)

        // If opened directly from a "待确认转出" notification and both assets & target are valid, jump straight to Step 3.
        if jumpToConfirmIfReady && validateStep1(entries: entries).ok {
            let target = currentTargetAddress(rt: rt, destinations: destinations)
            let v = MonitorEngine.validateRecipient(target, baseChain: rt.baseChain, sourceAddress: rt.resolved.address, testnet: model.config.settings.testnet)
            if v.isValid && !v.isSelfTransfer {
                step = .confirm
                refreshAllFeeEstimates(rt: rt, entries: entries, destinations: destinations)
            }
        }
    }

    @discardableResult
    private func bindInitialTarget(rt: WalletRuntime) -> [SavedDestination] {
        let configuredTarget = rt.config.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let destinations = model.savedDestinations(for: rt.baseChain, excludingSource: rt.resolved.address)
        if !configuredTarget.isEmpty {
            if let matched = destinations.first(where: { addressesMatch($0.address, configuredTarget, baseChain: rt.baseChain) }) {
                selectedDestinationID = matched.id
                useManualAddress = false
            } else {
                manualAddressInput = configuredTarget
                useManualAddress = true
            }
        } else if let firstVault = destinations.first(where: \.isVault) {
            selectedDestinationID = firstVault.id
            useManualAddress = false
        } else if let firstDest = destinations.first {
            selectedDestinationID = firstDest.id
            useManualAddress = false
        } else {
            saveAsDefaultTarget = !rt.config.isVault
        }
        return destinations
    }

    private static func formatExactDecimal(_ raw: U256, decimals: Int) -> String {
        guard decimals > 0, let pow10 = U256.pow10(decimals) else { return raw.decimalString }
        let (whole, frac) = U256.divmodBinary(hi: .zero, lo: raw, v: pow10)
        if frac.isZero { return whole.decimalString }
        var fracStr = frac.decimalString
        if fracStr.count < decimals {
            fracStr = String(repeating: "0", count: decimals - fracStr.count) + fracStr
        }
        while fracStr.hasSuffix("0") { fracStr.removeLast() }
        return "\(whole.decimalString).\(fracStr)"
    }

    // MARK: - Header & Stepper

    private func wizardHeader(rt: WalletRuntime) -> some View {
        let baseStyle = ChainStyle.forChain(rt.baseChain)
        return SheetHeader(
            icon: "paperplane.circle.fill",
            tint: ChainStyle.tokenColor(symbol: rt.displaySymbol, fallback: baseStyle.color),
            title: "转出资产 · \(rt.displayName)",
            subtitle: "\(Format.chainName(rt.config.chain)) · \(Format.shortAddress(rt.resolved.address))"
        ) {
            if step == .selectAssets {
                Button {
                    requeryAddress(rt: rt)
                } label: {
                    if isRequerying {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("刷新中")
                        }
                    } else {
                        Label("刷新余额", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                .disabled(isRequerying)
            } else if step == .confirm {
                Button {
                    let entries = MonitorEngine.buildWalletTransferAssets(
                        rt: rt, snapshot: liveSnapshot, tronFeeLimitSun: model.config.settings.tronFeeLimitSun
                    )
                    let dests = model.savedDestinations(for: rt.baseChain, excludingSource: rt.resolved.address)
                    refreshAllFeeEstimates(rt: rt, entries: entries, destinations: dests)
                } label: {
                    if isEstimatingFees {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("估算中")
                        }
                    } else {
                        Label("刷新费用", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                .disabled(isEstimatingFees)
            }
        }
    }

    private var stepIndicatorBar: some View {
        HStack(spacing: 0) {
            ForEach(Step.allCases, id: \.rawValue) { s in
                let isCurrent = (s == step)
                let isDone = (s.rawValue < step.rawValue)
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(isDone ? Color.green : (isCurrent ? Color.accentColor : Color.primary.opacity(0.10)))
                            .frame(width: 20, height: 20)
                        if isDone {
                            Image(systemName: "checkmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(.white)
                        } else {
                            Text("\(s.rawValue + 1)")
                                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                                .foregroundColor(isCurrent ? .white : .secondary)
                        }
                    }
                    Text(s.title)
                        .font(.system(size: 11.5, weight: isCurrent ? .semibold : .medium))
                        .foregroundColor(isCurrent ? .primary : (isDone ? .green : .secondary))
                }
                if s != Step.allCases.last {
                    Rectangle()
                        .fill(isDone ? Color.green.opacity(0.45) : Color.primary.opacity(0.10))
                        .frame(height: 1)
                        .padding(.horizontal, 8)
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 9)
        .background(Color(nsColor: .windowBackgroundColor).opacity(0.45))
    }

    // MARK: - Step 1: Asset Eligibility Diagnosis & Selection

    private func step1SelectAssets(rt: WalletRuntime, entries: [WalletTransferAssetEntry]) -> some View {
        let baseChain = rt.baseChain
        let baseStyle = ChainStyle.forChain(baseChain)
        let eligible = entries.filter { $0.eligibility.isAvailable }
        let ineligible = entries.filter { !$0.eligibility.isAvailable }
        let unpriced: [UnpricedTokenItem] = {
            let items = liveSnapshot?.unpricedItems ?? rt.unpricedTokens
            guard !rt.primaryContractKey.isEmpty else { return items }
            return items.filter {
                TokenCatalog.canonicalContract($0.contract, baseChain: baseChain) != rt.primaryContractKey
            }
        }()
        let orderedSelected = orderedSelectedAssets(from: entries)
        let hasTokenAndNative = orderedSelected.contains(where: { !$0.isNative }) && orderedSelected.contains(where: \.isNative)

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if rt.config.isVault {
                    BannerCard(
                        style: .info,
                        title: "收款冷钱包手动提币",
                        message: "该钱包已标记为收款冷钱包（自动转出已锁定），您正在进行一次性手动提币，请仔细核对目标地址。",
                        selectable: false
                    )
                }
                if let queryError {
                    BannerCard(style: .error, title: "刷新余额失败", message: queryError)
                }

                if eligible.isEmpty {
                    let primaryReason = entries.first?.eligibility.reason ?? "当前钱包暂无可转出的资产"
                    BannerCard(
                        style: .error,
                        title: "当前没有可转出的币种",
                        message: primaryReason,
                        selectable: false
                    )
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Text("可转出币种")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                            PillTag(text: "\(eligible.count) 可转", color: .green)
                            if !orderedSelected.isEmpty {
                                let selectedFiat = orderedSelected.reduce(0.0) { acc, a in
                                    acc + (parseAmount(for: a).estimatedFiat ?? 0)
                                }
                                let summary = selectedFiat > 0
                                    ? "已选 \(orderedSelected.count) 项 · ≈ \(Format.fiat(selectedFiat, currency: displayFiat))"
                                    : "已选 \(orderedSelected.count) 项"
                                PillTag(text: summary, color: .accentColor)
                            }
                            Spacer()
                            if eligible.count > 1 {
                                let eligibleIDs = Set(eligible.map(\.asset.id))
                                let allEligibleSelected = !eligibleIDs.isEmpty && eligibleIDs.isSubset(of: selectedAssetIDs)
                                Button(allEligibleSelected ? "取消全选" : "全选可转币种") {
                                    if allEligibleSelected {
                                        selectedAssetIDs.removeAll()
                                        btcExcessReserveSats = nil
                                    } else {
                                        selectedAssetIDs = eligibleIDs
                                        for e in eligible where sendAllByAsset[e.asset.id] == nil {
                                            sendAllByAsset[e.asset.id] = true
                                        }
                                    }
                                }
                                .buttonStyle(AppButtonStyle(.subtle, size: .mini))
                            }
                        }

                        ForEach(eligible) { entry in
                            eligibleAssetCard(entry: entry, baseChain: baseChain, baseStyle: baseStyle)
                        }
                    }
                }

                if hasTokenAndNative {
                    let tokenSyms = orderedSelected.filter { !$0.isNative }.map(\.symbol).joined(separator: "、")
                    let nativeSym = orderedSelected.first(where: \.isNative)?.symbol ?? ""
                    BannerCard(
                        style: .info,
                        title: "安全执行顺序已自动编排",
                        message: "将优先转出代币（\(tokenSyms)），完成后再转出原生币（\(nativeSym)），防止提前耗尽 Gas/能量导致代币滞留。",
                        selectable: false
                    )
                }

                // Optional native gas reserve when sending all native ETH/TRX
                if (baseChain == .eth || baseChain == .tron),
                   let nativeAsset = orderedSelected.first(where: \.isNative),
                   isSendAll(for: nativeAsset.id) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("原生币保底 Gas 留存（可选）")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            AppTextField(
                                placeholder: "0",
                                text: $nativeGasReserveInput,
                                suffix: nativeAsset.symbol,
                                alignment: .trailing,
                                height: 28
                            )
                            .frame(width: 136)
                        }
                        Text("留空或填 0 表示全部转出；填写如 \(baseChain == .tron ? "20" : "0.005") 可保留少量 \(nativeAsset.symbol) 用于后续交易燃料。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        if let reserveErr = nativeGasReserveError(for: nativeAsset) {
                            Text(reserveErr)
                                .font(.system(size: 10.5))
                                .foregroundColor(.red)
                        }
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )

                    if let strandedWarn = strandedTokenWarning(entries: entries, selected: orderedSelected, baseChain: baseChain) {
                        BannerCard(
                            style: .warning,
                            title: "留心燃料风险",
                            message: strandedWarn,
                            selectable: false
                        )
                    }
                }

                // Ineligible recognized assets + unpriced tokens
                if !ineligible.isEmpty || !unpriced.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text("不可转出资产")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            PillTag(text: "\(ineligible.count + unpriced.count)", color: .secondary)
                        }

                        VStack(spacing: 0) {
                            ForEach(Array(ineligible.enumerated()), id: \.element.id) { idx, entry in
                                HStack(spacing: 9) {
                                    ChainBadge(symbol: entry.asset.symbol, chain: baseChain, size: 24)
                                        .opacity(0.6)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 5) {
                                            Text(entry.asset.symbol)
                                                .font(.system(size: 12, weight: .medium))
                                                .foregroundColor(.secondary)
                                            PillTag(text: entry.asset.isNative ? "原生" : (baseChain == .tron ? "TRC20" : "ERC20"), color: .secondary)
                                        }
                                        Text(entry.eligibility.reason ?? "暂不可转")
                                            .font(.system(size: 10.5))
                                            .foregroundColor(.secondary.opacity(0.85))
                                    }
                                    Spacer()
                                    Text(entry.asset.balanceText)
                                        .font(.system(size: 11.5, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                if idx < ineligible.count - 1 || !unpriced.isEmpty {
                                    Divider().padding(.leading, 44)
                                }
                            }

                            ForEach(Array(unpriced.enumerated()), id: \.element.id) { idx, item in
                                HStack(spacing: 9) {
                                    Image(systemName: "questionmark.diamond.fill")
                                        .font(.system(size: 14))
                                        .foregroundColor(.orange.opacity(0.75))
                                        .frame(width: 24)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.symbol ?? "未识别合约")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundColor(.secondary)
                                        Text("未识别合约或缺少小数位，禁止转出（\(Format.shortAddress(item.contract))）")
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary.opacity(0.85))
                                    }
                                    Spacer()
                                    Text(item.amountText)
                                        .font(.system(size: 10.5, design: .rounded))
                                        .foregroundColor(.secondary)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                if idx < unpriced.count - 1 {
                                    Divider().padding(.leading, 44)
                                }
                            }
                        }
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.45))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.75)
                        )
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private func eligibleAssetCard(entry: WalletTransferAssetEntry, baseChain: Chain, baseStyle: ChainStyle) -> some View {
        let asset = entry.asset
        let isSelected = selectedAssetIDs.contains(asset.id)
        let sendAllBinding = Binding<Bool>(
            get: { isSendAll(for: asset.id) },
            set: { newVal in
                sendAllByAsset[asset.id] = newVal
                if asset.baseChain == .btc && asset.isNative && !newVal {
                    btcExcessReserveSats = nil
                }
            }
        )
        let amountBinding = Binding<String>(
            get: { amountTextByAsset[asset.id] ?? "" },
            set: { amountTextByAsset[asset.id] = $0 }
        )
        let amountCheck = parseAmount(for: asset)

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                if isSelected {
                    selectedAssetIDs.remove(asset.id)
                    if asset.baseChain == .btc && asset.isNative {
                        btcExcessReserveSats = nil
                    }
                } else {
                    selectedAssetIDs.insert(asset.id)
                    if sendAllByAsset[asset.id] == nil {
                        sendAllByAsset[asset.id] = true
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundColor(isSelected ? .accentColor : .secondary.opacity(0.5))

                    ChainBadge(symbol: asset.symbol, chain: baseChain, size: 28)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(asset.symbol)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.primary)
                            if entry.isPrimary {
                                PillTag(text: "主监测", color: .accentColor)
                            }
                            PillTag(
                                text: asset.isNative ? "原生" : (baseChain == .tron ? "TRC20" : "ERC20"),
                                color: asset.isNative ? baseStyle.color : .secondary
                            )
                        }
                        if let warn = entry.eligibility.warning {
                            Text(warn)
                                .font(.system(size: 10))
                                .foregroundColor(.orange)
                                .lineLimit(2)
                        }
                    }

                    Spacer(minLength: 8)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(asset.balanceText)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(.primary)
                        if let p = asset.priceCNY {
                            Text("≈ " + Format.fiat(asset.balanceDisplay * p, currency: displayFiat))
                                .font(.system(size: 11, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isSelected {
                Divider().opacity(0.6)
                HStack(spacing: 8) {
                    AppSegmentedControl(
                        selection: sendAllBinding,
                        options: [
                            .init(value: true, label: "全部转出", icon: "arrow.up.right.circle.fill", tint: .accentColor),
                            .init(value: false, label: "指定金额", icon: "slider.horizontal.3", tint: .orange),
                        ],
                        height: 28,
                        compact: true
                    )

                    if !sendAllBinding.wrappedValue {
                        AppTextField(
                            placeholder: "输入 \(asset.symbol) 数量",
                            text: amountBinding,
                            suffix: asset.symbol,
                            height: 28
                        )
                    } else {
                        Spacer()
                        if asset.baseChain == .btc && asset.isNative, let btcRes = btcExcessReserveSats, !btcRes.isZero {
                            Text("超额转出（保留 \(Self.formatExactDecimal(btcRes, decimals: 8)) BTC，自动扣矿工费）")
                                .font(.system(size: 10.5))
                                .foregroundColor(.orange)
                        } else {
                            Text(asset.isNative && (baseChain == .btc || baseChain == .eth)
                                 ? "将自动扣除网络手续费"
                                 : "转出全部可用余额")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }
                }

                if !sendAllBinding.wrappedValue {
                    HStack {
                        if let err = amountCheck.error, !(amountTextByAsset[asset.id]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) {
                            Text(err)
                                .font(.system(size: 10.5))
                                .foregroundColor(.red)
                        } else {
                            Text("可用：\(asset.balanceText)")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if let estFiat = amountCheck.estimatedFiat {
                            Text("≈ " + Format.fiat(estFiat, currency: displayFiat))
                                .font(.system(size: 10.5, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.07) : Color(nsColor: .controlBackgroundColor).opacity(0.70))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: isSelected ? 1 : 0.75)
        )
    }

    // MARK: - Step 2: Select Saved Wallet or Create & Verify Vault Wallet

    private func step2SelectTarget(rt: WalletRuntime, destinations: [SavedDestination]) -> some View {
        let baseChain = rt.baseChain
        let chainLabel = ChainStyle.forChain(baseChain).displayName

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if showCreateVaultPanel {
                    createAndVerifyVaultCard(rt: rt)
                } else {
                    if destinations.isEmpty {
                        // Explicit prompt when no saved wallets exist for this chain.
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                IconWell(systemName: "checkmark.shield.fill", color: .accentColor, size: 38, iconScale: 0.5)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("本地还没有已保存的 \(chainLabel) 收款钱包")
                                        .font(.system(size: 13.5, weight: .semibold))
                                    Text("建议立即创建一个本地收款冷钱包：系统将自动保存、从磁盘回读并执行密码学签名验签校验，确认完全可用后再转入。")
                                        .font(.system(size: 11))
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }

                            HStack(spacing: 8) {
                                Button {
                                    beginCreateVaultFlow()
                                } label: {
                                    Label("立即创建并验证新冷钱包", systemImage: "plus.circle.fill")
                                }
                                .buttonStyle(AppButtonStyle(.primary, size: .regular))

                                Button {
                                    useManualAddress = true
                                } label: {
                                    Text("改为手动输入外部地址")
                                }
                                .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                            }
                        }
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.accentColor.opacity(0.06))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.75)
                        )
                    } else {
                        // Saved destinations list
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text("已保存的 \(chainLabel) 收款钱包 / 地址")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.secondary)
                                PillTag(text: "\(destinations.count)", color: .secondary)
                                Spacer()
                                Button {
                                    beginCreateVaultFlow()
                                } label: {
                                    Label("新建并验证冷钱包", systemImage: "plus.circle")
                                }
                                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                            }

                            ForEach(destinations) { dest in
                                let isPicked = !useManualAddress && selectedDestinationID == dest.id
                                Button {
                                    useManualAddress = false
                                    selectedDestinationID = dest.id
                                } label: {
                                    HStack(spacing: 10) {
                                        Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                                            .font(.system(size: 15))
                                            .foregroundColor(isPicked ? .accentColor : .secondary.opacity(0.5))

                                        ChainBadge(chain: baseChain, size: 28)

                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                Text(dest.label)
                                                    .font(.system(size: 12.5, weight: .semibold))
                                                    .foregroundColor(.primary)
                                                PillTag(
                                                    text: dest.sourceBadge,
                                                    color: dest.isVerified ? .green : (dest.isVault ? .accentColor : .secondary)
                                                )
                                            }
                                            Text(dest.address)
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundColor(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                        }

                                        Spacer(minLength: 4)
                                    }
                                    .padding(10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(isPicked ? Color.accentColor.opacity(0.09) : Color(nsColor: .controlBackgroundColor).opacity(0.70))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .strokeBorder(isPicked ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08), lineWidth: isPicked ? 1 : 0.75)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }

                    // Manual external address option
                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.14)) {
                                useManualAddress.toggle()
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: useManualAddress ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 14))
                                    .foregroundColor(useManualAddress ? .accentColor : .secondary.opacity(0.55))
                                Text("手动输入外部 \(chainLabel) 地址")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.primary)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)

                        if useManualAddress {
                            let validation = MonitorEngine.validateRecipient(
                                manualAddressInput,
                                baseChain: baseChain,
                                sourceAddress: rt.resolved.address,
                                testnet: model.config.settings.testnet
                            )
                            HStack(spacing: 8) {
                                AppTextField(
                                    placeholder: recipientPlaceholder(for: baseChain),
                                    text: $manualAddressInput,
                                    monospaced: true
                                )
                                .onChange(of: manualAddressInput) { _ in
                                    savedContactNotice = nil
                                }
                                Button {
                                    if let str = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
                                       !str.isEmpty {
                                        manualAddressInput = str
                                        savedContactNotice = nil
                                    }
                                } label: {
                                    Label("粘贴", systemImage: "doc.on.clipboard")
                                }
                                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                            }

                            HStack(spacing: 6) {
                                if manualAddressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text(validation.message)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                } else if validation.isSelfTransfer {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(.red).font(.system(size: 10.5))
                                    Text("不能转入当前源钱包自身")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.red)
                                } else if validation.isValid {
                                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green).font(.system(size: 10.5))
                                    Text(validation.message)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.green)
                                    Spacer()
                                    let trimmed = manualAddressInput.trimmingCharacters(in: .whitespacesAndNewlines)
                                    let dup = model.config.addressBook.contains { entry in
                                        entry.chain == baseChain && addressesMatch(entry.address, trimmed, baseChain: baseChain)
                                    }
                                    if !dup {
                                        Button {
                                            model.saveContact(AddressBookEntry(label: Format.shortAddress(trimmed), chain: baseChain, address: trimmed))
                                            savedContactNotice = "已存入常用地址簿"
                                        } label: {
                                            Label("存为常用", systemImage: "bookmark")
                                        }
                                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                                    }
                                } else {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(.red).font(.system(size: 10.5))
                                    Text(validation.message)
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.red)
                                }
                                if let savedContactNotice {
                                    Text(savedContactNotice)
                                        .font(.system(size: 10))
                                        .foregroundColor(.green)
                                }
                            }
                        }
                    }
                    .padding(11)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(useManualAddress ? Color.accentColor.opacity(0.38) : Color.primary.opacity(0.07), lineWidth: 0.75)
                    )

                    let target = currentTargetAddress(rt: rt, destinations: destinations)
                    if !rt.config.isVault && !target.isEmpty && !addressesMatch(target, rt.config.targetAddress, baseChain: baseChain) {
                        Toggle("同时将该收款钱包设为「\(rt.displayName)」的默认自动转账目标（确认转入时生效）", isOn: $saveAsDefaultTarget)
                            .toggleStyle(AppSwitchStyle())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .surfaceCard(cornerRadius: 9, fillOpacity: 0.72)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    private func createAndVerifyVaultCard(rt: WalletRuntime) -> some View {
        let baseChain = rt.baseChain
        let chainLabel = ChainStyle.forChain(baseChain).displayName

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("创建并验证 \(chainLabel) 收款冷钱包", systemImage: "lock.shield.fill")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if !isCreatingVault {
                    Button {
                        if let report = vaultReport, report.isLocallyVerified {
                            selectedDestinationID = "wallet-\(report.wallet.id)"
                            useManualAddress = false
                        }
                        showCreateVaultPanel = false
                        vaultReport = nil
                    } label: {
                        Label("返回选择列表", systemImage: "chevron.left")
                    }
                    .buttonStyle(AppButtonStyle(.subtle, size: .mini))
                }
            }

            if let report = vaultReport {
                if report.isLocallyVerified {
                    BannerCard(
                        style: .success,
                        title: "新钱包已保存到本地并通过可用性验证",
                        message: "助记词/私钥已落盘并完成回读与签名验签闭环验证，确认可以安全收款及未来转出。",
                        selectable: false
                    )
                } else {
                    BannerCard(
                        style: .error,
                        title: "钱包验证未通过",
                        message: "为保障资金安全，未通过本地持久化与密码学验签的钱包不可作为收款目标。",
                        selectable: false
                    )
                }

                // New address card + backup button
                if !report.address.isEmpty {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(report.wallet.name)
                                .font(.system(size: 12, weight: .semibold))
                            PillTag(text: report.isLocallyVerified ? "已验证冷钱包" : "验证失败", color: report.isLocallyVerified ? .green : .red)
                            Spacer()
                            CopyIconButton(textToCopy: report.address, help: "复制新钱包完整地址")
                        }
                        Text(report.address)
                            .font(.system(size: 11.5, design: .monospaced))
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.04))
                    )
                }

                // Verification checklist
                VStack(alignment: .leading, spacing: 6) {
                    Text("可用性验证明细")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.secondary)
                    ForEach(report.steps) { s in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: s.passed ? "checkmark.circle.fill" : (s.isAdvisory ? "info.circle.fill" : "xmark.circle.fill"))
                                .font(.system(size: 12.5))
                                .foregroundColor(s.passed ? .green : (s.isAdvisory ? .orange : .red))
                                .padding(.top, 1)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 5) {
                                    Text(s.title)
                                        .font(.system(size: 11.5, weight: .medium))
                                    if s.isAdvisory {
                                        PillTag(text: "参考", color: .secondary)
                                    }
                                }
                                Text(s.detail)
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor).opacity(0.70))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )

                if let warn = report.warning {
                    BannerCard(style: .warning, title: "链上提示", message: warn, selectable: false)
                }

                if report.isLocallyVerified {
                    if !rt.config.isVault {
                        Toggle("同时设为「\(rt.displayName)」的默认自动转账收款目标（确认转入时生效）", isOn: $saveAsDefaultTarget)
                            .toggleStyle(AppSwitchStyle())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .surfaceCard(cornerRadius: 8, fillOpacity: 0.75)
                    }

                    HStack(spacing: 8) {
                        Button {
                            model.exportWalletBackup(report.wallet)
                        } label: {
                            Label("导出备份文件…", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .regular))

                        Spacer()

                        Button {
                            selectedDestinationID = "wallet-\(report.wallet.id)"
                            useManualAddress = false
                            showCreateVaultPanel = false
                            let entries = MonitorEngine.buildWalletTransferAssets(
                                rt: rt, snapshot: liveSnapshot, tronFeeLimitSun: model.config.settings.tronFeeLimitSun
                            )
                            let dests = model.savedDestinations(for: rt.baseChain, excludingSource: rt.resolved.address)
                            step = .confirm
                            refreshAllFeeEstimates(rt: rt, entries: entries, destinations: dests)
                        } label: {
                            Label("确认可用，进入转入确认 →", systemImage: "checkmark.shield.fill")
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                    }
                } else {
                    HStack {
                        Spacer()
                        Button("重试生成与验证") {
                            runCreateAndVerifyVault(rt: rt)
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .disabled(isCreatingVault)
                    }
                }
            } else {
                Text("将生成全新的 12 词 BIP-39 收款冷钱包（默认禁止自动转出以防循环转账），并依次执行：")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    Text("1. 助记词与私钥独立派生一致性校验")
                    Text("2. Secp256k1 离线签名、验签与公钥恢复自检")
                    Text("3. 写入本地配置并从磁盘回读还原校验")
                    Text("4. 链上只读节点连通性与激活状态检查")
                }
                .font(.system(size: 11))
                .foregroundColor(.secondary)
                .padding(.leading, 4)

                AppTextField(placeholder: "冷钱包名称（可选，留空自动按链与时间命名）", text: $newVaultNameInput)

                HStack {
                    Spacer()
                    Button {
                        runCreateAndVerifyVault(rt: rt)
                    } label: {
                        if isCreatingVault {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("正在生成、保存并验证…")
                            }
                        } else {
                            Label("创建并开始验证", systemImage: "checkmark.shield.fill")
                        }
                    }
                    .buttonStyle(AppButtonStyle(.primary, size: .regular))
                    .disabled(isCreatingVault)
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.75)
        )
    }

    // MARK: - Step 3: Confirmation & Live Fee Preview

    private func step3Confirm(
        rt: WalletRuntime,
        entries: [WalletTransferAssetEntry],
        destinations: [SavedDestination]
    ) -> some View {
        let baseChain = rt.baseChain
        let plan = buildPlanItems(rt: rt, entries: entries)
        let targetAddr = currentTargetAddress(rt: rt, destinations: destinations)
        let targetDest = (!useManualAddress) ? destinations.first(where: { $0.id == selectedDestinationID }) : nil
        let targetTitle = targetDest?.label ?? "外部收款地址"
        let targetBadge = targetDest?.sourceBadge ?? "手动输入"

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if model.config.settings.sweepDryRun {
                    BannerCard(
                        style: .warning,
                        title: "DRY-RUN 模拟模式",
                        message: "当前设置开启了 dry-run，点击确认后仅完成签名与日志记录，不会真正广播上链。",
                        selectable: false
                    )
                }

                // Route card: From -> To
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("转出钱包")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(rt.displayName)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        Text(rt.resolved.address)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(.secondary)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 8) {
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
                        Image(systemName: "arrow.down.circle.fill")
                            .font(.system(size: 16))
                            .foregroundColor(.accentColor)
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 0.75)
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text("收款钱包")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            PillTag(text: targetBadge, color: (targetDest?.isVerified ?? false) ? .green : .accentColor)
                            Spacer()
                            Text(targetTitle)
                                .font(.system(size: 11.5, weight: .semibold))
                            CopyIconButton(textToCopy: targetAddr, help: "复制收款完整地址")
                            ExplorerLinkButton(
                                url: ExplorerURL.address(
                                    targetAddr,
                                    baseChain: baseChain,
                                    testnet: (liveSnapshot?.isTestnet ?? false) || model.config.settings.testnet,
                                    evmChainId: liveSnapshot?.chainId ?? model.effectiveEvmChainId
                                ),
                                help: "在区块浏览器中查看收款地址"
                            )
                        }
                        Text(targetAddr)
                            .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.primary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(13)
                .surfaceCard(cornerRadius: 11, fillOpacity: 0.84)

                // Ordered transfer items with live fee estimates
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("转出清单与执行顺序")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                        PillTag(text: "共 \(plan.count) 笔", color: .accentColor)
                        Spacer()
                        if isEstimatingFees {
                            HStack(spacing: 4) {
                                ProgressView().controlSize(.mini)
                                Text("估算费用中…")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                            }
                        }
                    }

                    ForEach(Array(plan.enumerated()), id: \.element.id) { idx, item in
                        let est = feeEstimates[item.asset.id]
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                PillTag(text: "第 \(idx + 1) 笔", color: item.asset.isNative ? .secondary : .accentColor)
                                ChainBadge(symbol: item.asset.symbol, chain: baseChain, size: 24)
                                Text(item.asset.symbol)
                                    .font(.system(size: 12.5, weight: .semibold))
                                Spacer()
                                Text(planAmountSummary(item))
                                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                                    .monospacedDigit()
                            }

                            if let est {
                                HStack {
                                    Text("预估费用：\(est.feeText)")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                    Spacer()
                                    if let ff = est.feeFiat {
                                        Text("≈ " + Format.fiat(ff, currency: est.fiatCurrency))
                                            .font(.system(size: 10.5, design: .rounded))
                                            .monospacedDigit()
                                            .foregroundColor(.secondary)
                                    }
                                }
                                if let net = est.netReceiveText {
                                    Text("预计实到：\(net)")
                                        .font(.system(size: 10.5, weight: .medium, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.primary.opacity(0.88))
                                }
                                if let note = est.detailNote {
                                    Text(note)
                                        .font(.system(size: 10))
                                        .foregroundColor(.secondary)
                                }
                            } else if !isEstimatingFees {
                                Text("暂未获取到链上实时费率（广播时将使用实时/安全默认费率）")
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                    }
                }

                if let res = tronResource, baseChain == .tron {
                    HStack(spacing: 12) {
                        Label("当前可用能量 \(res.energyAvailable) / \(res.energyLimit)", systemImage: "bolt.fill")
                            .foregroundColor(res.energyAvailable >= 65_000 ? .green : .orange)
                        Label("单笔可用带宽 \(res.singleTxBandwidthAvailable)", systemImage: "waveform.path")
                            .foregroundColor(.secondary)
                    }
                    .font(.system(size: 10.5, design: .rounded))
                    .monospacedDigit()
                }

                if let strandedWarn = strandedTokenWarning(entries: entries, selected: plan.map(\.asset), baseChain: baseChain) {
                    BannerCard(
                        style: .warning,
                        title: "留心燃料风险",
                        message: strandedWarn,
                        selectable: false
                    )
                }

                if !model.config.settings.sweepDryRun {
                    BannerCard(
                        style: .warning,
                        title: "请核对收款地址与金额",
                        message: "区块链交易一旦广播不可撤回。点击下方「确认立即转入」后将按顺序依次签名并广播。",
                        selectable: false
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    // MARK: - Step 4: Execution Progress & Outcome (Frozen Metadata)

    private func step4ExecuteFrozen() -> some View {
        let baseChain = executedBaseChain
        let successCount = executionPlan.filter { executionResults[$0.id]?.succeeded == true }.count
        let failCount = executionPlan.filter { executionResults[$0.id]?.error != nil }.count
        let targetAddr = executedTargetAddress

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if executionFinished {
                    if failCount == 0 && successCount > 0 {
                        BannerCard(
                            style: .success,
                            title: executedDryRun ? "模拟转出全部完成（未广播）" : "转出已全部广播至链上",
                            message: "共完成 \(successCount) 笔转出 → \(targetAddr)",
                            selectable: true
                        )
                    } else if successCount > 0 {
                        BannerCard(
                            style: .warning,
                            title: "部分转出成功（成功 \(successCount) 笔，失败 \(failCount) 笔）",
                            message: "请查看下方每笔明细与错误原因。",
                            selectable: false
                        )
                    } else {
                        BannerCard(
                            style: .error,
                            title: "转出未能完成",
                            message: "请检查下方具体错误原因（余额、手续费或网络）。",
                            selectable: false
                        )
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("正在按安全顺序依次签名并发送交易，请勿关闭窗口…")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color.accentColor.opacity(0.08))
                    )
                }

                ForEach(Array(executionPlan.enumerated()), id: \.element.id) { idx, item in
                    let res = executionResults[item.id]
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            if let res {
                                Image(systemName: res.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                    .font(.system(size: 14))
                                    .foregroundColor(res.succeeded ? .green : .red)
                            } else {
                                ProgressView().controlSize(.mini)
                            }
                            PillTag(text: "第 \(idx + 1) 笔", color: .secondary)
                            Text(item.asset.symbol)
                                .font(.system(size: 12.5, weight: .semibold))
                            Spacer()
                            Text(res?.outcome?.sentAmountText ?? planAmountSummary(item))
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .monospacedDigit()
                        }

                        if let outcome = res?.outcome {
                            HStack(spacing: 4) {
                                Text(outcome.dryRun ? "模拟标记：" : "txid：")
                                    .font(.system(size: 10.5))
                                    .foregroundColor(.secondary)
                                Text(outcome.txid)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                Spacer()
                                CopyIconButton(textToCopy: outcome.txid, help: "复制交易哈希")
                                if !outcome.dryRun {
                                    ExplorerLinkButton(
                                        url: ExplorerURL.transaction(
                                            outcome.txid,
                                            baseChain: baseChain,
                                            testnet: executedTestnet,
                                            evmChainId: executedEvmChainId,
                                            isDryRun: outcome.dryRun
                                        ),
                                        help: "在区块浏览器中查看该交易"
                                    )
                                }
                            }
                        } else if let err = res?.error {
                            Text(err)
                                .font(.system(size: 11))
                                .foregroundColor(.red)
                                .textSelection(.enabled)
                        } else {
                            Text("正在处理…")
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
    }

    // MARK: - Footer Navigation

    private func wizardFooter(
        rt: WalletRuntime,
        entries: [WalletTransferAssetEntry],
        destinations: [SavedDestination]
    ) -> some View {
        SheetFooter {
            switch step {
            case .selectAssets:
                let check = validateStep1(entries: entries)
                if let err = check.error {
                    HStack(spacing: 5) {
                        Image(systemName: "info.circle.fill").foregroundColor(.secondary).font(.system(size: 11))
                        Text(err).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
                    }
                }
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button("下一步：选择收款钱包") {
                    queryTask?.cancel()
                    isRequerying = false
                    let validIDs = Set(entries.filter { $0.eligibility.isAvailable }.map(\.asset.id))
                    selectedAssetIDs = selectedAssetIDs.intersection(validIDs)
                    if !selectedAssetIDs.contains("native") {
                        btcExcessReserveSats = nil
                    }
                    step = .selectTarget
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .disabled(!check.ok)

            case .selectTarget:
                Button("上一步") {
                    showCreateVaultPanel = false
                    vaultReport = nil
                    let validIDs = Set(entries.filter { $0.eligibility.isAvailable }.map(\.asset.id))
                    selectedAssetIDs = selectedAssetIDs.intersection(validIDs)
                    if !selectedAssetIDs.contains("native") {
                        btcExcessReserveSats = nil
                    }
                    step = .selectAssets
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                .disabled(isCreatingVault)

                Spacer()

                Button("取消") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                    .disabled(isCreatingVault)

                if !showCreateVaultPanel {
                    let target = currentTargetAddress(rt: rt, destinations: destinations)
                    let v = MonitorEngine.validateRecipient(
                        target,
                        baseChain: rt.baseChain,
                        sourceAddress: rt.resolved.address,
                        testnet: model.config.settings.testnet
                    )
                    let targetOK = v.isValid && !v.isSelfTransfer
                    Button("下一步：确认转入") {
                        step = .confirm
                        refreshAllFeeEstimates(rt: rt, entries: entries, destinations: destinations)
                    }
                    .buttonStyle(AppButtonStyle(.primary, size: .regular))
                    .disabled(!targetOK)
                }

            case .confirm:
                let currentPlan = buildPlanItems(rt: rt, entries: entries)
                let step1Check = validateStep1(entries: entries)
                let planComplete = !currentPlan.isEmpty
                    && currentPlan.count == selectedAssetIDs.count
                    && step1Check.ok
                let targetAddr = currentTargetAddress(rt: rt, destinations: destinations)
                let targetCheck = MonitorEngine.validateRecipient(
                    targetAddr,
                    baseChain: rt.baseChain,
                    sourceAddress: rt.resolved.address,
                    testnet: model.config.settings.testnet
                )
                let canConfirm = planComplete && targetCheck.isValid && !targetCheck.isSelfTransfer && !executionStarted
                Button("上一步") {
                    estimateTask?.cancel()
                    estimateToken += 1
                    isEstimatingFees = false
                    step = .selectTarget
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                .disabled(executionStarted)
                if !planComplete {
                    Text(step1Check.error ?? "所选币种余额已变化或不可转，请返回第 1 步重新选择")
                        .font(.system(size: 10.5))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                } else if !targetCheck.isValid || targetCheck.isSelfTransfer {
                    Text(targetCheck.isSelfTransfer ? "收款地址不能为当前源钱包，请返回第 2 步重选" : "收款目标已失效或被删除，请返回第 2 步重新选择")
                        .font(.system(size: 10.5))
                        .foregroundColor(.orange)
                        .lineLimit(1)
                }
                Spacer()
                Button("取消") {
                    estimateTask?.cancel()
                    estimateToken += 1
                    isEstimatingFees = false
                    dismiss()
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                .keyboardShortcut(.cancelAction)
                .disabled(executionStarted)

                Button {
                    startExecution(rt: rt, entries: entries, destinations: destinations)
                } label: {
                    Text(model.config.settings.sweepDryRun ? "确认执行模拟转入" : "确认立即转入")
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular, accent: model.config.settings.sweepDryRun ? .orange : .accentColor))
                .disabled(!canConfirm)

            case .execute:
                Spacer()
                Button(executionFinished ? "完成" : "发送中…") {
                    dismiss()
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .disabled(!executionFinished)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: - Helpers & Actions

    private func isSendAll(for assetID: String) -> Bool {
        sendAllByAsset[assetID] ?? true
    }

    private func orderedSelectedAssets(from entries: [WalletTransferAssetEntry]) -> [TransferAsset] {
        let picked = entries.filter { $0.eligibility.isAvailable && selectedAssetIDs.contains($0.asset.id) }.map(\.asset)
        return MonitorEngine.orderedForTransfer(
            picked,
            isNative: { $0.isNative },
            value: { a in a.priceCNY.map { a.balanceDisplay * $0 } }
        )
    }

    private func parseAmount(for asset: TransferAsset) -> (mode: TransferAmountMode?, error: String?, estimatedFiat: Double?) {
        if isSendAll(for: asset.id) {
            if asset.baseChain == .btc && asset.isNative, let btcRes = btcExcessReserveSats, !btcRes.isZero {
                let excessDisplay = asset.balanceRaw > btcRes ? asset.balanceRaw.subtracting(btcRes).toDouble(decimals: 8) : 0
                return (.all, nil, asset.priceCNY.map { excessDisplay * $0 })
            }
            if let nativeRes = parseNativeGasReserveRaw(for: asset) {
                let sendableDisplay = asset.balanceRaw > nativeRes
                    ? asset.balanceRaw.subtracting(nativeRes).toDouble(decimals: asset.decimals)
                    : 0
                return (.all, nil, asset.priceCNY.map { sendableDisplay * $0 })
            }
            return (.all, nil, asset.priceCNY.map { asset.balanceDisplay * $0 })
        }
        let trimmed = (amountTextByAsset[asset.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (nil, "请输入 \(asset.symbol) 转出金额", nil)
        }
        guard let raw = U256(decimalString: trimmed, decimals: asset.decimals), !raw.isZero else {
            return (nil, "\(asset.symbol) 金额格式无效或超出 \(asset.decimals) 位小数精度", nil)
        }
        if raw > asset.balanceRaw {
            return (nil, "\(asset.symbol) 超过可用余额", nil)
        }
        if asset.baseChain == .btc && asset.isNative && raw < U256(546) {
            return (nil, "BTC 转账金额不能低于 546 sat", nil)
        }
        let estDisplay = raw.toDouble(decimals: asset.decimals)
        return (.exact(raw), nil, asset.priceCNY.map { estDisplay * $0 })
    }

    private func parseNativeGasReserveRaw(for asset: TransferAsset) -> U256? {
        guard asset.isNative && (asset.baseChain == .eth || asset.baseChain == .tron) else { return nil }
        guard isSendAll(for: asset.id) else { return nil }
        let trimmed = nativeGasReserveInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let raw = U256(decimalString: trimmed, decimals: asset.decimals), !raw.isZero else { return nil }
        return raw
    }

    private func nativeGasReserveError(for asset: TransferAsset) -> String? {
        guard asset.isNative && (asset.baseChain == .eth || asset.baseChain == .tron) && isSendAll(for: asset.id) else {
            return nil
        }
        let trimmed = nativeGasReserveInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let raw = U256(decimalString: trimmed, decimals: asset.decimals) else {
            return "保底 Gas 留存必须是大于等于 0 且不超过 \(asset.decimals) 位小数的有效数字"
        }
        guard !raw.isZero else { return nil }
        if raw >= asset.balanceRaw {
            return "保底留存不能大于或等于当前可用余额（\(asset.balanceText)）"
        }
        return nil
    }

    private func strandedTokenWarning(
        entries: [WalletTransferAssetEntry],
        selected: [TransferAsset],
        baseChain: Chain
    ) -> String? {
        guard baseChain == .eth || baseChain == .tron else { return nil }
        guard let nativeAsset = selected.first(where: \.isNative),
              isSendAll(for: nativeAsset.id),
              parseNativeGasReserveRaw(for: nativeAsset) == nil else {
            return nil
        }
        let selectedIDs = Set(selected.map(\.id))
        let leftoverTokens = entries
            .map(\.asset)
            .filter { !$0.isNative && $0.isKnown && !$0.balanceRaw.isZero && !selectedIDs.contains($0.id) }
        guard !leftoverTokens.isEmpty else { return nil }
        let syms = leftoverTokens.map(\.symbol).joined(separator: "、")
        return "该地址还持有未勾选转出的代币（\(syms)）。若不设置保底 Gas 而全部转空 \(nativeAsset.symbol)，剩余代币可能因缺少燃料无法转出；建议同时勾选代币（将自动先转代币后转原生币）或填写保底留存。"
    }

    private func validateStep1(entries: [WalletTransferAssetEntry]) -> (ok: Bool, error: String?) {
        let selected = orderedSelectedAssets(from: entries)
        guard !selected.isEmpty else {
            return (false, "请至少勾选 1 个可转出币种")
        }
        for asset in selected {
            let check = parseAmount(for: asset)
            if check.mode == nil {
                return (false, check.error ?? "请填写有效的转出金额")
            }
            if asset.isNative, let resErr = nativeGasReserveError(for: asset) {
                return (false, resErr)
            }
            if asset.baseChain == .btc && asset.isNative && isSendAll(for: asset.id),
               let btcRes = btcExcessReserveSats, !btcRes.isZero {
                guard asset.balanceRaw > btcRes,
                      asset.balanceRaw.subtracting(btcRes) >= U256(TxService.btcDustSats) else {
                    return (false, "BTC 可转超额部分不足（需高于保留阈值与 546 sat 粉尘下限）")
                }
            }
        }
        return (true, nil)
    }

    private func buildPlanItems(rt: WalletRuntime, entries: [WalletTransferAssetEntry]) -> [BatchTransferPlanItem] {
        orderedSelectedAssets(from: entries).compactMap { asset in
            guard let mode = parseAmount(for: asset).mode else { return nil }
            if asset.isNative, nativeGasReserveError(for: asset) != nil { return nil }
            let reserve = parseNativeGasReserveRaw(for: asset)
            let btcReserve: U256? = (asset.baseChain == .btc && asset.isNative && isSendAll(for: asset.id))
                ? btcExcessReserveSats
                : nil
            if let btcRes = btcReserve, !btcRes.isZero {
                guard asset.balanceRaw > btcRes,
                      asset.balanceRaw.subtracting(btcRes) >= U256(TxService.btcDustSats) else {
                    return nil
                }
            }
            return BatchTransferPlanItem(asset: asset, mode: mode, nativeGasReserveRaw: reserve, btcExcessReserveSats: btcReserve)
        }
    }

    private func planAmountSummary(_ item: BatchTransferPlanItem) -> String {
        switch item.mode {
        case .all:
            if let btcRes = item.btcExcessReserveSats, !btcRes.isZero {
                let resText = Self.formatExactDecimal(btcRes, decimals: 8)
                return "超额转出（保留 \(resText) BTC）"
            }
            if let res = item.nativeGasReserveRaw, !res.isZero {
                let resText = String(format: "%.6g", res.toDouble(decimals: item.asset.decimals))
                return "全部（保留 \(resText) \(item.asset.symbol)）"
            }
            return "全部（\(item.asset.balanceText)）"
        case .exact(let raw):
            return String(format: "%.8g %@", raw.toDouble(decimals: item.asset.decimals), item.asset.symbol)
        }
    }

    private func currentTargetAddress(rt: WalletRuntime, destinations: [SavedDestination]) -> String {
        if useManualAddress {
            return manualAddressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let id = selectedDestinationID,
           let dest = destinations.first(where: { $0.id == id }) {
            return dest.address
        }
        return ""
    }

    private func addressesMatch(_ a: String, _ b: String, baseChain: Chain) -> Bool {
        let ta = a.trimmingCharacters(in: .whitespacesAndNewlines)
        let tb = b.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !ta.isEmpty && !tb.isEmpty else { return false }
        return TokenCatalog.canonicalAddressKey(ta, baseChain: baseChain) == TokenCatalog.canonicalAddressKey(tb, baseChain: baseChain)
    }

    private func recipientPlaceholder(for baseChain: Chain) -> String {
        switch baseChain {
        case .btc: return model.config.settings.testnet ? "tb1… / m… / n… / 2…" : "bc1… / 1… / 3…"
        case .eth: return "0x…"
        case .tron: return "T… 或 41… hex"
        default: return "输入收款地址"
        }
    }

    private func beginCreateVaultFlow() {
        newVaultNameInput = ""
        vaultReport = nil
        showCreateVaultPanel = true
    }

    private func runCreateAndVerifyVault(rt: WalletRuntime) {
        guard !isCreatingVault else { return }
        isCreatingVault = true
        vaultReport = nil
        let chain = rt.baseChain
        let name = newVaultNameInput
        let srcID = rt.id
        createVaultTask?.cancel()
        createVaultTask = Task {
            let report = await model.createAndVerifyVaultWallet(
                baseChain: chain,
                name: name.isEmpty ? nil : name,
                forSourceWalletID: srcID
            )
            guard !Task.isCancelled else { return }
            isCreatingVault = false
            vaultReport = report
        }
    }

    private func requeryAddress(rt: WalletRuntime) {
        let address = rt.resolved.address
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
                guard !Task.isCancelled, step == .selectAssets else { return }
                isRequerying = false
                liveSnapshot = res
                if let rt = runtime {
                    let refreshed = MonitorEngine.buildWalletTransferAssets(
                        rt: rt, snapshot: res, tronFeeLimitSun: model.config.settings.tronFeeLimitSun
                    )
                    let validIDs = Set(refreshed.filter { $0.eligibility.isAvailable }.map(\.asset.id))
                    selectedAssetIDs = selectedAssetIDs.intersection(validIDs)
                }
            } catch {
                guard !Task.isCancelled, step == .selectAssets else { return }
                isRequerying = false
                queryError = error.localizedDescription
            }
        }
    }

    private func refreshAllFeeEstimates(
        rt: WalletRuntime,
        entries: [WalletTransferAssetEntry],
        destinations: [SavedDestination]
    ) {
        estimateTask?.cancel()
        estimateToken += 1
        let myToken = estimateToken
        let plan = buildPlanItems(rt: rt, entries: entries)
        let target = currentTargetAddress(rt: rt, destinations: destinations)
        feeEstimates = [:]
        isEstimatingFees = true
        estimateTask = Task {
            for item in plan {
                guard !Task.isCancelled, myToken == estimateToken else { return }
                let est = await model.engine.estimateTransferFee(
                    walletID: rt.id,
                    asset: item.asset,
                    amountMode: item.mode,
                    recipient: target.isEmpty ? nil : target,
                    nativeGasReserveRaw: item.nativeGasReserveRaw ?? .zero,
                    btcExcessReserveSats: item.btcExcessReserveSats ?? .zero
                )
                guard !Task.isCancelled, myToken == estimateToken else { return }
                if let est {
                    feeEstimates[item.asset.id] = est
                    if let r = est.tronResource {
                        tronResource = r
                    }
                }
            }
            guard !Task.isCancelled, myToken == estimateToken else { return }
            isEstimatingFees = false
        }
    }

    private func startExecution(
        rt: WalletRuntime,
        entries: [WalletTransferAssetEntry],
        destinations: [SavedDestination]
    ) {
        guard step == .confirm && !executionStarted else { return }
        estimateTask?.cancel()
        estimateToken += 1
        isEstimatingFees = false
        let plan = buildPlanItems(rt: rt, entries: entries)
        let step1Check = validateStep1(entries: entries)
        let planComplete = !plan.isEmpty && plan.count == selectedAssetIDs.count && step1Check.ok
        let target = currentTargetAddress(rt: rt, destinations: destinations)
        let targetCheck = MonitorEngine.validateRecipient(
            target,
            baseChain: rt.baseChain,
            sourceAddress: rt.resolved.address,
            testnet: model.config.settings.testnet
        )
        guard planComplete, targetCheck.isValid, !targetCheck.isSelfTransfer else { return }

        executionStarted = true
        let shouldSaveDefaultTarget = saveAsDefaultTarget && !rt.config.isVault
        let dryRun = model.config.settings.sweepDryRun
        let confirmedProviders = model.config.providers
        let confirmedTestnet = model.config.settings.testnet
        executedTargetAddress = target
        executedDryRun = dryRun
        executedBaseChain = rt.baseChain
        executedDisplayName = rt.displayName
        executedTestnet = (liveSnapshot?.isTestnet ?? false) || confirmedTestnet
        executedEvmChainId = liveSnapshot?.chainId ?? model.effectiveEvmChainId
        executionPlan = plan
        executionResults = [:]
        executionFinished = false
        step = .execute

        Task {
            let results = await model.engine.manualTransferBatch(
                walletID: rt.id,
                items: plan,
                recipient: target,
                expectedDryRun: dryRun,
                expectedAddress: rt.resolved.address,
                expectedChain: rt.config.chain,
                expectedContractKey: rt.primaryContractKey,
                expectedDecimals: rt.decimals,
                expectedProviders: confirmedProviders,
                expectedTestnet: confirmedTestnet
            ) { _, itemResult in
                executionResults[itemResult.id] = itemResult
            }
            for r in results {
                executionResults[r.id] = r
            }
            executionFinished = true
            // Persist default target ONLY after a real (non-dryRun) transfer succeeds,
            // preserving dry-run side-effect isolation and avoiding any pre-lock race
            // with Phase 2 auto-transfer before manualTransferBatch acquires locks.
            let anyRealSuccess = !dryRun && results.contains(where: { $0.succeeded && $0.outcome?.dryRun == false })
            if anyRealSuccess {
                if shouldSaveDefaultTarget,
                   let liveRT = runtime,
                   !liveRT.config.isVault,
                   liveRT.baseChain == rt.baseChain,
                   !addressesMatch(target, liveRT.config.targetAddress, baseChain: liveRT.baseChain) {
                    let check = MonitorEngine.validateRecipient(
                        target,
                        baseChain: liveRT.baseChain,
                        sourceAddress: liveRT.resolved.address,
                        testnet: model.config.settings.testnet
                    )
                    if check.isValid && !check.isSelfTransfer {
                        model.setWalletTarget(walletID: liveRT.id, targetAddress: target)
                    }
                }
                model.engine.scheduleDelayedRefresh(seconds: 2)
            }
        }
    }
}
