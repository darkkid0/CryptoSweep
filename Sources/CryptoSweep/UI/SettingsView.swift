import SwiftUI
import AppKit

// MARK: - Settings

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss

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

    // Inline quick-add contact state
    @State private var newContactLabel = ""
    @State private var newContactChain: Chain = .tron
    @State private var newContactAddress = ""
    @State private var contactError: String?

    init(model: AppModel) {
        self.model = model
        let s = model.config.settings
        _settings = State(initialValue: s)
        _providers = State(initialValue: model.config.providers)
        _draftAddressBook = State(initialValue: model.config.addressBook)
        _intervalInput = State(initialValue: String(s.checkIntervalSeconds))
        _factorInput = State(initialValue: String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), s.feeSafetyFactor))
        _tronFeeLimitInput = State(initialValue: String(s.tronFeeLimitSun))
        _totalTriggerText = State(initialValue: s.totalValueTriggerCNY.map { String($0) } ?? "")
        _chainIdInput = State(initialValue: model.config.providers.ethChainId.map(String.init) ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetHeader(
                icon: "gearshape.fill",
                tint: .gray,
                title: "设置",
                subtitle: "监测频率、法币单位、常用地址簿、自动转账参数与节点接口"
            )

            Form {
                Section("监测与提醒") {
                    Picker("显示法币", selection: $settings.fiatCurrency) {
                        ForEach(FiatCurrency.allCases, id: \.self) { cur in
                            Text(cur.label).tag(cur)
                        }
                    }

                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("检查频率") {
                            HStack(spacing: 6) {
                                TextField("", text: $intervalInput, prompt: Text("\(Settings.minCheckInterval)–\(Settings.maxCheckInterval)"))
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                    .frame(width: 96)
                                Text("秒")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Text("最低 \(Settings.minCheckInterval) 秒（默认 \(Settings.defaultCheckInterval) 秒）；请求公共节点时会自动限速并重试，避免触发 429。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    LabeledContent("最小连续触发次数") {
                        HStack(spacing: 6) {
                            Text("\(settings.minConsecutiveTriggers) 次")
                                .monospacedDigit()
                                .foregroundColor(.primary)
                            Stepper("", value: $settings.minConsecutiveTriggers, in: 1...10)
                                .labelsHidden()
                        }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("组合总值提醒线") {
                            HStack(spacing: 6) {
                                Text(settings.fiatCurrency.symbol)
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                                TextField("", text: $totalTriggerText, prompt: Text("可选"))
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                    .frame(width: 112)
                            }
                        }
                        if settings.fiatCurrency != model.config.settings.fiatCurrency && !totalTriggerText.trimmingCharacters(in: .whitespaces).isEmpty {
                            Text("法币已切换为 \(settings.fiatCurrency.rawValue)，请确认该提醒线数值是否需要按新法币调整。")
                                .font(.system(size: 10.5))
                                .foregroundColor(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Toggle("桌面通知", isOn: $settings.notifyEnabled)
                    Toggle("菜单栏显示总价值", isOn: $settings.showValueInMenuBar)
                    Toggle("登录时启动", isOn: $settings.launchAtLogin)
                    Toggle("余额变动声音提醒", isOn: $settings.soundAlertEnabled)
                    LabeledContent("提醒声音") {
                        HStack(spacing: 8) {
                            Picker("", selection: $settings.soundAlertName) {
                                ForEach(soundOptions, id: \.self) { name in
                                    Text(name).tag(name)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 130)
                            .onChange(of: settings.soundAlertName) { newValue in
                                previewSound(newValue)
                            }
                            Button("试听") {
                                previewSound(settings.soundAlertName)
                            }
                            .controlSize(.small)
                            .help("播放当前选择的声音")
                        }
                    }
                }

                Section("自动转账与网络") {
                    VStack(alignment: .leading, spacing: 5) {
                        Picker("达阈值执行策略", selection: $settings.autoTransferMode) {
                            Text("全自动广播").tag(AutoTransferExecutionMode.autoBroadcast)
                            Text("通知人工确认").tag(AutoTransferExecutionMode.confirmNotify)
                        }
                        Text(settings.autoTransferMode == .autoBroadcast
                             ? "达到阈值且通过前置校验与链上燃料预检后直接签名广播。"
                             : "达到阈值后发送桌面通知并在卡片高亮「确认转出」，点击核对后再广播。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    LabeledContent("连续失败自动熔断") {
                        HStack(spacing: 6) {
                            Text("\(settings.maxConsecutiveAutoTransferFailures) 次后暂停")
                                .monospacedDigit()
                                .foregroundColor(.primary)
                            Stepper("", value: $settings.maxConsecutiveAutoTransferFailures, in: 1...10)
                                .labelsHidden()
                        }
                    }
                    Toggle("dry-run（只记录，不真正广播交易）", isOn: $settings.sweepDryRun)
                    LabeledContent("BTC 手续费安全系数") {
                        HStack(spacing: 6) {
                            TextField("", text: $factorInput, prompt: Text("1.15"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                                .frame(width: 96)
                            Text("倍")
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                    }
                    LabeledContent("BTC 备用费率") {
                        HStack(spacing: 6) {
                            Text("\(settings.feeRateSatPerVByte) sat/vB")
                                .monospacedDigit()
                                .foregroundColor(.primary)
                            Stepper("", value: $settings.feeRateSatPerVByte, in: 1...200)
                                .labelsHidden()
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("TRON 手续费上限") {
                            HStack(spacing: 6) {
                                TextField("", text: $tronFeeLimitInput, prompt: Text("30000000"))
                                    .labelsHidden()
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .monospacedDigit()
                                    .frame(width: 132)
                                Text("sun")
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                        }
                        Text("1 TRX = 1,000,000 sun；限制 TRC20 合约调用总能量上限（含质押与燃烧能量，0 将导致 TRC20 交易失败）。默认 30,000,000（30 TRX），向未激活地址转 USDT 建议 ≥ 60,000,000（60 TRX）。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("使用测试网地址", isOn: $settings.testnet)
                }

                Section("数据接口（留空使用公共接口）") {
                    TextField("BTC API", text: $providers.btcApiBase, prompt: Text("https://mempool.space/api"))
                    VStack(alignment: .leading, spacing: 6) {
                        Text("EVM 网络预设（点击快速填入 RPC 与 Chain ID）")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(EVMNetworkPreset.all) { preset in
                                    Button(preset.name) {
                                        providers.ethRpc = preset.rpcURL
                                        chainIdInput = String(preset.id)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                        }
                    }
                    TextField("ETH / EVM RPC", text: $providers.ethRpc, prompt: Text("https://ethereum-rpc.publicnode.com"))
                    LabeledContent("EVM Chain ID 覆盖") {
                        TextField("", text: $chainIdInput, prompt: Text("留空自动检测"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .frame(width: 132)
                    }
                    TextField("浏览器 API Key", text: $providers.explorerApiKey, prompt: Text("可选，如 Etherscan"))
                    TextField("TRON API", text: $providers.tronApiBase, prompt: Text("https://api.trongrid.io"))
                    TextField("TRON API Key", text: $providers.tronApiKey, prompt: Text("可选，TRON-PRO-API-KEY"))
                    TextField("价格 API", text: $providers.priceApiBase, prompt: Text("https://api.coingecko.com/api/v3"))
                    TextField("价格 API Key", text: $providers.priceApiKey, prompt: Text("可选，CoinGecko demo/pro"))
                    VStack(alignment: .leading, spacing: 5) {
                        LabeledContent("价格缓存") {
                            HStack(spacing: 6) {
                                Text("\(providers.priceCacheSeconds) 秒")
                                    .monospacedDigit()
                                    .foregroundColor(.primary)
                                Stepper("", value: $providers.priceCacheSeconds, in: ProviderConfig.minPriceCacheSeconds...ProviderConfig.maxPriceCacheSeconds, step: 30)
                                    .labelsHidden()
                            }
                        }
                        Text("最低 \(ProviderConfig.minPriceCacheSeconds) 秒（默认 \(ProviderConfig.defaultPriceCacheSeconds) 秒），防止 CoinGecko 报价接口限流。")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section("常用地址簿（\(draftAddressBook.count)）") {
                    if !draftAddressBook.isEmpty {
                        ForEach(draftAddressBook) { entry in
                            HStack(spacing: 8) {
                                PillTag(text: ChainStyle.forChain(entry.chain).shortLabel, color: ChainStyle.forChain(entry.chain).color)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(entry.label)
                                        .font(.system(size: 12, weight: .medium))
                                    Text(entry.address)
                                        .font(.system(size: 10.5, design: .monospaced))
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
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(.plain)
                                .foregroundColor(.secondary)
                                .help("删除常用地址（保存设置后生效）")
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Picker("", selection: $newContactChain) {
                                Text("TRON").tag(Chain.tron)
                                Text("ETH").tag(Chain.eth)
                                Text("BTC").tag(Chain.btc)
                            }
                            .labelsHidden()
                            .frame(width: 82)

                            TextField("", text: $newContactLabel, prompt: Text("备注名（如：冷钱包）"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .frame(maxWidth: .infinity)

                            Button("添加") { addContact() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .disabled(newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }

                        TextField("", text: $newContactAddress, prompt: Text("输入公开地址（BTC / ETH / TRON）…"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(maxWidth: .infinity)

                        if let contactError {
                            Text(contactError)
                                .font(.system(size: 10.5))
                                .foregroundColor(.red)
                        }
                    }
                    .padding(.vertical, 2)
                }

                Section("配置文件与安全存储") {
                    Toggle("将私钥/助记词存入 macOS 钥匙串（可选）", isOn: $settings.useKeychainForSecrets)
                    Text(settings.useKeychainForSecrets
                         ? "开启后，敏感字段将从 config.json 剥离并存入本机系统钥匙串（WhenUnlockedThisDeviceOnly）。"
                         : "默认关闭：私钥/助记词以明文保存在 ~/.config/cryptosweep/config.json（目录 0700 / 文件 0600）。")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            model.openConfigFile()
                        } label: {
                            Label("打开配置文件", systemImage: "doc.text")
                        }
                        Button {
                            model.revealConfigInFinder()
                        } label: {
                            Label("在访达中显示", systemImage: "folder")
                        }
                        Spacer()
                        Button {
                            model.reloadConfigFromDisk()
                            dismiss()
                        } label: {
                            Label("从磁盘重载", systemImage: "arrow.clockwise")
                        }
                    }
                    .controlSize(.small)

                    BannerCard(
                        style: .warning,
                        message: "请勿将 ~/.config/cryptosweep/ 同步到公开 dotfiles 仓库或网盘。",
                        selectable: false
                    )
                }

                Section("关于") {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text("CryptoSweep \(AppInfo.versionLabel)")
                                    .font(.system(size: 12.5, weight: .medium))
                                PillTag(text: AppInfo.licenseShortName, color: .red)
                            }
                            Text("纯 Swift 零依赖 macOS 菜单栏加密钱包监控与安全转出工具")
                                .font(.system(size: 11))
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("关于 CryptoSweep…") {
                            showAbout = true
                        }
                        .controlSize(.small)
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
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    if save() {
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: 560)
        .frame(minHeight: 560, maxHeight: 740)
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
    }

    private func addContact() {
        let addr = newContactAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let label = newContactLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let check = MonitorEngine.validateRecipient(addr, baseChain: newContactChain, sourceAddress: "", testnet: settings.testnet)
        guard check.isValid else {
            contactError = check.message
            return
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
    }

    private func save() -> Bool {
        guard let parsedInterval = Int(intervalInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedInterval >= Settings.minCheckInterval,
              parsedInterval <= Settings.maxCheckInterval else {
            validationError = "检查频率必须是 \(Settings.minCheckInterval)–\(Settings.maxCheckInterval) 秒之间的整数"
            return false
        }

        guard let parsedFactor = Double(factorInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedFactor.isFinite, parsedFactor >= 1.0, parsedFactor <= 3.0 else {
            validationError = "BTC 手续费安全系数必须在 1.0–3.0 之间"
            return false
        }

        guard let parsedSun = Int(tronFeeLimitInput.trimmingCharacters(in: .whitespacesAndNewlines)),
              parsedSun >= 0 else {
            validationError = "TRON 手续费上限必须是大于等于 0 的整数 (sun)"
            return false
        }

        let triggerTrim = totalTriggerText.trimmingCharacters(in: .whitespaces)
        var parsedTrigger: Double?
        if !triggerTrim.isEmpty {
            guard let v = Double(triggerTrim), v.isFinite, v >= 0 else {
                validationError = "组合总值提醒线必须是大于等于 0 的数字"
                return false
            }
            parsedTrigger = v > 0 ? v : nil
        }

        let chainTrim = chainIdInput.trimmingCharacters(in: .whitespaces)
        var parsedChainId: Int?
        if !chainTrim.isEmpty {
            guard let id = Int(chainTrim), id > 0 else {
                validationError = "EVM Chain ID 必须是正整数"
                return false
            }
            parsedChainId = id
        }

        var newSettings = settings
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
