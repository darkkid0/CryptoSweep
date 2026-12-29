import Foundation

/// Live fee and network resource estimate displayed before confirming a manual transfer.
struct TransferFeeEstimate: Equatable {
    let feeText: String
    let feeFiat: Double?
    let fiatCurrency: FiatCurrency
    let netReceiveText: String?
    let detailNote: String?
    let tronResource: TronApi.AccountResource?
}

/// Typed error indicating live on-chain token balance is already 0 (e.g. indexed explorer lag).
struct TxEmptyBalanceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Typed error indicating live on-chain balance dropped below auto-transfer threshold between Phase 1 and Phase 2.
struct TxBelowThresholdError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// Shared, zero-duplication transaction construction, fee estimation, signing, and broadcast
/// service used by both automatic/manual sweeps and explicit wallet-detail transfers.
enum TxService {
    /// Hard safety cap for ERC-20 `transfer()` gas limit to prevent honeypot/malicious contracts
    /// from draining native ETH gas.
    static let maxERC20GasLimit: UInt64 = 300_000
    /// Hard safety cap for native EVM transfers (covers Arbitrum L2+L1 gas & Safe/AA receivers while blocking gas griefing).
    static let maxNativeEVMGasLimit: UInt64 = 300_000
    /// Hard safety cap for recommended BTC fee rate (sat/vB) during automatic transfers.
    static let maxAutoBTCFeeRateSatPerVByte = 500
    /// Hard safety ceiling for recommended BTC fee rate (sat/vB) during manual transfers / CLI `--sweep`.
    static let maxManualBTCFeeRateSatPerVByte = 1_000
    /// Standard Bitcoin dust floor in satoshis.
    static let btcDustSats: UInt64 = 546
    /// Conservative cap below Bitcoin Core's 100,000 vB (400,000 WU) MAX_STANDARD_TX_WEIGHT limit.
    static let maxStandardBTCVsize = 90_000
    /// TRON account creation fee (~1 TRX) + bandwidth buffer when sending native TRX to an unactivated address.
    static let tronActivationFeeSun: UInt64 = 1_100_000
    /// Conservative TRON bandwidth burn buffer (~0.35 TRX) when free daily bandwidth is exhausted.
    static let tronBandwidthBufferSun: UInt64 = 350_000

    /// Overflow-safe TRON energy cost calculator (sun), with optional percentage headroom.
    /// Returns `nil` on negative inputs or 64-bit arithmetic overflow (fail closed).
    static func safeTronEnergyCostSun(energy: Int64, priceSun: Int64, marginPercent: Int = 10) -> UInt64? {
        guard energy >= 0, priceSun > 0, marginPercent >= 0 else { return nil }
        if energy == 0 { return 0 }
        let (base, ov1) = UInt64(energy).multipliedReportingOverflow(by: UInt64(priceSun))
        guard !ov1 else { return nil }
        if marginPercent == 0 { return base }
        let m = UInt64(marginPercent)
        let (qMul, ovQ) = (base / 100).multipliedReportingOverflow(by: m)
        let (rMul, ovR) = (base % 100).multipliedReportingOverflow(by: m)
        guard !ovQ, !ovR else { return nil }
        let (rCeilNum, ovC) = rMul.addingReportingOverflow(99)
        guard !ovC else { return nil }
        let (headroom, ovH) = qMul.addingReportingOverflow(rCeilNum / 100)
        guard !ovH else { return nil }
        let (total, ov2) = base.addingReportingOverflow(headroom)
        guard !ov2 else { return nil }
        return total
    }

    static func safeAddUInt64(_ a: UInt64, _ b: UInt64) -> UInt64? {
        let (sum, ov) = a.addingReportingOverflow(b)
        return ov ? nil : sum
    }

    /// Evaluates TRON TRC-20 fee_limit (caps TOTAL energy = staked + burned per java-tron VMActuator)
    /// and liquid TRX affordability (covers ONLY un-staked shortfall + bandwidth buffer).
    static func evaluateTronTRC20Affordability(
        energyNeeded: Int64,
        energyAvailable: Int64,
        bandwidthAvailable: Int64,
        energyPriceSun: Int64,
        feeLimitSun: UInt64,
        availableTrxSun: UInt64
    ) throws -> (requiredFeeLimitSun: UInt64, liquidBurnSun: UInt64) {
        guard let requiredFeeLimitSun = safeTronEnergyCostSun(energy: energyNeeded, priceSun: energyPriceSun, marginPercent: 10) else {
            throw txError("TRC20 能量费用计算溢出，已中止转出")
        }
        guard feeLimitSun >= requiredFeeLimitSun else {
            let needCapTRX = String(format: "%.2f", Double(requiredFeeLimitSun) / 1e6)
            let curCapTRX = String(format: "%.2f", Double(feeLimitSun) / 1e6)
            throw txError("TRON fee_limit 需覆盖总能量上限（预计 \(energyNeeded) 能量，需 fee_limit ≥ \(needCapTRX) TRX），当前仅设 \(curCapTRX) TRX，已中止以防链上 OUT_OF_ENERGY")
        }
        let energyShortfall = max(Int64(0), energyNeeded - max(Int64(0), energyAvailable))
        guard let energyBurnSun = safeTronEnergyCostSun(energy: energyShortfall, priceSun: energyPriceSun, marginPercent: 10) else {
            throw txError("TRC20 TRX 燃烧费用计算溢出，已中止转出")
        }
        let bwSun: UInt64 = bandwidthAvailable < 350 ? Self.tronBandwidthBufferSun : 0
        guard let liquidBurnSun = safeAddUInt64(energyBurnSun, bwSun) else {
            throw txError("TRC20 TRX 总燃烧费用计算溢出，已中止转出")
        }
        if liquidBurnSun > 0 {
            guard availableTrxSun >= liquidBurnSun else {
                let haveTRX = String(format: "%.4g", Double(availableTrxSun) / 1e6)
                let needTRX = String(format: "%.2f", Double(liquidBurnSun) / 1e6)
                throw txError("可用 TRX 余额不足支付 TRC20 能量/带宽费（可用 \(haveTRX) TRX，预计需 \(needTRX) TRX），已中止以防烧费失败")
            }
        }
        return (requiredFeeLimitSun, liquidBurnSun)
    }

    static func txError(_ message: String) -> NSError {
        NSError(domain: "TxService", code: -1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    static func scriptForAddress(_ parsed: BTCAddress.Parsed) -> [UInt8] {
        switch parsed.type {
        case .p2pkh: return BitcoinScript.p2pkh(hash160: parsed.hash160)
        case .p2wpkh: return BitcoinScript.p2wpkh(hash160: parsed.hash160)
        case .p2shP2wpkh: return BitcoinScript.p2sh(scriptHash: parsed.hash160)
        }
    }

    static func safeUInt64Ceil(_ value: Double) -> UInt64 {
        guard value.isFinite, value > 0 else { return 0 }
        let rounded = value.rounded(.up)
        let cap = Double(UInt64.max - 1)
        if rounded >= cap { return UInt64.max - 1 }
        return UInt64(rounded)
    }

    static func safeFeeSats(vsize: Int, rate: Int, factor: Double, addOne: Bool = true) -> UInt64 {
        let safeVsize = max(0, vsize)
        let safeRate = max(0, rate)
        let safeFactor = factor.isFinite ? max(1.0, factor) : 1.0
        let base = safeUInt64Ceil(Double(safeVsize) * Double(safeRate) * safeFactor)
        guard addOne else { return base }
        let (sum, ov) = base.addingReportingOverflow(1)
        return ov ? UInt64.max : sum
    }

    static func btcVsizeConstants(for type: BTCAddressType, compressed: Bool) -> (input: Int, output: Int, overhead: Int) {
        switch type {
        case .p2wpkh:     return (68, 31, 11)
        case .p2shP2wpkh: return (91, 32, 11)
        case .p2pkh:      return (compressed ? 148 : 180, 34, 10)
        }
    }

    static func btcVarintExtraBytes(inputCount: Int) -> Int {
        max(0, Transaction.varint(UInt64(max(0, inputCount))).count - 1)
    }

    /// Selects UTXOs while keeping total transaction vsize safely below Bitcoin Core's 100 kvB
    /// standardness limit (`maxStandardBTCVsize`). When truncation is needed, picks largest UTXOs first.
    static func selectStandardBTCUTXOs(
        usable: [BTCUTXO],
        inputVsize: Int,
        targetOutputVsize: Int,
        changeOutputVsize: Int,
        overhead: Int
    ) -> (selected: [BTCUTXO], truncatedCount: Int) {
        guard !usable.isEmpty, inputVsize > 0 else { return (usable, 0) }
        let fixedOverhead = targetOutputVsize + changeOutputVsize + overhead + 4
        let maxInputs = max(1, (maxStandardBTCVsize - fixedOverhead) / inputVsize)
        guard usable.count > maxInputs else { return (usable, 0) }
        let sorted = usable.sorted { $0.valueSats > $1.valueSats }
        return (Array(sorted.prefix(maxInputs)), usable.count - maxInputs)
    }

    /// Pure, deterministic BTC output planner with explicit change output for `.excess` and `.exact`,
    /// plus a mandatory post-construction miner-fee upper-bound invariant check.
    static func planBTCOutputs(
        utxos: [BTCUTXO],
        source: BTCAddress.Parsed,
        sourceCompressed: Bool,
        target: BTCAddress.Recipient,
        plan: BTCPlan,
        rateSatPerVByte: Int,
        feeSafetyFactor: Double,
        logTag: String
    ) throws -> (sendSats: UInt64, outputs: [TxOut], expectedFeeSats: UInt64) {
        guard !utxos.isEmpty else { throw txError("没有可用的 UTXO") }
        let dims = btcVsizeConstants(for: source.type, compressed: sourceCompressed)
        let safeFactor = feeSafetyFactor.isFinite ? max(1.0, feeSafetyFactor) : 1.0
        let safeRate = max(1, rateSatPerVByte)
        let varintExtra = btcVarintExtraBytes(inputCount: utxos.count)

        var total: U256 = .zero
        for u in utxos { total = total.adding(U256(u.valueSats)) }

        let feeForOneOutput: U256 = {
            let vsize = utxos.count * dims.input + target.outputSizeVBytes + dims.overhead + varintExtra
            return U256(safeFeeSats(vsize: vsize, rate: safeRate, factor: safeFactor, addOne: true))
        }()
        let feeForTwoOutputs: U256 = {
            let vsize = utxos.count * dims.input + target.outputSizeVBytes + dims.output + dims.overhead + varintExtra
            return U256(safeFeeSats(vsize: vsize, rate: safeRate, factor: safeFactor, addOne: true))
        }()

        let sendU256: U256
        var outputs: [TxOut] = []

        if plan.isExcessSweep {
            // `.excess` MUST return `reserveThresholdSats` back to `source` as a change output;
            // omitting change would burn the entire retained threshold as Bitcoin miner fee.
            guard plan.reserveThresholdSats >= U256(btcDustSats),
                  plan.reserveThresholdSats.w[0] == 0,
                  plan.reserveThresholdSats.w[1] == 0,
                  plan.reserveThresholdSats.w[2] == 0 else {
                throw txError("BTC 超额转出保留阈值必须 ≥ \(btcDustSats) sat（粉尘下限），否则无法构造找零输出")
            }
            let (needed, ov) = plan.reserveThresholdSats.addingWithCarry(feeForTwoOutputs)
            guard !ov, total > needed else {
                throw txError("余额不足以保留阈值并支付 2 输出手续费（约需 \(feeForTwoOutputs.decimalString) sat）")
            }
            let d = total.subtracting(needed)
            guard !d.isZero, d >= U256(btcDustSats), d.w[0] == 0, d.w[1] == 0, d.w[2] == 0 else {
                throw txError("扣除手续费与保留额后可转金额低于粉尘下限 (\(btcDustSats) sat)，跳过\(logTag)")
            }
            sendU256 = d
            outputs = [
                TxOut(valueSats: sendU256.w[3], scriptPubKey: target.scriptPubKey),
                TxOut(valueSats: plan.reserveThresholdSats.w[3], scriptPubKey: scriptForAddress(source)),
            ]
        } else {
            switch plan.mode {
            case .all:
                guard total > feeForOneOutput else {
                    throw txError("余额不足以支付手续费（约需 \(feeForOneOutput.decimalString) sat）")
                }
                sendU256 = total.subtracting(feeForOneOutput)
                guard sendU256 >= U256(btcDustSats), sendU256.w[0] == 0, sendU256.w[1] == 0, sendU256.w[2] == 0 else {
                    throw txError("扣除手续费后余额低于粉尘下限 (\(btcDustSats) sat)")
                }
                outputs = [TxOut(valueSats: sendU256.w[3], scriptPubKey: target.scriptPubKey)]
            case .exact(let requested):
                guard requested >= U256(btcDustSats), requested.w[0] == 0, requested.w[1] == 0, requested.w[2] == 0 else {
                    throw txError("BTC 转账金额不能低于粉尘下限 (\(btcDustSats) sat)")
                }
                let (needed1, ov1) = requested.addingWithCarry(feeForOneOutput)
                guard !ov1, total >= needed1 else {
                    throw txError("余额不足以支付转账金额与手续费（约需 \(needed1.decimalString) sat）")
                }
                sendU256 = requested
                outputs = [TxOut(valueSats: requested.w[3], scriptPubKey: target.scriptPubKey)]
                let (needed2, ov2) = requested.addingWithCarry(feeForTwoOutputs)
                if !ov2 && total >= needed2 {
                    let change = total.subtracting(needed2)
                    if change >= U256(btcDustSats) && change.w[0] == 0 && change.w[1] == 0 && change.w[2] == 0 {
                        outputs.append(TxOut(valueSats: change.w[3], scriptPubKey: scriptForAddress(source)))
                    }
                }
            }
        }

        // Mandatory post-construction miner-fee safety invariant:
        // sum(inputs) - sum(outputs) must never exceed expectedFee + dust absorption tolerance.
        var outputSum: U256 = .zero
        for out in outputs { outputSum = outputSum.adding(U256(out.valueSats)) }
        guard total >= outputSum else {
            throw txError("BTC 交易输出总额大于输入总额，已中止构造")
        }
        let actualFee = total.subtracting(outputSum)
        let expectedFee = outputs.count >= 2 ? feeForTwoOutputs : feeForOneOutput
        // When `.exact` omits a sub-dust change output, the extra absorbed amount is bounded by
        // (feeForTwoOutputs - feeForOneOutput) + btcDustSats.
        let changeOutputOverhead = feeForTwoOutputs >= feeForOneOutput ? feeForTwoOutputs.subtracting(feeForOneOutput) : .zero
        let maxAllowedFee = expectedFee.adding(changeOutputOverhead).adding(U256(btcDustSats))
        guard actualFee <= maxAllowedFee else {
            throw txError("BTC 交易手续费安全校验失败（实际矿工费 \(actualFee.decimalString) sat 超出预期上限 \(maxAllowedFee.decimalString) sat），已中止以避免烧毁资产")
        }
        return (sendU256.w[3], outputs, actualFee.w[3])
    }

    // MARK: - Live Fee & Resource Estimation (read-only)

    static func estimateFee(
        rt: WalletRuntime,
        asset: TransferAsset,
        amountMode: TransferAmountMode,
        recipient: String?,
        settings: Settings,
        btcApi: BtcApi,
        ethApi: EthApi,
        tronApi: TronApi,
        nativePriceFiat: Double?,
        nativeGasReserveRaw: U256 = .zero,
        btcExcessReserveSats: U256 = .zero
    ) async -> TransferFeeEstimate? {
        switch asset.baseChain {
        case .btc:
            guard let btcType = rt.resolved.btcType else { return nil }
            let allUtxos = (try? await btcApi.utxos(address: rt.resolved.address)) ?? []
            var rate = max(1, settings.feeRateSatPerVByte)
            if let fees = try? await btcApi.recommendedFees(), max(fees.halfHour, fees.minimum) > 0 {
                rate = max(fees.halfHour, fees.minimum)
            }
            let factor = max(1.0, settings.feeSafetyFactor)
            let dims = btcVsizeConstants(for: btcType, compressed: rt.resolved.btcCompressed)
            let perInputFee = safeFeeSats(vsize: dims.input, rate: rate, factor: factor, addOne: false)
            let usableAll = allUtxos.filter { $0.valueSats > perInputFee }
            let targetOutSize = recipient.flatMap { BTCAddress.parseRecipient($0, testnet: settings.testnet)?.outputSizeVBytes } ?? dims.output
            let selection = selectStandardBTCUTXOs(
                usable: usableAll,
                inputVsize: dims.input,
                targetOutputVsize: targetOutSize,
                changeOutputVsize: dims.output,
                overhead: dims.overhead
            )
            let usable = selection.selected
            let inCount = max(1, usable.count)
            let isBtcExcess: Bool = {
                if case .all = amountMode, !btcExcessReserveSats.isZero { return true }
                return false
            }()
            let hasChange: Bool = {
                if case .all = amountMode { return isBtcExcess }
                return true
            }()
            let vsize = inCount * dims.input + targetOutSize + (hasChange ? dims.output : 0) + dims.overhead + btcVarintExtraBytes(inputCount: inCount)
            let feeSats = safeFeeSats(vsize: vsize, rate: rate, factor: factor, addOne: true)
            let feeBTC = Double(feeSats) / 1e8
            let feeFiat = nativePriceFiat.map { feeBTC * $0 }
            let totalSats = usable.reduce(UInt64(0)) { acc, u in
                let (sum, overflow) = acc.addingReportingOverflow(u.valueSats)
                return overflow ? UInt64.max : sum
            }
            var netText: String?
            var extraNote: String?
            if case .all = amountMode {
                if isBtcExcess {
                    let (needed, ov) = btcExcessReserveSats.addingWithCarry(U256(feeSats))
                    if !ov, U256(totalSats) > needed {
                        let sendU256 = U256(totalSats).subtracting(needed)
                        if sendU256 >= U256(Self.btcDustSats) {
                            netText = String(format: "%.8g BTC", sendU256.toDouble(decimals: 8))
                        } else {
                            extraNote = "警告：扣除保留阈值与矿工费后可转金额低于粉尘下限 (546 sat)，执行时将被拦截"
                        }
                    } else {
                        extraNote = "警告：可用余额不足以保留设定阈值并支付双输出矿工费，执行时将被拦截"
                    }
                } else if totalSats > feeSats {
                    let sendSats = totalSats - feeSats
                    if sendSats >= Self.btcDustSats {
                        netText = String(format: "%.8g BTC", Double(sendSats) / 1e8)
                    } else {
                        extraNote = "警告：扣除矿工费后可转金额低于粉尘下限 (546 sat)"
                    }
                }
            } else if case .exact(let raw) = amountMode {
                netText = String(format: "%.8g BTC", raw.toDouble(decimals: 8))
            }
            let baseNote = selection.truncatedCount > 0
                ? "费率约 \(rate) sat/vB（安全系数 \(String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), factor))×）· 单笔仅选最大 \(usable.count) 个 UTXO（受 100 kvB 标准上限限制，另有 \(selection.truncatedCount) 个待下次合并）"
                : "费率约 \(rate) sat/vB（安全系数 \(String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), factor))×）· 共 \(usable.count) 个可用 UTXO"
            return TransferFeeEstimate(
                feeText: String(format: "≈ %llu sat (%.8g BTC)", feeSats, feeBTC),
                feeFiat: feeFiat,
                fiatCurrency: settings.fiatCurrency,
                netReceiveText: netText,
                detailNote: extraNote ?? baseNote,
                tronResource: nil
            )

        case .eth, .erc20:
            guard let gas = try? await ethApi.gasParams() else { return nil }
            let resolvedChainId = try? await ethApi.chainId()
            let nativeSym = resolvedChainId.map { EVMNetworkPreset.metadata(for: $0).nativeSymbol } ?? "ETH"
            let gasLimit: UInt64
            var estimateWarning: String?
            if !asset.isNative,
               let owner = rt.resolved.ethAddress,
               let contract = ETHAddress.parse(asset.contract),
               let targetStr = recipient?.trimmingCharacters(in: .whitespacesAndNewlines),
               let targetBytes = ETHAddress.parse(targetStr) {
                let sampleAmount: U256 = {
                    if case .exact(let raw) = amountMode, !raw.isZero { return raw }
                    return asset.balanceRaw
                }()
                let data = ERC20.transferData(to: targetBytes, amount: sampleAmount)
                do {
                    let est = try await ethApi.estimateGas(from: owner, to: contract, value: .zero, data: data)
                    let (padded, ov) = est.addingReportingOverflow(est / 5)
                    gasLimit = ov ? est : padded
                    if gasLimit > Self.maxERC20GasLimit {
                        estimateWarning = "警告：预估 Gas (\(gasLimit)) 超出安全上限 (\(Self.maxERC20GasLimit))，实际执行时将被拦截"
                    }
                } catch {
                    gasLimit = 0
                    estimateWarning = "合约模拟失败（可能回滚/无转出权限）：\(error.localizedDescription)"
                }
            } else if asset.isNative,
                      let owner = rt.resolved.ethAddress,
                      let targetStr = recipient?.trimmingCharacters(in: .whitespacesAndNewlines),
                      let targetBytes = ETHAddress.parse(targetStr) {
                let probeVal: U256 = {
                    if case .exact(let raw) = amountMode, !raw.isZero { return raw }
                    return asset.balanceRaw.isZero ? .zero : U256(1)
                }()
                do {
                    let est = try await ethApi.estimateGas(from: owner, to: targetBytes, value: probeVal, data: [])
                    if est <= 21_000 {
                        gasLimit = 21_000
                    } else {
                        let (padded, ov) = est.addingReportingOverflow(est / 5)
                        gasLimit = ov ? est : padded
                    }
                    if gasLimit > Self.maxNativeEVMGasLimit {
                        estimateWarning = "警告：预估 Gas (\(gasLimit)) 超出安全上限 (\(Self.maxNativeEVMGasLimit))，实际执行时将被拦截"
                    }
                } catch {
                    gasLimit = 0
                    estimateWarning = "原生转账 Gas 模拟失败（收款合约可能回滚或余额不足）：\(error.localizedDescription)"
                }
            } else {
                gasLimit = asset.isNative ? 21_000 : 65_000
            }
            let l2CostWei = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            var l1FeeWei: U256 = .zero
            var includesOPStackL1 = false
            if gasLimit > 0, let cid = resolvedChainId, EthApi.isOPStackChain(cid) {
                do {
                    l1FeeWei = try await ethApi.opStackL1FeeWei(unsignedTxByteLength: asset.isNative ? 130 : 200)
                    includesOPStackL1 = true
                } catch {
                    if estimateWarning == nil {
                        estimateWarning = "警告：OP-Stack L1 数据费预估失败（实际执行前将再次校验）：\(error.localizedDescription)"
                    }
                }
            }
            let (sumCostWei, sumOv) = l2CostWei.addingWithCarry(l1FeeWei)
            let maxCostWei = sumOv ? l2CostWei : sumCostWei
            if sumOv && estimateWarning == nil {
                estimateWarning = "警告：总 Gas 费用计算溢出，实际执行将被拦截"
            }
            let maxCostNative = maxCostWei.toDouble(decimals: 18)
            let isResolvedTestnet = resolvedChainId.map {
                let meta = EVMNetworkPreset.metadata(for: $0)
                return meta.isTestnet || (settings.testnet && $0 != 1 && EVMNetworkPreset.byChainId($0) == nil)
            } ?? settings.testnet
            let feeFiat = (gasLimit > 0 && !isResolvedTestnet) ? nativePriceFiat.map { maxCostNative * $0 } : nil
            let gwei = Double(gas.maxFeePerGas) / 1e9
            var netText: String?
            if gasLimit > 0 {
                if asset.isNative, case .all = amountMode {
                    let (deduct, ov) = maxCostWei.addingWithCarry(nativeGasReserveRaw)
                    if !ov && asset.balanceRaw > deduct {
                        netText = String(format: "%.8g %@", asset.balanceRaw.subtracting(deduct).toDouble(decimals: 18), nativeSym)
                    }
                } else if case .exact(let raw) = amountMode {
                    netText = String(format: "%.8g %@", raw.toDouble(decimals: asset.decimals), asset.symbol)
                }
            }
            let feeNote: String = {
                if let estimateWarning { return estimateWarning }
                if includesOPStackL1 {
                    return String(format: "maxFee %.2f gwei · 已含 OP-Stack L1 数据费约 %.6g %@", gwei, l1FeeWei.toDouble(decimals: 18), nativeSym)
                }
                return String(format: "maxFee %.2f gwei（实际按链上 baseFee 结算，通常更低）", gwei)
            }()
            return TransferFeeEstimate(
                feeText: gasLimit == 0
                    ? "无法估算（合约模拟未通过）"
                    : String(format: "上限 ≈ %.6g %@ (%llu gas%@)", maxCostNative, nativeSym, gasLimit, includesOPStackL1 ? " + L1费" : ""),
                feeFiat: feeFiat,
                fiatCurrency: settings.fiatCurrency,
                netReceiveText: netText,
                detailNote: feeNote,
                tronResource: nil
            )

        case .tron, .trc20:
            let resource = try? await tronApi.accountResource(address: rt.resolved.address)
            let canonicalRecipient = recipient.flatMap { TRONAddress.canonical($0) }
            let recipientOverview: TronApi.AccountOverview?
            if let canonicalRecipient {
                recipientOverview = try? await tronApi.accountOverview(address: canonicalRecipient)
            } else {
                recipientOverview = nil
            }
            let feeText: String
            var note: String
            var feeFiat: Double? = nil
            var trc20SimulationFailed = false
            // Align fail-closed fallbacks with `sendTRON`: unknown recipient activation assumes unactivated
            // (1.1 TRX); unknown sender bandwidth assumes exhausted (0.35 TRX).
            let nativeUnactivated = (canonicalRecipient != nil) && (recipientOverview?.isActivated != true)
            let nativeBwShort = (resource?.singleTxBandwidthAvailable ?? 0) < 300
            let nativeEstBurnSun = (nativeUnactivated ? Self.tronActivationFeeSun : 0)
                + (nativeBwShort ? Self.tronBandwidthBufferSun : 0)
            if asset.isNative {
                if nativeUnactivated {
                    let unknownNote = recipientOverview == nil ? "（未获取到目标激活状态，按未激活保守估算）" : ""
                    feeText = String(format: "目标地址未激活，约需 %.2f TRX 激活与带宽费%@", Double(nativeEstBurnSun) / 1e6, unknownNote)
                    feeFiat = nativePriceFiat.map { (Double(nativeEstBurnSun) / 1e6) * $0 }
                } else if nativeBwShort {
                    let unknownNote = resource == nil ? "（未获取到带宽，按保守缓冲估算）" : ""
                    feeText = String(format: "带宽不足，约需 %.2f TRX 带宽费%@", Double(nativeEstBurnSun) / 1e6, unknownNote)
                    feeFiat = nativePriceFiat.map { (Double(nativeEstBurnSun) / 1e6) * $0 }
                } else {
                    feeText = "消耗免费带宽（约 270 字节，≈ 0 TRX）"
                }
                note = resource.map { "单笔可用带宽 \($0.singleTxBandwidthAvailable) · 可用能量 \($0.energyAvailable)" }
                    ?? "TRX 原生转账通常优先消耗每日免费带宽（当前未能拉取链上带宽，执行前将保守预留缓冲）"
            } else {
                let feeLimitTRX = Double(max(0, settings.tronFeeLimitSun)) / 1e6
                var simulatedEnergy: Int64?
                var simulationError: String?
                if let ownerRaw = rt.resolved.tronRaw,
                   let contract21 = TRONAddress.parse(asset.contract),
                   let rec = canonicalRecipient,
                   let toRaw = TRONAddress.parse(rec) {
                    let sampleAmount: U256 = {
                        if case .exact(let raw) = amountMode, !raw.isZero { return raw }
                        return asset.balanceRaw
                    }()
                    if !sampleAmount.isZero {
                        do {
                            simulatedEnergy = try await tronApi.estimateTRC20Energy(
                                contract21: contract21,
                                ownerRaw21: ownerRaw,
                                toRaw21: toRaw,
                                amount: sampleAmount
                            )
                        } catch {
                            simulationError = error.localizedDescription
                        }
                    }
                }
                if let simulationError {
                    trc20SimulationFailed = true
                    feeText = "TRC20 合约模拟未通过（实际执行将被拦截）"
                    note = simulationError
                } else if let r = resource {
                    let energyNeed = simulatedEnergy ?? (recipientOverview?.isActivated == false ? 131_000 : 65_000)
                    let shortfall = max(Int64(0), energyNeed - r.energyAvailable)
                    let energyPrice = await tronApi.chainEnergyFeeSun()
                    let reqFeeLimitSun = safeTronEnergyCostSun(energy: energyNeed, priceSun: energyPrice, marginPercent: 10) ?? UInt64.max
                    let burnSun = safeTronEnergyCostSun(energy: shortfall, priceSun: energyPrice, marginPercent: 0) ?? UInt64.max
                    let reqCapTRX = Double(reqFeeLimitSun) / 1e6
                    let burnTRX = Double(burnSun) / 1e6
                    if UInt64(max(0, settings.tronFeeLimitSun)) < reqFeeLimitSun {
                        feeText = String(format: "需 fee_limit ≥ %.2f TRX（当前 %.4g TRX 将被拦截）", reqCapTRX, feeLimitTRX)
                    } else if shortfall == 0 {
                        feeText = "预计可由质押能量抵扣（需约 \(energyNeed) 能量，≈ 0 TRX）"
                    } else {
                        feeFiat = nativePriceFiat.map { burnTRX * $0 }
                        feeText = String(format: "需约 %lld 能量，预计燃烧 ≈ %.2f TRX（上限 %.4g TRX）", energyNeed, burnTRX, feeLimitTRX)
                    }
                    note = "当前可用能量 \(r.energyAvailable) / \(r.energyLimit) · 单笔可用带宽 \(r.singleTxBandwidthAvailable)"
                } else {
                    feeText = settings.tronFeeLimitSun == 0
                        ? "fee_limit 为 0，TRC20 合约调用将被链上拒绝"
                        : String(format: "手续费上限 %.4g TRX（优先消耗能量）", feeLimitTRX)
                    note = "常规 USDT-TRC20 转账通常消耗 65,000–131,000 能量（新地址或零余额地址翻倍）"
                }
            }
            let netText: String? = {
                if !asset.isNative && trc20SimulationFailed { return nil }
                if case .all = amountMode {
                    if asset.isNative {
                        var reserve = nativeGasReserveRaw
                        if nativeEstBurnSun > 0 {
                            let (combined, ov) = reserve.addingWithCarry(U256(nativeEstBurnSun))
                            reserve = ov ? asset.balanceRaw : combined
                        }
                        if !reserve.isZero {
                            guard asset.balanceRaw > reserve else {
                                note = String(format: "警告：TRX 余额不足以覆盖保底留存与链上激活/带宽费（约需 %.2f TRX），实际执行将被拦截", reserve.toDouble(decimals: 6))
                                return nil
                            }
                            return String(format: "%.8g %@", asset.balanceRaw.subtracting(reserve).toDouble(decimals: asset.decimals), asset.symbol)
                        }
                    }
                    return asset.balanceText
                }
                if case .exact(let raw) = amountMode {
                    if asset.isNative && nativeEstBurnSun > 0 {
                        let (needed, ov) = raw.addingWithCarry(U256(nativeEstBurnSun))
                        if ov || needed > asset.balanceRaw {
                            note = String(format: "警告：TRX 余额不足以支付转账金额及链上激活/带宽费（共需约 %.6g TRX），实际执行将被拦截", (ov ? asset.balanceRaw : needed).toDouble(decimals: 6))
                            return nil
                        }
                    }
                    return String(format: "%.8g %@", raw.toDouble(decimals: asset.decimals), asset.symbol)
                }
                return nil
            }()
            return TransferFeeEstimate(
                feeText: feeText,
                feeFiat: feeFiat,
                fiatCurrency: settings.fiatCurrency,
                netReceiveText: netText,
                detailNote: note,
                tronResource: resource
            )
        }
    }

    // MARK: - Unified Transaction Execution (BTC / ETH / TRON)

    struct BTCPlan {
        let mode: TransferAmountMode
        let reserveThresholdSats: U256 // used only for sweep `.excess`
        let isExcessSweep: Bool
    }

    static func sendBTC(
        rt: WalletRuntime,
        target: String,
        symbol: String,
        plan: BTCPlan,
        settings: Settings,
        btcApi: BtcApi,
        dryRun: Bool,
        logTag: String,
        eventLog: EventLog,
        maxFeeRateSatPerVByte: Int? = nil,
        minThresholdRaw: U256? = nil,
        minThresholdStrict: Bool = false,
        beforeBroadcast: (@MainActor () throws -> Void)? = nil
    ) async throws -> TransferOutcome {
        guard let btcType = rt.resolved.btcType,
              let priv = rt.resolved.privateKey,
              let pub = rt.resolved.publicKey else {
            throw txError("钱包密钥不完整")
        }
        let testnet = settings.testnet
        guard let parsedTarget = BTCAddress.parseRecipient(target, testnet: testnet),
              let parsedSource = BTCAddress.parse(rt.resolved.address, testnet: testnet) else {
            throw txError("目标地址无效或与当前网络（\(testnet ? "测试网" : "主网")）不匹配")
        }

        let allUtxos = try await btcApi.utxos(address: rt.resolved.address)
        if let minThresholdRaw, !minThresholdRaw.isZero {
            var liveTotal: U256 = .zero
            for u in allUtxos { liveTotal = liveTotal.adding(U256(u.valueSats)) }
            let below = minThresholdStrict ? (liveTotal <= minThresholdRaw) : (liveTotal < minThresholdRaw)
            if below {
                throw TxBelowThresholdError(message: "\(symbol) 实时余额已回落至触发阈值以下，取消\(logTag)")
            }
        }
        guard !allUtxos.isEmpty else { throw txError("没有可用的 UTXO") }

        var rate = max(1, settings.feeRateSatPerVByte)
        if let fees = try? await btcApi.recommendedFees(), max(fees.halfHour, fees.minimum) > 0 {
            rate = max(fees.halfHour, fees.minimum)
        }
        let effectiveFeeRateCap = maxFeeRateSatPerVByte ?? max(Self.maxManualBTCFeeRateSatPerVByte, settings.feeRateSatPerVByte)
        if rate > effectiveFeeRateCap {
            throw txError("当前网络 BTC 推荐费率 \(rate) sat/vB 超出安全上限 \(effectiveFeeRateCap) sat/vB，已中止\(logTag)以避免高额矿工费")
        }
        let factor = max(1.0, settings.feeSafetyFactor)
        let dims = btcVsizeConstants(for: btcType, compressed: rt.resolved.btcCompressed)
        let perInputFee = safeFeeSats(vsize: dims.input, rate: rate, factor: factor, addOne: false)
        let usableUtxos = allUtxos.filter { $0.valueSats > perInputFee }
        guard !usableUtxos.isEmpty else {
            throw txError("所有 UTXO 面额均低于其自身输入手续费（约 \(perInputFee) sat）")
        }
        if usableUtxos.count < allUtxos.count {
            eventLog.log("info", "[\(rt.displayName)] 已跳过 \(allUtxos.count - usableUtxos.count) 个粉尘 UTXO")
        }
        let selection = selectStandardBTCUTXOs(
            usable: usableUtxos,
            inputVsize: dims.input,
            targetOutputVsize: parsedTarget.outputSizeVBytes,
            changeOutputVsize: dims.output,
            overhead: dims.overhead
        )
        let utxos = selection.selected
        if selection.truncatedCount > 0 {
            eventLog.log("info", "[\(rt.displayName)] UTXO 数量过多，本次优先合并最大 \(utxos.count) 个（控制体积 ≤ \(Self.maxStandardBTCVsize) vB，剩余 \(selection.truncatedCount) 个留待下次）")
        }

        let planned = try planBTCOutputs(
            utxos: utxos,
            source: parsedSource,
            sourceCompressed: rt.resolved.btcCompressed,
            target: parsedTarget,
            plan: plan,
            rateSatPerVByte: rate,
            feeSafetyFactor: factor,
            logTag: logTag
        )

        var tx = Transaction()
        tx.version = 1
        tx.inputs = utxos.map {
            TxIn(prevTxidRaw: $0.txidRaw, prevVout: $0.vout, scriptSig: [], sequence: 0xfffffffd, witness: [])
        }
        tx.outputs = planned.outputs
        tx.lockTime = 0

        guard let signed = BitcoinTx.signInputs(tx: tx, privateKey: priv, publicKey: pub,
                                                 utxos: utxos, addressType: btcType,
                                                 compressed: rt.resolved.btcCompressed) else {
            throw txError("BTC 交易签名失败")
        }
        let sentText = String(format: "%.8g %@", Double(planned.sendSats) / 1e8, symbol)
        if dryRun {
            eventLog.log("sweep", "[dry-run] BTC \(logTag) [\(rt.displayName)]: \(planned.sendSats) sat (矿工费 \(planned.expectedFeeSats) sat, 输出数 \(planned.outputs.count)) → \(parsedTarget.canonicalAddress)")
            return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: parsedTarget.canonicalAddress)
        }
        let txid = try await btcApi.broadcast(rawHex: Hex.encode(signed.serialize()), beforeSend: beforeBroadcast)
        return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: parsedTarget.canonicalAddress)
    }

    static func sendETH(
        rt: WalletRuntime,
        isToken: Bool,
        contractAddress: String,
        symbol: String,
        decimals: Int,
        target: String,
        amountMode: TransferAmountMode,
        excessReserveRaw: U256?,
        ethApi: EthApi,
        dryRun: Bool,
        logTag: String,
        eventLog: EventLog,
        nonceOverride: UInt64? = nil,
        reservedEthWei: U256 = .zero,
        initialEthBalanceWei: U256? = nil,
        minThresholdRaw: U256? = nil,
        minThresholdStrict: Bool = false,
        beforeBroadcast: (@MainActor () throws -> Void)? = nil
    ) async throws -> TransferOutcome {
        guard let addr = rt.resolved.ethAddress, let priv = rt.resolved.privateKey else {
            throw txError("钱包密钥不完整")
        }
        guard let targetAddr = ETHAddress.parse(target) else {
            throw txError("目标 ETH 地址无效")
        }
        let canonicalTarget = ETHAddress.toChecksumHex(targetAddr)

        let gas = try await ethApi.gasParams()
        let nonce: UInt64
        if let n = nonceOverride {
            nonce = n
        } else {
            // Query confirmed ("latest") first, then mempool ("pending"). If they differ, an earlier
            // unconfirmed tx exists on this address while balance/estimateGas read "latest" state:
            // fail closed so .excess / reserved sends can never double-spend or revert-burn gas.
            let confirmedNonce = try await ethApi.latestNonce(address: addr)
            let pendingNonce = try await ethApi.nonce(address: addr)
            guard pendingNonce == confirmedNonce else {
                throw txError("该以太坊地址存在未确认的在途交易（pending nonce \(pendingNonce) ≠ latest nonce \(confirmedNonce)），请等待上链确认后再发起转出，避免双花或回滚烧费")
            }
            nonce = pendingNonce
        }
        let chainId = UInt64(truncatingIfNeeded: try await ethApi.chainId())
        let ethBalance = try await ethApi.balance(address: addr)
        // Avoid double-deducting gas on fast chains (Arbitrum/Base/OP/Polygon) where an earlier
        // batch tx already confirmed and reduced `ethBalance` on-chain.
        let availableEthBalance: U256
        if let initialEth = initialEthBalanceWei {
            let reservedCap = initialEth > reservedEthWei ? initialEth.subtracting(reservedEthWei) : .zero
            availableEthBalance = ethBalance < reservedCap ? ethBalance : reservedCap
        } else {
            availableEthBalance = ethBalance > reservedEthWei ? ethBalance.subtracting(reservedEthWei) : .zero
        }

        let liveRaw: U256
        var tokenContract: [UInt8]?
        if isToken {
            guard let contract = ETHAddress.parse(contractAddress) else {
                throw txError("ERC20 合约地址无效")
            }
            tokenContract = contract
            liveRaw = try await ethApi.erc20Balance(contract: contract, owner: addr)
        } else {
            liveRaw = ethBalance
        }

        if let minThresholdRaw, !minThresholdRaw.isZero {
            // For primary native ETH after Step-1 extra-token gas already confirmed on-chain,
            // credit back ONLY up to our own prior-batch reserved gas (clamped to initialEthBalanceWei)
            // so Step-1 gas doesn't strand Step 2, while genuine external outflows still fail closed.
            let thresholdCheckRaw: U256
            if !isToken, let initialEth = initialEthBalanceWei, !reservedEthWei.isZero {
                let (withOwnGas, ov) = liveRaw.addingWithCarry(reservedEthWei)
                let reconstructed = ov ? initialEth : (withOwnGas < initialEth ? withOwnGas : initialEth)
                thresholdCheckRaw = reconstructed > liveRaw ? reconstructed : liveRaw
            } else {
                thresholdCheckRaw = liveRaw
            }
            let below = minThresholdStrict ? (thresholdCheckRaw <= minThresholdRaw) : (thresholdCheckRaw < minThresholdRaw)
            if below {
                throw TxBelowThresholdError(message: "\(symbol) 实时余额已回落至触发阈值以下，取消\(logTag)")
            }
        }

        var to = targetAddr
        var data: [UInt8] = []
        var value: U256 = .zero
        let sendAmount: U256

        if isToken, let contract = tokenContract {
            guard !liveRaw.isZero else { throw TxEmptyBalanceError(message: "\(symbol) 余额为 0") }
            if let reserve = excessReserveRaw, !reserve.isZero {
                guard liveRaw > reserve else { throw txError("余额低于保留阈值") }
                let (d, borrow) = liveRaw.subtractingWithBorrow(reserve)
                guard !borrow, !d.isZero else { throw txError("可转数量为零") }
                sendAmount = d
            } else {
                switch amountMode {
                case .all:
                    sendAmount = liveRaw
                case .exact(let req):
                    guard req <= liveRaw else { throw txError("\(symbol) 余额不足") }
                    sendAmount = req
                }
            }
            guard !sendAmount.isZero else { throw txError("转账金额必须大于 0") }
            let callData = ERC20.transferData(to: targetAddr, amount: sendAmount)
            // Fail closed on eth_estimateGas so reverting/honeypot contracts never burn ETH gas.
            let estimate: UInt64
            do {
                estimate = try await ethApi.estimateGas(from: addr, to: contract, value: .zero, data: callData)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw txError("ERC20 合约 Gas 模拟失败（合约可能回滚或限制转出），已中止：\(error.localizedDescription)")
            }
            let (padded, overflow) = estimate.addingReportingOverflow(estimate / 5)
            let gasLimit = overflow ? estimate : padded
            guard gasLimit <= Self.maxERC20GasLimit else {
                throw txError("ERC20 预估 Gas (\(gasLimit)) 超出安全上限 (\(Self.maxERC20GasLimit))，疑似异常合约，已中止转出")
            }
            let l2GasCost = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            let l1FeeWei: U256
            if chainId <= UInt64(Int.max) && EthApi.isOPStackChain(Int(chainId)) {
                l1FeeWei = try await ethApi.opStackL1FeeWei(unsignedTxByteLength: 200)
            } else {
                l1FeeWei = .zero
            }
            let (gasCost, gasOv) = l2GasCost.addingWithCarry(l1FeeWei)
            guard !gasOv else {
                throw txError("ERC20 Gas 费用计算溢出，已中止转出")
            }
            guard availableEthBalance >= gasCost else {
                throw txError("可用 ETH 余额不足支付 gas（约需 \(String(format: "%.6g", gasCost.toDouble(decimals: 18))) ETH）")
            }
            to = contract
            data = callData
            value = .zero

            let tx = EthereumTx(chainId: chainId, nonce: nonce,
                                maxPriorityFeePerGas: gas.maxPriorityFeePerGas,
                                maxFeePerGas: gas.maxFeePerGas,
                                gasLimit: gasLimit, to: to, value: value, data: data)
            guard let rawTx = tx.signedRaw(privateKey: priv) else {
                throw txError("ERC20 交易签名失败")
            }
            let sentText = String(format: "%.8g %@", sendAmount.toDouble(decimals: decimals), symbol)
            if dryRun {
                eventLog.log("sweep", "[dry-run] ERC20 \(logTag) [\(rt.displayName)]: \(sentText) → \(canonicalTarget)")
                return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: canonicalTarget,
                                       liveBalanceRaw: liveRaw, ethUsedNonce: nonce, ethMaxGasCostWei: gasCost,
                                       liveEthBalanceWei: ethBalance)
            }
            let txid = try await ethApi.sendRaw(rawHex: "0x" + Hex.encode(rawTx), beforeSend: beforeBroadcast)
            return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: canonicalTarget,
                                   liveBalanceRaw: liveRaw, ethUsedNonce: nonce, ethMaxGasCostWei: gasCost,
                                   liveEthBalanceWei: ethBalance)
        } else {
            guard !availableEthBalance.isZero else {
                throw txError("可用 ETH 余额为 0")
            }
            // Dynamically estimate native gas so Arbitrum One (L2+L1 poster gas > 21k) and smart-contract
            // recipients (Safe / AA / deposit proxies) succeed, while reverting receivers fail closed.
            let probeValue: U256 = {
                if case .exact(let req) = amountMode, !req.isZero { return req }
                return U256(1)
            }()
            let rawGasEstimate: UInt64
            do {
                rawGasEstimate = try await ethApi.estimateGas(from: addr, to: targetAddr, value: probeValue, data: [])
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw txError("原生币转账 Gas 模拟失败（收款地址为合约且可能回滚，或余额不足）：\(error.localizedDescription)")
            }
            let gasLimit: UInt64
            if rawGasEstimate <= 21_000 {
                gasLimit = 21_000
            } else {
                let (padded, ov) = rawGasEstimate.addingReportingOverflow(rawGasEstimate / 5)
                gasLimit = ov ? rawGasEstimate : padded
            }
            guard gasLimit <= Self.maxNativeEVMGasLimit else {
                throw txError("原生币转账预估 Gas (\(gasLimit)) 超出安全上限 (\(Self.maxNativeEVMGasLimit))，已中止转出")
            }
            let l2GasCost = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            let l1FeeWei: U256
            if chainId <= UInt64(Int.max) && EthApi.isOPStackChain(Int(chainId)) {
                l1FeeWei = try await ethApi.opStackL1FeeWei(unsignedTxByteLength: 130)
            } else {
                l1FeeWei = .zero
            }
            let (gasCost, gasOv) = l2GasCost.addingWithCarry(l1FeeWei)
            guard !gasOv else {
                throw txError("原生币 Gas 费用计算溢出，已中止转出")
            }
            if let reserve = excessReserveRaw, !reserve.isZero {
                let (thresholdPlusGas, overflow) = reserve.addingWithCarry(gasCost)
                guard !overflow, availableEthBalance > thresholdPlusGas else {
                    throw txError("可用 ETH 余额不足以保留设定额度并支付 gas")
                }
                let (d1, borrow1) = availableEthBalance.subtractingWithBorrow(reserve)
                guard !borrow1 else { throw txError("金额计算错误") }
                sendAmount = d1.subtracting(gasCost)
            } else {
                switch amountMode {
                case .all:
                    guard availableEthBalance > gasCost else {
                        throw txError("可用 ETH 余额不足以支付 gas（约需 \(String(format: "%.6g", gasCost.toDouble(decimals: 18))) ETH）")
                    }
                    sendAmount = availableEthBalance.subtracting(gasCost)
                case .exact(let req):
                    let (needed, overflow) = req.addingWithCarry(gasCost)
                    guard !overflow, availableEthBalance >= needed else {
                        throw txError("可用 ETH 余额不足以支付转账金额 + gas（约需 \(String(format: "%.6g", gasCost.toDouble(decimals: 18))) ETH）")
                    }
                    sendAmount = req
                }
            }
            guard !sendAmount.isZero else { throw txError("扣除 gas 后余额过小") }
            value = sendAmount

            let tx = EthereumTx(chainId: chainId, nonce: nonce,
                                maxPriorityFeePerGas: gas.maxPriorityFeePerGas,
                                maxFeePerGas: gas.maxFeePerGas,
                                gasLimit: gasLimit, to: to, value: value, data: data)
            guard let rawTx = tx.signedRaw(privateKey: priv) else {
                throw txError("ETH 交易签名失败")
            }
            let sentText = String(format: "%.8g %@", sendAmount.toDouble(decimals: 18), symbol)
            if dryRun {
                eventLog.log("sweep", "[dry-run] ETH \(logTag) [\(rt.displayName)]: \(sentText) → \(canonicalTarget)")
                return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: canonicalTarget,
                                       liveBalanceRaw: liveRaw, ethUsedNonce: nonce, ethMaxGasCostWei: gasCost,
                                       liveEthBalanceWei: ethBalance)
            }
            let txid = try await ethApi.sendRaw(rawHex: "0x" + Hex.encode(rawTx), beforeSend: beforeBroadcast)
            return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: canonicalTarget,
                                   liveBalanceRaw: liveRaw, ethUsedNonce: nonce, ethMaxGasCostWei: gasCost,
                                   liveEthBalanceWei: ethBalance)
        }
    }

    static func sendTRON(
        rt: WalletRuntime,
        isToken: Bool,
        contractAddress: String,
        symbol: String,
        decimals: Int,
        target: String,
        amountMode: TransferAmountMode,
        excessReserveRaw: U256?,
        settings: Settings,
        tronApi: TronApi,
        dryRun: Bool,
        logTag: String,
        eventLog: EventLog,
        reservedTrxSun: UInt64 = 0,
        initialTrxBalanceSun: UInt64? = nil,
        reservedTronEnergy: Int64 = 0,
        reservedTronBandwidth: Int64 = 0,
        initialTronEnergyAvailable: Int64? = nil,
        initialTronBandwidthAvailable: Int64? = nil,
        minThresholdRaw: U256? = nil,
        minThresholdStrict: Bool = false,
        beforeBroadcast: (@MainActor () throws -> Void)? = nil
    ) async throws -> TransferOutcome {
        guard let priv = rt.resolved.privateKey, let ownerRaw = rt.resolved.tronRaw else {
            throw txError("钱包密钥不完整")
        }
        guard let parsedTarget = TRONAddress.parse(target),
              let canonicalTarget = TRONAddress.toBase58Check(parsedTarget) else {
            throw txError("目标 TRON 地址无效")
        }

        let liveRaw: U256
        var contract21: [UInt8]?
        if isToken {
            guard let c = TRONAddress.parse(contractAddress) else {
                throw txError("TRC20 合约地址无效")
            }
            contract21 = c
            liveRaw = try await tronApi.trc20Balance(contract21: c, ownerTvm20: Array(ownerRaw[1...]))
        } else {
            liveRaw = U256(try await tronApi.trxBalance(address: rt.resolved.address))
        }

        if let minThresholdRaw, !minThresholdRaw.isZero {
            // For primary native TRX after Step-1 TRC20 energy/bandwidth burn already settled on-chain,
            // credit back ONLY up to our own prior-batch reserved TRX burn (clamped to initialTrxBalanceSun)
            // so Step-1 burn doesn't strand Step 2, while genuine external outflows still fail closed.
            let thresholdCheckRaw: U256
            if !isToken, let initialSun = initialTrxBalanceSun, reservedTrxSun > 0 {
                let initialU256 = U256(initialSun)
                let (withOwnBurn, ov) = liveRaw.addingWithCarry(U256(reservedTrxSun))
                let reconstructed = ov ? initialU256 : (withOwnBurn < initialU256 ? withOwnBurn : initialU256)
                thresholdCheckRaw = reconstructed > liveRaw ? reconstructed : liveRaw
            } else {
                thresholdCheckRaw = liveRaw
            }
            let below = minThresholdStrict ? (thresholdCheckRaw <= minThresholdRaw) : (thresholdCheckRaw < minThresholdRaw)
            if below {
                throw TxBelowThresholdError(message: "\(symbol) 实时余额已回落至触发阈值以下，取消\(logTag)")
            }
        }
        guard !liveRaw.isZero else {
            throw isToken ? TxEmptyBalanceError(message: "\(symbol) 余额为 0") : txError("\(symbol) 余额为 0")
        }

        let sendAmount: U256
        var estimatedTrxCostSun: UInt64 = 0
        var estimatedEnergyUsed: Int64 = 0
        let estimatedBandwidthUsed: Int64 = isToken ? 350 : 270
        let observedTrxBalanceSun: UInt64
        var observedEnergyAvailable: Int64? = nil
        var observedBandwidthAvailable: Int64? = nil

        func computeAvailableTrxSun(liveSun: UInt64) -> UInt64 {
            if let initialSun = initialTrxBalanceSun {
                let cap = initialSun > reservedTrxSun ? (initialSun - reservedTrxSun) : 0
                return min(liveSun, cap)
            }
            return liveSun > reservedTrxSun ? (liveSun - reservedTrxSun) : 0
        }

        func computeEffectiveResource(live: Int64, initial: Int64?, reserved: Int64) -> Int64 {
            let safeReserved = max(Int64(0), reserved)
            if let initial {
                let cap = max(Int64(0), initial - safeReserved)
                return min(max(Int64(0), live), cap)
            }
            return max(Int64(0), live - safeReserved)
        }

        if isToken, let c = contract21 {
            if let reserve = excessReserveRaw, !reserve.isZero {
                guard liveRaw > reserve else { throw txError("\(symbol) 余额不足以保留设定额度") }
                let (d, borrow) = liveRaw.subtractingWithBorrow(reserve)
                guard !borrow, !d.isZero else { throw txError("可转数量为零") }
                sendAmount = d
            } else {
                switch amountMode {
                case .all:
                    sendAmount = liveRaw
                case .exact(let req):
                    guard req <= liveRaw else { throw txError("\(symbol) 余额不足") }
                    sendAmount = req
                }
            }
            guard !sendAmount.isZero else { throw txError("转账金额必须大于 0") }

            // Fail-closed TRC-20 simulation & energy/fee_limit/TRX affordability check.
            // Per java-tron VMActuator, fee_limit caps TOTAL caller energy (staked + burned),
            // whereas liquid TRX only covers un-staked shortfall + bandwidth buffer.
            let energyNeeded = try await tronApi.estimateTRC20Energy(
                contract21: c,
                ownerRaw21: ownerRaw,
                toRaw21: parsedTarget,
                amount: sendAmount
            )
            estimatedEnergyUsed = energyNeeded
            let resource = try await tronApi.accountResource(address: rt.resolved.address)
            observedEnergyAvailable = resource.energyAvailable
            observedBandwidthAvailable = resource.singleTxBandwidthAvailable
            let effectiveEnergyAvail = computeEffectiveResource(
                live: resource.energyAvailable,
                initial: initialTronEnergyAvailable,
                reserved: reservedTronEnergy
            )
            let effectiveBwAvail = computeEffectiveResource(
                live: resource.singleTxBandwidthAvailable,
                initial: initialTronBandwidthAvailable,
                reserved: reservedTronBandwidth
            )
            let energyPriceSun = await tronApi.chainEnergyFeeSun()
            let feeLimit = UInt64(max(0, settings.tronFeeLimitSun))
            let ownerTrxSun = try await tronApi.trxBalance(address: rt.resolved.address)
            observedTrxBalanceSun = ownerTrxSun
            let availTrx = computeAvailableTrxSun(liveSun: ownerTrxSun)
            let (_, liquidBurnSun) = try evaluateTronTRC20Affordability(
                energyNeeded: energyNeeded,
                energyAvailable: effectiveEnergyAvail,
                bandwidthAvailable: effectiveBwAvail,
                energyPriceSun: energyPriceSun,
                feeLimitSun: feeLimit,
                availableTrxSun: availTrx
            )
            estimatedTrxCostSun = liquidBurnSun
        } else {
            guard liveRaw.w[0] == 0, liveRaw.w[1] == 0, liveRaw.w[2] == 0 else {
                throw txError("TRX 余额数值过大")
            }
            observedTrxBalanceSun = liveRaw.w[3]
            // Native TRX: subtract pending prior-batch TRX burns (without double-deducting settled txs)
            // and check recipient activation + sender bandwidth buffer for BOTH `.all` and `.exact`.
            let availableSun = U256(computeAvailableTrxSun(liveSun: observedTrxBalanceSun))
            guard !availableSun.isZero else {
                throw txError("扣除同批前置代币燃烧费后无可用 TRX 余额")
            }
            let recipientActive = (try? await tronApi.accountOverview(address: canonicalTarget).isActivated) ?? false
            let senderRes = try? await tronApi.accountResource(address: rt.resolved.address)
            if let senderRes {
                observedEnergyAvailable = senderRes.energyAvailable
                observedBandwidthAvailable = senderRes.singleTxBandwidthAvailable
            }
            let effectiveBwAvail = computeEffectiveResource(
                live: senderRes?.singleTxBandwidthAvailable ?? 0,
                initial: initialTronBandwidthAvailable,
                reserved: reservedTronBandwidth
            )
            let networkBufferSun = (recipientActive ? 0 : Self.tronActivationFeeSun)
                + (effectiveBwAvail < 300 ? Self.tronBandwidthBufferSun : 0)
            if networkBufferSun > 0 {
                estimatedTrxCostSun = networkBufferSun
            }

            if let reserve = excessReserveRaw, !reserve.isZero {
                let (effectiveReserve, ov) = reserve.addingWithCarry(U256(networkBufferSun))
                guard !ov, availableSun > effectiveReserve else {
                    throw txError("TRX 余额不足以覆盖保留额度及链上激活/带宽费（约需 \(String(format: "%.4g", (ov ? availableSun : effectiveReserve).toDouble(decimals: 6))) TRX）")
                }
                let (d, borrow) = availableSun.subtractingWithBorrow(effectiveReserve)
                guard !borrow, !d.isZero else { throw txError("可转数量为零") }
                sendAmount = d
            } else {
                switch amountMode {
                case .all:
                    let bufU256 = U256(networkBufferSun)
                    guard availableSun > bufU256 else {
                        throw txError("TRX 余额不足以覆盖链上激活/带宽费（约需 \(String(format: "%.4g", bufU256.toDouble(decimals: 6))) TRX）")
                    }
                    sendAmount = availableSun.subtracting(bufU256)
                case .exact(let req):
                    let (needed, ov) = req.addingWithCarry(U256(networkBufferSun))
                    guard !ov, needed <= availableSun else {
                        throw txError("TRX 余额不足以支付转账金额及链上激活/带宽费（约需 \(String(format: "%.4g", needed.toDouble(decimals: 6))) TRX）")
                    }
                    sendAmount = req
                }
            }
            guard !sendAmount.isZero else { throw txError("转账金额必须大于 0") }
        }

        let ref = try await tronApi.latestBlockRef()
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        let expirationMs = nowMs + 60_000
        let feeLimit: UInt64 = isToken ? UInt64(max(0, settings.tronFeeLimitSun)) : 0

        let contract: TronTx.Contract
        if isToken, let c = contract21 {
            let data = TronTx.trc20TransferData(toTvm20: Array(parsedTarget[1...]), amount: sendAmount)
            contract = .trc20Transfer(owner: ownerRaw, contract: c, data: data)
        } else {
            guard sendAmount.w[0] == 0, sendAmount.w[1] == 0, sendAmount.w[2] == 0 else {
                throw txError("TRX 余额数值过大")
            }
            contract = .trxTransfer(owner: ownerRaw, to: parsedTarget, amountSun: sendAmount.w[3])
        }

        let rawData = TronTx.rawData(contract: contract, ref: ref, expirationMs: expirationMs,
                                     timestampMs: nowMs, feeLimitSun: feeLimit)
        let txid = TronTx.txid(rawData: rawData)
        guard let signature = TronTx.sign(txidDigest: txid, priv: priv) else {
            throw txError("TRON 交易签名失败")
        }

        let sentText = String(format: "%.8g %@", sendAmount.toDouble(decimals: decimals), symbol)
        if dryRun {
            let txidHex = Hex.encode(txid)
            eventLog.log("sweep", "[dry-run] TRON \(logTag) [\(rt.displayName)]: \(sentText) → \(canonicalTarget) (txid \(String(txidHex.prefix(12)))…)")
            return TransferOutcome(txid: txidHex, dryRun: true, sentAmountText: sentText, recipient: canonicalTarget,
                                   liveBalanceRaw: liveRaw, tronEstimatedBurnSun: estimatedTrxCostSun,
                                   liveTrxBalanceSun: observedTrxBalanceSun,
                                   tronEstimatedEnergyUsed: estimatedEnergyUsed,
                                   tronEstimatedBandwidthUsed: estimatedBandwidthUsed,
                                   liveTronEnergyAvailable: observedEnergyAvailable,
                                   liveTronBandwidthAvailable: observedBandwidthAvailable)
        }
        let body = TronTx.broadcastJSON(contract: contract, ref: ref, expirationMs: expirationMs,
                                        timestampMs: nowMs, feeLimitSun: feeLimit,
                                        txidHex: Hex.encode(txid), rawDataHex: Hex.encode(rawData),
                                        signatureHex: Hex.encode(signature))
        let broadcastTxid = try await tronApi.broadcast(body: body, beforeSend: beforeBroadcast)
        return TransferOutcome(txid: broadcastTxid, dryRun: false, sentAmountText: sentText, recipient: canonicalTarget,
                               liveBalanceRaw: liveRaw, tronEstimatedBurnSun: estimatedTrxCostSun,
                               liveTrxBalanceSun: observedTrxBalanceSun,
                               tronEstimatedEnergyUsed: estimatedEnergyUsed,
                               tronEstimatedBandwidthUsed: estimatedBandwidthUsed,
                               liveTronEnergyAvailable: observedEnergyAvailable,
                               liveTronBandwidthAvailable: observedBandwidthAvailable)
    }
}
