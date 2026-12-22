# CryptoSweep

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=github-actions&logoColor=white)](.github/workflows/ci.yml)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-2EA44F)](#核心功能)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

轻量级、**零第三方依赖**的纯 Swift macOS 菜单栏加密钱包监控、资产查询与归集工具。原生适配 macOS 13+（Apple Silicon `arm64`），支持 **BTC / ETH (及 Arbitrum / Base / Optimism / Polygon / BNB Chain 等 EVM) / TRON (TRC20)** 多链资产实时估值与安全转账。

---

## 界面预览

<p align="center">
  <img src="docs/screenshots/popover.jpg" alt="CryptoSweep 菜单栏主面板" width="420">
</p>

> 主面板采用原生 macOS 13+ 视觉规范（含自定义应用图标 `AppIcon.icns`）：顶部集中展示总资产估值（CNY / USD）与自动归集总开关，卡片式钱包列表支持自适应高度、拖拽排序 / 按链分组、副持仓汇总、一键复制短地址，点击任意钱包卡片即可展开完整持仓与转账详情。

---

## 核心功能

- **菜单栏常驻、状态指示 & 失焦自动收起**
  - 常驻系统菜单栏（`LSUIElement`，无 Dock 图标），可选显示等宽紧凑总市值（`¥1.2万` / `$12.3k`），异常或达阈值时自动切换状态图标。
  - 点击面板外部区域或切换应用时自动收起弹窗；打开编辑、查询、详情、设置等子弹窗时保持展开，方便切去其他应用复制地址或密钥。
  - 支持主面板快捷键：`⌘R` 刷新、`⌘F` 查地址、`⌘N` 添加钱包、`⌘,` 设置、`⌘E` 事件日志、`⌘Q` 退出。
- **智能导入 & 自动识别链**
  - 单输入框粘贴助记词、扩展私钥（`xprv`/`tprv`）、WIF、64 位 hex 私钥或公开地址，自动推导候选项（支持 `⌘V` 与剪贴板按钮）。
  - 多链私钥/助记词自动并发探测各链公开地址余额并按价值排序优选。
- **多币种持仓发现 & Multicall3 加速**
  - 自动发现同地址下的主流 TRC20 / ERC20 代币并按 `(链, 地址, 合约)` 去重汇总；ETH/EVM 在 Blockscout 不可用时自动通过 **Multicall3** 单次 `eth_call` 批量查询全部 9 个主网 ERC20 代币。
  - 垃圾/空投或未识别代币独立归类展示，**不计入总市值**。
- **钱包详情页、资源/费用预估 & 直连转账**
  - 点击钱包卡片查看**完整地址**（不截断、可框选、一键复制、**区块浏览器直达**）、主监测与全部已识别/未识别代币的完整合约地址、单价、占比及估值。
  - TRON 钱包自动查询并展示实时**能量 / 带宽**资源。
  - 内置**转账到指定地址**面板：逐币种自动识别是否可转（无私钥仅查询、余额为 0、BTC 低于 `546 sat`、ERC20 缺少 ETH gas、未识别合约等自动置灰并提示原因）；支持**常用地址簿**快选与存为常用、**实时预估网络费用与预计实到金额**、「指定金额 / 全部转出」模式、`dry-run` 模拟与二次确认广播。
- **直接查询任意地址余额**
  - 一键查询任意 BTC / ETH / TRON 公开地址全部持仓、单价与人民币总值，并支持「加入监测」与浏览器直达；自动拦截误粘贴的助记词、私钥和 `xprv`。
- **自动归集与冷钱包生成**
  - 支持「全部归集」与「保留阈值、归集超出部分」，支持 `dry-run`、连续触发确认、总值提醒线与声音/桌面通知，可选自动生成同链冷钱包。
- **多法币、多 EVM 网络与可选钥匙串**
  - 设置页支持切换 **CNY / USD**（单次报价请求同时缓存双法币）、一键填入 **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** 预设 RPC 与 Chain ID、管理常用地址簿。
  - 默认保持明文 `~/.config/cryptosweep/config.json`（便于测试），同时提供**可选**的 macOS 钥匙串存储开关。
- **防限流请求机制 & 日志管理**
  - 全局按域名限速器 `HostRateLimiter` 与只读请求退避重试（遵循 `Retry-After`，`429 / 502 / 503 / 504` 自动重试，**广播交易绝不自动重试**）。
  - 刷新冷却时弹出顶部 Toast 提示；事件日志支持等级筛选、导出与清空。

---

## 支持链与内置主网代币目录

| 链 | 原生资产 | 内置可定价代币（已校验主网合约） |
| --- | --- | --- |
| Bitcoin | `BTC`（P2PKH / P2SH-P2WPKH / P2WPKH，支持主网 & 测试网） | — |
| Ethereum & EVM | `ETH`（EIP-1559；支持 Arbitrum / Base / Optimism / Polygon / BNB Chain 等） | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> 可通过编辑钱包或配置文件为 ERC20 / TRC20 添加自定义合约。

---

## 安装与构建

### 方式一：从 GitHub Releases 下载

前往 **Releases** 下载 `CryptoSweep-vX.Y.Z-macos-arm64.dmg` 或 `.zip` 放入 `/Applications`。

因发布包使用 **ad-hoc 本地签名**（未用付费 Apple Developer 证书公证），首次打开若提示“无法验证开发者”，可执行：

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

| 命令 | 说明 |
| --- | --- |
| `cryptosweep` | 启动菜单栏 GUI 应用 |
| `cryptosweep selftest` | 运行离线密码学与核心逻辑自检（当前 **438 项**） |
| `cryptosweep lookup <地址>` | 直接查询任意 BTC / ETH / TRON 公开地址持仓与人民币价值（含 Multicall3） |
| `cryptosweep check` | 只读复用监测引擎查询所有钱包多币种余额与去重总估值 |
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

| 配置项 | 默认值 | 最小/范围限制 | 说明 |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | 界面显示法币单位 |
| `settings.checkIntervalSeconds` | `120` 秒 | `60...3600` 秒 | 自动轮询间隔；最低 60 秒防止公共节点限流 |
| `providers.priceCacheSeconds` | `120` 秒 | `60...600` 秒 | CoinGecko 报价缓存时间 |
| 手动刷新冷却 | `15` 秒 | 固定下限 | 避免连续点击刷新触发突发限流 |
| `settings.tronFeeLimitSun` | `30000000` sun | `>= 0` | 仅 TRC20 合约调用生效；`0` 表示仅依赖质押/租用能量 |
| `settings.useKeychainForSecrets` | `false` | 布尔 | 可选开启 macOS 钥匙串存储敏感字段 |
| `settings.sweepDryRun` | `false` | 布尔 | 建议测试阶段在设置中开启模拟模式 |

---

## 安全说明

- **默认本地明文存储**：助记词与私钥默认以明文 JSON 保存在 `~/.config/cryptosweep/config.json`（目录 `0700`、文件 `O_CREAT | O_EXCL` + `0600` 原子写入）；**若使用 Git 管理 `~/.config` dotfiles，请务必将 `cryptosweep/` 加入 `.gitignore`。**如需更高安全性，可在设置中开启可选的 macOS 钥匙串存储。
- **损坏配置保护**：配置解析失败时不覆盖原文件，而是生成 `.corrupt-<时间戳>.bak` 备份。
- **公开查询安全**：地址余额查询与多链识别仅向节点发送公开地址，不上传私钥或助记词。
- **不可逆风险**：区块链转账一旦广播不可撤回；首次测试建议先开启 `dry-run`。

---

## CI 与自动发布

- [`.github/workflows/ci.yml`](.github/workflows/ci.yml)：每次 push / PR 自动在 `macos-15` 上执行 `./build.sh`、签名校验与 `selftest`。
- [`.github/workflows/release.yml`](.github/workflows/release.yml)：推送 `v*` 标签或手动触发时，自动写入版本号、打包 `.dmg` / `.zip` / `SHA256SUMS.txt` 并发布 GitHub Release。

```bash
git tag v1.0.0
git push origin v1.0.0
```

---

## 项目结构

```text
.
├── .github/workflows/              # ci.yml & release.yml
├── docs/screenshots/popover.jpg    # README 脱敏截图
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT License
├── build.sh                        # 一键构建、图标拷贝、打包与 ad-hoc 签名
├── config.example.json             # 示例配置
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # 配置、XDG 路径、旧版迁移、地址簿、法币与钥匙串联动
    ├── Crypto/                     # 纯 Swift 密码学与 BTC/ETH/TRON 交易编码签名
    ├── Services/
    │   ├── TxService.swift         # 统一交易构建、实时手续费/资源预估与广播
    │   ├── MonitorEngine.swift     # 定时监测、Multicall3 回退、去重总值与调度
    │   ├── ExplorerURL.swift       # EVM 网络预设与区块浏览器链接构建
    │   ├── KeychainHelper.swift    # 可选 macOS 钥匙串存储
    │   ├── Network.swift           # 全局域名限速与只读退避重试
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid 概览、合约查询与能量/带宽资源
    │   ├── PriceService.swift      # CoinGecko CNY/USD 双法币批量报价与缓存
    │   ├── TokenCatalog.swift      # 已校验主网 TRC20 / ERC20 代币目录
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # 日志读写、清空与导出
    ├── UI/
    │   ├── DesignSystem.swift      # 共享组件、无障碍标签、浏览器跳转与 Toast
    │   ├── PopoverView.swift       # 主面板、快捷键、拖拽排序与分组
    │   ├── WalletDetailView.swift  # 详情页、TRON 资源、内嵌转账与费用预估
    │   ├── WalletEditorView.swift  # 智能识别与钱包编辑
    │   ├── AddressLookupView.swift # 地址余额直查
    │   ├── SettingsView.swift      # 法币、EVM 预设、地址簿与安全存储设置
    │   ├── EventsView.swift        # 日志筛选、导出与清空
    │   ├── AppMain.swift           # 菜单栏图标状态反馈、菜单与失焦自动收起
    │   └── AppModel.swift          # 视图模型与配置监听
    ├── CLI.swift                   # CLI 子命令实现
    ├── SelfTest.swift              # 438 项离线自检
    └── main.swift                  # 应用入口
```
