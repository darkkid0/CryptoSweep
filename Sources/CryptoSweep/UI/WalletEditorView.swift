import SwiftUI
import AppKit

// MARK: - Wallet editor

struct WalletEditorView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var localeState = AppLocaleState.shared
    let existing: WalletConfig?
    let initialNotice: String?
    @Environment(\.dismiss) private var dismiss

    @State private var wallet: WalletConfig
    @State private var rawInput: String
    @State private var customDerivationPath: String
    @State private var thresholdInput: String
    @State private var nativeGasReserveInput: String
    @State private var tokenDecimalsInput: String
    @State private var detection: WalletDetectionResult
    @State private var selectedCandidateID: String?
    @State private var tokenPreset = "custom"
    @State private var validationError: String?
    @State private var isProbingBalances = false
    @State private var detectTask: Task<Void, Never>?
    @State private var probeTask: Task<Void, Never>?
    @State private var detectToken = 0
    @State private var userManuallyPickedCandidate = false
    @State private var lastValidNormalizedInput: String
    @State private var lastValidInputMode: WalletInputMode?
    @State private var lastValidSourceKind: WalletDetectionResult.SourceKind?
    @State private var scheduledRawInput: String
    @State private var scheduledDerivationPath: String
    @State private var scheduledPassphrase: String
    @State private var detectedRawInput: String
    @State private var detectedDerivationPath: String
    @State private var detectedPassphrase: String
    @State private var pasteNotice: String?
    @State private var isCreatingVault = false
    @State private var createVaultTask: Task<Void, Never>?
    @State private var createdVaultReport: WalletGenerator.VerificationReport?
    @State private var remoteChangedWarning: String?

    private var isNewWallet: Bool {
        guard let existing else { return true }
        return !model.config.wallets.contains(where: { $0.id == existing.id })
    }

    private static func formatDecimalInput(_ value: Double) -> String {
        guard value.isFinite && value > 0 else { return "" }
        return String(format: "%.12g", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    init(model: AppModel, existing: WalletConfig?, initialNotice: String? = nil) {
        self.model = model
        self.existing = existing
        self.initialNotice = initialNotice
        let testnet = model.config.settings.testnet
        if let existing {
            _wallet = State(initialValue: existing)
            let initialInput = Self.initialInput(for: existing)
            let initialPath = Self.initialCustomDerivationPath(for: existing, testnet: testnet)
            _rawInput = State(initialValue: initialInput)
            _scheduledRawInput = State(initialValue: initialInput)
            _customDerivationPath = State(initialValue: initialPath)
            _scheduledDerivationPath = State(initialValue: initialPath)
            _scheduledPassphrase = State(initialValue: existing.mnemonicPassphrase)
            _detectedRawInput = State(initialValue: initialInput)
            _detectedDerivationPath = State(initialValue: initialPath)
            _detectedPassphrase = State(initialValue: existing.mnemonicPassphrase)
            _thresholdInput = State(initialValue: Self.formatDecimalInput(existing.threshold))
            _nativeGasReserveInput = State(initialValue: Self.formatDecimalInput(existing.nativeGasReserve))
            _tokenDecimalsInput = State(initialValue: String(existing.token?.decimals ?? 6))
            let initialDetection = WalletAutoDetector.detect(
                input: initialInput,
                passphrase: existing.mnemonicPassphrase,
                customDerivationPath: initialPath,
                testnet: testnet
            )
            _detection = State(initialValue: initialDetection)
            _selectedCandidateID = State(initialValue: Self.matchingCandidateID(for: existing, in: initialDetection.candidates, testnet: testnet))
            _lastValidNormalizedInput = State(initialValue: initialDetection.inputMode == nil ? "" : initialDetection.normalizedInput)
            _lastValidInputMode = State(initialValue: initialDetection.inputMode)
            _lastValidSourceKind = State(initialValue: initialDetection.candidates.isEmpty ? nil : initialDetection.sourceKind)
            _tokenPreset = State(initialValue: Self.tokenPresetFor(existing.token, chain: existing.chain))
        } else {
            _wallet = State(initialValue: WalletConfig())
            _rawInput = State(initialValue: "")
            _scheduledRawInput = State(initialValue: "")
            _customDerivationPath = State(initialValue: "")
            _scheduledDerivationPath = State(initialValue: "")
            _scheduledPassphrase = State(initialValue: "")
            _detectedRawInput = State(initialValue: "")
            _detectedDerivationPath = State(initialValue: "")
            _detectedPassphrase = State(initialValue: "")
            _thresholdInput = State(initialValue: "")
            _nativeGasReserveInput = State(initialValue: "")
            _tokenDecimalsInput = State(initialValue: "6")
            _detection = State(initialValue: WalletAutoDetector.detect(input: "", testnet: testnet))
            _selectedCandidateID = State(initialValue: nil)
            _lastValidNormalizedInput = State(initialValue: "")
            _lastValidInputMode = State(initialValue: nil)
            _lastValidSourceKind = State(initialValue: nil)
        }
    }

    nonisolated static func defaultMnemonicDerivationPath(for wallet: WalletConfig, testnet: Bool) -> String {
        switch wallet.chain {
        case .btc:
            let explicitType = wallet.btcAddressType.isEmpty ? nil : BTCAddressType(rawValue: wallet.btcAddressType)
            let pathTrim = wallet.derivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveType = explicitType
                ?? (pathTrim.isEmpty ? nil : BTCAddressType.fromDerivationPath(pathTrim))
                ?? .p2wpkh
            let coin = testnet ? "1'" : "0'"
            switch effectiveType {
            case .p2pkh: return "m/44'/\(coin)/0'/0/0"
            case .p2shP2wpkh: return "m/49'/\(coin)/0'/0/0"
            case .p2wpkh: return "m/84'/\(coin)/0'/0/0"
            }
        case .eth, .erc20:
            return "m/44'/60'/0'/0/0"
        case .tron, .trc20:
            return "m/44'/195'/0'/0/0"
        }
    }

    /// Returns the initial value for the optional custom derivation path field when editing an
    /// existing wallet. Standard BIP-44/49/84/60/195 mnemonic defaults map back to `""` so the
    /// editor stays in per-chain auto-derivation mode (switching chains / probing balances uses
    /// each chain's standard path, while saving unchanged still writes the exact same default).
    nonisolated static func initialCustomDerivationPath(for existing: WalletConfig, testnet: Bool) -> String {
        let trimmedPath = existing.derivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else { return "" }
        if !existing.mnemonic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let standard = defaultMnemonicDerivationPath(for: existing, testnet: testnet)
            return trimmedPath == standard ? "" : trimmedPath
        }
        if !existing.xprv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return trimmedPath
        }
        return ""
    }

    /// Runs `WalletAutoDetector.detect` and automatically clears stale `customDerivationPath`
    /// and `mnemonicPassphrase` whenever a previously recognized secret/address is replaced
    /// with a different recognized input (preventing an old passphrase or path from silently
    /// deriving wrong addresses or appending extra levels onto a newly pasted `xprv`).
    nonisolated static func detectResolvingStalePath(
        input: String,
        passphrase: String,
        customDerivationPath: String,
        testnet: Bool,
        previousValidInputMode: WalletInputMode?,
        previousValidNormalizedInput: String,
        existingInitialInput: String?
    ) -> (result: WalletDetectionResult, effectivePath: String, effectivePassphrase: String, didResetPath: Bool, didResetPassphrase: Bool) {
        let trimmedPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let initial = WalletAutoDetector.detect(
            input: input,
            passphrase: passphrase,
            customDerivationPath: trimmedPath,
            testnet: testnet
        )
        let isUnchangedExistingSecret: Bool = {
            guard let existingInitialInput else { return false }
            return input.trimmingCharacters(in: .whitespacesAndNewlines)
                == existingInitialInput.trimmingCharacters(in: .whitespacesAndNewlines)
        }()
        let sameSecret = (previousValidInputMode != nil)
            && (previousValidInputMode == initial.inputMode)
            && (previousValidNormalizedInput == initial.normalizedInput)
        let secretChanged: Bool = (previousValidInputMode != nil)
            ? !sameSecret
            : (existingInitialInput != nil && !isUnchangedExistingSecret)

        if initial.inputMode != nil,
           secretChanged,
           (!trimmedPath.isEmpty || !passphrase.isEmpty) {
            let rerun = WalletAutoDetector.detect(
                input: input,
                passphrase: "",
                customDerivationPath: "",
                testnet: testnet
            )
            return (
                result: rerun,
                effectivePath: "",
                effectivePassphrase: "",
                didResetPath: !trimmedPath.isEmpty,
                didResetPassphrase: !passphrase.isEmpty
            )
        }
        return (
            result: initial,
            effectivePath: customDerivationPath,
            effectivePassphrase: passphrase,
            didResetPath: false,
            didResetPassphrase: false
        )
    }

    private static func initialInput(for wallet: WalletConfig) -> String {
        if !wallet.mnemonic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return wallet.mnemonic }
        if !wallet.xprv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return wallet.xprv }
        if !wallet.privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return wallet.privateKey }
        return wallet.addressOverride
    }

    private static func matchingCandidateID(for wallet: WalletConfig, in candidates: [WalletCandidate], testnet: Bool) -> String? {
        guard !candidates.isEmpty else { return nil }
        if wallet.chain == .btc {
            let effectiveType: BTCAddressType?
            if !wallet.btcAddressType.isEmpty {
                effectiveType = BTCAddressType(rawValue: wallet.btcAddressType)
            } else {
                effectiveType = WalletResolver.resolve(wallet, testnet: testnet).btcType
            }
            if let effectiveType,
               let exact = candidates.first(where: { $0.chain == .btc && $0.btcAddressType == effectiveType }) {
                return exact.id
            }
            return candidates.first(where: { $0.chain == .btc })?.id ?? candidates.first?.id
        }
        return candidates.first(where: { $0.chain == wallet.chain })?.id ?? candidates.first?.id
    }

    var body: some View {
        let _ = localeState.revision
        VStack(spacing: 0) {
            SheetHeader(
                icon: isNewWallet ? "plus.circle.fill" : "pencil.circle.fill",
                tint: .accentColor,
                title: isNewWallet ? L("editor.add_title") : L("editor.edit_title"),
                subtitle: L("editor.subtitle")
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let remoteChangedWarning {
                        BannerCard(style: .warning, title: L("editor.remote_updated"), message: remoteChangedWarning, selectable: false)
                    }
                    if let initialNotice, !initialNotice.isEmpty {
                        BannerCard(style: .warning, title: L("editor.complete_auto_config"), message: initialNotice, selectable: false)
                    }

                    SettingsSectionCard(L("editor.section.basic")) {
                        SettingsRow(L("editor.name_label"), subtitle: L("editor.name_sub")) {
                            AppTextField(placeholder: L("editor.name_placeholder"), text: $wallet.name)
                                .frame(width: 260)
                        }
                    }

                    SettingsSectionCard(L("editor.section.import")) {
                        VStack(alignment: .leading, spacing: 10) {
                            AppMultilineTextField(
                                placeholder: L("editor.secret_placeholder"),
                                text: $rawInput,
                                monospaced: true,
                                minLines: 2,
                                maxLines: 4,
                                minHeight: 64
                            )
                            .disabled(isCreatingVault)
                            .onChange(of: rawInput) { newValue in
                                guard newValue != scheduledRawInput else { return }
                                pasteNotice = nil
                                scheduleDetect(immediate: false)
                            }

                            HStack(spacing: 8) {
                                Button {
                                    pasteFromClipboard()
                                } label: {
                                    Label(L("editor.paste_clipboard"), systemImage: "doc.on.clipboard")
                                }
                                .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                                .disabled(isCreatingVault)

                                if !rawInput.isEmpty {
                                    Button {
                                        scheduledRawInput = ""
                                        rawInput = ""
                                        scheduledDerivationPath = ""
                                        customDerivationPath = ""
                                        scheduledPassphrase = ""
                                        wallet.mnemonic = ""
                                        wallet.mnemonicPassphrase = ""
                                        wallet.xprv = ""
                                        wallet.privateKey = ""
                                        wallet.addressOverride = ""
                                        wallet.derivationPath = ""
                                        lastValidNormalizedInput = ""
                                        lastValidInputMode = nil
                                        lastValidSourceKind = nil
                                        createdVaultReport = nil
                                        pasteNotice = nil
                                        scheduleDetect(immediate: true)
                                    } label: {
                                        Label(L("common.clear"), systemImage: "xmark.circle")
                                    }
                                    .buttonStyle(AppButtonStyle(.subtle, size: .compact))
                                    .disabled(isCreatingVault)
                                }

                                Spacer()

                                if detection.candidates.count > 1 {
                                    Button {
                                        startProbeBalances(forceAutoSelect: true)
                                    } label: {
                                        if isProbingBalances {
                                            HStack(spacing: 5) {
                                                ProgressView().controlSize(.mini)
                                                Text(L("editor.detecting"))
                                            }
                                        } else {
                                            Label(L("editor.probe_balance"), systemImage: "magnifyingglass")
                                        }
                                    }
                                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                                    .disabled(isProbingBalances || isCreatingVault)
                                    .help(L("editor.probe_privacy_note"))
                                }
                            }

                            if let pasteNotice {
                                BannerCard(style: .warning, message: pasteNotice, selectable: false)
                            }

                            detectionBanner
                        }
                        .padding(14)

                        if detection.isMnemonic {
                            SettingsDivider()
                            SettingsRow(L("editor.passphrase_label"), subtitle: L("editor.passphrase_sub")) {
                                AppTextField(placeholder: L("editor.passphrase_placeholder"), text: $wallet.mnemonicPassphrase)
                                    .frame(width: 260)
                                    .disabled(isCreatingVault)
                                    .onChange(of: wallet.mnemonicPassphrase) { newValue in
                                        guard newValue != scheduledPassphrase else { return }
                                        scheduleDetect(immediate: false)
                                    }
                            }
                        }

                        if detection.supportsDerivationPath {
                            SettingsDivider()
                            SettingsRow(
                                L("editor.path_label"),
                                subtitle: detection.isMnemonic ? L("editor.path_sub_mnemonic") : L("editor.path_sub_xprv")
                            ) {
                                AppTextField(
                                    placeholder: detection.isMnemonic ? L("editor.path_placeholder_mnemonic") : L("editor.path_placeholder_xprv"),
                                    text: $customDerivationPath,
                                    monospaced: true
                                )
                                .frame(width: 260)
                                .disabled(isCreatingVault)
                                .onChange(of: customDerivationPath) { newValue in
                                    guard newValue != scheduledDerivationPath else { return }
                                    scheduleDetect(immediate: false)
                                }
                            }
                        }
                    }

                    if !detection.candidates.isEmpty {
                        SettingsSectionCard(L("editor.section.chain")) {
                            VStack(spacing: 8) {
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
                            .disabled(isCreatingVault)
                            .padding(12)
                        }
                    }

                    if wallet.chain == .erc20 || wallet.chain == .trc20 {
                        SettingsSectionCard(L("editor.section.token")) {
                            SettingsRow(L("editor.preset_token"), subtitle: L("editor.preset_token_sub")) {
                                AppSegmentedControl(
                                    selection: tokenPresetBinding,
                                    options: tokenPresetOptions,
                                    height: 30
                                )
                            }
                            SettingsDivider()
                            SettingsRow(L("editor.token_symbol"), subtitle: L("editor.token_symbol_sub")) {
                                AppTextField(placeholder: L("editor.token_symbol_placeholder"), text: tokenSymbolBinding)
                                    .frame(width: 176)
                            }
                            SettingsDivider()
                            VStack(alignment: .leading, spacing: 6) {
                                Text(L("editor.token_contract"))
                                    .font(.system(size: 12.5, weight: .medium))
                                AppTextField(
                                    placeholder: wallet.chain == .trc20 ? L("editor.token_contract_tron_placeholder") : "0x…",
                                    text: tokenContractBinding,
                                    monospaced: true
                                )
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            SettingsDivider()
                            SettingsRow(L("editor.token_decimals"), subtitle: L("editor.token_decimals_sub")) {
                                AppTextField(placeholder: "0–18", text: $tokenDecimalsInput, alignment: .trailing)
                                    .frame(width: 100)
                                    .onChange(of: tokenDecimalsInput) { newValue in
                                        userManuallyPickedCandidate = true
                                        if let d = Int(newValue.trimmingCharacters(in: .whitespacesAndNewlines)), (0...18).contains(d) {
                                            var token = wallet.token ?? TokenConfig()
                                            token.decimals = d
                                            wallet.token = token
                                            tokenPreset = Self.tokenPresetFor(token, chain: wallet.chain, decimalsInput: newValue)
                                        } else {
                                            tokenPreset = "custom"
                                        }
                                    }
                            }
                            SettingsDivider()
                            SettingsRow(L("editor.price_id_label"), subtitle: L("editor.price_id_sub")) {
                                AppTextField(placeholder: L("editor.price_id_placeholder"), text: tokenPriceIdBinding)
                                    .frame(width: 220)
                            }
                        }
                    }

                    SettingsSectionCard(L("editor.section.monitor_auto")) {
                        Toggle(L("editor.enable_monitor"), isOn: $wallet.enabled)
                            .toggleStyle(AppSwitchStyle())
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)

                        SettingsDivider()

                        SettingsRow(L("editor.mark_vault"), subtitle: L("editor.mark_vault_sub")) {
                            Toggle("", isOn: $wallet.isVault)
                                .labelsHidden()
                                .toggleStyle(AppSwitchStyle(expand: false))
                                .disabled(isCreatingVault)
                                .onChange(of: wallet.isVault) { isVault in
                                    if isVault {
                                        wallet.sweepEnabled = false
                                        createdVaultReport = nil
                                    }
                                }
                        }

                        if !wallet.isVault {
                            let baseChain = WalletGenerator.baseChain(for: wallet.chain)
                            let previewAddress = currentResolvedAddress()
                            let savedTargets = model.savedDestinations(for: baseChain, excludingSource: previewAddress)

                            SettingsDivider()

                            SettingsRow(L("editor.threshold_label"), subtitle: L("editor.threshold_sub")) {
                                AppTextField(
                                    placeholder: "0",
                                    text: $thresholdInput,
                                    suffix: activeAmountSymbol,
                                    alignment: .trailing
                                )
                                .frame(width: 176)
                                .onChange(of: thresholdInput) { newValue in
                                    let t = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                    if t.isEmpty {
                                        wallet.threshold = 0
                                    } else if let v = Double(t), v.isFinite, v >= 0 {
                                        wallet.threshold = v
                                    }
                                }
                            }

                            SettingsDivider()

                            VStack(alignment: .leading, spacing: 9) {
                                Text(L("editor.target_wallet"))
                                    .font(.system(size: 12.5, weight: .medium))

                                HStack(spacing: 8) {
                                    if !savedTargets.isEmpty {
                                        AppActionMenuButton(
                                            title: L("editor.choose_saved", savedTargets.count),
                                            icon: "book.closed",
                                            items: savedTargets.map { dest in
                                                .init(
                                                    id: dest.id,
                                                    title: "\(dest.label) [\(dest.sourceBadge)] · \(Format.shortAddress(dest.address))"
                                                ) {
                                                    wallet.targetAddress = dest.address
                                                    wallet.autoTransferPausedReason = nil
                                                }
                                            }
                                        )
                                    }
                                    Button {
                                        createAndBindVaultWallet(baseChain: baseChain)
                                    } label: {
                                        if isCreatingVault {
                                            HStack(spacing: 4) {
                                                ProgressView().controlSize(.mini)
                                                Text(L("editor.creating_vault"))
                                            }
                                        } else {
                                            Label(L("editor.create_verify_vault"), systemImage: "checkmark.shield.fill")
                                        }
                                    }
                                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                                    .disabled(isCreatingVault || isProbingBalances || !detection.isRecognized)
                                    .help(
                                        isProbingBalances
                                            ? L("editor.probing_chain_wait")
                                            : (detection.isRecognized ? L("editor.create_vault_help") : L("editor.need_chain_first_help"))
                                    )
                                    Spacer(minLength: 0)
                                }

                                AppTextField(
                                    placeholder: targetPrompt(for: wallet.chain),
                                    text: $wallet.targetAddress,
                                    monospaced: true
                                )
                                .onChange(of: wallet.targetAddress) { newVal in
                                    wallet.autoTransferPausedReason = nil
                                    if !newVal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                        userManuallyPickedCandidate = true
                                    }
                                }

                                if let report = createdVaultReport {
                                    VStack(alignment: .leading, spacing: 5) {
                                        HStack(spacing: 6) {
                                            Image(systemName: report.isLocallyVerified ? "checkmark.shield.fill" : "xmark.shield.fill")
                                                .foregroundColor(report.isLocallyVerified ? .green : .red)
                                            Text(report.isLocallyVerified
                                                 ? L("editor.vault_created_bound", report.wallet.name)
                                                 : L("editor.vault_verify_failed"))
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundColor(report.isLocallyVerified ? .green : .red)
                                            Spacer()
                                            if report.isLocallyVerified {
                                                Button(L("editor.export_backup")) {
                                                    model.exportWalletBackup(report.wallet)
                                                }
                                                .buttonStyle(AppButtonStyle(.secondary, size: .mini))
                                            }
                                        }
                                        ForEach(report.steps) { s in
                                            Text("\(s.passed ? "✓" : (s.isAdvisory ? "ℹ️" : "✗")) \(s.title): \(s.detail)")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.secondary)
                                        }
                                        if let warn = report.warning {
                                            Text("⚠️ \(warn)")
                                                .font(.system(size: 10.5))
                                                .foregroundColor(.orange)
                                        }
                                    }
                                    .padding(10)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill((report.isLocallyVerified ? Color.green : Color.red).opacity(0.08))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .strokeBorder((report.isLocallyVerified ? Color.green : Color.red).opacity(0.22), lineWidth: 0.75)
                                    )
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 12)

                            SettingsDivider()

                            SettingsRow(
                                L("editor.sweep_mode"),
                                subtitle: wallet.sweepMode == .all ? L("editor.sweep_mode_all_sub") : L("editor.sweep_mode_excess_sub")
                            ) {
                                AppSegmentedControl(
                                    selection: $wallet.sweepMode,
                                    options: [
                                        .init(value: SweepMode.all, label: L("common.all_transfer"), icon: "arrow.up.right.circle.fill", tint: .accentColor),
                                        .init(value: SweepMode.excess, label: L("common.keep_threshold"), icon: "chart.bar.fill", tint: .orange),
                                    ],
                                    height: 30
                                )
                            }

                            if wallet.chain == .eth || wallet.chain == .tron {
                                let evmNativeSym = model.effectiveEvmChainId.map { EVMNetworkPreset.metadata(for: $0).nativeSymbol } ?? "ETH"
                                let nativeSym = wallet.chain == .tron ? "TRX" : evmNativeSym

                                SettingsDivider()

                                SettingsRow(L("editor.include_tokens"), subtitle: L("editor.include_tokens_sub")) {
                                    Toggle("", isOn: $wallet.includeExtraTokensOnAutoTransfer)
                                        .labelsHidden()
                                        .toggleStyle(AppSwitchStyle(expand: false))
                                }

                                SettingsDivider()

                                SettingsRow(L("editor.gas_reserve"), subtitle: L("editor.gas_reserve_sub", nativeSym)) {
                                    AppTextField(
                                        placeholder: "0",
                                        text: $nativeGasReserveInput,
                                        suffix: nativeSym,
                                        alignment: .trailing
                                    )
                                    .frame(width: 156)
                                    .onChange(of: nativeGasReserveInput) { newValue in
                                        let t = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                        if t.isEmpty {
                                            wallet.nativeGasReserve = 0
                                        } else if let v = Double(t), v.isFinite, v >= 0 {
                                            wallet.nativeGasReserve = v
                                        }
                                    }
                                }
                            }

                            SettingsDivider()

                            SettingsRow(L("editor.enable_auto_wallet"), subtitle: L("editor.enable_auto_wallet_sub")) {
                                Toggle("", isOn: $wallet.sweepEnabled)
                                    .labelsHidden()
                                    .toggleStyle(AppSwitchStyle(expand: false))
                                    .onChange(of: wallet.sweepEnabled) { enabled in
                                        if enabled {
                                            wallet.autoTransferPausedReason = nil
                                        }
                                    }
                            }

                            editorReadinessBanner
                        }

                        SettingsDivider()

                        SettingsRow(L("editor.price_id_override"), subtitle: L("editor.price_id_override_sub")) {
                            AppTextField(placeholder: L("editor.price_id_override_placeholder"), text: $wallet.priceId)
                                .frame(width: 240)
                        }
                    }

                    let exportableWallet = currentBackupWalletSnapshot()
                    if !exportableWallet.isQueryOnly {
                        SettingsSectionCard(L("editor.section.backup")) {
                            VStack(alignment: .leading, spacing: 10) {
                                if wallet.generated {
                                    Text(L("editor.generated_note", wallet.generatedAt))
                                        .font(.system(size: 11.5))
                                        .foregroundColor(.secondary)
                                }
                                HStack {
                                    Button {
                                        model.exportWalletBackup(exportableWallet)
                                    } label: {
                                        Label(L("editor.export_backup_file"), systemImage: "square.and.arrow.up")
                                    }
                                    .buttonStyle(AppButtonStyle(.secondary, size: .compact))
                                    Spacer()
                                }
                                BannerCard(
                                    style: .warning,
                                    message: L("editor.backup_warn"),
                                    selectable: false
                                )
                            }
                            .padding(14)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(Color(nsColor: .windowBackgroundColor))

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
                Button(L("common.cancel")) {
                    detectTask?.cancel()
                    probeTask?.cancel()
                    createVaultTask?.cancel()
                    dismiss()
                }
                .buttonStyle(AppButtonStyle(.secondary, size: .regular))
                .keyboardShortcut(.cancelAction)
                .disabled(isCreatingVault)

                Button(isNewWallet ? L("common.add") : L("common.save")) {
                    saveWallet()
                }
                .buttonStyle(AppButtonStyle(.primary, size: .regular))
                .keyboardShortcut(.defaultAction)
                .disabled(isCreatingVault)
            }
        }
        .frame(width: 600)
        .frame(minHeight: 560, maxHeight: 740)
        .interactiveDismissDisabled(isCreatingVault)
        .onChange(of: model.cloudPullEpoch) { _ in
            guard let existing else { return }
            if let live = model.config.wallets.first(where: { $0.id == existing.id }) {
                if live != existing {
                    remoteChangedWarning = L("editor.remote_updated_msg")
                }
            } else {
                remoteChangedWarning = L("editor.remote_deleted_msg")
            }
        }
        .onDisappear {
            detectTask?.cancel()
            probeTask?.cancel()
            createVaultTask?.cancel()
        }
    }

    private var activeAmountSymbol: String {
        switch wallet.chain {
        case .btc: return "BTC"
        case .eth: return model.effectiveEvmChainId.map { EVMNetworkPreset.metadata(for: $0).nativeSymbol } ?? "ETH"
        case .tron: return "TRX"
        case .erc20, .trc20:
            let sym = (wallet.token?.symbol ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return sym.isEmpty ? "TOKEN" : sym
        }
    }

    private var tokenPresetOptions: [AppSegmentedControl<String>.Option] {
        if wallet.chain == .trc20 {
            return [
                .init(value: "usdt", label: "USDT (TRC20)", monogram: "₮", tint: Color(red: 0.15, green: 0.63, blue: 0.48)),
                .init(value: "custom", label: L("common.custom"), icon: "slider.horizontal.3", tint: .secondary),
            ]
        } else {
            return [
                .init(value: "usdt", label: "USDT", monogram: "₮", tint: Color(red: 0.15, green: 0.63, blue: 0.48)),
                .init(value: "usdc", label: "USDC", monogram: "$", tint: Color(red: 0.16, green: 0.46, blue: 0.82)),
                .init(value: "custom", label: L("common.custom"), icon: "slider.horizontal.3", tint: .secondary),
            ]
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
            message: detection.hintText ?? (detection.sourceKind == .empty ? L("editor.import_hint") : ""),
            selectable: false
        )
    }

    // MARK: - Paste & detection actions

    private func pasteFromClipboard() {
        guard let trimmed = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            pasteNotice = L("common.clipboard_empty")
            return
        }
        pasteNotice = nil
        scheduledRawInput = trimmed
        rawInput = trimmed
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
        scheduledRawInput = inputSnapshot
        scheduledDerivationPath = pathSnapshot
        scheduledPassphrase = passphraseSnapshot
        let testnet = model.config.settings.testnet
        let previousValidKind = lastValidSourceKind
        let previousValidMode = lastValidInputMode
        let previousValidNormalized = lastValidNormalizedInput
        let existingInitialInput = existing.map(Self.initialInput(for:))
        let shouldAutoProbe = existingInitialInput == nil
            || inputSnapshot.trimmingCharacters(in: .whitespacesAndNewlines) != existingInitialInput!.trimmingCharacters(in: .whitespacesAndNewlines)

        detectTask = Task {
            if !immediate {
                try? await Task.sleep(nanoseconds: 150_000_000)
            }
            guard !Task.isCancelled else { return }
            let resolvedDetect = await Task.detached(priority: .userInitiated) {
                Self.detectResolvingStalePath(
                    input: inputSnapshot,
                    passphrase: passphraseSnapshot,
                    customDerivationPath: pathSnapshot,
                    testnet: testnet,
                    previousValidInputMode: previousValidMode,
                    previousValidNormalizedInput: previousValidNormalized,
                    existingInitialInput: existingInitialInput
                )
            }.value
            guard !Task.isCancelled, myToken == detectToken else { return }
            detectTask = nil
            let result = resolvedDetect.result
            if resolvedDetect.didResetPath {
                scheduledDerivationPath = ""
                customDerivationPath = ""
            }
            if resolvedDetect.didResetPassphrase {
                scheduledPassphrase = ""
                wallet.mnemonicPassphrase = ""
            }
            detectedRawInput = inputSnapshot
            detectedDerivationPath = resolvedDetect.didResetPath ? "" : pathSnapshot
            detectedPassphrase = resolvedDetect.didResetPassphrase ? "" : passphraseSnapshot
            detection = result
            validationError = nil

            guard !result.candidates.isEmpty else {
                selectedCandidateID = nil
                return
            }

            let sameSecretAndKind = (previousValidKind == result.sourceKind)
                && (previousValidNormalized == result.normalizedInput)
            let isUnchangedExistingSecret = (existingInitialInput != nil)
                && (inputSnapshot.trimmingCharacters(in: .whitespacesAndNewlines) == existingInitialInput!.trimmingCharacters(in: .whitespacesAndNewlines))
            let treatAsSameSecret = sameSecretAndKind || (previousValidKind == nil && isUnchangedExistingSecret)
            lastValidSourceKind = result.sourceKind
            lastValidInputMode = result.inputMode
            lastValidNormalizedInput = result.normalizedInput

            if !treatAsSameSecret {
                userManuallyPickedCandidate = false
            }
            // Read live `selectedCandidateID` after await so manual candidate clicks during
            // debounce or PBKDF2 derivation are never clobbered by a pre-await snapshot.
            let preferredID: String? = treatAsSameSecret
                ? (selectedCandidateID ?? Self.matchingCandidateID(for: wallet, in: result.candidates, testnet: testnet))
                : nil
            if let pref = preferredID,
               let keep = result.candidates.first(where: { $0.id == pref }) {
                selectedCandidateID = keep.id
                applyCandidate(keep, preserveExistingToken: keep.chain == wallet.chain)
            } else {
                let chosen = result.candidates.first!
                selectedCandidateID = chosen.id
                applyCandidate(chosen, preserveExistingToken: existing != nil && treatAsSameSecret)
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
            hintText: L("editor.probing_msg")
        )

        let testnet = model.config.settings.testnet
        probeTask = Task {
            let probed = await WalletAutoDetector.probeBalances(
                candidates: snapshotCandidates,
                providers: providers,
                testnet: testnet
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
            if !userManuallyPickedCandidate,
               !isCreatingVault,
               let bestID = probed.bestCandidateID,
               let best = probed.candidates.first(where: { $0.id == bestID }) {
                selectedCandidateID = bestID
                applyCandidate(best, preserveExistingToken: false)
                if best.chain == .erc20, let tok = probed.tokenOverrideForERC20 {
                    wallet.token = tok
                    tokenDecimalsInput = String(tok.decimals)
                    tokenPreset = Self.tokenPresetFor(tok, chain: .erc20, decimalsInput: tokenDecimalsInput)
                } else if best.chain == .trc20, let tok = probed.tokenOverrideForTRC20 {
                    wallet.token = tok
                    tokenDecimalsInput = String(tok.decimals)
                    tokenPreset = Self.tokenPresetFor(tok, chain: .trc20, decimalsInput: tokenDecimalsInput)
                }
            }
        }
    }

    private func applyCandidate(_ candidate: WalletCandidate, preserveExistingToken: Bool) {
        let previousChain = wallet.chain
        if WalletGenerator.baseChain(for: candidate.chain) != WalletGenerator.baseChain(for: previousChain) {
            createdVaultReport = nil
        }
        wallet.chain = candidate.chain
        wallet.btcAddressType = (candidate.chain == .btc) ? (candidate.btcAddressType?.rawValue ?? "") : ""
        switch candidate.chain {
        case .erc20:
            if !preserveExistingToken || wallet.token == nil || (previousChain != .erc20 && TRONAddress.parse(wallet.token?.contract ?? "") != nil) {
                wallet.token = candidate.token ?? TokenConfig.usdt
                tokenDecimalsInput = String(wallet.token?.decimals ?? 6)
            }
            tokenPreset = Self.tokenPresetFor(wallet.token, chain: .erc20, decimalsInput: tokenDecimalsInput)
        case .trc20:
            if !preserveExistingToken || wallet.token == nil || (previousChain != .trc20 && ETHAddress.parse(wallet.token?.contract ?? "") != nil) {
                wallet.token = candidate.token ?? TokenConfig.tronUsdt
                tokenDecimalsInput = String(wallet.token?.decimals ?? 6)
            }
            tokenPreset = Self.tokenPresetFor(wallet.token, chain: .trc20, decimalsInput: tokenDecimalsInput)
        case .btc, .eth, .tron:
            wallet.token = nil
            tokenPreset = "custom"
        }
        syncWalletFromSelection()
    }

    /// Returns a safe snapshot for backup export without ever clobbering existing credentials
    /// when `rawInput` was temporarily cleared or invalid.
    private func currentBackupWalletSnapshot() -> WalletConfig {
        if detection.isRecognized, let mode = detection.inputMode, mode != .addressOnly {
            var copy = wallet
            copy.mnemonic = ""
            copy.xprv = ""
            copy.privateKey = ""
            copy.addressOverride = ""
            switch mode {
            case .mnemonic:
                copy.mnemonic = detection.normalizedInput
                let trimmedPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedPath.isEmpty {
                    copy.derivationPath = trimmedPath
                } else if let cand = detection.candidates.first(where: { $0.id == selectedCandidateID }) {
                    copy.derivationPath = cand.derivationPath
                }
            case .xprv:
                copy.xprv = detection.normalizedInput
                copy.mnemonicPassphrase = ""
                copy.derivationPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
            case .privateKey:
                copy.privateKey = detection.normalizedInput
                copy.mnemonicPassphrase = ""
                copy.derivationPath = ""
            case .addressOnly:
                copy.mnemonicPassphrase = ""
                break
            }
            return copy
        }
        if let existing, !existing.isQueryOnly && rawInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return existing
        }
        return WalletConfig()
    }

    private func syncWalletFromSelection() {
        let mode = detection.inputMode
        let input = detection.normalizedInput
        guard let mode else { return }
        wallet.mnemonic = ""
        wallet.xprv = ""
        wallet.privateKey = ""
        wallet.addressOverride = ""
        if mode != .mnemonic {
            wallet.mnemonicPassphrase = ""
        }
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
        }
    }

    private func saveWallet() {
        // Supersede any in-flight detection or balance probe up front so early validation
        // failures can never have their error erased or selected chain overwritten.
        detectTask?.cancel()
        detectTask = nil
        probeTask?.cancel()
        isProbingBalances = false
        detectToken += 1
        scheduledRawInput = rawInput
        scheduledDerivationPath = customDerivationPath
        scheduledPassphrase = wallet.mnemonicPassphrase

        // Resolve the latest wallet input & chain FIRST so chain-specific fields validate against the target chain.
        let resolvedDetect = Self.detectResolvingStalePath(
            input: rawInput,
            passphrase: wallet.mnemonicPassphrase,
            customDerivationPath: customDerivationPath,
            testnet: model.config.settings.testnet,
            previousValidInputMode: lastValidInputMode,
            previousValidNormalizedInput: lastValidNormalizedInput,
            existingInitialInput: existing.map(Self.initialInput(for:))
        )
        let latest = resolvedDetect.result
        if resolvedDetect.didResetPath {
            scheduledDerivationPath = ""
            customDerivationPath = ""
        }
        if resolvedDetect.didResetPassphrase {
            scheduledPassphrase = ""
            wallet.mnemonicPassphrase = ""
        }
        detectedRawInput = rawInput
        detectedDerivationPath = customDerivationPath
        detectedPassphrase = wallet.mnemonicPassphrase
        detection = latest
        guard latest.isRecognized else {
            validationError = latest.badgeText
            return
        }
        lastValidSourceKind = latest.sourceKind
        lastValidInputMode = latest.inputMode
        lastValidNormalizedInput = latest.normalizedInput
        if let selID = selectedCandidateID,
           let cand = latest.candidates.first(where: { $0.id == selID }) {
            applyCandidate(cand, preserveExistingToken: true)
        } else if let first = latest.candidates.first {
            selectedCandidateID = first.id
            applyCandidate(first, preserveExistingToken: true)
        }

        // Vault wallets hide threshold / target / reserve controls — clear them cleanly rather
        // than failing validation on hidden fields or leaking stale auto-transfer policy onto vaults.
        if wallet.isVault {
            wallet.sweepEnabled = false
            wallet.threshold = 0
            wallet.targetAddress = ""
            wallet.nativeGasReserve = 0
            wallet.includeExtraTokensOnAutoTransfer = false
            wallet.autoTransferPausedReason = nil
        } else {
            // Parse string-backed numeric fields directly so macOS 13 never discards uncommitted TextField edits.
            let threshTrim = thresholdInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if threshTrim.isEmpty {
                wallet.threshold = 0
            } else if let parsed = Double(threshTrim), parsed.isFinite, parsed >= 0 {
                wallet.threshold = parsed
            } else {
                validationError = L("editor.err_threshold")
                return
            }

            if wallet.chain == .eth || wallet.chain == .tron {
                let reserveTrim = nativeGasReserveInput.trimmingCharacters(in: .whitespacesAndNewlines)
                if reserveTrim.isEmpty {
                    wallet.nativeGasReserve = 0
                } else if let parsed = Double(reserveTrim), parsed.isFinite, parsed >= 0 {
                    wallet.nativeGasReserve = parsed
                } else {
                    validationError = L("editor.err_gas_reserve")
                    return
                }
            } else {
                // Clear native-only fields when switching away from ETH/TRON so stale values cannot leak.
                wallet.nativeGasReserve = 0
                wallet.includeExtraTokensOnAutoTransfer = false
            }
        }

        if wallet.chain == .erc20 || wallet.chain == .trc20 {
            let decTrim = tokenDecimalsInput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let dec = Int(decTrim), (0...18).contains(dec) else {
                validationError = L("editor.err_decimals")
                return
            }
            var tok = wallet.token ?? TokenConfig()
            tok.decimals = dec
            wallet.token = tok
        }

        if let existing {
            // Preserve the accompanying privateKey backup on auto-generated mnemonic vaults when
            // the mnemonic, passphrase, derivation path, and chain are unchanged.
            if !existing.mnemonic.isEmpty
                && wallet.mnemonic == existing.mnemonic
                && wallet.mnemonicPassphrase == existing.mnemonicPassphrase
                && wallet.derivationPath == existing.derivationPath
                && wallet.chain == existing.chain
                && !existing.privateKey.isEmpty {
                wallet.privateKey = existing.privateKey
            }
            let testnet = model.config.settings.testnet
            let oldRes = WalletResolver.resolve(existing, testnet: testnet)
            let newRes = WalletResolver.resolve(wallet, testnet: testnet)
            let cryptographicIdentityChanged = existing.chain != wallet.chain
                || oldRes.error != nil
                || newRes.error != nil
                || oldRes.address != newRes.address
                || oldRes.privateKey != newRes.privateKey
                || oldRes.btcType != newRes.btcType
                || oldRes.btcCompressed != newRes.btcCompressed
            if cryptographicIdentityChanged || wallet.isQueryOnly {
                wallet.verifiedLocally = false
                wallet.generated = false
                wallet.generatedBy = ""
                wallet.generatedAt = ""
            }
        } else if wallet.isQueryOnly {
            wallet.verifiedLocally = false
            wallet.generated = false
        }
        if let error = WalletResolver.validate(wallet, testnet: model.config.settings.testnet) {
            validationError = error
            return
        }
        let finalResolved = WalletResolver.resolve(wallet, testnet: model.config.settings.testnet)
        wallet.cachedAddress = (finalResolved.error == nil) ? finalResolved.address : ""
        if wallet.sweepEnabled {
            let previewRT = WalletRuntime(configID: wallet.id, resolved: finalResolved)
            let readiness = MonitorEngine.evaluateAutoTransferReadiness(
                rt: previewRT,
                settings: model.config.settings,
                allWallets: model.config.wallets,
                addressBook: model.config.addressBook
            )
            if !readiness.isReady {
                validationError = readiness.issues.first ?? L("editor.err_auto_not_ready")
                return
            }
        }
        if model.saveWallet(wallet) {
            dismiss()
        } else {
            validationError = model.lastSaveError ?? L("editor.err_save_failed")
        }
    }

    nonisolated static func tokenPresetFor(
        _ token: TokenConfig?,
        chain: Chain,
        decimalsInput: String? = nil
    ) -> String {
        guard let token else { return "custom" }
        if let decimalsInput {
            guard let parsed = Int(decimalsInput.trimmingCharacters(in: .whitespacesAndNewlines)),
                  (0...18).contains(parsed),
                  parsed == token.decimals else {
                return "custom"
            }
        }
        let raw = token.contract.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "custom" }
        let sym = token.symbol.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let pid = token.priceId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch chain {
        case .erc20:
            guard let parsed = ETHAddress.parse(raw) else { return "custom" }
            if parsed == ETHAddress.parse(TokenConfig.usdt.contract),
               sym == TokenConfig.usdt.symbol,
               token.decimals == TokenConfig.usdt.decimals,
               pid == TokenConfig.usdt.priceId {
                return "usdt"
            }
            if parsed == ETHAddress.parse(TokenConfig.usdc.contract),
               sym == TokenConfig.usdc.symbol,
               token.decimals == TokenConfig.usdc.decimals,
               pid == TokenConfig.usdc.priceId {
                return "usdc"
            }
            return "custom"
        case .trc20:
            guard let parsed = TRONAddress.parse(raw) else { return "custom" }
            if parsed == TRONAddress.parse(TokenConfig.tronUsdt.contract),
               sym == TokenConfig.tronUsdt.symbol,
               token.decimals == TokenConfig.tronUsdt.decimals,
               pid == TokenConfig.tronUsdt.priceId {
                return "usdt"
            }
            return "custom"
        case .btc, .eth, .tron:
            return "custom"
        }
    }

    // MARK: token bindings

    private var tokenPresetBinding: Binding<String> {
        Binding(
            get: { tokenPreset },
            set: { newPreset in
                userManuallyPickedCandidate = true
                tokenPreset = newPreset
                applyTokenPreset(newPreset)
            }
        )
    }

    private var tokenSymbolBinding: Binding<String> {
        Binding(get: { wallet.token?.symbol ?? "" },
                set: { newValue in
                    userManuallyPickedCandidate = true
                    var token = wallet.token ?? TokenConfig()
                    token.symbol = newValue
                    wallet.token = token
                    tokenPreset = Self.tokenPresetFor(token, chain: wallet.chain, decimalsInput: tokenDecimalsInput)
                })
    }

    private var tokenContractBinding: Binding<String> {
        Binding(get: { wallet.token?.contract ?? "" },
                set: { newValue in
                    userManuallyPickedCandidate = true
                    var token = wallet.token ?? TokenConfig()
                    token.contract = newValue
                    wallet.token = token
                    tokenPreset = Self.tokenPresetFor(token, chain: wallet.chain, decimalsInput: tokenDecimalsInput)
                })
    }

    private var tokenPriceIdBinding: Binding<String> {
        Binding(get: { wallet.token?.priceId ?? "" },
                set: { newValue in
                    userManuallyPickedCandidate = true
                    var token = wallet.token ?? TokenConfig()
                    token.priceId = newValue
                    wallet.token = token
                    tokenPreset = Self.tokenPresetFor(token, chain: wallet.chain, decimalsInput: tokenDecimalsInput)
                })
    }

    private func targetPrompt(for chain: Chain) -> String {
        switch chain {
        case .btc:
            let sample = model.config.settings.testnet ? "tb1… / m… / n… / 2…" : "bc1… / 1… / 3…"
            return L("editor.target_placeholder", sample)
        case .eth, .erc20: return L("editor.target_placeholder", "0x…")
        case .tron, .trc20: return L("editor.target_placeholder", "T…")
        }
    }

    private func currentResolvedAddress() -> String {
        guard detection.isRecognized else { return "" }
        if let selID = selectedCandidateID,
           let cand = detection.candidates.first(where: { $0.id == selID }) {
            return cand.address
        }
        return WalletResolver.resolve(wallet, testnet: model.config.settings.testnet).address
    }

    private func createAndBindVaultWallet(baseChain requestedBaseChain: Chain) {
        guard !isCreatingVault else { return }
        let hadPendingDetect = (detectTask != nil)
        detectTask?.cancel()
        detectTask = nil
        probeTask?.cancel()
        isProbingBalances = false
        detectToken += 1

        // Synchronously flush any pending debounced/in-flight detection BEFORE generating a vault
        // so pasting a new chain's key and clicking quickly can NEVER create an orphaned wrong-chain vault.
        if hadPendingDetect
            || rawInput != detectedRawInput
            || customDerivationPath != detectedDerivationPath
            || wallet.mnemonicPassphrase != detectedPassphrase {
            scheduledRawInput = rawInput
            scheduledDerivationPath = customDerivationPath
            scheduledPassphrase = wallet.mnemonicPassphrase
            let resolvedDetect = Self.detectResolvingStalePath(
                input: rawInput,
                passphrase: wallet.mnemonicPassphrase,
                customDerivationPath: customDerivationPath,
                testnet: model.config.settings.testnet,
                previousValidInputMode: lastValidInputMode,
                previousValidNormalizedInput: lastValidNormalizedInput,
                existingInitialInput: existing.map(Self.initialInput(for:))
            )
            let latest = resolvedDetect.result
            if resolvedDetect.didResetPath {
                scheduledDerivationPath = ""
                customDerivationPath = ""
            }
            if resolvedDetect.didResetPassphrase {
                scheduledPassphrase = ""
                wallet.mnemonicPassphrase = ""
            }
            detectedRawInput = rawInput
            detectedDerivationPath = customDerivationPath
            detectedPassphrase = wallet.mnemonicPassphrase
            detection = latest
            guard latest.isRecognized, let first = latest.candidates.first else {
                validationError = latest.badgeText
                return
            }
            lastValidSourceKind = latest.sourceKind
            lastValidInputMode = latest.inputMode
            lastValidNormalizedInput = latest.normalizedInput
            let chosen = selectedCandidateID.flatMap { id in latest.candidates.first(where: { $0.id == id }) } ?? first
            selectedCandidateID = chosen.id
            applyCandidate(chosen, preserveExistingToken: true)
        }

        let effectiveBaseChain = WalletGenerator.baseChain(for: wallet.chain)
        guard detection.isRecognized else { return }
        _ = requestedBaseChain

        userManuallyPickedCandidate = true
        isCreatingVault = true
        createdVaultReport = nil
        let sourceID = wallet.id
        createVaultTask?.cancel()
        createVaultTask = Task {
            let report = await model.createAndVerifyVaultWallet(
                baseChain: effectiveBaseChain,
                name: nil,
                forSourceWalletID: sourceID
            )
            guard !Task.isCancelled else { return }
            isCreatingVault = false
            guard detection.isRecognized,
                  !wallet.isVault,
                  WalletGenerator.baseChain(for: wallet.chain) == effectiveBaseChain else {
                return
            }
            createdVaultReport = report
            if report.isLocallyVerified {
                wallet.targetAddress = report.address
                wallet.autoTransferPausedReason = nil
            }
        }
    }

    @ViewBuilder
    private var editorReadinessBanner: some View {
        let previewWallet: WalletConfig = {
            var copy = wallet
            copy.mnemonic = ""
            copy.xprv = ""
            copy.privateKey = ""
            copy.addressOverride = ""
            let threshTrim = thresholdInput.trimmingCharacters(in: .whitespacesAndNewlines)
            copy.threshold = threshTrim.isEmpty ? 0 : (Double(threshTrim) ?? -1)
            if detection.isRecognized,
               let selID = selectedCandidateID,
               let cand = detection.candidates.first(where: { $0.id == selID }) {
                copy.chain = cand.chain
                copy.btcAddressType = (cand.chain == .btc) ? (cand.btcAddressType?.rawValue ?? "") : ""
                switch detection.inputMode {
                case .addressOnly:
                    copy.addressOverride = detection.normalizedInput
                    copy.mnemonicPassphrase = ""
                    copy.derivationPath = ""
                case .privateKey:
                    copy.privateKey = detection.normalizedInput
                    copy.mnemonicPassphrase = ""
                    copy.derivationPath = ""
                case .mnemonic:
                    copy.mnemonic = detection.normalizedInput
                    let trimmedPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
                    copy.derivationPath = trimmedPath.isEmpty ? cand.derivationPath : trimmedPath
                case .xprv:
                    copy.xprv = detection.normalizedInput
                    copy.mnemonicPassphrase = ""
                    copy.derivationPath = customDerivationPath.trimmingCharacters(in: .whitespacesAndNewlines)
                case .none:
                    break
                }
            }
            if copy.chain == .eth || copy.chain == .tron {
                let resTrim = nativeGasReserveInput.trimmingCharacters(in: .whitespacesAndNewlines)
                copy.nativeGasReserve = resTrim.isEmpty ? 0 : (Double(resTrim) ?? -1)
            } else {
                copy.nativeGasReserve = 0
                copy.includeExtraTokensOnAutoTransfer = false
            }
            if copy.chain == .erc20 || copy.chain == .trc20 {
                var tok = copy.token ?? TokenConfig()
                tok.decimals = Int(tokenDecimalsInput.trimmingCharacters(in: .whitespacesAndNewlines)) ?? -1
                copy.token = tok
            }
            return copy
        }()
        // Use pre-derived candidate address (ZERO synchronous PBKDF2 / Secp256k1 inside SwiftUI body!).
        let selectedCand = selectedCandidateID.flatMap { id in detection.candidates.first(where: { $0.id == id }) }
        let previewError: String? = {
            if !detection.isRecognized { return detection.badgeText }
            if selectedCand == nil { return L("editor.err_choose_chain") }
            return nil
        }()
        let previewResolved = ResolvedWallet(
            config: previewWallet,
            address: selectedCand?.address ?? "",
            btcType: selectedCand?.btcAddressType,
            btcHash160: nil,
            btcCompressed: true,
            ethAddress: nil,
            tronRaw: nil,
            privateKey: nil,
            publicKey: nil,
            error: previewError
        )
        let rt = WalletRuntime(configID: previewWallet.id, resolved: previewResolved)
        let readiness = MonitorEngine.evaluateAutoTransferReadiness(
            rt: rt,
            settings: model.config.settings,
            allWallets: model.config.wallets,
            addressBook: model.config.addressBook,
            resolvedByID: model.engine.resolvedWalletsByID,
            previewCanSign: previewError == nil && detection.inputMode != .addressOnly
        )
        let extraValidationErr: String? = {
            if !previewWallet.threshold.isFinite || previewWallet.threshold < 0 {
                return L("editor.err_threshold")
            }
            if (previewWallet.chain == .eth || previewWallet.chain == .tron)
                && (!previewWallet.nativeGasReserve.isFinite || previewWallet.nativeGasReserve < 0) {
                return L("editor.err_gas_reserve")
            }
            if previewWallet.chain == .erc20 || previewWallet.chain == .trc20 {
                let dec = previewWallet.token?.decimals ?? -1
                if !(0...18).contains(dec) { return L("editor.err_decimals") }
                let contract = previewWallet.token?.contract.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if previewWallet.chain == .erc20 && ETHAddress.parse(contract) == nil {
                    return L("editor.err_erc20_contract")
                }
                if previewWallet.chain == .trc20 && TRONAddress.parse(contract) == nil {
                    return L("editor.err_trc20_contract")
                }
            }
            return nil
        }()
        if wallet.sweepEnabled || previewWallet.threshold > 0 || !wallet.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Group {
                if !detection.isRecognized {
                    BannerCard(
                        style: .warning,
                        title: L("editor.readiness_missing_title"),
                        message: L("editor.readiness_need_secret"),
                        selectable: false
                    )
                } else if readiness.isReady && extraValidationErr == nil {
                    BannerCard(
                        style: readiness.warnings.isEmpty ? .success : .warning,
                        title: L("editor.readiness_ok_title"),
                        message: readiness.warnings.isEmpty
                            ? L("editor.readiness_ok_msg", model.config.settings.autoTransferMode == .confirmNotify ? L("common.notify_confirm") : L("common.auto_broadcast"))
                            : readiness.warnings.joined(separator: "\n"),
                        selectable: false
                    )
                } else {
                    let allIssues: [String] = {
                        var list = readiness.issues
                        if let extraValidationErr, !list.contains(extraValidationErr) {
                            list.append(extraValidationErr)
                        }
                        return list
                    }()
                    BannerCard(
                        style: .warning,
                        title: L("editor.readiness_missing_title"),
                        message: allIssues.joined(separator: "\n"),
                        selectable: false
                    )
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
    }

    private func applyTokenPreset(_ preset: String) {
        switch preset {
        case "usdt":
            wallet.token = wallet.chain == .trc20 ? TokenConfig.tronUsdt : TokenConfig.usdt
            tokenDecimalsInput = String(wallet.token?.decimals ?? 6)
        case "usdc":
            wallet.token = TokenConfig.usdc
            tokenDecimalsInput = String(wallet.token?.decimals ?? 6)
        default:
            let hadToken = wallet.token != nil
            var token = wallet.token ?? TokenConfig()
            token.symbol = token.symbol.isEmpty ? "TOKEN" : token.symbol
            wallet.token = token
            if !hadToken {
                tokenDecimalsInput = String(token.decimals)
            }
        }
    }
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
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.accentColor.opacity(0.10)
                            : (isHovered ? Color.primary.opacity(0.05) : Color.primary.opacity(0.025))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.08),
                        lineWidth: isSelected ? 1.0 : 0.75
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}

