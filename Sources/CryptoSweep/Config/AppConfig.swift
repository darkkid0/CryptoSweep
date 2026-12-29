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
    /// Ensures parent config directory exists with mode `0700` when writing inside `.config/cryptosweep`.
    static func writeAtomic(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if dir.standardizedFileURL.path == AppConfig.defaultConfigDirectory.standardizedFileURL.path {
            chmod(dir.path, 0o700)
        }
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
    /// USDC on TRON (TRC-20).
    static let tronUsdc = TokenConfig(symbol: "USDC", contract: "TEkxiTehnzSmSe2XqrBj4w32RUN966rdz8", decimals: 6, priceId: "usd-coin")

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
    var cachedAddress: String = ""   // last known canonical address (used for safe detach even if secrets cannot resolve)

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
        case derivationPath, addressOverride, cachedAddress, btcAddressType, token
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
        cachedAddress = try c.orDefault(String.self, .cachedAddress, "")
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
        if !cachedAddress.isEmpty {
            try c.encode(cachedAddress, forKey: .cachedAddress)
        }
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

    private enum CodingKeys: String, CodingKey { case id, label, chain, address, note }

    init(id: String = UUID().uuidString, label: String = "", chain: Chain = .tron, address: String = "", note: String = "") {
        self.id = id
        self.label = label
        self.chain = WalletGenerator.baseChain(for: chain)
        self.address = address
        self.note = note
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.orDefault(String.self, .id, UUID().uuidString)
        label = try c.orDefault(String.self, .label, "")
        let rawChain = try c.orDefault(Chain.self, .chain, .tron)
        chain = WalletGenerator.baseChain(for: rawChain)
        address = try c.orDefault(String.self, .address, "")
        note = try c.orDefault(String.self, .note, "")
    }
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
        var seenWalletIDs: Set<String> = []
        for wallet in wallets {
            let trimmedID = wallet.id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty else {
                throw DecodingError.dataCorruptedError(
                    forKey: .wallets,
                    in: c,
                    debugDescription: "配置文件包含空的钱包 ID"
                )
            }
            guard seenWalletIDs.insert(trimmedID).inserted else {
                throw DecodingError.dataCorruptedError(
                    forKey: .wallets,
                    in: c,
                    debugDescription: "配置文件包含重复的钱包 ID: \(trimmedID)"
                )
            }
        }
    }

    // MARK: Paths

    static var standardHomeConfigURL: URL {
        URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".config/cryptosweep/config.json")
    }

    static var defaultConfigDirectory: URL {
        let base: URL
        if let xdg = ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !xdg.isEmpty, xdg.hasPrefix("/") {
            base = URL(fileURLWithPath: xdg, isDirectory: true)
        } else {
            base = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent(".config", isDirectory: true)
        }
        return base.appendingPathComponent("cryptosweep", isDirectory: true)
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

    /// Canonicalizes `url` by resolving symlinks on all directory components left-to-right
    /// (including dangling symlinks and `symlink/..` segments) while keeping the final leaf filename
    /// invariant before/after creation AND across `SecureFile.writeAtomic` (`rename()` on leaf symlinks).
    /// Strictly read-only (zero filesystem side effects).
    static func canonicalFilePath(for url: URL) -> String {
        let rawPath = url.path
        let fm = FileManager.default
        let initialPath = rawPath.hasPrefix("/") ? rawPath : (fm.currentDirectoryPath + "/" + rawPath)
        let rawParts = initialPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !rawParts.isEmpty else { return "/" }

        let hasLeaf = rawParts.last != "." && rawParts.last != ".."
        let dirParts = hasLeaf ? Array(rawParts.dropLast()) : rawParts
        let leafName = hasLeaf ? rawParts.last! : nil

        let resolvedDir = resolveDirectoryComponents(dirParts)
        if let leafName {
            return resolvedDir == "/" ? "/\(leafName)" : "\(resolvedDir)/\(leafName)"
        }
        return resolvedDir
    }

    private static func resolveDirectoryComponents(_ inputParts: [String]) -> String {
        let fm = FileManager.default
        var queue = inputParts
        var resolved: [String] = []
        var symlinkExpansions = 0
        let maxSymlinks = 32

        while !queue.isEmpty {
            let part = queue.removeFirst()
            if part.isEmpty || part == "." { continue }
            if part == ".." {
                if !resolved.isEmpty { resolved.removeLast() }
                continue
            }
            let candidate = "/" + (resolved + [part]).joined(separator: "/")
            if symlinkExpansions < maxSymlinks,
               let dest = try? fm.destinationOfSymbolicLink(atPath: candidate) {
                symlinkExpansions += 1
                let destParts = dest.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
                if dest.hasPrefix("/") {
                    resolved.removeAll()
                }
                queue.insert(contentsOf: destParts, at: 0)
            } else {
                resolved.append(part)
            }
        }
        return resolved.isEmpty ? "/" : "/" + resolved.joined(separator: "/")
    }

    /// Unified legacy fallback predicate: true ONLY when `CRYPTOSWEEP_CONFIG` is unset AND `url`
    /// resolves canonically to the standard `~/.config/cryptosweep/config.json` path.
    static func allowsLegacyFallback(for url: URL = configURL) -> Bool {
        guard !hasConfigOverride else { return false }
        return canonicalFilePath(for: url) == canonicalFilePath(for: standardHomeConfigURL)
    }

    /// True ONLY when neither `CRYPTOSWEEP_CONFIG` nor a custom `XDG_CONFIG_HOME` overrides
    /// the standard `~/.config/cryptosweep/config.json` path.
    static var isStandardConfigLocation: Bool {
        allowsLegacyFallback(for: configURL)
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
    /// Non-nil when an existing config file failed to load/parse or Keychain hydration failed; original file/secrets are preserved.
    static var lastLoadError: String?
    /// Non-nil when macOS Keychain failed to hydrate secrets (distinct from item-not-found).
    /// While set, `save()` hard-blocks writes so missing hydrated fields can never wipe Keychain entries.
    static var lastKeychainError: String?
    /// True when the config file on disk is an AEAD encrypted envelope and the vault session is not unlocked.
    /// While true, `save()` hard-blocks writes and no `.corrupt-*.bak` backup is ever emitted.
    static var isLocked: Bool = false
    /// Metadata of the encrypted envelope currently locked on disk (safe non-secret header only).
    static var lockedEnvelopeInfo: EncryptedConfigEnvelope?

    /// Returns the actual readable file URL for `url`, falling back to the legacy
    /// `~/Library/Application Support/CryptoSweep/config.json` path ONLY when `allowsLegacyFallback(for: url)`
    /// is true and `url` does not exist yet.
    static func effectiveReadURL(for url: URL = configURL) -> URL {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return url }
        if allowsLegacyFallback(for: url) {
            let legacy = legacyAppSupportDirectory.appendingPathComponent("config.json")
            if fm.fileExists(atPath: legacy.path) {
                return legacy
            }
        }
        return url
    }

    /// Returns true if the config file currently on disk is an encrypted envelope.
    static func isConfigEncryptedOnDisk(at url: URL = configURL) -> Bool {
        let readURL = effectiveReadURL(for: url)
        guard let data = try? Data(contentsOf: readURL) else { return false }
        return ConfigCrypto.isEncryptedEnvelope(data)
    }

    /// Unified decoder handling both plaintext JSON configs and AEAD encrypted envelopes
    /// (decrypting via the active `ConfigVaultSession.shared` bound to `configURL` when encrypted).
    static func decodeConfigData(_ data: Data, configURL: URL = configURL) throws -> (config: AppConfig, envelope: EncryptedConfigEnvelope?) {
        if ConfigCrypto.isEncryptedEnvelope(data) {
            guard ConfigVaultSession.shared.isUnlocked(for: configURL) else {
                throw ConfigCryptoError.vaultLocked
            }
            let envelope = try ConfigCrypto.inspectEnvelope(data)
            var plaintext = try ConfigVaultSession.shared.decrypt(envelope: envelope)
            defer { wipeDataBuffer(&plaintext) }
            let decoded = try decoder.decode(AppConfig.self, from: plaintext)
            return (decoded, envelope)
        }
        let decoded = try decoder.decode(AppConfig.self, from: data)
        return (decoded, nil)
    }

    /// Pure, thread-safe off-actor decryption of an encrypted config file on disk.
    /// Does NOT touch `AppConfig` static globals or `ConfigVaultSession.shared` (safe to run on `Task.detached`).
    /// Caller MUST call `keyBox.wipe()` when done.
    static func decryptConfigOnDisk(
        password: String,
        at url: URL = configURL
    ) throws -> (config: AppConfig, envelope: EncryptedConfigEnvelope, keyBox: SecureKeyBox, salt: Data, rawData: Data, readURL: URL) {
        let readURL = effectiveReadURL(for: url)
        let data = try Data(contentsOf: readURL)
        guard ConfigCrypto.isEncryptedEnvelope(data) else {
            throw ConfigCryptoError.invalidEnvelopeEncoding
        }
        var (plaintext, envelope, keyBox, salt) = try ConfigCrypto.decrypt(envelopeData: data, password: password)
        defer { wipeDataBuffer(&plaintext) }
        do {
            let localDecoder = JSONDecoder()
            let decoded = try localDecoder.decode(AppConfig.self, from: plaintext)
            return (decoded.sanitized(), envelope, keyBox, salt, data, readURL)
        } catch {
            keyBox.wipe()
            throw error
        }
    }

    /// Unlocks an encrypted config file on disk using `password`, activates `ConfigVaultSession.shared`,
    /// and returns the decoded sanitized `AppConfig` + envelope metadata.
    /// Must only be called from the main thread / CLI main actor (mutates `AppConfig` statics).
    static func unlockOnDisk(password: String, at url: URL = configURL) throws -> (config: AppConfig, envelope: EncryptedConfigEnvelope) {
        let (decoded, envelope, keyBox, salt, data, _) = try decryptConfigOnDisk(password: password, at: url)
        defer { keyBox.wipe() }
        ConfigVaultSession.shared.activate(
            keyBox: keyBox,
            salt: salt,
            iterations: envelope.iterations,
            revision: envelope.revision,
            configURL: url
        )
        isLocked = false
        lockedEnvelopeInfo = nil
        lastLoadError = nil
        lastKeychainError = nil
        lastSavedHash = hashOf(data)
        return (decoded, envelope)
    }

    /// Unlocks an encrypted config file on disk using a Keychain-remembered derived key record
    /// (only after the caller has authenticated the owner via Touch ID / system authentication).
    static func unlockWithRememberedRecord(
        _ record: ConfigCrypto.RememberedUnlockRecord,
        at url: URL = configURL
    ) throws -> (config: AppConfig, envelope: EncryptedConfigEnvelope) {
        let readURL = effectiveReadURL(for: url)
        let data = try Data(contentsOf: readURL)
        let envelope = try ConfigCrypto.inspectEnvelope(data)
        guard record.salt == envelope.salt,
              record.iterations == envelope.iterations,
              var keyData = Data(base64Encoded: record.keyBase64) else {
            throw ConfigCryptoError.invalidPasswordOrTampered
        }
        defer { wipeDataBuffer(&keyData) }
        guard keyData.count == EncryptedConfigEnvelope.keyLength,
              let saltData = Data(base64Encoded: envelope.salt) else {
            throw ConfigCryptoError.invalidPasswordOrTampered
        }
        let keyBox = SecureKeyBox(data: keyData)
        defer { keyBox.wipe() }
        var plaintext = try ConfigCrypto.decrypt(envelope: envelope, keyBox: keyBox)
        defer { wipeDataBuffer(&plaintext) }
        let decoded = try decoder.decode(AppConfig.self, from: plaintext)
        ConfigVaultSession.shared.activate(
            keyBox: keyBox,
            salt: saltData,
            iterations: envelope.iterations,
            revision: envelope.revision,
            configURL: url
        )
        isLocked = false
        lockedEnvelopeInfo = nil
        lastLoadError = nil
        lastKeychainError = nil
        lastSavedHash = hashOf(data)
        return (decoded.sanitized(), envelope)
    }

    /// Reads `url` back from disk, decrypts with `(keyBox, salt, iterations)`, and verifies every
    /// wallet's secret fields survived encrypted persistence intact before finalizing migration.
    static func verifyEncryptedReadback(
        expectedWallets: [WalletConfig],
        keyBox: SecureKeyBox,
        salt: Data,
        iterations: Int,
        at url: URL = configURL
    ) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let envelope = try? ConfigCrypto.inspectEnvelope(data),
              envelope.salt == salt.base64EncodedString(),
              envelope.iterations == iterations,
              var plaintext = try? ConfigCrypto.decrypt(envelope: envelope, keyBox: keyBox) else {
            return false
        }
        defer { wipeDataBuffer(&plaintext) }
        guard let decoded = try? decoder.decode(AppConfig.self, from: plaintext),
              !decoded.settings.useKeychainForSecrets else {
            return false
        }
        let diskByID = Dictionary(decoded.wallets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for expected in expectedWallets {
            guard let onDisk = diskByID[expected.id] else { return false }
            if onDisk.mnemonic != expected.mnemonic ||
               onDisk.mnemonicPassphrase != expected.mnemonicPassphrase ||
               onDisk.xprv != expected.xprv ||
               onDisk.privateKey != expected.privateKey {
                return false
            }
        }
        return true
    }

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

    /// Migrates legacy config/log from `~/Library/Application Support/CryptoSweep/` ONLY for the
    /// standard `~/.config/cryptosweep/` location (never into isolated `CRYPTOSWEEP_CONFIG` or custom `XDG_CONFIG_HOME`).
    private static func migrateLegacyFilesIfNeeded(to targetConfigURL: URL) {
        guard isStandardConfigLocation else { return }
        let fm = FileManager.default
        let legacyConfig = legacyAppSupportDirectory.appendingPathComponent("config.json")
        let legacyConfigExists = fm.fileExists(atPath: legacyConfig.path)
        if legacyConfigExists, !fm.fileExists(atPath: targetConfigURL.path),
           let data = try? Data(contentsOf: legacyConfig) {
            try? SecureFile.writeAtomic(data, to: targetConfigURL)
        }
        let legacyStorage = legacyAppSupportDirectory.appendingPathComponent("storage.json")
        let targetStorage = StorageConfig.fileURL(for: targetConfigURL)
        if legacyConfigExists, fm.fileExists(atPath: legacyStorage.path), !fm.fileExists(atPath: targetStorage.path),
           let storageData = try? Data(contentsOf: legacyStorage) {
            try? SecureFile.writeAtomic(storageData, to: targetStorage)
        }
        let legacyEvents = legacyAppSupportDirectory.appendingPathComponent("events.log")
        let targetEvents = eventsLogURL
        if fm.fileExists(atPath: legacyEvents.path), !fm.fileExists(atPath: targetEvents.path),
           let logData = try? Data(contentsOf: legacyEvents) {
            try? SecureFile.writeAtomic(logData, to: targetEvents)
        }
    }

    /// Restores raw pre-write `config.json` bytes on rollback without re-querying Keychain
    /// (so rollback still succeeds even if macOS Keychain locked mid-operation).
    @discardableResult
    static func restoreRawConfigFile(_ previousData: Data?, at url: URL = configURL) -> Bool {
        if let previousData {
            do {
                try SecureFile.writeAtomic(previousData, to: url)
                lastSavedHash = hashOf(previousData)
                return true
            } catch {
                return false
            }
        } else {
            do {
                if FileManager.default.fileExists(atPath: url.path) {
                    try FileManager.default.removeItem(at: url)
                }
                lastSavedHash = nil
                return true
            } catch {
                return false
            }
        }
    }

    static func loadOrCreate(createIfMissing: Bool = true, hydrateKeychain: Bool = true) -> AppConfig {
        let url = configURL
        let fm = FileManager.default
        var readURL = url
        if !fm.fileExists(atPath: url.path) {
            if createIfMissing {
                migrateLegacyFilesIfNeeded(to: url)
            } else if isStandardConfigLocation {
                // Read-only mode at standard location: read legacy config if present WITHOUT copying files.
                let legacyConfig = legacyAppSupportDirectory.appendingPathComponent("config.json")
                if fm.fileExists(atPath: legacyConfig.path) {
                    readURL = legacyConfig
                }
            }
        }
        if !fm.fileExists(atPath: readURL.path) {
            lastLoadError = nil
            lastKeychainError = nil
            isLocked = false
            lockedEnvelopeInfo = nil
            // If storage.json still claims encryptionEnabled=true even though config.json was deleted,
            // reconcile it in writable startup mode so fresh empty config never triggers self-lockout
            // or displays a false "已加密" status.
            if createIfMissing && StorageConfig.existsOnDisk(for: url) {
                var staleStorage = StorageConfig.load(for: url)
                if staleStorage.encryptionEnabled {
                    staleStorage.encryptionEnabled = false
                    try? staleStorage.save(for: url)
                }
            }
            let config = AppConfig()
            if createIfMissing {
                _ = try? config.save()
            }
            return config
        }
        var sawEncryptedMarker = false
        do {
            let data = try Data(contentsOf: readURL)
            if ConfigCrypto.isEncryptedEnvelope(data) {
                sawEncryptedMarker = true
                let envelope = try ConfigCrypto.inspectEnvelope(data)
                if ConfigVaultSession.shared.isUnlocked(for: readURL) {
                    do {
                        var plaintext = try ConfigVaultSession.shared.decrypt(envelope: envelope)
                        defer { wipeDataBuffer(&plaintext) }
                        let config = try decoder.decode(AppConfig.self, from: plaintext)
                        ConfigVaultSession.shared.updateRevision(envelope.revision)
                        isLocked = false
                        lockedEnvelopeInfo = nil
                        lastLoadError = nil
                        lastKeychainError = nil
                        lastSavedHash = hashOf(data)
                        return config.sanitized()
                    } catch ConfigCryptoError.invalidPasswordOrTampered, ConfigCryptoError.vaultLocked {
                        // Session key no longer matches on-disk envelope (e.g. rotated password on another Mac).
                        ConfigVaultSession.shared.lock()
                        isLocked = true
                        lockedEnvelopeInfo = envelope
                        lastLoadError = nil
                        lastKeychainError = nil
                        return AppConfig()
                    }
                } else {
                    isLocked = true
                    lockedEnvelopeInfo = envelope
                    lastLoadError = nil
                    lastKeychainError = nil
                    return AppConfig()
                }
            }
            isLocked = false
            lockedEnvelopeInfo = nil
            let config = try decoder.decode(AppConfig.self, from: data)
            lastLoadError = nil
            lastKeychainError = nil
            lastSavedHash = hashOf(data)
            guard hydrateKeychain else {
                return config.sanitized()
            }
            let (hydrated, keychainErr) = config.hydratedFromKeychainWithError(configURL: readURL)
            if let keychainErr {
                lastKeychainError = keychainErr
                lastLoadError = keychainErr
                FileHandle.standardError.write(Data(("[CryptoSweep] \(keychainErr)\n").utf8))
            }
            return hydrated.sanitized()
        } catch {
            // Treat as encrypted fail-closed whenever the file carries the encrypted marker OR
            // paired storage.json declares encryptionEnabled == true (handles truncated/syntax-corrupt
            // encrypted config.json so cold startup lands cleanly in LockedVaultPopoverView!).
            let encryptedMode = sawEncryptedMarker || StorageConfig.load(for: readURL).encryptionEnabled
            let backup = (createIfMissing && !encryptedMode) ? backupCorruptFile(at: readURL) : nil
            let backupNote = backup.map { "，已备份至 \($0.lastPathComponent)" } ?? ""
            let msg = "配置文件解析失败，已保留原文件未覆盖\(backupNote): \(error.localizedDescription)"
            if encryptedMode {
                ConfigVaultSession.shared.lock()
            }
            isLocked = encryptedMode
            lockedEnvelopeInfo = nil
            lastLoadError = msg
            lastKeychainError = nil
            FileHandle.standardError.write(Data(("[CryptoSweep] \(msg)\n").utf8))
            return AppConfig()
        }
    }

    func hydratedFromKeychainWithError(configURL: URL = AppConfig.configURL) -> (config: AppConfig, error: String?) {
        guard settings.useKeychainForSecrets else { return (self, nil) }
        var copy = self
        var failures: [String] = []
        for i in copy.wallets.indices {
            let outcome = KeychainHelper.hydrateResult(copy.wallets[i], configURL: configURL)
            copy.wallets[i] = outcome.wallet
            if outcome.hadError {
                let label = copy.wallets[i].name.isEmpty ? copy.wallets[i].id : copy.wallets[i].name
                let codes = outcome.failedFields.map { "\($0.field):\($0.status)" }.joined(separator: ",")
                failures.append("\(label)(\(codes))")
            }
        }
        if !failures.isEmpty {
            let err = "读取 macOS 钥匙串失败（\(failures.joined(separator: "、"))），已锁定保存操作以防清空私钥/助记词。请解锁钥匙串并授权后在设置中点击「从磁盘重载」。"
            return (copy, err)
        }
        return (copy, nil)
    }

    func hydratedFromKeychain(configURL: URL = AppConfig.configURL) -> AppConfig {
        hydratedFromKeychainWithError(configURL: configURL).config
    }

    /// Reads `url` back from disk (WITHOUT Keychain hydration) and verifies every wallet's secret
    /// fields persisted cleanly in plaintext before deleting any Keychain copies.
    static func verifyPlaintextReadback(expectedWallets: [WalletConfig], at url: URL = configURL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? decoder.decode(AppConfig.self, from: data),
              !decoded.settings.useKeychainForSecrets else {
            return false
        }
        let diskByID = Dictionary(decoded.wallets.map { ($0.id, $0) }, uniquingKeysWith: { _, latest in latest })
        for expected in expectedWallets {
            guard let onDisk = diskByID[expected.id] else { return false }
            if onDisk.mnemonic != expected.mnemonic ||
               onDisk.mnemonicPassphrase != expected.mnemonicPassphrase ||
               onDisk.xprv != expected.xprv ||
               onDisk.privateKey != expected.privateKey {
                return false
            }
        }
        return true
    }

    private static func isFileNotFoundError(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain && ns.code == NSFileReadNoSuchFileError { return true }
        if ns.domain == NSPOSIXErrorDomain && ns.code == Int(ENOENT) { return true }
        if let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError,
           underlying.domain == NSPOSIXErrorDomain && underlying.code == Int(ENOENT) { return true }
        return false
    }

    @discardableResult
    func save() throws -> AppConfig {
        if AppConfig.isLocked {
            throw ConfigCryptoError.vaultLocked
        }
        if let keychainErr = AppConfig.lastKeychainError {
            throw NSError(
                domain: "AppConfig",
                code: -2,
                userInfo: [NSLocalizedDescriptionKey: keychainErr]
            )
        }
        let url = AppConfig.configURL
        var toWrite = self.sanitized()
        // Persist canonical cachedAddress for every resolvable wallet so detach-on-delete
        // still works even if a vault's secrets cannot later be hydrated.
        for i in toWrite.wallets.indices {
            let resolved = WalletResolver.resolve(toWrite.wallets[i], testnet: toWrite.settings.testnet)
            if resolved.error == nil, !resolved.address.isEmpty {
                toWrite.wallets[i].cachedAddress = resolved.address
            }
        }
        if ConfigVaultSession.shared.isUnlocked(for: url) {
            // Fail-closed on-disk envelope check BEFORE overwriting:
            // Refuse to overwrite ANY non-empty corrupt/truncated/non-JSON/v2 file, unreadable file
            // (non-ENOENT e.g. EACCES/EIO where POSIX rename() would otherwise clobber it!),
            // salt-rotated file, or higher-revision same-salt file written externally.
            let readURL = AppConfig.effectiveReadURL(for: url)
            let existingData: Data?
            do {
                existingData = try Data(contentsOf: readURL)
            } catch {
                if Self.isFileNotFoundError(error) {
                    existingData = nil
                } else {
                    ConfigVaultSession.shared.lock()
                    AppConfig.isLocked = true
                    AppConfig.lockedEnvelopeInfo = nil
                    throw ConfigCryptoError.vaultLocked
                }
            }
            if let existingData, !existingData.isEmpty {
                let existingEnv: EncryptedConfigEnvelope
                do {
                    existingEnv = try ConfigCrypto.inspectEnvelope(existingData)
                } catch {
                    ConfigVaultSession.shared.lock()
                    AppConfig.isLocked = true
                    AppConfig.lockedEnvelopeInfo = nil
                    throw ConfigCryptoError.vaultLocked
                }
                if ConfigVaultSession.shared.isSaltOrIterationsMismatch(for: existingEnv) {
                    ConfigVaultSession.shared.lock()
                    AppConfig.isLocked = true
                    AppConfig.lockedEnvelopeInfo = existingEnv
                    throw ConfigCryptoError.vaultLocked
                }
                if existingEnv.revision > ConfigVaultSession.shared.revision {
                    throw NSError(
                        domain: "AppConfig",
                        code: -4,
                        userInfo: [NSLocalizedDescriptionKey: "检测到磁盘上的加密配置已被外部更新（rev #\(existingEnv.revision)），已中止覆盖以防丢失钱包，请稍候或在设置中点击「从磁盘重载」"]
                    )
                }
            }
            // When full-file encryption is active, all secrets live inside the AEAD envelope
            // (never split into per-wallet local Keychain items so iCloud sync stays self-contained).
            toWrite.settings.useKeychainForSecrets = false
            var plaintext = try AppConfig.encoder.encode(toWrite)
            defer { wipeDataBuffer(&plaintext) }
            let storage = StorageConfig.load(for: url)
            let (envelope, envelopeData) = try ConfigVaultSession.shared.seal(
                plaintext: plaintext,
                deviceID: storage.deviceID
            )
            try SecureFile.writeAtomic(envelopeData, to: url)
            ConfigVaultSession.shared.updateRevision(envelope.revision)
            AppConfig.lastSavedHash = Self.hashOf(envelopeData)
            AppConfig.lastLoadError = nil
            AppConfig.isLocked = false
            AppConfig.lockedEnvelopeInfo = nil
            return toWrite
        }
        // Fail-closed defense-in-depth: NEVER silently write plaintext over an on-disk encrypted
        // envelope, an unreadable existing config/storage file (EACCES/EIO), or while storage.json
        // declares encryptionEnabled == true!
        let storageReadURL = StorageConfig.effectiveReadURL(for: url)
        do {
            let rawStorage = try Data(contentsOf: storageReadURL)
            guard let decodedStorage = try? JSONDecoder().decode(StorageConfig.self, from: rawStorage) else {
                AppConfig.isLocked = true
                throw ConfigCryptoError.vaultLocked
            }
            if decodedStorage.encryptionEnabled {
                AppConfig.isLocked = true
                throw ConfigCryptoError.vaultLocked
            }
        } catch let err as ConfigCryptoError {
            throw err
        } catch {
            if !Self.isFileNotFoundError(error) {
                AppConfig.isLocked = true
                throw ConfigCryptoError.vaultLocked
            }
        }
        let plainReadURL = AppConfig.effectiveReadURL(for: url)
        do {
            let existing = try Data(contentsOf: plainReadURL)
            if ConfigCrypto.isEncryptedEnvelope(existing) {
                AppConfig.isLocked = true
                throw ConfigCryptoError.vaultLocked
            }
        } catch let err as ConfigCryptoError {
            throw err
        } catch {
            if !Self.isFileNotFoundError(error) {
                AppConfig.isLocked = true
                throw ConfigCryptoError.vaultLocked
            }
        }
        let hydratedWithCached = toWrite
        var keychainSnapshot: [KeychainHelper.SnapshotEntry]?
        if toWrite.settings.useKeychainForSecrets {
            switch KeychainHelper.snapshotSecrets(for: toWrite.wallets, configURL: url) {
            case .success(let snap):
                keychainSnapshot = snap
            case .failure(let err):
                throw err
            }
            // Defense-in-depth: refuse to wipe existing Keychain secrets for a wallet whose
            // in-memory secrets AND addressOverride are all empty (indicates an unhydrated wallet).
            if let snap = keychainSnapshot {
                let walletsWithStoredSecrets = Set(snap.compactMap { entry -> String? in
                    if case .found = entry.previous { return entry.walletID }
                    return nil
                })
                for wallet in toWrite.wallets {
                    if wallet.isQueryOnly
                        && wallet.addressOverride.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && walletsWithStoredSecrets.contains(wallet.id) {
                        let label = wallet.name.isEmpty ? wallet.id : wallet.name
                        throw NSError(
                            domain: "AppConfig",
                            code: -3,
                            userInfo: [NSLocalizedDescriptionKey: "检测到钱包「\(label)」在钥匙串中已有私钥但当前内存密钥为空，已拦截写入以防误删钥匙串密钥"]
                        )
                    }
                }
            }
            for wallet in toWrite.wallets {
                guard KeychainHelper.saveWalletSecrets(wallet, configURL: url) else {
                    if let snap = keychainSnapshot {
                        KeychainHelper.restoreSnapshot(snap, configURL: url)
                    }
                    throw NSError(
                        domain: "AppConfig",
                        code: -1,
                        userInfo: [NSLocalizedDescriptionKey: "写入 macOS 钥匙串失败，已回滚钥匙串并中止保存以避免丢失钱包私钥/助记词"]
                    )
                }
            }
            toWrite.wallets = toWrite.wallets.map { KeychainHelper.stripped($0) }
        }
        do {
            let data = try AppConfig.encoder.encode(toWrite)
            try SecureFile.writeAtomic(data, to: url)
            AppConfig.lastSavedHash = Self.hashOf(data)
            AppConfig.lastLoadError = nil
            return hydratedWithCached
        } catch {
            if let snap = keychainSnapshot {
                KeychainHelper.restoreSnapshot(snap, configURL: url)
            }
            throw error
        }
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
        if let totalTrigger = copy.settings.totalValueTriggerCNY, (!totalTrigger.isFinite || totalTrigger <= 0) {
            copy.settings.totalValueTriggerCNY = nil
        }
        if let cid = copy.providers.ethChainId, cid <= 0 {
            copy.providers.ethChainId = nil
        }
        copy.providers.priceCacheSeconds = min(max(copy.providers.priceCacheSeconds, ProviderConfig.minPriceCacheSeconds), ProviderConfig.maxPriceCacheSeconds)
        for i in copy.wallets.indices {
            if !copy.wallets[i].nativeGasReserve.isFinite || copy.wallets[i].nativeGasReserve < 0 {
                copy.wallets[i].nativeGasReserve = 0
            }
            if !copy.wallets[i].threshold.isFinite || copy.wallets[i].threshold < 0 {
                copy.wallets[i].threshold = 0
            }
            if var token = copy.wallets[i].token {
                token.decimals = min(max(token.decimals, 0), 18)
                copy.wallets[i].token = token
            }
            if copy.wallets[i].isVault {
                copy.wallets[i].sweepEnabled = false
            }
        }
        for i in copy.addressBook.indices {
            copy.addressBook[i].chain = WalletGenerator.baseChain(for: copy.addressBook[i].chain)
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
    /// Falls back to `cachedAddress` / `addressOverride` when secrets cannot be resolved (e.g. locked Keychain),
    /// and checks BOTH mainnet & testnet BTC derivations so deleting a BTC vault while temporarily in
    /// testnet mode still detaches mainnet dependents.
    func walletsTargeting(walletID: String, testnet: Bool) -> [WalletConfig] {
        guard let targetWallet = wallet(id: walletID) else { return [] }
        let baseChain = WalletGenerator.baseChain(for: targetWallet.chain)
        var candidateKeys: Set<String> = []

        func record(_ raw: String) {
            let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return }
            candidateKeys.insert(TokenCatalog.canonicalAddressKey(t, baseChain: baseChain))
        }

        if baseChain == .btc {
            for net in [false, true] {
                let res = WalletResolver.resolve(targetWallet, testnet: net)
                if res.error == nil, !res.address.isEmpty { record(res.address) }
            }
        } else {
            let res = WalletResolver.resolve(targetWallet, testnet: testnet)
            if res.error == nil, !res.address.isEmpty { record(res.address) }
        }
        // Only fall back to cachedAddress / addressOverride when live resolution failed,
        // so rotating a wallet's key to a new address never falsely matches its old cachedAddress.
        if candidateKeys.isEmpty {
            record(targetWallet.cachedAddress)
            record(targetWallet.addressOverride)
        }

        guard !candidateKeys.isEmpty else { return [] }
        return wallets.filter { w in
            guard w.id != walletID, WalletGenerator.baseChain(for: w.chain) == baseChain else { return false }
            let t = w.targetAddress.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !t.isEmpty else { return false }
            let targetKey = TokenCatalog.canonicalAddressKey(t, baseChain: baseChain)
            return candidateKeys.contains(targetKey)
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
        var normalized = entry
        normalized.chain = WalletGenerator.baseChain(for: entry.chain)
        if let idx = addressBook.firstIndex(where: { $0.id == normalized.id }) {
            addressBook[idx] = normalized
        } else {
            addressBook.append(normalized)
        }
    }

    mutating func removeContact(id: String) {
        addressBook.removeAll { $0.id == id }
    }
}