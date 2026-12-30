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
  <strong>Italiano</strong> ·
  <a href="README.vi.md">Tiếng Việt</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

Strumento leggero in puro Swift, con **zero dipendenze di terze parti**, per la barra dei menu di macOS dedicato al monitoraggio di portafogli crypto, alla consultazione degli asset e ai trasferimenti automatici sicuri. Sviluppato nativamente per macOS 13+ (Apple Silicon `arm64`), supporta la valutazione in tempo reale multi-chain per **BTC / ETH (incluse reti EVM come Arbitrum / Base / Optimism / Polygon / BNB Chain) / TRON (TRC20)**, il trasferimento guidato sicuro, l'invio automatico al raggiungimento della soglia, **il cambio a caldo tra 14 pacchetti linguistici indipendenti**, **il controllo automatico degli aggiornamenti su GitHub con aggiornamento atomico opzionale in un clic (pulizia senza residui della vecchia versione)** e la **crittografia locale dell'intero file AES-256-GCM opzionale con sincronizzazione cifrata su iCloud Drive**. Per l'elenco completo delle modifiche, consulta il [Changelog (CHANGELOG.md)](../../CHANGELOG.md).

---

## Anteprima dell'interfaccia

<p align="center">
  <img src="../screenshots/popover.jpg" alt="Pannello principale nella barra dei menu di CryptoSweep v1.3.0" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="Centro Impostazioni nativo a due colonne di CryptoSweep v1.3.0 (14 lingue e aggiornamenti)" width="49%" />
  <img src="../screenshots/about.jpg" alt="Informazioni e aggiornamenti GitHub di CryptoSweep v1.3.0" width="49%" />
</p>

> Tutti gli screenshot sopra sono anteprime anonimizzate di `v1.3.0` (con indirizzi di esempio e asset dimostrativi). Il pannello principale segue le linee guida visive a schede native di macOS 13+, integrando in alto stato di sincronizzazione iCloud, blocco in un clic e avvisi di nuove versioni, oltre a mostrare la valutazione totale degli asset (CNY / USD), la barra di ripartizione multi-token e l'interruttore dell'invio automatico; il centro Impostazioni adotta un layout nativo a due colonne con cambio lingua istantaneo tra 14 lingue, controlli segmentati orizzontali con icone e aggiornamento GitHub integrato in un clic.

---

<a id="core-features"></a>
## Funzionalità principali

- **Sempre nella barra dei menu, indicatori di stato e chiusura automatica alla perdita del focus**
  - Rimane nella barra dei menu di sistema (`LSUIElement`, nessuna icona nel Dock), con visualizzazione opzionale del valore totale compatto in formato monospaziato (`¥12.3k` / `$12.3k`), cambiando automaticamente l'icona di stato in caso di errori, raggiungimento della soglia o trasferimenti in attesa di conferma.
  - Il popover si chiude automaticamente facendo clic all'esterno o passando a un'altra applicazione; resta aperto quando sono attive finestre secondarie (modifica, ricerca, dettagli, procedura guidata, impostazioni), così da poter passare liberamente ad altre app per copiare indirizzi o chiavi.
  - Scorciatoie del pannello principale: `⌘R` aggiorna, `⌘F` cerca indirizzo, `⌘N` aggiungi portafoglio, `⌘,` Impostazioni, `⌘E` Registro eventi, `⌘Q` esci.
- **Importazione intelligente e rilevamento automatico della rete**
  - Un unico campo accetta frasi seed (mnemoniche), chiavi private estese (`xprv`/`tprv`), WIF, chiavi private esadecimali a 64 caratteri o indirizzi pubblici, derivando automaticamente i candidati (supporta `⌘V` e il pulsante degli appunti).
  - Per chiavi private e frasi seed multi-chain, interroga in parallelo i saldi degli indirizzi pubblici sulle varie reti e ordina i risultati migliori per valore.
- **Rilevamento multi-asset e accelerazione Multicall3**
  - Rileva automaticamente i principali token TRC20 / ERC20 associati allo stesso indirizzo, aggregandoli senza duplicati per `(rete, indirizzo, contratto)`; su ETH/EVM, se Blockscout non è disponibile, utilizza automaticamente **Multicall3** per interrogare in una sola `eth_call` tutti i 9 token ERC20 integrati su mainnet.
  - I token spam, airdrop o non riconosciuti vengono raggruppati separatamente, **esclusi dalla valutazione totale e bloccati per il trasferimento**.
- **Procedura guidata unificata in 4 passaggi per l'invio sicuro e tripla verifica a ciclo chiuso dei vault freddi**
  - **Passo 1 — Diagnostica di trasferibilità e orchestrazione multi-asset**: elenca voce per voce gli asset trasferibili e non trasferibili con la relativa motivazione; supporta selezione multipla, invio totale o importo specifico e riserva gas nativo; quando si inviano insieme token e moneta nativa impone l'ordine **"prima i token → poi la moneta nativa"** e avvisa del rischio di esaurimento del gas se si svuota la moneta nativa lasciando dei token sull'indirizzo.
  - **Passo 2 — Selezione di un portafoglio destinatario salvato o creazione di un nuovo vault freddo verificato**: propone in evidenza i "Vault verificati" sulla stessa rete, i portafogli salvati e la Rubrica (escludendo automaticamente il portafoglio di origine); se non esistono destinatari salvati in locale, guida direttamente alla creazione eseguendo in sequenza **verifica indipendente della derivazione da seed e chiave privata → auto-verifica offline di firma, verifica e recupero chiave pubblica Secp256k1 → rilettura e ripristino da disco locale → controllo on-chain in sola lettura della raggiungibilità (incluso avviso di indirizzo TRON non ancora attivo)**; il trasferimento è consentito solo dopo il superamento di tutti i controlli locali.
  - **Passo 3 — Conferma di commissioni in tempo reale e direzione**: recupera in tempo reale le tariffe di rete / energia e larghezza di banda TRON, mostrando con chiarezza il flusso "Portafoglio sorgente ↓ Portafoglio destinatario", l'ordine di esecuzione, le commissioni stimate e l'importo netto previsto.
  - **Passo 4 — Esecuzione sequenziale e tracciamento degli esiti**: se il trasferimento preliminare di un token fallisce, salta automaticamente l'invio della moneta nativa per preservare il gas; mostra il `txid` di ogni operazione con copia rapida e link diretto al block explorer.
- **Invio automatico al raggiungimento della soglia (pre-controlli anti-errore + pre-verifica gas on-chain + blocco automatico per errori)**
  - Prima dell'attivazione impone la verifica dei prerequisiti (chiave privata, soglia `> 0`, destinazione valida diversa dal mittente, prevenzione di cicli o trasferimenti a catena, `nativeGasReserve < threshold`); se il portafoglio non è ancora configurato correttamente, blocca l'interruttore e indirizza alla schermata di modifica per completare i dati.
  - I vault freddi destinatari sono contrassegnati per impostazione predefinita con `isVault = true` per impedirne l'invio automatico in uscita; l'eliminazione di un portafoglio locale usato come destinazione mette automaticamente in pausa e azzera la destinazione dei portafogli dipendenti, prevenendo invii involontari verso un portafoglio eliminato.
  - Prima della trasmissione esegue una pre-verifica on-chain del carburante (ad esempio, su TRON salta l'operazione se l'energia è insufficiente con `fee_limit = 0` o se i TRX non bastano a coprire il consumo, evitando di bruciare TRX inutilmente per errori `OUT_OF_ENERGY`).
  - Supporta due modalità di esecuzione — **Invio auto** (trasmissione completamente automatica) e **Notifica e conferma** (al raggiungimento della soglia invia solo una notifica ed evidenzia in arancione il pulsante "Conferma" sulla scheda) — oltre all'inclusione dei token riconosciuti sullo stesso indirizzo (prima i token, poi la moneta nativa), alla riserva gas nativo e al **blocco automatico dopo errori consecutivi**.
- **Ricerca diretta del saldo di qualsiasi indirizzo**
  - Consulta con un clic tutti gli asset, i prezzi unitari e il valore fiat totale di qualsiasi indirizzo pubblico BTC / ETH / TRON, con pulsanti "Monitora" e apertura sul block explorer; intercetta e blocca automaticamente frasi seed, chiavi private e `xprv` incollati per errore.
- **Pacchetti linguistici indipendenti (14 lingue principali + Lingua di sistema, estensibili senza codice)**
  - Include **14 file JSON linguistici indipendenti** per **cinese semplificato (`zh-Hans`), cinese tradizionale (`zh-Hant`), inglese (`en`), giapponese (`ja`), coreano (`ko`), spagnolo (`es`), francese (`fr`), tedesco (`de`), portoghese brasiliano (`pt-BR`), russo (`ru`), italiano (`it`), vietnamita (`vi`), turco (`tr`) e indonesiano (`id`)** (in `Sources/CryptoSweep/Resources/Locales/`, ciascuno con 1,339 chiavi complete 1:1 per UI e servizi), con supporto a "Lingua di sistema" e cambio a caldo immediato in "Impostazioni → Generali" senza riavvio per barra dei menu, popover, menu di sistema, ricerca indirizzi, riconoscimento intelligente, stima delle commissioni, verifica vault freddi, messaggi di errore, notifiche desktop e schermata di blocco.
  - All'avvio scansiona automaticamente `Locales/*.json` per registrare dinamicamente le lingue disponibili: per aggiungere una nuova lingua basta aggiungere un file `<lang>.json` (con `code`, `name`, `englishName`, `strings`) senza toccare alcun sorgente Swift.
- **Controllo automatico degli aggiornamenti su GitHub e aggiornamento pulito opzionale in un clic**
  - In "Impostazioni → Generali" è possibile attivare o disattivare il controllo automatico all'avvio delle nuove release su GitHub (intervallo minimo di 12 ore; notifica soltanto, senza mai installare silenziosamente), oppure consultare le note di rilascio in "Impostazioni → Info & Update" o dal badge di nuova versione nel pannello principale.
  - **Aggiornamento opzionale con un clic ("Aggiorna e riavvia")**: limita rigorosamente i download ai domini ufficiali GitHub, verifica obbligatoriamente `SHA256SUMS.txt` e, dopo l'estrazione, controlla `CFBundleIdentifier`, protezione anti-downgrade SemVer, firma del codice, architettura `arm64` e auto-verifica del binario; superati tutti i controlli, sostituisce atomicamente `.app` (con rollback automatico in caso di errore) ed **elimina immediatamente la vecchia versione e le directory temporanee**, ripulendo all'avvio anche eventuali residui di interruzioni anomale.
- **Multi-valuta fiat, multi-rete EVM, sincronizzazione cifrata opzionale e interfaccia nativa macOS unificata**
  - Il centro Impostazioni utilizza una navigazione laterale a 6 sezioni con pannello dettagli a schede a destra, supporta il passaggio tra **CNY / USD**, preimpostazioni con un clic di RPC e Chain ID per **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** e la gestione della Rubrica; tutte le 10 viste dell'app condividono un sistema di controlli nativo macOS (controlli segmentati orizzontali con icone, campi con bordo di focus, menu di selezione nativi e interruttori personalizzati).
  - Per impostazione predefinita mantiene `~/.config/cryptosweep/config.json` in chiaro (comodo per test e diagnosi), offrendo al tempo stesso la **crittografia locale opzionale dell'intero file con AES-256-GCM** (sblocco con Touch ID + blocco automatico per inattività), la **sincronizzazione cifrata bidirezionale su iCloud Drive** (con gestione dei conflitti multi-Mac e protezione anti-invio concorrente su più dispositivi) e l'opzione di archiviazione nel Portachiavi macOS per i singoli segreti.
  - Limitatore globale di frequenza per dominio `HostRateLimiter`, retry con backoff per errori DNS/rete transitori e `429 / 5xx` sulle sole richieste in sola lettura (con prefisso errore `[host]`, **le transazioni trasmesse non vengono mai ritentate automaticamente**), recupero rapido in `30s` in caso di errori all'avvio e aggiornamento automatico al risveglio dallo stop di macOS.

---

## Reti supportate e catalogo integrato dei token su mainnet

| Rete | Asset nativo | Token integrati con quotazione (contratti mainnet verificati) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, supporto mainnet e testnet) | — |
| Ethereum & EVM | `ETH` (EIP-1559; supporta Arbitrum / Base / Optimism / Polygon / BNB Chain e altre) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> È possibile aggiungere contratti personalizzati ERC20 / TRC20 modificando il portafoglio o il file di configurazione.

---

## Installazione e compilazione

### Metodo 1: Download da GitHub Releases

Vai nella sezione **Releases**, scarica `CryptoSweep-vX.Y.Z-macos-arm64.dmg` oppure `.zip` e sposta l'app in `/Applications`.

Poiché i pacchetti rilasciati usano una **firma locale ad-hoc** (non notarizzati con certificato Apple Developer a pagamento), se al primo avvio macOS mostra "Impossibile verificare lo sviluppatore", esegui:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Metodo 2: Compilazione dai sorgenti

Requisiti: macOS 13.0+, Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Utilizzo da riga di comando (CLI)

| Comando | Descrizione |
| --- | --- |
| `cryptosweep` | Avvia l'app GUI nella barra dei menu |
| `cryptosweep selftest` | Esegue l'auto-test offline di crittografia e logica principale (**970 controlli**) |
| `cryptosweep lookup <indirizzo>` | Interroga direttamente asset e valutazione fiat corrente di qualsiasi indirizzo pubblico BTC / ETH / TRON (con Multicall3) |
| `cryptosweep check` | Riutilizza il motore di monitoraggio in sola lettura per verificare i saldi multi-token di tutti i portafogli e il totale deduplicato |
| `cryptosweep derive` | Verifica la configurazione e stampa gli indirizzi derivati per ciascun portafoglio |
| `cryptosweep --tick` | Esegue un singolo ciclo di monitoraggio in modalità headless (inclusa la valutazione dell'invio automatico) e termina |
| `cryptosweep --sweep <ID-portafoglio>` | Avvia in modalità headless il trasferimento del portafoglio indicato verso la destinazione associata |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Genera un nuovo portafoglio (per impostazione predefinita non mostra frase seed né chiave privata) |

---

## Configurazione e limiti di frequenza predefiniti

Per impostazione predefinita i file di configurazione risiedono nella directory standard XDG (sovrascrivibile tramite le variabili d'ambiente `XDG_CONFIG_HOME` e `CRYPTOSWEEP_CONFIG`):

```text
~/.config/cryptosweep/config.json   # Portafogli e impostazioni (in chiaro di default; crittografia AES-256-GCM opzionale)
~/.config/cryptosweep/storage.json  # Metadati locali non sensibili di avvio (ID dispositivo, crittografia/sync iCloud/blocco, creato al bisogno)
~/.config/cryptosweep/events.log    # Registro locale di esecuzione e trasferimenti (escluso dalla sincronizzazione iCloud)
```

> Se nel nuovo percorso non è ancora presente alcuna configurazione e vengono rilevati i file legacy `config.json` / `storage.json` / `events.log` in `~/Library/Application Support/CryptoSweep/`, all'avvio vengono migrati in sicurezza tramite copia con permessi `0600` (senza eliminare i file originali).

| Opzione | Valore predefinito | Limite / intervallo | Descrizione |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Valuta fiat mostrata nella GUI e nella CLI |
| `settings.language` | `"system"` | `"system"` o codice pacchetto linguistico | Lingua dell'interfaccia (14 pacchetti JSON integrati, estensibili dinamicamente) |
| `settings.autoCheckUpdates` | `true` | Booleano | Controllo automatico delle nuove release GitHub all'avvio (solo notifica, mai installazione silenziosa) |
| `settings.checkIntervalSeconds` | `120` s | `60...3600` s | Intervallo di polling automatico; minimo 60 s per evitare limiti sui nodi pubblici |
| `providers.priceCacheSeconds` | `120` s | `60...600` s | Durata della cache delle quotazioni CoinGecko |
| Raffreddamento aggiornamento manuale | `15` s | Limite minimo fisso | Impedisce picchi di richieste dovuti a clic ripetuti su Aggiorna |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Trasmissione automatica alla soglia oppure solo notifica con evidenziazione in attesa di conferma manuale |
| `settings.maxConsecutiveAutoTransferFailures` | `3` | `1...10` | Mette in pausa automaticamente l'invio automatico del portafoglio al raggiungimento degli errori consecutivi |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Limite massimo di energia per chiamate TRC20 (inclusi staking e consumo TRX; 0 fa fallire le chiamate TRC20; consigliato ≥ 65,000,000 per destinatari non attivi) |
| `settings.useKeychainForSecrets` | `false` | Booleano | Archiviazione opzionale dei campi sensibili nel Portachiavi di macOS |
| `settings.sweepDryRun` | `false` | Booleano | Consigliato attivare la modalità simulata (`dry-run`) nelle Impostazioni durante i test |

---

## Note sulla sicurezza

- **Archiviazione locale in chiaro predefinita (con crittografia completa opzionale + sincronizzazione iCloud Drive)**: per impostazione predefinita frasi seed e chiavi private vengono salvate come JSON in chiaro in `~/.config/cryptosweep/config.json` (directory `0700`, scrittura atomica `O_CREAT | O_EXCL` con permessi `0600`); **se gestisci i dotfiles di `~/.config` con Git, aggiungi sempre `cryptosweep/` a `.gitignore`.**
- **Crittografia locale opzionale dell'intero file AES-256-GCM**: una volta attivata con un clic nelle Impostazioni, cifra l'intero `config.json` tramite `CommonCrypto` `PBKDF2-HMAC-SHA512` (600,000 iterazioni + salt casuale da 32 byte) e `CryptoKit` `AES-256-GCM` (nuovo Nonce casuale da 12 byte a ogni salvataggio + metadati associati tramite AAD); supporta lo **sblocco memorizzato con Touch ID / autenticazione di sistema** (nota: la build firmata ad-hoc salva la chiave derivata nel Portachiavi di login locale protetta a livello applicativo da `LAContext`; per il massimo isolamento, disattiva lo sblocco memorizzato e inserisci la password principale ogni volta), il **blocco automatico per inattività** e il blocco manuale immediato; la CLI supporta l'inserimento password senza eco da terminale o tramite la variabile d'ambiente `CRYPTOSWEEP_PASSWORD_FILE`.
- **Sincronizzazione cifrata opzionale su iCloud Drive**: dopo aver attivato la crittografia locale, puoi sincronizzare la busta cifrata (`config.enc.json`) in `iCloud Drive/CryptoSweep/` (cartella personalizzabile), rifiutando sempre di sincronizzare file in chiaro; utilizza `NSFileCoordinator` per gestire il download dei segnaposto `.icloud` e i conflitti di revisione tra più Mac (salvando automaticamente una copia di backup del conflitto); quando un nuovo Mac importa la configurazione di un altro dispositivo, mette in pausa per impostazione predefinita l'interruttore generale locale dell'invio automatico per evitare trasferimenti duplicati concorrenti.
- **Protezione contro configurazioni corrotte**: in caso di errore di parsing il file originale non viene mai sovrascritto, ma viene creato un backup `.corrupt-<timestamp>.bak`; un file cifrato in stato bloccato non viene mai interpretato erroneamente come corrotto.
- **Sicurezza delle ricerche pubbliche**: la ricerca dei saldi per indirizzo e il rilevamento multi-chain inviano ai nodi esclusivamente indirizzi pubblici, senza mai trasmettere chiavi private o frasi seed.
- **Rischio di irreversibilità**: una transazione blockchain trasmessa non può essere annullata; per i primi test si consiglia di attivare prima la modalità `dry-run` o passare alla strategia "Notifica e conferma".

---

## CI e rilascio automatico

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): a ogni push / PR esegue automaticamente su `macos-15` `./build.sh`, la verifica della firma e `selftest`.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): al push di un tag `v*` o tramite avvio manuale imposta automaticamente la versione, crea `.dmg` / `.zip` / `SHA256SUMS.txt` e pubblica la GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Struttura del progetto

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 README multilingua (14 lingue totali con il README principale)
│   └── screenshots/                # Screenshot anonimizzati v1.3.0 (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # Cronologia delle versioni
├── build.sh                        # Compilazione in un comando, copia icone, pacchettizzazione e firma ad-hoc
├── config.example.json             # Configurazione di esempio
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Configurazione, percorsi XDG, migrazione legacy, Rubrica, fiat, blocco errori e scollegamento dipendenze
    ├── Crypto/                     # Crittografia in puro Swift e codifica/firma transazioni BTC/ETH/TRON
    ├── Resources/
    │   ├── bip39-english.txt       # Lista parole BIP-39 in inglese
    │   └── Locales/                # 14 pacchetti linguistici JSON indipendenti (estensibili senza codice)
    ├── Services/
    │   ├── Localization.swift      # Caricamento dinamico dei pacchetti, rilevamento lingua di sistema e formattazione sicura a singolo passaggio
    │   ├── UpdateService.swift     # Controllo GitHub Release, verifica SHA-256/firma, sostituzione atomica e pulizia senza residui
    │   ├── TxService.swift         # Costruzione unificata transazioni, stima commissioni/risorse in tempo reale, calcolo tariffe sicure e trasmissione
    │   ├── MonitorEngine.swift     # Monitoraggio periodico, fallback Multicall3, pre-controlli/blocco errori, verifica vault freddi e invio multiplo
    │   ├── WalletGenerator.swift   # Generazione vault freddi BIP-39 e tripla verifica a ciclo chiuso (derivazione/firma/rilettura disco)
    │   ├── WalletResolver.swift    # Derivazione chiavi e validazione indirizzi/parametri
    │   ├── ExplorerURL.swift       # Preset reti EVM e generazione link ai block explorer
    │   ├── KeychainHelper.swift    # Archiviazione opzionale nel Portachiavi di macOS
    │   ├── ConfigCrypto.swift      # Crittografia opzionale PBKDF2-SHA512 + AES-256-GCM dell'intero file, sblocco Touch ID e metadati di archiviazione
    │   ├── CloudSyncService.swift  # Sincronizzazione cifrata su iCloud Drive, download segnaposto e gestione conflitti multi-Mac
    │   ├── Network.swift           # Limite di frequenza globale per dominio, retry DNS/rete transitori e contesto [host]
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # Panoramica TRONGrid, query contratti e risorse energia/banda
    │   ├── PriceService.swift      # Quotazioni batch CoinGecko in CNY/USD e gestione cache
    │   ├── TokenCatalog.swift      # Catalogo verificato dei token TRC20 / ERC20 su mainnet
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Lettura, scrittura, cancellazione ed esportazione dei log
    ├── UI/
    │   ├── DesignSystem.swift      # Componenti condivisi, controlli form unificati, SurfaceCard, AllocationBar e MetricBar
    │   ├── PopoverView.swift       # Pannello principale, barra di ripartizione, scorciatoie, riordino drag-and-drop e avvisi anti-errore invio auto
    │   ├── TransferWizardView.swift# Procedura guidata unificata in 4 passaggi (diagnostica/destinazione o nuovo vault/conferma/esecuzione)
    │   ├── WalletDetailView.swift  # Pagina dettagli, barra energia TRON, indirizzo completo e ripartizione asset
    │   ├── WalletEditorView.swift  # Aggiunta/modifica portafoglio a schede, rilevamento intelligente, creazione vault verificato e controllo prontezza live
    │   ├── AddressLookupView.swift # Ricerca diretta del saldo di un indirizzo
    │   ├── SettingsView.swift      # Centro Impostazioni nativo a due colonne (Generali/Invio auto/Nodi/Rubrica/Crittografia/Info)
    │   ├── VaultSheets.swift       # Schermata blocco/sblocco, attivazione/cambio/disattivazione crittografia, ripristino iCloud e risoluzione conflitti
    │   ├── EventsView.swift        # Filtro, esportazione e pulizia del registro eventi
    │   ├── AboutView.swift         # Finestra Informazioni, diagnostica versione e testo licenza MITNC-1.0
    │   ├── AppMain.swift           # Stato barra dei menu, aggiornamento al risveglio dallo stop e chiusura automatica alla perdita del focus
    │   └── AppModel.swift          # View model, osservazione configurazione e gestione sicura delle eliminazioni con dipendenze
    ├── CLI.swift                   # Implementazione dei sottocomandi CLI
    ├── SelfTest.swift              # 970 auto-test offline
    └── main.swift                  # Punto di ingresso dell'applicazione
```
