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
  <strong>한국어</strong> ·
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

가볍고 **서드파티 의존성이 전혀 없는(Zero Dependencies)** 순수 Swift 기반 macOS 메뉴 막대 암호화폐 지갑 모니터링, 잔액 조회 및 안전 자동 송금 도구입니다. macOS 13+(Apple Silicon `arm64`)을 네이티브로 지원하며, **BTC / ETH(Arbitrum / Base / Optimism / Polygon / BNB Chain 등 EVM 포함) / TRON(TRC20)** 멀티체인 자산 실시간 시세 평가, 단계별 안전 송금 마법사, 임계값 도달 시 자동 송금, **14개 주요 언어 독립 언어팩 즉시 전환**, **GitHub 자동 업데이트 확인 및 선택적 원클릭 원자적 업데이트(이전 버전 잔여물 완전 정리)**, 선택적 **AES-256-GCM 로컬 전체 파일 암호화 및 iCloud Drive 암호화 동기화**를 제공합니다. 전체 변경 내역은 [변경 로그 (CHANGELOG.md)](../../CHANGELOG.md)에서 확인할 수 있습니다.

---

## 화면 미리보기

<p align="center">
  <img src="../screenshots/popover.jpg" alt="CryptoSweep v1.3.0 메뉴 막대 메인 패널" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="CryptoSweep v1.3.0 네이티브 2단 설정 센터 (14개 언어 및 업데이트 설정)" width="49%" />
  <img src="../screenshots/about.jpg" alt="CryptoSweep v1.3.0 정보 및 GitHub 버전 업데이트" width="49%" />
</p>

> 위 이미지는 모두 `v1.3.0`의 비식별화된 데모 스크린샷(예시 주소 및 데모 자산)입니다. 메인 패널은 네이티브 macOS 13+ 카드 디자인 규격을 따르며 상단에 iCloud 동기화 상태, 원클릭 잠금, 새 버전 알림을 통합해 총자산 평가액(CNY / USD), 멀티 토큰 보유 비중 막대 및 자동 송금 스위치를 표시합니다. 설정 센터는 네이티브 2단 사이드바 레이아웃을 적용해 14개 언어 즉시 전환, 가로 아이콘 세그먼트 컨트롤 및 내장 GitHub 원클릭 업데이트를 지원합니다.

---

<a id="core-features"></a>
## 핵심 기능

- **메뉴 막대 상주, 상태 표시 및 포커스 이탈 시 자동 닫힘**
  - 시스템 메뉴 막대에 상주하며(`LSUIElement`, Dock 아이콘 없음), 고정폭 컴팩트 총자산(`¥12.3k` / `$12.3k`) 표시 옵션을 제공합니다. 오류 발생, 임계값 도달 또는 송금 확인 대기 상태에서는 상태 아이콘이 자동으로 전환됩니다.
  - 패널 바깥 영역을 클릭하거나 다른 앱으로 전환하면 팝오버가 자동으로 닫힙니다. 반대로 편집, 주소 조회, 상세 정보, 송금 마법사, 설정 등의 보조 창이 열려 있을 때는 팝오버가 유지되어 다른 앱에서 주소나 키를 복사해 붙여넣기 편리합니다.
  - 메인 패널 단축키: `⌘R` 새로고침, `⌘F` 주소 조회, `⌘N` 지갑 추가, `⌘,` 설정, `⌘E` 이벤트 로그, `⌘Q` 종료.
- **스마트 가져오기 및 체인 자동 식별**
  - 단일 입력창에 니모닉, 확장 개인키(`xprv`/`tprv`), WIF, 64자리 hex 개인키 또는 공개 주소를 붙여넣으면 후보 항목을 자동으로 파생합니다(`⌘V` 및 클립보드 버튼 지원).
  - 멀티체인 개인키/니모닉은 각 체인의 공개 주소 잔액을 병렬로 조회해 자산 가치가 높은 순으로 우선 정렬합니다.
- **멀티 토큰 보유 자산 탐지 및 Multicall3 가속**
  - 동일 주소의 주요 TRC20 / ERC20 토큰을 자동으로 탐지해 `(체인, 주소, 컨트랙트)` 기준으로 중복 제거 후 합산합니다. ETH/EVM에서 Blockscout를 사용할 수 없을 때는 **Multicall3** 단일 `eth_call`로 메인넷 ERC20 토큰 9종 전체를 일괄 조회합니다.
  - 스팸/에어드롭 또는 미식별 토큰은 별도 분류로 표시하며 **총자산 합계에 포함하지 않고 송금을 차단**합니다.
- **통합 4단계 안전 송금 마법사 및 콜드 월렛 3중 폐루프 검증**
  - **① 송금 가능성 진단 및 멀티 자산 편성**: 송금 가능 / 불가 자산과 사유를 항목별로 표시하며 다중 선택, 전액 송금 / 지정 금액, 네이티브 코인 최소 가스비 유보를 지원합니다. 토큰과 네이티브 코인을 함께 보낼 때는 **"토큰 우선 송금 → 네이티브 코인 후속 송금"** 순서를 강제하며, 토큰이 남아 있는 상태에서 네이티브 코인을 전액 비우려 하면 가스비 고갈 위험 경고를 표시합니다.
  - **② 저장된 수신 지갑 선택 또는 새 검증 콜드 월렛 생성**: 동일 체인의 "검증된 보관함", 저장된 지갑 및 주소록을 우선 표시합니다(출금 지갑 자신은 자동 제외). 로컬에 저장된 수신 지갑이 없으면 생성을 안내하며 **니모닉/개인키 독립 파생 검증 → Secp256k1 오프라인 서명/검증/공개키 복원 자가 점검 → 로컬 디스크 재읽기 왕복 검증 → 온체인 읽기 전용 연결성 점검(TRON 미활성화 계정 안내 포함)**을 순차 실행합니다. 모든 로컬 검증을 통과해야만 입금 대상으로 사용할 수 있습니다.
  - **③ 실시간 수수료 및 송금 방향 확인**: 거래별 실시간 수수료율 및 TRON 에너지/대역폭을 조회해 "출금 지갑 ↓ 수신 지갑" 흐름, 실행 순서, 예상 수수료 및 예상 실수령액을 명확히 표시합니다.
  - **④ 순차 실행 및 결과 추적**: 선행 토큰 전송이 실패하면 가스비를 보존하기 위해 후속 네이티브 코인 송금을 자동으로 건너뛰며, 건별 `txid` 표시, 복사 및 블록 탐색기 바로가기를 제공합니다.
- **임계값 자동 송금 (사전 오류 방지 + 온체인 연료 사전 점검 + 연속 실패 차단기)**
  - 활성화 전 필수 준비 조건(개인키 보유, 임계값 `> 0`, 자기 자신이 아닌 유효한 수신 대상, 순환/연쇄 송금 방지, `nativeGasReserve < threshold`)을 강제 검증합니다. 설정이 미비한 지갑은 스위치를 차단하고 편집 화면으로 안내합니다.
  - 수신 콜드 월렛은 기본으로 `isVault = true`로 지정되어 자동 출금이 차단됩니다. 다른 지갑의 수신 대상으로 지정된 로컬 지갑을 삭제하면 의존 지갑의 자동 송금을 자동으로 일시 중지하고 대상을 비워 삭제된 지갑으로의 오송금을 방지합니다.
  - 브로드캐스트 전에 온체인 연료 사전 점검을 수행합니다(예: TRON 에너지가 부족한 상태에서 `fee_limit = 0`이거나 소각용 TRX가 부족하면 즉시 건너뛰어 `OUT_OF_ENERGY`로 TRX가 헛되이 소모되는 것을 방지).
  - **자동 브로드캐스트 / 알림 후 확인** 두 가지 전략을 지원합니다(알림 모드에서는 임계값 도달 시 알림만 전송하고 카드에 주황색 "송금 확인" 버튼을 강조 표시). 동일 주소의 식별된 토큰 동반 송금(토큰 우선, 네이티브 후속), 네이티브 가스비 유보 및 **연속 실패 시 자동 차단(일시 중지)** 기능을 제공합니다.
- **임의 주소 잔액 즉시 조회**
  - 임의의 BTC / ETH / TRON 공개 주소의 전체 보유 자산, 단가 및 현재 법정화폐 총평가액을 원클릭으로 조회하며 "모니터링 추가"와 블록 탐색기 바로가기를 지원합니다. 실수로 붙여넣은 니모닉, 개인키 및 `xprv`는 자동으로 차단합니다.
- **다국어 독립 언어팩 (14개 주요 언어 + 시스템 설정 따름, 무코드 확장)**
  - **중국어 간체 (`zh-Hans`), 중국어 번체 (`zh-Hant`), 영어 (`en`), 일본어 (`ja`), 한국어 (`ko`), 스페인어 (`es`), 프랑스어 (`fr`), 독일어 (`de`), 포르투갈어(브라질) (`pt-BR`), 러시아어 (`ru`), 이탈리아어 (`it`), 베트남어 (`vi`), 튀르키예어 (`tr`), 인도네시아어 (`id`)** 등 **14개 독립 JSON 언어팩**(`Sources/CryptoSweep/Resources/Locales/`, 파일당 1,339개 1:1 전체 UI 및 서비스 문자열)을 내장합니다. "시스템 설정 따름" 및 "설정 → 일반 및 모니터링" 내 원클릭 즉시 전환을 지원하며, 앱 재시작 없이 메뉴 막대, 팝오버, 시스템 메뉴, 주소 조회, 스마트 식별, 수수료 추정, 콜드 월렛 검증, 오류 메시지, 데스크톱 알림 및 잠금 화면에 즉시 반영됩니다.
  - 런타임에서 `Locales/*.json`을 자동 스캔해 언어 옵션을 동적으로 등록하므로, 추후 새 언어를 추가할 때 Swift 소스코드를 수정하지 않고 `<lang>.json` 파일(`code`, `name`, `englishName`, `strings` 포함)만 추가하면 됩니다.
- **GitHub 자동 업데이트 확인 및 선택적 원클릭 클린 업데이트**
  - "설정 → 일반 및 모니터링"에서 시작 시 GitHub Releases 새 버전 자동 확인 여부를 켜거나 끌 수 있으며(12시간 쿨다운, 알림 전용이며 무단 자동 설치 없음), "설정 → 정보 및 업데이트" 또는 메인 패널의 새 버전 배지에서 릴리스 노트를 확인할 수 있습니다.
  - **선택적 원클릭 업데이트 및 재시작**: 공식 GitHub 도메인만 엄격히 허용하며 `SHA256SUMS.txt` 무결성 검증 후 압축 해제된 번들의 `CFBundleIdentifier` / SemVer 다운그레이드 방지 / 코드 서명 / `arm64` 아키텍처 및 바이너리 실행 자가 점검을 수행합니다. 모든 검증을 통과하면 `.app`을 원자적으로 교체하고(실패 시 자동 롤백) **이전 버전과 임시 디렉터리를 즉시 삭제**합니다. 또한 앱 시작 시 비정상 종료 잔여물도 함께 정리해 사용자 시스템에 불필요한 파일을 남기지 않습니다.
- **다중 법정화폐, 멀티 EVM 네트워크, 선택적 암호화 동기화 및 통합 네이티브 macOS UI**
  - 설정 센터는 좌측 6개 탭 내비게이션 + 우측 카드 상세 레이아웃을 사용하며 **CNY / USD** 전환, **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** 프리셋 RPC 및 Chain ID 원클릭 입력, 주소록 관리를 지원합니다. 앱 내 10개 뷰 전체가 통합된 네이티브 macOS 컨트롤 체계(가로 아이콘 세그먼트 컨트롤, 포커스 링 입력창, 네이티브 메뉴 피커, 커스텀 토글)를 따릅니다.
  - 테스트와 문제 해결이 용이하도록 기본값은 평문 `~/.config/cryptosweep/config.json`을 유지하되, 선택적으로 **AES-256-GCM 전체 파일 암호화**(Touch ID 잠금 해제 + 유휴 자동 잠금), **iCloud Drive 암호화 양방향 동기화**(다중 Mac 충돌 보호 및 2대 동시 자동 송금 방지 가드 포함) 및 지갑별 macOS 키체인 저장 스위치를 제공합니다.
  - 전역 도메인별 속도 제한기 `HostRateLimiter`, 읽기 전용 요청에 대한 일시적 DNS/네트워크 및 `429 / 5xx` 백오프 재시도(`[host]` 오류 접두어 포함, **트랜잭션 브로드캐스트는 절대 자동 재시도하지 않음**), 시작 실패 시 `30s` 빠른 자가 복구 및 macOS 절전 해제 시 자동 새로고침을 지원합니다.

---

## 지원 체인 및 내장 메인넷 토큰 목록

| 체인 | 네이티브 자산 | 내장 시세 지원 토큰 (검증된 메인넷 컨트랙트) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, 메인넷 & 테스트넷 지원) | — |
| Ethereum & EVM | `ETH` (EIP-1559; Arbitrum / Base / Optimism / Polygon / BNB Chain 등 지원) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> 지갑 편집 화면이나 설정 파일을 통해 ERC20 / TRC20 사용자 지정 컨트랙트를 추가할 수 있습니다.

---

## 설치 및 빌드

### 방법 1: GitHub Releases에서 다운로드

**Releases** 페이지에서 `CryptoSweep-vX.Y.Z-macos-arm64.dmg` 또는 `.zip` 파일을 다운로드해 `/Applications`에 배치합니다.

배포 패키지는 유료 Apple Developer 인증서 공증 대신 **ad-hoc 로컬 서명**을 사용하므로, 최초 실행 시 "개발자를 확인할 수 없음" 경고가 표시되면 아래 명령을 실행하세요:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### 방법 2: 소스에서 직접 빌드

요구 사항: macOS 13.0+, Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## 명령줄 (CLI) 사용법

| 명령어 | 설명 |
| --- | --- |
| `cryptosweep` | 메뉴 막대 GUI 앱 실행 |
| `cryptosweep selftest` | 오프라인 암호학 및 핵심 로직 자가 점검 실행 (**970개 항목**) |
| `cryptosweep lookup <주소>` | 임의의 BTC / ETH / TRON 공개 주소 보유 자산 및 현재 법정화폐 평가액 직접 조회 (Multicall3 포함) |
| `cryptosweep check` | 모니터링 엔진을 읽기 전용으로 재사용해 모든 지갑의 멀티 토큰 잔액 및 중복 제거 총평가액 조회 |
| `cryptosweep derive` | 설정 파일 검증 및 각 지갑의 파생 주소 출력 |
| `cryptosweep --tick` | GUI 없이 모니터링 폴링을 1회 실행(자동 송금 판단 포함)한 뒤 종료 |
| `cryptosweep --sweep <지갑ID>` | GUI 없이 지정한 지갑의 바인딩된 수신 대상으로 송금 트리거 |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | 새 지갑 생성 (기본값은 니모닉/개인키 미출력) |

---

## 설정 및 기본 요청 제한

설정 파일은 기본적으로 XDG 표준 경로에 저장되며 `XDG_CONFIG_HOME` 및 `CRYPTOSWEEP_CONFIG` 환경 변수로 재정의할 수 있습니다:

```text
~/.config/cryptosweep/config.json   # 지갑 및 설정 (기본 평문, 선택적 AES-256-GCM 전체 파일 암호화)
~/.config/cryptosweep/storage.json  # 민감하지 않은 로컬 부트스트랩 메타데이터 (기기 ID, 암호화/iCloud 동기화/잠금 설정, 필요 시 생성)
~/.config/cryptosweep/events.log    # 로컬 실행 및 송금 이벤트 로그 (iCloud 동기화 제외)
```

> 새 경로에 설정 파일이 없고 이전 경로(`~/Library/Application Support/CryptoSweep/`)에 `config.json` / `storage.json` / `events.log`가 감지되면, 앱 시작 시 `0600` 권한으로 안전하게 마이그레이션 복사합니다(기존 파일은 삭제하지 않음).

| 설정 항목 | 기본값 | 최소/허용 범위 | 설명 |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | UI 및 CLI 법정화폐 표시 단위 |
| `settings.language` | `"system"` | `"system"` 또는 언어팩 코드 | 인터페이스 언어 (14개 주요 언어 독립 JSON 언어팩 내장, 동적 확장 가능) |
| `settings.autoCheckUpdates` | `true` | 불리언 | 앱 시작 시 GitHub 새 버전 자동 확인 (알림 전용, 무단 설치 안 함) |
| `settings.checkIntervalSeconds` | `120`초 | `60...3600`초 | 자동 폴링 간격; 공용 노드 속도 제한 방지를 위해 최소 60초 |
| `providers.priceCacheSeconds` | `120`초 | `60...600`초 | CoinGecko 시세 캐시 유지 시간 |
| 수동 새로고침 쿨다운 | `15`초 | 고정 하한 | 연속 클릭으로 인한 급격한 요청 제한 방지 |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | 임계값 도달 시 자동 브로드캐스트 또는 알림 후 수동 확인 대기 |
| `settings.maxConsecutiveAutoTransferFailures` | `3`회 | `1...10`회 | 연속 실패 상한 도달 시 해당 지갑의 자동 송금 자동 차단(일시 중지) |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | TRC20 컨트랙트 호출 총 에너지 상한 (스테이킹 및 소각 포함, 0이면 TRC20 실패; 미활성화 대상은 `≥ 65,000,000` 권장) |
| `settings.useKeychainForSecrets` | `false` | 불리언 | 민감 필드를 macOS 키체인에 저장하는 선택적 옵션 |
| `settings.sweepDryRun` | `false` | 불리언 | 테스트 단계에서는 설정에서 Dry-Run 모의 모드 활성화를 권장 |

---

## 보안 안내

- **기본 로컬 평문 저장 (선택적 전체 파일 암호화 + iCloud Drive 동기화)**: 니모닉과 개인키는 기본적으로 `~/.config/cryptosweep/config.json`에 평문 JSON으로 저장됩니다(디렉터리 `0700`, 파일 `O_CREAT | O_EXCL` + `0600` 원자적 쓰기). **Git으로 `~/.config` dotfiles를 관리하는 경우 반드시 `cryptosweep/`을 `.gitignore`에 추가하세요.**
- **선택적 AES-256-GCM 전체 파일 암호화**: 설정에서 원클릭으로 활성화하면 `CommonCrypto` `PBKDF2-HMAC-SHA512`(600,000 라운드 + 32바이트 무작위 솔트)와 `CryptoKit` `AES-256-GCM`(저장할 때마다 12바이트 무작위 Nonce 갱신 + AAD 바인딩 메타데이터)으로 `config.json` 전체를 암호화합니다. **Touch ID / 시스템 인증 잠금 해제 기억**(참고: ad-hoc 서명 빌드에서는 파생 키를 로컬 로그인 키체인에 저장하고 앱 계층 `LAContext`로 게이트 제어하므로 최고 수준의 격리가 필요하면 잠금 해제 기억을 해제하고 매번 마스터 비밀번호를 직접 입력하세요), **유휴 자동 잠금** 및 원클릭 잠금을 지원합니다. CLI에서는 터미널 비표시 비밀번호 입력 또는 `CRYPTOSWEEP_PASSWORD_FILE` 환경 변수로 잠금을 해제할 수 있습니다.
- **선택적 iCloud Drive 암호화 동기화**: 로컬 암호화를 켠 후 암호화 봉투(`config.enc.json`)를 `iCloud Drive/CryptoSweep/`(사용자 지정 폴더 가능)과 동기화할 수 있으며 평문 동기화는 거부됩니다. `NSFileCoordinator`로 `.icloud` 자리표시자 다운로드와 다중 기기 리비전 충돌(충돌 사본 자동 백업)을 처리하며, 새 Mac이 다른 기기의 설정을 가져올 때는 2대 동시 중복 송금을 막기 위해 로컬 자동 송금 마스터 스위치를 기본으로 일시 중지합니다.
- **손상된 설정 보호**: 설정 파일 파싱 실패 시 원본 파일을 덮어쓰지 않고 `.corrupt-<타임스탬프>.bak` 백업을 생성합니다. 잠금 상태의 암호화 파일은 손상으로 오판하지 않습니다.
- **공개 조회 보안**: 주소 잔액 조회와 멀티체인 식별 시 노드에는 공개 주소만 전송되며 개인키나 니모닉은 절대 업로드되지 않습니다.
- **비가역적 위험**: 블록체인 송금은 브로드캐스트된 후 취소할 수 없습니다. 첫 테스트 시 `dry-run` 모드를 활성화하거나 "알림 후 확인" 전략으로 전환하는 것을 권장합니다.

---

## CI 및 자동 릴리스

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): 매 push / PR마다 `macos-15` 러너에서 `./build.sh`, 서명 검증 및 `selftest`를 자동 실행합니다.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): `v*` 태그를 푸시하거나 수동 실행 시 버전 번호를 자동 반영해 `.dmg` / `.zip` / `SHA256SUMS.txt`를 패키징하고 GitHub Release를 게시합니다.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## 프로젝트 구조

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 다국어 README 13종 (메인 README 포함 총 14개 언어)
│   └── screenshots/                # README v1.3.0 비식별화 스크린샷 (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # 버전 변경 로그
├── build.sh                        # 원클릭 빌드, 아이콘 복사, 패키징 및 ad-hoc 서명
├── config.example.json             # 예시 설정 파일
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # 설정, XDG 경로, 구버전 마이그레이션, 주소록, 법정화폐, 차단기 및 의존 해제
    ├── Crypto/                     # 순수 Swift 암호학 및 BTC/ETH/TRON 트랜잭션 인코딩/서명
    ├── Resources/
    │   ├── bip39-english.txt       # BIP-39 영문 단어 목록
    │   └── Locales/                # 14개 주요 언어 독립 JSON 언어팩 (무코드 확장)
    ├── Services/
    │   ├── Localization.swift      # 동적 언어팩 로딩, 시스템 언어 매칭 및 안전한 단일 패스 자리표시자 포매팅
    │   ├── UpdateService.swift     # GitHub Release 확인, SHA-256/서명 자가 점검, 원자적 교체 및 무잔여물 정리
    │   ├── TxService.swift         # 통합 트랜잭션 구성, 실시간 수수료/리소스 추정, 안전 요율 계산 및 브로드캐스트
    │   ├── MonitorEngine.swift     # 주기 모니터링, Multicall3 폴백, 사전 점검/차단기, 콜드 월렛 검증 및 일괄 송금
    │   ├── WalletGenerator.swift   # BIP-39 콜드 월렛 생성 및 3중 폐루프 검증 (파생/서명검증/디스크 재읽기)
    │   ├── WalletResolver.swift    # 키 파생 및 주소/매개변수 검증
    │   ├── ExplorerURL.swift       # EVM 네트워크 프리셋 및 블록 탐색기 링크 생성
    │   ├── KeychainHelper.swift    # 선택적 macOS 키체인 저장
    │   ├── ConfigCrypto.swift      # 선택적 PBKDF2-SHA512 + AES-256-GCM 전체 파일 암호화, Touch ID 잠금 해제 및 저장 메타데이터
    │   ├── CloudSyncService.swift  # iCloud Drive 암호화 설정 동기화, 자리표시자 다운로드 및 다중 기기 충돌 보호
    │   ├── Network.swift           # 전역 도메인 속도 제한, 일시적 DNS/네트워크 재시도 및 [host] 컨텍스트
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid 개요, 컨트랙트 조회 및 에너지/대역폭 리소스
    │   ├── PriceService.swift      # CoinGecko CNY/USD 이중 법정화폐 일괄 시세 조회 및 캐시
    │   ├── TokenCatalog.swift      # 검증된 메인넷 TRC20 / ERC20 토큰 목록
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # 로그 읽기/쓰기, 비우기 및 내보내기
    ├── UI/
    │   ├── DesignSystem.swift      # 공용 컴포넌트, 통합 폼 컨트롤 체계, SurfaceCard, AllocationBar 및 MetricBar
    │   ├── PopoverView.swift       # 메인 패널, 비중 막대, 단축키, 드래그 정렬 및 자동 송금 오류 방지 안내
    │   ├── TransferWizardView.swift# 통합 4단계 송금 마법사 (진단/지갑 선택 또는 생성 검증/확인/실행)
    │   ├── WalletDetailView.swift  # 상세 화면, TRON 에너지 진행 막대, 전체 주소 및 보유 비중
    │   ├── WalletEditorView.swift  # 카드형 지갑 추가/편집, 스마트 식별, 콜드 월렛 생성 검증 및 실시간 준비 점검
    │   ├── AddressLookupView.swift # 주소 잔액 즉시 조회
    │   ├── SettingsView.swift      # 2단 네이티브 설정 센터 (일반/자동 송금/노드/주소록/암호화 동기화/정보)
    │   ├── VaultSheets.swift       # 잠금/해제 패널, 암호화 켜기/비밀번호 변경/끄기, iCloud 복원 및 충돌 해결 시트
    │   ├── EventsView.swift        # 로그 필터링, 내보내기 및 비우기
    │   ├── AboutView.swift         # 정보 창, 버전 진단 정보 및 MITNC-1.0 라이선스 표시
    │   ├── AppMain.swift           # 메뉴 막대 상태 피드백, 절전 해제 새로고침 및 포커스 이탈 시 자동 닫힘
    │   └── AppModel.swift          # 뷰 모델, 설정 감시 및 안전한 삭제 연동
    ├── CLI.swift                   # CLI 하위 명령 구현
    ├── SelfTest.swift              # 970개 오프라인 자가 점검
    └── main.swift                  # 앱 진입점
```
