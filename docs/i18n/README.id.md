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
  <strong>Bahasa Indonesia</strong>
</p>

Aplikasi bilah menu macOS berbasis Swift murni yang ringan dan **tanpa dependensi pihak ketiga** untuk pemantauan dompet kripto, pengecekan aset, dan transfer otomatis yang aman. Dirancang native untuk macOS 13+ (Apple Silicon `arm64`), mendukung valuasi aset multi-jaringan secara real-time untuk **BTC / ETH (serta jaringan EVM seperti Arbitrum / Base / Optimism / Polygon / BNB Chain) / TRON (TRC20)**, panduan transfer aman, transfer otomatis saat mencapai ambang batas, **pergantian cepat 14 paket bahasa independen**, **pemeriksaan pembaruan GitHub otomatis dengan pembaruan atomik opsional sekali klik (membersihkan versi lama tanpa sisa)**, serta **enkripsi lokal seluruh berkas AES-256-GCM opsional dengan sinkronisasi terenkripsi iCloud Drive**. Lihat riwayat perubahan lengkap di [Catatan Perubahan (CHANGELOG.md)](../../CHANGELOG.md).

---

## Pratinjau Antarmuka

<p align="center">
  <img src="../screenshots/popover.jpg" alt="Panel utama bilah menu CryptoSweep v1.3.0" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="Pusat Pengaturan dua kolom native CryptoSweep v1.3.0 (14 bahasa dan pembaruan)" width="49%" />
  <img src="../screenshots/about.jpg" alt="Tentang dan pembaruan rilis GitHub CryptoSweep v1.3.0" width="49%" />
</p>

> Semua tangkapan layar di atas adalah pratinjau demo `v1.3.0` yang telah disamarkan (alamat contoh dan aset simulasi). Panel utama mengikuti standar desain kartu native macOS 13+, menyatukan status sinkronisasi iCloud, kunci sekali klik, dan pengingat versi baru di bagian atas, serta menampilkan total valuasi aset (CNY / USD), bilah alokasi multi-token, dan sakelar transfer otomatis; pusat Pengaturan memakai tata letak navigasi dua kolom native dengan pergantian instan 14 bahasa, kontrol segmen ikon horizontal, serta pembaruan GitHub sekali klik bawaan.

---

<a id="core-features"></a>
## Fitur Utama

- **Tetap di bilah menu, indikator status & menutup otomatis saat kehilangan fokus**
  - Berjalan di bilah menu sistem (`LSUIElement`, tanpa ikon Dock), opsional menampilkan ringkasan total nilai portofolio berlebar tetap (`¥12.3k` / `$12.3k`), dan otomatis mengganti ikon status saat terjadi galat, ambang batas tercapai, atau transfer menunggu konfirmasi.
  - Popover menutup otomatis saat Anda mengklik di luar panel atau beralih ke aplikasi lain; tetap terbuka saat sub-jendela (edit, cek alamat, detail, panduan transfer, pengaturan) aktif agar Anda leluasa beralih ke aplikasi lain untuk menyalin alamat atau kunci.
  - Pintasan papan ketik panel utama: `⌘R` segarkan, `⌘F` cek alamat, `⌘N` tambah dompet, `⌘,` Pengaturan, `⌘E` Log Acara, `⌘Q` keluar.
- **Impor cerdas & deteksi jaringan otomatis**
  - Satu kolom input menerima frasa benih (mnemonic), kunci privat diperluas (`xprv`/`tprv`), WIF, kunci privat hex 64 karakter, atau alamat publik, lalu otomatis menurunkan kandidat dompet (mendukung `⌘V` dan tombol papan klip).
  - Untuk kunci privat dan frasa benih multi-jaringan, saldo alamat publik pada tiap jaringan dicek secara paralel dan diurutkan berdasarkan nilai tertinggi.
- **Penemuan aset multi-token & akselerasi Multicall3**
  - Otomatis menemukan token TRC20 / ERC20 utama pada alamat yang sama dan menggabungkannya tanpa duplikasi berdasarkan `(jaringan, alamat, kontrak)`; di ETH/EVM, saat Blockscout tidak tersedia, aplikasi otomatis memakai **Multicall3** untuk menanyakan seluruh 9 token ERC20 mainnet bawaan dalam satu panggilan `eth_call`.
  - Token spam, airdrop, atau tidak dikenal dikelompokkan terpisah, **tidak dihitung dalam total valuasi dan diblokir dari pengiriman**.
- **Panduan transfer aman 4 langkah terpadu & verifikasi tertutup tiga lapis untuk brankas dingin**
  - **Langkah 1 — Diagnosis kelayakan transfer & pengaturan multi-aset**: menampilkan daftar aset yang dapat dan tidak dapat ditransfer beserta alasannya; mendukung pemilihan ganda, kirim semua atau jumlah tertentu, serta cadangan gas asli; saat mengirim token bersama koin asli, sistem mewajibkan urutan **"Transfer token dulu → baru koin asli"** dan memberi peringatan risiko kehabisan gas bila koin asli dikosongkan sementara token masih tersisa.
  - **Langkah 2 — Pilih dompet penerima tersimpan atau buat brankas dingin terverifikasi baru**: memprioritaskan "Brankas Terverifikasi" pada jaringan yang sama, dompet tersimpan, dan Buku Alamat (otomatis mengecualikan dompet sumber); bila belum ada dompet penerima lokal, panduan langsung mengarahkan pembuatan baru dengan urutan **verifikasi derivasi independen dari frasa benih dan kunci privat → uji mandiri tanda tangan/verifikasi/pemulihan kunci publik Secp256k1 secara offline → baca ulang dan pemulihan dari disk lokal → pemeriksaan keterjangkauan baca-saja on-chain (termasuk peringatan alamat TRON yang belum aktif)**; dana hanya boleh masuk setelah semua pemeriksaan lokal lolos.
  - **Langkah 3 — Konfirmasi biaya real-time & arah transfer**: mengambil tarif biaya jaringan / energi dan bandwidth TRON secara real-time, menampilkan alur "Dompet Sumber ↓ Dompet Tujuan", urutan eksekusi, estimasi biaya, dan perkiraan jumlah bersih diterima.
  - **Langkah 4 — Eksekusi berurutan & pelacakan hasil**: jika transfer token awal gagal, pengiriman koin asli otomatis dilewati untuk menjaga cadangan gas; menampilkan tiap `txid`, tombol salin, dan tautan langsung ke penjelajah blok.
- **Transfer otomatis saat mencapai ambang batas (validasi prasyarat + pra-cek bahan bakar on-chain + pemutus otomatis saat gagal)**
  - Sebelum diaktifkan, sistem wajib memeriksa prasyarat kesiapan (kunci privat, ambang batas `> 0`, tujuan valid bukan kirim ke diri sendiri, pencegahan siklus/transfer berantai, `nativeGasReserve < threshold`); jika dompet belum siap, sakelar langsung dicegah dan diarahkan ke halaman edit untuk dilengkapi.
  - Brankas dingin penerima secara bawaan ditandai `isVault = true` untuk mencegah transfer keluar otomatis; saat menghapus dompet lokal yang dipakai sebagai tujuan transfer, transfer otomatis pada dompet bergantung langsung dijeda dan alamat tujuannya dibersihkan agar tidak keliru mengirim ke dompet yang sudah dihapus.
  - Sebelum penyiaran transaksi, aplikasi menjalankan pra-cek bahan bakar on-chain (misalnya di TRON, bila energi kurang dengan `fee_limit = 0` atau saldo TRX tidak cukup menutup biaya bakar energi, eksekusi dilewati agar tidak membakar TRX sia-sia akibat `OUT_OF_ENERGY`).
  - Mendukung dua kebijakan eksekusi — **Kirim Auto** (penyiaran otomatis penuh) dan **Notif & Konfirm.** (saat ambang tercapai hanya mengirim notifikasi dan menyorot tombol oranye "Konfirmasi Kirim" pada kartu) — serta menyertakan token yang dikenali di alamat yang sama (token dulu, lalu koin asli), cadangan gas asli, dan **pemutus otomatis saat terjadi kegagalan beruntun**.
- **Cek saldo langsung untuk alamat mana pun**
  - Cek sekali klik seluruh kepemilikan aset, harga satuan, dan total nilai fiat terkini dari alamat publik BTC / ETH / TRON mana pun, lengkap dengan tombol "Pantau Dompet" dan tautan penjelajah blok; otomatis memblokir frasa benih, kunci privat, dan `xprv` yang tidak sengaja ditempel.
- **Paket bahasa independen (14 bahasa utama + Ikuti sistem, dapat diperluas tanpa ubah kode)**
  - Dilengkapi **14 berkas paket bahasa JSON independen**: **Mandarin Sederhana (`zh-Hans`), Mandarin Tradisional (`zh-Hant`), Inggris (`en`), Jepang (`ja`), Korea (`ko`), Spanyol (`es`), Prancis (`fr`), Jerman (`de`), Portugis Brasil (`pt-BR`), Rusia (`ru`), Italia (`it`), Vietnam (`vi`), Turki (`tr`), dan Bahasa Indonesia (`id`)** (berada di `Sources/CryptoSweep/Resources/Locales/`, masing-masing memuat 1,339 entri UI dan layanan 1:1 lengkap), mendukung "Ikuti sistem" serta pergantian langsung di "Pengaturan → Umum"; bilah menu, popover, menu sistem, cek alamat, deteksi cerdas, estimasi biaya, verifikasi brankas dingin, pesan galat, notifikasi desktop, dan layar kunci langsung berubah tanpa perlu memulai ulang aplikasi.
  - Saat dijalankan, aplikasi otomatis memindai `Locales/*.json` untuk mendaftarkan bahasa secara dinamis; untuk menambah bahasa baru cukup menambahkan satu berkas `<lang>.json` (memuat `code`, `name`, `englishName`, `strings`) tanpa mengubah kode sumber Swift.
- **Pemeriksaan pembaruan GitHub otomatis & pembaruan bersih opsional sekali klik**
  - Anda dapat mengaktifkan/menonaktifkan pemeriksaan otomatis rilis baru GitHub saat mulai di "Pengaturan → Umum" (jeda 12 jam; hanya memberi tahu dan tidak pernah memasang diam-diam), atau melihat catatan rilis di "Pengaturan → Tentang" maupun melalui lencana versi baru pada panel utama.
  - **Pembaruan opsional sekali klik ("Perbarui & Mulai Ulang")**: membatasi unduhan secara ketat hanya ke domain resmi GitHub, mewajibkan verifikasi `SHA256SUMS.txt`; setelah ekstraksi memverifikasi `CFBundleIdentifier`, proteksi anti-downgrade SemVer, tanda tangan kode, arsitektur `arm64`, dan uji mandiri biner; setelah semuanya lolos, mengganti paket `.app` secara atomik (otomatis rollback jika gagal) serta **langsung menghapus versi lama dan direktori sementara**, sekaligus membersihkan sisa gangguan tak terduga saat startup agar mesin pengguna tetap bersih.
- **Multi-mata uang fiat, multi-jaringan EVM, sinkronisasi terenkripsi opsional & antarmuka native macOS terpadu**
  - Pusat Pengaturan memakai navigasi 6 bagian di kiri dan detail kartu di kanan, mendukung pergantian **CNY / USD**, pengisian preset RPC dan Chain ID sekali klik untuk **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain**, serta pengelolaan Buku Alamat; seluruh 10 tampilan aplikasi menggunakan sistem kontrol macOS terpadu (kontrol segmen ikon horizontal, kolom input dengan batas fokus, pemilih menu native, dan sakelar kustom).
  - Secara bawaan tetap menggunakan teks biasa `~/.config/cryptosweep/config.json` (memudahkan pengujian dan pemecahan masalah), sekaligus menyediakan opsi **enkripsi lokal seluruh berkas AES-256-GCM** (buka kunci Touch ID + kunci otomatis saat diam), **sinkronisasi terenkripsi dua arah iCloud Drive** (termasuk proteksi konflik multi-Mac dan penjaga anti-transfer otomatis ganda antar-perangkat), serta sakelar penyimpanan Rantai Kunci macOS per dompet.
  - Pembatas laju per domain global `HostRateLimiter`, percobaan ulang dengan jeda bertahap untuk gangguan DNS/jaringan sementara dan `429 / 5xx` khusus permintaan baca-saja (dengan awalan galat `[host]`, **penyiaran transaksi tidak pernah dicoba ulang otomatis**), pemulihan cepat `30s` saat gagal mulai, dan penyegaran otomatis saat macOS bangun dari mode tidur.

---

## Jaringan yang Didukung & Katalog Token Mainnet Bawaan

| Jaringan | Aset Asli | Token Bawaan dengan Harga (Kontrak Mainnet Terverifikasi) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, mendukung mainnet & testnet) | — |
| Ethereum & EVM | `ETH` (EIP-1559; mendukung Arbitrum / Base / Optimism / Polygon / BNB Chain, dll.) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Kontrak kustom ERC20 / TRC20 dapat ditambahkan melalui halaman edit dompet atau berkas konfigurasi.

---

## Instalasi & Kompilasi

### Metode 1: Unduh dari GitHub Releases

Buka halaman **Releases**, unduh `CryptoSweep-vX.Y.Z-macos-arm64.dmg` atau `.zip`, lalu pindahkan ke `/Applications`.

Karena paket rilis menggunakan **tanda tangan lokal ad-hoc** (tidak dinotarisasi dengan sertifikat Apple Developer berbayar), jika saat pertama kali dibuka muncul pesan "pengembang tidak dapat diverifikasi", jalankan:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Metode 2: Kompilasi dari Kode Sumber

Persyaratan: macOS 13.0+, Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Penggunaan Baris Perintah (CLI)

| Perintah | Deskripsi |
| --- | --- |
| `cryptosweep` | Meluncurkan aplikasi GUI bilah menu |
| `cryptosweep selftest` | Menjalankan uji mandiri offline untuk kriptografi dan logika inti (**970 pengujian**) |
| `cryptosweep lookup <alamat>` | Mengecek langsung kepemilikan aset dan valuasi fiat terkini dari alamat publik BTC / ETH / TRON mana pun (termasuk Multicall3) |
| `cryptosweep check` | Menggunakan ulang mesin pemantau secara baca-saja untuk memeriksa saldo multi-token semua dompet dan total valuasi terdeduplikasi |
| `cryptosweep derive` | Memvalidasi konfigurasi dan mencetak alamat turunan tiap dompet |
| `cryptosweep --tick` | Menjalankan satu siklus pemantauan tanpa GUI (termasuk evaluasi transfer otomatis) lalu keluar |
| `cryptosweep --sweep <ID-dompet>` | Memicu transfer tanpa GUI untuk dompet tertentu ke alamat tujuan yang telah ditautkan |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Membuat dompet baru (secara bawaan tidak menampilkan frasa benih/kunci privat) |

---

## Konfigurasi & Batas Laju Bawaan

Berkas konfigurasi secara bawaan berada di direktori standar XDG (dapat diubah melalui variabel lingkungan `XDG_CONFIG_HOME` dan `CRYPTOSWEEP_CONFIG`):

```text
~/.config/cryptosweep/config.json   # Dompet dan pengaturan (bawaan teks biasa, opsional enkripsi seluruh berkas AES-256-GCM)
~/.config/cryptosweep/storage.json  # Metadata bootstrap lokal non-sensitif (ID perangkat, pengaturan enkripsi/sinkronisasi iCloud/kunci, dibuat bila perlu)
~/.config/cryptosweep/events.log    # Log operasi dan transfer lokal (tidak ikut disinkronkan ke iCloud)
```

> Jika jalur baru belum memiliki konfigurasi dan berkas lama `config.json` / `storage.json` / `events.log` terdeteksi di `~/Library/Application Support/CryptoSweep/`, aplikasi akan otomatis menyalin dan memigrasikannya secara aman dengan izin `0600` saat mulai (berkas lama tidak dihapus).

| Opsi Konfigurasi | Bawaan | Batas / Rentang | Deskripsi |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Satuan mata uang fiat pada GUI dan CLI |
| `settings.language` | `"system"` | `"system"` atau kode paket bahasa | Bahasa antarmuka (14 paket JSON bawaan, dapat diperluas secara dinamis) |
| `settings.autoCheckUpdates` | `true` | Boolean | Pemeriksaan otomatis rilis GitHub baru saat mulai (hanya notifikasi, tanpa pemasangan diam-diam) |
| `settings.checkIntervalSeconds` | `120` dtk | `60...3600` dtk | Interval pemantauan otomatis; minimal 60 detik agar tidak terkena batas laju node publik |
| `providers.priceCacheSeconds` | `120` dtk | `60...600` dtk | Masa simpan cache harga CoinGecko |
| Jeda penyegaran manual | `15` dtk | Batas bawah tetap | Mencegah klik segarkan berulang memicu lonjakan batas laju |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Siarkan otomatis saat ambang tercapai, atau hanya beri tahu dan sorot untuk menunggu konfirmasi manual |
| `settings.maxConsecutiveAutoTransferFailures` | `3` kali | `1...10` kali | Otomatis menjeda transfer otomatis dompet terkait setelah mencapai batas kegagalan beruntun |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Batas energi total untuk panggilan kontrak TRC20 (termasuk staking dan pembakaran TRX; nilai 0 membuat TRC20 gagal; disarankan ≥ 65,000,000 untuk alamat tujuan belum aktif) |
| `settings.useKeychainForSecrets` | `false` | Boolean | Opsi menyimpan kolom sensitif di Rantai Kunci macOS |
| `settings.sweepDryRun` | `false` | Boolean | Disarankan mengaktifkan mode simulasi (`dry-run`) di Pengaturan selama tahap pengujian |

---

## Catatan Keamanan

- **Penyimpanan teks biasa lokal bawaan (opsional enkripsi seluruh berkas + sinkronisasi iCloud Drive)**: frasa benih dan kunci privat secara bawaan disimpan sebagai JSON teks biasa di `~/.config/cryptosweep/config.json` (direktori `0700`, penulisan atomik `O_CREAT | O_EXCL` dengan izin `0600`); **jika Anda mengelola dotfiles `~/.config` dengan Git, pastikan selalu menambahkan `cryptosweep/` ke `.gitignore`.**
- **Enkripsi lokal seluruh berkas AES-256-GCM opsional**: setelah diaktifkan sekali klik di Pengaturan, seluruh `config.json` dienkripsi memakai `CommonCrypto` `PBKDF2-HMAC-SHA512` (600,000 putaran + salt acak 32 byte) dan `CryptoKit` `AES-256-GCM` (Nonce acak 12 byte baru pada tiap penyimpanan + metadata terikat AAD); mendukung **buka kunci tersimpan Touch ID / autentikasi sistem** (catatan: versi bertanda tangan ad-hoc menyimpan kunci turunan di Rantai Kunci login lokal yang dibatasi di lapisan aplikasi oleh `LAContext`; untuk isolasi tertinggi, jangan centang simpan buka kunci dan masukkan kata sandi utama secara manual setiap kali), **kunci otomatis saat diam**, dan kunci segera sekali klik; CLI mendukung input kata sandi tanpa echo di terminal atau membuka kunci melalui variabel lingkungan `CRYPTOSWEEP_PASSWORD_FILE`.
- **Sinkronisasi terenkripsi iCloud Drive opsional**: setelah enkripsi lokal aktif, amplop terenkripsi (`config.enc.json`) dapat disinkronkan ke `iCloud Drive/CryptoSweep/` (mendukung folder kustom) dan selalu menolak menyinkronkan teks biasa; menggunakan `NSFileCoordinator` untuk mengunduh placeholder `.icloud` serta menangani konflik revisi antar-perangkat (otomatis mencadangkan salinan konflik); saat Mac baru menarik konfigurasi dari perangkat lain, sakelar utama transfer otomatis lokal dijeda secara bawaan untuk mencegah pengiriman ganda bersamaan dari dua Mac.
- **Perlindungan konfigurasi rusak**: jika penguraian konfigurasi gagal, berkas asli tidak pernah ditimpa melainkan dicadangkan sebagai `.corrupt-<stempel-waktu>.bak`; berkas terenkripsi dalam kondisi terkunci tidak akan pernah disalahartikan sebagai rusak.
- **Keamanan pengecekan publik**: cek saldo alamat dan deteksi multi-jaringan hanya mengirim alamat publik ke node, tanpa pernah mengunggah kunci privat atau frasa benih.
- **Risiko tidak dapat dibatalkan**: transaksi blockchain yang telah disiarkan tidak dapat ditarik kembali; untuk uji coba awal disarankan mengaktifkan mode `dry-run` atau beralih ke strategi "Notif & Konfirm.".

---

## CI & Rilis Otomatis

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): pada setiap push / PR otomatis menjalankan `./build.sh`, verifikasi tanda tangan, dan `selftest` di `macos-15`.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): saat mendorong tag `v*` atau dipicu manual, otomatis memperbarui nomor versi, mengemas `.dmg` / `.zip` / `SHA256SUMS.txt`, dan menerbitkan GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Struktur Proyek

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 README multibahasa (total 14 bahasa bersama README utama)
│   └── screenshots/                # Tangkapan layar samaran v1.3.0 (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # Catatan perubahan versi
├── build.sh                        # Kompilasi satu perintah, penyalinan ikon, pengemasan & tanda tangan ad-hoc
├── config.example.json             # Contoh konfigurasi
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Konfigurasi, jalur XDG, migrasi lama, Buku Alamat, fiat, pemutus gagal & pelepasan ketergantungan
    ├── Crypto/                     # Kriptografi Swift murni serta pengodean & penandatanganan transaksi BTC/ETH/TRON
    ├── Resources/
    │   ├── bip39-english.txt       # Daftar kata bahasa Inggris BIP-39
    │   └── Locales/                # 14 paket bahasa JSON independen (dapat diperluas tanpa ubah kode)
    ├── Services/
    │   ├── Localization.swift      # Pemuatan paket bahasa dinamis, pencocokan bahasa sistem & pemformatan placeholder satu lintasan yang aman
    │   ├── UpdateService.swift     # Cek GitHub Release, uji mandiri SHA-256/tanda tangan, penggantian atomik & pembersihan tanpa sisa
    │   ├── TxService.swift         # Pembuatan transaksi terpadu, estimasi biaya/sumber daya real-time, perhitungan tarif aman & penyiaran
    │   ├── MonitorEngine.swift     # Pemantauan berkala, fallback Multicall3, pra-cek/pemutus gagal, verifikasi brankas dingin & kirim massal
    │   ├── WalletGenerator.swift   # Pembuatan brankas dingin BIP-39 & verifikasi tertutup tiga lapis (derivasi/tanda tangan/baca ulang disk)
    │   ├── WalletResolver.swift    # Derivasi kunci & validasi alamat/parameter
    │   ├── ExplorerURL.swift       # Preset jaringan EVM & pembuatan tautan penjelajah blok
    │   ├── KeychainHelper.swift    # Penyimpanan opsional di Rantai Kunci macOS
    │   ├── ConfigCrypto.swift      # Enkripsi seluruh berkas opsional PBKDF2-SHA512 + AES-256-GCM, buka kunci Touch ID & metadata penyimpanan
    │   ├── CloudSyncService.swift  # Sinkronisasi konfigurasi terenkripsi iCloud Drive, unduh placeholder & proteksi konflik multi-Mac
    │   ├── Network.swift           # Pembatasan laju domain global, percobaan ulang DNS/jaringan sementara & konteks [host]
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # Ringkasan TRONGrid, kueri kontrak & sumber daya energi/bandwidth
    │   ├── PriceService.swift      # Kueri harga batch CNY/USD CoinGecko & cache
    │   ├── TokenCatalog.swift      # Katalog token mainnet TRC20 / ERC20 terverifikasi
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Pembacaan, penulisan, pembersihan & ekspor log acara
    ├── UI/
    │   ├── DesignSystem.swift      # Komponen bersama, sistem kontrol formulir terpadu, SurfaceCard, AllocationBar & MetricBar
    │   ├── PopoverView.swift       # Panel utama, bilah alokasi, pintasan, urut seret-lepas & peringatan anti-galat transfer otomatis
    │   ├── TransferWizardView.swift# Panduan transfer 4 langkah terpadu (diagnosis/pilih tujuan atau buat brankas terverifikasi/konfirmasi/eksekusi)
    │   ├── WalletDetailView.swift  # Halaman detail, bilah progres energi TRON, alamat lengkap & alokasi aset
    │   ├── WalletEditorView.swift  # Tambah/edit dompet berbasis kartu, deteksi cerdas, pembuatan brankas terverifikasi & cek kesiapan langsung
    │   ├── AddressLookupView.swift # Cek saldo alamat langsung
    │   ├── SettingsView.swift      # Pusat Pengaturan dua kolom native (Umum/Transfer Auto/Node/Buku Alamat/Enkripsi & Sync/Tentang)
    │   ├── VaultSheets.swift       # Panel kunci/buka kunci, aktifkan/ubah sandi/matikan enkripsi, pemulihan iCloud & dialog resolusi konflik
    │   ├── EventsView.swift        # Penyaringan, ekspor & pembersihan log acara
    │   ├── AboutView.swift         # Jendela Tentang, informasi diagnostik versi & tampilan lisensi MITNC-1.0
    │   ├── AppMain.swift           # Umpan balik status bilah menu, segarkan saat bangun dari tidur & tutup otomatis saat lepas fokus
    │   └── AppModel.swift          # View model, pemantau konfigurasi & sinkronisasi penghapusan dompet aman
    ├── CLI.swift                   # Implementasi sub-perintah CLI
    ├── SelfTest.swift              # 970 uji mandiri offline
    └── main.swift                  # Titik masuk aplikasi
```
