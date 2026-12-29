import SwiftUI
import AppKit

// MARK: - Settings

struct SettingsView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case general
        case transfer
        case network
        case addressBook
        case security
        case about

        var id: String { rawValue }

        var title: String {
            switch self {
            case .general: return "通用与监测"
            case .transfer: return "自动转账"
            case .network: return "节点与接口"
            case .addressBook: return "常用地址簿"
            case .security: return "加密与同步"
            case .about: return "关于"
            }
        }

        var subtitle: String {
            switch self {
            case .general: return "显示法币、轮询频率、菜单栏展示与系统提醒"
            case .transfer: return "达阈值执行策略、连续失败熔断与链上手续费参数"
            case .network: return "自定义 BTC / EVM / TRON 节点接口与报价缓存"
            case .addressBook: return "管理常用公开收款地址，供转出向导快速选用"
            case .security: return "AES-256-GCM 整文件加密、iCloud 密文同步与配置文件"
            case .about: return "应用版本、核心安全能力与开源协议"
            }
        }

        var icon: String {
            switch self {
            case .general: return "bell.badge.fill"
            case .transfer: return "arrow.left.arrow.right"
            case .network: return "network"
            case .addressBook: return "book.closed.fill"
            case .security: return "lock.shield.fill"
            case .about: return "info.circle.fill"
            }
        }

        var tint: Color {
            switch self {
            case .general: return .blue
            case .transfer: return .orange
            case .network: return .purple
            case .addressBook: return .teal
            case .security: return .green
            case .about: return .gray
            }
        }
    }

    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab: Tab
    @State private var hoveredTab: Tab?
    @State private var settings: Settings
    @State private var providers: ProviderConfig
    @State private var draftAddressBook: [AddressBookEntry]
    @State private var intervalInput: String
    @State private var factorInput: String
    @State private var tronFeeLimitInput: String
    @State private var totalTriggerText: String
    @State private var chainIdInput: String
    @State private var validationError: String?
    @State private var showAbout = false
    @State private var vaultModal: VaultModal?
    @State private var storageNotice: String?
    @State private var dismissAfterRestore = false
    @State private var showLockUnsavedAlert = false
    @State private var hasPendingRemoteUpdate = false
    @State private var expectedEthRpc: String

    private enum VaultModal: String, Identifiable {
        case enableEncryption
        case changePassword
        case disableEncryption
        case restoreFromICloud
        case cloudConflict
        var id: String { rawValue }
    }

    // Inline quick-add contact state
    @State private var newContactLabel = ""
    @State private var newContactChain: Chain = .tron
    @State private var newContactAddress = ""
    @State private var contactError: String?

    init(model: AppModel, initialTab: Tab = .general) {
        self.model = model
        let s = model.config.settings
        _selectedTab = State(initialValue: initialTab)
        _settings = State(initialValue: s)
        _providers = State(initialValue: model.config.providers)
        _draftAddressBook = State(initialValue: model.config.addressBook)
        _intervalInput = State(initialValue: String(s.checkIntervalSeconds))
        _factorInput = State(initialValue: String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), s.feeSafetyFactor))
        _tronFeeLimitInput = State(initialValue: String(s.tronFeeLimitSun))
        _totalTriggerText = State(initialValue: s.totalValueTriggerCNY.map { String($0) } ?? "")
        _chainIdInput = State(initialValue: model.config.providers.ethChainId.map(String.init) ?? "")
        _expectedEthRpc = State(initialValue: model.config.providers.ethRpc)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                sidebarView
                Divider()
                detailPane
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            SheetFooter {
                if let error = validationError {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .foregroundColor(.red)
                        Text(error)
                            .font(.system(size: 11.5))
                            .foregroundColor(.red)
                            .lineLimit(2)
                            .help(error)
                    }
                } else if hasUnsavedDraftChanges {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(Color.orange)
                            .frame(width: 7, height: 7)
                        Text("有未保存的设置更改")
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                } else if selectedTab == .security {
                    Text("加密与 iCloud 同步选项立即生效")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 8)
                Button("取消") { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    if save() {
                        dismiss()
                    }
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 740, height: 600)
        .onChange(of: model.isLocked) { locked in
            if locked {
                vaultModal = nil
                showAbout = false
                showLockUnsavedAlert = false
                dismiss()
            }
        }
        .onChange(of: model.storageConfig.encryptionEnabled) { encrypted in
            if encrypted {
                settings.useKeychainForSecrets = false
            }
        }
        .onChange(of: model.cloudPullEpoch) { _ in
            if hasUnsavedDraftChanges {
                hasPendingRemoteUpdate = true
            } else {
                syncDraftsFromModel()
            }
        }
        .alert("放弃未保存的设置并锁定？", isPresented: $showLockUnsavedAlert) {
            Button("取消", role: .cancel) {}
            Button("放弃修改并锁定", role: .destructive) {
                storageNotice = nil
                model.lockVault()
                if !model.isLocked {
                    storageNotice = "正在执行转账，完成后才可锁定"
                }
            }
        } message: {
            Text("当前设置页中有未点击「保存」的更改，立即锁定将放弃这些更改。")
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
        .sheet(item: $vaultModal, onDismiss: {
            if dismissAfterRestore {
                dismissAfterRestore = false
                dismiss()
            }
        }) { modal in
            switch modal {
            case .enableEncryption:
                EnableEncryptionSheet(model: model)
            case .changePassword:
                ChangePasswordSheet(model: model)
            case .disableEncryption:
                DisableEncryptionSheet(model: model)
            case .restoreFromICloud:
                RestoreFromICloudSheet(model: model) {
                    dismissAfterRestore = true
                }
            case .cloudConflict:
                CloudConflictSheet(model: model)
            }
        }
    }

    // MARK: - Left Sidebar

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                IconWell(systemName: "gearshape.fill", color: .gray, size: 30, iconScale: 0.5)
                VStack(alignment: .leading, spacing: 1) {
                    Text("设置")
                        .font(.system(size: 14, weight: .semibold))
                    Text("v\(AppInfo.shortVersion)")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)

            Divider()
                .padding(.horizontal, 10)

            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Tab.allCases) { tab in
                        sidebarRow(tab)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }

            Spacer(minLength: 0)
        }
        .frame(width: 190)
        .frame(maxHeight: .infinity)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func sidebarRow(_ tab: Tab) -> some View {
        let isSelected = selectedTab == tab
        let isHovered = hoveredTab == tab
        return Button {
            selectedTab = tab
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tab.tint.gradient)
                        .frame(width: 23, height: 23)
                    Image(systemName: tab.icon)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white)
                }

                Text(tab.title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundColor(isSelected ? .primary : .primary.opacity(0.86))
                    .lineLimit(1)

                Spacer(minLength: 4)

                sidebarAccessory(for: tab)
            }
            .padding(.horizontal, 9)
            .frame(height: 34)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.16)
                            : (isHovered ? Color.primary.opacity(0.055) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.28) : Color.clear, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 7.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            hoveredTab = hovering ? tab : (hoveredTab == tab ? nil : hoveredTab)
        }
    }

    @ViewBuilder
    private func sidebarAccessory(for tab: Tab) -> some View {
        switch tab {
        case .addressBook:
            if !draftAddressBook.isEmpty {
                Text("\(draftAddressBook.count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
            }
        case .security:
            if model.pendingCloudConflict != nil {
                Circle()
                    .fill(Color.orange)
                    .frame(width: 7.5, height: 7.5)
            } else if model.storageConfig.encryptionEnabled {
                Circle()
                    .fill(Color.green)
                    .frame(width: 7.5, height: 7.5)
            }
        default:
            EmptyView()
        }
    }

    // MARK: - Right Detail Pane

    private var detailPane: some View {
        VStack(spacing: 0) {
            HStack(spacing: 11) {
                IconWell(systemName: selectedTab.icon, color: selectedTab.tint, size: 34, iconScale: 0.48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedTab.title)
                        .font(.system(size: 15, weight: .semibold))
                    Text(selectedTab.subtitle)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))

            if hasPendingRemoteUpdate {
                BannerCard(
                    style: .info,
                    title: "后台已同步最新配置",
                    message: "检测到 iCloud 或磁盘配置已更新；当前页面有未保存修改，已暂缓覆盖。",
                    selectable: false
                ) {
                    Button("加载最新配置") {
                        syncDraftsFromModel()
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Color(nsColor: .windowBackgroundColor))
            }

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedTab {
                    case .general:
                        generalTabContent
                    case .transfer:
                        transferTabContent
                    case .network:
                        networkTabContent
                    case .addressBook:
                        addressBookTabContent
                    case .security:
                        securityTabContent
                    case .about:
                        aboutTabContent
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(selectedTab)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Tab 1: General & Monitoring

    @ViewBuilder
    private var generalTabContent: some View {
        SettingsSectionCard("资产显示与轮询") {
            SettingsRow("显示法币", subtitle: "用于主面板、菜单栏及 CLI 的总资产法币估值") {
                AppSegmentedControl(
                    selection: $settings.fiatCurrency,
                    options: [
                        .init(value: .cny, label: "人民币 CNY", icon: "yensign.circle.fill", tint: .orange),
                        .init(value: .usd, label: "美元 USD", icon: "dollarsign.circle.fill", tint: .green),
                    ]
                )
            }

            SettingsDivider()

            SettingsRow(
                "检查频率",
                subtitle: "最低 \(Settings.minCheckInterval) 秒（默认 \(Settings.defaultCheckInterval) 秒）；自动限速与重试防 429。"
            ) {
                AppTextField(
                    placeholder: "\(Settings.minCheckInterval)–\(Settings.maxCheckInterval)",
                    text: $intervalInput,
                    suffix: "秒",
                    alignment: .trailing
                )
                .frame(width: 116)
            }

            SettingsDivider()

            SettingsRow("最小连续触发次数", subtitle: "余额连续满足阈值达到该次数后才触发自动转账") {
                AppStepperField(
                    value: $settings.minConsecutiveTriggers,
                    range: 1...10,
                    suffix: " 次",
                    valueWidth: 56
                )
            }

            SettingsDivider()

            let currencyChangedNotice: String? = (
                settings.fiatCurrency != model.config.settings.fiatCurrency
                && !totalTriggerText.trimmingCharacters(in: .whitespaces).isEmpty
            ) ? "法币已切换为 \(settings.fiatCurrency.rawValue)，请确认该提醒线是否需要同步调整。"
              : "达到该总估值时发送一次提醒（留空或填 0 不启用）"

            SettingsRow(
                "组合总值提醒线",
                subtitle: currencyChangedNotice,
                subtitleColor: (settings.fiatCurrency != model.config.settings.fiatCurrency
                                && !totalTriggerText.trimmingCharacters(in: .whitespaces).isEmpty) ? .orange : .secondary
            ) {
                AppTextField(
                    placeholder: "可选",
                    text: $totalTriggerText,
                    prefix: settings.fiatCurrency.symbol,
                    alignment: .trailing
                )
                .frame(width: 130)
            }
        }

        SettingsSectionCard("菜单栏与系统提醒") {
            Toggle("菜单栏显示总价值", isOn: $settings.showValueInMenuBar)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            Toggle("登录时启动", isOn: $settings.launchAtLogin)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            Toggle("桌面通知", isOn: $settings.notifyEnabled)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            Toggle("余额变动声音提醒", isOn: $settings.soundAlertEnabled)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            SettingsRow("提醒声音") {
                HStack(spacing: 8) {
                    AppMenuPicker(
                        selection: $settings.soundAlertName,
                        options: soundOptions.map { .init(value: $0, label: $0) },
                        icon: "music.note",
                        width: 142
                    )
                    .onChange(of: settings.soundAlertName) { newValue in
                        previewSound(newValue)
                    }

                    Button {
                        previewSound(settings.soundAlertName)
                    } label: {
                        Label("试听", systemImage: "speaker.wave.2")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                }
            }
        }
    }

    // MARK: - Tab 2: Auto-Transfer & Fees

    @ViewBuilder
    private var transferTabContent: some View {
        SettingsSectionCard("执行策略与安全防护") {
            SettingsRow(
                "达阈值执行策略",
                subtitle: settings.autoTransferMode == .autoBroadcast
                    ? "达到阈值且通过前置校验与链上燃料预检后直接签名广播。"
                    : "达到阈值后发送桌面通知并在卡片高亮「确认转出」，点击核对后再广播。"
            ) {
                AppSegmentedControl(
                    selection: $settings.autoTransferMode,
                    options: [
                        .init(value: .autoBroadcast, label: "全自动广播", icon: "bolt.fill", tint: .green),
                        .init(value: .confirmNotify, label: "人工确认", icon: "bell.badge.fill", tint: .orange),
                    ]
                )
            }

            SettingsDivider()

            SettingsRow("连续失败自动熔断", subtitle: "单钱包连续转账失败达上限后自动暂停该钱包自动转账") {
                AppStepperField(
                    value: $settings.maxConsecutiveAutoTransferFailures,
                    range: 1...10,
                    suffix: " 次后暂停",
                    valueWidth: 78
                )
            }

            SettingsDivider()

            Toggle("dry-run 模式（只记录，不真正广播交易）", isOn: $settings.sweepDryRun)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            Toggle("使用测试网地址（BTC Testnet / Nile / Sepolia）", isOn: $settings.testnet)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)
        }

        SettingsSectionCard("链上手续费参数") {
            SettingsRow("BTC 手续费安全系数", subtitle: "在 mempool 估算费率基础上乘以该系数（1.0–3.0）") {
                AppTextField(
                    placeholder: "1.15",
                    text: $factorInput,
                    suffix: "倍",
                    alignment: .trailing
                )
                .frame(width: 112)
            }

            SettingsDivider()

            SettingsRow("BTC 备用费率", subtitle: "无法获取在线费率时使用的兜底单价") {
                AppStepperField(
                    value: $settings.feeRateSatPerVByte,
                    range: 1...200,
                    suffix: " sat/vB",
                    valueWidth: 78
                )
            }

            SettingsDivider()

            SettingsRow(
                "TRON 手续费上限",
                subtitle: "1 TRX = 1,000,000 sun；限制 TRC20 合约调用能量上限（默认 65 TRX，向未激活地址转 USDT 约需 30–60 TRX）。"
            ) {
                AppTextField(
                    placeholder: "65000000",
                    text: $tronFeeLimitInput,
                    suffix: "sun",
                    alignment: .trailing
                )
                .frame(width: 152)
            }
        }
    }

    // MARK: - Tab 3: Nodes & APIs

    @ViewBuilder
    private var networkTabContent: some View {
        SettingsSectionCard("Bitcoin & TRON 节点") {
            endpointFieldRow(
                title: "BTC API",
                placeholder: "https://mempool.space/api",
                text: $providers.btcApiBase,
                monospaced: true
            )
            SettingsDivider()
            endpointFieldRow(
                title: "TRON API",
                placeholder: "https://api.trongrid.io",
                text: $providers.tronApiBase,
                monospaced: true
            )
            SettingsDivider()
            endpointFieldRow(
                title: "TRON API Key",
                placeholder: "可选，TRON-PRO-API-KEY",
                text: $providers.tronApiKey,
                monospaced: true
            )
        }

        SettingsSectionCard("Ethereum / EVM 节点") {
            VStack(alignment: .leading, spacing: 8) {
                Text("EVM 网络预设（点击快速填入 RPC 与 Chain ID）")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(EVMNetworkPreset.all) { preset in
                            Button(preset.name) {
                                expectedEthRpc = preset.rpcURL
                                providers.ethRpc = preset.rpcURL
                                chainIdInput = String(preset.id)
                            }
                            .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                        }
                    }
                    .padding(.vertical, 1)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            SettingsDivider()

            endpointFieldRow(
                title: "ETH / EVM RPC",
                placeholder: "https://ethereum-rpc.publicnode.com",
                text: $providers.ethRpc,
                monospaced: true
            )
            .onChange(of: providers.ethRpc) { newValue in
                guard newValue != expectedEthRpc else { return }
                expectedEthRpc = newValue
                if !chainIdInput.isEmpty {
                    chainIdInput = ""
                }
            }

            SettingsDivider()

            SettingsRow("EVM Chain ID 覆盖", subtitle: "留空时自动向 RPC 调用 eth_chainId 检测") {
                AppTextField(
                    placeholder: "自动检测",
                    text: $chainIdInput,
                    alignment: .trailing
                )
                .frame(width: 126)
            }

            SettingsDivider()

            endpointFieldRow(
                title: "浏览器 API Key",
                placeholder: "可选，如 Etherscan API Key",
                text: $providers.explorerApiKey,
                monospaced: true
            )
        }

        SettingsSectionCard("法币报价接口") {
            endpointFieldRow(
                title: "价格 API",
                placeholder: "https://api.coingecko.com/api/v3",
                text: $providers.priceApiBase,
                monospaced: true
            )
            SettingsDivider()
            endpointFieldRow(
                title: "价格 API Key",
                placeholder: "可选，CoinGecko demo / pro",
                text: $providers.priceApiKey,
                monospaced: true
            )
            SettingsDivider()
            SettingsRow(
                "价格缓存时长",
                subtitle: "最低 \(ProviderConfig.minPriceCacheSeconds) 秒（默认 \(ProviderConfig.defaultPriceCacheSeconds) 秒），防止报价限流。"
            ) {
                AppStepperField(
                    value: $providers.priceCacheSeconds,
                    range: ProviderConfig.minPriceCacheSeconds...ProviderConfig.maxPriceCacheSeconds,
                    step: 30,
                    suffix: " 秒",
                    valueWidth: 64
                )
            }
        }
    }

    private func endpointFieldRow(
        title: String,
        placeholder: String,
        text: Binding<String>,
        monospaced: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.primary)
                .frame(width: 112, alignment: .leading)
            AppTextField(
                placeholder: placeholder,
                text: text,
                monospaced: monospaced
            )
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    // MARK: - Tab 4: Address Book

    @ViewBuilder
    private var addressBookTabContent: some View {
        SettingsSectionCard("已保存地址（\(draftAddressBook.count)）") {
            if draftAddressBook.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("暂无常用地址")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("添加常用的冷钱包或交易所充值地址后，可在转出向导与编辑钱包页一键选用（仅存公开地址，不含私钥）。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            } else {
                ForEach(Array(draftAddressBook.enumerated()), id: \.element.id) { idx, entry in
                    if idx > 0 { SettingsDivider() }
                    HStack(spacing: 10) {
                        PillTag(
                            text: ChainStyle.forChain(entry.chain).shortLabel,
                            color: ChainStyle.forChain(entry.chain).color
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.label)
                                .font(.system(size: 12.5, weight: .medium))
                            Text(entry.address)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Spacer()
                        CopyIconButton(textToCopy: entry.address, help: "复制地址")
                        Button(role: .destructive) {
                            draftAddressBook.removeAll { $0.id == entry.id }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.secondary)
                        .help("删除常用地址（保存设置后生效）")
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }

        SettingsSectionCard("新增常用地址") {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    AppSegmentedControl(
                        selection: $newContactChain,
                        options: [
                            .init(value: .tron, label: "TRON", monogram: ChainStyle.forChain(.tron).monogram, tint: ChainStyle.forChain(.tron).color),
                            .init(value: .eth, label: "ETH", monogram: ChainStyle.forChain(.eth).monogram, tint: ChainStyle.forChain(.eth).color),
                            .init(value: .btc, label: "BTC", monogram: ChainStyle.forChain(.btc).monogram, tint: ChainStyle.forChain(.btc).color),
                        ],
                        compact: true
                    )

                    AppTextField(placeholder: "备注名（如：冷钱包）", text: $newContactLabel) {
                        if !newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            addContact()
                        }
                    }

                    Button("添加") { addContact() }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .disabled(newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                AppTextField(
                    placeholder: "输入公开地址（BTC / ETH / TRON）…",
                    text: $newContactAddress,
                    monospaced: true
                ) {
                    if !newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        addContact()
                    }
                }

                if let contactError {
                    Text(contactError)
                        .font(.system(size: 11))
                        .foregroundColor(.red)
                }
            }
            .padding(14)
        }
    }

    // MARK: - Tab 5: Encryption, iCloud & Config File

    @ViewBuilder
    private var securityTabContent: some View {
        SettingsSectionCard("本地整文件加密") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label(
                        "加密状态",
                        systemImage: model.storageConfig.encryptionEnabled ? "lock.shield.fill" : "lock.open"
                    )
                    .font(.system(size: 12.5, weight: .medium))
                    PillTag(
                        text: model.storageConfig.encryptionEnabled ? "已加密 · AES-256-GCM" : "明文存储（默认）",
                        color: model.storageConfig.encryptionEnabled ? .green : .secondary
                    )
                    Spacer()
                }

                if model.storageConfig.encryptionEnabled {
                    HStack(spacing: 8) {
                        Button("修改主密码…") {
                            storageNotice = nil
                            vaultModal = .changePassword
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                        Button("立即锁定") {
                            storageNotice = nil
                            if hasUnsavedDraftChanges {
                                showLockUnsavedAlert = true
                            } else {
                                model.lockVault()
                                if !model.isLocked {
                                    storageNotice = "正在执行转账，完成后才可锁定"
                                }
                            }
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                        .disabled(model.isTransferBusy)

                        Spacer()

                        Button("关闭加密…") {
                            storageNotice = nil
                            vaultModal = .disableEncryption
                        }
                        .buttonStyle(AppButtonStyle(.destructive, size: .compact))
                    }
                } else {
                    HStack(spacing: 10) {
                        Button {
                            storageNotice = nil
                            vaultModal = .enableEncryption
                        } label: {
                            Label("启用整文件加密…", systemImage: "lock.shield.fill")
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))

                        Button {
                            storageNotice = nil
                            vaultModal = .restoreFromICloud
                        } label: {
                            Label("从 iCloud 恢复…", systemImage: "icloud.fill")
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .regular))

                        Spacer()
                    }
                }
            }
            .padding(14)

            if model.storageConfig.encryptionEnabled {
                SettingsDivider()

                Toggle(
                    "记住解锁密钥（\(model.biometryDisplayName) / 本机钥匙串）",
                    isOn: Binding(
                        get: { model.storageConfig.rememberUnlockInKeychain },
                        set: { newValue in
                            storageNotice = model.setRememberUnlockInKeychain(newValue)
                        }
                    )
                )
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

                SettingsDivider()

                SettingsRow("空闲自动锁定", subtitle: "无操作或系统休眠达到时长后自动清零内存密钥") {
                    AppSegmentedControl(
                        selection: Binding(
                            get: { model.storageConfig.autoLockMinutes },
                            set: { model.setAutoLockMinutes($0) }
                        ),
                        options: [
                            .init(value: 0, label: "关闭", icon: "lock.open", tint: .secondary),
                            .init(value: 5, label: "5分", icon: "clock", tint: .accentColor),
                            .init(value: 15, label: "15分", icon: "clock", tint: .accentColor),
                            .init(value: 30, label: "30分", icon: "clock", tint: .accentColor),
                            .init(value: 60, label: "60分", icon: "clock", tint: .accentColor),
                        ],
                        compact: true
                    )
                }
            }
        }

        SettingsSectionCard("iCloud Drive 密文同步") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    "同步加密配置到 iCloud Drive",
                    isOn: Binding(
                        get: { model.storageConfig.iCloudSyncEnabled },
                        set: { newValue in
                            storageNotice = nil
                            Task {
                                if let err = await model.setICloudSyncEnabled(newValue) {
                                    storageNotice = err
                                }
                            }
                        }
                    )
                )
                .toggleStyle(AppSwitchStyle())
                .disabled(!model.storageConfig.encryptionEnabled || model.isSyncingCloud)

                if !model.storageConfig.encryptionEnabled {
                    Text("为保护私钥安全，必须先启用本地整文件加密，才允许同步密文（config.enc.json）到 iCloud Drive。")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    let customPathTrim = model.storageConfig.customICloudDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    let customValidationErr = customPathTrim.isEmpty ? nil : CloudSyncService.validateCustomDirectoryPath(customPathTrim).error
                    let targetDir = CloudSyncService.syncDirectoryURL(for: model.storageConfig)?.path
                        ?? (customValidationErr.map { "自定义目录无效（\($0)）" } ?? "未检测到 iCloud Drive")
                    Text("同步目录：\(targetDir)（仅同步密文 config.enc.json，事件日志留在本机）")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(customValidationErr != nil ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button("选择目录…") {
                            model.chooseCustomICloudDirectory { err in
                                storageNotice = err
                            }
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                        if !model.storageConfig.customICloudDirectoryPath.isEmpty {
                            Button("恢复默认目录") {
                                model.resetCustomICloudDirectory()
                            }
                            .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                        }

                        if model.storageConfig.iCloudSyncEnabled {
                            Button {
                                Task { await model.syncWithICloudNow() }
                            } label: {
                                if model.isSyncingCloud {
                                    HStack(spacing: 5) {
                                        ProgressView().controlSize(.mini)
                                        Text("同步中…")
                                    }
                                } else {
                                    Label("立即同步", systemImage: "arrow.triangle.2.circlepath")
                                }
                            }
                            .buttonStyle(AppButtonStyle(.primary, size: .compact))
                            .disabled(model.isSyncingCloud)

                            Button("打开目录") {
                                model.revealCloudFolderInFinder()
                            }
                            .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                        }
                        Spacer()
                    }

                    if let status = model.cloudSyncStatusText {
                        Text(status)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                    }
                    if let conflictErr = model.cloudSyncError {
                        HStack(spacing: 8) {
                            Text(conflictErr)
                                .font(.system(size: 11))
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                            if model.pendingCloudConflict != nil {
                                Spacer()
                                Button("处理冲突…") {
                                    vaultModal = .cloudConflict
                                }
                                .buttonStyle(AppButtonStyle(.primary, size: .mini))
                            }
                        }
                    }
                }

                if let notice = storageNotice {
                    Text(notice)
                        .font(.system(size: 11))
                        .foregroundColor(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(14)
        }

        SettingsSectionCard("配置文件与单钱包钥匙串") {
            VStack(alignment: .leading, spacing: 11) {
                Toggle("将私钥/助记词存入 macOS 钥匙串（可选）", isOn: $settings.useKeychainForSecrets)
                    .toggleStyle(AppSwitchStyle())
                    .disabled(model.storageConfig.encryptionEnabled)

                Text(model.storageConfig.encryptionEnabled
                     ? "已启用整文件加密：所有密钥统一保存在 AES-256-GCM 密文信封内，无需单独拆分至钥匙串（确保 iCloud 多机同步完整）。"
                     : (settings.useKeychainForSecrets
                        ? "开启后，敏感字段将从 config.json 剥离并存入本机系统钥匙串（WhenUnlockedThisDeviceOnly）。"
                        : "默认关闭：私钥/助记词以明文保存在 ~/.config/cryptosweep/config.json（目录 0700 / 文件 0600）。"))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        model.openConfigFile()
                    } label: {
                        Label("打开配置文件", systemImage: "doc.text")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                    Button {
                        model.revealConfigInFinder()
                    } label: {
                        Label("在访达中显示", systemImage: "folder")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                    Spacer()

                    Button {
                        model.reloadConfigFromDisk()
                        dismiss()
                    } label: {
                        Label("从磁盘重载", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                }

                BannerCard(
                    style: model.storageConfig.encryptionEnabled ? .info : .warning,
                    message: model.storageConfig.encryptionEnabled
                        ? "当前 config.json 为 AES-256-GCM 密文信封（权限 0600），但仍建议妥善保管主密码并定期离线备份助记词。"
                        : "明文模式下请勿将 ~/.config/cryptosweep/ 同步到公开 dotfiles 仓库或网盘。",
                    selectable: false
                )
            }
            .padding(14)
        }
    }

    // MARK: - Tab 6: About

    @ViewBuilder
    private var aboutTabContent: some View {
        SettingsSectionCard {
            HStack(spacing: 14) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 54, height: 54)
                } else {
                    IconWell(systemName: "bitcoinsign.circle.fill", color: .orange, size: 54, iconScale: 0.56)
                }
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("CryptoSweep")
                            .font(.system(size: 15.5, weight: .semibold))
                        PillTag(text: AppInfo.versionLabel, color: .accentColor)
                        PillTag(text: AppInfo.licenseShortName, color: .red)
                    }
                    Text("纯 Swift 零依赖 macOS 菜单栏多链加密钱包监控、任意地址余额直查与安全自动转账工具。")
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }

        SettingsSectionCard("核心安全模型") {
            SettingsRow("支持网络") {
                Text("BTC · Ethereum / 主流 EVM L2 · TRON (TRX / TRC20)")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            SettingsDivider()
            SettingsRow("本地加密") {
                Text("PBKDF2-HMAC-SHA512 (600k) + AES-256-GCM")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            SettingsDivider()
            SettingsRow("开源协议") {
                Text(AppInfo.licenseSPDX)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            SettingsDivider()
            HStack {
                Spacer()
                Button("查看完整关于与开源协议全文…") {
                    showAbout = true
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    // MARK: - Helpers & Validation

    private var hasUnsavedDraftChanges: Bool {
        let s = model.config.settings
        return settings != s
            || providers != model.config.providers
            || draftAddressBook != model.config.addressBook
            || !newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !newContactLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || intervalInput != String(s.checkIntervalSeconds)
            || factorInput != String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), s.feeSafetyFactor)
            || tronFeeLimitInput != String(s.tronFeeLimitSun)
            || totalTriggerText != (s.totalValueTriggerCNY.map { String($0) } ?? "")
            || chainIdInput != (model.config.providers.ethChainId.map(String.init) ?? "")
    }

    private func syncDraftsFromModel() {
        let s = model.config.settings
        expectedEthRpc = model.config.providers.ethRpc
        settings = s
        providers = model.config.providers
        draftAddressBook = model.config.addressBook
        intervalInput = String(s.checkIntervalSeconds)
        factorInput = String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), s.feeSafetyFactor)
        tronFeeLimitInput = String(s.tronFeeLimitSun)
        totalTriggerText = s.totalValueTriggerCNY.map { String($0) } ?? ""
        chainIdInput = model.config.providers.ethChainId.map(String.init) ?? ""
        validationError = nil
        hasPendingRemoteUpdate = false
    }

    @discardableResult
    private func addContact() -> Bool {
        let addr = newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = newContactLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let check = MonitorEngine.validateRecipient(addr, baseChain: newContactChain, sourceAddress: "", testnet: settings.testnet)
        guard check.isValid else {
            contactError = check.message
            return false
        }
        let targetKey = TokenCatalog.canonicalAddressKey(addr, baseChain: newContactChain)
        if draftAddressBook.contains(where: {
            $0.chain == newContactChain && TokenCatalog.canonicalAddressKey($0.address, baseChain: newContactChain) == targetKey
        }) {
            contactError = "该地址已存在于常用地址簿中"
            return false
        }
        let entry = AddressBookEntry(
            label: label.isEmpty ? Format.shortAddress(addr) : label,
            chain: newContactChain,
            address: addr
        )
        draftAddressBook.append(entry)
        newContactLabel = ""
        newContactAddress = ""
        contactError = nil
        return true
    }

    private func save() -> Bool {
        if !newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if !addContact() {
                selectedTab = .addressBook
                validationError = contactError ?? "新增常用地址无效，请修正或清空后再保存"
                return false
            }
        }
        guard let parsedInterval = Int(intervalInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedInterval >= Settings.minCheckInterval,
              parsedInterval <= Settings.maxCheckInterval else {
            selectedTab = .general
            validationError = "检查频率必须是 \(Settings.minCheckInterval)–\(Settings.maxCheckInterval) 秒之间的整数"
            return false
        }

        let triggerTrim = totalTriggerText.trimmingCharacters(in: .whitespaces)
        var parsedTrigger: Double?
        if !triggerTrim.isEmpty {
            guard let v = Double(triggerTrim), v.isFinite, v >= 0 else {
                selectedTab = .general
                validationError = "组合总值提醒线必须是大于等于 0 的数字"
                return false
            }
            parsedTrigger = v > 0 ? v : nil
        }

        guard let parsedFactor = Double(factorInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedFactor.isFinite, parsedFactor >= 1.0, parsedFactor <= 3.0 else {
            selectedTab = .transfer
            validationError = "BTC 手续费安全系数必须在 1.0–3.0 之间"
            return false
        }

        guard let parsedSun = Int(tronFeeLimitInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedSun >= 0 else {
            selectedTab = .transfer
            validationError = "TRON 手续费上限必须是大于等于 0 的整数 (sun)"
            return false
        }

        let chainTrim = chainIdInput.trimmingCharacters(in: .whitespaces)
        var parsedChainId: Int?
        if !chainTrim.isEmpty {
            guard let id = Int(chainTrim), id > 0 else {
                selectedTab = .network
                validationError = "EVM Chain ID 必须是正整数"
                return false
            }
            parsedChainId = id
        }

        var newSettings = settings
        newSettings.autoSweepMaster = model.config.settings.autoSweepMaster
        if model.storageConfig.encryptionEnabled {
            newSettings.useKeychainForSecrets = false
        }
        newSettings.checkIntervalSeconds = parsedInterval
        newSettings.feeSafetyFactor = parsedFactor
        newSettings.tronFeeLimitSun = parsedSun
        newSettings.totalValueTriggerCNY = parsedTrigger
        var newProviders = providers
        newProviders.ethChainId = parsedChainId
        newProviders.priceCacheSeconds = min(max(newProviders.priceCacheSeconds, ProviderConfig.minPriceCacheSeconds), ProviderConfig.maxPriceCacheSeconds)
        validationError = nil
        let saved = model.updateSettingsAndProviders(newSettings, providers: newProviders, addressBook: draftAddressBook)
        if !saved {
            validationError = model.lastSaveError ?? "设置保存失败，请检查文件权限或钥匙串状态"
            return false
        }
        return true
    }

    private let soundOptions = [
        "Ping", "Glass", "Tink", "Pop", "Frog", "Morse", "Purr", "Sosumi",
        "Hero", "Basso", "Funk", "Bottle", "Submarine", "Blow",
    ]

    private func previewSound(_ name: String) {
        NSSound(named: NSSound.Name(name))?.play()
    }
}
