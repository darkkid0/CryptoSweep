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
  <strong>Français</strong><br />
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt-BR.md">Português (Brasil)</a> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.it.md">Italiano</a> ·
  <a href="README.vi.md">Tiếng Việt</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

Utilitaire léger de barre des menus pour macOS écrit en pur Swift, **sans aucune dépendance tierce**, dédié à la surveillance de portefeuilles crypto, à la consultation de soldes et au transfert automatique sécurisé. Conçu nativement pour macOS 13+ (Apple Silicon `arm64`), il prend en charge la valorisation multi-chaînes en temps réel **BTC / ETH (ainsi qu'Arbitrum, Base, Optimism, Polygon, BNB Chain et autres réseaux EVM) / TRON (TRC20)**, un assistant de transfert sécurisé, le transfert automatique sur seuil, **le changement à chaud de 14 langues via des packs autonomes**, **la vérification automatique des mises à jour GitHub avec mise à jour atomique facultative en un clic (suppression sans résidu des anciennes versions)**, ainsi que le **chiffrement local intégral AES-256-GCM facultatif avec synchronisation chiffrée iCloud Drive**. Consultez l'historique complet dans le [journal des modifications (CHANGELOG.md)](../../CHANGELOG.md).

---

## Aperçu de l'interface

<p align="center">
  <img src="../screenshots/popover.jpg" alt="Panneau principal de la barre des menus CryptoSweep v1.3.0" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="Centre de réglages natif à deux colonnes CryptoSweep v1.3.0 (14 langues et mises à jour)" width="49%" />
  <img src="../screenshots/about.jpg" alt="Fenêtre À propos de CryptoSweep v1.3.0 et mises à jour GitHub" width="49%" />
</p>

> Toutes les captures ci-dessus sont des démonstrations anonymisées de `v1.3.0` (adresses d'exemple et actifs de démonstration). Le panneau principal adopte le langage visuel natif en cartes de macOS 13+ et regroupe en haut l'état de synchronisation iCloud, le verrouillage en un clic et l'alerte de nouvelle version, avec valorisation totale (CNY / USD), barre de répartition multi-actifs et interrupteur de transfert automatique ; le centre de réglages propose une navigation native à deux colonnes avec changement instantané de 14 langues, contrôles segmentés horizontaux à icônes et mise à jour GitHub en un clic intégrée.

---

<a id="core-features"></a>
## Fonctionnalités principales

- **Résident dans la barre des menus, indicateurs d'état et fermeture automatique hors focus**
  - Reste discret dans la barre des menus (`LSUIElement`, aucune icône dans le Dock), avec affichage facultatif de la valorisation compacte en police à chasse fixe (`¥12.3k` / `$12.3k`) et changement automatique d'icône en cas d'anomalie, de seuil atteint ou de transfert en attente de confirmation.
  - Se referme automatiquement lors d'un clic extérieur ou d'un changement d'application, mais reste ouvert lorsqu'une fenêtre secondaire (édition, recherche, détail, assistant ou réglages) est ouverte afin de copier facilement une adresse ou une clé depuis une autre app.
  - Raccourcis du panneau principal : `⌘R` actualiser, `⌘F` rechercher une adresse, `⌘N` ajouter un portefeuille, `⌘,` réglages, `⌘E` journal d'événements, `⌘Q` quitter.
- **Importation intelligente et détection automatique de chaîne**
  - Collez dans un champ unique une phrase mnémonique, une clé privée étendue (`xprv`/`tprv`), une clé WIF, une clé privée hexadécimale de 64 caractères ou une adresse publique pour dériver automatiquement les candidats (avec `⌘V` et bouton Presse-papiers).
  - Les clés privées et phrases mnémoniques multi-chaînes interrogent en parallèle les soldes des adresses publiques sur chaque réseau et classent les propositions par valeur décroissante.
- **Détection multi-jetons et accélération Multicall3**
  - Découvre automatiquement les principaux jetons TRC20 / ERC20 d'une même adresse avec déduplication et agrégation par `(chaîne, adresse, contrat)` ; sur ETH/EVM, si Blockscout est indisponible, bascule automatiquement sur un seul appel `eth_call` **Multicall3** interrogeant en lot les 9 jetons ERC20 mainnet intégrés.
  - Les jetons indésirables, airdrops ou non reconnus sont regroupés à part, **exclus de la valorisation totale et interdits de transfert**.
- **Assistant unifié de transfert sécurisé en 4 étapes et vérification en triple boucle fermée des coffres froids**
  - **① Diagnostic de transférabilité et orchestration multi-actifs** : liste chaque actif transférable ou non avec son motif, prend en charge la sélection multiple, « Tout envoyer » ou un montant précis, ainsi que la réserve minimale de gas en actif natif ; lors d'un envoi simultané de jetons et d'actif natif, impose l'ordre **« Jetons d'abord → Actif natif ensuite »** et avertit du risque de panne de carburant si l'actif natif est vidé alors que des jetons subsistent.
  - **② Sélection d'un portefeuille destinataire enregistré ou création d'un coffre froid vérifié** : met en avant les « Coffres vérifiés », portefeuilles enregistrés et entrées du carnet d'adresses de la même chaîne (en excluant automatiquement le portefeuille émetteur) ; si aucun destinataire local n'existe, guide la création et exécute **vérification indépendante de dérivation mnémonique/clé privée → autotest hors ligne de signature/vérification/récupération de clé publique Secp256k1 → vérification aller-retour par relecture disque → contrôle on-chain en lecture seule (avec avis de compte TRON non activé)** ; les fonds ne peuvent être envoyés qu'après validation complète de tous les contrôles locaux.
  - **③ Frais en temps réel et confirmation du sens de transfert** : récupère en direct les frais de chaque transaction ou l'énergie/bande passante TRON et affiche clairement le flux « Depuis ↓ Vers », l'ordre d'exécution, les frais estimés et le montant net attendu.
  - **④ Exécution séquentielle et suivi des résultats** : si un transfert de jeton préalable échoue, l'envoi de l'actif natif est automatiquement ignoré afin de préserver le gas ; chaque opération affiche son `txid` avec copie rapide et lien vers l'explorateur de blocs.
- **Transfert automatique sur seuil (garde-fous préalables + pré-vérification on-chain du carburant + disjoncteur)**
  - Contrôle impérativement les prérequis avant activation (clé privée présente, seuil `> 0`, destinataire valide différent de la source, protection anti-boucle et anti-chaînage, `nativeGasReserve < threshold`) ; en cas de configuration incomplète, bloque l'interrupteur et ouvre l'éditeur pour la finaliser.
  - Les coffres froids destinataires sont marqués par défaut `isVault = true` afin d'interdire tout transfert sortant automatique ; la suppression d'un portefeuille local utilisé comme destinataire met automatiquement en pause et efface la cible des portefeuilles dépendants pour éviter tout envoi vers un portefeuille supprimé.
  - Effectue une pré-vérification on-chain du carburant avant diffusion (par exemple, ignore l'envoi si l'énergie TRON est insuffisante avec `fee_limit = 0` ou si le solde TRX ne couvre pas le brûlage, évitant un échec `OUT_OF_ENERGY` qui brûlerait du TRX pour rien).
  - Prend en charge deux modes — **Envoi auto / Notifier & conf.** (en mode notification, envoie une alerte et met en évidence le bouton orange « Confirmer » sur la carte) —, le balayage complémentaire des jetons reconnus de la même adresse (jetons d'abord, actif natif ensuite), la réserve minimale de gas natif et le **disjoncteur automatique après échecs consécutifs**.
- **Consultation directe du solde de n'importe quelle adresse**
  - Consulte en un clic l'ensemble des actifs, cours unitaires et valorisation fiat actuelle de toute adresse publique BTC / ETH / TRON, avec bouton « Surveiller » et lien explorateur ; intercepte automatiquement les phrases mnémoniques, clés privées ou `xprv` collées par erreur.
- **Packs linguistiques autonomes (14 langues majeures + Langue système, extensibles sans code)**
  - Embarque **14 packs JSON indépendants** dans `Sources/CryptoSweep/Resources/Locales/` (**chinois simplifié (`zh-Hans`), chinois traditionnel (`zh-Hant`), anglais (`en`), japonais (`ja`), coréen (`ko`), espagnol (`es`), français (`fr`), allemand (`de`), portugais (Brésil) (`pt-BR`), russe (`ru`), italien (`it`), vietnamien (`vi`), turc (`tr`) et indonésien (`id`)**, chacun contenant **1,339** chaînes complètes 1:1 d'interface et de services). Prend en charge « Langue système » et le changement instantané dans « Réglages → Général » : barre des menus, panneau, menus système, recherche d'adresse, détection intelligente, estimation des frais, vérification de coffre froid, erreurs, notifications et écran de verrouillage se mettent à jour sans redémarrage.
  - Au lancement, l'application analyse automatiquement `Locales/*.json` pour enregistrer les langues dynamiquement ; ajouter une nouvelle langue ne nécessite qu'un fichier `<lang>.json` (`code`, `name`, `englishName`, `strings`), sans toucher au code Swift.
- **Vérification automatique des mises à jour GitHub et mise à jour propre facultative en un clic**
  - Activez ou désactivez dans « Réglages → Général » la recherche automatique de nouvelles versions sur GitHub Releases au démarrage (délai minimal de 12 h, notification uniquement, jamais d'installation silencieuse), et consultez les notes de version dans « Réglages → À propos » ou via le badge de nouvelle version du panneau principal.
  - **Mise à jour et relance facultatives en un clic** : restreintes aux domaines officiels GitHub, avec contrôle obligatoire de `SHA256SUMS.txt` puis vérification après extraction de `CFBundleIdentifier`, protection anti-rétrogradation SemVer, signature de code, architecture `arm64` et autotest d'exécution du binaire ; une fois toutes les vérifications réussies, remplace le bundle `.app` de manière atomique (restauration automatique en cas d'échec) et **supprime immédiatement l'ancienne version ainsi que les répertoires temporaires**, tout en nettoyant au démarrage d'éventuels résidus d'interruption anormale pour ne laisser aucune trace sur la machine.
- **Multi-devises fiat, réseaux EVM multiples, synchronisation chiffrée facultative et interface macOS native unifiée**
  - Le centre de réglages associe une barre latérale de 6 onglets et des cartes de détail à droite, permettant de basculer entre **CNY / USD**, de préremplir en un clic les RPC et Chain ID **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** et de gérer le carnet d'adresses ; les 10 vues de l'application partagent un système de contrôles natifs macOS homogène (contrôles segmentés horizontaux à icônes, champs à anneau de focus, sélecteurs natifs et interrupteurs dédiés).
  - Conserve par défaut `~/.config/cryptosweep/config.json` en clair (pratique pour les tests et le diagnostic), tout en proposant de manière **facultative** le **chiffrement intégral AES-256-GCM** (déverrouillage Touch ID + verrouillage automatique après inactivité), la **synchronisation bidirectionnelle chiffrée iCloud Drive** (avec gestion des conflits multi-Mac et garde-fou anti-double transfert automatique simultané) et le stockage par portefeuille dans le Trousseau macOS.
  - Limiteur de débit global par domaine `HostRateLimiter`, nouvelles tentatives exponentielles pour les requêtes en lecture seule en cas d'erreurs DNS/réseau transitoires ou `429 / 5xx` (préfixées par `[host]` ; **la diffusion d'une transaction n'est jamais relancée automatiquement**), auto-rétablissement rapide en `30s` après échec au démarrage et actualisation automatique au réveil de macOS.

---

## Chaînes prises en charge et catalogue intégré de jetons mainnet

| Chaîne | Actif natif | Jetons valorisés intégrés (contrats mainnet vérifiés) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, mainnet & testnet) | — |
| Ethereum & EVM | `ETH` (EIP-1559 ; compatible Arbitrum, Base, Optimism, Polygon, BNB Chain, etc.) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Des contrats ERC20 / TRC20 personnalisés peuvent être ajoutés lors de l'édition d'un portefeuille ou dans le fichier de configuration.

---

## Installation et compilation

### Méthode 1 : Télécharger depuis GitHub Releases

Rendez-vous dans **Releases** et téléchargez `CryptoSweep-vX.Y.Z-macos-arm64.dmg` ou `.zip`, puis placez l'application dans `/Applications`.

Les archives publiées utilisant une **signature locale ad-hoc** (sans notarisation via un compte Apple Developer payant), si macOS affiche « développeur non vérifié » au premier lancement, exécutez :

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Méthode 2 : Compiler depuis les sources

Prérequis : macOS 13.0+ et Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Utilisation en ligne de commande (CLI)

| Commande | Description |
| --- | --- |
| `cryptosweep` | Lance l'application GUI dans la barre des menus |
| `cryptosweep selftest` | Exécute la suite d'autotests hors ligne de cryptographie et de logique centrale (**970 tests**) |
| `cryptosweep lookup <adresse>` | Consulte directement les avoirs et la valorisation fiat de toute adresse publique BTC / ETH / TRON (avec Multicall3) |
| `cryptosweep check` | Réutilise le moteur de surveillance en lecture seule pour interroger tous les soldes multi-actifs et la valorisation dédupliquée |
| `cryptosweep derive` | Valide la configuration et affiche les adresses dérivées de chaque portefeuille |
| `cryptosweep --tick` | Exécute un cycle de surveillance sans interface (évaluation du transfert automatique incluse) puis quitte |
| `cryptosweep --sweep <ID-portefeuille>` | Déclenche sans interface le transfert du portefeuille indiqué vers sa cible configurée |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Génère un nouveau portefeuille (n'affiche pas la phrase mnémonique ni la clé privée par défaut) |

---

## Configuration et limites de fréquence par défaut

Les fichiers de configuration résident par défaut dans le répertoire XDG (surchargeable via les variables d'environnement `XDG_CONFIG_HOME` et `CRYPTOSWEEP_CONFIG`) :

```text
~/.config/cryptosweep/config.json   # Portefeuilles et réglages (clair par défaut ; chiffrement intégral AES-256-GCM facultatif)
~/.config/cryptosweep/storage.json  # Métadonnées locales non sensibles d'amorçage (ID d'appareil, chiffrement/iCloud/verrouillage, créé au besoin)
~/.config/cryptosweep/events.log    # Journal local d'exécution et de transferts (exclu de la synchro iCloud)
```

> Si aucun fichier n'existe encore dans le nouvel emplacement et qu'une ancienne installation est détectée dans `~/Library/Application Support/CryptoSweep/` (`config.json` / `storage.json` / `events.log`), l'application effectue automatiquement au démarrage une copie de migration sécurisée en mode `0600` (sans supprimer les anciens fichiers).

| Paramètre | Valeur par défaut | Minimum / Plage | Description |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Devise fiat affichée dans l'interface et la CLI |
| `settings.language` | `"system"` | `"system"` ou code de pack | Langue de l'interface (14 packs JSON indépendants intégrés, extensibles dynamiquement) |
| `settings.autoCheckUpdates` | `true` | Booléen | Vérification automatique des nouvelles versions GitHub au démarrage (notification seule, sans installation silencieuse) |
| `settings.checkIntervalSeconds` | `120` s | `60...3600` s | Intervalle de sondage automatique ; minimum 60 s pour éviter le bridage des nœuds publics |
| `providers.priceCacheSeconds` | `120` s | `60...600` s | Durée de cache des cours CoinGecko |
| Délai d'actualisation manuelle | `15` s | Plancher fixe | Évite les rafales de requêtes lors d'actualisations répétées |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Diffusion automatique au seuil ou simple notification avec confirmation manuelle |
| `settings.maxConsecutiveAutoTransferFailures` | `3` fois | `1...10` fois | Met automatiquement en pause le transfert auto du portefeuille après ce nombre d'échecs consécutifs |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Plafond total d'énergie des appels TRC20 (staking + brûlage ; 0 provoque l'échec TRC20 ; ≥ 65,000,000 recommandé vers un compte non activé) |
| `settings.useKeychainForSecrets` | `false` | Booléen | Option permettant de stocker les champs sensibles dans le Trousseau macOS |
| `settings.sweepDryRun` | `false` | Booléen | Il est recommandé d'activer le mode simulation (`dry-run`) dans les réglages lors des tests |

---

## Consignes de sécurité

- **Stockage local en clair par défaut (chiffrement intégral + iCloud Drive facultatifs)** : les phrases mnémoniques et clés privées sont enregistrées par défaut en JSON clair dans `~/.config/cryptosweep/config.json` (répertoire `0700`, écriture atomique `O_CREAT | O_EXCL` + `0600`). **Si vous versionnez vos dotfiles `~/.config` avec Git, veillez impérativement à ajouter `cryptosweep/` dans `.gitignore`.**
- **Chiffrement intégral AES-256-GCM facultatif** : activable en un clic dans les réglages, il chiffre tout `config.json` via `CommonCrypto` `PBKDF2-HMAC-SHA512` (600,000 itérations + sel aléatoire de 32 octets) et `CryptoKit` `AES-256-GCM` (Nonce aléatoire de 12 octets renouvelé à chaque enregistrement + métadonnées liées par AAD). Prend en charge la **mémorisation du déverrouillage Touch ID / authentification système** (remarque : sur les builds signés ad-hoc, la clé dérivée est stockée dans le Trousseau de session local et contrôlée au niveau applicatif par `LAContext` ; pour une isolation maximale, décochez la mémorisation et saisissez le mot de passe principal à chaque fois), le **verrouillage automatique après inactivité** et le verrouillage en un clic ; la CLI prend en charge la saisie masquée en terminal ou la variable `CRYPTOSWEEP_PASSWORD_FILE`.
- **Synchronisation chiffrée iCloud Drive facultative** : une fois le chiffrement local activé, l'enveloppe chiffrée (`config.enc.json`) peut être synchronisée vers `iCloud Drive/CryptoSweep/` (dossier personnalisable), tout fichier en clair étant systématiquement refusé. Utilise `NSFileCoordinator` pour télécharger les fichiers fictifs `.icloud` et gérer les conflits de révision multi-appareils (sauvegarde automatique des copies en conflit) ; lorsqu'un nouveau Mac récupère la configuration d'un autre appareil, l'interrupteur principal local de transfert automatique est mis en pause par défaut afin d'éviter des transferts simultanés en double.
- **Protection contre la corruption de configuration** : en cas d'échec d'analyse, le fichier d'origine n'est jamais écrasé et une sauvegarde `.corrupt-<horodatage>.bak` est créée ; un fichier chiffré verrouillé n'est jamais confondu avec un fichier corrompu.
- **Sécurité des requêtes publiques** : la recherche de solde et la détection multi-chaînes n'envoient que des adresses publiques aux nœuds, jamais de clé privée ni de phrase mnémonique.
- **Risque d'irréversibilité** : une transaction blockchain diffusée ne peut pas être annulée ; lors des premiers essais, activez `dry-run` ou choisissez la stratégie « Notifier & conf. ».

---

## CI et publication automatique

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml) : à chaque push / PR, exécute automatiquement `./build.sh`, le contrôle de signature et `selftest` sur `macos-15`.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml) : lors d'un push d'étiquette `v*` ou d'un déclenchement manuel, injecte automatiquement le numéro de version, génère `.dmg` / `.zip` / `SHA256SUMS.txt` et publie la GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Structure du projet

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 README multilingues (14 langues au total avec le README principal)
│   └── screenshots/                # Captures anonymisées v1.3.0 (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # Licence MIT + NO CLAUDE (MITNC-1.0)
├── CHANGELOG.md                    # Journal des versions
├── build.sh                        # Compilation tout-en-un, copie d'icône, empaquetage et signature ad-hoc
├── config.example.json             # Exemple de configuration
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Configuration, chemins XDG, migration, carnet, fiat, disjoncteur et dissociation
    ├── Crypto/                     # Cryptographie en pur Swift et encodage/signature BTC/ETH/TRON
    ├── Resources/
    │   ├── bip39-english.txt       # Liste de mots BIP-39 en anglais
    │   └── Locales/                # 14 packs linguistiques JSON autonomes (extensibles sans code)
    ├── Services/
    │   ├── Localization.swift      # Chargement dynamique des packs, détection système et formatage sûr en une passe
    │   ├── UpdateService.swift     # Vérification GitHub Release, contrôles SHA-256/signature, remplacement atomique et nettoyage total
    │   ├── TxService.swift         # Construction unifiée de transactions, estimation frais/ressources et diffusion
    │   ├── MonitorEngine.swift     # Surveillance périodique, secours Multicall3, pré-contrôles/disjoncteur, coffres froids et envois en lot
    │   ├── WalletGenerator.swift   # Génération BIP-39 de coffres froids et vérification en triple boucle fermée (dérivation/signature/disque)
    │   ├── WalletResolver.swift    # Dérivation des clés et validation des adresses/paramètres
    │   ├── ExplorerURL.swift       # Préréglages de réseaux EVM et liens d'explorateurs de blocs
    │   ├── KeychainHelper.swift    # Stockage facultatif dans le Trousseau macOS
    │   ├── ConfigCrypto.swift      # Chiffrement intégral facultatif PBKDF2-SHA512 + AES-256-GCM, Touch ID et métadonnées de stockage
    │   ├── CloudSyncService.swift  # Synchronisation chiffrée iCloud Drive, téléchargement de fichiers fictifs et gestion des conflits
    │   ├── Network.swift           # Limitation de débit globale par hôte, reprises DNS/réseau transitoires et contexte [host]
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # Vue d'ensemble TRONGrid, appels de contrats et ressources énergie/bande passante
    │   ├── PriceService.swift      # Cotations groupées CNY/USD via CoinGecko avec mise en cache
    │   ├── TokenCatalog.swift      # Catalogue vérifié de jetons mainnet TRC20 / ERC20
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Lecture, écriture, effacement et exportation du journal
    ├── UI/
    │   ├── DesignSystem.swift      # Composants partagés, contrôles de formulaire unifiés, SurfaceCard, AllocationBar et MetricBar
    │   ├── PopoverView.swift       # Panneau principal, barre de répartition, raccourcis, tri par glisser-déposer et alertes transfert auto
    │   ├── TransferWizardView.swift# Assistant unifié en 4 étapes (diagnostic/sélection ou création vérifiée/confirmation/exécution)
    │   ├── WalletDetailView.swift  # Vue détaillée, barre d'énergie TRON, adresse complète et répartition des avoirs
    │   ├── WalletEditorView.swift  # Ajout/édition en cartes, détection intelligente, coffre froid vérifié et contrôles en direct
    │   ├── AddressLookupView.swift # Consultation directe de solde par adresse
    │   ├── SettingsView.swift      # Centre de réglages natif à deux colonnes (Général/Transfert auto/Nœuds/Carnet/Chiffrement/À propos)
    │   ├── VaultSheets.swift       # Verrouillage/déverrouillage, activer/modifier/désactiver le chiffrement, restauration iCloud et conflits
    │   ├── EventsView.swift        # Filtrage, exportation et effacement du journal
    │   ├── AboutView.swift         # Fenêtre À propos, informations de diagnostic et licence MITNC-1.0
    │   ├── AppMain.swift           # Retour d'état barre des menus, actualisation au réveil et fermeture hors focus
    │   └── AppModel.swift          # Modèle de vue, surveillance de configuration et dissociation sécurisée lors des suppressions
    ├── CLI.swift                   # Implémentation des sous-commandes CLI
    ├── SelfTest.swift              # 970 autotests hors ligne
    └── main.swift                  # Point d'entrée de l'application
```
