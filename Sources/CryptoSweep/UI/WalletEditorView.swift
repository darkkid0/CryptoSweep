import SwiftUI
import AppKit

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
    @State private var isCreatingVault = false
    @State private var createdVaultReport: WalletGenerator.VerificationReport?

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

                Section("监测与自动转账") {
                    Toggle("启用监测", isOn: $wallet.enabled)
                    Toggle("设为收款冷钱包（禁止自动转出，防止循环互转）", isOn: $wallet.isVault)
                        .onChange(of: wallet.isVault) { isVault in
                            if isVault {
                                wallet.sweepEnabled = false
                            }
                        }

                    if !wallet.isVault {
                        let baseChain = WalletGenerator.baseChain(for: wallet.chain)
                        let previewAddress = currentResolvedAddress()
                        let savedTargets = model.savedDestinations(for: baseChain, excludingSource: previewAddress)

                        LabeledContent("触发阈值（币本位）") {
                            TextField("", value: $wallet.threshold, formatter: decimalFormatter, prompt: Text("0 = 仅监控不触发"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 160)
                        }

                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                Text("收款目标钱包")
                                    .font(.system(size: 12.5))
                                Spacer()
                                if !savedTargets.isEmpty {
                                    Menu("选择已保存钱包 (\(savedTargets.count))") {
                                        ForEach(savedTargets) { dest in
                                            Button("\(dest.label) [\(dest.sourceBadge)] · \(Format.shortAddress(dest.address))") {
                                                wallet.targetAddress = dest.address
                                                wallet.autoTransferPausedReason = nil
                                            }
                                        }
                                    }
                                    .controlSize(.small)
                                }
                                Button {
                                    createAndBindVaultWallet(baseChain: baseChain)
                                } label: {
                                    if isCreatingVault {
                                        HStack(spacing: 4) {
                                            ProgressView().controlSize(.mini)
                                            Text("创建验证中…")
                                        }
                                    } else {
                                        Label("新建并验证冷钱包", systemImage: "shield.lefthalf.filled.badge.checkmark")
                                    }
                                }
                                .controlSize(.small)
                                .disabled(isCreatingVault)
                            }

                            TextField(
                                "",
                                text: $wallet.targetAddress,
                                prompt: Text(targetPrompt(for: wallet.chain))
                            )
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .onChange(of: wallet.targetAddress) { _ in
                                wallet.autoTransferPausedReason = nil
                            }

                            if let report = createdVaultReport {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Image(systemName: report.isLocallyVerified ? "checkmark.shield.fill" : "xmark.shield.fill")
                                            .foregroundColor(report.isLocallyVerified ? .green : .red)
                                        Text(report.isLocallyVerified
                                             ? "已创建并验证「\(report.wallet.name)」，已自动绑定为收款目标"
                                             : "新建冷钱包验证失败，未绑定")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundColor(report.isLocallyVerified ? .green : .red)
                                        Spacer()
                                        if report.isLocallyVerified {
                                            Button("导出备份…") {
                                                model.exportWalletBackup(report.wallet)
                                            }
                                            .controlSize(.mini)
                                        }
                                    }
                                    ForEach(report.steps) { s in
                                        Text("\(s.passed ? "✓" : (s.isAdvisory ? "ℹ️" : "✗")) \(s.title)：\(s.detail)")
                                            .font(.system(size: 10))
                                            .foregroundColor(.secondary)
                                    }
                                    if let warn = report.warning {
                                        Text("⚠️ \(warn)")
                                            .font(.system(size: 10))
                                            .foregroundColor(.orange)
                                    }
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill((report.isLocallyVerified ? Color.green : Color.red).opacity(0.07))
                                )
                            }
                        }
                        .padding(.vertical, 2)

                        Picker("转出模式", selection: $wallet.sweepMode) {
                            Text("全部转出").tag(SweepMode.all)
                            Text("保留阈值，转出超出部分").tag(SweepMode.excess)
                        }

                        if wallet.chain == .eth || wallet.chain == .tron {
                            Toggle("达阈值时顺带转出同地址已识别代币（先代币后原生币）", isOn: $wallet.includeExtraTokensOnAutoTransfer)
                            LabeledContent("原生币保底 Gas 留存") {
                                HStack(spacing: 6) {
                                    TextField("", value: $wallet.nativeGasReserve, formatter: decimalFormatter, prompt: Text("0 = 不额外留存"))
                                        .labelsHidden()
                                        .textFieldStyle(.roundedBorder)
                                        .multilineTextAlignment(.trailing)
                                        .monospacedDigit()
                                        .frame(width: 120)
                                    Text(wallet.chain == .tron ? "TRX" : "ETH")
                                        .font(.system(size: 12))
                                        .foregroundColor(.secondary)
                                }
                            }
                        }

                        Toggle("启用本钱包自动转账", isOn: $wallet.sweepEnabled)
                            .onChange(of: wallet.sweepEnabled) { enabled in
                                if enabled {
                                    wallet.autoTransferPausedReason = nil
                                }
                            }

                        editorReadinessBanner
                    }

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
        .frame(width: 560)
        .frame(minHeight: 540, maxHeight: 720)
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
        if wallet.sweepEnabled {
            let resolved = WalletResolver.resolve(wallet, testnet: model.config.settings.testnet)
            let previewRT = WalletRuntime(configID: wallet.id, resolved: resolved)
            let readiness = MonitorEngine.evaluateAutoTransferReadiness(
                rt: previewRT,
                settings: model.config.settings,
                allWallets: model.config.wallets,
                addressBook: model.config.addressBook
            )
            if !readiness.isReady {
                validationError = readiness.issues.first ?? "自动转账配置尚未就绪"
                return
            }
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
            return "\(sample)（可从上方选择或新建验证冷钱包）"
        case .eth, .erc20: return "0x…（可从上方选择或新建验证冷钱包）"
        case .tron, .trc20: return "T…（可从上方选择或新建验证冷钱包）"
        }
    }

    private func currentResolvedAddress() -> String {
        if let selID = selectedCandidateID,
           let cand = detection.candidates.first(where: { $0.id == selID }) {
            return cand.address
        }
        return WalletResolver.resolve(wallet, testnet: model.config.settings.testnet).address
    }

    private func createAndBindVaultWallet(baseChain: Chain) {
        isCreatingVault = true
        createdVaultReport = nil
        let sourceID = wallet.id
        Task {
            let report = await model.createAndVerifyVaultWallet(
                baseChain: baseChain,
                name: nil,
                forSourceWalletID: sourceID
            )
            isCreatingVault = false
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
            if let selID = selectedCandidateID,
               let cand = detection.candidates.first(where: { $0.id == selID }) {
                copy.chain = cand.chain
                if detection.inputMode == .addressOnly {
                    copy.mnemonic = ""
                    copy.xprv = ""
                    copy.privateKey = ""
                    copy.addressOverride = detection.normalizedInput
                } else if detection.inputMode == .privateKey {
                    copy.privateKey = detection.normalizedInput
                } else if detection.inputMode == .mnemonic {
                    copy.mnemonic = detection.normalizedInput
                } else if detection.inputMode == .xprv {
                    copy.xprv = detection.normalizedInput
                }
            }
            return copy
        }()
        let rt = WalletRuntime(configID: previewWallet.id, resolved: WalletResolver.resolve(previewWallet, testnet: model.config.settings.testnet))
        let readiness = MonitorEngine.evaluateAutoTransferReadiness(
            rt: rt,
            settings: model.config.settings,
            allWallets: model.config.wallets,
            addressBook: model.config.addressBook
        )
        if wallet.sweepEnabled || wallet.threshold > 0 || !wallet.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if readiness.isReady {
                BannerCard(
                    style: readiness.warnings.isEmpty ? .success : .warning,
                    title: "自动转账前置校验已就绪",
                    message: readiness.warnings.isEmpty
                        ? "已绑定有效收款目标与阈值，将在达到阈值且通过链上燃料预检后执行（策略：\(model.config.settings.autoTransferMode == .confirmNotify ? "通知确认" : "全自动广播")）。"
                        : readiness.warnings.joined(separator: "\n"),
                    selectable: false
                )
            } else {
                BannerCard(
                    style: .warning,
                    title: "自动转账尚缺前置条件",
                    message: readiness.issues.joined(separator: "\n"),
                    selectable: false
                )
            }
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

