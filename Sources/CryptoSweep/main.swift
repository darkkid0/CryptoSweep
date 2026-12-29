import Foundation

let usageText = """
CryptoSweep — macOS 菜单栏加密钱包监测 / 自动转账工具

用法:
  cryptosweep                  启动菜单栏应用（后台运行）
  cryptosweep --tick           无界面执行一次监测轮询（含自动转账判断）后退出，便于脚本/测试
  cryptosweep --sweep <id>     仅刷新余额并手动触发指定钱包转出（不触发其他钱包自动转账）
  cryptosweep selftest         运行密码学核心自检（离线）
  cryptosweep derive           从配置文件推导各钱包地址
  cryptosweep check            一次性查询配置中所有钱包余额与法币估值（只读）
  cryptosweep lookup <地址>    直接查询任意 BTC / ETH / TRON 地址全部币种余额与法币估值
  cryptosweep generate         生成新钱包（--chain btc|eth|tron，--testnet 测试网，--save 写入并验证配置，--show-secrets 显示助记词/私钥）
  cryptosweep help             显示本帮助
"""

let rawArgs = Array(CommandLine.arguments.dropFirst())
// macOS Finder/LaunchServices may pass legacy `-psn_...` when opening an app bundle.
let args = rawArgs.filter { !$0.hasPrefix("-psn_") }

if args.isEmpty {
    runApp(tickMode: false, sweepWalletID: nil)
}

private func printCLIError(_ message: String) {
    FileHandle.standardError.write(Data((message + "\n").utf8))
}

switch args[0] {
case "selftest":
    guard args.count == 1 else {
        printCLIError("用法: cryptosweep selftest")
        exit(2)
    }
    exit(SelfTest.run() ? 0 : 1)
case "derive":
    guard args.count == 1 else {
        printCLIError("用法: cryptosweep derive")
        exit(2)
    }
    exit(CLI.derive())
case "check":
    guard args.count == 1 else {
        printCLIError("用法: cryptosweep check")
        exit(2)
    }
    exit(await CLI.check())
case "lookup":
    guard args.count == 2, !args[1].hasPrefix("-") else {
        printCLIError("用法: cryptosweep lookup <BTC/ETH/TRON 地址>")
        exit(2)
    }
    exit(await CLI.lookup(address: args[1]))
case "generate":
    exit(CLI.generate(args: Array(args.dropFirst())))
case "help", "--help", "-h":
    print(usageText)
    exit(0)
case "--tick", "--sweep":
    var tickRequested = false
    var sweepWalletID: String?
    var i = 0
    while i < args.count {
        switch args[i] {
        case "--tick":
            tickRequested = true
        case "--sweep":
            guard sweepWalletID == nil else {
                printCLIError("错误: 不支持同时指定多个 --sweep 参数")
                exit(2)
            }
            guard i + 1 < args.count else {
                printCLIError("错误: --sweep 缺少钱包 ID\n用法: cryptosweep --sweep <wallet-id>")
                exit(2)
            }
            let id = args[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !id.hasPrefix("-") else {
                printCLIError("错误: --sweep 需要有效的钱包 ID，收到「\(args[i + 1])」\n用法: cryptosweep --sweep <wallet-id>")
                exit(2)
            }
            sweepWalletID = id
            i += 1
        default:
            printCLIError("未知参数: \(args[i])")
            printCLIError(usageText)
            exit(2)
        }
        i += 1
    }
    if tickRequested && sweepWalletID != nil {
        printCLIError("错误: --tick 与 --sweep 不可同时使用（--sweep 仅触发单个指定钱包，不会运行全量自动转账）")
        exit(2)
    }
    runApp(tickMode: tickRequested || sweepWalletID != nil, sweepWalletID: sweepWalletID)
default:
    printCLIError("未知命令: \(args[0])")
    printCLIError(usageText)
    exit(2)
}