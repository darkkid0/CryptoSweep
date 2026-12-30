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
  <strong>Español</strong> ·
  <a href="README.fr.md">Français</a><br />
  <a href="README.de.md">Deutsch</a> ·
  <a href="README.pt-BR.md">Português (Brasil)</a> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.it.md">Italiano</a> ·
  <a href="README.vi.md">Tiếng Việt</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

Herramienta ligera de barra de menús para macOS escrita en Swift puro, con **cero dependencias de terceros**, para monitorizar carteras cripto, consultar saldos y realizar transferencias automáticas seguras. Diseñada de forma nativa para macOS 13+ (Apple Silicon `arm64`), ofrece valoración en tiempo real multicadena para **BTC / ETH (incluidas Arbitrum, Base, Optimism, Polygon, BNB Chain y otras redes EVM) / TRON (TRC20)**, asistente guiado de transferencias seguras, envíos automáticos al superar un umbral, **cambio instantáneo en caliente entre 14 idiomas con paquetes independientes**, **comprobación automática de actualizaciones en GitHub con actualización atómica opcional en un clic (sin dejar residuos de versiones anteriores)** y **cifrado local opcional de archivo completo AES-256-GCM con sincronización cifrada en iCloud Drive**. Consulta el historial completo en el [registro de cambios (CHANGELOG.md)](../../CHANGELOG.md).

---

## Vista previa

<p align="center">
  <img src="../screenshots/popover.jpg" alt="Panel principal en la barra de menús de CryptoSweep v1.3.0" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="Centro de ajustes nativo de dos columnas de CryptoSweep v1.3.0 (14 idiomas y actualizaciones)" width="49%" />
  <img src="../screenshots/about.jpg" alt="Acerca de CryptoSweep v1.3.0 y actualizaciones de GitHub" width="49%" />
</p>

> Todas las capturas anteriores corresponden a demostraciones anonimizadas de `v1.3.0` (direcciones de ejemplo y activos simulados). El panel principal sigue el diseño nativo en tarjetas de macOS 13+, integrando en la barra superior el estado de sincronización de iCloud, bloqueo en un clic y aviso de nueva versión, junto con la valoración total (CNY / USD), barra de distribución multiactivo e interruptor de auto-envío; el centro de ajustes emplea una navegación nativa en dos columnas con cambio instantáneo de 14 idiomas, controles segmentados horizontales con iconos y actualización integrada en un clic desde GitHub.

---

<a id="core-features"></a>
## Funcionalidades principales

- **Residente en la barra de menús, indicadores de estado y cierre automático al perder el foco**
  - Reside en la barra de menús del sistema (`LSUIElement`, sin icono en el Dock), con opción de mostrar el valor total compacto en fuente monoespaciada (`¥12.3k` / `$12.3k`) y cambio automático de icono ante errores, umbrales alcanzados o envíos pendientes de confirmación.
  - Se oculta automáticamente al hacer clic fuera del panel o cambiar de aplicación, pero permanece abierto cuando hay subventanas activas (edición, consulta, detalle, asistente o ajustes) para facilitar copiar direcciones o claves desde otras apps.
  - Atajos del panel principal: `⌘R` actualizar, `⌘F` consultar dirección, `⌘N` añadir cartera, `⌘,` ajustes, `⌘E` registro de eventos, `⌘Q` salir.
- **Importación inteligente y detección automática de red**
  - Pega en un único campo una frase semilla, clave privada extendida (`xprv`/`tprv`), WIF, clave privada hexadecimal de 64 caracteres o dirección pública para derivar candidatos automáticamente (con soporte para `⌘V` y botón de portapapeles).
  - Las claves privadas y frases semilla multicadena consultan en paralelo los saldos públicos en cada red y priorizan los resultados ordenados por valor.
- **Descubrimiento multiactivo y aceleración con Multicall3**
  - Detecta automáticamente los principales tokens TRC20 / ERC20 bajo la misma dirección, deduplicando y consolidando por `(red, dirección, contrato)`; cuando Blockscout no está disponible en ETH/EVM, recurre automáticamente a una sola llamada `eth_call` vía **Multicall3** para consultar en lote los 9 tokens ERC20 integrados de mainnet.
  - Los tokens spam, airdrops o no reconocidos se muestran en un grupo separado, **excluidos del valor total y bloqueados para transferencias**.
- **Asistente unificado de transferencia segura en 4 pasos y verificación en triple bucle cerrado para bóvedas frías**
  - **① Diagnóstico de transferibilidad y orquestación multiactivo**: detalla los activos transferibles y no transferibles junto con el motivo, admite selección múltiple, "Transferir todo" o importe exacto y reserva mínima de gas en moneda nativa; al enviar tokens y moneda nativa a la vez, impone **"Tokens primero → Moneda nativa después"** y avisa sobre el riesgo de quedar sin combustible si se vacía la moneda nativa dejando tokens.
  - **② Selección de cartera destino guardada o creación de una bóveda fría verificada**: prioriza "Bóveda verificada", carteras guardadas y libreta de direcciones de la misma red (excluyendo automáticamente la cartera origen); si no existe ninguna cartera destino local, guía su creación ejecutando **verificación independiente de derivación semilla/clave privada → autoprueba offline de firma/verificación/recuperación de clave pública Secp256k1 → verificación de relectura desde disco local → comprobación on-chain de solo lectura (incluido aviso de cuenta TRON no activada)**; solo permite recibir fondos tras superar todas las comprobaciones locales.
  - **③ Comisiones en tiempo real y confirmación de dirección**: obtiene las tarifas actuales por transacción o energía/ancho de banda de TRON y muestra claramente el flujo "Desde cartera ↓ Hacia cartera", orden de ejecución, comisión estimada e importe neto estimado a recibir.
  - **④ Ejecución secuencial y seguimiento de resultados**: si falla una transacción previa de tokens, omite automáticamente el envío de moneda nativa para conservar el gas; muestra el `txid` de cada operación con botón de copia y enlace directo al explorador de bloques.
- **Auto-envío por umbral (validaciones previas + prechequeo de combustible on-chain + pausa automática por fallos)**
  - Antes de activarse verifica obligatoriamente los requisitos previos (clave privada, umbral `> 0`, destino válido distinto del origen, prevención de bucles o cadenas circulares, `nativeGasReserve < threshold`); si faltan datos, bloquea el interruptor y dirige al editor para completarlos.
  - Las bóvedas frías destino se marcan por defecto con `isVault = true` para impedir el auto-envío saliente; al eliminar una cartera local usada como destino, se pausa y limpia automáticamente el objetivo de auto-envío en las carteras dependientes para evitar envíos accidentales a una cartera eliminada.
  - Ejecuta un prechequeo de combustible on-chain antes de transmitir (por ejemplo, si la energía TRON es insuficiente y `fee_limit = 0` o no hay suficiente TRX para quemar, omite el envío para evitar fallos `OUT_OF_ENERGY` que queman TRX en vano).
  - Admite dos estrategias: **Envío auto / Notificar y confirmar** (en modo notificación solo avisa y resalta el botón naranja "Confirmar envío" en la tarjeta), incluye arrastre opcional de tokens reconocidos en la misma dirección (tokens primero, moneda nativa después), reserva mínima de gas nativo y **pausa automática por fallos consecutivos (disyuntor)**.
- **Consulta directa de saldo para cualquier dirección**
  - Consulta en un clic todas las tenencias, precios unitarios y valoración fiat actual de cualquier dirección pública de BTC / ETH / TRON, con opción "Añadir a monitor" y enlace al explorador; intercepta automáticamente frases semilla, claves privadas o `xprv` pegadas por error.
- **Paquetes de idioma independientes (14 idiomas principales + Seguir al sistema, extensible sin código)**
  - Incluye **14 paquetes JSON independientes** en `Sources/CryptoSweep/Resources/Locales/` (**chino simplificado (`zh-Hans`), chino tradicional (`zh-Hant`), inglés (`en`), japonés (`ja`), coreano (`ko`), español (`es`), francés (`fr`), alemán (`de`), portugués de Brasil (`pt-BR`), ruso (`ru`), italiano (`it`), vietnamita (`vi`), turco (`tr`) e indonesio (`id`)**, con **1,339** claves completas 1:1 de interfaz y servicios en cada archivo). Admite "Seguir al sistema" y cambio inmediato en "Ajustes → General" que actualiza al instante barra de menús, panel, menús del sistema, consulta de direcciones, detección inteligente, estimación de comisiones, verificación de bóveda fría, mensajes de error, notificaciones y pantalla de bloqueo sin reiniciar.
  - En tiempo de ejecución escanea automáticamente `Locales/*.json` para registrar idiomas de forma dinámica; añadir un nuevo idioma solo requiere agregar un archivo `<lang>.json` (con `code`, `name`, `englishName`, `strings`) sin modificar una sola línea de Swift.
- **Comprobación automática de actualizaciones en GitHub y actualización limpia opcional en un clic**
  - Permite activar o desactivar en "Ajustes → General" la comprobación automática de nuevas versiones en GitHub Releases al iniciar (enfriamiento de 12 horas; solo notifica, nunca instala en silencio), así como consultar notas de versión desde "Ajustes → Acerca y Updates" o desde la insignia de nueva versión del panel principal.
  - **Actualización y reinicio opcionales en un clic**: restringido estrictamente a dominios oficiales de GitHub, verifica obligatoriamente `SHA256SUMS.txt` y, tras descomprimir, valida `CFBundleIdentifier`, protección anti-downgrade SemVer, firma de código, arquitectura `arm64` y autoprueba de ejecución del binario; superadas todas las comprobaciones, reemplaza el paquete `.app` de forma atómica (con reversión automática ante fallos) y **elimina de inmediato la versión anterior y los directorios temporales**, limpiando además posibles restos de interrupciones previas al arrancar para mantener el equipo libre de residuos.
- **Multidivisa fiat, múltiples redes EVM, sincronización cifrada opcional e interfaz nativa unificada de macOS**
  - El centro de ajustes presenta una navegación izquierda de 6 secciones y tarjetas detalladas a la derecha, con cambio entre **CNY / USD**, autocompletado en un clic de RPC y Chain ID preconfigurados para **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** y gestión de la libreta de direcciones; las 10 vistas de la app comparten un sistema unificado de controles nativos de macOS (selectores segmentados horizontales con iconos, campos con anillo de enfoque, menús nativos e interruptores propios).
  - Mantiene por defecto `~/.config/cryptosweep/config.json` en texto plano (útil para pruebas y diagnóstico), ofreciendo de forma **opcional** **cifrado de archivo completo AES-256-GCM** (desbloqueo con Touch ID + bloqueo automático por inactividad), **sincronización bidireccional cifrada con iCloud Drive** (con protección frente a conflictos multi-Mac y bloqueo preventivo contra envíos automáticos duplicados simultáneos) e interruptor de almacenamiento por cartera en el Llavero de macOS.
  - Incluye limitador global por dominio `HostRateLimiter`, reintentos con espera progresiva en consultas de solo lectura ante errores transitorios de DNS/red y códigos `429 / 5xx` (con prefijo `[host]`; **la transmisión de transacciones nunca se reintenta automáticamente**), recuperación rápida en `30s` ante fallos de arranque y actualización automática al reactivar macOS del reposo.

---

## Redes compatibles y catálogo integrado de tokens de mainnet

| Red | Activo nativo | Tokens integrados con precio (contratos de mainnet verificados) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, mainnet y testnet) | — |
| Ethereum y EVM | `ETH` (EIP-1559; compatible con Arbitrum, Base, Optimism, Polygon, BNB Chain, etc.) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Puedes añadir contratos ERC20 / TRC20 personalizados al editar una cartera o directamente en el archivo de configuración.

---

## Instalación y compilación

### Opción 1: Descargar desde GitHub Releases

Ve a **Releases** y descarga `CryptoSweep-vX.Y.Z-macos-arm64.dmg` o `.zip` para copiar la app a `/Applications`.

Dado que las versiones publicadas emplean **firma local ad-hoc** (sin notarización con certificado de pago de Apple Developer), si al abrirla por primera vez macOS indica que no puede verificar al desarrollador, ejecuta:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Opción 2: Compilar desde el código fuente

Requisitos: macOS 13.0+ y Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Uso de la línea de comandos (CLI)

| Comando | Descripción |
| --- | --- |
| `cryptosweep` | Inicia la aplicación GUI en la barra de menús |
| `cryptosweep selftest` | Ejecuta la batería offline de autopruebas criptográficas y de lógica central (**970 pruebas**) |
| `cryptosweep lookup <dirección>` | Consulta directamente tenencias y valoración fiat de cualquier dirección pública BTC / ETH / TRON (con Multicall3) |
| `cryptosweep check` | Reutiliza el motor de monitoreo en solo lectura para consultar saldos multiactivo y valoración total deduplicada de todas las carteras |
| `cryptosweep derive` | Valida la configuración e imprime las direcciones derivadas de cada cartera |
| `cryptosweep --tick` | Ejecuta un ciclo único de monitoreo sin interfaz (incluida la evaluación de auto-envío) y sale |
| `cryptosweep --sweep <ID-cartera>` | Dispara sin interfaz la transferencia de la cartera indicada hacia su destino configurado |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Genera una nueva cartera (por defecto oculta semilla y clave privada) |

---

## Configuración y límites de frecuencia predeterminados

Por defecto, la configuración se guarda siguiendo la especificación XDG (se puede sobrescribir con las variables de entorno `XDG_CONFIG_HOME` y `CRYPTOSWEEP_CONFIG`):

```text
~/.config/cryptosweep/config.json   # Carteras y ajustes (texto plano por defecto; cifrado completo AES-256-GCM opcional)
~/.config/cryptosweep/storage.json  # Metadatos locales no sensibles de arranque (ID de equipo, cifrado/iCloud/bloqueo; se crea bajo demanda)
~/.config/cryptosweep/events.log    # Registro local de ejecución y transferencias (excluido de iCloud)
```

> Si no existe configuración en la nueva ruta y se detectan archivos previos `config.json` / `storage.json` / `events.log` en `~/Library/Application Support/CryptoSweep/`, al iniciar se copiarán de forma segura con permisos `0600` (sin borrar los originales).

| Opción | Valor predeterminado | Mínimo / Rango | Descripción |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Moneda fiat mostrada en la interfaz y en la CLI |
| `settings.language` | `"system"` | `"system"` o código de idioma | Idioma de la interfaz (14 paquetes JSON independientes integrados, ampliable dinámicamente) |
| `settings.autoCheckUpdates` | `true` | Booleano | Comprobar nuevas versiones en GitHub al iniciar (solo avisa, no instala en silencio) |
| `settings.checkIntervalSeconds` | `120` s | `60...3600` s | Intervalo de sondeo automático; mínimo 60 s para evitar límites en nodos públicos |
| `providers.priceCacheSeconds` | `120` s | `60...600` s | Tiempo de caché para cotizaciones de CoinGecko |
| Enfriamiento de actualización manual | `15` s | Mínimo fijo | Evita ráfagas de solicitudes al pulsar actualizar repetidamente |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Transmitir automáticamente al alcanzar el umbral o solo notificar esperando confirmación manual |
| `settings.maxConsecutiveAutoTransferFailures` | `3` veces | `1...10` veces | Pausa automáticamente el auto-envío de una cartera tras alcanzar el límite de fallos consecutivos |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Tope total de energía en llamadas a contratos TRC20 (staking + quema; 0 provoca fallos en TRC20; se recomienda ≥ 65,000,000 para destinos sin activar) |
| `settings.useKeychainForSecrets` | `false` | Booleano | Opción para guardar campos sensibles en el Llavero de macOS |
| `settings.sweepDryRun` | `false` | Booleano | Se recomienda activar el modo simulación (`dry-run`) en ajustes durante las pruebas |

---

## Notas de seguridad

- **Almacenamiento local en texto plano por defecto (con cifrado completo e iCloud Drive opcionales)**: las frases semilla y claves privadas se guardan por defecto en JSON plano en `~/.config/cryptosweep/config.json` (directorio `0700`, escritura atómica `O_CREAT | O_EXCL` + `0600`). **Si gestionas tus dotfiles de `~/.config` con Git, asegúrate de añadir `cryptosweep/` a `.gitignore`.**
- **Cifrado opcional de archivo completo AES-256-GCM**: al activarlo en un clic desde Ajustes, cifra por completo `config.json` con `CommonCrypto` `PBKDF2-HMAC-SHA512` (600,000 rondas + sal aleatoria de 32 bytes) y `CryptoKit` `AES-256-GCM` (Nonce aleatorio nuevo de 12 bytes en cada guardado + metadatos ligados mediante AAD). Admite **recordar desbloqueo con Touch ID / autenticación del sistema** (nota: en compilaciones con firma ad-hoc, la clave derivada se guarda en el Llavero de inicio de sesión local protegida a nivel de app con `LAContext`; para el máximo aislamiento, desmarca recordar desbloqueo e introduce tu contraseña maestra manualmente), **bloqueo automático por inactividad** y bloqueo en un clic; la CLI admite entrada de contraseña sin eco en terminal o la variable de entorno `CRYPTOSWEEP_PASSWORD_FILE`.
- **Sincronización cifrada opcional con iCloud Drive**: una vez activado el cifrado local, permite sincronizar el sobre cifrado (`config.enc.json`) con `iCloud Drive/CryptoSweep/` (carpeta personalizable), rechazando siempre cualquier texto plano. Usa `NSFileCoordinator` para descargar marcadores `.icloud` y resolver conflictos de revisión entre varios equipos (creando copias de respaldo automáticas); cuando un Mac nuevo descarga la configuración de otro equipo, pausa por defecto el interruptor maestro local de auto-envío para evitar envíos duplicados concurrentes.
- **Protección contra configuraciones corruptas**: si falla el análisis del archivo, nunca sobrescribe el original y genera un respaldo `.corrupt-<marca-de-tiempo>.bak`; un archivo cifrado bloqueado nunca se clasifica erróneamente como dañado.
- **Consultas públicas seguras**: la consulta de saldos y la detección multicadena únicamente envían direcciones públicas a los nodos; jamás suben claves privadas ni frases semilla.
- **Riesgo irreversible**: toda transacción blockchain transmitida es irreversible; para las primeras pruebas se recomienda habilitar `dry-run` o usar la estrategia "Notificar y confirmar".

---

## CI y publicación automática

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): ejecuta automáticamente `./build.sh`, verificación de firma y `selftest` en `macos-15` en cada push o PR.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): al empujar una etiqueta `v*` o dispararlo manualmente, inyecta la versión, empaqueta `.dmg` / `.zip` / `SHA256SUMS.txt` y publica una GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Estructura del proyecto

```text
.
├── .github/workflows/              # ci.yml y release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 README traducidos (14 idiomas en total con el README principal)
│   └── screenshots/                # Capturas anonimizadas v1.3.0 (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist y AppIcon.icns
├── LICENSE                         # Licencia MIT + NO CLAUDE (MITNC-1.0)
├── CHANGELOG.md                    # Registro de cambios por versión
├── build.sh                        # Compilación en un paso, copia de iconos, empaquetado y firma ad-hoc
├── config.example.json             # Archivo de configuración de ejemplo
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Configuración, rutas XDG, migración, libreta, fiat, disyuntor y desvinculación
    ├── Crypto/                     # Criptografía en Swift puro y codificación/firma de transacciones BTC/ETH/TRON
    ├── Resources/
    │   ├── bip39-english.txt       # Lista de palabras BIP-39 en inglés
    │   └── Locales/                # 14 paquetes JSON de idioma independientes (extensible sin código)
    ├── Services/
    │   ├── Localization.swift      # Carga dinámica de idiomas, detección del sistema y formato seguro en una pasada
    │   ├── UpdateService.swift     # Comprobación de GitHub Releases, verificación SHA-256/firma, reemplazo atómico y limpieza total
    │   ├── TxService.swift         # Construcción unificada de transacciones, estimación de tarifas/recursos y transmisión
    │   ├── MonitorEngine.swift     # Monitoreo periódico, respaldo Multicall3, prechequeos/disyuntor, bóvedas frías y envíos en lote
    │   ├── WalletGenerator.swift   # Generación BIP-39 de bóvedas frías y verificación en triple bucle cerrado (derivación/firma/disco)
    │   ├── WalletResolver.swift    # Derivación de claves y validación de direcciones/parámetros
    │   ├── ExplorerURL.swift       # Preajustes de redes EVM y generación de enlaces a exploradores de bloques
    │   ├── KeychainHelper.swift    # Almacenamiento opcional en el Llavero de macOS
    │   ├── ConfigCrypto.swift      # Cifrado completo opcional PBKDF2-SHA512 + AES-256-GCM, Touch ID y metadatos de almacenamiento
    │   ├── CloudSyncService.swift  # Sincronización cifrada en iCloud Drive, descarga de marcadores y protección de conflictos
    │   ├── Network.swift           # Limitación global por host, reintentos DNS/red transitorios y contexto [host]
    │   ├── ChainApi.swift          # BTC Esplora y ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # Resumen TRONGrid, consultas de contratos y recursos de energía/ancho de banda
    │   ├── PriceService.swift      # Cotizaciones por lotes CNY/USD con CoinGecko y caché
    │   ├── TokenCatalog.swift      # Catálogo verificado de tokens TRC20 / ERC20 de mainnet
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Lectura, escritura, limpieza y exportación de registros
    ├── UI/
    │   ├── DesignSystem.swift      # Componentes compartidos, controles de formulario unificados, SurfaceCard, AllocationBar y MetricBar
    │   ├── PopoverView.swift       # Panel principal, barra de distribución, atajos, reordenación y avisos de auto-envío
    │   ├── TransferWizardView.swift# Asistente unificado de 4 pasos (diagnóstico/selección o creación verificada/confirmación/ejecución)
    │   ├── WalletDetailView.swift  # Vista de detalle, barra de energía TRON, dirección completa y proporción de activos
    │   ├── WalletEditorView.swift  # Alta/edición en tarjetas, detección inteligente, bóveda fría verificada y validación en vivo
    │   ├── AddressLookupView.swift # Consulta directa de saldo por dirección
    │   ├── SettingsView.swift      # Centro de ajustes nativo en dos columnas (General/Auto-envío/Nodos/Libreta/Cifrado y Sync/Acerca)
    │   ├── VaultSheets.swift       # Desbloqueo, activar/cambiar/desactivar cifrado, recuperación iCloud y resolución de conflictos
    │   ├── EventsView.swift        # Filtrado, exportación y borrado de registros
    │   ├── AboutView.swift         # Ventana Acerca de, diagnóstico de versión y licencia MITNC-1.0
    │   ├── AppMain.swift           # Estado en barra de menús, actualización al despertar y cierre automático al perder foco
    │   └── AppModel.swift          # Modelo de vista, vigilancia de configuración y desvinculación segura al borrar
    ├── CLI.swift                   # Implementación de subcomandos CLI
    ├── SelfTest.swift              # 970 autopruebas offline
    └── main.swift                  # Punto de entrada de la aplicación
```
