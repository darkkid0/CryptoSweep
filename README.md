# CryptoSweep

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=github-actions&logoColor=white)](.github/workflows/ci.yml)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-2EA44F)](#core-features)
[![License: MITNC-1.1](https://img.shields.io/badge/License-MITNC--1.1-red.svg)](LICENSE)
[![Changelog](https://img.shields.io/badge/Changelog-v1.3.1-blue.svg)](CHANGELOG.md)

<p align="center">
  <strong>简体中文</strong> ·
  <a href="docs/i18n/README.zh-Hant.md">繁體中文</a> ·
  <a href="docs/i18n/README.en.md">English</a> ·
  <a href="docs/i18n/README.ja.md">日本語</a> ·
  <a href="docs/i18n/README.ko.md">한국어</a> ·
  <a href="docs/i18n/README.es.md">Español</a> ·
  <a href="docs/i18n/README.fr.md">Français</a><br />
  <a href="docs/i18n/README.de.md">Deutsch</a> ·
  <a href="docs/i18n/README.pt-BR.md">Português (Brasil)</a> ·
  <a href="docs/i18n/README.ru.md">Русский</a> ·
  <a href="docs/i18n/README.it.md">Italiano</a> ·
  <a href="docs/i18n/README.vi.md">Tiếng Việt</a> ·
  <a href="docs/i18n/README.tr.md">Türkçe</a> ·
  <a href="docs/i18n/README.id.md">Bahasa Indonesia</a>
</p>

轻量级、**零第三方依赖**的纯 Swift macOS 菜单栏加密钱包监控、资产查询与安全自动转账工具。原生适配 macOS 13+（Apple Silicon `arm64`），支持 **BTC / ETH（及 Arbitrum / Base / Optimism / Polygon / BNB Chain 等 EVM）/ TRON (TRC20)** 多链资产实时估值、向导式安全转出、达阈值自动转账、**14 种主流语言独立语言包热切换**、**GitHub 自动检查更新与可选一键原子更新（零残留清理旧版本）**，以及可选的 **AES-256-GCM 本地整文件加密与 iCloud Drive 密文同步**。查看完整变更记录请见 [更新日志 (CHANGELOG.md)](CHANGELOG.md)。

---

## 界面预览

<p align="center">
  <img src="./docs/screenshots/popover.jpg" alt="CryptoSweep v1.3.0 菜单栏主面板" width="380" />
</p>

<p align="center">
  <img src="./docs/screenshots/settings.jpg" alt="CryptoSweep v1.3.0 原生双栏设置中心（14 语言与更新设置）" width="49%" />
  <img src="./docs/screenshots/about.jpg" alt="CryptoSweep v1.3.0 关于与 GitHub 版本更新" width="49%" />
</p>

> 以上均为 `v1.3.0` 脱敏演示截图（示例地址与演示资产）。主面板采用原生 macOS 13+ 卡片视觉规范，顶部集成 iCloud 同步状态、一键锁定与新版本提醒，展示总资产估值（CNY / USD）、多币种持仓占比条与自动转账开关；设置中心采用原生双栏导航布局，支持 14 种语言即时热切换、横向图标分段控件与内置 GitHub 一键更新。

<details>
<summary>🌐 英文界面预览（English UI Screenshots）</summary>
<br />
<p align="center">
  <img src="./docs/screenshots/popover-en.jpg" alt="CryptoSweep v1.3.0 Menu Bar Popover (English)" width="380" />
</p>
<p align="center">
  <img src="./docs/screenshots/settings-en.jpg" alt="CryptoSweep v1.3.0 Native Two-Column Settings (English)" width="49%" />
  <img src="./docs/screenshots/about-en.jpg" alt="CryptoSweep v1.3.0 About & GitHub Updates (English)" width="49%" />
</p>
</details>

---

<a id="core-features"></a>
## 核心功能

- **菜单栏常驻、状态指示 & 失焦自动收起**
  - 常驻系统菜单栏（`LSUIElement`，无 Dock 图标），可选显示等宽紧凑总市值（`¥1.2万` / `$12.3k`），异常、达阈值或待确认转出时自动切换状态图标。
  - 点击面板外部区域或切换应用时自动收起弹窗；打开编辑、查询、详情、向导、设置等子弹窗时保持展开，方便切去其他应用复制地址或密钥。
  - 主面板快捷键：`⌘R` 刷新、`⌘F` 查地址、`⌘N` 添加钱包、`⌘,` 设置、`⌘E` 事件日志、`⌘Q` 退出。
- **智能导入 & 自动识别链**
  - 单输入框粘贴助记词、扩展私钥（`xprv`/`tprv`）、WIF、64 位 hex 私钥或公开地址，自动推导候选项（支持 `⌘V` 与剪贴板按钮）。
  - 多链私钥/助记词自动并发探测各链公开地址余额并按价值排序优选。
- **多币种持仓发现 & Multicall3 加速**
  - 自动发现同地址下的主流 TRC20 / ERC20 代币并按 `(链, 地址, 合约)` 去重汇总；ETH/EVM 在 Blockscout 不可用时自动通过 **Multicall3** 单次 `eth_call` 批量查询全部 9 个主网 ERC20 代币。
  - 垃圾/空投或未识别代币独立归类展示，**不计入总市值且禁止转出**。
- **统一 4 步安全转出向导 & 冷钱包三重闭环验证**
  - **① 可转性诊断与多币种编排**：逐项列出可转 / 不可转币种及原因，支持多选、全部转出/指定金额与原生币保底 Gas 留存；同时转出代币与原生币时强制 **「先转代币 → 后转原生币」**，转空原生币留下代币时会发出燃料风险提示。
  - **② 选择已保存收款钱包或新建验证冷钱包**：优先列出同链「已验证冷钱包」、已保存钱包与常用地址簿（自动排除源钱包自身）；若本地无已保存收款钱包，直接引导创建并依次执行 **助记词与私钥独立派生校验 → Secp256k1 离线签名/验签/公钥恢复自检 → 本地磁盘回读还原校验 → 链上只读连通性检查（含 TRON 未激活提示）**，全部本地校验通过后才允许转入。
  - **③ 实时费用与方向确认**：拉取每笔实时费率 / TRON 能量与带宽，清晰展示「转出钱包 ↓ 收款钱包」流向、执行顺序、预估费用与预计实到金额。
  - **④ 顺序执行与结果追踪**：前置代币失败自动跳过原生币以保住 Gas，逐笔展示 `txid`、复制与区块浏览器直达。
- **达阈值自动转账（前置防呆 + 链上燃料预检 + 失败熔断）**
  - 开启前强制校验就绪条件（私钥、阈值 `> 0`、有效非自转目标、防循环/链式互转、`nativeGasReserve < threshold`）；未配置好钱包时直接拦截开关并引导至编辑页补全。
  - 收款冷钱包默认标记 `isVault = true` 禁止自动转出；删除被用作收款目标的本地钱包时，自动暂停并清空依赖钱包的自动转账目标，防止误转入已删除钱包。
  - 广播前执行链上燃料预检（如 TRON 能量不足且 `fee_limit = 0` 或 TRX 不足燃烧费时直接跳过，避免 `OUT_OF_ENERGY` 白烧 TRX）。
  - 支持 **全自动广播 / 通知人工确认** 两种策略（通知模式下达阈值仅推送通知并在卡片高亮橙色「确认转出」按钮）、支持顺带转出同地址已识别代币（先代币后原生币）、支持原生币保底 Gas 留存，以及 **连续失败自动熔断暂停**。
- **直接查询任意地址余额**
  - 一键查询任意 BTC / ETH / TRON 公开地址全部持仓、单价与当前法币总估值，支持「加入监测」与浏览器直达；自动拦截误粘贴的助记词、私钥和 `xprv`。
- **多语言独立语言包（14 种主流语言 + 跟随系统，零代码扩展）**
  - 内置 **简体中文 (`zh-Hans`)、繁體中文 (`zh-Hant`)、English (`en`)、日本語 (`ja`)、한국어 (`ko`)、Español (`es`)、Français (`fr`)、Deutsch (`de`)、Português (Brasil) (`pt-BR`)、Русский (`ru`)、Italiano (`it`)、Tiếng Việt (`vi`)、Türkçe (`tr`)、Bahasa Indonesia (`id`)** 共 **14 份独立 JSON 语言包**（位于 `Sources/CryptoSweep/Resources/Locales/`，每份 1,339 条 1:1 完整 UI 与服务词条），支持「跟随系统」与「设置 → 通用与监测」内一键热切换，菜单栏、弹窗、系统菜单、地址查询、智能识别、费用估算、冷钱包校验、错误提示、桌面通知与锁定界面即时生效无需重启。
  - 运行时自动扫描 `Locales/*.json` 动态注册语言选项，后续新增语种只需添加一个 `<lang>.json` 文件（含 `code`、`name`、`englishName`、`strings`），无需修改任何 Swift 源码。
- **GitHub 自动检查更新 & 可选一键干净更新**
  - 可在「设置 → 通用与监测」开启/关闭启动时自动检查 GitHub Releases 新版本（12 小时冷却，仅提示绝不静默安装），也可在「设置 → 关于与更新」或主面板「新版本」徽标处查看更新日志。
  - **可选一键更新并重启**：严格限制仅允许官方 GitHub 域名，强制校验 `SHA256SUMS.txt`、解压后核验 `CFBundleIdentifier` / SemVer 防降级 / 代码签名 / `arm64` 架构与二进制运行自检，全部通过后原子替换 `.app`（失败自动回滚）并**立即删除旧版本与临时目录**，启动时同时清扫异常中断残留，确保用户机器零垃圾。
- **多法币、多 EVM 网络、可选加密同步 & 原生 macOS 统一界面**
  - 设置中心采用左侧 6 栏导航 + 右侧卡片详情布局，支持切换 **CNY / USD**、一键填入 **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** 预设 RPC 与 Chain ID、管理常用地址簿；全应用 10 个视图采用统一 macOS 控件体系（横向图标分段器、焦点边框输入框、原生菜单选择器与自定义开关）。
  - 默认保持明文 `~/.config/cryptosweep/config.json`（便于测试与排查），同时提供**可选**的 **AES-256-GCM 整文件加密**（Touch ID 解锁 + 空闲自动锁定）、**iCloud Drive 密文双向同步**（含多机冲突保护与防双机并发自动转账守卫）及单钱包 macOS 钥匙串存储开关。
  - 全局按域名限速器 `HostRateLimiter`、只读请求瞬时 DNS/网络与 `429 / 5xx` 退避重试（带 `[host]` 错误前缀，**广播交易绝不自动重试**）、启动失败 `30s` 快速自愈与 macOS 休眠唤醒自动刷新。

---

## 支持链与内置主网代币目录

| 链 | 原生资产 | 内置可定价代币（已校验主网合约） |
| --- | --- | --- |
| Bitcoin | `BTC`（P2PKH / P2SH-P2WPKH / P2WPKH，支持主网 & 测试网） | — |
| Ethereum & EVM | `ETH`（EIP-1559；支持 Arbitrum / Base / Optimism / Polygon / BNB Chain 等） | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> 可通过编辑钱包或配置文件为 ERC20 / TRC20 添加自定义合约。

---

## 从源码构建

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
| `cryptosweep selftest` | 运行离线密码学与核心逻辑自检（**970 项**） |
| `cryptosweep lookup <地址>` | 直接查询任意 BTC / ETH / TRON 公开地址持仓与当前法币估值（含 Multicall3） |
| `cryptosweep check` | 只读复用监测引擎查询所有钱包多币种余额与去重总估值 |
| `cryptosweep derive` | 校验配置并打印各钱包推导地址 |
| `cryptosweep --tick` | 无界面执行一次监测轮询（含自动转账判断）后退出 |
| `cryptosweep --sweep <钱包ID>` | 无界面触发指定钱包按已绑定目标转出 |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | 生成新钱包（默认不显示助记词/私钥） |

---

## 配置与默认频率限制

配置文件默认位于 XDG 规范目录（支持 `XDG_CONFIG_HOME` 与 `CRYPTOSWEEP_CONFIG` 环境变量覆盖）：

```text
~/.config/cryptosweep/config.json   # 钱包与设置（默认明文，可选 AES-256-GCM 整文件加密）
~/.config/cryptosweep/storage.json  # 非敏感本地引导元数据（设备 ID、加密/iCloud 同步/锁定设置，按需创建）
~/.config/cryptosweep/events.log    # 本地运行与转账事件日志（不参与 iCloud 同步）
```

> 若新路径下尚无配置且检测到旧版 `~/Library/Application Support/CryptoSweep/` 下的 `config.json` / `storage.json` / `events.log`，启动时会自动以 `0600` 权限安全迁移复制（不会删除旧文件）。

| 配置项 | 默认值 | 最小/范围限制 | 说明 |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | 界面与 CLI 显示法币单位 |
| `settings.language` | `"system"` | `"system"` 或独立语言包代码 | 界面语言（内置 14 种主流语言独立 JSON 包，可动态扩展） |
| `settings.autoCheckUpdates` | `true` | 布尔 | 启动时自动检查 GitHub 新版本（仅提示，不静默安装） |
| `settings.checkIntervalSeconds` | `120` 秒 | `60...3600` 秒 | 自动轮询间隔；最低 60 秒防止公共节点限流 |
| `providers.priceCacheSeconds` | `120` 秒 | `60...600` 秒 | CoinGecko 报价缓存时间 |
| 手动刷新冷却 | `15` 秒 | 固定下限 | 避免连续点击刷新触发突发限流 |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | 达阈值自动广播，或仅通知并高亮等待人工确认 |
| `settings.maxConsecutiveAutoTransferFailures` | `3` 次 | `1...10` 次 | 连续失败达到上限后自动熔断暂停该钱包自动转账 |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | TRC20 合约调用总能量上限（含质押与燃烧，0 将导致 TRC20 失败；未激活目标建议 ≥ 65,000,000） |
| `settings.useKeychainForSecrets` | `false` | 布尔 | 可选开启 macOS 钥匙串存储敏感字段 |
| `settings.sweepDryRun` | `false` | 布尔 | 建议测试阶段在设置中开启模拟模式 |

---

## 安全说明

- **默认本地明文存储（可选整文件加密 + iCloud Drive 同步）**：助记词与私钥默认以明文 JSON 保存在 `~/.config/cryptosweep/config.json`（目录 `0700`、文件 `O_CREAT | O_EXCL` + `0600` 原子写入）；**若使用 Git 管理 `~/.config` dotfiles，请务必将 `cryptosweep/` 加入 `.gitignore`。**
- **可选 AES-256-GCM 整文件加密**：在设置中一键开启后，采用 `CommonCrypto` `PBKDF2-HMAC-SHA512`（600,000 轮 + 32 字节随机盐）与 `CryptoKit` `AES-256-GCM`（每次保存刷新 12 字节随机 Nonce + AAD 绑定元数据）加密整个 `config.json`；支持 **Touch ID / 系统认证记忆解锁**（注：ad-hoc 签名版将派生密钥存于本机登录钥匙串并由 `LAContext` 应用层门控，追求最高隔离可不勾选记忆解锁，每次手输主密码）、**空闲自动锁定**与一键锁定；CLI 支持终端无回显输密或 `CRYPTOSWEEP_PASSWORD_FILE` 环境变量解锁。
- **可选 iCloud Drive 加密同步**：开启本地加密后可将密文信封（`config.enc.json`）同步至 `iCloud Drive/CryptoSweep/`（支持自定义目录），拒绝同步任何明文；通过 `NSFileCoordinator` 处理 `.icloud` 占位下载与多机修订号冲突（自动备份冲突副本），新 Mac 拉取其他设备配置时默认暂停本机自动转账总开关以防双机并发重复转出。
- **损坏配置保护**：配置解析失败时不覆盖原文件，而是生成 `.corrupt-<时间戳>.bak` 备份；锁定态加密文件绝不会误判为损坏。
- **公开查询安全**：地址余额查询与多链识别仅向节点发送公开地址，不上传私钥或助记词。
- **不可逆风险**：区块链转账一旦广播不可撤回；首次测试建议先开启 `dry-run` 或切换为「通知人工确认」策略。

---

## CI 与自动发布

- [`.github/workflows/ci.yml`](.github/workflows/ci.yml)：每次 push / PR 自动在 `macos-15` 上执行 `./build.sh`、签名校验与 `selftest`。
- [`.github/workflows/release.yml`](.github/workflows/release.yml)：推送 `v*` 标签或手动触发时，自动写入版本号、打包 `.dmg` / `.zip` / `SHA256SUMS.txt` 并发布 GitHub Release。

```bash
git tag -a v1.3.1 -m "CryptoSweep v1.3.1"
git push origin v1.3.1
```

---

## 项目结构

```text
.
├── .github/workflows/              # ci.yml & release.yml（macos-15 + Node 24 Actions）
├── docs/
│   ├── i18n/                       # 13 份多语言 README（与主 README 共 14 种语言）
│   └── screenshots/                # README v1.3.0 脱敏截图（14 种语言 × popover / settings / about）
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + No Capture License (MITNC-1.1)
├── CHANGELOG.md                    # 版本更新日志
├── build.sh                        # 一键构建、图标拷贝、打包与 ad-hoc 签名
├── config.example.json             # 示例配置
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # 配置、XDG 路径、旧版迁移、地址簿、法币、熔断与依赖解绑
    ├── Crypto/                     # 纯 Swift 密码学与 BTC/ETH/TRON 交易编码签名
    ├── Resources/
    │   ├── bip39-english.txt       # BIP-39 英文词表
    │   └── Locales/                # 14 份主流语言独立语言包 JSON（零代码扩展）
    ├── Services/
    │   ├── Localization.swift      # 动态语言包加载、系统语种匹配与安全单遍占位符格式化
    │   ├── UpdateService.swift     # GitHub Release 检查、SHA-256/签名自检、原子替换与零残留清理
    │   ├── TxService.swift         # 统一交易构建、实时手续费/资源预估、安全费率计算与广播
    │   ├── MonitorEngine.swift     # 定时监测、Multicall3 回退、预检/熔断、冷钱包验证与批量转出
    │   ├── WalletGenerator.swift   # BIP-39 冷钱包生成与三重闭环验证（派生/验签/磁盘回读）
    │   ├── WalletResolver.swift    # 密钥推导与地址/参数校验
    │   ├── ExplorerURL.swift       # EVM 网络预设与区块浏览器链接构建
    │   ├── KeychainHelper.swift    # 可选 macOS 钥匙串存储
    │   ├── ConfigCrypto.swift      # 可选 PBKDF2-SHA512 + AES-256-GCM 整文件加密、Touch ID 解锁与存储元数据
    │   ├── CloudSyncService.swift  # iCloud Drive 加密配置同步、占位下载与多机冲突保护
    │   ├── Network.swift           # 全局域名限速、瞬时 DNS/网络重试与 [host] 上下文
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid 概览、合约查询与能量/带宽资源
    │   ├── PriceService.swift      # CoinGecko CNY/USD 双法币批量报价与缓存
    │   ├── TokenCatalog.swift      # 已校验主网 TRC20 / ERC20 代币目录
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # 日志读写、清空与导出
    ├── UI/
    │   ├── DesignSystem.swift      # 共享组件、统一表单控件体系、SurfaceCard、AllocationBar 与 MetricBar
    │   ├── PopoverView.swift       # 主面板、占比条、快捷键、拖拽排序与自动转账防呆提示
    │   ├── TransferWizardView.swift# 统一 4 步转出向导（诊断/选钱包或新建验证/确认/执行）
    │   ├── WalletDetailView.swift  # 详情页、TRON 能量进度条、完整地址与持仓占比
    │   ├── WalletEditorView.swift  # 卡片式添加/编辑钱包、智能识别、冷钱包新建验证与实时就绪检查
    │   ├── AddressLookupView.swift # 地址余额直查
    │   ├── SettingsView.swift      # 左右栏原生设置中心（通用/自动转账/节点/地址簿/加密同步/关于）
    │   ├── VaultSheets.swift       # 锁定解锁面板、启用/改密/关闭加密、iCloud 恢复与冲突解决弹窗
    │   ├── EventsView.swift        # 日志筛选、导出与清空
    │   ├── AboutView.swift         # 关于窗口、版本诊断信息与 MITNC-1.1 协议展示
    │   ├── AppMain.swift           # 菜单栏状态反馈、休眠唤醒刷新与失焦自动收起
    │   └── AppModel.swift          # 视图模型、配置监听与安全删库联动
    ├── CLI.swift                   # CLI 子命令实现
    ├── SelfTest.swift              # 970 项离线自检
    └── main.swift                  # 应用入口
```
