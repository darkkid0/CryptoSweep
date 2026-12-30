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
  <strong>Türkçe</strong> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

Saf Swift ile yazılmış, **sıfır üçüncü taraf bağımlılıklı**, hafif macOS menü çubuğu kripto cüzdan izleme, varlık sorgulama ve güvenli otomatik transfer aracı. macOS 13+ (Apple Silicon `arm64`) için yerel olarak geliştirilmiştir; **BTC / ETH (Arbitrum / Base / Optimism / Polygon / BNB Chain dahil EVM ağları) / TRON (TRC20)** çoklu zincir varlıklarının gerçek zamanlı değerlemesini, adım adım güvenli transfer sihirbazını, eşiğe ulaşıldığında otomatik transferi, **14 bağımsız dil paketi arasında anında geçişi**, **otomatik GitHub sürüm denetimi ile isteğe bağlı tek tıkla atomik güncellemeyi (eski sürümü sıfır kalıntıyla temizler)** ve isteğe bağlı **AES-256-GCM tam dosya yerel şifreleme ile iCloud Drive şifreli eşzamanlamayı** destekler. Tüm değişiklik geçmişi için [Değişiklik Günlüğü (CHANGELOG.md)](../../CHANGELOG.md) dosyasına bakın.

---

## Arayüz Önizlemesi

<p align="center">
  <img src="../screenshots/popover.jpg" alt="CryptoSweep v1.3.0 menü çubuğu ana paneli" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="CryptoSweep v1.3.0 yerel çift sütunlu Ayarlar merkezi (14 dil ve güncellemeler)" width="49%" />
  <img src="../screenshots/about.jpg" alt="CryptoSweep v1.3.0 Hakkında ve GitHub sürüm güncellemeleri" width="49%" />
</p>

> Yukarıdaki tüm görseller `v1.3.0` için anonimleştirilmiş demo ekran görüntüleridir (örnek adresler ve tanıtım varlıkları). Ana panel yerel macOS 13+ kart tasarım dilini benimser; üst bölümde iCloud eşzamanlama durumu, tek tıkla kilitleme ve yeni sürüm uyarısı yer alırken toplam varlık değerini (CNY / USD), çoklu token dağılım çubuğunu ve otomatik transfer anahtarını gösterir. Ayarlar merkezi ise yerel çift sütunlu gezinme düzeniyle 14 dilde anında geçiş, yatay simgeli segmentli denetimler ve dahili tek tıkla GitHub güncellemesi sunar.

---

<a id="core-features"></a>
## Temel Özellikler

- **Menü çubuğunda sürekli erişim, durum göstergeleri ve odak kaybında otomatik kapanma**
  - Sistem menü çubuğunda sessizce çalışır (`LSUIElement`, Dock simgesi yok); isteğe bağlı olarak sabit genişlikli kompakt toplam portföy değerini (`¥12.3k` / `$12.3k`) gösterir ve hata, eşik aşımı veya onay bekleyen transfer durumlarında durum simgesini otomatik olarak günceller.
  - Panel dışına tıklandığında veya başka bir uygulamaya geçildiğinde açılır pencere otomatik kapanır; düzenleme, sorgulama, ayrıntılar, transfer sihirbazı veya ayarlar gibi alt pencereler açıkken sabit kalır, böylece adres ya da anahtar kopyalamak için diğer uygulamalara rahatça geçebilirsiniz.
  - Ana panel kısayolları: `⌘R` yenile, `⌘F` adres sorgula, `⌘N` cüzdan ekle, `⌘,` Ayarlar, `⌘E` Olay Günlüğü, `⌘Q` çık.
- **Akıllı içe aktarma ve otomatik zincir algılama**
  - Tek bir giriş alanına kurtarma ifadesi (mnemonic), genişletilmiş özel anahtar (`xprv`/`tprv`), WIF, 64 karakterlik hex özel anahtar veya açık adres yapıştırarak adayları otomatik türetin (`⌘V` ve pano düğmesi desteklenir).
  - Çoklu zincir özel anahtarlarında ve kurtarma ifadelerinde tüm zincirlerin açık adres bakiyelerini eşzamanlı sorgular ve toplam değere göre en iyi eşleşmeleri sıralar.
- **Çoklu varlık keşfi ve Multicall3 hızlandırması**
  - Aynı adresteki başlıca TRC20 / ERC20 tokenlarını otomatik keşfeder ve `(zincir, adres, sözleşme)` bazında tekilleştirerek toplar; ETH/EVM ağlarında Blockscout erişilemez olduğunda **Multicall3** üzerinden tek bir `eth_call` çağrısıyla yerleşik 9 ana ağ ERC20 tokenının tamamını topluca sorgular.
  - Spam, airdrop veya tanınmayan tokenlar ayrı bir grupta gösterilir; **toplam değere dahil edilmez ve transfer edilmesi engellenir**.
- **Birleşik 4 adımlı güvenli transfer sihirbazı ve soğuk kasa üçlü kapalı devre doğrulaması**
  - **1. Adım — Aktarılabilirlik tanısı ve çoklu varlık planlaması**: aktarılabilir ve aktarılamaz varlıkları gerekçeleriyle tek tek listeler; çoklu seçim, tümünü gönderme veya belirli tutar girme ve yerel gas rezervi destekler; token ile yerel coin birlikte aktarılırken **"önce tokenlar → sonra yerel coin"** sırasını zorunlu kılar ve token kalırken yerel coin sıfırlanacaksa gas tükenme riski uyarısı verir.
  - **2. Adım — Kayıtlı alıcı cüzdan seçimi veya yeni doğrulanmış soğuk kasa oluşturma**: aynı zincirdeki "Doğrulanmış Kasa"ları, kayıtlı cüzdanları ve Adres Defteri'ni öncelikli listeler (kaynak cüzdanı otomatik hariç tutar); yerel kayıtlı hedef yoksa doğrudan yeni kasa oluşturma akışına yönlendirir ve sırasıyla **kurtarma ifadesi ile özel anahtardan bağımsız türetme kontrolü → çevrimdışı Secp256k1 imzalama/doğrulama/açık anahtar kurtarma öz testi → yerel diskten geri okuma ve doğrulama → zincir üstü salt okunur erişilebilirlik kontrolü (etkinleştirilmemiş TRON adresi uyarısı dahil)** adımlarını yürütür; tüm yerel kontroller geçilmeden transfer izni verilmez.
  - **3. Adım — Gerçek zamanlı ücret ve yön onayı**: her işlem için güncel ağ ücret oranlarını / TRON enerji ve bant genişliğini çeker; "Gönderen Cüzdan ↓ Alıcı Cüzdan" akışını, yürütme sırasını, tahmini ücreti ve beklenen net tutarı açıkça gösterir.
  - **4. Adım — Sıralı yürütme ve sonuç takibi**: önceki token transferi başarısız olursa gas'ı korumak için yerel coin transferini otomatik atlar; her işlem için `txid`, kopyalama düğmesi ve blok gezgini bağlantısı sunar.
- **Eşiğe ulaşıldığında otomatik transfer (ön koşul koruması + zincir üstü yakıt ön kontrolü + devre kesici)**
  - Etkinleştirmeden önce tüm hazırlık koşullarını zorunlu olarak denetler (özel anahtar, eşik `> 0`, kendi kendine olmayan geçerli hedef, döngü/zincirleme aktarım koruması, `nativeGasReserve < threshold`); cüzdan hazır değilse anahtarı engeller ve eksikleri tamamlamak için düzenleme sayfasına yönlendirir.
  - Alıcı soğuk kasalar otomatik çıkışı engellemek için varsayılan olarak `isVault = true` işaretlenir; başka cüzdanların alıcı hedefi olan bir yerel cüzdan silindiğinde, bağımlı cüzdanların otomatik transferi otomatik duraklatılır ve hedef adresi temizlenir.
  - Yayınlamadan önce zincir üstü yakıt ön kontrolü yapar (örneğin TRON'da enerji yetersizken `fee_limit = 0` ise veya TRX enerji yakım ücretini karşılamıyorsa işlemi atlayarak `OUT_OF_ENERGY` nedeniyle boşa TRX yakılmasını önler).
  - İki yürütme politikası destekler — **Oto Gönder** (tam otomatik yayınlama) ve **Bildir & Onayla** (eşiğe ulaşıldığında yalnızca bildirim gönderir ve kartta turuncu "Gönderimi Onayla" düğmesini vurgular) — ayrıca aynı adresteki tanınan tokenları birlikte aktarmayı (önce token, sonra yerel coin), yerel gas rezervini ve **ardışık hatalarda otomatik devre kesiciyi** destekler.
- **Herhangi bir adresin bakiyesini doğrudan sorgulama**
  - Herhangi bir BTC / ETH / TRON açık adresinin tüm varlıklarını, birim fiyatlarını ve güncel itibari toplam değerini tek tıkla sorgular; "İzlemeye Ekle" ve blok gezgini kısayolu sunar; yanlışlıkla yapıştırılan kurtarma ifadelerini, özel anahtarları ve `xprv` anahtarlarını otomatik engeller.
- **Bağımsız çoklu dil paketleri (14 yaygın dil + Sistem dili, kod değiştirmeden genişletilebilir)**
  - **Basitleştirilmiş Çince (`zh-Hans`), Geleneksel Çince (`zh-Hant`), İngilizce (`en`), Japonca (`ja`), Korece (`ko`), İspanyolca (`es`), Fransızca (`fr`), Almanca (`de`), Brezilya Portekizcesi (`pt-BR`), Rusça (`ru`), İtalyanca (`it`), Vietnamca (`vi`), Türkçe (`tr`) ve Endonezce (`id`)** olmak üzere **14 bağımsız JSON dil paketi** dahildir (`Sources/CryptoSweep/Resources/Locales/` altında her biri 1,339 eksiksiz 1:1 arayüz ve servis anahtarı içerir). "Sistem dili" ve "Ayarlar → Genel" üzerinden tek tıkla anında dil değişimi desteklenir; menü çubuğu, açılır panel, sistem menüleri, adres sorgulama, akıllı algılama, ücret tahmini, soğuk kasa doğrulama, hata iletileri, masaüstü bildirimleri ve kilit ekranı yeniden başlatma gerekmeden anında güncellenir.
  - Çalışma zamanında `Locales/*.json` dizinini otomatik tarayarak dilleri dinamik kaydeder; yeni bir dil eklemek için Swift kaynak koduna dokunmadan yalnızca yeni bir `<lang>.json` (`code`, `name`, `englishName`, `strings` alanlarıyla) eklemek yeterlidir.
- **Otomatik GitHub güncelleme denetimi ve isteğe bağlı temiz tek tıkla güncelleme**
  - "Ayarlar → Genel" bölümünden başlangıçta GitHub Releases üzerinde yeni sürüm denetimini açıp kapatabilirsiniz (12 saatlik bekleme süresi; yalnızca bildirir, asla sessizce kurmaz); sürüm notlarını "Ayarlar → Hakkında" sekmesinden veya ana paneldeki yeni sürüm rozetinden görüntüleyebilirsiniz.
  - **İsteğe bağlı tek tıkla güncelleme ("Güncelle ve Yeniden Başlat")**: yalnızca resmi GitHub alan adlarına izin verir, `SHA256SUMS.txt` doğrulamasını zorunlu kılar; arşiv açıldıktan sonra `CFBundleIdentifier`, SemVer sürüm düşürme koruması, kod imzası, `arm64` mimarisi ve ikili çalışma öz testini doğrular; tüm kontroller geçince `.app` paketini atomik olarak değiştirir (hata halinde otomatik geri alır) ve **eski sürüm ile geçici dizinleri anında siler**, ayrıca başlatma sırasında olası yarım kalmış kalıntıları temizler.
- **Çoklu itibari para birimi, çoklu EVM ağı, isteğe bağlı şifreli eşzamanlama ve birleşik yerel macOS arayüzü**
  - Ayarlar merkezi solda 6 sekmeli gezinme ve sağda kartlı ayrıntı düzeni kullanır; **CNY / USD** geçişi, **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain** için tek tıkla ön tanımlı RPC ve Chain ID doldurma ile Adres Defteri yönetimi sunar; uygulamanın 10 görünümünün tamamı ortak yerel macOS denetim sistemini (yatay simgeli segmentli seçiciler, odak çerçeveli giriş alanları, yerel menü seçiciler ve özel anahtarlar) paylaşır.
  - Varsayılan olarak düz metin `~/.config/cryptosweep/config.json` formatını korur (test ve sorun giderme kolaylığı için), ancak isteğe bağlı **AES-256-GCM tam dosya yerel şifreleme** (Touch ID ile kilit açma + boşta otomatik kilitleme), **iCloud Drive çift yönlü şifreli eşzamanlama** (çoklu Mac çakışma koruması ve çift cihaz eşzamanlı oto-transfer önleme kalkanı dahil) ve cüzdan bazında macOS Anahtar Zinciri saklama seçeneği de sağlar.
  - Küresel alan adı hız sınırlayıcı `HostRateLimiter`, salt okunur isteklerde geçici DNS/ağ hataları ve `429 / 5xx` için geri çekilmeli yeniden deneme (`[host]` hata ön ekiyle; **işlem yayınlama asla otomatik yeniden denenmez**), başlangıç hatasında `30s` hızlı kendini toparlama ve macOS uykudan uyanınca otomatik yenileme.

---

## Desteklenen Zincirler ve Yerleşik Ana Ağ Token Kataloğu

| Zincir | Yerel Varlık | Yerleşik Fiyatlandırılabilir Tokenlar (Doğrulanmış Ana Ağ Sözleşmeleri) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH; ana ağ ve test ağı destekli) | — |
| Ethereum & EVM | `ETH` (EIP-1559; Arbitrum / Base / Optimism / Polygon / BNB Chain vb. destekli) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Cüzdanı veya yapılandırma dosyasını düzenleyerek özel ERC20 / TRC20 sözleşmeleri ekleyebilirsiniz.

---

## Kurulum ve Derleme

### Yöntem 1: GitHub Releases Üzerinden İndirme

**Releases** sayfasına gidip `CryptoSweep-vX.Y.Z-macos-arm64.dmg` veya `.zip` paketini indirin ve `/Applications` klasörüne taşıyın.

Yayın paketleri **ad-hoc yerel imza** ile imzalandığından (ücretli Apple Developer sertifikasıyla noter onayı yapılmadığından), ilk açılışta "geliştirici doğrulanamıyor" uyarısı alırsanız şu komutları çalıştırın:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Yöntem 2: Kaynak Koddan Derleme

Gereksinimler: macOS 13.0+, Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Komut Satırı (CLI) Kullanımı

| Komut | Açıklama |
| --- | --- |
| `cryptosweep` | Menü çubuğu GUI uygulamasını başlatır |
| `cryptosweep selftest` | Çevrimdışı kriptografi ve temel mantık öz testlerini çalıştırır (**970 test**) |
| `cryptosweep lookup <adres>` | Herhangi bir BTC / ETH / TRON açık adresinin tüm varlıklarını ve güncel itibari değerini doğrudan sorgular (Multicall3 dahil) |
| `cryptosweep check` | İzleme motorunu salt okunur kullanarak tüm cüzdanların çoklu token bakiyelerini ve tekilleştirilmiş toplam değeri sorgular |
| `cryptosweep derive` | Yapılandırmayı doğrular ve her cüzdanın türetilen adresini yazdırır |
| `cryptosweep --tick` | Arayüz olmadan tek bir izleme döngüsü (otomatik transfer değerlendirmesi dahil) çalıştırır ve çıkar |
| `cryptosweep --sweep <cüzdan-ID>` | Arayüz olmadan belirtilen cüzdanın bağlı hedefine transfer başlatır |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Yeni cüzdan oluşturur (varsayılan olarak kurtarma ifadesi/özel anahtar gösterilmez) |

---

## Yapılandırma ve Varsayılan Hız Sınırları

Yapılandırma dosyaları varsayılan olarak XDG standart dizininde saklanır (`XDG_CONFIG_HOME` ve `CRYPTOSWEEP_CONFIG` ortam değişkenleriyle geçersiz kılınabilir):

```text
~/.config/cryptosweep/config.json   # Cüzdanlar ve ayarlar (varsayılan düz metin, isteğe bağlı AES-256-GCM tam dosya şifreleme)
~/.config/cryptosweep/storage.json  # Hassas olmayan yerel önyükleme üst verileri (cihaz kimliği, şifreleme/iCloud eşzamanlama/kilit ayarları, gerektiğinde oluşturulur)
~/.config/cryptosweep/events.log    # Yerel çalışma ve transfer olay günlüğü (iCloud ile eşzamanlanmaz)
```

> Yeni konumda yapılandırma henüz yoksa ve eski `~/Library/Application Support/CryptoSweep/` klasöründe `config.json` / `storage.json` / `events.log` dosyaları tespit edilirse, açılışta `0600` izinleriyle güvenli biçimde kopyalanarak taşınır (eski dosyalar silinmez).

| Yapılandırma Anahtarı | Varsayılan | Alt Sınır / Aralık | Açıklama |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Arayüz ve CLI'da gösterilen itibari para birimi |
| `settings.language` | `"system"` | `"system"` veya dil paketi kodu | Arayüz dili (14 yerleşik JSON paketi, dinamik olarak genişletilebilir) |
| `settings.autoCheckUpdates` | `true` | Mantıksal | Başlangıçta yeni GitHub sürümlerini otomatik denetler (yalnızca bildirir, sessiz kurulum yapmaz) |
| `settings.checkIntervalSeconds` | `120` sn | `60...3600` sn | Otomatik sorgulama aralığı; genel düğümlerde hız sınırına takılmamak için en az 60 sn |
| `providers.priceCacheSeconds` | `120` sn | `60...600` sn | CoinGecko fiyat önbellek süresi |
| Manuel yenileme bekleme süresi | `15` sn | Sabit alt sınır | Arka arkaya yenileme tıklamalarının ani hız sınırını tetiklemesini önler |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Eşiğe ulaşınca otomatik yayınlama veya yalnızca bildirimle manuel onay bekleme |
| `settings.maxConsecutiveAutoTransferFailures` | `3` kez | `1...10` kez | Ardışık hata üst sınırına ulaşıldığında ilgili cüzdanın otomatik transferini devre kesiciyle duraklatır |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | TRC20 sözleşme çağrıları için toplam enerji üst sınırı (stake ve TRX yakımı dahil; 0 değeri TRC20'yi başarısız kılar; etkinleştirilmemiş hedef için ≥ 65,000,000 önerilir) |
| `settings.useKeychainForSecrets` | `false` | Mantıksal | Hassas alanları isteğe bağlı olarak macOS Anahtar Zinciri'nde saklar |
| `settings.sweepDryRun` | `false` | Mantıksal | Test aşamasında Ayarlar'dan simülasyon (`dry-run`) modunu açmanız önerilir |

---

## Güvenlik Notları

- **Varsayılan yerel düz metin depolama (isteğe bağlı tam dosya şifreleme + iCloud Drive eşzamanlama)**: kurtarma ifadeleri ve özel anahtarlar varsayılan olarak `~/.config/cryptosweep/config.json` dosyasında düz metin JSON olarak tutulur (dizin `0700`, dosya `O_CREAT | O_EXCL` + `0600` atomik yazım); **`~/.config` dotfiles klasörünüzü Git ile yönetiyorsanız `cryptosweep/` dizinini mutlaka `.gitignore` dosyasına ekleyin.**
- **İsteğe bağlı AES-256-GCM tam dosya şifreleme**: Ayarlar'dan tek tıkla etkinleştirildiğinde tüm `config.json` dosyası `CommonCrypto` `PBKDF2-HMAC-SHA512` (600,000 tur + 32 bayt rastgele tuz) ve `CryptoKit` `AES-256-GCM` (her kayıtta yenilenen 12 bayt rastgele Nonce + AAD bağlı üst veri) ile şifrelenir; **Touch ID / sistem kimlik doğrulamasıyla hatırlanan kilit açma** (not: ad-hoc imzalı sürüm türetilen anahtarı yerel oturum Anahtar Zinciri'nde tutar ve `LAContext` uygulama katmanı denetimiyle korur; en yüksek yalıtım için hatırlanan kilit açmayı kapalı bırakıp ana parolayı her seferinde elle girebilirsiniz), **boşta otomatik kilitleme** ve tek tıkla kilitleme desteklenir; CLI tarafında terminalde yankısız parola girişi veya `CRYPTOSWEEP_PASSWORD_FILE` ortam değişkeniyle kilit açılabilir.
- **İsteğe bağlı iCloud Drive şifreli eşzamanlama**: yerel şifreleme açıldıktan sonra şifreli zarf (`config.enc.json`) `iCloud Drive/CryptoSweep/` klasörüne (özel dizin destekli) eşzamanlanabilir; düz metin eşzamanlaması kesinlikle reddedilir. `.icloud` yer tutucu indirmeleri ve çoklu Mac sürüm çakışmaları `NSFileCoordinator` ile yönetilir (çakışma yedeği otomatik kaydedilir); yeni bir Mac başka bir cihazdan yapılandırma çektiğinde, çift cihazdan eşzamanlı mükerrer transferi önlemek için yerel ana otomatik transfer anahtarı varsayılan olarak duraklatılır.
- **Bozuk yapılandırma koruması**: yapılandırma ayrıştırma başarısız olduğunda orijinal dosya üzerine yazılmaz, `.corrupt-<zaman-damgası>.bak` yedeği oluşturulur; kilitli şifreli dosyalar asla yanlışlıkla bozuk olarak değerlendirilmez.
- **Açık sorgu gizliliği**: adres bakiye sorgulama ve çoklu zincir algılama düğümlere yalnızca açık adresleri gönderir; özel anahtar veya kurtarma ifadesi asla yüklenmez.
- **Geri döndürülemezlik riski**: blokzincir transferleri yayınlandıktan sonra geri alınamaz; ilk denemelerde önce `dry-run` modunu açmanız veya "Bildir & Onayla" politikasına geçmeniz önerilir.

---

## CI ve Otomatik Yayınlama

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): her push / PR'da `macos-15` üzerinde otomatik olarak `./build.sh`, imza doğrulama ve `selftest` çalıştırır.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): bir `v*` etiketi itildiğinde veya elle tetiklendiğinde sürüm numarasını otomatik yazar, `.dmg` / `.zip` / `SHA256SUMS.txt` dosyalarını paketler ve GitHub Release yayınlar.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Proje Yapısı

```text
.
├── .github/workflows/              # ci.yml ve release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 çok dilli README (ana README ile toplam 14 dil)
│   └── screenshots/                # v1.3.0 anonimleştirilmiş ekran görüntüleri (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist ve AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # Sürüm değişiklik günlüğü
├── build.sh                        # Tek komutla derleme, simge kopyalama, paketleme ve ad-hoc imzalama
├── config.example.json             # Örnek yapılandırma
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Yapılandırma, XDG yolları, eski sürüm taşıma, Adres Defteri, para birimi, devre kesici ve bağımlılık çözme
    ├── Crypto/                     # Saf Swift kriptografi ve BTC/ETH/TRON işlem kodlama ile imzalama
    ├── Resources/
    │   ├── bip39-english.txt       # BIP-39 İngilizce kelime listesi
    │   └── Locales/                # 14 bağımsız JSON dil paketi (kod değiştirmeden genişletilebilir)
    ├── Services/
    │   ├── Localization.swift      # Dinamik dil paketi yükleme, sistem dili eşleştirme ve güvenli tek geçişli yer tutucu biçimlendirme
    │   ├── UpdateService.swift     # GitHub Release denetimi, SHA-256/imza öz kontrolü, atomik değiştirme ve kalıntısız temizlik
    │   ├── TxService.swift         # Birleşik işlem oluşturma, gerçek zamanlı ücret/kaynak tahmini, güvenli ücret hesabı ve yayınlama
    │   ├── MonitorEngine.swift     # Periyodik izleme, Multicall3 yedeği, ön kontrol/devre kesici, soğuk kasa doğrulama ve toplu transfer
    │   ├── WalletGenerator.swift   # BIP-39 soğuk kasa üretimi ve üçlü kapalı devre doğrulama (türetme/imza/diskten geri okuma)
    │   ├── WalletResolver.swift    # Anahtar türetme ve adres/parametre doğrulama
    │   ├── ExplorerURL.swift       # EVM ağ ön ayarları ve blok gezgini bağlantıları
    │   ├── KeychainHelper.swift    # İsteğe bağlı macOS Anahtar Zinciri depolaması
    │   ├── ConfigCrypto.swift      # İsteğe bağlı PBKDF2-SHA512 + AES-256-GCM tam dosya şifreleme, Touch ID kilit açma ve depolama üst verileri
    │   ├── CloudSyncService.swift  # iCloud Drive şifreli yapılandırma eşzamanlama, yer tutucu indirme ve çoklu Mac çakışma koruması
    │   ├── Network.swift           # Küresel alan adı hız sınırlama, geçici DNS/ağ yeniden denemeleri ve [host] bağlamı
    │   ├── ChainApi.swift          # BTC Esplora ve ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # TRONGrid genel bakış, sözleşme sorguları ve enerji/bant genişliği kaynakları
    │   ├── PriceService.swift      # CoinGecko CNY/USD toplu fiyat sorgulama ve önbellekleme
    │   ├── TokenCatalog.swift      # Doğrulanmış ana ağ TRC20 / ERC20 token kataloğu
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Günlük okuma, yazma, temizleme ve dışa aktarma
    ├── UI/
    │   ├── DesignSystem.swift      # Paylaşılan bileşenler, birleşik form denetimleri, SurfaceCard, AllocationBar ve MetricBar
    │   ├── PopoverView.swift       # Ana panel, dağılım çubuğu, kısayollar, sürükle-bırak sıralama ve oto-transfer güvenlik uyarıları
    │   ├── TransferWizardView.swift# Birleşik 4 adımlı transfer sihirbazı (tanı/hedef seçimi veya yeni kasa doğrulama/onay/yürütme)
    │   ├── WalletDetailView.swift  # Ayrıntı görünümü, TRON enerji ilerleme çubuğu, tam adres ve varlık dağılımı
    │   ├── WalletEditorView.swift  # Kart tabanlı cüzdan ekleme/düzenleme, akıllı algılama, soğuk kasa doğrulama ve canlı hazırlık denetimi
    │   ├── AddressLookupView.swift # Doğrudan adres bakiye sorgulama
    │   ├── SettingsView.swift      # İki sütunlu yerel Ayarlar merkezi (Genel/Oto-Transfer/Düğüm/Adres Defteri/Şifreleme/Hakkında)
    │   ├── VaultSheets.swift       # Kilit/açma paneli, şifreleme açma/parola değiştirme/kapatma, iCloud kurtarma ve çakışma çözme ekranları
    │   ├── EventsView.swift        # Olay günlüğü filtreleme, dışa aktarma ve temizleme
    │   ├── AboutView.swift         # Hakkında penceresi, sürüm tanılama bilgileri ve MITNC-1.0 lisans görünümü
    │   ├── AppMain.swift           # Menü çubuğu durum geri bildirimi, uykudan uyanınca yenileme ve odak kaybında otomatik kapanma
    │   └── AppModel.swift          # Görünüm modeli, yapılandırma izleme ve güvenli cüzdan silme bağlantıları
    ├── CLI.swift                   # CLI alt komut uygulamaları
    ├── SelfTest.swift              # 970 çevrimdışı öz test
    └── main.swift                  # Uygulama giriş noktası
```
