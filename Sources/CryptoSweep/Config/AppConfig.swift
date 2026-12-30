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
    /// Writes `data` to `url` via a sibling temp file created inside a pinned `O_DIRECTORY | O_NOFOLLOW`
    /// directory descriptor (`openat` + `fchmod(0600)` + `fsync` + `renameat` + `fsync(dirFD)`),
    /// eliminating directory-swap TOCTOU races and avoiding `chmod 0700` on shared user directories.
    static func writeAtomic(_ data: Data, to url: URL) throws {
        let rawPath = url.path
        guard !rawPath.isEmpty, !rawPath.contains("\0") else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EINVAL),
                          userInfo: [NSLocalizedDescriptionKey: L("fs.err.invalid_path")])
        }
        let rawSegments = rawPath.split(separator: "/", omittingEmptySubsequences: true)
        if rawSegments.contains(".") || rawSegments.contains("..") {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EINVAL),
                          userInfo: [NSLocalizedDescriptionKey: L("fs.err.relative_segment", rawPath)])
        }
        let leafName = url.lastPathComponent
        guard !leafName.isEmpty, leafName != ".", leafName != "..", leafName != "/" else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(EINVAL),
                          userInfo: [NSLocalizedDescriptionKey: L("fs.err.invalid_filename", rawPath)])
        }

        let dir = url.deletingLastPathComponent()
        var cleanDirPath = dir.path
        while cleanDirPath.count > 1 && cleanDirPath.hasSuffix("/") {
            cleanDirPath.removeLast()
        }
        // Map only macOS's three SIP root symlinks so paths directly under /tmp or /var work with O_NOFOLLOW.
        if cleanDirPath == "/tmp" || cleanDirPath == "/var" || cleanDirPath == "/etc" {
            cleanDirPath = "/private" + cleanDirPath
        }

        var didCreateDir = false
        var dirStat = stat()
        if lstat(cleanDirPath, &dirStat) == 0 {
            let mode = dirStat.st_mode & S_IFMT
            if mode == S_IFLNK {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ELOOP),
                              userInfo: [NSLocalizedDescriptionKey: L("fs.err.symlink_dir", cleanDirPath)])
            }
            if mode != S_IFDIR {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(ENOTDIR),
                              userInfo: [NSLocalizedDescriptionKey: L("fs.err.parent_not_dir", cleanDirPath)])
            }
        } else if errno == ENOENT {
            try FileManager.default.createDirectory(
                atPath: cleanDirPath,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            didCreateDir = true
        } else {
            let err = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: L("fs.err.stat_parent_failed", String(cString: strerror(err)))])
        }

        let dirFD = open(cleanDirPath, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard dirFD >= 0 else {
            let err = errno
            let msg = (err == ELOOP)
                ? L("fs.err.symlink_dir", cleanDirPath)
                : L("fs.err.open_parent_failed", String(cString: strerror(err)))
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: msg])
        }
        defer { _ = close(dirFD) }

        // Enforce 0700 ONLY on CryptoSweep's dedicated config directories (or a freshly created dedicated dir),
        // never on shared user/system directories ($HOME, Desktop, Documents, Downloads, /tmp, /var/tmp, /).
        let canonicalDir = AppConfig.canonicalDirectoryPath(for: URL(fileURLWithPath: cleanDirPath, isDirectory: true))
        let homeURL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let sharedExclusions: Set<String> = Set([
            "/",
            AppConfig.canonicalDirectoryPath(for: homeURL),
            AppConfig.canonicalDirectoryPath(for: homeURL.appendingPathComponent("Desktop", isDirectory: true)),
            AppConfig.canonicalDirectoryPath(for: homeURL.appendingPathComponent("Documents", isDirectory: true)),
            AppConfig.canonicalDirectoryPath(for: homeURL.appendingPathComponent("Downloads", isDirectory: true)),
            "/private/tmp",
            "/private/var/tmp",
        ])
        let dedicatedDirs: Set<String> = Set([
            AppConfig.canonicalDirectoryPath(for: AppConfig.defaultConfigDirectory),
            AppConfig.canonicalDirectoryPath(for: AppConfig.legacyAppSupportDirectory),
        ])
        if (didCreateDir || dedicatedDirs.contains(canonicalDir)) && !sharedExclusions.contains(canonicalDir) {
            _ = fchmod(dirFD, 0o700)
        }

        let tmpName = ".\(leafName).\(UUID().uuidString).tmp"
        let fd = openat(dirFD, tmpName, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else {
            let err = errno
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: L("fs.err.create_temp_failed", String(cString: strerror(err)))])
        }
        _ = fchmod(fd, 0o600)
        var writeError: Error?
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var written = 0
            while written < rawBuf.count {
                let n = Darwin.write(fd, base.advanced(by: written), rawBuf.count - written)
                if n <= 0 {
                    if n < 0 && errno == EINTR { continue }
                    let err = n < 0 ? errno : EIO
                    writeError = NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                                         userInfo: [NSLocalizedDescriptionKey: L("fs.err.write_failed", String(cString: strerror(err)))])
                    break
                }
                written += n
            }
        }
        let fsyncRC = fsync(fd)
        let fsyncErr = fsyncRC != 0 ? errno : 0
        let closeRC = close(fd)
        let closeErr = closeRC != 0 ? errno : 0
        if let writeError {
            _ = unlinkat(dirFD, tmpName, 0)
            throw writeError
        }
        if fsyncRC != 0 || closeRC != 0 {
            let err = fsyncRC != 0 ? fsyncErr : closeErr
            _ = unlinkat(dirFD, tmpName, 0)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: L("fs.err.flush_close_failed", String(cString: strerror(err)))])
        }
        if renameat(dirFD, tmpName, dirFD, leafName) != 0 {
            let err = errno
            _ = unlinkat(dirFD, tmpName, 0)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(err),
                          userInfo: [NSLocalizedDescriptionKey: L("fs.err.rename_failed", String(cString: strerror(err)))])
        }
        _ = fsync(dirFD)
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
    var tronFeeLimitSun: Int = 65_000_000 // TRON TRC20 fee limit cap in sun (65 TRX; covers first USDT transfer to new cold vaults)
    var fiatCurrency: FiatCurrency = .cny
    var useKeychainForSecrets: Bool = false
    var autoTransferMode: AutoTransferExecutionMode = .autoBroadcast
    var maxConsecutiveAutoTransferFailures: Int = 3
    var language: String = "system" // "system" or locale code (e.g. "zh-Hans", "en", "ja", "ko", "es")
    var autoCheckUpdates: Bool = true

    private enum CodingKeys: String, CodingKey {
        case checkIntervalSeconds, autoSweepMaster, sweepDryRun, notifyEnabled, showValueInMenuBar
        case launchAtLogin, totalValueTriggerCNY, minConsecutiveTriggers
        case feeSafetyFactor, feeRateSatPerVByte, testnet
        case soundAlertEnabled, soundAlertName, tronFeeLimitSun
        case fiatCurrency, useKeychainForSecrets
        case autoTransferMode, maxConsecutiveAutoTransferFailures
        case language, autoCheckUpdates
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
        tronFeeLimitSun = try c.orDefault(Int.self, .tronFeeLimitSun, 65_000_000)
        fiatCurrency = try c.orDefault(FiatCurrency.self, .fiatCurrency, .cny)
        useKeychainForSecrets = try c.orDefault(Bool.self, .useKeychainForSecrets, false)
        autoTransferMode = try c.orDefault(AutoTransferExecutionMode.self, .autoTransferMode, .autoBroadcast)
        maxConsecutiveAutoTransferFailures = try c.orDefault(Int.self, .maxConsecutiveAutoTransferFailures, 3)
        let rawLang = try c.orDefault(String.self, .language, "system")
        language = LocalizationManager.shared.canonicalLanguageChoice(rawLang)
        autoCheckUpdates = try c.orDefault(Bool.self, .autoCheckUpdates, true)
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
        try c.encode(language, forKey: .language)
        try c.encode(autoCheckUpdates, forKey: .autoCheckUpdates)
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
                    debugDescription: L("config.err.empty_wallet_id")
                )
            }
            guard seenWalletIDs.insert(trimmedID).inserted else {
                throw DecodingError.dataCorruptedError(
                    forKey: .wallets,
                    in: c,
                    debugDescription: L("config.err.dup_wallet_id", trimmedID)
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

    private static var trimmedConfigOverride: String? {
        guard let raw = ProcessInfo.processInfo.environment["CRYPTOSWEEP_CONFIG"] else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static var hasConfigOverride: Bool {
        trimmedConfigOverride != nil
    }

    /// Normalizes APFS case sensitivity by finding the longest existing non-symlink ancestor prefix,
    /// querying `.canonicalPathKey` on it, and reattaching any non-existent trailing segments.
    private static func normalizeExistingPrefixAPFS(_ resolvedPath: String) -> String {
        let parts = resolvedPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty else { return "/" }
        for cut in stride(from: parts.count, through: 1, by: -1) {
            let prefix = "/" + parts[0..<cut].joined(separator: "/")
            var st = stat()
            if lstat(prefix, &st) == 0 && (st.st_mode & S_IFMT) != S_IFLNK,
               let canonical = try? URL(fileURLWithPath: prefix).resourceValues(forKeys: [.canonicalPathKey]).canonicalPath,
               !canonical.isEmpty {
                if cut == parts.count { return canonical }
                let tail = parts[cut...].joined(separator: "/")
                return canonical == "/" ? "/\(tail)" : "\(canonical)/\(tail)"
            }
        }
        return resolvedPath
    }

    /// Canonicalizes a directory `url` by resolving ALL components including any leaf symlink
    /// plus longest-existing-prefix APFS case normalization. Strictly read-only.
    static func canonicalDirectoryPath(for url: URL) -> String {
        let rawPath = url.path
        let fm = FileManager.default
        let initialPath = rawPath.hasPrefix("/") ? rawPath : (fm.currentDirectoryPath + "/" + rawPath)
        let rawParts = initialPath.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !rawParts.isEmpty else { return "/" }
        let resolved = resolveDirectoryComponents(rawParts)
        return normalizeExistingPrefixAPFS(resolved)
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
        let dirNormalized = normalizeExistingPrefixAPFS(resolvedDir)
        if let leafName {
            let joined = dirNormalized == "/" ? "/\(leafName)" : "\(dirNormalized)/\(leafName)"
            var leafStat = stat()
            if lstat(joined, &leafStat) == 0 && (leafStat.st_mode & S_IFMT) != S_IFLNK,
               let canonicalLeaf = try? URL(fileURLWithPath: joined).resourceValues(forKeys: [.canonicalPathKey]).canonicalPath,
               !canonicalLeaf.isEmpty {
                return canonicalLeaf
            }
            return joined
        }
        return dirNormalized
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
        if let override = trimmedConfigOverride {
            return URL(fileURLWithPath: override)
        }
        return defaultConfigDirectory.appendingPathComponent("config.json")
    }

    static var eventsLogURL: URL {
        if let override = trimmedConfigOverride {
            return URL(fileURLWithPath: override).deletingLastPathComponent().appendingPathComponent("events.log")
        }
        return defaultConfigDirectory.appendingPathComponent("events.log")
    }

    // MARK: Persistence

    private static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }

    private static func makeDecoder() -> JSONDecoder {
        JSONDecoder()
    }

    /// Content hash of the last save (used by the file watcher to ignore self-writes).
    static var lastSavedHash: String?
    /// Structured hot-reloadable message backing `lastLoadError`.
    static var lastLoadErrorMessage: LocalizedMessage? = nil
    /// Non-nil when an existing config file failed to load/parse or Keychain hydration failed; original file/secrets are preserved.
    static var lastLoadError: String? {
        get { lastLoadErrorMessage?.text }
        set { lastLoadErrorMessage = newValue.map { LocalizedMessage(raw: $0) } }
    }
    /// Structured hot-reloadable message backing `lastKeychainError`.
    static var lastKeychainErrorMessage: LocalizedMessage? = nil
    /// Non-nil when macOS Keychain failed to hydrate secrets (distinct from item-not-found).
    /// While set, `save()` hard-blocks writes so missing hydrated fields can never wipe Keychain entries.
    static var lastKeychainError: String? {
        get { lastKeychainErrorMessage?.text }
        set { lastKeychainErrorMessage = newValue.map { LocalizedMessage(raw: $0) } }
    }
    /// Structured hot-reloadable message backing `lastStorageError`.
    static var lastStorageErrorMessage: LocalizedMessage? = nil
    /// Non-nil when `storage.json` exists but is corrupt/unreadable alongside a plaintext config.
    static var lastStorageError: String? {
        get { lastStorageErrorMessage?.text }
        set { lastStorageErrorMessage = newValue.map { LocalizedMessage(raw: $0) } }
    }
    /// True when the config file on disk is an AEAD encrypted envelope and the vault session is not unlocked.
    /// While true, `save()` hard-blocks writes and no `.corrupt-*.bak` backup is ever emitted.
    static var isLocked: Bool = false
    /// Metadata of the encrypted envelope currently locked on disk (safe non-secret header only).
    static var lockedEnvelopeInfo: EncryptedConfigEnvelope?

    /// Reads an existing file, returning `nil` ONLY when the path is genuinely absent (`ENOENT` and not a dangling symlink).
    /// Propagates dangling symlinks (`ELOOP`) and all I/O/permission errors (`EACCES`, `EIO`, `EISDIR`, etc.) so callers fail closed.
    static func readExistingData(at url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch {
            if isFileNotFoundError(error) {
                var st = stat()
                if lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFLNK {
                    throw NSError(
                        domain: NSPOSIXErrorDomain,
                        code: Int(ELOOP),
                        userInfo: [NSLocalizedDescriptionKey: L("config.err.symlink_unmounted", url.path)]
                    )
                }
                return nil
            }
            throw error
        }
    }

    /// Returns true if `path` exists (including dangling symlinks) OR cannot be inspected due to
    /// non-`ENOENT` errors (e.g., `EACCES` / `ENOTDIR`), preventing silent fallback to legacy paths.
    static func pathExistsOrInaccessible(_ path: String) -> Bool {
        var st = stat()
        if lstat(path, &st) == 0 { return true }
        return errno != ENOENT
    }

    /// Returns the actual readable file URL for `url`, falling back to the legacy
    /// `~/Library/Application Support/CryptoSweep/config.json` path ONLY when `allowsLegacyFallback(for: url)`
    /// is true and `url` is genuinely absent (`ENOENT`, never a dangling symlink or `EACCES`).
    static func effectiveReadURL(for url: URL = configURL) -> URL {
        if pathExistsOrInaccessible(url.path) { return url }
        if allowsLegacyFallback(for: url) {
            let legacy = legacyAppSupportDirectory.appendingPathComponent("config.json")
            if pathExistsOrInaccessible(legacy.path) {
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
            let decoded = try makeDecoder().decode(AppConfig.self, from: plaintext)
            return (decoded, envelope)
        }
        let decoded = try makeDecoder().decode(AppConfig.self, from: data)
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
        lastStorageError = nil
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
        let decoded = try makeDecoder().decode(AppConfig.self, from: plaintext)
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
        lastStorageError = nil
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
        guard let decoded = try? makeDecoder().decode(AppConfig.self, from: plaintext),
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

    private static func makeBackupStampFormatter() -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f
    }

    /// Preserves the raw existing config file at a 0600 backup sibling with collision-resistant suffix.
    @discardableResult
    static func backupCorruptFile(at url: URL = configURL) -> URL? {
        guard let raw = try? Data(contentsOf: url) else { return nil }
        let stamp = makeBackupStampFormatter().string(from: Date())
        let uid = String(UUID().uuidString.prefix(6)).lowercased()
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)-\(uid).bak")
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
        let legacyStorage = legacyAppSupportDirectory.appendingPathComponent("storage.json")
        let targetStorage = StorageConfig.fileURL(for: targetConfigURL)

        let legacyConfigExists = fm.fileExists(atPath: legacyConfig.path)
        let primaryConfigPresent = pathExistsOrInaccessible(targetConfigURL.path)
        let primaryStoragePresent = pathExistsOrInaccessible(targetStorage.path)

        if legacyConfigExists && !primaryConfigPresent && !primaryStoragePresent {
            // If legacy storage.json exists (or is a dangling symlink / inaccessible), read it BEFORE
            // copying config.json so an unreadable legacy storage.json is NEVER silently orphaned.
            let legacyStoragePresent = pathExistsOrInaccessible(legacyStorage.path)
            var legacyStorageData: Data? = nil
            var storageReadable = true
            if legacyStoragePresent {
                if let sData = try? Data(contentsOf: legacyStorage) {
                    legacyStorageData = sData
                } else {
                    storageReadable = false
                }
            }
            if storageReadable, let cfgData = try? Data(contentsOf: legacyConfig) {
                do {
                    try SecureFile.writeAtomic(cfgData, to: targetConfigURL)
                    if let legacyStorageData {
                        do {
                            try SecureFile.writeAtomic(legacyStorageData, to: targetStorage)
                        } catch {
                            // Never leave primary config.json without its paired legacy storage.json.
                            try? fm.removeItem(at: targetConfigURL)
                        }
                    }
                } catch {
                    // Fall back cleanly to reading legacyConfig in loadOrCreate.
                }
            }
        }

        let legacyEvents = legacyAppSupportDirectory.appendingPathComponent("events.log")
        let targetEvents = eventsLogURL
        if fm.fileExists(atPath: legacyEvents.path), !pathExistsOrInaccessible(targetEvents.path),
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
        var primaryStat = stat()
        let primaryLstatRC = lstat(url.path, &primaryStat)
        let primaryLstatErr = primaryLstatRC != 0 ? errno : 0
        func storageDeclaresEncryption(for target: URL, primaryFallbackCheck: Bool) -> Bool {
            if case .loaded(let s) = StorageConfig.loadStrict(for: target), s.encryptionEnabled {
                return true
            }
            if primaryFallbackCheck && target != url,
               case .loaded(let ps) = StorageConfig.loadStrict(for: url, allowLegacyFallback: false), ps.encryptionEnabled {
                return true
            }
            return false
        }

        // Fail closed on any non-ENOENT lstat error (e.g. EACCES or ENOTDIR when an ancestor is a regular file)
        // so we never clear Keychain, unlink storage.json, or silently return an empty config.
        if primaryLstatRC != 0 && primaryLstatErr != ENOENT {
            let msg = LocalizedMessage("config.err.path_inaccessible", url.path, String(cString: strerror(primaryLstatErr)))
            let enc = storageDeclaresEncryption(for: url, primaryFallbackCheck: false)
            if enc { ConfigVaultSession.shared.lock() }
            isLocked = enc
            lockedEnvelopeInfo = nil
            lastLoadErrorMessage = msg
            lastKeychainError = nil
            lastStorageError = nil
            FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
            return AppConfig()
        }
        let primaryLstatExists = (primaryLstatRC == 0)
        if !fm.fileExists(atPath: url.path) && !primaryLstatExists {
            if createIfMissing {
                migrateLegacyFilesIfNeeded(to: url)
            }
            // If primary still does not exist (read-only mode OR legacy copy failed), fall back to
            // reading legacy config directly (including inaccessible/dangling legacy paths) so a failed
            // migration NEVER shadows a legacy vault or wipes its Keychain unlock key.
            if !pathExistsOrInaccessible(url.path) && isStandardConfigLocation {
                let legacyConfig = legacyAppSupportDirectory.appendingPathComponent("config.json")
                if pathExistsOrInaccessible(legacyConfig.path) {
                    readURL = legacyConfig
                }
            }
        }
        // Fail closed on non-ENOENT lstat errors or dangling symlinks on readURL (including legacy fallback).
        var readStat = stat()
        let readLstatRC = lstat(readURL.path, &readStat)
        let readLstatErr = readLstatRC != 0 ? errno : 0
        if readLstatRC != 0 && readLstatErr != ENOENT {
            let msg = LocalizedMessage("config.err.path_inaccessible", readURL.path, String(cString: strerror(readLstatErr)))
            let enc = storageDeclaresEncryption(for: readURL, primaryFallbackCheck: true)
            if enc { ConfigVaultSession.shared.lock() }
            isLocked = enc
            lockedEnvelopeInfo = nil
            lastLoadErrorMessage = msg
            lastKeychainError = nil
            lastStorageError = nil
            FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
            return AppConfig()
        }
        if readLstatRC == 0 && !fm.fileExists(atPath: readURL.path) {
            let msg = LocalizedMessage("config.err.symlink_unmounted", readURL.path)
            let enc = storageDeclaresEncryption(for: readURL, primaryFallbackCheck: true)
            if enc { ConfigVaultSession.shared.lock() }
            isLocked = enc
            lockedEnvelopeInfo = nil
            lastLoadErrorMessage = msg
            lastKeychainError = nil
            lastStorageError = nil
            FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
            return AppConfig()
        }
        if !fm.fileExists(atPath: readURL.path) {
            lastLoadError = nil
            lastKeychainError = nil
            lastStorageError = nil
            isLocked = false
            lockedEnvelopeInfo = nil
            if ConfigVaultSession.shared.isUnlocked(for: url) {
                ConfigVaultSession.shared.lock()
            }
            // Inspect primary storage.json directly (never using legacy fallback here!) in BOTH
            // writable (`createIfMissing: true`) and read-only (`createIfMissing: false`) modes
            // so a missing config.json alongside encrypted/corrupt storage.json never fails open.
            switch StorageConfig.loadStrict(for: url, allowLegacyFallback: false) {
            case .loaded(var staleStorage) where staleStorage.encryptionEnabled:
                if createIfMissing {
                    staleStorage.encryptionEnabled = false
                    do {
                        try staleStorage.save(for: url)
                        _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                    } catch {
                        let msg = LocalizedMessage("config.err.sync_storage_plaintext_failed", error.localizedDescription)
                        lastStorageErrorMessage = msg
                        lastLoadErrorMessage = msg
                        FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
                        return AppConfig()
                    }
                } else {
                    let msg = LocalizedMessage("config.err.encrypted_missing_config", url.path)
                    lastStorageErrorMessage = msg
                    lastLoadErrorMessage = msg
                    FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
                    return AppConfig()
                }
            case .failed(let storageErr):
                let storageURL = StorageConfig.fileURL(for: url)
                if createIfMissing, storageErr is DecodingError, backupCorruptFile(at: storageURL) != nil {
                    do {
                        try fm.removeItem(at: storageURL)
                        _ = ConfigCrypto.clearRememberedUnlockKey(configURL: url)
                    } catch {
                        let msg = LocalizedMessage("config.err.remove_corrupt_storage_failed", error.localizedDescription)
                        lastStorageErrorMessage = msg
                        lastLoadErrorMessage = msg
                        FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
                        return AppConfig()
                    }
                } else {
                    let msg = LocalizedMessage("config.err.storage_unreadable", storageErr.localizedDescription)
                    lastStorageErrorMessage = msg
                    lastLoadErrorMessage = msg
                    FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
                    return AppConfig()
                }
            default:
                break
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
                        let config = try makeDecoder().decode(AppConfig.self, from: plaintext)
                        ConfigVaultSession.shared.updateRevision(envelope.revision)
                        isLocked = false
                        lockedEnvelopeInfo = nil
                        lastLoadError = nil
                        lastKeychainError = nil
                        lastStorageError = nil
                        lastSavedHash = hashOf(data)
                        return config.sanitized()
                    } catch ConfigCryptoError.invalidPasswordOrTampered, ConfigCryptoError.vaultLocked {
                        // Session key no longer matches on-disk envelope (e.g. rotated password on another Mac).
                        ConfigVaultSession.shared.lock()
                        isLocked = true
                        lockedEnvelopeInfo = envelope
                        lastLoadError = nil
                        lastKeychainError = nil
                        lastStorageError = nil
                        return AppConfig()
                    }
                } else {
                    isLocked = true
                    lockedEnvelopeInfo = envelope
                    lastLoadError = nil
                    lastKeychainError = nil
                    lastStorageError = nil
                    return AppConfig()
                }
            }
            isLocked = false
            lockedEnvelopeInfo = nil
            if ConfigVaultSession.shared.isUnlocked(for: url) {
                ConfigVaultSession.shared.lock()
            }
            let config = try makeDecoder().decode(AppConfig.self, from: data)
            lastLoadError = nil
            lastKeychainError = nil
            lastStorageError = nil
            // When falling back to a legacy plaintext config while primary config.json is absent,
            // ALSO inspect primary storage.json so a missing encrypted primary config.json NEVER
            // resurrects stale pre-migration plaintext wallets or wipes primary Keychain / storage.json!
            if readURL != url {
                switch StorageConfig.loadStrict(for: url, allowLegacyFallback: false) {
                case .loaded(let primaryStorage) where primaryStorage.encryptionEnabled:
                    let msg = LocalizedMessage("config.err.primary_encrypted_no_fallback")
                    lastStorageErrorMessage = msg
                    lastLoadErrorMessage = msg
                    FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
                    return AppConfig()
                case .failed(let primaryErr):
                    let msg = LocalizedMessage("config.err.primary_storage_corrupt_no_fallback", primaryErr.localizedDescription)
                    lastStorageErrorMessage = msg
                    lastLoadErrorMessage = msg
                    FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
                    return AppConfig()
                case .loaded, .notFound:
                    break
                }
            }
            lastSavedHash = hashOf(data)
            if lastStorageErrorMessage == nil, case .failed(let storageErr) = StorageConfig.loadStrict(for: readURL) {
                let msg = LocalizedMessage("config.err.storage_corrupt_save_paused", storageErr.localizedDescription)
                lastStorageErrorMessage = msg
                lastLoadErrorMessage = msg
                FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
            }
            guard hydrateKeychain else {
                return config.sanitized()
            }
            let (hydrated, keychainErr) = config.hydratedFromKeychainWithError(configURL: readURL)
            if let keychainErr {
                lastKeychainErrorMessage = keychainErr
                lastLoadErrorMessage = keychainErr
                FileHandle.standardError.write(Data(("[CryptoSweep] \(keychainErr.text)\n").utf8))
            }
            return hydrated.sanitized()
        } catch {
            // Treat as encrypted fail-closed whenever the file carries the encrypted marker OR
            // paired storage.json (either at readURL or primary url when falling back) declares
            // encryptionEnabled == true or is unreadable/corrupt.
            func outcomeEncryptedOrUnknown(_ outcome: StorageConfig.LoadOutcome) -> Bool {
                switch outcome {
                case .loaded(let s): return s.encryptionEnabled
                case .failed: return true
                case .notFound: return false
                }
            }
            var storageSaysEncryptedOrUnknown = outcomeEncryptedOrUnknown(StorageConfig.loadStrict(for: readURL))
            if !storageSaysEncryptedOrUnknown && readURL != url {
                storageSaysEncryptedOrUnknown = outcomeEncryptedOrUnknown(StorageConfig.loadStrict(for: url, allowLegacyFallback: false))
            }
            let encryptedMode = sawEncryptedMarker || storageSaysEncryptedOrUnknown
            let backup = (createIfMissing && !encryptedMode) ? backupCorruptFile(at: readURL) : nil
            let msg: LocalizedMessage = backup.map {
                LocalizedMessage("config.err.parse_failed_backup", $0.lastPathComponent, error.localizedDescription)
            } ?? LocalizedMessage("config.err.parse_failed", error.localizedDescription)
            if encryptedMode {
                ConfigVaultSession.shared.lock()
            }
            isLocked = encryptedMode
            lockedEnvelopeInfo = nil
            lastLoadErrorMessage = msg
            lastKeychainError = nil
            lastStorageError = nil
            FileHandle.standardError.write(Data(("[CryptoSweep] \(msg.text)\n").utf8))
            return AppConfig()
        }
    }

    func hydratedFromKeychainWithError(configURL: URL = AppConfig.configURL) -> (config: AppConfig, error: LocalizedMessage?) {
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
            let err = LocalizedMessage("config.err.keychain_hydrate_failed", failures.joined(separator: ", "))
            return (copy, err)
        }
        return (copy, nil)
    }

    /// Reads `url` back from disk (WITHOUT Keychain hydration) and verifies every wallet's secret
    /// fields persisted cleanly in plaintext before deleting any Keychain copies.
    static func verifyPlaintextReadback(expectedWallets: [WalletConfig], at url: URL = configURL) -> Bool {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? makeDecoder().decode(AppConfig.self, from: data),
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

    static func isFileNotFoundError(_ error: Error) -> Bool {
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
        // If primary config.json does not exist yet while a paired legacy storage.json is active
        // (e.g. headless `--tick`/`--sweep` or post-recovery write before migration), capture the
        // legacy storage bytes up front and pair-migrate storage.json atomically alongside config.json
        // so creating primary config.json NEVER orphans legacy storage metadata.
        let primaryStorageURL = StorageConfig.fileURL(for: url)
        let effectiveStorageURL = StorageConfig.effectiveReadURL(for: url)
        let needsLegacyStoragePairing = !AppConfig.pathExistsOrInaccessible(url.path)
            && effectiveStorageURL != primaryStorageURL
            && !AppConfig.pathExistsOrInaccessible(primaryStorageURL.path)

        func writeConfigWithOptionalLegacyStoragePairing(_ payload: Data, legacyStorageData: Data?) throws {
            try SecureFile.writeAtomic(payload, to: url)
            if let legacyStorageData {
                do {
                    try SecureFile.writeAtomic(legacyStorageData, to: primaryStorageURL)
                } catch {
                    try? FileManager.default.removeItem(at: url)
                    throw error
                }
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
                existingData = try Self.readExistingData(at: readURL)
            } catch {
                ConfigVaultSession.shared.lock()
                AppConfig.isLocked = true
                AppConfig.lockedEnvelopeInfo = nil
                throw ConfigCryptoError.vaultLocked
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
                        userInfo: [NSLocalizedDescriptionKey: L("vault.op.external_newer_rev_reload", existingEnv.revision)]
                    )
                }
            }
            // When full-file encryption is active, all secrets live inside the AEAD envelope
            // (never split into per-wallet local Keychain items so iCloud sync stays self-contained).
            toWrite.settings.useKeychainForSecrets = false
            let storage: StorageConfig
            switch StorageConfig.loadStrict(for: url) {
            case .loaded(let decodedStorage):
                storage = decodedStorage
            case .notFound:
                storage = StorageConfig()
            case .failed(let storageErr):
                let msg = LocalizedMessage("vault.op.storage_corrupt_save", storageErr.localizedDescription)
                if let prevStorageErr = AppConfig.lastStorageErrorMessage, AppConfig.lastLoadErrorMessage == prevStorageErr {
                    AppConfig.lastLoadErrorMessage = msg
                }
                AppConfig.lastStorageErrorMessage = msg
                throw NSError(domain: "AppConfig", code: -5, userInfo: [NSLocalizedDescriptionKey: msg.text])
            }
            let legacyStorageData: Data? = needsLegacyStoragePairing ? (try Data(contentsOf: effectiveStorageURL)) : nil
            var plaintext = try AppConfig.makeEncoder().encode(toWrite)
            defer { wipeDataBuffer(&plaintext) }
            let (envelope, envelopeData) = try ConfigVaultSession.shared.seal(
                plaintext: plaintext,
                deviceID: storage.deviceID
            )
            try writeConfigWithOptionalLegacyStoragePairing(envelopeData, legacyStorageData: legacyStorageData)
            ConfigVaultSession.shared.updateRevision(envelope.revision)
            AppConfig.lastSavedHash = Self.hashOf(envelopeData)
            AppConfig.lastLoadError = nil
            AppConfig.lastStorageError = nil
            AppConfig.isLocked = false
            AppConfig.lockedEnvelopeInfo = nil
            return toWrite
        }
        // Fail-closed defense-in-depth on plaintext write:
        // 1) Inspect existing config.json FIRST so unreadable/encrypted config fails closed (vaultLocked).
        let plainReadURL = AppConfig.effectiveReadURL(for: url)
        do {
            if let existing = try Self.readExistingData(at: plainReadURL),
               ConfigCrypto.isEncryptedEnvelope(existing) {
                AppConfig.isLocked = true
                throw ConfigCryptoError.vaultLocked
            }
        } catch let err as ConfigCryptoError {
            throw err
        } catch {
            AppConfig.isLocked = true
            AppConfig.lockedEnvelopeInfo = nil
            throw ConfigCryptoError.vaultLocked
        }
        // 2) Inspect storage.json strictly: lock ONLY if storage.json explicitly declares encryptionEnabled=true;
        //    if storage.json is corrupt/unreadable alongside verified plaintext config.json, surface a dedicated
        //    storage error instead of falsely trapping the user in LockedVaultPopoverView!
        switch StorageConfig.loadStrict(for: url) {
        case .loaded(let decodedStorage) where decodedStorage.encryptionEnabled:
            AppConfig.isLocked = true
            throw ConfigCryptoError.vaultLocked
        case .failed(let storageErr):
            let msg = LocalizedMessage("vault.op.storage_corrupt_save", storageErr.localizedDescription)
            if let prevStorageErr = AppConfig.lastStorageErrorMessage, AppConfig.lastLoadErrorMessage == prevStorageErr {
                AppConfig.lastLoadErrorMessage = msg
            }
            AppConfig.lastStorageErrorMessage = msg
            throw NSError(domain: "AppConfig", code: -5, userInfo: [NSLocalizedDescriptionKey: msg.text])
        case .loaded, .notFound:
            if let prevStorageErr = AppConfig.lastStorageErrorMessage, AppConfig.lastLoadErrorMessage == prevStorageErr {
                AppConfig.lastLoadErrorMessage = nil
            }
            AppConfig.lastStorageErrorMessage = nil
        }
        // Read legacy storage.json BEFORE touching macOS Keychain so any read error aborts cleanly
        // without leaving Keychain out of sync with config.json.
        let plainLegacyStorageData: Data? = needsLegacyStoragePairing ? (try Data(contentsOf: effectiveStorageURL)) : nil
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
                            userInfo: [NSLocalizedDescriptionKey: L("config.err.keychain_unhydrated_guard", label)]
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
                        userInfo: [NSLocalizedDescriptionKey: L("config.err.keychain_write_rollback")]
                    )
                }
            }
            toWrite.wallets = toWrite.wallets.map { KeychainHelper.stripped($0) }
        }
        do {
            let data = try AppConfig.makeEncoder().encode(toWrite)
            try writeConfigWithOptionalLegacyStoragePairing(data, legacyStorageData: plainLegacyStorageData)
            AppConfig.lastSavedHash = Self.hashOf(data)
            AppConfig.lastLoadError = nil
            AppConfig.lastStorageError = nil
            return hydratedWithCached
        } catch {
            if let snap = keychainSnapshot {
                KeychainHelper.restoreSnapshot(snap, configURL: url)
            }
            throw error
        }
    }

    /// Full 256-bit (64-hex) SHA-256 digest of file bytes.
    static func hashOf(_ data: Data) -> String {
        Hashing.sha256([UInt8](data)).map { String(format: "%02x", $0) }.joined()
    }

    /// Compares two content hashes while remaining backward-compatible with legacy 16-hex truncated
    /// hashes persisted in older `storage.json` files.
    static func hashMatches(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        if a.count == 64 && b.count == 16 { return a.hasPrefix(b) }
        if b.count == 64 && a.count == 16 { return b.hasPrefix(a) }
        return false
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
        copy.settings.language = LocalizationManager.shared.canonicalLanguageChoice(copy.settings.language)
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
                wallets[i].autoTransferPausedReason = L("config.err.target_deleted_paused", deletedName)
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