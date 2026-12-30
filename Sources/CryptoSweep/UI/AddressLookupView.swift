import SwiftUI
import AppKit

// MARK: - Direct address balance lookup

struct AddressLookupView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    let onAddToMonitor: (WalletConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var addressInput = ""
    @State private var isLoading = false
    @State private var result: AddressLookupResult?
    @State private var errorMessage: String?
    @State private var showUnpriced = false
    @State private var lookupTask: Task<Void, Never>?
    @State private var lookupToken = 0
    @FocusState private var searchFocused: Bool

    var body: some View {
        let _ = localeState.revision
        VStack(spacing: 0) {
            SheetHeader(
                icon: "magnifyingglass.circle.fill",
                tint: .accentColor,
                title: L("lookup.title"),
                subtitle: L("lookup.subtitle", model.fiatCurrency.rawValue)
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
                        TextField(L("lookup.placeholder"), text: $addressInput)
                            .font(.system(size: 12.5, design: .monospaced))
                            .textFieldStyle(.plain)
                            .focused($searchFocused)
                            .onSubmit {
                                if !isLoading { startLookup() }
                            }
                        if !addressInput.isEmpty {
                            Button {
                                lookupTask?.cancel()
                                isLoading = false
                                addressInput = ""
                                result = nil
                                errorMessage = nil
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.plain)
                            .help(L("lookup.clear_help"))
                        }
                    }
                    .appInputChrome(focused: searchFocused, height: 30)
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .onTapGesture {
                        if !searchFocused { searchFocused = true }
                    }

                    Button {
                        pasteAndLookup()
                    } label: {
                        Label(L("common.paste"), systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))

                    Button {
                        startLookup()
                    } label: {
                        if isLoading {
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini)
                                Text(L("lookup.querying"))
                            }
                        } else {
                            Text(L("lookup.query"))
                        }
                    }
                    .buttonStyle(AppButtonStyle(.primary, size: .regular))
                    .disabled(isLoading || addressInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if !model.recentLookupAddresses.isEmpty && result == nil && !isLoading {
                    HStack(spacing: 6) {
                        Text(L("lookup.recent"))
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
                                    }
                                    .buttonStyle(AppButtonStyle(.secondary, size: .mini))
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
                        Text(L("lookup.loading_msg", model.fiatCurrency.rawValue))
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
                            Text(L("lookup.empty_title"))
                                .font(.system(size: 13.5, weight: .semibold))
                            Text(L("lookup.empty_sub", model.fiatCurrency.rawValue))
                                .font(.system(size: 11.5))
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        Text(L("lookup.privacy_note"))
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
            .background(Color(nsColor: .windowBackgroundColor))

            SheetFooter {
                if let res = result, !model.isLocked {
                    Button {
                        lookupTask?.cancel()
                        onAddToMonitor(res.suggestedMonitorWallet)
                    } label: {
                        Label(L("lookup.add_to_monitor"), systemImage: "plus.circle.fill")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                }
                Spacer()
                Button(L("common.close")) {
                    lookupTask?.cancel()
                    dismiss()
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                .keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 540)
        .frame(minHeight: 420, maxHeight: 660)
        .onChange(of: model.isLocked) { locked in
            if locked {
                lookupTask?.cancel()
                lookupToken += 1
                isLoading = false
                addressInput = ""
                result = nil
                errorMessage = nil
                showUnpriced = false
            }
        }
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
                                    PillTag(text: L("common.unactivated"), color: .orange)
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
                                CopyIconButton(textToCopy: res.address, help: L("lookup.copy_full_help"))
                                ExplorerLinkButton(
                                    url: ExplorerURL.address(
                                        res.address,
                                        baseChain: res.baseChain,
                                        testnet: res.isTestnet,
                                        evmChainId: res.chainId ?? model.config.providers.ethChainId
                                    ),
                                    help: L("lookup.view_addr_help")
                                )
                            }
                        }
                    }

                    Divider()

                    HStack(alignment: .firstTextBaseline) {
                        Text(L("lookup.total_known", res.fiat.rawValue))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(res.isTestnet ? L("lookup.testnet_no_value") : Format.fiat(res.totalCNY, currency: res.fiat))
                            .font(.system(size: res.isTestnet ? 14 : 24, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundColor(res.isTestnet ? .secondary : .primary)
                    }
                }
                .padding(14)
                .surfaceCard(cornerRadius: 12, fillOpacity: 0.85)

                if let warning = res.priceWarning {
                    BannerCard(style: .warning, message: warning)
                }
                if let note = res.note {
                    BannerCard(style: .info, message: note)
                }

                // Holdings table card
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text(L("lookup.holdings_title"))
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
                                        text: h.id == "native" ? L("common.native") : (res.baseChain == .tron ? "TRC20" : "ERC20"),
                                        color: h.id == "native" ? baseStyle.color : .secondary
                                    )
                                }
                                if let unitPrice = h.priceCNY {
                                    Text(L("common.unit_price") + Format.unitPrice(unitPrice, currency: res.fiat))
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
                                    Text("≈ " + Format.fiat(v, currency: res.fiat))
                                        .font(.system(size: 11, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.secondary)
                                } else if !res.isTestnet {
                                    Text(L("common.no_price"))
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
                .surfaceCard(cornerRadius: 11, fillOpacity: 0.78)

                // Unpriced / unknown tokens card
                if !res.unpricedItems.isEmpty {
                    DisclosureGroup(isExpanded: $showUnpriced) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L("lookup.unpriced_warning"))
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
                            Text(L("lookup.unpriced_group", res.unpricedItems.count))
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
            errorMessage = L("common.clipboard_empty")
            return
        }
        addressInput = str
        startLookup()
    }

    private func startLookup() {
        let trimmed = addressInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = L("lookup.err_empty")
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

        let startedLocked = model.isLocked
        let providers = model.config.providers
        let priceService = model.engine.priceService
        let activeFiat = model.fiatCurrency
        let isTestnet = model.config.settings.testnet
        lookupTask = Task {
            do {
                let res = try await AddressLookupService.lookup(
                    rawAddress: trimmed,
                    providers: providers,
                    priceService: priceService,
                    fiat: activeFiat,
                    testnet: isTestnet
                )
                guard !Task.isCancelled, myToken == lookupToken else { return }
                // If vault locked mid-lookup (unlocked -> locked transition), discard pre-lock result cleanly.
                if !startedLocked && model.isLocked {
                    isLoading = false
                    return
                }
                isLoading = false
                result = res
                if !model.isLocked {
                    model.recordRecentLookup(res.address)
                }
            } catch {
                guard !Task.isCancelled, myToken == lookupToken else { return }
                if !startedLocked && model.isLocked {
                    isLoading = false
                    return
                }
                isLoading = false
                errorMessage = error.localizedDescription
            }
        }
    }
}
