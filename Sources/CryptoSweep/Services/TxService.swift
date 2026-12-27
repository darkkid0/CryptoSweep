import Foundation

/// Live fee and network resource estimate displayed before confirming a manual transfer.
struct TransferFeeEstimate: Equatable {
    let feeText: String
    let feeFiat: Double?
    let netReceiveText: String?
    let detailNote: String?
    let tronResource: TronApi.AccountResource?
}

/// Shared, zero-duplication transaction construction, fee estimation, signing, and broadcast
/// service used by both automatic/manual sweeps and explicit wallet-detail transfers.
enum TxService {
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
        case .p2shP2wpkh: return (91, 31, 11)
        case .p2pkh:      return (compressed ? 148 : 180, 34, 10)
        }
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
        nativeGasReserveRaw: U256 = .zero
    ) async -> TransferFeeEstimate? {
        let fiatSymbol = settings.fiatCurrency.symbol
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
            let usable = allUtxos.filter { $0.valueSats > perInputFee }
            let inCount = max(1, usable.count)
            let outCount: Int = {
                if case .all = amountMode { return 1 }
                return 2
            }()
            let vsize = inCount * dims.input + outCount * dims.output + dims.overhead
            let feeSats = safeFeeSats(vsize: vsize, rate: rate, factor: factor, addOne: true)
            let feeBTC = Double(feeSats) / 1e8
            let feeFiat = nativePriceFiat.map { feeBTC * $0 }
            let totalSats = usable.reduce(UInt64(0)) { acc, u in
                let (sum, overflow) = acc.addingReportingOverflow(u.valueSats)
                return overflow ? UInt64.max : sum
            }
            var netText: String?
            if case .all = amountMode, totalSats > feeSats {
                netText = String(format: "%.8g BTC", Double(totalSats - feeSats) / 1e8)
            } else if case .exact(let raw) = amountMode {
                netText = String(format: "%.8g BTC", raw.toDouble(decimals: 8))
            }
            return TransferFeeEstimate(
                feeText: String(format: "≈ %llu sat (%.8g BTC)", feeSats, feeBTC),
                feeFiat: feeFiat,
                netReceiveText: netText,
                detailNote: "费率约 \(rate) sat/vB（安全系数 \(String(format: "%.2g", factor))×）· 共 \(usable.count) 个可用 UTXO",
                tronResource: nil
            )

        case .eth, .erc20:
            guard let gas = try? await ethApi.gasParams() else { return nil }
            let gasLimit: UInt64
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
                if let est = try? await ethApi.estimateGas(from: owner, to: contract, value: .zero, data: data), est > 0 {
                    let (padded, ov) = est.addingReportingOverflow(est / 5)
                    gasLimit = ov ? est : padded
                } else {
                    gasLimit = 100_000
                }
            } else {
                gasLimit = asset.isNative ? 21_000 : 65_000
            }
            let maxCostWei = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            let maxCostETH = maxCostWei.toDouble(decimals: 18)
            let feeFiat = nativePriceFiat.map { maxCostETH * $0 }
            let gwei = Double(gas.maxFeePerGas) / 1e9
            var netText: String?
            if asset.isNative, case .all = amountMode {
                let (deduct, ov) = maxCostWei.addingWithCarry(nativeGasReserveRaw)
                if !ov && asset.balanceRaw > deduct {
                    netText = String(format: "%.8g ETH", asset.balanceRaw.subtracting(deduct).toDouble(decimals: 18))
                }
            } else if case .exact(let raw) = amountMode {
                netText = String(format: "%.8g %@", raw.toDouble(decimals: asset.decimals), asset.symbol)
            }
            return TransferFeeEstimate(
                feeText: String(format: "上限 ≈ %.6g ETH (%llu gas)", maxCostETH, gasLimit),
                feeFiat: feeFiat,
                netReceiveText: netText,
                detailNote: String(format: "maxFee %.2f gwei（实际按链上 baseFee 结算，通常更低）", gwei),
                tronResource: nil
            )

        case .tron, .trc20:
            let resource = try? await tronApi.accountResource(address: rt.resolved.address)
            let feeText: String
            let note: String
            if asset.isNative {
                feeText = "消耗带宽（约 270 字节，不足约 0.3 TRX）"
                note = resource.map { "当前可用带宽 \($0.bandwidthAvailable) · 可用能量 \($0.energyAvailable)" }
                    ?? "TRX 原生转账通常优先消耗每日免费带宽"
            } else {
                let feeLimitTRX = Double(max(0, settings.tronFeeLimitSun)) / 1e6
                if let r = resource {
                    if r.energyAvailable >= 65_000 {
                        feeText = "预计可由能量抵扣（≈ 0 TRX）"
                    } else if settings.tronFeeLimitSun == 0 {
                        feeText = "能量不足且 fee_limit = 0（可能失败）"
                    } else {
                        feeText = String(format: "能量不足，预计燃烧约 13–28 TRX（上限 %.4g TRX）", feeLimitTRX)
                    }
                    note = "当前可用能量 \(r.energyAvailable) / \(r.energyLimit) · 带宽 \(r.bandwidthAvailable)"
                } else {
                    feeText = settings.tronFeeLimitSun == 0
                        ? "未设 fee_limit，需依赖质押/租用能量"
                        : String(format: "手续费上限 %.4g TRX（优先消耗能量）", feeLimitTRX)
                    note = "常规 USDT-TRC20 转账通常消耗 65,000–130,000 能量"
                }
            }
            let netText: String? = {
                if case .all = amountMode {
                    if asset.isNative && !nativeGasReserveRaw.isZero {
                        guard asset.balanceRaw > nativeGasReserveRaw else { return nil }
                        return String(format: "%.8g %@", asset.balanceRaw.subtracting(nativeGasReserveRaw).toDouble(decimals: asset.decimals), asset.symbol)
                    }
                    return asset.balanceText
                }
                if case .exact(let raw) = amountMode {
                    return String(format: "%.8g %@", raw.toDouble(decimals: asset.decimals), asset.symbol)
                }
                return nil
            }()
            _ = fiatSymbol
            return TransferFeeEstimate(
                feeText: feeText,
                feeFiat: nil,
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
        eventLog: EventLog
    ) async throws -> TransferOutcome {
        guard let btcType = rt.resolved.btcType,
              let priv = rt.resolved.privateKey,
              let pub = rt.resolved.publicKey else {
            throw txError("钱包密钥不完整")
        }
        let testnet = settings.testnet
        guard let parsedTarget = BTCAddress.parse(target, testnet: testnet),
              let parsedSource = BTCAddress.parse(rt.resolved.address, testnet: testnet) else {
            throw txError("目标地址无效或与当前网络（\(testnet ? "测试网" : "主网")）不匹配")
        }

        let allUtxos = try await btcApi.utxos(address: rt.resolved.address)
        guard !allUtxos.isEmpty else { throw txError("没有可用的 UTXO") }

        var rate = max(1, settings.feeRateSatPerVByte)
        if let fees = try? await btcApi.recommendedFees(), max(fees.halfHour, fees.minimum) > 0 {
            rate = max(fees.halfHour, fees.minimum)
        }
        let factor = max(1.0, settings.feeSafetyFactor)
        let dims = btcVsizeConstants(for: btcType, compressed: rt.resolved.btcCompressed)
        let perInputFee = safeFeeSats(vsize: dims.input, rate: rate, factor: factor, addOne: false)
        let utxos = allUtxos.filter { $0.valueSats > perInputFee }
        guard !utxos.isEmpty else {
            throw txError("所有 UTXO 面额均低于其自身输入手续费（约 \(perInputFee) sat）")
        }
        if utxos.count < allUtxos.count {
            eventLog.log("info", "[\(rt.displayName)] 已跳过 \(allUtxos.count - utxos.count) 个粉尘 UTXO")
        }

        var total: U256 = .zero
        for u in utxos { total = total.adding(U256(u.valueSats)) }

        let feeForOutputs: (Int) -> U256 = { outCount in
            let vsize = utxos.count * dims.input + outCount * dims.output + dims.overhead
            return U256(safeFeeSats(vsize: vsize, rate: rate, factor: factor, addOne: true))
        }

        let sendU256: U256
        var outputs: [TxOut] = []

        if plan.isExcessSweep {
            let fee1 = feeForOutputs(1)
            guard total >= fee1 else {
                throw txError("余额不足以支付手续费（约需 \(fee1.w[3]) sat）")
            }
            let afterFee = total.subtracting(fee1)
            let (d, borrow) = afterFee.subtractingWithBorrow(plan.reserveThresholdSats)
            guard !borrow, !d.isZero, d >= U256(546), d.w[0] == 0, d.w[1] == 0, d.w[2] == 0 else {
                throw txError("扣除手续费/保留额后余额过小，跳过\(logTag)")
            }
            sendU256 = d
            outputs = [TxOut(valueSats: sendU256.w[3], scriptPubKey: scriptForAddress(parsedTarget))]
        } else {
            switch plan.mode {
            case .all:
                let fee1 = feeForOutputs(1)
                guard total > fee1 else {
                    throw txError("余额不足以支付手续费（约需 \(fee1.w[3]) sat）")
                }
                sendU256 = total.subtracting(fee1)
                guard sendU256 >= U256(546), sendU256.w[0] == 0, sendU256.w[1] == 0, sendU256.w[2] == 0 else {
                    throw txError("扣除手续费后余额低于粉尘下限 (546 sat)")
                }
                outputs = [TxOut(valueSats: sendU256.w[3], scriptPubKey: scriptForAddress(parsedTarget))]
            case .exact(let requested):
                guard requested >= U256(546), requested.w[0] == 0, requested.w[1] == 0, requested.w[2] == 0 else {
                    throw txError("BTC 转账金额不能低于粉尘下限 (546 sat)")
                }
                let fee1 = feeForOutputs(1)
                let (needed1, ov1) = requested.addingWithCarry(fee1)
                guard !ov1, total >= needed1 else {
                    throw txError("余额不足以支付转账金额与手续费（约需 \(needed1.decimalString) sat）")
                }
                sendU256 = requested
                outputs = [TxOut(valueSats: requested.w[3], scriptPubKey: scriptForAddress(parsedTarget))]
                let fee2 = feeForOutputs(2)
                let (needed2, ov2) = requested.addingWithCarry(fee2)
                if !ov2 && total >= needed2 {
                    let change = total.subtracting(needed2)
                    if change >= U256(546) && change.w[0] == 0 && change.w[1] == 0 && change.w[2] == 0 {
                        outputs.append(TxOut(valueSats: change.w[3], scriptPubKey: scriptForAddress(parsedSource)))
                    }
                }
            }
        }

        var tx = Transaction()
        tx.version = 1
        tx.inputs = utxos.map {
            TxIn(prevTxidRaw: $0.txidRaw, prevVout: $0.vout, scriptSig: [], sequence: 0xfffffffd, witness: [])
        }
        tx.outputs = outputs
        tx.lockTime = 0

        guard let signed = BitcoinTx.signInputs(tx: tx, privateKey: priv, publicKey: pub,
                                                 utxos: utxos, addressType: btcType,
                                                 compressed: rt.resolved.btcCompressed) else {
            throw txError("BTC 交易签名失败")
        }
        let sentText = String(format: "%.8g %@", sendU256.toDouble(decimals: 8), symbol)
        if dryRun {
            eventLog.log("sweep", "[dry-run] BTC \(logTag) [\(rt.displayName)]: \(sendU256.w[3]) sat → \(target)")
            return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: target)
        }
        let txid = try await btcApi.broadcast(rawHex: Hex.encode(signed.serialize()))
        return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: target)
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
        onLiveBalance: ((U256) -> Void)? = nil
    ) async throws -> TransferOutcome {
        guard let addr = rt.resolved.ethAddress, let priv = rt.resolved.privateKey else {
            throw txError("钱包密钥不完整")
        }
        guard let targetAddr = ETHAddress.parse(target) else {
            throw txError("目标 ETH 地址无效")
        }

        let gas = try await ethApi.gasParams()
        let nonce = try await ethApi.nonce(address: addr)
        let chainId = UInt64(truncatingIfNeeded: try await ethApi.chainId())
        let ethBalance = try await ethApi.balance(address: addr)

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
        onLiveBalance?(liveRaw)

        var to = targetAddr
        var data: [UInt8] = []
        var value: U256 = .zero
        let sendAmount: U256

        if isToken, let contract = tokenContract {
            guard !liveRaw.isZero else { throw txError("\(symbol) 余额为 0") }
            if let reserve = excessReserveRaw {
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
            let callData = ERC20.transferData(to: targetAddr, amount: sendAmount)
            let gasLimit: UInt64
            if let estimate = try? await ethApi.estimateGas(from: addr, to: contract, value: .zero, data: callData),
               estimate > 0 {
                let (padded, overflow) = estimate.addingReportingOverflow(estimate / 5)
                gasLimit = overflow ? estimate : padded
            } else {
                gasLimit = 100_000
            }
            let gasCost = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            guard ethBalance >= gasCost else {
                throw txError("ETH 余额不足支付 gas（约需 \(String(format: "%.6g", gasCost.toDouble(decimals: 18))) ETH）")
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
                eventLog.log("sweep", "[dry-run] ERC20 \(logTag) [\(rt.displayName)]: \(sentText) → \(target)")
                return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: target)
            }
            let txid = try await ethApi.sendRaw(rawHex: "0x" + Hex.encode(rawTx))
            return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: target)
        } else {
            let gasLimit: UInt64 = 21_000
            let gasCost = U256(gasLimit).multipliedFull(U256(gas.maxFeePerGas)).1
            if let reserve = excessReserveRaw, !reserve.isZero {
                let (thresholdPlusGas, overflow) = reserve.addingWithCarry(gasCost)
                guard !overflow, liveRaw > thresholdPlusGas else { throw txError("ETH 余额不足以保留设定额度并支付 gas") }
                let (d1, borrow1) = liveRaw.subtractingWithBorrow(reserve)
                guard !borrow1 else { throw txError("金额计算错误") }
                sendAmount = d1.subtracting(gasCost)
            } else {
                switch amountMode {
                case .all:
                    guard liveRaw > gasCost else {
                        throw txError("ETH 余额不足以支付 gas（约需 \(String(format: "%.6g", gasCost.toDouble(decimals: 18))) ETH）")
                    }
                    sendAmount = liveRaw.subtracting(gasCost)
                case .exact(let req):
                    let (needed, overflow) = req.addingWithCarry(gasCost)
                    guard !overflow, liveRaw >= needed else {
                        throw txError("ETH 余额不足以支付转账金额 + gas（约需 \(String(format: "%.6g", gasCost.toDouble(decimals: 18))) ETH）")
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
                eventLog.log("sweep", "[dry-run] ETH \(logTag) [\(rt.displayName)]: \(sentText) → \(target)")
                return TransferOutcome(txid: "dry-run", dryRun: true, sentAmountText: sentText, recipient: target)
            }
            let txid = try await ethApi.sendRaw(rawHex: "0x" + Hex.encode(rawTx))
            return TransferOutcome(txid: txid, dryRun: false, sentAmountText: sentText, recipient: target)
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
        onLiveBalance: ((U256) -> Void)? = nil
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
        onLiveBalance?(liveRaw)

        guard !liveRaw.isZero else { throw txError("\(symbol) 余额为 0") }

        let sendAmount: U256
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

        let ref = try await tronApi.latestBlockRef()
        let nowMs = UInt64(Date().timeIntervalSince1970 * 1000)
        let expirationMs = nowMs + 60_000
        let feeLimit: UInt64 = isToken ? UInt64(max(0, settings.tronFeeLimitSun)) : 0

        if isToken && feeLimit == 0 {
            eventLog.log("warn", "[\(rt.displayName)] TRC20 fee_limit 为 0；若未质押/租用能量将因 OUT_OF_ENERGY 失败")
        }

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
            return TransferOutcome(txid: txidHex, dryRun: true, sentAmountText: sentText, recipient: canonicalTarget)
        }
        let body = TronTx.broadcastJSON(contract: contract, ref: ref, expirationMs: expirationMs,
                                        timestampMs: nowMs, feeLimitSun: feeLimit,
                                        txidHex: Hex.encode(txid), rawDataHex: Hex.encode(rawData),
                                        signatureHex: Hex.encode(signature))
        let broadcastTxid = try await tronApi.broadcast(body: body)
        return TransferOutcome(txid: broadcastTxid, dryRun: false, sentAmountText: sentText, recipient: canonicalTarget)
    }
}
