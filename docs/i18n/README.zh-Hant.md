# CryptoSweep

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=github-actions&logoColor=white)](../../.github/workflows/ci.yml)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-2EA44F)](#core-features)
[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](../../LICENSE)
[![Changelog](https://img.shields.io/badge/Changelog-v1.3.0-blue.svg)](../../CHANGELOG.md)

<p align="center">
  <a href="../../README.md">简体中文</a> ·
  <strong>繁體中文</strong> ·
  <a href="README.en.md">English</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="README.ko.md">한국어</a> ·
  <a href="README.es.md">Español</a> ·
  <a href="README.fr.md">Français</a><br />
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt-BR.md">Português (Brasil)</a> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.it.md">Italiano</a> ·
  <a href="README.vi.md">Tiếng Việt</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

輕量級、**零第三方相依套件**的純 Swift macOS 選單列加密錢包監控、資產查詢與安全自動轉帳工具。原生支援 macOS 13+（Apple Silicon `arm64`），提供 **BTC / ETH（及 Arbitrum / Base / Optimism / Polygon / BNB Chain 等 EVM 網路）/ TRON (TRC20)** 多鏈資產即時估值、精靈導引式安全轉出、達門檻自動轉帳、**14 種主流語言獨立語言包即時熱切換**、**GitHub 自動檢查更新與選用一鍵原子更新（零殘留清理舊版本）**，以及選用的 **AES-256-GCM 本機整檔加密與 iCloud Drive 密文同步**。完整變更紀錄請參閱 [更新日誌 (CHANGELOG.md)](../../CHANGELOG.md)。

---

## 介面預覽

<p align="center">
  <img src="../screenshots/popover.jpg" alt="CryptoSweep v1.3.0 選單列主面板" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="CryptoSweep v1.3.0 原生雙欄設定中心（14 種語言與更新設定）" width="49%" />
  <img src="../screenshots/about.jpg" alt="CryptoSweep v1.3.0 關於與 GitHub 版本更新" width="49%" />
</p>

> 以上皆為 `v1.3.0` 去識別化展示截圖（範例地址與展示資產）。主面板遵循原生 macOS 13+ 卡片視覺規範，頂部整合 iCloud 同步狀態、一鍵鎖定與新版本提醒，呈現總資產估值（CNY / USD）、多幣種持倉佔比條與自動轉帳開關；設定中心採用原生雙欄導覽版面，支援 14 種語言即時熱切換、橫向圖示分段控制項與內建 GitHub 一鍵更新。

---

<a id="core-features"></a>
## 核心功能

- **選單列常駐、狀態指示與失焦自動收合**
  - 常駐系統選單列（`LSUIElement`，無 Dock 圖示），可選擇顯示等寬精簡總市值（`¥1.2萬` / `$12.3k`），於查詢異常、達門檻或有待確認轉出時自動切換狀態圖示。
  - 點擊面板外部區域或切換應用程式時自動收合彈窗；開啟編輯、查詢、詳情、轉出精靈、設定等子視窗時維持展開，方便切換至其他應用程式複製地址或金鑰。
  - 主面板快速鍵：`⌘R` 重新整理、`⌘F` 查地址、`⌘N` 新增錢包、`⌘,` 設定、`⌘E` 事件日誌、`⌘Q` 結束。
- **智慧匯入與自動辨識鏈**
  - 單一輸入框貼上註記詞、擴充私鑰（`xprv`/`tprv`）、WIF、64 字元 hex 私鑰或公開地址，自動推導候選項目（支援 `⌘V` 與剪貼簿按鈕）。
  - 多鏈私鑰／註記詞會自動並行探測各鏈公開地址餘額，並依資產價值排序優選。
- **多幣種持倉探索與 Multicall3 加速**
  - 自動探索同地址下的主流 TRC20 / ERC20 代幣，並依 `(鏈, 地址, 合約)` 去重複彙總；ETH/EVM 在 Blockscout 無法使用時，自動透過 **Multicall3** 以單次 `eth_call` 批次查詢全部 9 種主網 ERC20 代幣。
  - 垃圾／空投或未識別代幣獨立歸類顯示，**不計入總市值且禁止轉出**。
- **統一 4 步驟安全轉出精靈與冷錢包三重閉環驗證**
  - **① 可轉性診斷與多幣種編排**：逐項列出可轉／不可轉幣種與原因，支援複選、全部轉出／指定金額及原生幣保底 Gas 留存；同時轉出代幣與原生幣時強制執行 **「先轉代幣 → 後轉原生幣」**，若轉空原生幣而留下代幣則發出燃料風險提醒。
  - **② 選擇已儲存收款錢包或建立驗證冷錢包**：優先列出同鏈「已驗證冷錢包」、已儲存錢包與常用地址簿（自動排除來源錢包本身）；若本機尚無已儲存收款錢包，直接導引建立並依序執行 **註記詞與私鑰獨立衍生校驗 → Secp256k1 離線簽章／驗簽／公鑰還原自檢 → 本機磁碟回讀還原校驗 → 鏈上唯讀連通性檢查（含 TRON 未啟用提醒）**，所有本機校驗通過後才允許轉入。
  - **③ 即時手續費與流向確認**：即時抓取每筆費率或 TRON 能量與頻寬估算，清楚顯示「轉出錢包 ↓ 收款錢包」流向、執行順序、預估手續費與預計實收金額。
  - **④ 循序執行與結果追蹤**：前置代幣轉帳失敗時自動跳過原生幣以保住 Gas，逐筆顯示 `txid`、一鍵複製與區塊瀏覽器直連。
- **達門檻自動轉帳（前置防呆＋鏈上燃料預檢＋失敗熔斷）**
  - 開啟前強制檢核就緒條件（私鑰存在、門檻 `> 0`、有效非自轉目標、防循環／鏈式互轉、`nativeGasReserve < threshold`）；設定尚未完成時直接攔截開關並導引至編輯頁補齊。
  - 收款冷錢包預設標記 `isVault = true` 禁止自動轉出；刪除被設為收款目標的本機錢包時，自動暫停相關依賴錢包的自動轉帳並清除其目標地址，防止誤轉至已刪除錢包。
  - 廣播前執行鏈上燃料預檢（例如 TRON 能量不足且 `fee_limit = 0`，或 TRX 不足以支付燃燒費時直接跳過，避免 `OUT_OF_ENERGY` 白白消耗 TRX）。
  - 支援 **全自動廣播／通知人工確認** 兩種策略（通知模式下達門檻僅發送通知並在卡片醒目顯示橘色「確認轉出」按鈕）、支援順帶轉出同地址已識別代幣（先代幣後原生幣）、支援原生幣保底 Gas 留存，以及 **連續失敗自動熔斷暫停**。
- **直接查詢任意地址餘額**
  - 一鍵查詢任意 BTC / ETH / TRON 公開地址全部持倉、單價與目前法幣總估值，支援「加入監測」與區塊瀏覽器直連；自動攔截誤貼的註記詞、私鑰與 `xprv`。
- **多語言獨立語言包（14 種主流語言＋跟隨系統，零程式碼擴充）**
  - 內建 **簡體中文 (`zh-Hans`)、繁體中文 (`zh-Hant`)、英文 (`en`)、日文 (`ja`)、韓文 (`ko`)、西班牙文 (`es`)、法文 (`fr`)、德文 (`de`)、巴西葡萄牙文 (`pt-BR`)、俄文 (`ru`)、義大利文 (`it`)、越南文 (`vi`)、土耳其文 (`tr`)、印尼文 (`id`)** 共 **14 份獨立 JSON 語言包**（位於 `Sources/CryptoSweep/Resources/Locales/`，每份皆含 1,339 條 1:1 完整 UI 與服務詞條），支援「跟隨系統」及於「設定 → 一般與監測」一鍵熱切換，選單列、彈窗、系統選單、地址查詢、智慧辨識、手續費估算、冷錢包校驗、錯誤訊息、桌面通知與鎖定畫面皆無須重啟即時生效。
  - 執行時期自動掃描 `Locales/*.json` 動態註冊語言選項，日後新增語系只需放入一個 `<lang>.json` 檔案（含 `code`、`name`、`englishName`、`strings`），完全無須修改任何 Swift 原始碼。
- **GitHub 自動檢查更新與選用一鍵乾淨更新**
  - 可於「設定 → 一般與監測」開啟／關閉啟動時自動檢查 GitHub Releases 新版本（12 小時冷卻，僅提示絕不靜默安裝），亦可於「設定 → 關於與更新」或主面板「新版本」標籤檢視更新日誌。
  - **選用一鍵「更新並重新啟動」**：嚴格限定僅允許官方 GitHub 網域，強制校驗 `SHA256SUMS.txt`，解壓縮後檢核 `CFBundleIdentifier`／SemVer 防降版／程式碼簽章／`arm64` 架構與執行檔啟動自檢；全數通過後原子替換 `.app`（失敗自動還原）並**立即刪除舊版本與暫存目錄**，同時於啟動時清掃異常中斷殘留檔案，確保本機零垃圾殘留。
- **多法幣、多 EVM 網路、選用加密同步與原生 macOS 統一介面**
  - 設定中心採用左側 6 欄導覽＋右側卡片詳情版面，支援切換 **CNY / USD**、一鍵帶入 **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** 預設 RPC 與 Chain ID、管理常用地址簿；全應用程式 10 個檢視畫面採用統一原生 macOS 控制項體系（橫向圖示分段器、焦點邊框輸入框、原生選單選擇器與自訂開關）。
  - 預設維持明文 `~/.config/cryptosweep/config.json`（便於測試與除錯），同時提供**選用**的 **AES-256-GCM 整檔加密**（Touch ID 解鎖＋閒置自動鎖定）、**iCloud Drive 密文雙向同步**（含多機衝突保護與防雙機並行重複自動轉帳守衛）及單錢包 macOS 金鑰圈儲存開關。
  - 內建全域依網域限速器 `HostRateLimiter`、唯讀請求瞬時 DNS／網路與 `429 / 5xx` 退避重試（附 `[host]` 錯誤前綴，**廣播交易絕不自動重試**）、啟動失敗 `30s` 快速自癒與 macOS 睡眠喚醒自動重新整理。

---

## 支援鏈與內建主網代幣目錄

| 鏈 | 原生資產 | 內建可定價代幣（已校驗主網合約） |
| --- | --- | --- |
| Bitcoin | `BTC`（P2PKH / P2SH-P2WPKH / P2WPKH，支援主網與測試網） | — |
| Ethereum & EVM | `ETH`（EIP-1559；支援 Arbitrum / Base / Optimism / Polygon / BNB Chain 等） | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> 可透過編輯錢包或設定檔為 ERC20 / TRC20 新增自訂合約。

---

## 安裝與建置

### 方式一：從 GitHub Releases 下載

前往 **Releases** 下載 `CryptoSweep-vX.Y.Z-macos-arm64.dmg` 或 `.zip`，拖放至 `/Applications`。

由於發佈版本採用 **ad-hoc 本機簽章**（未使用付費 Apple Developer 憑證公證），首次開啟若顯示「無法驗證開發者」，可執行：

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### 方式二：從原始碼建置

環境需求：macOS 13.0+、Xcode Command Line Tools（Swift 5.9+）。

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## 命令列（CLI）用法

| 命令 | 說明 |
| --- | --- |
| `cryptosweep` | 啟動選單列 GUI 應用程式 |
| `cryptosweep selftest` | 執行離線密碼學與核心邏輯自檢（**970 項**） |
| `cryptosweep lookup <地址>` | 直接查詢任意 BTC / ETH / TRON 公開地址持倉與目前法幣估值（含 Multicall3） |
| `cryptosweep check` | 以唯讀模式共用監測引擎查詢所有錢包多幣種餘額與去重複總估值 |
| `cryptosweep derive` | 校驗設定並印出各錢包推導地址 |
| `cryptosweep --tick` | 無介面執行一次監測輪詢（含自動轉帳判斷）後結束 |
| `cryptosweep --sweep <錢包ID>` | 無介面觸發指定錢包依已綁定目標轉出 |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | 產生新錢包（預設不顯示註記詞／私鑰） |

---

## 設定與預設頻率限制

設定檔預設位於 XDG 規範目錄（支援以 `XDG_CONFIG_HOME` 與 `CRYPTOSWEEP_CONFIG` 環境變數覆寫）：

```text
~/.config/cryptosweep/config.json   # 錢包與設定（預設明文，選用 AES-256-GCM 整檔加密）
~/.config/cryptosweep/storage.json  # 非敏感本機引導中繼資料（裝置 ID、加密／iCloud 同步／鎖定設定，依需求建立）
~/.config/cryptosweep/events.log    # 本機執行與轉帳事件日誌（不參與 iCloud 同步）
```

> 若新路徑尚無設定檔且偵測到舊版 `~/Library/Application Support/CryptoSweep/` 下的 `config.json` / `storage.json` / `events.log`，啟動時將自動以 `0600` 權限安全複製遷移（不會刪除舊檔案）。

| 設定項目 | 預設值 | 最小／範圍限制 | 說明 |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | 介面與 CLI 顯示法幣單位 |
| `settings.language` | `"system"` | `"system"` 或獨立語言包代碼 | 介面語言（內建 14 種主流語言獨立 JSON 包，可動態擴充） |
| `settings.autoCheckUpdates` | `true` | 布林值 | 啟動時自動檢查 GitHub 新版本（僅提示，不靜默安裝） |
| `settings.checkIntervalSeconds` | `120` 秒 | `60...3600` 秒 | 自動輪詢間隔；最低 60 秒以防公共節點限流 |
| `providers.priceCacheSeconds` | `120` 秒 | `60...600` 秒 | CoinGecko 報價快取時間 |
| 手動重新整理冷卻 | `15` 秒 | 固定下限 | 避免連續點擊重新整理觸發突發限流 |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | 達門檻自動廣播，或僅通知並醒目提示等待人工確認 |
| `settings.maxConsecutiveAutoTransferFailures` | `3` 次 | `1...10` 次 | 連續失敗達上限後自動熔斷暫停該錢包自動轉帳 |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | TRC20 合約呼叫總能量上限（含質押與燃燒，設為 0 將導致 TRC20 失敗；未啟用目標建議 ≥ 65,000,000） |
| `settings.useKeychainForSecrets` | `false` | 布林值 | 選用開啟 macOS 金鑰圈儲存敏感欄位 |
| `settings.sweepDryRun` | `false` | 布林值 | 建議測試階段於設定中開啟模擬模式 |

---

## 安全說明

- **預設本機明文儲存（選用整檔加密＋iCloud Drive 同步）**：註記詞與私鑰預設以明文 JSON 儲存於 `~/.config/cryptosweep/config.json`（目錄 `0700`、檔案 `O_CREAT | O_EXCL` ＋ `0600` 原子寫入）；**若使用 Git 管理 `~/.config` dotfiles，請務必將 `cryptosweep/` 加入 `.gitignore`。**
- **選用 AES-256-GCM 整檔加密**：於設定中一鍵啟用後，採用 `CommonCrypto` `PBKDF2-HMAC-SHA512`（600,000 輪＋32 位元組隨機鹽）與 `CryptoKit` `AES-256-GCM`（每次儲存重新產生 12 位元組隨機 Nonce＋AAD 繫結中繼資料）加密整個 `config.json`；支援 **Touch ID／系統驗證記憶解鎖**（註：ad-hoc 簽章版會將衍生金鑰存入本機登入金鑰圈並由 `LAContext` 於應用層門控，若追求最高隔離程度可不勾選記憶解鎖，每次手動輸入主密碼）、**閒置自動鎖定**與一鍵鎖定；CLI 支援終端機無回顯輸入密碼或透過 `CRYPTOSWEEP_PASSWORD_FILE` 環境變數解鎖。
- **選用 iCloud Drive 加密同步**：啟用本機加密後，可將密文信封（`config.enc.json`）同步至 `iCloud Drive/CryptoSweep/`（支援自訂資料夾），絕不同步任何明文；透過 `NSFileCoordinator` 處理 `.icloud` 預留位置下載與多機修訂版本衝突（自動備份衝突副本），且新 Mac 拉取其他裝置設定時預設暫停本機自動轉帳總開關，以防雙機並行重複轉出。
- **損毀設定檔保護**：設定檔解析失敗時不覆寫原檔，而是產生 `.corrupt-<時間戳記>.bak` 備份；已鎖定的加密檔案絕不會被誤判為損毀。
- **公開查詢安全**：地址餘額查詢與多鏈辨識僅向節點傳送公開地址，絕不上傳私鑰或註記詞。
- **不可逆風險**：區塊鏈轉帳一旦廣播便無法撤回；初次測試建議先開啟 `dry-run` 或切換為「通知人工確認」策略。

---

## CI 與自動發佈

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)：每次 push / PR 自動在 `macos-15` 上執行 `./build.sh`、簽章校驗與 `selftest`。
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml)：推送 `v*` 標籤或手動觸發時，自動寫入版本號、打包 `.dmg` / `.zip` / `SHA256SUMS.txt` 並發佈 GitHub Release。

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## 專案結構

```text
.
├── .github/workflows/              # ci.yml & release.yml（macos-15 + Node 24 Actions）
├── docs/
│   ├── i18n/                       # 13 份多語言 README（與主 README 共 14 種語言）
│   └── screenshots/                # README v1.3.0 去識別化截圖（popover.jpg / settings.jpg / about.jpg）
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # 版本更新日誌
├── build.sh                        # 一鍵建置、圖示複製、打包與 ad-hoc 簽章
├── config.example.json             # 範例設定檔
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # 設定模型、XDG 路徑、舊版遷移、常用地址簿、法幣、熔斷與依賴解綁
    ├── Crypto/                     # 純 Swift 密碼學與 BTC/ETH/TRON 交易編碼簽章
    ├── Resources/
    │   ├── bip39-english.txt       # BIP-39 英文詞表
    │   └── Locales/                # 14 份主流語言獨立語言包 JSON（零程式碼擴充）
    ├── Services/
    │   ├── Localization.swift      # 動態語言包載入、系統語系比對與安全單趟預留位置格式化
    │   ├── UpdateService.swift     # GitHub Release 檢查、SHA-256／簽章自檢、原子替換與零殘留清理
    │   ├── TxService.swift         # 統一交易建構、即時手續費／資源預估、安全費率計算與廣播
    │   ├── MonitorEngine.swift     # 定時監測、Multicall3 回退、預檢／熔斷、冷錢包驗證與批次轉出
    │   ├── WalletGenerator.swift   # BIP-39 冷錢包產生與三重閉環驗證（衍生／驗簽／磁碟回讀）
    │   ├── WalletResolver.swift    # 金鑰推導與地址／參數校驗
    │   ├── ExplorerURL.swift       # EVM 網路預設與區塊瀏覽器連結建構
    │   ├── KeychainHelper.swift    # 選用 macOS 金鑰圈儲存
    │   ├── ConfigCrypto.swift      # 選用 PBKDF2-SHA512 + AES-256-GCM 整檔加密、Touch ID 解鎖與儲存中繼資料
    │   ├── CloudSyncService.swift  # iCloud Drive 加密設定同步、預留位置下載與多機衝突保護
    │   ├── Network.swift           # 全域網域限速、瞬時 DNS／網路重試與 [host] 上下文
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid 概覽、合約查詢與能量／頻寬資源
    │   ├── PriceService.swift      # CoinGecko CNY/USD 雙法幣批次報價與快取
    │   ├── TokenCatalog.swift      # 已校驗主網 TRC20 / ERC20 代幣目錄
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # 日誌讀寫、清除與匯出
    ├── UI/
    │   ├── DesignSystem.swift      # 共用元件、統一表單控制項體系、SurfaceCard、AllocationBar 與 MetricBar
    │   ├── PopoverView.swift       # 主面板、佔比條、快速鍵、拖曳排序與自動轉帳防呆提示
    │   ├── TransferWizardView.swift# 統一 4 步驟轉出精靈（診斷／選錢包或新建驗證／確認／執行）
    │   ├── WalletDetailView.swift  # 詳情頁、TRON 能量進度條、完整地址與持倉佔比
    │   ├── WalletEditorView.swift  # 卡片式新增／編輯錢包、智慧辨識、冷錢包新建驗證與即時就緒檢查
    │   ├── AddressLookupView.swift # 地址餘額直查
    │   ├── SettingsView.swift      # 左右雙欄原生設定中心（一般／自動轉帳／節點／地址簿／加密同步／關於）
    │   ├── VaultSheets.swift       # 鎖定解鎖面板、啟用／變更密碼／停用加密、iCloud 還原與衝突解決彈窗
    │   ├── EventsView.swift        # 日誌篩選、匯出與清除
    │   ├── AboutView.swift         # 關於視窗、版本診斷資訊與 MITNC-1.0 授權條款展示
    │   ├── AppMain.swift           # 選單列狀態回饋、睡眠喚醒重新整理與失焦自動收合
    │   └── AppModel.swift          # 檢視模型、設定監聽與安全刪除聯動
    ├── CLI.swift                   # CLI 子命令實作
    ├── SelfTest.swift              # 970 項離線自檢
    └── main.swift                  # 應用程式進入點
```
