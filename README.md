# CryptoSweep

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-2EA44F)](#核心功能)

轻量级、**零第三方依赖**的纯 Swift macOS 菜单栏加密钱包监控、资产查询与归集工具。原生适配 macOS 13+（Apple Silicon `arm64`），支持 **BTC / ETH (ERC20) / TRON (TRC20)** 多链资产实时估值与安全转账。

---

## 界面预览

<p align="center">
  <img src="docs/screenshots/popover.jpg" alt="CryptoSweep 菜单栏主面板" width="420">
</p>

> 主面板采用原生 macOS 13+ 视觉规范：顶部集中展示总资产估值（人民币）与自动归集总开关，卡片式钱包列表支持自适应高度、副持仓汇总、一键复制短地址，点击任意钱包卡片即可展开完整持仓与转账详情。

---

## 核心功能

- **菜单栏常驻 & 失焦自动收起**
  - 常驻系统菜单栏（`LSUIElement`，无 Dock 图标），可选显示紧凑人民币总市值（`¥1.2万` 等宽数字）。
  - 点击面板外部区域或切换应用时自动收起弹窗；当打开编辑、查询、详情或设置子弹窗时保持展开，方便切去其他应用复制地址或密钥。
- **智能导入 & 自动识别链**
  - 单输入框粘贴助记词、扩展私钥（`xprv`/`tprv`）、WIF、64 位 hex 私钥或公开地址，自动推导候选项（支持 `⌘V` 与剪贴板按钮）。
  - 当同一私钥/助记词对应多条链时，自动并发查询各链公开地址余额并按人民币价值排序优选。
- **多币种持仓发现 & 去重汇总**
  - 自动发现同地址下的主流 TRC20 / ERC20 代币并汇总人民币总值，按 `(链, 地址, 合约)` 去重，避免重复监控同一地址导致双倍计算。
  - 垃圾/空投或未识别代币独立归类展示，**不计入总市值**，防止虚增估值。
- **钱包详情页 & 直连转账**
  - 点击任意钱包卡片查看**完整地址**（不截断、可框选、一键复制）、主监测币种与全部已识别/未识别代币的**完整合约地址**、单价、占比及人民币价值。
  - 内置**转账到指定地址**面板，自动识别每个币种是否可转（无私钥仅查询、余额为 0、BTC 低于 `546 sat` 粉尘下限、ERC20 缺少 ETH gas、未识别合约等自动置灰并提示具体原因；TRC20 `fee_limit = 0` 会展示能量风险提醒）。
  - 支持「指定金额」与「全部转出」模式、实时地址校验、自转账提醒、`dry-run` 模拟与二次确认广播。
- **直接查询任意地址余额**
  - 支持从主面板顶栏放大镜、底栏「查地址」或空态按钮直接输入任意 BTC / ETH / TRON 公开地址，即时查看全部持仓、单价、人民币总值及未识别代币列表，并支持一键「加入监测」。
  - 查询入口自动拦截误粘贴的助记词、私钥和 `xprv`，避免敏感信息外泄。
- **自动归集与冷钱包生成**
  - 支持「全部归集」和「保留阈值、归集超出部分」两种模式，支持 `dry-run` 模拟、连续触发确认、总值提醒线与声音/桌面通知。
  - 支持在达到阈值时自动生成同链冷钱包并写入本地配置。
- **防限流请求机制**
  - 内置全局按域名限速器 `HostRateLimiter` 与只读请求退避重试（遵循 `Retry-After`，遇到 `429 / 502 / 503 / 504` 自动退避重试，**广播交易绝不自动重试**）。
  - 支持跨轮短期 TRON 概览缓存、价格失败冷却以及 Blockscout `403 / 429` 暂停保护，避免触发公共接口 `HTTP 429`。
- **事件日志与设置**
  - 日志页支持按「全部 / 错误 / 警告 / 归集 / 信息」筛选。
  - 设置页支持配置检查频率、价格缓存、提醒声音试听、节点地址与 API Key（TRONGrid / CoinGecko / Etherscan）、测试网模式以及配置文件快捷操作。

---

## 支持链与内置主网代币目录

| 链 | 原生资产 | 内置可定价代币（已校验主网合约） |
| --- | --- | --- |
| Bitcoin | `BTC`（P2PKH / P2SH-P2WPKH / P2WPKH，支持主网 & 测试网） | — |
| Ethereum | `ETH`（EIP-1559） | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> 可通过编辑钱包或配置文件为 ERC20 / TRC20 添加自定义合约。

---

## 安装与构建

### 方式一：从 GitHub Releases 下载

前往仓库的 **Releases** 页面下载最新安装包：
- `CryptoSweep-vX.Y.Z-macos-arm64.dmg`（拖入 `/Applications` 安装）
- 或 `CryptoSweep-vX.Y.Z-macos-arm64.zip`（解压后移入 `/Applications`）

由于发布包使用 **ad-hoc 本地签名**（未使用付费 Apple Developer 证书公证），首次打开若遇到 macOS 提示“无法验证开发者”，可执行：

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### 方式二：从源码构建

环境要求：macOS 13.0+、Xcode Command Line Tools（Swift 5.9+）。

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## 命令行（CLI）用法

`CryptoSweep.app/Contents/MacOS/cryptosweep` 提供完整无界面子命令，便于脚本集成与排障：

| 命令 | 说明 |
| --- | --- |
| `cryptosweep` | 启动菜单栏 GUI 应用 |
| `cryptosweep selftest` | 运行离线密码学与核心逻辑自检（当前 **423 项**） |
| `cryptosweep lookup <地址>` | 直接查询任意 BTC / ETH / TRON 公开地址持仓与人民币价值 |
| `cryptosweep check` | 一次性查询配置中所有钱包余额与人民币估值 |
| `cryptosweep derive` | 校验配置并打印各钱包推导地址 |
| `cryptosweep --tick` | 无界面执行一次监测轮询（含归集判断）后退出 |
| `cryptosweep --sweep <钱包ID>` | 无界面触发指定钱包手动归集 |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | 生成新钱包（默认不显示助记词/私钥） |

---

## 配置与默认频率限制

配置文件默认位于 XDG 规范目录（支持 `XDG_CONFIG_HOME` 与 `CRYPTOSWEEP_CONFIG` 环境变量覆盖）：

```text
~/.config/cryptosweep/config.json
~/.config/cryptosweep/events.log
```

> 若新路径下尚无配置且检测到旧版 `~/Library/Application Support/CryptoSweep/config.json`，启动时会自动以 `0600` 权限安全迁移复制（不会删除旧文件）。

可参考仓库中的 [`config.example.json`](config.example.json)。

| 配置项 | 默认值 | 最小/范围限制 | 说明 |
| --- | --- | --- | --- |
| `settings.checkIntervalSeconds` | `120` 秒 | `60...3600` 秒 | 自动轮询间隔；最低 60 秒防止公共节点限流 |
| `providers.priceCacheSeconds` | `120` 秒 | `60...600` 秒 | CoinGecko 报价缓存时间 |
| 手动刷新冷却 | `15` 秒 | 固定下限 | 避免连续点击刷新触发突发限流 |
| `settings.tronFeeLimitSun` | `30000000` sun | `>= 0` | 仅 TRC20 合约调用生效（30 TRX）；`0` 表示仅依赖质押/租用能量 |
| `settings.sweepDryRun` | `false` | 布尔 | 建议测试阶段在设置中开启模拟模式 |

**推荐配置免费 API Key**（可选，在「设置 → 数据接口」中填入）：
- `TRON API Key`（`TRON-PRO-API-KEY`）：显著提升 TRONGrid 速率上限（限速间隔从 `1.2s` 放宽至 `0.35s`）。
- `价格 API Key`：支持 CoinGecko demo/pro key（自动切换 `x-cg-demo-api-key` / `x-cg-pro-api-key`）。
- `浏览器 API Key`：支持 Etherscan v2 历史交易查询。

---

## 安全说明

- **本地明文存储**：按当前设计，助记词与私钥以明文 JSON 保存在本机 `~/.config/cryptosweep/config.json` 中（目录权限 `0700`，文件写入采用 `O_CREAT | O_EXCL` + `0600` 权限 + 原子替换）；**若使用 Git 管理 `~/.config` dotfiles，请务必将 `cryptosweep/` 加入 `.gitignore`。**若已有配置损坏，不会覆盖原文件而是生成 `.corrupt-<时间戳>.bak` 备份。**仅建议用于小额测试或受信任的个人设备，请勿存放大额主资产。**
- **公开查询安全**：地址余额查询与多链自动识别仅向链上节点发送推导出的公开地址，不会上传私钥或助记词。
- **不可逆风险**：区块链转账一旦广播不可撤回；首次测试归集或手动转账前建议先开启 `dry-run`。

---

## GitHub Actions 自动发布

仓库已包含 [`.github/workflows/release.yml`](.github/workflows/release.yml)，基于 `macos-14`（Apple Silicon `arm64`）自动执行：

1. 运行 `./build.sh` 编译发布版并组装 `CryptoSweep.app`。
2. 自动将 tag 版本号写入 `Info.plist` 并重新 ad-hoc 签名校验。
3. 运行 `cryptosweep selftest`（自检全部通过才继续发布）。
4. 打包 `.zip`、`.dmg` 与 `SHA256SUMS.txt` 并发布至 GitHub Releases。

### 发布新版本

```bash
git tag v1.0.0
git push origin v1.0.0
```

也可以在 GitHub 仓库的 **Actions → Release macOS App → Run workflow** 中手动输入版本号触发发布。

---

## 项目结构

```text
.
├── .github/workflows/release.yml   # GitHub Actions 自动构建与发布
├── docs/screenshots/popover.jpg    # README 软件截图
├── Resources/Info.plist            # 应用元信息（LSUIElement / macOS 13+）
├── build.sh                        # 一键构建、打包与 ad-hoc 签名脚本
├── config.example.json             # 示例配置
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # 配置读写、安全原子写入与默认值限制
    ├── Crypto/                     # 纯 Swift 密码学（secp256k1/BIP32/BIP39/Bech32/RLP/Protobuf/UInt256/BTC/ETH/TRON 交易）
    ├── Services/                   # API 客户端、限速重试、多币种目录、余额探测、监控与转账引擎
    ├── UI/                         # 原生 SwiftUI + AppKit 菜单栏面板与弹窗
    ├── CLI.swift                   # CLI 子命令实现
    ├── SelfTest.swift              # 423 项离线自检
    └── main.swift                  # 应用入口
```
