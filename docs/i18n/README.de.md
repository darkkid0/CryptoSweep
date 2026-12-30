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
  <strong>Deutsch</strong> ·
  <a href="README.pt-BR.md">Português (Brasil)</a> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.it.md">Italiano</a> ·
  <a href="README.vi.md">Tiếng Việt</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

Ein leichtgewichtiges, **abhängigkeitsfreies** macOS-Menüleisten-Tool in reinem Swift für Krypto-Wallet-Überwachung, Adressabfragen und sichere Auto-Transfers. Nativ entwickelt für macOS 13+ (Apple Silicon `arm64`), mit Echtzeit-Bewertung über **BTC / ETH (sowie EVM-Netzwerke wie Arbitrum / Base / Optimism / Polygon / BNB Chain) / TRON (TRC20)**, geführtem 4-Schritte-Transferassistenten, schwellenwertgesteuertem Auto-Transfer, **Live-Wechsel zwischen 14 eigenständigen Sprachpaketen**, **automatischer GitHub-Updateprüfung mit optionalem atomarem Ein-Klick-Update (rückstandsfreie Entfernung alter Versionen)** sowie optionaler **lokaler AES-256-GCM-Vollverschlüsselung und verschlüsseltem iCloud Drive Sync**. Das vollständige Änderungsprotokoll finden Sie im [Changelog (CHANGELOG.md)](../../CHANGELOG.md).

---

## Oberfläche

<p align="center">
  <img src="../screenshots/popover.jpg" alt="CryptoSweep v1.3.0 Hauptpanel in der Menüleiste" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="CryptoSweep v1.3.0 Natives zweispaltiges Einstellungsfenster (14 Sprachen und Update-Optionen)" width="49%" />
  <img src="../screenshots/about.jpg" alt="CryptoSweep v1.3.0 Über CryptoSweep und GitHub-Updates" width="49%" />
</p>

> Alle Screenshots zeigen anonymisierte Demo-Ansichten von `v1.3.0` (Beispieladressen und Demo-Bestände). Das Hauptpanel folgt den nativen Kartenrichtlinien von macOS 13+, integriert oben iCloud-Sync-Status, Ein-Klick-Sperre und den Hinweis auf neue Versionen und zeigt Gesamtwert (CNY / USD), Multi-Asset-Anteilsleiste sowie den Auto-Transfer-Schalter. Das Einstellungsfenster bietet eine native zweispaltige Seitenleisten-Navigation mit sofortigem Sprachwechsel über 14 Sprachen, horizontalen Icon-Segmentsteuerungen und integriertem GitHub-Ein-Klick-Updater.

---

<a id="core-features"></a>
## Kernfunktionen

- **Menüleisten-App, Statusanzeige & automatisches Schließen bei Fokusverlust**
  - Läuft unauffällig in der System-Menüleiste (`LSUIElement`, kein Dock-Symbol), zeigt optional den kompakten Gesamtwert in Festbreitenschrift (`¥12.3k` / `$12.3k`) und wechselt das Statussymbol automatisch bei Abfragefehlern, erreichtem Schwellenwert oder ausstehender Bestätigung.
  - Schließt das Popover automatisch beim Klick außerhalb oder beim App-Wechsel; bleibt geöffnet, solange Unterfenster (Bearbeiten, Prüfen, Details, Assistent, Einstellungen) aktiv sind, damit Sie bequem Adressen oder Schlüssel aus anderen Apps kopieren können.
  - Tastaturkürzel im Hauptpanel: `⌘R` Aktualisieren, `⌘F` Adresse prüfen, `⌘N` Wallet hinzufügen, `⌘,` Einstellungen, `⌘E` Ereignisprotokoll, `⌘Q` Beenden.
- **Intelligenter Import & automatische Chain-Erkennung**
  - Ein einziges Eingabefeld für Seed-Phrase (Mnemonic), erweiterten privaten Schlüssel (`xprv`/`tprv`), WIF, 64-stelligen Hex-Schlüssel oder öffentliche Adresse – leitet Kandidaten automatisch ab (inklusive `⌘V` und Einfügen aus der Zwischenablage).
  - Bei Multi-Chain-Schlüsseln oder Seed-Phrasen werden die abgeleiteten öffentlichen Adressen parallel über alle Chains auf Guthaben geprüft und nach Wert priorisiert.
- **Multi-Token-Erkennung & Beschleunigung per Multicall3**
  - Erkennt gängige TRC20- / ERC20-Token derselben Adresse automatisch und dedupliziert nach `(Chain, Adresse, Contract)`. Ist Blockscout auf ETH/EVM nicht erreichbar, ruft **Multicall3** alle 9 Mainnet-ERC20-Token gebündelt in einem einzigen `eth_call` ab.
  - Spam-, Airdrop- oder unbekannte Token werden separat aufgeführt, **vom Gesamtwert ausgeschlossen und für Transfers gesperrt**.
- **Einheitlicher 4-Schritte-Transferassistent & dreifach geprüfte Cold Vaults**
  - **1. Übertragbarkeitsprüfung & Multi-Asset-Planung**: Listet übertragbare und nicht übertragbare Assets samt Begründung auf, unterstützt Mehrfachauswahl, „Alles senden“ oder eigenen Betrag sowie eine optionale native Gas-Reserve. Werden Token und Nativcoin gemeinsam gesendet, gilt strikt die Reihenfolge **„Erst Token → dann Nativcoin“**; beim vollständigen Entleeren des Nativcoins trotz verbleibender Token erscheint eine Gas-Risikowarnung.
  - **2. Gespeichertes Ziel-Wallet wählen oder neuen Cold Vault erstellen & prüfen**: Bevorzugt gespeicherte „Geprüfte Vaults“ derselben Chain, weitere gespeicherte Wallets und Einträge aus dem Adressbuch (das Quell-Wallet wird automatisch ausgeschlossen). Ist lokal noch kein Ziel-Wallet vorhanden, führt der Assistent direkt durch Erstellung und Prüfung: **unabhängige Ableitungskontrolle von Seed-Phrase und privatem Schlüssel → Secp256k1-Offline-Signier-, Prüf- und Public-Key-Wiederherstellungstest → atomares Speichern mit Integritätsprüfung durch Rücklesen von Disk → lesende On-Chain-Erreichbarkeitsprüfung (inkl. Hinweis auf inaktive TRON-Adressen)**. Ein Transfer wird erst nach Bestehen aller lokalen Prüfungen freigegeben.
  - **3. Live-Gebührenschätzung & Richtungsbestätigung**: Ruft aktuelle Netzwerkgebühren bzw. TRON-Energie und -Bandbreite ab und zeigt übersichtlich die Richtung „Von Wallet ↓ An Wallet“, die Ausführungsreihenfolge, geschätzte Gebühren und den voraussichtlichen Nettobetrag.
  - **4. Sequenzielle Ausführung & Ergebnisverfolgung**: Schlägt ein vorgelagerter Token-Transfer fehl, wird der Nativcoin automatisch übersprungen, um Gas zu erhalten; jede Transaktion zeigt ihre `txid`, eine Kopierfunktion und den direkten Link zum Block-Explorer.
- **Schwellenwertgesteuerter Auto-Transfer (Vorabprüfungen + On-Chain-Gas-Check + Fehler-Schutzschalter)**
  - Prüft vor dem Aktivieren zwingend alle Voraussetzungen (privater Schlüssel, Schwellenwert `> 0`, gültiges Ziel ungleich Quelle, Schutz vor Schleifen und Kettentransfers, `nativeGasReserve < threshold`); ist ein Wallet unvollständig eingerichtet, wird der Schalter blockiert und direkt auf die Bearbeitungsansicht verwiesen.
  - Cold Vaults erhalten standardmäßig `isVault = true` (ausgehender Auto-Transfer gesperrt). Wird ein lokales Wallet gelöscht, das anderswo als Ziel hinterlegt ist, werden abhängige Wallets automatisch pausiert und deren Ziel geleert, um Fehltransfers an gelöschte Wallets auszuschließen.
  - Vor dem Senden erfolgt eine On-Chain-Gas-Vorprüfung (z. B. Abbruch, wenn TRON-Energie nicht ausreicht und `fee_limit = 0` ist oder das TRX-Guthaben die Energieverbrennung nicht deckt – verhindert unnötiges Verbrennen von TRX durch `OUT_OF_ENERGY`).
  - Unterstützt **Auto-Senden / Melden & Bestätigen** (im Bestätigungsmodus erscheint eine Mitteilung und auf der Wallet-Karte wird die orangefarbene Schaltfläche „Bestätigen“ hervorgehoben), optionales Mitsenden erkannter Token derselben Adresse (erst Token, dann Nativcoin), eine native Gas-Reserve sowie einen **automatischen Fehler-Schutzschalter bei aufeinanderfolgenden Fehlschlägen**.
- **Direkte Guthabenprüfung beliebiger öffentlicher Adressen**
  - Prüft mit einem Klick alle Bestände, Einzelkurse und den aktuellen Fiat-Gesamtwert jeder BTC-, ETH- oder TRON-Adresse – inklusive „Überwachen“ und Block-Explorer-Link; versehentlich eingefügte Seed-Phrasen, private Schlüssel und `xprv` werden automatisch blockiert.
- **Eigenständige Sprachpakete (14 Hauptsprachen + Systemsprache, ohne Code erweiterbar)**
  - Enthält **14 eigenständige JSON-Sprachpakete** für **Chinesisch (vereinfacht) (`zh-Hans`), Chinesisch (traditionell) (`zh-Hant`), Englisch (`en`), Japanisch (`ja`), Koreanisch (`ko`), Spanisch (`es`), Französisch (`fr`), Deutsch (`de`), Portugiesisch (Brasilien) (`pt-BR`), Russisch (`ru`), Italienisch (`it`), Vietnamesisch (`vi`), Türkisch (`tr`) und Indonesisch (`id`)** (unter `Sources/CryptoSweep/Resources/Locales/`, jeweils 1.339 vollständige 1:1-Einträge für UI und Dienste). Unterstützt „Systemsprache“ sowie den sofortigen Live-Wechsel unter „Einstellungen → Allgemein“ – Menüleiste, Popover, Systemmenüs, Adressprüfung, Smart-Erkennung, Gebührenschätzung, Vault-Prüfung, Fehlermeldungen, Desktop-Mitteilungen und Sperrbildschirm aktualisieren sich unmittelbar ohne Neustart.
  - Scannt zur Laufzeit automatisch `Locales/*.json` zur dynamischen Registrierung neuer Sprachen; für eine weitere Sprache genügt eine einzige Datei `<lang>.json` (mit `code`, `name`, `englishName`, `strings`) ohne Änderungen am Swift-Quellcode.
- **Automatische GitHub-Updateprüfung & optionales sauberes Ein-Klick-Update**
  - Unter „Einstellungen → Allgemein“ lässt sich die automatische Prüfung auf neue GitHub Releases beim Start aktivieren oder deaktivieren (12-Stunden-Intervall, reine Benachrichtigung – niemals stille Installation); Versionshinweise sind zudem unter „Einstellungen → Über & Updates“ oder über die Update-Markierung im Hauptpanel abrufbar.
  - **Optionales „Aktualisieren & neu starten“**: Beschränkt Downloads strikt auf offizielle GitHub-Domains, erzwingt die Prüfung von `SHA256SUMS.txt`, verifiziert nach dem Entpacken `CFBundleIdentifier`, SemVer-Downgrade-Schutz, Codesignatur, `arm64`-Architektur sowie den Selbsttest des Binaries, ersetzt `.app` atomar (mit automatischem Rollback bei Fehlern) und **entfernt alte Version und temporäre Ordner sofort**. Beim Start werden außerdem eventuelle Rückstände abgebrochener Updates bereinigt – garantiert rückstandsfrei.
- **Multi-Fiat, Multi-EVM-Netzwerke, optionale Verschlüsselung & einheitliche native macOS-Oberfläche**
  - Das Einstellungsfenster kombiniert eine 6-teilige linke Seitenleiste mit Detailkarten rechts und unterstützt **CNY / USD**, Ein-Klick-Vorlagen für RPC und Chain ID von **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** sowie die Adressbuchverwaltung. Alle 10 Ansichten nutzen ein einheitliches natives macOS-Steuerungssystem (horizontale Icon-Segmentsteuerungen, Eingabefelder mit Fokusrahmen, native Menü-Auswahlfelder und maßgeschneiderte Schalter).
  - Belässt `~/.config/cryptosweep/config.json` standardmäßig im Klartext (einfach zum Testen und Debuggen) und bietet **optional** eine **AES-256-GCM-Vollverschlüsselung** (Touch ID + Auto-Sperre bei Inaktivität), **verschlüsselten bidirektionalen iCloud Drive Sync** (inkl. Multi-Mac-Konfliktschutz und Schutz vor parallelen Doppel-Transfers) sowie pro Wallet eine optionale Speicherung im macOS-Schlüsselbund.
  - Globaler Host-Rate-Limiter `HostRateLimiter`, Backoff-Wiederholungen bei temporären DNS-/Netzwerkfehlern sowie `429 / 5xx` für reine Leseanfragen (mit `[host]`-Fehlerpräfix; **Transaktions-Broadcasts werden niemals automatisch wiederholt**), schnelle Selbstheilung nach `30s` bei Startfehlern und automatische Aktualisierung nach dem Aufwachen aus dem macOS-Ruhezustand.

---

## Unterstützte Chains & integrierter Mainnet-Token-Katalog

| Chain | Natives Asset | Integrierte bewertbare Token (geprüfte Mainnet-Contracts) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, Mainnet & Testnet) | — |
| Ethereum & EVM | `ETH` (EIP-1559; unterstützt Arbitrum / Base / Optimism / Polygon / BNB Chain usw.) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Benutzerdefinierte ERC20- / TRC20-Contracts lassen sich über den Wallet-Editor oder die Konfigurationsdatei hinzufügen.

---

## Installation & Build

### Option 1: Download über GitHub Releases

Laden Sie `CryptoSweep-vX.Y.Z-macos-arm64.dmg` oder `.zip` aus **Releases** herunter und verschieben Sie die App nach `/Applications`.

Da Release-Pakete lokal **ad-hoc signiert** sind (ohne kostenpflichtige Apple-Developer-Notarisierung), führen Sie bei einer Gatekeeper-Meldung beim ersten Start („Entwickler kann nicht verifiziert werden“) folgende Befehle aus:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Option 2: Aus dem Quellcode bauen

Voraussetzungen: macOS 13.0+, Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Kommandozeilen-Nutzung (CLI)

| Befehl | Beschreibung |
| --- | --- |
| `cryptosweep` | Startet die macOS-Menüleisten-App (GUI) |
| `cryptosweep selftest` | Führt den Offline-Selbsttest für Kryptografie und Kernlogik aus (**970 Prüfungen**) |
| `cryptosweep lookup <Adresse>` | Prüft direkt alle Bestände und die Fiat-Bewertung einer beliebigen BTC- / ETH- / TRON-Adresse (inkl. Multicall3) |
| `cryptosweep check` | Nutzt die Überwachungs-Engine im Lesemodus für alle Multi-Asset-Guthaben und den deduplizierten Gesamtwert |
| `cryptosweep derive` | Prüft die Konfiguration und gibt die abgeleiteten Adressen aller Wallets aus |
| `cryptosweep --tick` | Führt einmalig ohne Oberfläche einen Überwachungsdurchlauf (inkl. Auto-Transfer-Prüfung) aus und beendet sich |
| `cryptosweep --sweep <Wallet-ID>` | Löst ohne Oberfläche einen Transfer des angegebenen Wallets an das hinterlegte Ziel aus |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Erzeugt ein neues Wallet (zeigt Seed-Phrase/privaten Schlüssel standardmäßig nicht an) |

---

## Konfiguration & Standard-Rate-Limits

Konfigurationsdateien liegen standardmäßig im XDG-Verzeichnis (überschreibbar per `XDG_CONFIG_HOME` und `CRYPTOSWEEP_CONFIG`):

```text
~/.config/cryptosweep/config.json   # Wallets & Einstellungen (Standard: Klartext, optional AES-256-GCM-Vollverschlüsselung)
~/.config/cryptosweep/storage.json  # Nicht-sensible lokale Bootstrap-Metadaten (Geräte-ID, Verschlüsselungs-/iCloud-/Sperroptionen, bei Bedarf erzeugt)
~/.config/cryptosweep/events.log    # Lokales Betriebs- und Transfer-Ereignisprotokoll (nicht über iCloud synchronisiert)
```

> Existiert am neuen Speicherort noch keine Konfiguration, werden vorhandene Dateien (`config.json` / `storage.json` / `events.log`) aus dem früheren Verzeichnis `~/Library/Application Support/CryptoSweep/` beim Start automatisch mit den Rechten `0600` kopiert (ohne die alten Dateien zu löschen).

| Option | Standardwert | Minimum / Bereich | Beschreibung |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Fiat-Währung für Oberfläche und CLI |
| `settings.language` | `"system"` | `"system"` oder Sprachpaket-Code | Anzeigesprache (14 integrierte JSON-Sprachpakete, dynamisch erweiterbar) |
| `settings.autoCheckUpdates` | `true` | Boolean | Beim Start automatisch auf neue GitHub-Versionen prüfen (nur Hinweis, keine stille Installation) |
| `settings.checkIntervalSeconds` | `120` s | `60...3600` s | Automatisches Abfrageintervall; mindestens 60 s zum Schutz vor Rate-Limits öffentlicher Nodes |
| `providers.priceCacheSeconds` | `120` s | `60...600` s | Cache-Dauer (TTL) für CoinGecko-Kurse |
| Pause für manuelles Aktualisieren | `15` s | Feste Untergrenze | Verhindert Burst-Rate-Limits durch schnelles wiederholtes Klicken |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Bei Erreichen des Schwellenwerts automatisch senden oder nur benachrichtigen & manuell bestätigen |
| `settings.maxConsecutiveAutoTransferFailures` | `3` | `1...10` | Pausiert Auto-Transfer eines Wallets automatisch nach der angegebenen Anzahl aufeinanderfolgender Fehler |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Gesamt-Energielimit für TRC20-Contract-Aufrufe (inkl. Staking & Burn; 0 lässt TRC20 scheitern; für inaktive Empfänger ≥ 65.000.000 empfohlen) |
| `settings.useKeychainForSecrets` | `false` | Boolean | Optionale Speicherung sensibler Felder im macOS-Schlüsselbund |
| `settings.sweepDryRun` | `false` | Boolean | Empfohlener Simulationsmodus in den Einstellungen während der Testphase |

---

## Sicherheitshinweise

- **Standardmäßig lokale Klartextspeicherung (optional Vollverschlüsselung + iCloud Drive Sync)**: Seed-Phrasen und private Schlüssel werden standardmäßig als Klartext-JSON in `~/.config/cryptosweep/config.json` gespeichert (Ordner `0700`, atomares Schreiben mit `O_CREAT | O_EXCL` und `0600`). **Wenn Sie `~/.config` als Dotfiles-Repository mit Git verwalten, fügen Sie `cryptosweep/` unbedingt zur `.gitignore` hinzu.**
- **Optionale lokale AES-256-GCM-Vollverschlüsselung**: Einmal in den Einstellungen aktiviert, wird die gesamte `config.json` mittels `CommonCrypto` `PBKDF2-HMAC-SHA512` (600.000 Runden + 32 Byte Zufalls-Salt) und `CryptoKit` `AES-256-GCM` (bei jedem Speichern neue 12-Byte-Zufalls-Nonce + AAD-gebundene Metadaten) verschlüsselt. Unterstützt **Touch ID / Systemauthentifizierung zum Merken des Entsperrschlüssels** (Hinweis: Bei ad-hoc-signierten Builds liegt der abgeleitete Schlüssel im lokalen Anmeldeschlüsselbund mit anwendungsseitiger `LAContext`-Freigabe; für maximale Isolation deaktivieren Sie diese Option und geben das Master-Passwort jedes Mal manuell ein), **Auto-Sperre bei Inaktivität** und Ein-Klick-Sperre. Die CLI unterstützt verdeckte Passworteingabe im Terminal sowie Entsperrung über die Umgebungsvariable `CRYPTOSWEEP_PASSWORD_FILE`.
- **Optionaler verschlüsselter iCloud Drive Sync**: Nach Aktivierung der lokalen Vollverschlüsselung kann der verschlüsselte Container (`config.enc.json`) in `iCloud Drive/CryptoSweep/` (oder einen eigenen Ordner) synchronisiert werden – Klartext wird strikt abgelehnt. `NSFileCoordinator` übernimmt das Herunterladen von `.icloud`-Platzhaltern und den Multi-Mac-Revisionskonfliktschutz (automatisches Backup von Konfliktkopien). Übernimmt ein neuer Mac die Konfiguration eines anderen Geräts, wird der lokale Auto-Transfer-Hauptschalter standardmäßig pausiert, um parallele Doppel-Transfers zu verhindern.
- **Schutz vor beschädigter Konfiguration**: Schlägt das Einlesen fehl, wird die Originaldatei nicht überschrieben, sondern als `.corrupt-<Zeitstempel>.bak` gesichert. Gesperrte verschlüsselte Dateien werden niemals fälschlich als beschädigt eingestuft.
- **Sichere öffentliche Abfragen**: Adressabfragen und Multi-Chain-Erkennung übermitteln ausschließlich öffentliche Adressen an Nodes – niemals private Schlüssel oder Seed-Phrasen.
- **Unumkehrbarkeit von Transaktionen**: Einmal übertragene Blockchain-Transaktionen können nicht rückgängig gemacht werden. Für erste Tests empfiehlt sich der `dry-run`-Modus oder die Strategie „Melden & best.“.

---

## CI & automatische Releases

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): Führt bei jedem Push / Pull Request auf `macos-15` automatisch `./build.sh`, Signaturprüfung und `selftest` aus.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): Schreibt beim Push eines `v*`-Tags oder manuellem Start automatisch die Version, paketiert `.dmg` / `.zip` / `SHA256SUMS.txt` und veröffentlicht ein GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Projektstruktur

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 lokalisierte READMEs (insgesamt 14 Sprachen inkl. Haupt-README)
│   └── screenshots/                # Anonymisierte v1.3.0-Screenshots (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # Versions-Änderungsprotokoll
├── build.sh                        # Ein-Klick-Build, Icon-Kopie, Paketierung & Ad-hoc-Signierung
├── config.example.json             # Beispielkonfiguration
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Konfiguration, XDG-Pfade, Legacy-Migration, Adressbuch, Fiat, Schutzschalter & Ziel-Entkopplung
    ├── Crypto/                     # Reine Swift-Kryptografie & BTC/ETH/TRON-Transaktionskodierung/-signierung
    ├── Resources/
    │   ├── bip39-english.txt       # Englische BIP-39-Wortliste
    │   └── Locales/                # 14 eigenständige JSON-Sprachpakete (ohne Code erweiterbar)
    ├── Services/
    │   ├── Localization.swift      # Dynamisches Laden von Sprachpaketen, Systemsprachen-Abgleich & sichere Platzhalter-Formatierung
    │   ├── UpdateService.swift     # GitHub-Release-Prüfung, SHA-256-/Signatur-Selbsttest, atomarer Austausch & rückstandsfreie Bereinigung
    │   ├── TxService.swift         # Einheitliche Transaktionserstellung, Live-Gebühren-/Ressourcenschätzung & Broadcast
    │   ├── MonitorEngine.swift     # Geplante Überwachung, Multicall3-Fallback, Vorprüfung/Schutzschalter, Vault-Prüfung & Batch-Transfers
    │   ├── WalletGenerator.swift   # BIP-39-Cold-Vault-Erzeugung & dreifache Prüfung (Ableitung/Signatur/Disk-Rücklesen)
    │   ├── WalletResolver.swift    # Schlüsselableitung & Adress-/Parametervalidierung
    │   ├── ExplorerURL.swift       # EVM-Netzwerkvorlagen & Block-Explorer-URL-Generator
    │   ├── KeychainHelper.swift    # Optionale Speicherung im macOS-Schlüsselbund
    │   ├── ConfigCrypto.swift      # Optionale PBKDF2-SHA512 + AES-256-GCM-Vollverschlüsselung, Touch ID & Speicher-Metadaten
    │   ├── CloudSyncService.swift  # Verschlüsselter iCloud Drive Sync, Platzhalter-Download & Multi-Mac-Konfliktschutz
    │   ├── Network.swift           # Globaler Domain-Rate-Limiter, temporäre DNS-/Netzwerk-Retries & [host]-Kontext
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid-Übersicht, Contract-Abfragen & Energie-/Bandbreiten-Ressourcen
    │   ├── PriceService.swift      # CoinGecko-Batch-Kurse in CNY/USD mit Cache
    │   ├── TokenCatalog.swift      # Geprüfter Mainnet-Katalog für TRC20-/ERC20-Token
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Protokoll lesen, leeren & exportieren
    ├── UI/
    │   ├── DesignSystem.swift      # Gemeinsame Komponenten, einheitliche Formularsteuerungen, SurfaceCard, AllocationBar & MetricBar
    │   ├── PopoverView.swift       # Hauptpanel, Anteilsleiste, Tastaturkürzel, Drag-and-Drop-Sortierung & Auto-Transfer-Hinweise
    │   ├── TransferWizardView.swift# Einheitlicher 4-Schritte-Transferassistent (Assets / Ziel oder neuer Vault / Bestätigen / Ergebnis)
    │   ├── WalletDetailView.swift  # Detailansicht, TRON-Energiebalken, vollständige Adresse & Bestandsanteile
    │   ├── WalletEditorView.swift  # Kartenbasierter Wallet-Editor, Smart-Erkennung, Cold-Vault-Prüfung & Live-Bereitschaftsprüfung
    │   ├── AddressLookupView.swift # Direkte Adressguthaben-Prüfung
    │   ├── SettingsView.swift      # Zweispaltiges natives Einstellungsfenster (Allgemein / Auto-Transfer / Nodes / Adressbuch / Verschlüsselung / Über)
    │   ├── VaultSheets.swift       # Sperr-/Entsperransicht, Verschlüsselung aktivieren/ändern/deaktivieren, iCloud-Wiederherstellung & Konfliktlösung
    │   ├── EventsView.swift        # Protokoll-Filter, Export & Leeren
    │   ├── AboutView.swift         # Über-Fenster, Versionsdiagnose & MITNC-1.0-Lizenzanzeige
    │   ├── AppMain.swift           # Menüleisten-Statusfeedback, Aktualisierung nach Ruhezustand & Schließen bei Fokusverlust
    │   └── AppModel.swift          # ViewModel, Konfigurationsüberwachung & sichere Lösch-Synchronisierung
    ├── CLI.swift                   # Implementierung der CLI-Unterbefehle
    ├── SelfTest.swift              # 970 Offline-Selbsttests
    └── main.swift                  # Einstiegspunkt der Anwendung
```
