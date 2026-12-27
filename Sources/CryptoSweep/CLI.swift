import Foundation

/// Headless CLI subcommands: `derive` (address resolution) and `check`
/// (one-shot balance + CNY value query). Useful for scripting and smoke tests.
enum CLI {
    /// `cryptosweep generate [--chain btc|eth|tron] [--testnet] [--save] [--show-secrets]`
    static func generate(args: [String]) -> Int32 {
        var chainInput = "btc"
        var save = false
        var showSecrets = false
        var testnet = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--chain":
                if i + 1 < args.count { chainInput = args[i + 1]; i += 1 }
            case "--save":
                save = true
            case "--show-secrets":
                showSecrets = true
            case "--testnet":
                testnet = true
            default:
                break
            }
            i += 1
        }
        let baseChain: Chain
        switch chainInput.lowercased() {
        case "btc": baseChain = .btc
        case "eth": baseChain = .eth
        case "tron": baseChain = .tron
        default:
            print("未知链: \(chainInput)（支持 btc / eth / tron）")
            return 2
        }
        guard let gw = WalletGenerator.generate(baseChain: baseChain, testnet: testnet) else {
            print("钱包生成失败")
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
            print("（加 --show-secrets 显示助记词/私钥；加 --save 写入配置文件）")
        }
        if save {
            var config = AppConfig.loadOrCreate().sanitized()
            if let loadErr = AppConfig.lastLoadError {
                print("⚠️ \(loadErr)，已中止写入以避免覆盖原文件。")
                return 1
            }
            var wc = WalletConfig()
            let formatter = DateFormatter()
            formatter.dateFormat = "MM-dd HH:mm"
            wc.name = "自动冷钱包 \(formatter.string(from: Date()))"
            wc.chain = gw.chain
            wc.mnemonic = gw.mnemonic
            wc.privateKey = gw.privateKeyHex
            wc.derivationPath = gw.derivationPath
            wc.generated = true
            wc.generatedAt = ISO8601DateFormatter().string(from: Date())
            wc.enabled = true
            config.upsert(wc)
            do {
                try config.save()
                print("已保存到配置文件: \(AppConfig.configURL.path)")
            } catch {
                print("保存失败: \(error.localizedDescription)")
                return 1
            }
        }
        return 0
    }

    static func derive() -> Int32 {
        let config = AppConfig.loadOrCreate().sanitized()
        if let loadErr = AppConfig.lastLoadError {
            print("⚠️ \(loadErr)")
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
        let config = AppConfig.loadOrCreate().sanitized()
        if let loadErr = AppConfig.lastLoadError {
            print("⚠️ \(loadErr)")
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

        let sym = config.settings.fiatCurrency.symbol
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
            let unitText = rt.priceCNY.map { String(format: " (@%@%.4g/%@)", sym, $0, rt.resolved.symbol) } ?? ""
            let valueText = rt.valueCNY.map { String(format: " ≈ %@%.2f", sym, $0) } ?? " (暂无报价)"
            print("✓ \(rt.displayName): \(rt.balanceText)\(valueText)\(unitText)")
            for h in rt.extraHoldings {
                let hv = h.valueCNY.map { String(format: " ≈ %@%.2f", sym, $0) } ?? " (暂无报价)"
                print("  + \(h.balanceText)\(hv)")
            }
            if rt.unpricedTokenCount > 0 {
                print("  （另含 \(rt.unpricedTokenCount) 个未识别/未定价代币）")
            }
        }
        if totalCNY > 0 {
            print(String(format: "\n总计 ≈ %@%.2f", sym, totalCNY))
        }
        return failures == 0 ? 0 : 1
    }

    /// `cryptosweep lookup <address>` — direct balance + fiat lookup for any public address.
    static func lookup(address: String) async -> Int32 {
        let config = AppConfig.loadOrCreate().sanitized()
        let fiat = config.settings.fiatCurrency
        do {
            let result = try await AddressLookupService.lookup(rawAddress: address, providers: config.providers, fiat: fiat)
            let sym = result.fiat.symbol
            var header = "[\(result.chainLabel)] \(result.address)"
            if let activated = result.isActivated, !activated {
                header += " (未激活)"
            }
            print(header)
            for h in result.holdings {
                let unit = h.priceCNY.map { String(format: " @%@%.4g", sym, $0) } ?? ""
                let value = h.valueCNY.map { String(format: " ≈ %@%.2f", sym, $0) } ?? (result.isTestnet ? "" : " (暂无报价)")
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
                print(String(format: "总市值 ≈ %@%.2f", sym, result.totalCNY))
            }
            return 0
        } catch {
            print("✗ \(error.localizedDescription)")
            return 1
        }
    }

}