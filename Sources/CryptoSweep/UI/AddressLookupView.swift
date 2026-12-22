import SwiftUI
import AppKit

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
                subtitle: "查看 BTC / ETH / TRON 公开地址的全部持仓与 \(model.fiatCurrency.rawValue) 估值"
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
                        Text("正在查询链上余额与 \(model.fiatCurrency.rawValue) 报价…")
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
                            Text("支持自动识别 BTC / ETH / TRON 链，并汇总已知代币的 \(model.fiatCurrency.rawValue) 总价值")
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
                                ExplorerLinkButton(
                                    url: ExplorerURL.address(
                                        res.address,
                                        baseChain: res.baseChain,
                                        testnet: res.isTestnet,
                                        evmChainId: model.config.providers.ethChainId
                                    ),
                                    help: "在区块浏览器中查看该地址"
                                )
                            }
                        }
                    }

                    Divider()

                    HStack(alignment: .firstTextBaseline) {
                        Text("总市值（已知币种 · \(res.fiat.rawValue)）")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(res.isTestnet ? "测试网（无真实市值）" : Format.fiat(res.totalCNY, currency: res.fiat))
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
                                    Text(String(format: "单价 %@%.4g", res.fiat.symbol, unitPrice))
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
                            Text("谨防空投或仿盘假币，以下资产未纳入总估值。")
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
        let activeFiat = model.fiatCurrency
        lookupTask = Task {
            do {
                let res = try await AddressLookupService.lookup(
                    rawAddress: trimmed,
                    providers: providers,
                    priceService: priceService,
                    fiat: activeFiat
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
