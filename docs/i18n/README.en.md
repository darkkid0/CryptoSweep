# CryptoSweep

[![macOS 13+](https://img.shields.io/badge/macOS-13.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 5.9+](https://img.shields.io/badge/Swift-5.9%2B-F05138?logo=swift&logoColor=white)](https://swift.org/)
[![CI](https://img.shields.io/badge/CI-GitHub%20Actions-2088FF?logo=github-actions&logoColor=white)](../../.github/workflows/ci.yml)
[![Zero Dependencies](https://img.shields.io/badge/dependencies-0-2EA44F)](#core-features)
[![License: MITNC-1.0](https://img.shields.io/badge/License-MITNC--1.0-red.svg)](../../LICENSE)
[![Changelog](https://img.shields.io/badge/Changelog-v1.3.0-blue.svg)](../../CHANGELOG.md)

<p align="center">
  <a href="../../README.md">简体中文</a> ·
  <a href="README.zh-Hant.md">繁體中文</a> ·
  <strong>English</strong> ·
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

A lightweight, **zero-dependency**, pure-Swift macOS menu bar app for crypto wallet monitoring, address balance lookup, and secure automated sweeping. Built natively for macOS 13+ (Apple Silicon `arm64`), it supports real-time multi-chain portfolio valuation across **BTC / ETH (and EVM networks including Arbitrum, Base, Optimism, Polygon, and BNB Chain) / TRON (TRC20)**, wizard-guided secure transfers, threshold-triggered auto-transfers, **instant hot-switching across 14 standalone language packs**, **automatic GitHub update checks with optional one-click atomic updates (zero leftover cleanup of previous versions)**, and optional **AES-256-GCM full-file local encryption with iCloud Drive encrypted sync**. See the full release history in [Changelog (CHANGELOG.md)](../../CHANGELOG.md).

---

## Screenshots

<p align="center">
  <img src="../screenshots/popover.jpg" alt="CryptoSweep v1.3.0 Menu Bar Popover" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="CryptoSweep v1.3.0 Native Two-Column Settings (14 Languages & Updates)" width="49%" />
  <img src="../screenshots/about.jpg" alt="CryptoSweep v1.3.0 About & GitHub Updates" width="49%" />
</p>

> All screenshots above are anonymized `v1.3.0` demos (sample addresses and demo balances). The main popover follows native macOS 13+ card design guidelines, featuring iCloud sync status, one-click lock, and new-release alerts at the top alongside total portfolio valuation (CNY / USD), a multi-asset allocation bar, and the auto-transfer master switch. The Settings window uses a native two-column sidebar layout with instant 14-language hot-switching, horizontal icon segmented controls, and built-in one-click GitHub updates.

---

<a id="core-features"></a>
## Core Features

- **Menu Bar Resident, Status Indicators & Auto-Dismiss on Focus Loss**
  - Lives unobtrusively in the system menu bar (`LSUIElement`, no Dock icon), with an optional monospaced compact portfolio total (`¥12.3k` / `$12.3k`) and dynamic status icons for errors, threshold hits, or transfers awaiting confirmation.
  - Automatically dismisses when clicking outside the popover or switching apps, while staying open whenever a child window or sheet (editor, lookup, details, transfer wizard, settings) is active so you can freely switch apps to copy addresses or keys.
  - Main popover shortcuts: `⌘R` refresh, `⌘F` lookup address, `⌘N` add wallet, `⌘,` settings, `⌘E` event log, `⌘Q` quit.
- **Smart Import & Automatic Chain Detection**
  - Paste a mnemonic phrase, extended private key (`xprv`/`tprv`), WIF, 64-character hex private key, or public address into a single field to automatically derive candidates (supports `⌘V` and a clipboard button).
  - For multi-chain private keys and mnemonics, concurrently probes public-address balances across supported chains and ranks candidates by value.
- **Multi-Token Discovery & Multicall3 Acceleration**
  - Automatically discovers major TRC20 / ERC20 tokens under the same address and aggregates deduplicated totals by `(chain, address, contract)`. On ETH/EVM, automatically falls back to **Multicall3** to batch-query all 9 mainnet ERC20 tokens in a single `eth_call` whenever Blockscout is unavailable.
  - Spam/airdrop and unrecognized tokens are isolated into a separate section, **excluded from total portfolio value and blocked from transfer**.
- **Unified 4-Step Secure Transfer Wizard & Triple Closed-Loop Cold Vault Verification**
  - **Step 1 - Transferability Diagnostics & Multi-Asset Orchestration**: Lists transferable and non-transferable assets with reasons, supporting multi-select, transfer-all or custom amounts, and native gas reserve. When sending both tokens and native coins together, enforces **"Tokens first -> Native coin last"**, and warns of gas-starvation risk if emptying native coins while tokens remain.
  - **Step 2 - Choose a Saved Destination or Create & Verify a Cold Vault**: Prioritizes same-chain Verified Vaults, saved wallets, and Address Book entries (automatically excluding the source wallet). If no saved destination exists locally, guides you through creating a new vault and runs **independent mnemonic/private-key derivation verification -> offline Secp256k1 sign/verify/public-key recovery self-test -> local disk read-back restoration check -> read-only on-chain connectivity check (including TRON unactivated account notice)**. Funds can only be sent after all local checks pass.
  - **Step 3 - Real-Time Fees & Direction Confirmation**: Fetches live fee rates or TRON Energy/Bandwidth estimates and clearly displays the "Source Wallet ↓ Destination Wallet" flow, execution order, estimated fees, and expected net received amount.
  - **Step 4 - Sequential Execution & Result Tracking**: Automatically skips the native-coin leg if a preceding token transfer fails so gas is preserved; displays each `txid` with one-click copy and block explorer links.
- **Threshold-Based Auto-Transfer (Pre-Flight Guardrails + On-Chain Fuel Check + Circuit Breaker)**
  - Enforces readiness checks before enabling (private key present, threshold `> 0`, valid non-self target, anti-cycle/chaining validation, `nativeGasReserve < threshold`); incomplete wallets are blocked at the toggle and guided straight to the editor.
  - Cold vaults default to `isVault = true` so they can never auto-transfer outward. Deleting a local wallet referenced as an auto-transfer destination automatically pauses dependent wallets and clears their target address to prevent sending funds to a deleted wallet.
  - Performs an on-chain fuel pre-check before broadcasting (for example, skipping TRON TRC20 transfers when Energy is insufficient and `fee_limit = 0` or TRX is insufficient to cover burn fees, preventing wasted TRX on `OUT_OF_ENERGY`).
  - Supports both **Auto Broadcast** and **Notify & Confirm** policies (in notify mode, threshold hits send a notification and highlight an orange "Confirm Send" button on the wallet card), optional sweeping of recognized tokens at the same address (tokens first, native coin last), native gas reserve retention, and an **automatic consecutive-failure circuit breaker**.
- **Direct Balance Lookup for Any Address**
  - Instantly inspect all holdings, unit prices, and current fiat valuation for any public BTC / ETH / TRON address, with one-click "Add to Monitor" and block explorer links; automatically blocks accidentally pasted mnemonics, private keys, and `xprv` strings.
- **Standalone Multi-Language Packs (14 Major Languages + Follow System, Zero-Code Extensibility)**
  - Ships with **14 standalone JSON locale packs** for **Simplified Chinese (`zh-Hans`), Traditional Chinese (`zh-Hant`), English (`en`), Japanese (`ja`), Korean (`ko`), Spanish (`es`), French (`fr`), German (`de`), Brazilian Portuguese (`pt-BR`), Russian (`ru`), Italian (`it`), Vietnamese (`vi`), Turkish (`tr`), and Indonesian (`id`)** under `Sources/CryptoSweep/Resources/Locales/` (each containing 1,339 1:1 complete UI and service strings). Supports "Follow System" and instant hot-switching in **Settings → General**, updating the menu bar, popover, system menus, address lookup, smart detection, fee estimates, vault verification, error messages, notifications, and lock screen immediately without restarting.
  - Dynamically scans `Locales/*.json` at runtime to register available languages. Adding a new language only requires dropping in a `<lang>.json` file (with `code`, `name`, `englishName`, and `strings`)—no Swift code changes required.
- **Automatic GitHub Update Checks & Optional Clean One-Click Update**
  - Toggle automatic startup checks for new GitHub Releases in **Settings → General** (12-hour cooldown; notify-only, never silently installed), and inspect release notes in **Settings → About & Updates** or from the main popover's new-version badge.
  - **Optional One-Click "Update & Relaunch"**: Strictly restricted to official GitHub domains, mandates `SHA256SUMS.txt` verification, and after extraction validates `CFBundleIdentifier`, SemVer anti-downgrade, code signature, `arm64` architecture, and a binary smoke test. Once all checks pass, atomically replaces `.app` (with automatic rollback on failure) and **immediately deletes the previous version and temporary directories**—plus sweeps any interrupted leftovers on launch so zero junk remains on disk.
- **Multi-Fiat, Multi-EVM Networks, Optional Encrypted Sync & Unified Native macOS UI**
  - Settings adopts a 6-tab sidebar with detail cards on the right, offering **CNY / USD** switching, one-click RPC and Chain ID presets for **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain**, and Address Book management. All 10 views share a cohesive native macOS control kit (horizontal icon segmented controls, focus-ringed text fields, native menu pickers, and custom toggles).
  - Keeps `~/.config/cryptosweep/config.json` in plaintext by default (for straightforward testing and troubleshooting), while offering **optional** **AES-256-GCM full-file encryption** (Touch ID unlock + idle auto-lock), **bidirectional iCloud Drive encrypted sync** (with multi-Mac conflict protection and a concurrent auto-transfer guard), and a per-wallet macOS Keychain storage option.
  - Includes a global per-host rate limiter (`HostRateLimiter`), backoff retries on transient DNS/network errors and `429 / 5xx` for read-only calls (tagged with a `[host]` error prefix; **transaction broadcasts are never auto-retried**), `30s` fast self-healing after startup failures, and automatic refresh upon macOS sleep/wake.

---

## Supported Chains & Built-in Mainnet Token Catalog

| Chain | Native Asset | Built-in Priced Tokens (Verified Mainnet Contracts) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH; Mainnet & Testnet) | — |
| Ethereum & EVM | `ETH` (EIP-1559; supports Arbitrum / Base / Optimism / Polygon / BNB Chain, etc.) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Custom ERC20 / TRC20 token contracts can be added via the wallet editor or configuration file.

---

## Installation & Building

### Option 1: Download from GitHub Releases

Download `CryptoSweep-vX.Y.Z-macos-arm64.dmg` or `.zip` from **Releases** and copy `CryptoSweep.app` into `/Applications`.

Because release builds use **local ad-hoc signing** (not notarized with a paid Apple Developer certificate), if macOS reports an unverified developer on first launch, run:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Option 2: Build from Source

Requirements: macOS 13.0+ and Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Command-Line (CLI) Usage

| Command | Description |
| --- | --- |
| `cryptosweep` | Launch the menu bar GUI app |
| `cryptosweep selftest` | Run offline cryptography and core-logic self-tests (**970 checks**) |
| `cryptosweep lookup <address>` | Query all holdings and current fiat valuation for any public BTC / ETH / TRON address (with Multicall3) |
| `cryptosweep check` | Run the monitoring engine in read-only mode to display multi-token balances and deduplicated total value for all wallets |
| `cryptosweep derive` | Validate configuration and print derived addresses for all wallets |
| `cryptosweep --tick` | Execute one headless monitoring poll (including auto-transfer evaluation) and exit |
| `cryptosweep --sweep <wallet-id>` | Trigger a headless transfer for the specified wallet to its configured target |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Generate a new wallet (mnemonics/private keys are hidden by default) |

---

## Configuration & Default Rate Limits

Configuration files live in the XDG directory by default (overridable via `XDG_CONFIG_HOME` and `CRYPTOSWEEP_CONFIG`):

```text
~/.config/cryptosweep/config.json   # Wallets & settings (plaintext by default; optional AES-256-GCM full-file encryption)
~/.config/cryptosweep/storage.json  # Non-sensitive local bootstrap metadata (device ID, encryption/iCloud sync/lock settings, created on demand)
~/.config/cryptosweep/events.log    # Local runtime and transfer event log (excluded from iCloud sync)
```

> If no config exists at the XDG path and legacy `config.json` / `storage.json` / `events.log` files are detected under `~/Library/Application Support/CryptoSweep/`, CryptoSweep securely copies and migrates them with `0600` permissions on startup without deleting the legacy files.

| Setting | Default | Min / Allowed Range | Description |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Fiat display currency for the UI and CLI |
| `settings.language` | `"system"` | `"system"` or locale pack code | Display language (14 built-in standalone JSON packs, dynamically extensible) |
| `settings.autoCheckUpdates` | `true` | Boolean | Automatically check GitHub for new releases on launch (notify-only, never silent) |
| `settings.checkIntervalSeconds` | `120` s | `60...3600` s | Automatic polling interval; 60 s floor prevents public node throttling |
| `providers.priceCacheSeconds` | `120` s | `60...600` s | CoinGecko quote cache duration |
| Manual refresh cooldown | `15` s | Fixed floor | Prevents burst rate-limiting from rapid manual clicks |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Auto-broadcast when threshold is met, or notify and highlight for manual confirmation |
| `settings.maxConsecutiveAutoTransferFailures` | `3` | `1...10` | Consecutive failures before the circuit breaker pauses auto-transfer for that wallet |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Total TRC20 contract energy cap (staked + burned; `0` fails TRC20 calls; `≥ 65,000,000` recommended for unactivated targets) |
| `settings.useKeychainForSecrets` | `false` | Boolean | Optionally store sensitive per-wallet fields in macOS Keychain |
| `settings.sweepDryRun` | `false` | Boolean | Recommended during initial testing to simulate transfers without broadcasting |

---

## Security Notes

- **Plaintext Local Storage by Default (Optional Full-File Encryption + iCloud Drive Sync)**: Mnemonics and private keys are stored by default as plaintext JSON in `~/.config/cryptosweep/config.json` (directory `0700`, atomic file creation with `O_CREAT | O_EXCL` and `0600`). **If you track `~/.config` dotfiles in Git, make sure to add `cryptosweep/` to `.gitignore`.**
- **Optional AES-256-GCM Full-File Encryption**: Enable with one click in Settings to encrypt the entire `config.json` using `CommonCrypto` `PBKDF2-HMAC-SHA512` (600,000 iterations + 32-byte random salt) and `CryptoKit` `AES-256-GCM` (fresh 12-byte random Nonce per save + AAD-bound metadata). Supports **Touch ID / system authentication remembered unlock** (note: ad-hoc signed builds store the derived key in the login Keychain gated at the app layer by `LAContext`; for maximum isolation, leave remembered unlock unchecked and enter your master password manually each time), **idle auto-lock**, and one-click lock. The CLI supports echo-free terminal password prompts or the `CRYPTOSWEEP_PASSWORD_FILE` environment variable.
- **Optional iCloud Drive Encrypted Sync**: Once local encryption is enabled, you can sync the encrypted envelope (`config.enc.json`) to `iCloud Drive/CryptoSweep/` (custom folder supported)—plaintext syncing is strictly refused. Uses `NSFileCoordinator` to handle `.icloud` placeholder downloads and multi-device revision conflicts (automatically saving conflict backups), and pauses the local auto-transfer master switch whenever a new Mac pulls another device's config to prevent concurrent duplicate transfers.
- **Corrupt Config Protection**: If config parsing fails, the original file is never overwritten; a `.corrupt-<timestamp>.bak` backup is created instead. Locked encrypted files are never misclassified as corrupted.
- **Public Lookup Safety**: Address balance lookups and multi-chain detection transmit only public addresses to nodes—never private keys or mnemonics.
- **Irreversibility Warning**: Broadcast blockchain transactions cannot be reversed. For first-time testing, enable `dry-run` mode or switch to the "Notify & Confirm" policy.

---

## CI & Automated Releases

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): Automatically runs `./build.sh`, signature verification, and `selftest` on `macos-15` for every push and pull request.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): Triggered on pushing a `v*` tag or manually via workflow dispatch; injects the version number, packages `.dmg` / `.zip` / `SHA256SUMS.txt`, and publishes a GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Project Structure

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 localized READMEs (14 languages total with root README)
│   └── screenshots/                # Anonymized v1.3.0 README screenshots (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # Release changelog
├── build.sh                        # One-click build, icon bundling, packaging & ad-hoc signing
├── config.example.json             # Example configuration
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Config model, XDG paths, legacy migration, Address Book, fiat, circuit breaker & target unbinding
    ├── Crypto/                     # Pure-Swift cryptography & BTC/ETH/TRON transaction encoding and signing
    ├── Resources/
    │   ├── bip39-english.txt       # BIP-39 English wordlist
    │   └── Locales/                # 14 standalone JSON locale packs (zero-code extensibility)
    ├── Services/
    │   ├── Localization.swift      # Dynamic locale loader, system-locale matching & safe single-pass placeholder formatting
    │   ├── UpdateService.swift     # GitHub Release checker, SHA-256/signature smoke test, atomic swap & zero-leftover cleanup
    │   ├── TxService.swift         # Unified transaction builder, live fee/resource estimation, safe fee calculation & broadcast
    │   ├── MonitorEngine.swift     # Scheduled polling, Multicall3 fallback, pre-checks/circuit breaker, vault verification & batch sweeping
    │   ├── WalletGenerator.swift   # BIP-39 cold vault generation & triple closed-loop verification (derivation/signing/disk read-back)
    │   ├── WalletResolver.swift    # Key derivation & address/parameter validation
    │   ├── ExplorerURL.swift       # EVM network presets & block explorer URL builder
    │   ├── KeychainHelper.swift    # Optional macOS Keychain secret storage
    │   ├── ConfigCrypto.swift      # Optional PBKDF2-SHA512 + AES-256-GCM full-file encryption, Touch ID unlock & storage metadata
    │   ├── CloudSyncService.swift  # iCloud Drive encrypted config sync, placeholder downloads & multi-device conflict guard
    │   ├── Network.swift           # Global per-host rate limiter, transient DNS/network retries & [host] context
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid overview, contract queries & Energy/Bandwidth resources
    │   ├── PriceService.swift      # CoinGecko CNY/USD dual-fiat batch quotes & caching
    │   ├── TokenCatalog.swift      # Verified mainnet TRC20 / ERC20 token catalog
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Event log reading, clearing & export
    ├── UI/
    │   ├── DesignSystem.swift      # Shared components, unified native form controls, SurfaceCard, AllocationBar & MetricBar
    │   ├── PopoverView.swift       # Main popover, allocation bar, shortcuts, drag-and-drop sorting & auto-transfer guardrails
    │   ├── TransferWizardView.swift# Unified 4-step transfer wizard (diagnostics / destination or new vault / confirmation / execution)
    │   ├── WalletDetailView.swift  # Wallet details, TRON Energy progress bar, full address & holding allocation
    │   ├── WalletEditorView.swift  # Card-based add/edit wallet, smart detection, cold vault creation/verification & live readiness check
    │   ├── AddressLookupView.swift # Direct address balance lookup
    │   ├── SettingsView.swift      # Native two-column Settings (General / Auto-Transfer / Nodes / Address Book / Encryption & Sync / About)
    │   ├── VaultSheets.swift       # Lock/unlock sheet, enable/change/disable encryption, iCloud restore & conflict resolution sheets
    │   ├── EventsView.swift        # Event log filtering, export & clearing
    │   ├── AboutView.swift         # About window, version diagnostics & MITNC-1.0 license display
    │   ├── AppMain.swift           # Menu bar status feedback, sleep/wake refresh & auto-dismiss on focus loss
    │   └── AppModel.swift          # View model, config observer & safe wallet-deletion linkage
    ├── CLI.swift                   # CLI subcommand implementations
    ├── SelfTest.swift              # 970 offline self-tests
    └── main.swift                  # Application entry point
```
