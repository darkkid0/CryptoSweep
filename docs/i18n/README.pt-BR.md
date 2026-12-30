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
  <strong>Português (Brasil)</strong> ·
  <a href="README.ru.md">Русский</a> ·
  <a href="README.it.md">Italiano</a> ·
  <a href="README.vi.md">Tiếng Việt</a> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

Um utilitário leve para a barra de menus do macOS, escrito em Swift puro e com **zero dependências de terceiros**, para monitoramento de carteiras cripto, consulta de saldos e envio automático seguro. Desenvolvido nativamente para macOS 13+ (Apple Silicon `arm64`), oferece avaliação em tempo real em **BTC / ETH (e redes EVM como Arbitrum / Base / Optimism / Polygon / BNB Chain) / TRON (TRC20)**, assistente guiado de transferência segura, envio automático por limite, **troca instantânea entre 14 pacotes de idioma independentes**, **verificação automática de atualizações no GitHub com atualização atômica opcional em um clique (remoção limpa de versões antigas sem resíduos)** e **criptografia local AES-256-GCM do arquivo inteiro com sincronização cifrada no iCloud Drive**. Veja o histórico completo de alterações no [Changelog (CHANGELOG.md)](../../CHANGELOG.md).

---

## Prévia da interface

<p align="center">
  <img src="../screenshots/popover.jpg" alt="CryptoSweep v1.3.0 Painel principal na barra de menus" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="CryptoSweep v1.3.0 Ajustes nativos em duas colunas (14 idiomas e atualizações)" width="49%" />
  <img src="../screenshots/about.jpg" alt="CryptoSweep v1.3.0 Sobre e atualizações via GitHub" width="49%" />
</p>

> Todas as capturas acima são demonstrações anonimizadas da `v1.3.0` (endereços e ativos fictícios). O painel principal segue o design nativo em cards do macOS 13+, reúne no topo o status de sincronização do iCloud, bloqueio em um clique e aviso de nova versão, exibindo o patrimônio total (CNY / USD), barra de distribuição de ativos e chave geral de envio automático. A janela de Ajustes utiliza navegação lateral nativa em duas colunas, com troca instantânea entre 14 idiomas, controles segmentados horizontais com ícones e atualizador integrado do GitHub em um clique.

---

<a id="core-features"></a>
## Recursos principais

- **Barra de menus residente, indicador de status e fechamento automático ao perder foco**
  - Fica residente na barra de menus do sistema (`LSUIElement`, sem ícone no Dock), com exibição opcional do valor total compacto em fonte monoespaçada (`¥12.3k` / `$12.3k`), alterando automaticamente o ícone de status em caso de erro de consulta, limite atingido ou confirmação pendente.
  - Fecha o painel automaticamente ao clicar fora ou alternar de aplicativo; permanece aberto enquanto janelas auxiliares (edição, consulta, detalhes, assistente, ajustes) estiverem abertas, facilitando alternar para outros apps e copiar endereços ou chaves.
  - Atalhos do painel principal: `⌘R` atualizar, `⌘F` consultar endereço, `⌘N` adicionar carteira, `⌘,` ajustes, `⌘E` registro de eventos, `⌘Q` sair.
- **Importação inteligente e detecção automática de rede**
  - Um único campo aceita frase semente (mnemônico), chave privada estendida (`xprv`/`tprv`), WIF, chave privada hexadecimal de 64 caracteres ou endereço público, derivando automaticamente as opções candidatas (com suporte a `⌘V` e botão de colar da área de transferência).
  - Para chaves privadas ou frases semente multichain, consulta em paralelo os saldos dos endereços públicos em cada rede e ordena as candidatas por valor.
- **Descoberta multimoeda e aceleração via Multicall3**
  - Detecta automaticamente os principais tokens TRC20 / ERC20 no mesmo endereço e consolida sem duplicidade por `(rede, endereço, contrato)`. Em ETH/EVM, quando o Blockscout não estiver disponível, recorre automaticamente ao **Multicall3** para consultar todos os 9 tokens ERC20 da mainnet em uma única chamada `eth_call`.
  - Tokens de spam, airdrops maliciosos ou contratos não reconhecidos são exibidos separadamente, **excluídos do patrimônio total e bloqueados para envio**.
- **Assistente unificado de envio seguro em 4 etapas e verificação tripla de cofre frio**
  - **1. Diagnóstico de transferibilidade e organização multimoeda**: lista ativos transferíveis e não transferíveis com os respectivos motivos, oferece seleção múltipla, envio total ou valor personalizado e reserva nativa de gas. Ao enviar tokens e moeda nativa juntos, impõe a ordem segura **tokens primeiro → moeda nativa depois**, além de emitir alerta de risco de gas caso você zere a moeda nativa deixando tokens no endereço.
  - **2. Escolha de carteira salva ou criação e verificação de novo cofre frio**: prioriza "Cofres verificados" na mesma rede, carteiras salvas e contatos frequentes (excluindo automaticamente a carteira de origem). Se não houver destinatário salvo localmente, guia diretamente a criação de um novo cofre frio com: **verificação independente de derivação entre frase semente e chave privada → autoteste offline Secp256k1 de assinatura, verificação e recuperação de chave pública → gravação atômica em disco com conferência por releitura → checagem somente leitura de conectividade na rede (incluindo aviso para contas TRON inativas)**. O envio só é liberado após todas as verificações locais passarem.
  - **3. Taxas em tempo real e confirmação de fluxo**: obtém taxas atualizadas ou energia e largura de banda do TRON, exibindo claramente o fluxo "Carteira de origem ↓ Carteira de destino", ordem de execução, taxa estimada e valor líquido previsto.
  - **4. Execução sequencial e acompanhamento de resultados**: se uma transferência anterior de token falhar, o envio da moeda nativa é pulado automaticamente para preservar o gas; cada transação exibe o `txid`, botão de cópia e link direto para o explorador de blocos.
- **Envio automático por limite (pré-checagens + verificação de gas na rede + disjuntor de falhas)**
  - Exige todos os pré-requisitos antes de ativar (chave privada, limite `> 0`, destino válido diferente da origem, proteção contra loops e envios em cadeia, `nativeGasReserve < threshold`); caso a carteira esteja incompleta, bloqueia a chave e direciona à tela de edição.
  - Cofres frios recebem `isVault = true` por padrão, bloqueando envios automáticos de saída. Ao excluir uma carteira local usada como destino, as carteiras dependentes têm o envio automático pausado e o destino limpo automaticamente para evitar envios a endereços excluídos.
  - Executa pré-checagem de combustível na blockchain antes da transmissão (por exemplo, pula o envio se não houver energia suficiente no TRON com `fee_limit = 0` ou saldo de TRX insuficiente para queima, evitando desperdiçar TRX com `OUT_OF_ENERGY`).
  - Oferece duas políticas — **Envio auto / Notificar e confirmar** (no modo de confirmação, envia notificação e destaca o botão laranja "Confirmar" no card) —, suporte opcional ao envio conjunto de tokens reconhecidos no mesmo endereço (tokens antes da moeda nativa), reserva nativa de gas e **disjuntor automático que pausa a carteira após falhas consecutivas**.
- **Consulta direta de saldo para qualquer endereço público**
  - Consulta em um clique todos os ativos, cotações unitárias e valor fiduciário total de qualquer endereço público BTC / ETH / TRON, com botão "Monitorar" e acesso direto ao explorador de blocos; bloqueia automaticamente frases semente, chaves privadas e `xprv` colados por engano.
- **Pacotes de idioma independentes (14 idiomas principais + seguir o sistema, extensível sem código)**
  - Inclui **14 pacotes JSON independentes** para **Chinês simplificado (`zh-Hans`), Chinês tradicional (`zh-Hant`), Inglês (`en`), Japonês (`ja`), Coreano (`ko`), Espanhol (`es`), Francês (`fr`), Alemão (`de`), Português (Brasil) (`pt-BR`), Russo (`ru`), Italiano (`it`), Vietnamita (`vi`), Turco (`tr`) e Indonésio (`id`)** (em `Sources/CryptoSweep/Resources/Locales/`, cada um com 1.339 chaves completas 1:1 para interface e serviços). Suporta "Seguir o sistema" e troca instantânea em "Ajustes → Geral", atualizando sem reiniciar a barra de menus, painel, menus do sistema, consulta de endereços, detecção inteligente, estimativa de taxas, verificação de cofres, mensagens de erro, notificações e tela de bloqueio.
  - Faz varredura automática de `Locales/*.json` em tempo de execução para registrar idiomas dinamicamente; adicionar um novo idioma exige apenas incluir um arquivo `<lang>.json` (com `code`, `name`, `englishName`, `strings`), sem alterar nenhuma linha de código Swift.
- **Verificação automática de atualizações no GitHub e atualização limpa em um clique**
  - Em "Ajustes → Geral", você pode ativar ou desativar a verificação automática de novos lançamentos no GitHub ao iniciar (intervalo de 12 horas, apenas notifica — nunca instala silenciosamente); também é possível consultar as notas da versão em "Ajustes → Sobre & Updates" ou pelo selo de nova versão no painel principal.
  - **Atualização opcional "Atualizar e reiniciar"**: aceita exclusivamente domínios oficiais do GitHub, exige conferência de `SHA256SUMS.txt`, valida após a extração `CFBundleIdentifier`, proteção contra downgrade por SemVer, assinatura de código, arquitetura `arm64` e autoteste do binário, realiza substituição atômica do `.app` (com reversão automática em caso de erro) e **remove imediatamente a versão antiga e os diretórios temporários**. Na inicialização, também limpa eventuais restos de atualizações interrompidas, sem deixar lixo no sistema.
- **Múltiplas moedas fiduciárias, múltiplas redes EVM, sincronização criptografada opcional e interface macOS nativa**
  - Os Ajustes combinam uma barra lateral esquerda com 6 seções e cards de detalhes à direita, permitindo alternar entre **CNY / USD**, aplicar com um clique predefinições de RPC e Chain ID para **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** e gerenciar Contatos. Todas as 10 telas adotam um sistema unificado de controles nativos do macOS (seletores segmentados horizontais com ícones, campos com borda de foco, seletores de menu nativos e chaves personalizadas).
  - Mantém `~/.config/cryptosweep/config.json` em texto simples por padrão (prático para testes e depuração), oferecendo **opcionalmente** **criptografia local AES-256-GCM do arquivo inteiro** (desbloqueio via Touch ID + bloqueio automático por inatividade), **sincronização bidirecional criptografada no iCloud Drive** (com resolução de conflitos entre Macs e proteção contra envios automáticos duplicados em dois Macs) e opção de armazenar segredos nas Chaves do macOS por carteira.
  - Limitador global de taxa por domínio `HostRateLimiter`, novas tentativas com backoff em falhas transitórias de DNS/rede e `429 / 5xx` para requisições somente leitura (com prefixo de erro `[host]`; **transmissões de transações nunca são reenviadas automaticamente**), recuperação rápida em `30s` após falhas na inicialização e atualização automática ao despertar do repouso do macOS.

---

## Redes suportadas e catálogo integrado de tokens da Mainnet

| Rede | Ativo nativo | Tokens integrados com cotação (contratos de Mainnet verificados) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, Mainnet e Testnet) | — |
| Ethereum & EVM | `ETH` (EIP-1559; compatível com Arbitrum / Base / Optimism / Polygon / BNB Chain etc.) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Contratos personalizados ERC20 / TRC20 podem ser adicionados pelo editor de carteiras ou diretamente no arquivo de configuração.

---

## Instalação e compilação

### Opção 1: Baixar do GitHub Releases

Acesse **Releases**, baixe `CryptoSweep-vX.Y.Z-macos-arm64.dmg` ou `.zip` e mova o aplicativo para `/Applications`.

Como os pacotes distribuídos utilizam **assinatura local ad-hoc** (sem notarização paga de Apple Developer), caso o macOS exiba o aviso de desenvolvedor não verificado na primeira abertura, execute:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Opção 2: Compilar a partir do código-fonte

Requisitos: macOS 13.0+, Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Uso pela linha de comando (CLI)

| Comando | Descrição |
| --- | --- |
| `cryptosweep` | Inicia o aplicativo GUI na barra de menus |
| `cryptosweep selftest` | Executa o autoteste offline de criptografia e lógica central (**970 verificações**) |
| `cryptosweep lookup <endereço>` | Consulta diretamente todos os ativos e o valor fiduciário atual de qualquer endereço público BTC / ETH / TRON (com Multicall3) |
| `cryptosweep check` | Reutiliza o motor de monitoramento em modo somente leitura para consultar todos os saldos multimoeda e o total deduplicado |
| `cryptosweep derive` | Valida a configuração e imprime os endereços derivados de cada carteira |
| `cryptosweep --tick` | Executa uma rodada de monitoramento sem interface (incluindo avaliação de envio automático) e encerra |
| `cryptosweep --sweep <ID-da-carteira>` | Dispara sem interface o envio da carteira informada para o destino vinculado |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Gera uma nova carteira (não exibe frase semente nem chave privada por padrão) |

---

## Configuração e limites de taxa padrão

Por padrão, os arquivos de configuração seguem a convenção XDG (personalizável via variáveis de ambiente `XDG_CONFIG_HOME` e `CRYPTOSWEEP_CONFIG`):

```text
~/.config/cryptosweep/config.json   # Carteiras e ajustes (texto simples por padrão; criptografia AES-256-GCM opcional)
~/.config/cryptosweep/storage.json  # Metadados locais não sensíveis (ID do dispositivo, opções de criptografia/iCloud/bloqueio, criado sob demanda)
~/.config/cryptosweep/events.log    # Registro local de operação e transferências (não sincronizado com o iCloud)
```

> Se ainda não houver configuração no novo caminho e forem encontrados `config.json` / `storage.json` / `events.log` no diretório legado `~/Library/Application Support/CryptoSweep/`, o aplicativo realiza a migração automática por cópia com permissão `0600` na inicialização (sem apagar os arquivos antigos).

| Chave de configuração | Padrão | Limite / Intervalo | Descrição |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Moeda fiduciária exibida na interface e na CLI |
| `settings.language` | `"system"` | `"system"` ou código do pacote de idioma | Idioma da interface (14 pacotes JSON integrados, extensível dinamicamente) |
| `settings.autoCheckUpdates` | `true` | Booleano | Verifica novas versões no GitHub ao iniciar (apenas avisa, sem instalação silenciosa) |
| `settings.checkIntervalSeconds` | `120` s | `60...3600` s | Intervalo de consulta automática; mínimo de 60 s para evitar limites de taxa em nós públicos |
| `providers.priceCacheSeconds` | `120` s | `60...600` s | Tempo de cache (TTL) das cotações da CoinGecko |
| Intervalo de atualização manual | `15` s | Limite fixo inferior | Evita rajadas de requisições e bloqueios por cliques repetidos |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Transmite automaticamente ao atingir o limite ou apenas notifica aguardando aprovação manual |
| `settings.maxConsecutiveAutoTransferFailures` | `3` | `1...10` | Pausa automaticamente o envio automático da carteira ao atingir esse número de falhas seguidas |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Limite total de energia para chamadas de contrato TRC20 (incluindo staking e queima; 0 fará TRC20 falhar; recomenda-se ≥ 65.000.000 para destinatários inativos) |
| `settings.useKeychainForSecrets` | `false` | Booleano | Opção para guardar campos sensíveis nas Chaves do macOS |
| `settings.sweepDryRun` | `false` | Booleano | Recomenda-se ativar o modo de simulação nos Ajustes durante testes iniciais |

---

## Notas de segurança

- **Armazenamento local em texto simples por padrão (com criptografia completa + iCloud Drive opcionais)**: frases semente e chaves privadas ficam salvas por padrão em JSON legível em `~/.config/cryptosweep/config.json` (pasta `0700`, gravação atômica com `O_CREAT | O_EXCL` e permissão `0600`). **Se você versiona `~/.config` com Git (dotfiles), adicione `cryptosweep/` ao `.gitignore` imediatamente.**
- **Criptografia local AES-256-GCM do arquivo inteiro (opcional)**: ao ativar nos Ajustes, todo o `config.json` passa a ser cifrado com `CommonCrypto` `PBKDF2-HMAC-SHA512` (600.000 iterações + salt aleatório de 32 bytes) e `CryptoKit` `AES-256-GCM` (nonce aleatório de 12 bytes renovado a cada gravação + metadados vinculados via AAD). Inclui **desbloqueio memorizado por Touch ID / autenticação do sistema** (nota: em builds com assinatura ad-hoc, a chave derivada fica nas Chaves de início de sessão locais protegida por `LAContext` na camada do app; para isolamento máximo, desmarque esta opção e digite a senha mestra a cada desbloqueio), **bloqueio automático por inatividade** e bloqueio em um clique. A CLI aceita entrada de senha oculta no terminal ou desbloqueio via variável `CRYPTOSWEEP_PASSWORD_FILE`.
- **Sincronização criptografada no iCloud Drive (opcional)**: com a criptografia local ativada, o envelope cifrado (`config.enc.json`) pode ser sincronizado em `iCloud Drive/CryptoSweep/` (com suporte a pasta personalizada), recusando estritamente qualquer arquivo em texto simples. Utiliza `NSFileCoordinator` para baixar marcadores `.icloud` e gerenciar conflitos de revisão entre vários Macs (criando cópia de backup de conflito automaticamente). Quando um novo Mac importa a configuração de outro dispositivo, a chave geral de envio automático local começa pausada por padrão para evitar transferências duplicadas simultâneas.
- **Proteção contra configuração corrompida**: se a leitura falhar, o arquivo original nunca é sobrescrito; em vez disso, cria-se um backup `.corrupt-<timestamp>.bak`. Arquivos criptografados bloqueados jamais são confundidos com arquivos corrompidos.
- **Privacidade nas consultas públicas**: a consulta de saldos e a detecção multichain enviam apenas endereços públicos aos nós — chaves privadas e frases semente nunca saem do dispositivo.
- **Risco irreversível**: transações na blockchain não podem ser revertidas depois de transmitidas. Em testes iniciais, recomenda-se ativar `dry-run` ou escolher a estratégia "Notificar e confirmar".

---

## CI e lançamentos automáticos

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): em cada push / PR, executa automaticamente `./build.sh`, validação de assinatura e `selftest` em `macos-15`.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): ao enviar uma tag `v*` ou acionar manualmente, grava a versão, empacota `.dmg` / `.zip` / `SHA256SUMS.txt` e publica o GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Estrutura do projeto

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 READMEs multilíngues (14 idiomas no total com o README principal)
│   └── screenshots/                # Capturas anonimizadas da v1.3.0 (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # Histórico de versões
├── build.sh                        # Compilação em um clique, cópia de ícone, empacotamento e assinatura ad-hoc
├── config.example.json             # Arquivo de configuração de exemplo
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Configuração, caminhos XDG, migração legada, contatos, moeda fiduciária, disjuntor e desvinculação segura
    ├── Crypto/                     # Criptografia em Swift puro e codificação/assinatura de transações BTC/ETH/TRON
    ├── Resources/
    │   ├── bip39-english.txt       # Lista de palavras BIP-39 em inglês
    │   └── Locales/                # 14 pacotes de idioma JSON independentes (extensível sem código)
    ├── Services/
    │   ├── Localization.swift      # Carregamento dinâmico de idiomas, detecção do sistema e formatação segura de placeholders
    │   ├── UpdateService.swift     # Verificação no GitHub Release, autoteste SHA-256/assinatura, troca atômica e limpeza sem resíduos
    │   ├── TxService.swift         # Montagem unificada de transações, estimativa ao vivo de taxas/recursos e transmissão
    │   ├── MonitorEngine.swift     # Monitoramento agendado, fallback Multicall3, pré-checagens/disjuntor, validação de cofres e envio em lote
    │   ├── WalletGenerator.swift   # Geração de cofre frio BIP-39 com verificação tripla (derivação/assinatura/releitura em disco)
    │   ├── WalletResolver.swift    # Derivação de chaves e validação de endereços/parâmetros
    │   ├── ExplorerURL.swift       # Predefinições de redes EVM e geração de links de exploradores de blocos
    │   ├── KeychainHelper.swift    # Armazenamento opcional nas Chaves do macOS
    │   ├── ConfigCrypto.swift      # Criptografia opcional PBKDF2-SHA512 + AES-256-GCM do arquivo inteiro, Touch ID e metadados de armazenamento
    │   ├── CloudSyncService.swift  # Sincronização criptografada no iCloud Drive, download de marcadores e proteção de conflitos multi-Mac
    │   ├── Network.swift           # Limitador global por domínio, novas tentativas de DNS/rede e contexto [host]
    │   ├── ChainApi.swift          # BTC Esplora e ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # Visão geral TRONGrid, consultas de contratos e recursos de energia/largura de banda
    │   ├── PriceService.swift      # Cotações em lote da CoinGecko em CNY/USD com cache
    │   ├── TokenCatalog.swift      # Catálogo verificado de tokens TRC20 / ERC20 da mainnet
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Leitura, limpeza e exportação de logs
    ├── UI/
    │   ├── DesignSystem.swift      # Componentes compartilhados, controles unificados, SurfaceCard, AllocationBar e MetricBar
    │   ├── PopoverView.swift       # Painel principal, barra de alocação, atalhos, ordenação por arraste e alertas de envio automático
    │   ├── TransferWizardView.swift# Assistente unificado em 4 etapas (Ativos / Destino ou novo cofre / Confirmar / Resultado)
    │   ├── WalletDetailView.swift  # Detalhes da carteira, barra de energia TRON, endereço completo e participação dos ativos
    │   ├── WalletEditorView.swift  # Editor de carteiras em cards, detecção inteligente, criação/verificação de cofre e checagem ao vivo
    │   ├── AddressLookupView.swift # Consulta direta de saldo por endereço
    │   ├── SettingsView.swift      # Ajustes nativos em duas colunas (Geral / Envio automático / Nós / Contatos / Criptografia / Sobre)
    │   ├── VaultSheets.swift       # Tela de bloqueio/desbloqueio, ativar/alterar/desativar criptografia, restauração iCloud e resolução de conflitos
    │   ├── EventsView.swift        # Filtros, exportação e limpeza de eventos
    │   ├── AboutView.swift         # Janela Sobre, diagnóstico de versão e exibição da licença MITNC-1.0
    │   ├── AppMain.swift           # Feedback na barra de menus, atualização ao despertar do repouso e fechamento ao perder foco
    │   └── AppModel.swift          # ViewModel, observação de configuração e desvinculação segura ao excluir carteiras
    ├── CLI.swift                   # Implementação dos subcomandos da CLI
    ├── SelfTest.swift              # 970 autotestes offline
    └── main.swift                  # Ponto de entrada da aplicação
```
