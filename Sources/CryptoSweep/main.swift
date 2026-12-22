import Foundation

let usageText = """
CryptoSweep — macOS 菜单栏加密钱包监测 / 归集工具

用法:
  cryptosweep              启动菜单栏应用（后台运行）
  cryptosweep --tick       无界面执行一次监测轮询（含归集判断）后退出，便于脚本/测试
  cryptosweep selftest     运行密码学核心自检（离线）
  cryptosweep derive       从配置文件推导各钱包地址
  cryptosweep check        一次性查询配置中所有钱包余额与 RMB 价值
  cryptosweep lookup <地址> 直接查询任意 BTC / ETH / TRON 地址全部币种余额与 RMB 价值
  cryptosweep generate     生成新钱包（--chain btc|eth|tron，--testnet 测试网，--save 写入配置，--show-secrets 显示助记词/私钥）
  cryptosweep help         显示本帮助
"""

let args = CommandLine.arguments
let isSpecialFlag = args.count >= 2 && (args[1] == "--tick" || args[1] == "--sweep")
if args.count >= 2 && !isSpecialFlag {
    switch args[1] {
    case "selftest":
        exit(SelfTest.run() ? 0 : 1)
#if DEBUG
    case "debug-arith":
        DebugArith.run()
        exit(0)
#endif
    case "derive":
        exit(CLI.derive())
    case "check":
        exit(await CLI.check())
    case "lookup":
        guard args.count >= 3 else {
            print("用法: cryptosweep lookup <BTC/ETH/TRON 地址>")
            exit(2)
        }
        exit(await CLI.lookup(address: args[2]))
    case "generate":
        exit(CLI.generate(args: Array(args.dropFirst(2))))
    case "help", "--help", "-h":
        print(usageText)
        exit(0)
    default:
        print("未知命令: \(args[1])")
        print(usageText)
        exit(2)
    }
}

var sweepWalletID: String?
if let idx = args.firstIndex(of: "--sweep"), idx + 1 < args.count {
    sweepWalletID = args[idx + 1]
}

// GUI mode (menu bar app); `--tick` runs one headless monitor tick and exits;
// `--sweep <wallet-id>` additionally triggers a manual sweep of that wallet.
runApp(tickMode: args.contains("--tick") || sweepWalletID != nil, sweepWalletID: sweepWalletID)