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
  <a href="README.en.md">English</a> ·
  <strong>日本語</strong> ·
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

軽量かつ**サードパーティ依存ゼロ**の純粋な Swift 製 macOS メニューバー暗号資産ウォレット監視・残高照会・安全な自動送金ツールです。macOS 13+（Apple Silicon `arm64`）にネイティブ対応し、**BTC / ETH（Arbitrum / Base / Optimism / Polygon / BNB Chain などの EVM を含む）/ TRON (TRC20)** のマルチチェーンリアルタイム資産評価、ウィザード形式の安全な送金、閾値到達時の自動送金、**14 言語の独立言語パックによる即時ホット切り替え**、**GitHub の自動アップデート確認と任意のワンクリック原子更新（旧バージョンの残留ファイルゼロ）**、さらに任意の **AES-256-GCM ローカル設定ファイル全体暗号化および iCloud Drive 暗号化同期**を備えています。詳細な変更履歴は [変更履歴 (CHANGELOG.md)](../../CHANGELOG.md) をご覧ください。

---

## 画面プレビュー

<p align="center">
  <img src="../screenshots/popover.jpg" alt="CryptoSweep v1.3.0 メニューバーのメインポップオーバー" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="CryptoSweep v1.3.0 ネイティブ2カラム設定画面（14言語とアップデート設定）" width="49%" />
  <img src="../screenshots/about.jpg" alt="CryptoSweep v1.3.0 情報と GitHub バージョンアップデート" width="49%" />
</p>

> 上記はいずれも `v1.3.0` のマスク済みデモ画面です（サンプルアドレスおよびデモ資産）。メインパネルは macOS 13+ ネイティブのカードデザインに準拠し、上部に iCloud 同期状態・ワンクリックロック・新バージョン通知を集約し、総資産評価額（CNY / USD）、マルチトークン構成比バー、自動送金スイッチを表示します。設定画面はネイティブ 2 カラムのサイドバー構成を採用し、14 言語の即時ホット切り替え、横並びアイコンのセグメントコントロール、内蔵 GitHub ワンクリックアップデートに対応しています。

---

<a id="core-features"></a>
## 主な機能

- **メニューバー常駐・ステータス表示・フォーカス喪失時の自動クローズ**
  - システムメニューバーに常駐し（`LSUIElement`、Dock アイコン非表示）、等幅のコンパクトな総評価額表示（`¥1.2万` / `$12.3k`）を選択可能。取得エラー、閾値到達、確認待ち送金がある場合はステータスアイコンを自動切り替えします。
  - パネル外をクリックするか他アプリへ切り替えると自動で閉じますが、編集・照会・詳細・送金ウィザード・設定などの子ウィンドウを開いている間は表示を維持するため、他アプリからアドレスや鍵をコピーする作業もスムーズです。
  - メインパネルのショートカット：`⌘R` 更新、`⌘F` アドレス照会、`⌘N` ウォレット追加、`⌘,` 設定、`⌘E` イベントログ、`⌘Q` 終了。
- **スマートインポート＆チェーン自動判別**
  - 単一の入力欄にニーモニック、拡張秘密鍵（`xprv`/`tprv`）、WIF、64 桁の hex 秘密鍵、または公開アドレスを貼り付けるだけで候補を自動導出します（`⌘V` およびペーストボタン対応）。
  - マルチチェーン対応の秘密鍵／ニーモニックでは各チェーンの公開アドレス残高を並列プローブし、評価額の高い順に優先表示します。
- **マルチトークン自動検出＆ Multicall3 高速化**
  - 同一アドレス配下の主要 TRC20 / ERC20 トークンを自動検出し、`(チェーン, アドレス, コントラクト)` 単位で重複排除して集計します。ETH/EVM では Blockscout が利用不可の場合、自動的に **Multicall3** へフォールバックし、単一の `eth_call` でメインネット主要 9 ERC20 トークンを一括照会します。
  - スパム／エアドロップや未認識トークンは別枠で表示し、**総資産評価額には含めず送金も禁止**します。
- **統合 4 ステップ安全送金ウィザード＆コールドウォレット三重クローズドループ検証**
  - **① 送金可否診断とマルチアセット編成**：送金可能／不可な資産と理由を一覧表示し、複数選択、全額送金／金額指定、ネイティブガス留保に対応。トークンとネイティブ通貨を同時送金する際は **「トークンを先に送金 → ネイティブ通貨を後に送金」** を強制し、トークンを残したままネイティブ通貨を空にする場合はガス不足リスクを警告します。
  - **② 保存済み受取ウォレットの選択または新規コールドウォレット検証**：同一チェーンの「検証済み保管庫」、保存済みウォレット、アドレス帳を優先表示します（送金元ウォレット自身は自動除外）。ローカルに保存済み受取先がない場合は新規作成をガイドし、**ニーモニック／秘密鍵の独立導出チェック → Secp256k1 オフライン署名・検証・公開鍵復元セルフチェック → ローカルディスク再読込による復元チェック → オンチェーン読み取り専用疎通確認（TRON 未有効化注意を含む）**を順に実行し、すべてのローカル検証に合格した場合のみ入金を許可します。
  - **③ リアルタイム手数料と送金方向の確認**：各取引のリアルタイム手数料率または TRON エネルギー／帯域幅を取得し、「送金元ウォレット ↓ 受取ウォレット」の流れ、実行順序、予想手数料、受取見込み額を明示します。
  - **④ 順次実行と結果トラッキング**：先行トークン送金が失敗した場合はガス温存のためネイティブ通貨送金を自動スキップし、取引ごとの `txid` 表示・コピー・ブロックエクスプローラー直リンクを提供します。
- **閾値による自動送金（事前ガード＋オンチェーン燃料チェック＋連続失敗自動停止）**
  - 有効化前に準備条件（秘密鍵の有無、閾値 `> 0`、自己送金でない有効な宛先、循環／チェーン送金の防止、`nativeGasReserve < threshold`）を強制検証します。未設定のウォレットではトグルをブロックし、編集画面へ案内します。
  - 受取コールドウォレットは既定で `isVault = true` とマークされ、自動送金元になりません。自動送金先として参照されているローカルウォレットを削除すると、依存元の自動送金を自動一時停止し宛先をクリアして、削除済みウォレットへの誤送金を防ぎます。
  - ブロードキャスト前にオンチェーンの燃料事前チェックを実施します（例：TRON でエネルギー不足かつ `fee_limit = 0`、または燃焼手数料分の TRX が不足している場合は即スキップし、`OUT_OF_ENERGY` による TRX の無駄な消費を防止）。
  - **自動ブロードキャスト／通知後に確認** の 2 ポリシーに対応（通知モードでは閾値到達時に通知を送り、ウォレットカードにオレンジ色の「送金を確認」ボタンを強調表示）。同一アドレスの認識済みトークンの一括掃き出し（トークン先・ネイティブ後）、ネイティブガス留保、さらに **連続失敗時の自動停止（サーキットブレーカー）** に対応します。
- **任意アドレスの残高を直接照会**
  - 任意の BTC / ETH / TRON 公開アドレスの全保有資産・単価・現在の法定通貨評価額をワンクリックで照会でき、「監視に追加」やエクスプローラー表示にも対応。誤って貼り付けたニーモニック・秘密鍵・`xprv` は自動ブロックします。
- **多言語独立言語パック（主要 14 言語＋システムに従う、コード変更なしで拡張可能）**
  - **簡体字中国語 (`zh-Hans`)、繁体字中国語 (`zh-Hant`)、英語 (`en`)、日本語 (`ja`)、韓国語 (`ko`)、スペイン語 (`es`)、フランス語 (`fr`)、ドイツ語 (`de`)、ポルトガル語（ブラジル）(`pt-BR`)、ロシア語 (`ru`)、イタリア語 (`it`)、ベトナム語 (`vi`)、トルコ語 (`tr`)、インドネシア語 (`id`)** の **計 14 種の独立 JSON 言語パック**（`Sources/CryptoSweep/Resources/Locales/` に配置、各ファイル 1,339 項目の完全な 1:1 UI・サービス文言）を内蔵。「システムに従う」および「設定 → 一般・監視」からのワンクリックホット切り替えに対応し、メニューバー・ポップオーバー・システムメニュー・アドレス照会・スマート判別・手数料見積り・コールドウォレット検証・エラーメッセージ・デスクトップ通知・ロック画面まで再起動不要で即座に反映されます。
  - 起動時に `Locales/*.json` を自動スキャンして言語選択肢を動的登録するため、新しい言語を追加する際も `<lang>.json`（`code`・`name`・`englishName`・`strings` を含む）を配置するだけでよく、Swift ソースコードの変更は不要です。
- **GitHub 自動アップデート確認＆任意のクリーンなワンクリック更新**
  - 「設定 → 一般・監視」から起動時の GitHub Releases 自動確認をオン／オフ可能（12 時間クールダウン、通知のみで無断インストールは一切行いません）。「設定 → 情報・更新」やメインパネルの新バージョンバッジから変更内容を確認できます。
  - **任意のワンクリック「更新して再起動」**：公式 GitHub ドメインのみに厳格制限し、`SHA256SUMS.txt` 検証を必須化。展開後も `CFBundleIdentifier`・SemVer ダウングレード防止・コード署名・`arm64` アーキテクチャ・バイナリ動作確認をすべて検証したうえで `.app` を原子的に置換し（失敗時は自動ロールバック）、**旧バージョンと一時ディレクトリを即座に削除**します。起動時にも異常終了時の残留物を自動清掃し、マシンにゴミを残しません。
- **複数法定通貨・マルチ EVM ネットワーク・任意の暗号化同期＆統一された macOS ネイティブ UI**
  - 設定画面は左 6 タブのナビゲーション＋右カード詳細レイアウトを採用し、**CNY / USD** の切り替え、**Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** の RPC／Chain ID ワンクリックプリセット、アドレス帳管理に対応。全 10 画面で統一された macOS ネイティブコントロール体系（横並びアイコンセグメント、フォーカス枠付き入力欄、ネイティブメニューピッカー、カスタムスイッチ）を採用しています。
  - 既定では平文の `~/.config/cryptosweep/config.json`（テストや切り分けに便利）を維持しつつ、任意の **AES-256-GCM 設定ファイル全体暗号化**（Touch ID ロック解除＋アイドル自動ロック）、**iCloud Drive 暗号化双方向同期**（複数 Mac 競合保護および二重自動送金防止ガード付き）、およびウォレットごとの macOS キーチェーン保存トグルを提供します。
  - グローバルなホスト単位レート制限 `HostRateLimiter`、読み取り専用リクエストの一時的な DNS／ネットワーク障害および `429 / 5xx` に対するバックオフ再試行（`[host]` エラー接頭辞付き、**送金ブロードキャストは絶対に自動再試行しない**）、起動時エラーからの `30s` 高速自己復旧、macOS スリープ復帰時の自動更新を備えています。

---

## 対応チェーンと内蔵メインネットトークン一覧

| チェーン | ネイティブ資産 | 内蔵価格対応トークン（検証済みメインネットコントラクト） |
| --- | --- | --- |
| Bitcoin | `BTC`（P2PKH / P2SH-P2WPKH / P2WPKH、メインネット＆テストネット対応） | — |
| Ethereum & EVM | `ETH`（EIP-1559；Arbitrum / Base / Optimism / Polygon / BNB Chain など対応） | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> ウォレット編集画面または設定ファイルから、ERC20 / TRC20 のカスタムコントラクトを追加できます。

---

## インストールとビルド

### 方法 1：GitHub Releases からダウンロード

**Releases** から `CryptoSweep-vX.Y.Z-macos-arm64.dmg` または `.zip` をダウンロードし、`/Applications` へ配置します。

リリースパッケージは **ad-hoc ローカル署名**（有料の Apple Developer 証明書による公証なし）を使用しているため、初回起動時に「開発元を検証できないため開けません」と表示された場合は以下を実行してください。

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### 方法 2：ソースコードからビルド

動作要件：macOS 13.0+、Xcode Command Line Tools（Swift 5.9+）。

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## コマンドライン（CLI）の使い方

| コマンド | 説明 |
| --- | --- |
| `cryptosweep` | メニューバー GUI アプリを起動 |
| `cryptosweep selftest` | オフライン暗号処理とコアロジックのセルフテストを実行（**970 項目**） |
| `cryptosweep lookup <アドレス>` | 任意の BTC / ETH / TRON 公開アドレスの全保有資産と法定通貨評価額を直接照会（Multicall3 対応） |
| `cryptosweep check` | 監視エンジンを読み取り専用で実行し、全ウォレットの残高と重複排除済み総評価額を表示 |
| `cryptosweep derive` | 設定を検証し、各ウォレットの導出アドレスを出力 |
| `cryptosweep --tick` | ヘッドレスで監視ポーリングを 1 回実行（自動送金判定を含む）して終了 |
| `cryptosweep --sweep <ウォレットID>` | 指定ウォレットをヘッドレスで設定済み宛先へ送金 |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | 新しいウォレットを生成（既定ではニーモニック／秘密鍵を非表示） |

---

## 設定と既定のレート制限

設定ファイルは既定で XDG 準拠ディレクトリに配置されます（`XDG_CONFIG_HOME` および `CRYPTOSWEEP_CONFIG` 環境変数で上書き可能）。

```text
~/.config/cryptosweep/config.json   # ウォレットと設定（既定は平文、任意で AES-256-GCM ファイル全体暗号化）
~/.config/cryptosweep/storage.json  # 非機密のローカル起動メタデータ（端末 ID、暗号化／iCloud 同期／ロック設定、必要時に作成）
~/.config/cryptosweep/events.log    # ローカルの実行・送金イベントログ（iCloud 同期の対象外）
```

> 新パスに設定が存在せず、旧パス `~/Library/Application Support/CryptoSweep/` に `config.json` / `storage.json` / `events.log` が見つかった場合、起動時に `0600` 権限で安全にコピー移行されます（旧ファイルは削除されません）。

| 設定項目 | 既定値 | 最小値／範囲 | 説明 |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | UI および CLI で表示する法定通貨単位 |
| `settings.language` | `"system"` | `"system"` または独立言語パックコード | 表示言語（主要 14 言語の独立 JSON パック内蔵、動的拡張可能） |
| `settings.autoCheckUpdates` | `true` | 真偽値 | 起動時に GitHub の新バージョンを自動確認（通知のみ、無断インストールなし） |
| `settings.checkIntervalSeconds` | `120` 秒 | `60...3600` 秒 | 自動ポーリング間隔。公開ノードのレート制限防止のため下限 60 秒 |
| `providers.priceCacheSeconds` | `120` 秒 | `60...600` 秒 | CoinGecko 価格キャッシュ保持時間 |
| 手動更新クールダウン | `15` 秒 | 固定下限 | 連続クリックによるバースト制限を防止 |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | 閾値到達時に自動ブロードキャストするか、通知＋強調表示で手動確認を待つか |
| `settings.maxConsecutiveAutoTransferFailures` | `3` 回 | `1...10` 回 | 連続失敗が上限に達するとそのウォレットの自動送金を自動停止 |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | TRC20 コントラクト呼び出しの総エネルギー上限（ステーキング＋燃焼込み。0 は TRC20 失敗の原因となり、未有効化宛先には 65,000,000 以上を推奨） |
| `settings.useKeychainForSecrets` | `false` | 真偽値 | 任意で macOS キーチェーンに機密フィールドを保存 |
| `settings.sweepDryRun` | `false` | 真偽値 | テスト段階では設定で模擬実行（Dry-Run）モードを有効にすることを推奨 |

---

## セキュリティに関する注意

- **既定のローカル平文保存（任意の全体暗号化＋iCloud Drive 同期）**：ニーモニックと秘密鍵は既定では `~/.config/cryptosweep/config.json` に平文 JSON で保存されます（ディレクトリ `0700`、ファイル `O_CREAT | O_EXCL` ＋ `0600` による原子的書き込み）。**`~/.config` の dotfiles を Git 管理している場合は、必ず `cryptosweep/` を `.gitignore` に追加してください。**
- **任意の AES-256-GCM ファイル全体暗号化**：設定画面からワンクリックで有効化でき、`CommonCrypto` の `PBKDF2-HMAC-SHA512`（600,000 回反復＋32 バイト乱数ソルト）と `CryptoKit` の `AES-256-GCM`（保存ごとに 12 バイト乱数 Nonce を再生成＋AAD によるメタデータ拘束）で `config.json` 全体を暗号化します。**Touch ID／システム認証によるロック解除記憶**（注：ad-hoc 署名ビルドでは導出鍵をローカルのログインキーチェーンに保存し、アプリ層で `LAContext` による認証ゲートを設けています。最高レベルの分離を重視する場合は解除記憶をオフにし、毎回マスターパスワードを手入力してください）、**アイドル自動ロック**、ワンクリックロックに対応。CLI ではエコーなしパスワード入力または `CRYPTOSWEEP_PASSWORD_FILE` 環境変数でロック解除できます。
- **任意の iCloud Drive 暗号化同期**：ローカル暗号化を有効にすると、暗号化エンベロープ（`config.enc.json`）を `iCloud Drive/CryptoSweep/`（カスタムフォルダ指定可）へ同期できます。平文の同期は一切拒否されます。`NSFileCoordinator` により `.icloud` プレースホルダーのダウンロードと複数端末のリビジョン競合（競合コピーを自動バックアップ）を処理し、別端末の設定を新しい Mac へ取り込んだ際は二重送金防止のためローカルの自動送金メインスイッチを既定で一時停止します。
- **破損設定ファイルの保護**：設定ファイルの解析に失敗しても元ファイルを上書きせず、`.corrupt-<タイムスタンプ>.bak` バックアップを作成します。ロック中の暗号化ファイルが破損と誤判定されることはありません。
- **公開照会の安全性**：アドレス残高照会やマルチチェーン判別では公開アドレスのみをノードへ送信し、秘密鍵やニーモニックは送信しません。
- **不可逆リスク**：ブロックチェーン送金は一度ブロードキャストすると取り消せません。初回テスト時はまず `dry-run` を有効にするか、「通知後に確認」ポリシーへ切り替えることを推奨します。

---

## CI と自動リリース

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)：すべての push / PR で `macos-15` 上にて `./build.sh`、署名検証、`selftest` を自動実行します。
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml)：`v*` タグのプッシュまたは手動トリガー時に、バージョン番号の埋め込み、`.dmg` / `.zip` / `SHA256SUMS.txt` のパッケージング、および GitHub Release の公開を自動実行します。

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## プロジェクト構成

```text
.
├── .github/workflows/              # ci.yml & release.yml（macos-15 + Node 24 Actions）
├── docs/
│   ├── i18n/                       # 多言語 README 13 本（ルート README と合わせて計 14 言語）
│   └── screenshots/                # README v1.3.0 マスク済みスクリーンショット（popover.jpg / settings.jpg / about.jpg）
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # バージョン変更履歴
├── build.sh                        # ワンクリックビルド・アイコン配置・パッケージング・ad-hoc 署名
├── config.example.json             # 設定ファイルのサンプル
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # 設定モデル、XDG パス、旧版移行、アドレス帳、法定通貨、自動停止、依存解除
    ├── Crypto/                     # 純粋 Swift 暗号実装および BTC/ETH/TRON トランザクションエンコード・署名
    ├── Resources/
    │   ├── bip39-english.txt       # BIP-39 英語単語リスト
    │   └── Locales/                # 主要 14 言語の独立言語パック JSON（コード変更なしで拡張可能）
    ├── Services/
    │   ├── Localization.swift      # 動的言語パック読込、システム言語一致、安全な単一パス書式置換
    │   ├── UpdateService.swift     # GitHub Release 確認、SHA-256／署名チェック、原子置換、残留物ゼロ清掃
    │   ├── TxService.swift         # 統合トランザクション構築、リアルタイム手数料／リソース見積り、安全レート計算・送信
    │   ├── MonitorEngine.swift     # 定期監視、Multicall3 フォールバック、事前チェック／自動停止、保管庫検証、一括送金
    │   ├── WalletGenerator.swift   # BIP-39 コールドウォレット生成と三重クローズドループ検証（導出／署名／再読込）
    │   ├── WalletResolver.swift    # 鍵導出とアドレス／パラメータ検証
    │   ├── ExplorerURL.swift       # EVM ネットワークプリセットとブロックエクスプローラー URL 生成
    │   ├── KeychainHelper.swift    # 任意の macOS キーチェーン保存
    │   ├── ConfigCrypto.swift      # 任意の PBKDF2-SHA512 + AES-256-GCM 全体暗号化、Touch ID 解除、ストレージメタデータ
    │   ├── CloudSyncService.swift  # iCloud Drive 暗号化設定同期、プレースホルダー取得、複数端末競合保護
    │   ├── Network.swift           # グローバルホスト単位レート制限、一時 DNS／通信リトライ、[host] コンテキスト
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid 概要、コントラクト照会、エネルギー／帯域幅リソース
    │   ├── PriceService.swift      # CoinGecko CNY/USD 二通貨一括取得とキャッシュ
    │   ├── TokenCatalog.swift      # 検証済みメインネット TRC20 / ERC20 トークン一覧
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # ログ読込・書込・クリア・エクスポート
    ├── UI/
    │   ├── DesignSystem.swift      # 共通コンポーネント、統一フォーム UI、SurfaceCard、AllocationBar、MetricBar
    │   ├── PopoverView.swift       # メインパネル、構成比バー、ショートカット、ドラッグ並び替え、自動送金ガード表示
    │   ├── TransferWizardView.swift# 統合 4 ステップ送金ウィザード（診断／宛先選択・新規検証／確認／実行）
    │   ├── WalletDetailView.swift  # 詳細画面、TRON エネルギーバー、完全アドレス、資産構成比
    │   ├── WalletEditorView.swift  # カード式ウォレット追加・編集、スマート判別、コールドウォレット新規検証、即時準備確認
    │   ├── AddressLookupView.swift # アドレス残高直接照会
    │   ├── SettingsView.swift      # 2 カラムネイティブ設定画面（一般／自動送金／ノード／アドレス帳／暗号化・同期／情報）
    │   ├── VaultSheets.swift       # ロック解除パネル、暗号化有効化・パスワード変更・無効化、iCloud 復元・競合解決シート
    │   ├── EventsView.swift        # ログ絞り込み・エクスポート・クリア
    │   ├── AboutView.swift         # 情報ウィンドウ、バージョン診断情報、MITNC-1.0 ライセンス表示
    │   ├── AppMain.swift           # メニューバー状態表示、スリープ復帰更新、フォーカス喪失時自動クローズ
    │   └── AppModel.swift          # ビューモデル、設定監視、安全な削除連動
    ├── CLI.swift                   # CLI サブコマンド実装
    ├── SelfTest.swift              # 970 項目オフラインセルフテスト
    └── main.swift                  # アプリケーションエントリーポイント
```
