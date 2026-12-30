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
            case .general: return L("settings.tab.general")
            case .transfer: return L("settings.tab.transfer")
            case .network: return L("settings.tab.network")
            case .addressBook: return L("settings.tab.address_book")
            case .security: return L("settings.tab.security")
            case .about: return L("settings.tab.about")
            }
        }

        var subtitle: String {
            switch self {
            case .general: return L("settings.tab.general.sub")
            case .transfer: return L("settings.tab.transfer.sub")
            case .network: return L("settings.tab.network.sub")
            case .addressBook: return L("settings.tab.address_book.sub")
            case .security: return L("settings.tab.security.sub")
            case .about: return L("settings.tab.about.sub")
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
    @ObservedObject private var localeState = AppLocaleState.shared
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
        let _ = localeState.revision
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
                        Text(L("settings.unsaved_changes"))
                            .font(.system(size: 11.5))
                            .foregroundColor(.secondary)
                    }
                } else if selectedTab == .security {
                    Text(L("settings.security_instant_hint"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                }
                Spacer(minLength: 8)
                Button(L("common.cancel")) { dismiss() }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                    .keyboardShortcut(.cancelAction)
                Button(L("common.save")) {
                    if save() {
                        dismiss()
                    }
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 788, height: 620)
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
        .alert(L("settings.lock_unsaved_title"), isPresented: $showLockUnsavedAlert) {
            Button(L("common.cancel"), role: .cancel) {}
            Button(L("settings.lock_unsaved_confirm"), role: .destructive) {
                storageNotice = nil
                model.lockVault()
                if !model.isLocked {
                    storageNotice = L("settings.lock_busy_transfer")
                }
            }
        } message: {
            Text(L("settings.lock_unsaved_msg"))
        }
        .sheet(isPresented: $showAbout) {
            AboutView(model: model)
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
                    Text(L("settings.title"))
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
        .frame(width: 228)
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
        case .about:
            if model.hasVisibleUpdateBadge {
                Circle()
                    .fill(Color.accentColor)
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 13)
            .background(Color(nsColor: .windowBackgroundColor).opacity(0.55))

            if hasPendingRemoteUpdate {
                BannerCard(
                    style: .info,
                    title: L("settings.remote_sync_title"),
                    message: L("settings.remote_sync_msg"),
                    selectable: false
                ) {
                    Button(L("settings.remote_sync_load")) {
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
        SettingsSectionCard(L("settings.section.display_polling")) {
            SettingsRow(
                L("settings.language"),
                subtitle: L("settings.language_sub", LocalizationManager.shared.availableLocales.count)
            ) {
                let languageOptions: [AppMenuPicker<String>.Option] =
                    [.init(value: LocalizationManager.systemLanguageCode, label: L("settings.language_system"))]
                    + LocalizationManager.shared.availableLocales.map {
                        .init(value: $0.code, label: $0.nativeName)
                    }
                AppMenuPicker(
                    selection: $settings.language,
                    options: languageOptions,
                    icon: "globe",
                    width: 210
                )
            }

            SettingsDivider()

            SettingsRow(L("settings.fiat"), subtitle: L("settings.fiat_sub")) {
                AppSegmentedControl(
                    selection: $settings.fiatCurrency,
                    options: [
                        .init(value: .cny, label: L("common.fiat_cny"), icon: "yensign.circle.fill", tint: .orange),
                        .init(value: .usd, label: L("common.fiat_usd"), icon: "dollarsign.circle.fill", tint: .green),
                    ]
                )
            }

            SettingsDivider()

            SettingsRow(
                L("settings.check_interval"),
                subtitle: L("settings.check_interval_sub", Settings.minCheckInterval, Settings.defaultCheckInterval)
            ) {
                AppTextField(
                    placeholder: "\(Settings.minCheckInterval)–\(Settings.maxCheckInterval)",
                    text: $intervalInput,
                    suffix: L("settings.unit_seconds"),
                    alignment: .trailing
                )
                .frame(width: 116)
            }

            SettingsDivider()

            SettingsRow(L("settings.min_triggers"), subtitle: L("settings.min_triggers_sub")) {
                AppStepperField(
                    value: $settings.minConsecutiveTriggers,
                    range: 1...10,
                    suffix: L("settings.unit_times"),
                    valueWidth: 56
                )
            }

            SettingsDivider()

            let currencyChangedNotice: String? = (
                settings.fiatCurrency != model.config.settings.fiatCurrency
                && !totalTriggerText.trimmingCharacters(in: .whitespaces).isEmpty
            ) ? L("settings.total_trigger_fiat_changed", settings.fiatCurrency.rawValue)
              : L("settings.total_trigger_sub")

            SettingsRow(
                L("settings.total_trigger"),
                subtitle: currencyChangedNotice,
                subtitleColor: (settings.fiatCurrency != model.config.settings.fiatCurrency
                                && !totalTriggerText.trimmingCharacters(in: .whitespaces).isEmpty) ? .orange : .secondary
            ) {
                AppTextField(
                    placeholder: L("common.optional"),
                    text: $totalTriggerText,
                    prefix: settings.fiatCurrency.symbol,
                    alignment: .trailing
                )
                .frame(width: 146)
            }
        }

        SettingsSectionCard(L("settings.section.menubar_alerts")) {
            Toggle(L("settings.show_menubar_value"), isOn: $settings.showValueInMenuBar)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            Toggle(L("settings.launch_at_login"), isOn: $settings.launchAtLogin)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            SettingsRow(L("settings.auto_check_updates"), subtitle: L("settings.auto_check_updates_sub")) {
                Toggle("", isOn: $settings.autoCheckUpdates)
                    .labelsHidden()
                    .toggleStyle(AppSwitchStyle(expand: false))
            }

            SettingsDivider()

            Toggle(L("settings.desktop_notify"), isOn: $settings.notifyEnabled)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            Toggle(L("settings.sound_alert"), isOn: $settings.soundAlertEnabled)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            SettingsRow(L("settings.alert_sound_name")) {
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
                        Label(L("settings.preview_sound"), systemImage: "speaker.wave.2")
                    }
                    .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                }
            }
        }
    }

    // MARK: - Tab 2: Auto-Transfer & Fees

    @ViewBuilder
    private var transferTabContent: some View {
        SettingsSectionCard(L("settings.section.transfer_policy")) {
            SettingsRow(
                L("settings.transfer_mode"),
                subtitle: settings.autoTransferMode == .autoBroadcast
                    ? L("settings.transfer_mode_auto_sub")
                    : L("settings.transfer_mode_confirm_sub")
            ) {
                AppSegmentedControl(
                    selection: $settings.autoTransferMode,
                    options: [
                        .init(value: .autoBroadcast, label: L("common.auto_broadcast"), icon: "bolt.fill", tint: .green),
                        .init(value: .confirmNotify, label: L("common.manual_confirm"), icon: "bell.badge.fill", tint: .orange),
                    ]
                )
            }

            SettingsDivider()

            SettingsRow(L("settings.circuit_breaker"), subtitle: L("settings.circuit_breaker_sub")) {
                AppStepperField(
                    value: $settings.maxConsecutiveAutoTransferFailures,
                    range: 1...10,
                    suffix: L("settings.unit_times_pause"),
                    valueWidth: 88
                )
            }

            SettingsDivider()

            Toggle(L("settings.dry_run"), isOn: $settings.sweepDryRun)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)

            SettingsDivider()

            Toggle(L("settings.use_testnet"), isOn: $settings.testnet)
                .toggleStyle(AppSwitchStyle())
                .padding(.horizontal, 14)
                .frame(height: 44)
        }

        SettingsSectionCard(L("settings.section.chain_fees")) {
            SettingsRow(L("settings.btc_fee_factor"), subtitle: L("settings.btc_fee_factor_sub")) {
                AppTextField(
                    placeholder: "1.15",
                    text: $factorInput,
                    suffix: L("settings.unit_multiplier"),
                    alignment: .trailing
                )
                .frame(width: 112)
            }

            SettingsDivider()

            SettingsRow(L("settings.btc_fallback_fee"), subtitle: L("settings.btc_fallback_fee_sub")) {
                AppStepperField(
                    value: $settings.feeRateSatPerVByte,
                    range: 1...200,
                    suffix: " sat/vB",
                    valueWidth: 78
                )
            }

            SettingsDivider()

            SettingsRow(
                L("settings.tron_fee_limit"),
                subtitle: L("settings.tron_fee_limit_sub")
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
        SettingsSectionCard(L("settings.section.btc_tron_nodes")) {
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
                placeholder: L("settings.tron_api_key_placeholder"),
                text: $providers.tronApiKey,
                monospaced: true
            )
        }

        SettingsSectionCard(L("settings.section.evm_nodes")) {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("settings.evm_presets"))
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

            SettingsRow(L("settings.evm_chain_id"), subtitle: L("settings.evm_chain_id_sub")) {
                AppTextField(
                    placeholder: L("settings.auto_detect"),
                    text: $chainIdInput,
                    alignment: .trailing
                )
                .frame(width: 126)
            }

            SettingsDivider()

            endpointFieldRow(
                title: L("settings.explorer_api_key"),
                placeholder: L("settings.explorer_api_key_placeholder"),
                text: $providers.explorerApiKey,
                monospaced: true
            )
        }

        SettingsSectionCard(L("settings.section.price_api")) {
            endpointFieldRow(
                title: L("settings.price_api"),
                placeholder: "https://api.coingecko.com/api/v3",
                text: $providers.priceApiBase,
                monospaced: true
            )
            SettingsDivider()
            endpointFieldRow(
                title: L("settings.price_api_key"),
                placeholder: L("settings.price_api_key_placeholder"),
                text: $providers.priceApiKey,
                monospaced: true
            )
            SettingsDivider()
            SettingsRow(
                L("settings.price_cache"),
                subtitle: L("settings.price_cache_sub", ProviderConfig.minPriceCacheSeconds, ProviderConfig.defaultPriceCacheSeconds)
            ) {
                AppStepperField(
                    value: $providers.priceCacheSeconds,
                    range: ProviderConfig.minPriceCacheSeconds...ProviderConfig.maxPriceCacheSeconds,
                    step: 30,
                    suffix: " " + L("settings.unit_seconds"),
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
                .frame(width: 148, alignment: .leading)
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
        SettingsSectionCard(L("settings.saved_addresses", draftAddressBook.count)) {
            if draftAddressBook.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("settings.no_saved_addresses"))
                        .font(.system(size: 12.5, weight: .medium))
                    Text(L("settings.no_saved_addresses_sub"))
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
                        CopyIconButton(textToCopy: entry.address, help: L("settings.copy_address_help"))
                        Button(role: .destructive) {
                            draftAddressBook.removeAll { $0.id == entry.id }
                        } label: {
                            Image(systemName: "trash")
                                .font(.system(size: 11.5))
                                .frame(width: 26, height: 26)
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(.secondary)
                        .help(L("settings.delete_contact_help"))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }
        }

        SettingsSectionCard(L("settings.add_contact_section")) {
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

                    AppTextField(placeholder: L("settings.contact_label_placeholder"), text: $newContactLabel) {
                        if !newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            addContact()
                        }
                    }

                    Button(L("common.add")) { addContact() }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))
                        .disabled(newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                AppTextField(
                    placeholder: L("settings.contact_address_placeholder"),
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
        SettingsSectionCard(L("settings.section.local_encryption")) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Label(
                        L("settings.encryption_status"),
                        systemImage: model.storageConfig.encryptionEnabled ? "lock.shield.fill" : "lock.open"
                    )
                    .font(.system(size: 12.5, weight: .medium))
                    PillTag(
                        text: model.storageConfig.encryptionEnabled ? L("settings.encrypted_badge") : L("settings.plaintext_badge"),
                        color: model.storageConfig.encryptionEnabled ? .green : .secondary
                    )
                    Spacer()
                }

                if model.storageConfig.encryptionEnabled {
                    HStack(spacing: 8) {
                        Button(L("settings.change_password")) {
                            storageNotice = nil
                            vaultModal = .changePassword
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                        Button(L("settings.lock_now")) {
                            storageNotice = nil
                            if hasUnsavedDraftChanges {
                                showLockUnsavedAlert = true
                            } else {
                                model.lockVault()
                                if !model.isLocked {
                                    storageNotice = L("settings.lock_busy_transfer")
                                }
                            }
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                        .disabled(model.isTransferBusy)

                        Spacer()

                        Button(L("settings.disable_encryption")) {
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
                            Label(L("settings.enable_encryption"), systemImage: "lock.shield.fill")
                        }
                        .buttonStyle(AppButtonStyle(.primary, size: .regular))

                        Button {
                            storageNotice = nil
                            vaultModal = .restoreFromICloud
                        } label: {
                            Label(L("settings.restore_from_icloud"), systemImage: "icloud.fill")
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
                    L("settings.remember_unlock", model.biometryDisplayName),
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

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(L("settings.idle_auto_lock"))
                            .font(.system(size: 12.5, weight: .medium))
                        Text(L("settings.idle_auto_lock_sub"))
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    AppSegmentedControl(
                        selection: Binding(
                            get: { model.storageConfig.autoLockMinutes },
                            set: { model.setAutoLockMinutes($0) }
                        ),
                        options: [
                            .init(value: 0, label: L("settings.autolock_off"), icon: "lock.open", tint: .secondary),
                            .init(value: 5, label: L("settings.autolock_5m"), icon: "clock", tint: .accentColor),
                            .init(value: 15, label: L("settings.autolock_15m"), icon: "clock", tint: .accentColor),
                            .init(value: 30, label: L("settings.autolock_30m"), icon: "clock", tint: .accentColor),
                            .init(value: 60, label: L("settings.autolock_60m"), icon: "clock", tint: .accentColor),
                        ],
                        compact: true
                    )
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }

        SettingsSectionCard(L("settings.section.icloud_sync")) {
            VStack(alignment: .leading, spacing: 10) {
                Toggle(
                    L("settings.icloud_toggle"),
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
                    Text(L("settings.icloud_require_enc"))
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    let customPathTrim = model.storageConfig.customICloudDirectoryPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    let customValidationErr = customPathTrim.isEmpty ? nil : CloudSyncService.validateCustomDirectoryPath(customPathTrim).error
                    let targetDir = CloudSyncService.syncDirectoryURL(for: model.storageConfig)?.path
                        ?? (customValidationErr.map { L("settings.icloud_invalid_dir", $0) } ?? L("settings.icloud_not_detected"))
                    Text(L("settings.icloud_dir_hint", targetDir))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(customValidationErr != nil ? .red : .secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(alignment: .leading, spacing: 8) {
                        if model.storageConfig.iCloudSyncEnabled {
                            HStack(spacing: 8) {
                                Button {
                                    Task { await model.syncWithICloudNow() }
                                } label: {
                                    if model.isSyncingCloud {
                                        HStack(spacing: 5) {
                                            ProgressView().controlSize(.mini)
                                            Text(L("settings.syncing"))
                                        }
                                    } else {
                                        Label(L("settings.sync_now"), systemImage: "arrow.triangle.2.circlepath")
                                    }
                                }
                                .buttonStyle(AppButtonStyle(.primary, size: .compact))
                                .disabled(model.isSyncingCloud)

                                Button(L("settings.open_dir")) {
                                    model.revealCloudFolderInFinder()
                                }
                                .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                                Spacer(minLength: 0)
                            }
                        }

                        HStack(spacing: 8) {
                            Button(L("settings.choose_dir")) {
                                model.chooseCustomICloudDirectory { err in
                                    storageNotice = err
                                }
                            }
                            .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                            if !model.storageConfig.customICloudDirectoryPath.isEmpty {
                                Button(L("settings.reset_default_dir")) {
                                    model.resetCustomICloudDirectory()
                                }
                                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                            }

                            Spacer(minLength: 0)
                        }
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
                                Button(L("popover.conflict_action")) {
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

        SettingsSectionCard(L("settings.section.config_keychain")) {
            VStack(alignment: .leading, spacing: 11) {
                Toggle(L("settings.per_wallet_keychain"), isOn: $settings.useKeychainForSecrets)
                    .toggleStyle(AppSwitchStyle())
                    .disabled(model.storageConfig.encryptionEnabled)

                Text(model.storageConfig.encryptionEnabled
                     ? L("settings.per_wallet_keychain_enc_sub")
                     : (settings.useKeychainForSecrets
                        ? L("settings.per_wallet_keychain_on_sub")
                        : L("settings.per_wallet_keychain_off_sub")))
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Button {
                            model.openConfigFile()
                        } label: {
                            Label(L("settings.open_config"), systemImage: "doc.text")
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                        Button {
                            model.revealConfigInFinder()
                        } label: {
                            Label(L("settings.reveal_in_finder"), systemImage: "folder")
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                        Spacer(minLength: 0)
                    }

                    HStack(spacing: 8) {
                        Button {
                            model.reloadConfigFromDisk()
                            dismiss()
                        } label: {
                            Label(L("settings.reload_from_disk"), systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(AppButtonStyle(.secondary, size: .compact))

                        Spacer(minLength: 0)
                    }
                }

                BannerCard(
                    style: model.storageConfig.encryptionEnabled ? .info : .warning,
                    message: model.storageConfig.encryptionEnabled
                        ? L("settings.config_enc_note")
                        : L("settings.config_plain_warn"),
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
                    Text(L("settings.about_summary"))
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
        }

        SoftwareUpdateCard(model: model)

        SettingsSectionCard(L("settings.about_security_model")) {
            SettingsRow(L("settings.about_networks")) {
                Text(L("settings.about_networks_val"))
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
            }
            SettingsDivider()
            SettingsRow(L("settings.about_local_enc")) {
                Text("PBKDF2-HMAC-SHA512 (600k) + AES-256-GCM")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            SettingsDivider()
            SettingsRow(L("settings.about_license")) {
                Text(AppInfo.licenseSPDX)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            SettingsDivider()
            HStack {
                Spacer()
                Button(L("settings.about_full_btn")) {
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
            contactError = L("settings.err.contact_exists")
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
                validationError = contactError ?? L("settings.err.contact_invalid")
                return false
            }
        }
        guard let parsedInterval = Int(intervalInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedInterval >= Settings.minCheckInterval,
              parsedInterval <= Settings.maxCheckInterval else {
            selectedTab = .general
            validationError = L("settings.err.interval", Settings.minCheckInterval, Settings.maxCheckInterval)
            return false
        }

        let triggerTrim = totalTriggerText.trimmingCharacters(in: .whitespaces)
        var parsedTrigger: Double?
        if !triggerTrim.isEmpty {
            guard let v = Double(triggerTrim), v.isFinite, v >= 0 else {
                selectedTab = .general
                validationError = L("settings.err.total_trigger")
                return false
            }
            parsedTrigger = v > 0 ? v : nil
        }

        guard let parsedFactor = Double(factorInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedFactor.isFinite, parsedFactor >= 1.0, parsedFactor <= 3.0 else {
            selectedTab = .transfer
            validationError = L("settings.err.fee_factor")
            return false
        }

        guard let parsedSun = Int(tronFeeLimitInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedSun >= 0 else {
            selectedTab = .transfer
            validationError = L("settings.err.tron_fee")
            return false
        }

        let chainTrim = chainIdInput.trimmingCharacters(in: .whitespaces)
        var parsedChainId: Int?
        if !chainTrim.isEmpty {
            guard let id = Int(chainTrim), id > 0 else {
                selectedTab = .network
                validationError = L("settings.err.chain_id")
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
            validationError = model.lastSaveError ?? L("settings.err.save_failed")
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
