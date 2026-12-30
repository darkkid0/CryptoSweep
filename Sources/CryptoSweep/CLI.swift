import Foundation
import Darwin

/// Headless CLI subcommands: `derive` (address resolution), `check` (one-shot read-only
/// balance + fiat query), `lookup`, and `generate`. Useful for scripting and smoke tests.
enum CLI {
    private static func printError(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }

    /// Securely reads a password file using `O_NOFOLLOW`, verifying regular file, `0600` max mode
    /// (`(st_mode & 0o077) == 0`), and `<= 4096` bytes, then zeroes the read buffer and strips at
    /// most one trailing `\r\n` or `\n`.
    private static func readSecurePasswordFile(at path: String) -> Result<String, NSError> {
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else {
            let err = errno
            let msg = (err == ELOOP)
                ? "拒绝读取符号链接密码文件: \(path)"
                : "无法读取密码文件 \(path): \(String(cString: strerror(err)))"
            return .failure(NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [NSLocalizedDescriptionKey: msg]))
        }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0 else {
            let err = errno
            return .failure(NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [NSLocalizedDescriptionKey: "无法检查密码文件属性: \(path)"]))
        }
        guard (st.st_mode & S_IFMT) == S_IFREG else {
            return .failure(NSError(domain: "CLI", code: -1, userInfo: [NSLocalizedDescriptionKey: "密码文件必须是普通文件: \(path)"]))
        }
        guard (st.st_mode & 0o077) == 0 else {
            return .failure(NSError(domain: "CLI", code: -2, userInfo: [NSLocalizedDescriptionKey: "密码文件权限过于宽松（须为 0600 或 0400，请先执行 chmod 600 \(path)）"]))
        }
        let maxBytes = 4096
        guard st.st_size >= 0 && Int(st.st_size) <= maxBytes else {
            return .failure(NSError(domain: "CLI", code: -3, userInfo: [NSLocalizedDescriptionKey: "密码文件体积超出安全上限（最大 4096 字节）: \(path)"]))
        }
        var buf = [UInt8](repeating: 0, count: maxBytes + 1)
        defer {
            buf.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress {
                    _ = memset_s(base, ptr.count, 0, ptr.count)
                }
            }
        }
        var total = 0
        while total < maxBytes + 1 {
            let n = buf.withUnsafeMutableBytes { ptr in
                Darwin.read(fd, ptr.baseAddress?.advanced(by: total), (maxBytes + 1) - total)
            }
            if n < 0 {
                if errno == EINTR { continue }
                let err = errno
                return .failure(NSError(domain: NSPOSIXErrorDomain, code: Int(err), userInfo: [NSLocalizedDescriptionKey: "读取密码文件失败: \(String(cString: strerror(err)))"]))
            }
            if n == 0 { break }
            total += n
        }
        guard total <= maxBytes else {
            return .failure(NSError(domain: "CLI", code: -3, userInfo: [NSLocalizedDescriptionKey: "密码文件体积超出安全上限（最大 4096 字节）: \(path)"]))
        }
        // Strip at most one trailing CRLF / LF / CR at the UTF-8 byte level
        // (in Swift, "\r\n" is a single extended grapheme cluster so String.removeLast(2) would over-strip).
        var len = total
        if len >= 2 && buf[len - 2] == 0x0D && buf[len - 1] == 0x0A {
            len -= 2
        } else if len >= 1 && (buf[len - 1] == 0x0A || buf[len - 1] == 0x0D) {
            len -= 1
        }
        guard let raw = String(bytes: buf[0..<len], encoding: .utf8) else {
            return .failure(NSError(domain: "CLI", code: -4, userInfo: [NSLocalizedDescriptionKey: "密码文件不是有效的 UTF-8 文本: \(path)"]))
        }
        return .success(raw)
    }

    /// Unlocks an encrypted config file on disk for CLI commands using (in priority order):
    /// 1) `CRYPTOSWEEP_PASSWORD_FILE` (recommended for scripts/cron; requires `0600` regular file)
    /// 2) `CRYPTOSWEEP_PASSWORD`
    /// 3) Interactive no-echo TTY prompt (when stdin is a terminal)
    /// Returns `true` when config is plaintext or unlocked cleanly; returns `false` on error.
    @discardableResult
    static func ensureUnlockedIfNeeded(at url: URL = AppConfig.configURL) -> Bool {
        let readURL = AppConfig.effectiveReadURL(for: url)
        guard let rawData = try? Data(contentsOf: readURL),
              ConfigCrypto.isEncryptedEnvelope(rawData) else { return true }
        if ConfigVaultSession.shared.isUnlocked(for: url) { return true }

        // Validate envelope format/version BEFORE prompting so corrupt/v2 files report their real error immediately.
        do {
            _ = try ConfigCrypto.inspectEnvelope(rawData)
        } catch {
            printError("✗ 加密配置文件无法读取: \(error.localizedDescription)")
            return false
        }

        var password: String?
        let env = ProcessInfo.processInfo.environment
        if let path = env["CRYPTOSWEEP_PASSWORD_FILE"]?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty {
            switch readSecurePasswordFile(at: path) {
            case .success(let value):
                password = value
            case .failure(let err):
                printError("错误: \(err.localizedDescription)")
                return false
            }
        } else if let envPass = env["CRYPTOSWEEP_PASSWORD"], !envPass.isEmpty {
            password = envPass
        } else if isatty(STDIN_FILENO) != 0 {
            password = readPasswordFromTTY(prompt: "请输入 CryptoSweep 配置文件主密码: ")
        } else {
            printError("⚠️ 配置文件已加密（AES-256-GCM）。请在交互终端运行以输入主密码，或设置 CRYPTOSWEEP_PASSWORD_FILE 环境变量。")
            return false
        }

        guard let pwd = password, !pwd.isEmpty else {
            printError("错误: 主密码不能为空")
            return false
        }
        do {
            _ = try AppConfig.unlockOnDisk(password: pwd, at: url)
            return true
        } catch {
            printError("✗ 解锁加密配置文件失败: \(error.localizedDescription)")
            return false
        }
    }

    /// Reads a password from `/dev/tty` with echo off using libc `readpassphrase`, which cleanly
    /// handles `SIGINT` (Ctrl-C) and restores terminal `ECHO` automatically, then zeroes the buffer.
    private static func readPasswordFromTTY(prompt: String) -> String? {
        var buf = [CChar](repeating: 0, count: 1024)
        defer {
            buf.withUnsafeMutableBytes { ptr in
                if let base = ptr.baseAddress {
                    _ = memset_s(base, ptr.count, 0, ptr.count)
                }
            }
        }
        guard readpassphrase(prompt, &buf, buf.count, RPP_ECHO_OFF | RPP_REQUIRE_TTY) != nil else {
            return nil
        }
        return String(cString: buf)
    }

    /// `cryptosweep generate [--chain btc|eth|tron] [--testnet] [--save] [--show-secrets]`
    static func generate(args: [String]) -> Int32 {
        defer { ConfigVaultSession.shared.lock() }
        var chainInput = "btc"
        var chainSpecified = false
        var save = false
        var showSecrets = false
        var testnet = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--chain":
                guard !chainSpecified else {
                    printError("错误: 不支持重复指定 --chain 参数")
                    return 2
                }
                guard i + 1 < args.count, !args[i + 1].hasPrefix("-") else {
                    printError("错误: --chain 缺少参数（支持 btc / eth / tron）")
                    return 2
                }
                chainInput = args[i + 1]
                chainSpecified = true
                i += 1
            case "--save":
                save = true
            case "--show-secrets":
                showSecrets = true
            case "--testnet":
                testnet = true
            default:
                printError("未知参数: \(args[i])")
                printError("用法: cryptosweep generate [--chain btc|eth|tron] [--testnet] [--save] [--show-secrets]")
                return 2
            }
            i += 1
        }
        let baseChain: Chain
        switch chainInput.lowercased() {
        case "btc": baseChain = .btc
        case "eth": baseChain = .eth
        case "tron": baseChain = .tron
        default:
            printError("未知链: \(chainInput)（支持 btc / eth / tron）")
            return 2
        }

        // When saving, check config health & testnet compatibility BEFORE generating (read-only first!).
        var existingConfig: AppConfig?
        var prevRawData: Data?
        if save {
            guard ensureUnlockedIfNeeded() else { return 1 }
            do {
                prevRawData = try AppConfig.readExistingData(at: AppConfig.configURL)
            } catch {
                printError("⚠️ 无法读取现有配置文件，已中止写入：\(error.localizedDescription)")
                return 1
            }
            let loaded = AppConfig.loadOrCreate(createIfMissing: false).sanitized()
            if AppConfig.isLocked {
                printError("⚠️ 配置文件已加密且未解锁，已中止写入。")
                return 1
            }
            if let loadErr = AppConfig.lastKeychainError ?? AppConfig.lastStorageError ?? AppConfig.lastLoadError {
                printError("⚠️ \(loadErr)，已中止写入以避免覆盖原文件。")
                return 1
            }
            if baseChain == .btc && testnet != loaded.settings.testnet {
                printError("错误: --testnet=\(testnet) 与当前配置文件 settings.testnet=\(loaded.settings.testnet) 不一致，请先统一网络模式后再保存。")
                return 2
            }
            existingConfig = loaded
        }

        guard let gw = WalletGenerator.generate(baseChain: baseChain, testnet: testnet) else {
            printError("钱包生成失败")
            return 1
        }
        print("链: \(gw.chain.rawValue)\(testnet && baseChain == .btc ? " (testnet)" : "")")
        print("地址: \(gw.address)")
        print("派生路径: \(gw.derivationPath)")
        if showSecrets {
            print("助记词: \(gw.mnemonic)")
            print("私钥: \(gw.privateKeyHex)")
            print("⚠️ 注意 shell 历史与屏幕肩窥风险。")
        } else {
            print("（加 --show-secrets 显示助记词/私钥；加 --save 写入并验证配置文件）")
        }
        if save, let previousConfig = existingConfig {
            var config = previousConfig
            var wc = WalletConfig()
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm"
            wc.name = "\(gw.chain.rawValue.uppercased()) 收款冷钱包 \(formatter.string(from: Date()))"
            wc.chain = gw.chain
            wc.mnemonic = gw.mnemonic
            wc.privateKey = gw.privateKeyHex
            wc.derivationPath = gw.derivationPath
            wc.isVault = true
            wc.sweepEnabled = false
            wc.verifiedLocally = false
            wc.generated = true
            wc.generatedAt = ISO8601DateFormatter().string(from: Date())
            wc.enabled = true

            // Run full offline cryptographic verification before persisting.
            let cryptoSteps = WalletGenerator.verifyCryptographically(
                wallet: wc,
                expectedAddress: gw.address,
                testnet: testnet
            )
            guard cryptoSteps.allSatisfy(\.passed) else {
                let reason = cryptoSteps.first(where: { !$0.passed })?.detail ?? "密码学自检失败"
                printError("✗ 新建冷钱包校验失败，已中止保存：\(reason)")
                return 1
            }

            // Capture StorageConfig BEFORE config.save() creates ~/.config/cryptosweep/config.json
            // so legacy App Support storage.json is paired & migrated cleanly alongside config.json.
            let preSaveStorage = StorageConfig.load(for: AppConfig.configURL)
            let preSaveStorageExisted = StorageConfig.existsOnDisk(for: AppConfig.configURL)
            config.upsert(wc)
            do {
                try config.save()
            } catch {
                printError("保存失败: \(error.localizedDescription)")
                return 1
            }

            // Read back from disk and verify full cryptographic recovery.
            let diskStep = WalletGenerator.verifyPersistedOnDisk(
                walletID: wc.id,
                expectedAddress: gw.address,
                testnet: testnet
            )
            guard diskStep.passed else {
                if config.settings.useKeychainForSecrets {
                    KeychainHelper.delete(walletID: wc.id)
                }
                if AppConfig.restoreRawConfigFile(prevRawData) {
                    printError("✗ 磁盘回读校验失败，已回滚配置文件：\(diskStep.detail)")
                } else {
                    printError("✗ 磁盘回读校验失败，且回滚原配置文件失败，请手动检查 \(AppConfig.configURL.path)：\(diskStep.detail)")
                }
                return 1
            }

            // Migrate legacy storage.json alongside ~/.config/cryptosweep/config.json IMMEDIATELY after
            // disk verification succeeds and BEFORE the second config.save(), so the second save seals
            // with the preserved original deviceID (never a phantom random UUID) and migration survives
            // even if updating verifiedLocally fails.
            if ConfigVaultSession.shared.isUnlocked(for: AppConfig.configURL) {
                let primaryStoragePath = StorageConfig.fileURL(for: AppConfig.configURL).path
                if (preSaveStorage.encryptionEnabled || preSaveStorageExisted)
                    && !FileManager.default.fileExists(atPath: primaryStoragePath) {
                    var migrated = preSaveStorage
                    migrated.encryptionEnabled = true
                    try? migrated.save(for: AppConfig.configURL)
                }
            }

            wc.verifiedLocally = true
            config.upsert(wc)
            do {
                try config.save()
                print("✓ 已保存并通过本地回读与签名闭环验证（收款冷钱包）: \(AppConfig.configURL.path)")
            } catch {
                printError("警告: 钱包已验证保存，但更新验证标记失败: \(error.localizedDescription)")
            }

            // If encrypted + iCloud Drive sync is enabled, push the verified persisted encrypted config synchronously.
            if ConfigVaultSession.shared.isUnlocked(for: AppConfig.configURL) {
                var storage = StorageConfig.load(for: AppConfig.configURL)
                if storage.encryptionEnabled && storage.iCloudSyncEnabled,
                   let encData = try? Data(contentsOf: AppConfig.configURL) {
                    switch CloudSyncService.push(localEnvelopeData: encData, storage: storage, forceOverwrite: false) {
                    case .pushed(let rev, let hash, let syncedAt):
                        storage.lastSyncedRevision = rev
                        storage.lastSyncedEnvelopeHash = hash
                        storage.lastSyncedAt = syncedAt
                        try? storage.save(for: AppConfig.configURL)
                        print("✓ 已同步加密配置至 iCloud Drive（rev #\(rev)）")
                    case .unchanged:
                        break
                    case .downloadingPlaceholder:
                        printError("⚠️ iCloud 云端文件正在下载占位，本次未推送；请稍后在应用中点击「立即同步」。")
                    case .conflict(let info):
                        printError("⚠️ 检测到 iCloud 同步冲突（本地 rev #\(info.localRevision) vs 云端 rev #\(info.remoteRevision)），已保留本地保存，请在应用中处理冲突。")
                    case .unavailable(let msg), .failed(let msg):
                        printError("⚠️ 已保存至本地，但 iCloud Drive 同步未完成：\(msg.text)")
                    }
                }
            }
        }
        return 0
    }

    static func derive() -> Int32 {
        defer { ConfigVaultSession.shared.lock() }
        guard ensureUnlockedIfNeeded() else { return 1 }
        let config = AppConfig.loadOrCreate(createIfMissing: false).sanitized()
        if AppConfig.isLocked {
            printError("⚠️ 配置文件已加密且未解锁。")
            return 1
        }
        if let loadErr = AppConfig.lastKeychainError ?? AppConfig.lastStorageError ?? AppConfig.lastLoadError {
            printError("⚠️ \(loadErr)")
            return 1
        }
        guard !config.wallets.isEmpty else {
            print("配置中没有钱包。编辑: \(AppConfig.configURL.path)")
            return 0
        }
        var failures = 0
        for wallet in config.wallets {
            let resolved = WalletResolver.resolve(wallet, testnet: config.settings.testnet)
            let fallbackName = resolved.address.isEmpty ? wallet.id : String(resolved.address.prefix(10)) + "…"
            let displayName = wallet.name.isEmpty ? fallbackName : wallet.name
            if let error = resolved.error {
                print("✗ \(displayName): \(error)")
                failures += 1
            } else {
                let typeSuffix = resolved.btcType.map { " (\($0.rawValue))" } ?? ""
                let sweepSuffix = wallet.isVault ? " [收款冷钱包]" : (wallet.sweepEnabled ? " [自动转账开启]" : "")
                print("✓ \(displayName): \(resolved.address)\(typeSuffix)\(sweepSuffix)")
            }
        }
        return failures == 0 ? 0 : 1
    }

    static func check() async -> Int32 {
        defer { ConfigVaultSession.shared.lock() }
        guard ensureUnlockedIfNeeded() else { return 1 }
        let config = AppConfig.loadOrCreate(createIfMissing: false).sanitized()
        if AppConfig.isLocked {
            printError("⚠️ 配置文件已加密且未解锁。")
            return 1
        }
        if let loadErr = AppConfig.lastKeychainError ?? AppConfig.lastStorageError ?? AppConfig.lastLoadError {
            printError("⚠️ \(loadErr)")
            return 1
        }
        guard !config.wallets.isEmpty else {
            print("配置中没有钱包。编辑: \(AppConfig.configURL.path)")
            return 0
        }

        // Reuse MonitorEngine in strictly read-only mode so `check`, `--tick`, and the GUI
        // share identical multi-token discovery, per-host rate limiting, and deduplicated totals.
        var readOnlyConfig = config
        readOnlyConfig.settings.autoSweepMaster = false
        readOnlyConfig.settings.notifyEnabled = false
        readOnlyConfig.settings.soundAlertEnabled = false
        let frozenConfig = readOnlyConfig
        let (runtimes, totalCNY) = await MainActor.run { () -> MonitorEngine in
            let log = EventLog(persistToFile: false)
            return MonitorEngine(config: frozenConfig, eventLog: log)
        }.runReadOnlySnapshot()

        let fiat = config.settings.fiatCurrency
        var failures = 0
        for rt in runtimes {
            if !rt.config.enabled {
                print("- \(rt.displayName): 已停用")
                continue
            }
            if let err = rt.lastError {
                print("✗ \(rt.displayName): \(err)")
                failures += 1
                continue
            }
            let unitText = rt.priceCNY.map { " (@\(Format.unitPrice($0, currency: fiat))/\(rt.displaySymbol))" } ?? ""
            let valueText = rt.valueCNY.map { " ≈ " + Format.fiat($0, currency: fiat) } ?? " (暂无报价)"
            print("✓ \(rt.displayName): \(rt.balanceText)\(valueText)\(unitText)")
            for h in rt.extraHoldings {
                let hv = h.valueCNY.map { " ≈ " + Format.fiat($0, currency: fiat) } ?? " (暂无报价)"
                print("  + \(h.balanceText)\(hv)")
            }
            if rt.unpricedTokenCount > 0 {
                print("  （另含 \(rt.unpricedTokenCount) 个未识别/未定价代币）")
            }
        }
        if totalCNY > 0 {
            print("\n总计 ≈ " + Format.fiat(totalCNY, currency: fiat))
        }
        return failures == 0 ? 0 : 1
    }

    /// `cryptosweep lookup <address>` — direct balance + fiat lookup for any public address.
    static func lookup(address: String) async -> Int32 {
        let config: AppConfig
        if AppConfig.isConfigEncryptedOnDisk() && !ConfigVaultSession.shared.isUnlocked {
            // Public address lookup does not require private keys — fall back cleanly to defaults.
            config = AppConfig().sanitized()
        } else {
            config = AppConfig.loadOrCreate(createIfMissing: false, hydrateKeychain: false).sanitized()
        }
        let fiat = config.settings.fiatCurrency
        do {
            let result = try await AddressLookupService.lookup(
                rawAddress: address,
                providers: config.providers,
                fiat: fiat,
                testnet: config.settings.testnet
            )
            var header = "[\(result.chainLabel)] \(result.address)"
            if let activated = result.isActivated, !activated {
                header += " (未激活)"
            }
            print(header)
            for h in result.holdings {
                let unit = h.priceCNY.map { " @\(Format.unitPrice($0, currency: result.fiat))" } ?? ""
                let value = h.valueCNY.map { " ≈ " + Format.fiat($0, currency: result.fiat) } ?? (result.isTestnet ? "" : " (暂无报价)")
                print("  • \(h.balanceText)\(value)\(unit)")
            }
            if !result.unpricedItems.isEmpty {
                print("未识别 / 未定价代币（不计入总市值，谨防空投/仿盘）：")
                for item in result.unpricedItems {
                    let sym = item.symbol.map { "\($0) " } ?? ""
                    print("  - \(sym)\(item.contract) (\(item.amountText))")
                }
            }
            if let warning = result.priceWarning {
                print("⚠️ \(warning)")
            }
            if let note = result.note {
                print("ℹ️ \(note)")
            }
            if !result.isTestnet {
                print("总市值 ≈ " + Format.fiat(result.totalCNY, currency: result.fiat))
            }
            return 0
        } catch {
            printError("✗ \(error.localizedDescription)")
            return 1
        }
    }
}