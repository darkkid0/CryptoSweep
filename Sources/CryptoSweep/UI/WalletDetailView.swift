import SwiftUI
import AppKit

// MARK: - Wallet detail sheet

struct WalletDetailView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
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
        let _ = localeState.revision
        VStack(spacing: 0) {
            if let rt = runtime {
                let holdings = buildHoldings(for: rt)
                detailPanel(rt: rt, holdings: holdings)
            } else {
                SheetHeader(icon: "wallet.pass", tint: .secondary, title: L("detail.title"))
                Text(L("detail.not_found"))
                    .font(.system(size: 13))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                SheetFooter {
                    Spacer()
                    Button(L("common.close")) { dismiss() }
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
            ? (holdings.first?.eligibility.reason ?? L("detail.no_transferable"))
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
                        Text(L("lookup.querying"))
                    }
                } else {
                    Label(L("detail.requery"), systemImage: "arrow.clockwise")
                }
            }
            .buttonStyle(AppButtonStyle(.secondary, size: .compact))
            .disabled(isRequerying)
            .help(L("detail.requery_help"))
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
                                    PillTag(text: rt.config.verifiedLocally ? L("common.verified_vault") : L("common.cold_vault"), color: rt.config.verifiedLocally ? .green : .indigo)
                                }
                                if liveSnapshot != nil {
                                    PillTag(text: L("detail.live_snapshot"), color: .green)
                                }
                                if isTestnet {
                                    PillTag(text: L("common.testnet"), color: .orange)
                                }
                            }
                            let isUnactivated = (liveSnapshot?.isActivated == false)
                            if !rt.config.enabled || !rt.resolved.canSweep || isUnactivated {
                                HStack(spacing: 6) {
                                    if !rt.config.enabled {
                                        PillTag(text: L("common.disabled"), color: .secondary)
                                    } else if !rt.resolved.canSweep {
                                        PillTag(text: L("common.query_only"), color: .secondary)
                                    }
                                    if isUnactivated {
                                        PillTag(text: L("common.unactivated"), color: .orange)
                                    }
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
                            Text(L("detail.full_address"))
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            if !rt.resolved.address.isEmpty {
                                CopyIconButton(textToCopy: rt.resolved.address, help: L("lookup.copy_full_help"))
                                ExplorerLinkButton(
                                    url: ExplorerURL.address(
                                        rt.resolved.address,
                                        baseChain: baseChain,
                                        testnet: isTestnet,
                                        evmChainId: activeEvmChainId
                                    ),
                                    help: L("lookup.view_addr_help")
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
                                    Text(L("detail.energy", res.energyAvailable, res.energyLimit))
                                        .font(.system(size: 11, weight: .medium, design: .rounded))
                                        .monospacedDigit()
                                }
                                HStack(spacing: 5) {
                                    Image(systemName: "waveform.path")
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.accentColor)
                                    Text(L("detail.bandwidth", res.singleTxBandwidthAvailable))
                                        .font(.system(size: 11, design: .rounded))
                                        .monospacedDigit()
                                }
                                Spacer()
                                if res.energyAvailable >= 65_000 {
                                    PillTag(text: L("detail.energy_ok"), color: .green)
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
                            Text(L("detail.total_known", displayFiat.rawValue))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.secondary)
                            Text(unpriced.isEmpty
                                 ? L("detail.recognized_count", holdings.count)
                                 : L("detail.recognized_and_unpriced", holdings.count, unpriced.count))
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary.opacity(0.85))
                        }
                        Spacer()
                        Text(isTestnet ? L("lookup.testnet_no_value") : Format.fiat(totalFiat, currency: displayFiat))
                            .font(.system(size: isTestnet ? 14 : 26, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(isTestnet ? .secondary : .primary)
                    }
                }
                .padding(14)
                .surfaceCard(cornerRadius: 12, fillOpacity: 0.85)

                if let err = rt.lastError, liveSnapshot == nil {
                    BannerCard(style: .error, title: L("detail.recent_error"), message: err)
                }
                if let queryError {
                    BannerCard(style: .error, title: L("detail.requery_failed"), message: queryError)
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
                        Text(L("detail.all_holdings"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.secondary)
                        PillTag(text: "\(holdings.count)", color: .secondary)
                        Spacer()
                        if !isTestnet && totalFiat > 0 {
                            Text(L("detail.sort_desc"))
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
                            Text(L("detail.unpriced_title"))
                                .font(.system(size: 12, weight: .semibold))
                            PillTag(text: "\(unpriced.count)", color: .orange)
                            Spacer()
                            Text(L("detail.unpriced_excluded"))
                                .font(.system(size: 10))
                                .foregroundColor(.orange)
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 10)
                        .padding(.bottom, 4)

                        Text(L("detail.unpriced_warn"))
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
                                        PillTag(text: L("detail.unknown_contract"), color: .orange)
                                    }
                                    Text(item.amountText)
                                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.primary.opacity(0.88))
                                    Spacer()
                                    Text(L("detail.no_valuation"))
                                        .font(.system(size: 10.5))
                                        .foregroundColor(.secondary)
                                    Button(L("wallet.transfer")) {}
                                        .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                                        .disabled(true)
                                        .help(L("detail.unpriced_disabled_help"))
                                }
                                HStack(alignment: .top, spacing: 4) {
                                    Text(L("common.contract"))
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundColor(.secondary)
                                        .padding(.top, 1)
                                    Text(item.contract)
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundColor(.secondary)
                                        .textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: 4)
                                    CopyIconButton(textToCopy: item.contract, help: L("detail.copy_contract_help"))
                                    ExplorerLinkButton(
                                        url: ExplorerURL.contract(item.contract, baseChain: baseChain, testnet: isTestnet, evmChainId: activeEvmChainId),
                                        help: L("detail.view_contract_help")
                                    )
                                }
                                Text(L("detail.unpriced_reason"))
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
                Label(L("wallet.edit_help"), systemImage: "pencil")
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
                Label(L("detail.transfer_assets_btn"), systemImage: "paperplane.fill")
            }
            .buttonStyle(AppButtonStyle(.primary, size: .regular))
            .disabled(transferableHoldings.isEmpty)
            .help(footerDisableReason ?? L("detail.transfer_assets_help"))

            Button(L("common.close")) {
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
                            PillTag(text: L("common.primary_monitor"), color: .accentColor)
                        }
                        PillTag(text: item.typeLabel, color: item.asset.isNative ? baseStyle.color : .secondary)
                    }
                    HStack(spacing: 6) {
                        if !isTestnet, let price = item.priceCNY {
                            Text(L("common.unit_price") + Format.unitPrice(price, currency: displayFiat))
                                .font(.system(size: 10.5, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.secondary)
                        }
                        if let share {
                            Text(L("detail.share_pct", String(format: "%.1f", share * 100)))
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
                        Text(L("common.no_price"))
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
                    Text(L("common.contract"))
                        .font(.system(size: 10, weight: .medium))
                        .foregroundColor(.secondary)
                        .padding(.top, 1)
                    Text(item.contract)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    CopyIconButton(textToCopy: item.contract, help: L("detail.copy_contract_help"))
                    ExplorerLinkButton(
                        url: ExplorerURL.contract(
                            item.contract,
                            baseChain: baseChain,
                            testnet: isTestnet,
                            evmChainId: liveSnapshot?.chainId ?? model.effectiveEvmChainId
                        ),
                        help: L("detail.view_contract_help")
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
                        Text(L("detail.can_transfer_hint"))
                            .font(.system(size: 10))
                            .foregroundColor(.secondary.opacity(0.75))
                    }
                    Spacer(minLength: 8)
                    Button {
                        queryTask?.cancel()
                        onTransfer(item.asset.id, liveSnapshot)
                    } label: {
                        Label(L("wallet.transfer"), systemImage: "paperplane")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                    .help(L("detail.transfer_symbol_help", item.symbol))
                case .unavailable(let reason):
                    Image(systemName: "info.circle")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Text(L("detail.cannot_transfer_reason", reason))
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    Button {} label: {
                        Label(L("wallet.transfer"), systemImage: "paperplane")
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
                Text(L("detail.auto_config_title"))
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(.secondary)
                PillTag(
                    text: isPaused ? L("detail.status_paused") : (readiness.isReady ? L("detail.status_ready") : L("detail.status_incomplete")),
                    color: isPaused ? .orange : (readiness.isReady ? .green : .orange)
                )
                Spacer()
                Text(rt.config.sweepMode == .all ? L("common.all_transfer") : L("detail.mode_excess_desc"))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            if rt.config.threshold > 0 {
                HStack {
                    Text(L("detail.threshold_label"))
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
                    Text(L("detail.gas_reserve_label"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                    Spacer()
                    Text("\(String(format: "%.6g", rt.config.nativeGasReserve)) \(rt.displaySymbol)")
                        .font(.system(size: 11, design: .rounded))
                        .monospacedDigit()
                }
            }

            if rt.config.includeExtraTokensOnAutoTransfer && (rt.config.chain == .eth || rt.config.chain == .tron) {
                Text(L("detail.include_tokens_note"))
                    .font(.system(size: 10.5))
                    .foregroundColor(.secondary)
            }

            if !target.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Text(L("detail.target_label"))
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        if let label = readiness.resolvedTargetLabel {
                            PillTag(text: label, color: .accentColor)
                        }
                        Spacer()
                        CopyIconButton(textToCopy: target, help: L("detail.copy_target_help"))
                        ExplorerLinkButton(
                            url: ExplorerURL.address(
                                target,
                                baseChain: rt.baseChain,
                                testnet: isTestnet,
                                evmChainId: liveSnapshot?.chainId ?? model.effectiveEvmChainId
                            ),
                            help: L("detail.view_target_help")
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
                Text(L("detail.paused_prefix", paused))
                    .font(.system(size: 10.5))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !readiness.issues.isEmpty {
                Text(L("detail.not_ready_prefix", readiness.issues.joined(separator: "; ")))
                    .font(.system(size: 10.5))
                    .foregroundColor(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            let extraWarnings = readiness.warnings.filter { $0 != rt.config.autoTransferPausedReason }
            if !extraWarnings.isEmpty {
                Text(L("detail.hint_prefix", extraWarnings.joined(separator: "; ")))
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
                typeLabel: asset.isNative ? L("common.native") : tokenTypeLabel,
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
        if rt.pendingAutoTransferApproval { return L("wallet.status_pending_full") }
        switch rt.status {
        case .error: return L("wallet.status_error")
        case .queryOnly: return L("wallet.status_query_only_full")
        case .disabled: return L("wallet.status_disabled")
        case .ready: return L("wallet.status_threshold") + (rt.config.sweepEnabled ? "" : L("wallet.status_threshold_auto_off_suffix"))
        case .sweeping: return L("wallet.status_transferring")
        case .idle: return L("detail.status_normal")
        }
    }
}
