import Foundation

// MARK: - Chain / policy enums

enum Chain: String, Codable, CaseIterable {
    case btc
    case eth
    case erc20 // ETH-based token (USDT etc.)
    case tron  // TRX native
    case trc20 // TRON-based token (USDT-TRC20 etc.)
}

enum SweepMode: String, Codable, CaseIterable {
    case all    // transfer the entire eligible balance
    case excess // transfer everything above the threshold, keep the threshold
}

enum AutoTransferExecutionMode: String, Codable, CaseIterable {
    case autoBroadcast = "auto"     // automatically sign & broadcast after passing pre-flight checks
    case confirmNotify = "confirm"  // notify & highlight pending transfer until user confirms
}

// MARK: - Secure file helper (0600 from creation, atomic replace)

enum SecureFile {
    /// Writes `data` to `url` via a sibling temp file created with mode `0600`,
    /// `fchmod(0600)` (ignoring umask), `fsync`, and atomic `rename`.
    static func writeAtomic(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmpURL = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        let fd = open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL, 0o600)
        guard fd >= 0 else {
            let err = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: "无法创建临时文件: \(String(cString: strerror(err)))"])
        }
        fchmod(fd, 0o600)
        var writeError: Error?
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if n < 0 {
                    if errno == EINTR { continue }
                    let err = errno
                    writeError = NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                                         userInfo: [NSLocalizedDescriptionKey: "写入文件失败: \(String(cString: strerror(err)))"])
                    break
                }
                written += n
            }
        }
        let fsyncRC = fsync(fd)
        let closeRC = close(fd)
        if let writeError {
            try? FileManager.default.removeItem(at: tmpURL)
            throw writeError
        }
        if fsyncRC != 0 || closeRC != 0 {
            let err = errno
            try? FileManager.default.removeItem(at: tmpURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: "刷盘/关闭文件失败: \(String(cString: strerror(err)))"])
        }
        if rename(tmpURL.path, url.path) != 0 {
            let err = errno
            try? FileManager.default.removeItem(at: tmpURL)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: "替换文件失败: \(String(cString: strerror(err)))"])
        }
    }
}

// MARK: - Codable defaults helper

extension KeyedDecodingContainer {
    /// Returns the decoded value, or `fallback` when the key is missing or null.
    /// Wrongly-typed values throw so callers can report and preserve the config file.
    func orDefault<T: Decodable>(_ type: T.Type, _ key: Key, _ fallback: @autoclosure () -> T) throws -> T {
        try self.decodeIfPresent(type, forKey: key) ?? fallback()
    }
}

// MARK: - Token (ERC-20)

struct TokenConfig: Codable, Equatable {
    var symbol: String = "USDT"
    var contract: String = "" // 0x...
    var decimals: Int = 6
    var priceId: String = ""  // CoinGecko id override

    static let usdt = TokenConfig(symbol: "USDT", contract: "0xdac17f958d2ee523a2206206994597c13d831ec7", decimals: 6, priceId: "tether")
    static let usdc = TokenConfig(symbol: "USDC", contract: "0xa0b86991c6218b36c1d19d4a2e9eb0ce3606eb48", decimals: 6, priceId: "usd-coin")
    /// USDT on TRON (TRC-20). Contract stored as base58 "TR…" (hex "41…" also accepted).
    static let tronUsdt = TokenConfig(symbol: "USDT", contract: "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t", decimals: 6, priceId: "tether")

    private enum CodingKeys: String, CodingKey { case symbol, contract, decimals, priceId }

    init(symbol: String = "USDT", contract: String = "", decimals: Int = 6, priceId: String = "") {
        self.symbol = symbol
        self.contract = contract
       self.decimals = decimals
        self.priceId = priceId
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        symbol = try c.orDefault(String.self, .symbol, "TOKEN")
        contract = try c.orDefault(String.self, .contract, "")
        decimals = try c.orDefault(Int.self, .decimals, 6)
        priceId = try c.orDefault(String.self, .priceId, "")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(symbol, forKey: .symbol)
        try c.encode(contract, forKey: .contract)
        try c.encode(decimals, forKey: .decimals)
        try c.encode(priceId, forKey: .priceId)
    }
}

// MARK: - Wallet

struct WalletConfig: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var name: String = ""
    var chain: Chain = .btc

    // Secret inputs (priority: mnemonic > xprv > privateKey; all empty = query-only).
    var mnemonic: String = ""
    var mnemonicPassphrase: String = ""
    var xprv: String = ""
    var privateKey: String = ""
    var derivationPath: String = ""
    var addressOverride: String = "" // query-only wallet (no secret needed)

    // BTC-specific.
    var btcAddressType: String = "" // "" auto | p2pkh | p2shP2wpkh | p2wpkh

    // ERC-20 token (chain == .erc20).
    var token: TokenConfig? = nil

    // Policy.
    var threshold: Double = 0        // display units; 0 = disabled
    var targetAddress: String = ""
    var sweepEnabled: Bool = false
    var sweepMode: SweepMode = .all
    var includeExtraTokensOnAutoTransfer: Bool = false // also transfer recognized tokens on the same address (tokens first)
    var nativeGasReserve: Double = 0 // native coin buffer kept for gas (ETH / TRX); 0 = none
    var isVault: Bool = false        // receiving/cold vault wallet (auto-transfer source disabled to prevent loops)
    var verifiedLocally: Bool = false // passed disk read-back + cryptographic sign/verify self-check
    var autoTransferPausedReason: String? = nil // set when circuit breaker pauses auto-transfer after repeated failures
    var priceId: String = ""         // CoinGecko id override
    var enabled: Bool = true

    // Auto-generated wallet metadata.
    var generated: Bool = false
    var generatedBy: String = ""     // source wallet id (for auto-generated wallets)
    var generatedAt: String = ""     // ISO-8601 timestamp

    var isQueryOnly: Bool {
        mnemonic.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && xprv.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && privateKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, chain, mnemonic, mnemonicPassphrase, xprv, privateKey
        case derivationPath, addressOverride, btcAddressType, token
        case threshold, targetAddress, sweepEnabled, sweepMode
        case includeExtraTokensOnAutoTransfer, nativeGasReserve, isVault, verifiedLocally, autoTransferPausedReason
        case priceId, enabled
        case generated, generatedBy, generatedAt
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.orDefault(String.self, .id, UUID().uuidString)
        name = try c.orDefault(String.self, .name, "")
        chain = try c.orDefault(Chain.self, .chain, .btc)
        mnemonic = try c.orDefault(String.self, .mnemonic, "")
        mnemonicPassphrase = try c.orDefault(String.self, .mnemonicPassphrase, "")
        xprv = try c.orDefault(String.self, .xprv, "")
        privateKey = try c.orDefault(String.self, .privateKey, "")
        derivationPath = try c.orDefault(String.self, .derivationPath, "")
        addressOverride = try c.orDefault(String.self, .addressOverride, "")
        btcAddressType = try c.orDefault(String.self, .btcAddressType, "")
        token = try c.decodeIfPresent(TokenConfig.self, forKey: .token)
        threshold = try c.orDefault(Double.self, .threshold, 0)
        targetAddress = try c.orDefault(String.self, .targetAddress, "")
        sweepEnabled = try c.orDefault(Bool.self, .sweepEnabled, false)
        sweepMode = try c.orDefault(SweepMode.self, .sweepMode, .all)
        includeExtraTokensOnAutoTransfer = try c.orDefault(Bool.self, .includeExtraTokensOnAutoTransfer, false)
        nativeGasReserve = try c.orDefault(Double.self, .nativeGasReserve, 0)
        isVault = try c.orDefault(Bool.self, .isVault, false)
        verifiedLocally = try c.orDefault(Bool.self, .verifiedLocally, false)
        autoTransferPausedReason = try c.decodeIfPresent(String.self, forKey: .autoTransferPausedReason)
        priceId = try c.orDefault(String.self, .priceId, "")
        enabled = try c.orDefault(Bool.self, .enabled, true)
        generated = try c.orDefault(Bool.self, .generated, false)
        generatedBy = try c.orDefault(String.self, .generatedBy, "")
        generatedAt = try c.orDefault(String.self, .generatedAt, "")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encode(chain, forKey: .chain)
        try c.encode(mnemonic, forKey: .mnemonic)
        try c.encode(mnemonicPassphrase, forKey: .mnemonicPassphrase)
        try c.encode(xprv, forKey: .xprv)
        try c.encode(privateKey, forKey: .privateKey)
        try c.encode(derivationPath, forKey: .derivationPath)
        try c.encode(addressOverride, forKey: .addressOverride)
        try c.encode(btcAddressType, forKey: .btcAddressType)
        try c.encodeIfPresent(token, forKey: .token)
        try c.encode(threshold, forKey: .threshold)
        try c.encode(targetAddress, forKey: .targetAddress)
        try c.encode(sweepEnabled, forKey: .sweepEnabled)
        try c.encode(sweepMode, forKey: .sweepMode)
        try c.encode(includeExtraTokensOnAutoTransfer, forKey: .includeExtraTokensOnAutoTransfer)
        try c.encode(nativeGasReserve, forKey: .nativeGasReserve)
        try c.encode(isVault, forKey: .isVault)
        try c.encode(verifiedLocally, forKey: .verifiedLocally)
        try c.encodeIfPresent(autoTransferPausedReason, forKey: .autoTransferPausedReason)
        try c.encode(priceId, forKey: .priceId)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(generated, forKey: .generated)
        try c.encode(generatedBy, forKey: .generatedBy)
        try c.encode(generatedAt, forKey: .generatedAt)
    }
}

// MARK: - Providers

struct ProviderConfig: Codable, Equatable {
    static let minPriceCacheSeconds = 60
    static let maxPriceCacheSeconds = 600
    static let defaultPriceCacheSeconds = 120

    var btcApiBase: String = "https://mempool.space/api"
    var ethRpc: String = "https://ethereum-rpc.publicnode.com"
    var ethChainId: Int? = nil // override auto-detection
    var explorerApiKey: String = "" // Etherscan-style API key (optional)
    var priceApiBase: String = "https://api.coingecko.com/api/v3"
    var priceApiKey: String = "" // CoinGecko demo/pro API key (optional)
    var priceCacheSeconds: Int = defaultPriceCacheSeconds
    var tronApiBase: String = "https://api.trongrid.io"
    var tronApiKey: String = "" // TRON-PRO-API-KEY (optional)

    private enum CodingKeys: String, CodingKey {
        case btcApiBase, ethRpc, ethChainId, explorerApiKey, priceApiBase, priceApiKey, priceCacheSeconds
        case tronApiBase, tronApiKey
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        btcApiBase = try c.orDefault(String.self, .btcApiBase, "https://mempool.space/api")
        ethRpc = try c.orDefault(String.self, .ethRpc, "https://ethereum-rpc.publicnode.com")
        ethChainId = try c.decodeIfPresent(Int.self, forKey: .ethChainId)
        explorerApiKey = try c.orDefault(String.self, .explorerApiKey, "")
        priceApiBase = try c.orDefault(String.self, .priceApiBase, "https://api.coingecko.com/api/v3")
        priceApiKey = try c.orDefault(String.self, .priceApiKey, "")
        priceCacheSeconds = try c.orDefault(Int.self, .priceCacheSeconds, Self.defaultPriceCacheSeconds)
        tronApiBase = try c.orDefault(String.self, .tronApiBase, "https://api.trongrid.io")
        tronApiKey = try c.orDefault(String.self, .tronApiKey, "")
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(btcApiBase, forKey: .btcApiBase)
        try c.encode(ethRpc, forKey: .ethRpc)
        try c.encodeIfPresent(ethChainId, forKey: .ethChainId)
        try c.encode(explorerApiKey, forKey: .explorerApiKey)
        try c.encode(priceApiBase, forKey: .priceApiBase)
        try c.encode(priceApiKey, forKey: .priceApiKey)
        try c.encode(priceCacheSeconds, forKey: .priceCacheSeconds)
        try c.encode(tronApiBase, forKey: .tronApiBase)
        try c.encode(tronApiKey, forKey: .tronApiKey)
    }
}

// MARK: - Fiat currency & Address book

enum FiatCurrency: String, Codable, CaseIterable {
    case cny = "CNY"
    case usd = "USD"

    var symbol: String {
        switch self {
        case .cny: return "¥"
        case .usd: return "$"
        }
    }

    var label: String {
        switch self {
        case .cny: return "人民币 (CNY)"
        case .usd: return "美元 (USD)"
        }
    }
}

struct AddressBookEntry: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    var label: String = ""
    var chain: Chain = .tron // base chain: .btc, .eth, .tron
    var address: String = ""
    var note: String = ""
}

// MARK: - Settings

struct Settings: Codable, Equatable {
    static let minCheckInterval = 60
    static let maxCheckInterval = 3600
    static let defaultCheckInterval = 120
    static let manualRefreshCooldownSeconds: TimeInterval = 15

    var checkIntervalSeconds: Int = defaultCheckInterval
    var autoSweepMaster: Bool = false
    var sweepDryRun: Bool = false
    var notifyEnabled: Bool = true
    var showValueInMenuBar: Bool = true
    var launchAtLogin: Bool = false
    var totalValueTriggerCNY: Double? = nil // portfolio-wide alert (fiat), optional
    var minConsecutiveTriggers: Int = 1
    var feeSafetyFactor: Double = 1.15
    var feeRateSatPerVByte: Int = 2 // fallback when the fee API is unavailable
    var testnet: Bool = false
    var soundAlertEnabled: Bool = true // play a sound when a monitored balance changes
    var soundAlertName: String = "Ping" // macOS system sound name
    var tronFeeLimitSun: Int = 30_000_000 // TRON TRC20 fee limit in sun (30 TRX; 0 = staked energy only)
    var fiatCurrency: FiatCurrency = .cny
    var useKeychainForSecrets: Bool = false
    var autoTransferMode: AutoTransferExecutionMode = .autoBroadcast
    var maxConsecutiveAutoTransferFailures: Int = 3

    private enum CodingKeys: String, CodingKey {
        case checkIntervalSeconds, autoSweepMaster, sweepDryRun, notifyEnabled, showValueInMenuBar
        case launchAtLogin, totalValueTriggerCNY, minConsecutiveTriggers
        case feeSafetyFactor, feeRateSatPerVByte, testnet
        case soundAlertEnabled, soundAlertName, tronFeeLimitSun
        case fiatCurrency, useKeychainForSecrets
        case autoTransferMode, maxConsecutiveAutoTransferFailures
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        checkIntervalSeconds = try c.orDefault(Int.self, .checkIntervalSeconds, Self.defaultCheckInterval)
        autoSweepMaster = try c.orDefault(Bool.self, .autoSweepMaster, false)
        sweepDryRun = try c.orDefault(Bool.self, .sweepDryRun, false)
        notifyEnabled = try c.orDefault(Bool.self, .notifyEnabled, true)
        showValueInMenuBar = try c.orDefault(Bool.self, .showValueInMenuBar, true)
        launchAtLogin = try c.orDefault(Bool.self, .launchAtLogin, false)
        totalValueTriggerCNY = try c.decodeIfPresent(Double.self, forKey: .totalValueTriggerCNY)
        minConsecutiveTriggers = try c.orDefault(Int.self, .minConsecutiveTriggers, 1)
        feeSafetyFactor = try c.orDefault(Double.self, .feeSafetyFactor, 1.15)
        feeRateSatPerVByte = try c.orDefault(Int.self, .feeRateSatPerVByte, 2)
        testnet = try c.orDefault(Bool.self, .testnet, false)
        soundAlertEnabled = try c.orDefault(Bool.self, .soundAlertEnabled, true)
        soundAlertName = try c.orDefault(String.self, .soundAlertName, "Ping")
        tronFeeLimitSun = try c.orDefault(Int.self, .tronFeeLimitSun, 30_000_000)
        fiatCurrency = try c.orDefault(FiatCurrency.self, .fiatCurrency, .cny)
        useKeychainForSecrets = try c.orDefault(Bool.self, .useKeychainForSecrets, false)
        autoTransferMode = try c.orDefault(AutoTransferExecutionMode.self, .autoTransferMode, .autoBroadcast)
        maxConsecutiveAutoTransferFailures = try c.orDefault(Int.self, .maxConsecutiveAutoTransferFailures, 3)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(checkIntervalSeconds, forKey: .checkIntervalSeconds)
        try c.encode(autoSweepMaster, forKey: .autoSweepMaster)
        try c.encode(sweepDryRun, forKey: .sweepDryRun)
        try c.encode(notifyEnabled, forKey: .notifyEnabled)
        try c.encode(showValueInMenuBar, forKey: .showValueInMenuBar)
        try c.encode(launchAtLogin, forKey: .launchAtLogin)
        try c.encodeIfPresent(totalValueTriggerCNY, forKey: .totalValueTriggerCNY)
        try c.encode(minConsecutiveTriggers, forKey: .minConsecutiveTriggers)
        try c.encode(feeSafetyFactor, forKey: .feeSafetyFactor)
        try c.encode(feeRateSatPerVByte, forKey: .feeRateSatPerVByte)
        try c.encode(testnet, forKey: .testnet)
        try c.encode(soundAlertEnabled, forKey: .soundAlertEnabled)
        try c.encode(soundAlertName, forKey: .soundAlertName)
        try c.encode(tronFeeLimitSun, forKey: .tronFeeLimitSun)
        try c.encode(fiatCurrency, forKey: .fiatCurrency)
        try c.encode(useKeychainForSecrets, forKey: .useKeychainForSecrets)
        try c.encode(autoTransferMode, forKey: .autoTransferMode)
        try c.encode(maxConsecutiveAutoTransferFailures, forKey: .maxConsecutiveAutoTransferFailures)
    }

    var clampedInterval: Int { min(max(checkIntervalSeconds, Self.minCheckInterval), Self.maxCheckInterval) }
}

// MARK: - App config

struct AppConfig: Codable, Equatable {
    var settings = Settings()
    var providers = ProviderConfig()
    var wallets: [WalletConfig] = []
    var addressBook: [AddressBookEntry] = []

    private enum CodingKeys: String, CodingKey { case settings, providers, wallets, addressBook }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        settings = try c.orDefault(Settings.self, .settings, Settings())
        providers = try c.orDefault(ProviderConfig.self, .providers, ProviderConfig())
        wallets = try c.orDefault([WalletConfig].self, .wallets, [])
        addressBook = try c.orDefault([AddressBookEntry].self, .addressBook, [])
    }

    // MARK: Paths

    static var defaultConfigDirectory: URL {
        let fm = FileManager.default
        let base: URL
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !xdg.isEmpty, xdg.hasPrefix("/") {
            base = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            base = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(".config", isDirectory: true)
        }
        let dir = base.appendingPathComponent("cryptosweep", isDirectory: true)
        if !fm.fileExists(atPath: dir.path) {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        chmod(dir.path, 0o700)
        return dir
    }

    static var legacyAppSupportDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("CryptoSweep", isDirectory: true)
    }

    private static var hasConfigOverride: Bool {
        if let override = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"], !override.isEmpty {
            return true
        }
        return false
    }

    static var configURL: URL {
        // Test/scripting override.
        if let override = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        return defaultConfigDirectory.appendingPathComponent("config.json")
    }

    static var eventsLogURL: URL {
        if let override = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: override).deletingLastPathComponent().appendingPathComponent("events.log")
        }
        return defaultConfigDirectory.appendingPathComponent("events.log")
    }

    // MARK: Persistence

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static let decoder = JSONDecoder()

    /// Content hash of the last save (used by the file watcher to ignore self-writes).
    static var lastSavedHash: String?
    /// Non-nil when an existing config file failed to load/parse; original file is preserved.
    static var lastLoadError: String?

    private static let backupStampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }()

    /// Preserves the raw existing config file at a 0600 backup sibling before returning.
    @discardableResult
    static func backupCorruptFile(at url: URL = configURL) -> URL? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        let stamp = backupStampFormatter.string(from: Date())
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp).bak")
        do {
            try SecureFile.writeAtomic(raw, to: backupURL)
            return backupURL
        } catch {
            return nil
        }
    }

    /// Migrates legacy config/log from `~/Library/Application Support/CryptoSweep/` when the new
    /// XDG path does not exist yet (copies safely with 0600 permissions without deleting the source).
    private static func migrateLegacyFilesIfNeeded(to targetConfigURL: URL) {
        guard !hasConfigOverride else { return }
        let fm = FileManager.default
        let legacyConfig = legacyAppSupportDirectory.appendingPathComponent("config.json")
        if fm.fileExists(atPath: legacyConfig.path), !fm.fileExists(atPath: targetConfigURL.path),
           let data = try? Data(contentsOf: legacyConfig) {
            try? SecureFile.writeAtomic(data, to: targetConfigURL)
        }
        let legacyEvents = legacyAppSupportDirectory.appendingPathComponent("events.log")
        let targetEvents = eventsLogURL
        if fm.fileExists(atPath: legacyEvents.path), !fm.fileExists(atPath: targetEvents.path),
           let logData = try? Data(contentsOf: legacyEvents) {
            try? SecureFile.writeAtomic(logData, to: targetEvents)
        }
    }

    static func loadOrCreate() -> AppConfig {
        let url = configURL
        if !FileManager.default.fileExists(atPath: url.path) {
            migrateLegacyFilesIfNeeded(to: url)
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            lastLoadError = nil
            let config = AppConfig()
            try? config.save()
            return config
        }
        do {
            let data = try Data(contentsOf: url)
            let config = try decoder.decode(AppConfig.self, from: data)
            lastLoadError = nil
            lastSavedHash = hashOf(data)
            return config.hydratedFromKeychain().sanitized()
        } catch {
            let backup = backupCorruptFile(at: url)
            let backupNote = backup.map { "，已备份至 \($0.lastPathComponent)" } ?? ""
            let msg = "配置文件解析失败，已保留原文件未覆盖\(backupNote): \(error.localizedDescription)"
            lastLoadError = msg
            FileHandle.standardError.write(Data(("[CryptoSweep] \(msg)\n").utf8))
            return AppConfig()
        }
    }

    func hydratedFromKeychain() -> AppConfig {
        guard settings.useKeychainForSecrets else { return self }
        var copy = self
        copy.wallets = copy.wallets.map { KeychainHelper.hydrate($0) }
        return copy
    }

    func save() throws {
        var toWrite = self
        if settings.useKeychainForSecrets {
            for wallet in wallets {
                guard KeychainHelper.saveWalletSecrets(wallet) else {
                    throw NSError(
                        domain: "AppConfig",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "写入 macOS 钥匙串失败，已中止保存以避免丢失钱包私钥/助记词"]
                    )
                }
            }
            toWrite.wallets = wallets.map { KeychainHelper.stripped($0) }
        }
        let data = try AppConfig.encoder.encode(toWrite)
        let url = AppConfig.configURL
        try SecureFile.writeAtomic(data, to: url)
        AppConfig.lastSavedHash = Self.hashOf(data)
        AppConfig.lastLoadError = nil
    }

    static func hashOf(_ data: Data) -> String {
        Hashing.sha256([UInt8](data)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// Clamp/repair values that could cause misbehavior.
    func sanitized() -> AppConfig {
        var copy = self
        copy.settings.checkIntervalSeconds = copy.settings.clampedInterval
        copy.settings.minConsecutiveTriggers = max(1, copy.settings.minConsecutiveTriggers)
        copy.settings.maxConsecutiveAutoTransferFailures = min(max(copy.settings.maxConsecutiveAutoTransferFailures, 1), 10)
        copy.settings.feeSafetyFactor = min(max(copy.settings.feeSafetyFactor, 1.0), 3.0)
        copy.settings.feeRateSatPerVByte = min(max(copy.settings.feeRateSatPerVByte, 1), 1000)
        copy.settings.tronFeeLimitSun = max(0, copy.settings.tronFeeLimitSun)
        copy.providers.priceCacheSeconds = min(max(copy.providers.priceCacheSeconds, ProviderConfig.minPriceCacheSeconds), ProviderConfig.maxPriceCacheSeconds)
        for i in copy.wallets.indices {
            if !copy.wallets[i].nativeGasReserve.isFinite || copy.wallets[i].nativeGasReserve < 0 {
                copy.wallets[i].nativeGasReserve = 0
            }
            if !copy.wallets[i].threshold.isFinite || copy.wallets[i].threshold < 0 {
                copy.wallets[i].threshold = 0
            }
            if copy.wallets[i].isVault {
                copy.wallets[i].sweepEnabled = false
            }
        }
        return copy
    }

    // MARK: Query helpers

    func wallet(id: String) -> WalletConfig? { wallets.first(where: { $0.id == id }) }

    mutating func upsert(_ wallet: WalletConfig) {
        if let idx = wallets.firstIndex(where: { $0.id == wallet.id }) {
            wallets[idx] = wallet
        } else {
            wallets.append(wallet)
        }
    }

    mutating func remove(id: String) {
        wallets.removeAll { $0.id == id }
    }

    /// Finds all other wallets whose `targetAddress` points to the wallet with `id`.
    func walletsTargeting(walletID: String, testnet: Bool) -> [WalletConfig] {
        guard let targetWallet = wallet(id: walletID) else { return [] }
        let resolved = WalletResolver.resolve(targetWallet, testnet: testnet)
        guard resolved.error == nil, !resolved.address.isEmpty else { return [] }
        let baseChain = WalletGenerator.baseChain(for: targetWallet.chain)
        return wallets.filter { w in
            guard w.id != walletID, WalletGenerator.baseChain(for: w.chain) == baseChain else { return false }
            let t = w.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return false }
            let check = MonitorEngine.validateRecipient(t, baseChain: baseChain, sourceAddress: resolved.address, testnet: testnet)
            return check.isValid && check.isSelfTransfer
        }
    }

    /// Removes wallet `id` and automatically pauses + detaches any source wallets whose
    /// `targetAddress` pointed to the deleted wallet, preventing transfers to a deleted key.
    /// Returns the names of affected dependent wallets.
    @discardableResult
    mutating func removeAndDetachDependents(id: String, testnet: Bool) -> [String] {
        let deletedName = wallet(id: id).map { $0.name.isEmpty ? $0.id : $0.name } ?? id
        let dependentIDs = Set(walletsTargeting(walletID: id, testnet: testnet).map(\.id))
        var affectedNames: [String] = []
        if !dependentIDs.isEmpty {
            for i in wallets.indices where dependentIDs.contains(wallets[i].id) {
                let depName = wallets[i].name.isEmpty ? wallets[i].id : wallets[i].name
                affectedNames.append(depName)
                wallets[i].targetAddress = ""
                wallets[i].sweepEnabled = false
                wallets[i].autoTransferPausedReason = "原收款钱包「\(deletedName)」已被删除，已自动暂停自动转账并清空目标，请重新绑定收款钱包"
            }
        }
        wallets.removeAll { $0.id == id }
        return affectedNames
    }

    mutating func moveWallet(fromID: String, toID: String) {
        guard fromID != toID,
              let fromIdx = wallets.firstIndex(where: { $0.id == fromID }),
              let toIdx = wallets.firstIndex(where: { $0.id == toID }) else { return }
        let moved = wallets.remove(at: fromIdx)
        wallets.insert(moved, at: toIdx)
    }

    mutating func upsertContact(_ entry: AddressBookEntry) {
        if let idx = addressBook.firstIndex(where: { $0.id == entry.id }) {
            addressBook[idx] = entry
        } else {
            addressBook.append(entry)
        }
    }

    mutating func removeContact(id: String) {
        addressBook.removeAll { $0.id == id }
    }
}