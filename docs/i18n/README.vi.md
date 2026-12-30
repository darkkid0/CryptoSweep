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
  <strong>Tiếng Việt</strong> ·
  <a href="README.tr.md">Türkçe</a> ·
  <a href="README.id.md">Bahasa Indonesia</a>
</p>

Công cụ thanh menu macOS gọn nhẹ bằng Swift thuần, **không phụ thuộc thư viện bên thứ ba**, dùng để theo dõi ví tiền mã hóa, tra cứu tài sản và chuyển khoản tự động an toàn. Thiết kế gốc cho macOS 13+ (Apple Silicon `arm64`), hỗ trợ định giá tài sản đa chuỗi theo thời gian thực cho **BTC / ETH (và các mạng EVM như Arbitrum / Base / Optimism / Polygon / BNB Chain) / TRON (TRC20)**, trình hướng dẫn chuyển tiền an toàn, tự động chuyển khi đạt ngưỡng, **chuyển đổi nóng 14 gói ngôn ngữ độc lập**, **tự động kiểm tra cập nhật GitHub kèm tùy chọn cập nhật nguyên tử một chạm (dọn sạch phiên bản cũ không để lại tệp rác)**, cùng tùy chọn **mã hóa toàn bộ tệp cục bộ bằng AES-256-GCM và đồng bộ bản mã qua iCloud Drive**. Xem toàn bộ lịch sử thay đổi tại [Nhật ký thay đổi (CHANGELOG.md)](../../CHANGELOG.md).

---

## Xem trước giao diện

<p align="center">
  <img src="../screenshots/popover.jpg" alt="Bảng điều khiển chính trên thanh menu của CryptoSweep v1.3.0" width="380" />
</p>

<p align="center">
  <img src="../screenshots/settings.jpg" alt="Trung tâm Cài đặt hai cột gốc của CryptoSweep v1.3.0 (14 ngôn ngữ và cập nhật)" width="49%" />
  <img src="../screenshots/about.jpg" alt="Giới thiệu và cập nhật phiên bản GitHub của CryptoSweep v1.3.0" width="49%" />
</p>

> Tất cả ảnh chụp màn hình trên đều là ảnh minh họa đã ẩn danh của `v1.3.0` (địa chỉ mẫu và tài sản mô phỏng). Bảng điều khiển chính tuân theo chuẩn thẻ giao diện gốc macOS 13+, tích hợp trạng thái đồng bộ iCloud, khóa nhanh một chạm và thông báo phiên bản mới ở thanh trên cùng, hiển thị tổng định giá tài sản (CNY / USD), thanh tỷ trọng nắm giữ đa token và công tắc chuyển tự động; trung tâm Cài đặt sử dụng bố cục điều hướng hai cột gốc, hỗ trợ chuyển đổi nóng 14 ngôn ngữ ngay lập tức, bộ điều khiển phân đoạn ngang kèm biểu tượng và cập nhật GitHub một chạm tích hợp sẵn.

---

<a id="core-features"></a>
## Tính năng cốt lõi

- **Thường trú trên thanh menu, chỉ báo trạng thái & tự động thu gọn khi mất tiêu điểm**
  - Chạy thường trú trên thanh menu hệ thống (`LSUIElement`, không có biểu tượng trên Dock), tùy chọn hiển thị tổng giá trị dạng chữ đơn cách gọn gàng (`¥12.3k` / `$12.3k`), tự động đổi biểu tượng trạng thái khi có lỗi truy vấn, đạt ngưỡng hoặc đang chờ xác nhận chuyển.
  - Tự động thu gọn bảng điều khiển khi nhấp ra ngoài hoặc chuyển sang ứng dụng khác; giữ nguyên trạng thái mở khi đang bật cửa sổ con (chỉnh sửa, tra cứu, chi tiết, trình hướng dẫn, cài đặt) để thuận tiện chuyển qua ứng dụng khác sao chép địa chỉ hoặc khóa.
  - Phím tắt trên bảng chính: `⌘R` làm mới, `⌘F` tra cứu địa chỉ, `⌘N` thêm ví, `⌘,` Cài đặt, `⌘E` Nhật ký sự kiện, `⌘Q` thoát.
- **Nhập ví thông minh & tự động nhận diện chuỗi**
  - Dán cụm từ khôi phục (mnemonic), khóa riêng mở rộng (`xprv`/`tprv`), WIF, khóa riêng hex 64 ký tự hoặc địa chỉ công khai vào một ô duy nhất để tự động suy xuất các ứng viên (hỗ trợ `⌘V` và nút dán từ bộ nhớ tạm).
  - Với khóa riêng/cụm từ khôi phục đa chuỗi, tự động kiểm tra song song số dư địa chỉ công khai trên từng chuỗi và sắp xếp ưu tiên theo tổng giá trị.
- **Phát hiện tài sản đa token & tăng tốc bằng Multicall3**
  - Tự động phát hiện các token TRC20 / ERC20 phổ biến trên cùng địa chỉ và tổng hợp chống trùng lặp theo `(chuỗi, địa chỉ, hợp đồng)`; trên ETH/EVM, khi Blockscout không khả dụng, hệ thống tự động dùng **Multicall3** để truy vấn hàng loạt toàn bộ 9 token ERC20 mainnet tích hợp chỉ trong một lệnh gọi `eth_call`.
  - Token rác, airdrop hoặc không nhận diện được được phân loại hiển thị riêng, **không tính vào tổng giá trị và bị chặn chuyển đi**.
- **Trình hướng dẫn chuyển tiền an toàn 4 bước thống nhất & xác minh khép kín 3 lớp cho ví lạnh**
  - **Bước 1 — Chẩn đoán khả năng chuyển & sắp xếp đa tài sản**: liệt kê từng tài sản có thể chuyển / không thể chuyển kèm lý do, hỗ trợ chọn nhiều tài sản, chuyển toàn bộ hoặc nhập số lượng cụ thể và giữ lại gas coin gốc dự phòng; khi chuyển đồng thời cả token và coin gốc, hệ thống bắt buộc thứ tự **"Chuyển token trước → Chuyển coin gốc sau"** và cảnh báo rủi ro thiếu phí gas nếu rút cạn coin gốc trong khi vẫn còn token.
  - **Bước 2 — Chọn ví nhận đã lưu hoặc tạo mới ví lạnh đã xác minh**: ưu tiên hiển thị "Ví lạnh đã xác minh" cùng chuỗi, ví đã lưu và Danh bạ (tự động loại trừ chính ví nguồn); nếu cục bộ chưa có ví nhận nào, hệ thống hướng dẫn tạo mới trực tiếp và thực hiện tuần tự **kiểm tra suy xuất độc lập từ cụm từ khôi phục và khóa riêng → tự kiểm tra ngoại tuyến ký/xác minh chữ ký/khôi phục khóa công khai Secp256k1 → đọc lại và khôi phục từ ổ đĩa cục bộ → kiểm tra kết nối chỉ đọc trên chuỗi (gồm cảnh báo địa chỉ TRON chưa kích hoạt)**; chỉ cho phép chuyển tiền vào sau khi tất cả bước kiểm tra cục bộ đều đạt.
  - **Bước 3 — Xác nhận phí thời gian thực & chiều giao dịch**: lấy mức phí mạng / năng lượng và băng thông TRON theo thời gian thực, hiển thị rõ luồng "Ví gửi ↓ Ví nhận", thứ tự thực thi, phí ước tính và số tiền thực nhận dự kiến.
  - **Bước 4 — Thực thi tuần tự & theo dõi kết quả**: nếu giao dịch token phía trước thất bại, hệ thống tự động bỏ qua lệnh chuyển coin gốc để bảo toàn gas; hiển thị từng `txid`, nút sao chép và liên kết mở thẳng trên trình khám phá khối.
- **Chuyển tự động khi đạt ngưỡng (kiểm tra chống sai sót trước khi bật + kiểm tra gas trên chuỗi + tự ngắt khi lỗi liên tiếp)**
  - Trước khi bật, bắt buộc kiểm tra đầy đủ điều kiện sẵn sàng (khóa riêng, ngưỡng `> 0`, địa chỉ đích hợp lệ không tự chuyển cho chính mình, chống vòng lặp/chuyển dây chuyền, `nativeGasReserve < threshold`); nếu ví chưa cấu hình xong, công tắc sẽ bị chặn ngay và dẫn tới trang chỉnh sửa để bổ sung.
  - Ví lạnh nhận tiền mặc định mang cờ `isVault = true` để cấm tự động chuyển đi; khi xóa một ví cục bộ đang làm đích nhận của ví khác, hệ thống tự động tạm dừng và xóa địa chỉ đích trên các ví phụ thuộc nhằm tránh chuyển nhầm vào ví đã xóa.
  - Trước khi phát sóng giao dịch, thực hiện kiểm tra trước nhiên liệu trên chuỗi (ví dụ: trên TRON, nếu thiếu năng lượng mà `fee_limit = 0` hoặc TRX không đủ bù phí đốt năng lượng, hệ thống bỏ qua ngay để tránh lỗi `OUT_OF_ENERGY` làm đốt TRX vô ích).
  - Hỗ trợ 2 chiến lược thực thi — **Tự động gửi** (phát sóng hoàn toàn tự động) và **Báo & Xác nhận** (khi đạt ngưỡng chỉ gửi thông báo và làm nổi bật nút "Xác nhận gửi" màu cam trên thẻ ví) — cùng tùy chọn chuyển kèm các token đã nhận diện trên cùng địa chỉ (token trước, coin gốc sau), giữ lại gas coin gốc dự phòng và **tự động ngắt tạm dừng khi gặp lỗi liên tiếp**.
- **Tra cứu trực tiếp số dư của bất kỳ địa chỉ nào**
  - Tra cứu một chạm toàn bộ tài sản, đơn giá và tổng định giá tiền pháp định hiện tại của bất kỳ địa chỉ công khai BTC / ETH / TRON nào, kèm nút "Thêm theo dõi" và mở trình khám phá khối; tự động chặn cụm từ khôi phục, khóa riêng và `xprv` bị dán nhầm.
- **Gói ngôn ngữ độc lập (14 ngôn ngữ phổ biến + Theo hệ thống, mở rộng không cần sửa mã)**
  - Tích hợp sẵn **14 tệp ngôn ngữ JSON độc lập** gồm **Tiếng Trung giản thể (`zh-Hans`), Tiếng Trung phồn thể (`zh-Hant`), Tiếng Anh (`en`), Tiếng Nhật (`ja`), Tiếng Hàn (`ko`), Tiếng Tây Ban Nha (`es`), Tiếng Pháp (`fr`), Tiếng Đức (`de`), Tiếng Bồ Đào Nha (Brazil) (`pt-BR`), Tiếng Nga (`ru`), Tiếng Ý (`it`), Tiếng Việt (`vi`), Tiếng Thổ Nhĩ Kỳ (`tr`) và Tiếng Indonesia (`id`)** (nằm tại `Sources/CryptoSweep/Resources/Locales/`, mỗi gói gồm 1,339 mục giao diện và dịch vụ đầy đủ 1:1), hỗ trợ "Theo hệ thống" và chuyển đổi nóng một chạm trong "Cài đặt → Chung"; mọi thành phần từ thanh menu, bảng điều khiển, menu hệ thống, tra cứu địa chỉ, nhận diện thông minh, ước tính phí, xác minh ví lạnh, thông báo lỗi, thông báo màn hình đến màn hình khóa đều áp dụng tức thì mà không cần khởi động lại.
  - Khi khởi chạy, ứng dụng tự động quét `Locales/*.json` để đăng ký động các ngôn ngữ; để thêm ngôn ngữ mới sau này chỉ cần bổ sung một tệp `<lang>.json` (chứa `code`, `name`, `englishName`, `strings`) mà không cần sửa bất kỳ mã nguồn Swift nào.
- **Tự động kiểm tra cập nhật GitHub & tùy chọn cập nhật sạch một chạm**
  - Có thể bật/tắt tự động kiểm tra bản phát hành mới trên GitHub khi khởi động trong "Cài đặt → Chung" (thời gian chờ 12 giờ, chỉ thông báo và tuyệt đối không tự cài đặt ngầm), hoặc xem nhật ký thay đổi trong "Cài đặt → Giới thiệu" hay tại huy hiệu phiên bản mới trên bảng chính.
  - **Tùy chọn cập nhật một chạm ("Cập nhật & Khởi chạy lại")**: giới hạn nghiêm ngặt chỉ cho phép tải từ tên miền GitHub chính thức, bắt buộc xác minh `SHA256SUMS.txt`; sau khi giải nén tiếp tục kiểm tra `CFBundleIdentifier`, chống hạ cấp SemVer, chữ ký mã, kiến trúc `arm64` và tự kiểm tra tệp nhị phân; khi mọi bước đều đạt, ứng dụng thay thế nguyên tử gói `.app` (tự động hoàn tác nếu lỗi) và **xóa ngay phiên bản cũ cùng thư mục tạm**, đồng thời dọn dẹp phần dư từ các lần gián đoạn bất thường lúc khởi động để giữ máy hoàn toàn sạch sẽ.
- **Đa tiền pháp định, đa mạng EVM, đồng bộ mã hóa tùy chọn & giao diện macOS gốc đồng nhất**
  - Trung tâm Cài đặt gồm thanh điều hướng 6 mục bên trái và chi tiết dạng thẻ bên phải, hỗ trợ chuyển đổi **CNY / USD**, điền nhanh một chạm RPC và Chain ID dựng sẵn cho **Ethereum / Arbitrum / Base / Optimism / Polygon / BNB Chain**, cùng quản lý Danh bạ; toàn bộ 10 màn hình trong ứng dụng dùng chung hệ thống điều khiển macOS đồng nhất (thanh phân đoạn ngang có biểu tượng, ô nhập có viền tiêu điểm, trình chọn menu gốc và công tắc tùy chỉnh).
  - Mặc định giữ tệp văn bản thuần `~/.config/cryptosweep/config.json` (thuận tiện cho kiểm thử và chẩn đoán), đồng thời cung cấp tùy chọn **mã hóa toàn bộ tệp cục bộ AES-256-GCM** (mở khóa bằng Touch ID + tự động khóa khi nhàn rỗi), **đồng bộ bản mã hai chiều qua iCloud Drive** (kèm bảo vệ xung đột đa máy Mac và lá chắn chống hai máy tự động chuyển trùng nhau) cùng công tắc lưu khóa trong Chuỗi khóa macOS cho từng ví.
  - Bộ giới hạn tốc độ theo tên miền toàn cục `HostRateLimiter`, tự động thử lại có giãn cách với lỗi DNS/mạng tạm thời và `429 / 5xx` trên các yêu cầu chỉ đọc (kèm tiền tố lỗi `[host]`, **tuyệt đối không tự thử lại khi phát sóng giao dịch**), tự phục hồi nhanh trong `30s` khi khởi động lỗi và tự làm mới khi macOS thức dậy từ chế độ ngủ.

---

## Các chuỗi được hỗ trợ & danh mục token mainnet tích hợp

| Chuỗi | Tài sản gốc | Token tích hợp có định giá (hợp đồng mainnet đã xác minh) |
| --- | --- | --- |
| Bitcoin | `BTC` (P2PKH / P2SH-P2WPKH / P2WPKH, hỗ trợ mainnet & testnet) | — |
| Ethereum & EVM | `ETH` (EIP-1559; hỗ trợ Arbitrum / Base / Optimism / Polygon / BNB Chain, v.v.) | `USDT`, `USDC`, `DAI`, `WBTC`, `WETH`, `LINK`, `UNI`, `SHIB`, `AAVE` |
| TRON | `TRX` | `USDT`, `USDC`, `USDD`, `TUSD`, `WTRX`, `JST`, `SUN`, `BTT`, `WIN` |

> Bạn có thể thêm hợp đồng ERC20 / TRC20 tùy chỉnh bằng cách chỉnh sửa ví hoặc tệp cấu hình.

---

## Cài đặt & biên dịch

### Cách 1: Tải từ GitHub Releases

Truy cập mục **Releases**, tải `CryptoSweep-vX.Y.Z-macos-arm64.dmg` hoặc `.zip` và kéo vào `/Applications`.

Do bản phát hành dùng **chữ ký cục bộ ad-hoc** (chưa công chứng bằng chứng chỉ Apple Developer trả phí), nếu lần mở đầu tiên macOS báo "không thể xác minh nhà phát triển", hãy chạy:

```bash
xattr -cr /Applications/CryptoSweep.app
open /Applications/CryptoSweep.app
```

### Cách 2: Biên dịch từ mã nguồn

Yêu cầu môi trường: macOS 13.0+, Xcode Command Line Tools (Swift 5.9+).

```bash
./build.sh
./CryptoSweep.app/Contents/MacOS/cryptosweep selftest
open CryptoSweep.app
```

---

## Cách dùng dòng lệnh (CLI)

| Lệnh | Mô tả |
| --- | --- |
| `cryptosweep` | Khởi chạy ứng dụng GUI trên thanh menu |
| `cryptosweep selftest` | Chạy bộ tự kiểm tra ngoại tuyến về mật mã học và logic cốt lõi (**970 bài kiểm tra**) |
| `cryptosweep lookup <địa-chỉ>` | Tra cứu trực tiếp toàn bộ tài sản và giá trị tiền pháp định hiện tại của bất kỳ địa chỉ công khai BTC / ETH / TRON nào (hỗ trợ Multicall3) |
| `cryptosweep check` | Dùng lại bộ máy theo dõi ở chế độ chỉ đọc để kiểm tra số dư đa token của mọi ví và tổng giá trị đã khử trùng lặp |
| `cryptosweep derive` | Kiểm tra cấu hình và in địa chỉ suy xuất của từng ví |
| `cryptosweep --tick` | Thực hiện một lượt kiểm tra theo dõi không giao diện (gồm đánh giá chuyển tự động) rồi thoát |
| `cryptosweep --sweep <ID-ví>` | Kích hoạt không giao diện việc chuyển tài sản của ví chỉ định sang đích đã gắn |
| `cryptosweep generate [--chain btc\|eth\|tron] [--testnet] [--save] [--show-secrets]` | Tạo ví mới (mặc định không hiển thị cụm từ khôi phục / khóa riêng) |

---

## Cấu hình & giới hạn tần suất mặc định

Các tệp cấu hình mặc định nằm trong thư mục chuẩn XDG (có thể ghi đè qua biến môi trường `XDG_CONFIG_HOME` và `CRYPTOSWEEP_CONFIG`):

```text
~/.config/cryptosweep/config.json   # Ví và cài đặt (mặc định văn bản thuần, tùy chọn mã hóa toàn tệp AES-256-GCM)
~/.config/cryptosweep/storage.json  # Siêu dữ liệu khởi động cục bộ không nhạy cảm (ID thiết bị, tùy chọn mã hóa/đồng bộ iCloud/khóa, tạo khi cần)
~/.config/cryptosweep/events.log    # Nhật ký vận hành và giao dịch cục bộ (không đồng bộ lên iCloud)
```

> Nếu đường dẫn mới chưa có cấu hình và phát hiện tệp `config.json` / `storage.json` / `events.log` cũ trong `~/Library/Application Support/CryptoSweep/`, ứng dụng sẽ tự động sao chép di chuyển an toàn với quyền `0600` khi khởi động (không xóa tệp cũ).

| Tùy chọn cấu hình | Mặc định | Giới hạn / phạm vi | Mô tả |
| --- | --- | --- | --- |
| `settings.fiatCurrency` | `CNY` | `CNY` / `USD` | Đơn vị tiền pháp định hiển thị trên giao diện và CLI |
| `settings.language` | `"system"` | `"system"` hoặc mã gói ngôn ngữ | Ngôn ngữ giao diện (14 gói JSON tích hợp sẵn, có thể mở rộng động) |
| `settings.autoCheckUpdates` | `true` | Boolean | Tự động kiểm tra bản phát hành GitHub mới khi khởi động (chỉ thông báo, không tự cài ngầm) |
| `settings.checkIntervalSeconds` | `120` giây | `60...3600` giây | Chu kỳ tự động kiểm tra; tối thiểu 60 giây để tránh bị node công khai giới hạn tần suất |
| `providers.priceCacheSeconds` | `120` giây | `60...600` giây | Thời gian lưu đệm tỷ giá CoinGecko |
| Thời gian chờ làm mới thủ công | `15` giây | Ngưỡng dưới cố định | Tránh bấm làm mới liên tục gây vượt giới hạn đột biến |
| `settings.autoTransferMode` | `auto` | `auto` / `confirm` | Tự động phát sóng khi đạt ngưỡng, hoặc chỉ thông báo và làm nổi bật chờ xác nhận thủ công |
| `settings.maxConsecutiveAutoTransferFailures` | `3` lần | `1...10` lần | Tự động ngắt tạm dừng chuyển tự động của ví đó khi đạt số lần lỗi liên tiếp tối đa |
| `settings.tronFeeLimitSun` | `65000000` sun | `>= 0` | Giới hạn tổng năng lượng cho lời gọi hợp đồng TRC20 (gồm năng lượng đã stake và đốt TRX; đặt 0 sẽ khiến TRC20 thất bại; khuyến nghị ≥ 65,000,000 với địa chỉ chưa kích hoạt) |
| `settings.useKeychainForSecrets` | `false` | Boolean | Tùy chọn bật lưu trường nhạy cảm trong Chuỗi khóa macOS |
| `settings.sweepDryRun` | `false` | Boolean | Khuyến nghị bật chế độ mô phỏng (`dry-run`) trong Cài đặt khi thử nghiệm |

---

## Lưu ý bảo mật

- **Mặc định lưu văn bản thuần cục bộ (tùy chọn mã hóa toàn tệp + đồng bộ iCloud Drive)**: cụm từ khôi phục và khóa riêng mặc định được lưu dạng JSON văn bản thuần tại `~/.config/cryptosweep/config.json` (thư mục `0700`, ghi nguyên tử `O_CREAT | O_EXCL` với quyền `0600`); **nếu bạn quản lý dotfiles `~/.config` bằng Git, nhất định phải thêm `cryptosweep/` vào `.gitignore`.**
- **Tùy chọn mã hóa toàn bộ tệp AES-256-GCM**: khi bật một chạm trong Cài đặt, toàn bộ `config.json` được mã hóa bằng `CommonCrypto` `PBKDF2-HMAC-SHA512` (600,000 vòng + muối ngẫu nhiên 32 byte) và `CryptoKit` `AES-256-GCM` (tạo mới Nonce ngẫu nhiên 12 byte mỗi lần lưu + siêu dữ liệu gắn kèm AAD); hỗ trợ **ghi nhớ mở khóa bằng Touch ID / xác thực hệ thống** (lưu ý: bản ký ad-hoc lưu khóa suy xuất trong Chuỗi khóa đăng nhập cục bộ và kiểm soát truy cập ở tầng ứng dụng qua `LAContext`; nếu cần mức cô lập cao nhất, hãy tắt ghi nhớ mở khóa và nhập mật khẩu chính thủ công mỗi lần), **tự động khóa khi nhàn rỗi** và khóa nhanh một chạm; CLI hỗ trợ nhập mật khẩu ẩn trên terminal hoặc mở khóa qua biến môi trường `CRYPTOSWEEP_PASSWORD_FILE`.
- **Tùy chọn đồng bộ mã hóa qua iCloud Drive**: sau khi bật mã hóa cục bộ, có thể đồng bộ phong bì bản mã (`config.enc.json`) tới `iCloud Drive/CryptoSweep/` (hỗ trợ thư mục tùy chỉnh) và luôn từ chối đồng bộ dữ liệu chưa mã hóa; sử dụng `NSFileCoordinator` để xử lý tải tệp giữ chỗ `.icloud` và xung đột phiên bản giữa nhiều máy (tự động sao lưu bản xung đột); khi máy Mac mới kéo cấu hình từ thiết bị khác, công tắc tổng chuyển tự động cục bộ mặc định được tạm dừng để ngăn hai máy cùng lúc phát sóng trùng lặp.
- **Bảo vệ khi cấu hình bị hỏng**: khi phân tích cú pháp cấu hình thất bại, ứng dụng không bao giờ ghi đè tệp gốc mà tạo bản sao lưu `.corrupt-<dấu-thời-gian>.bak`; tệp đã mã hóa đang ở trạng thái khóa tuyệt đối không bị nhận nhầm là tệp hỏng.
- **An toàn khi tra cứu công khai**: tính năng tra cứu số dư địa chỉ và nhận diện đa chuỗi chỉ gửi địa chỉ công khai tới node, không bao giờ tải lên khóa riêng hay cụm từ khôi phục.
- **Rủi ro không thể đảo ngược**: giao dịch blockchain một khi đã phát sóng sẽ không thể thu hồi; khi thử nghiệm lần đầu, hãy bật `dry-run` hoặc chuyển sang chế độ "Báo & Xác nhận".

---

## CI & phát hành tự động

- [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml): mỗi lần push / PR tự động chạy `./build.sh`, kiểm tra chữ ký và `selftest` trên `macos-15`.
- [`.github/workflows/release.yml`](../../.github/workflows/release.yml): khi đẩy thẻ `v*` hoặc kích hoạt thủ công, tự động ghi số phiên bản, đóng gói `.dmg` / `.zip` / `SHA256SUMS.txt` và tạo GitHub Release.

```bash
git tag -a v1.3.0 -m "CryptoSweep v1.3.0"
git push origin v1.3.0
```

---

## Cấu trúc dự án

```text
.
├── .github/workflows/              # ci.yml & release.yml (macos-15 + Node 24 Actions)
├── docs/
│   ├── i18n/                       # 13 tệp README đa ngôn ngữ (tổng cộng 14 ngôn ngữ cùng README chính)
│   └── screenshots/                # Ảnh chụp màn hình ẩn danh v1.3.0 (popover.jpg / settings.jpg / about.jpg)
├── Resources/                      # Info.plist & AppIcon.icns
├── LICENSE                         # MIT + NO CLAUDE License (MITNC-1.0)
├── CHANGELOG.md                    # Nhật ký thay đổi phiên bản
├── build.sh                        # Biên dịch một lệnh, sao chép biểu tượng, đóng gói và ký ad-hoc
├── config.example.json             # Tệp cấu hình mẫu
└── Sources/CryptoSweep/
    ├── Config/AppConfig.swift      # Cấu hình, đường dẫn XDG, di chuyển bản cũ, Danh bạ, tiền pháp định, tự ngắt lỗi & gỡ liên kết phụ thuộc
    ├── Crypto/                     # Mật mã học bằng Swift thuần và mã hóa/ký giao dịch BTC/ETH/TRON
    ├── Resources/
    │   ├── bip39-english.txt       # Danh sách từ tiếng Anh BIP-39
    │   └── Locales/                # 14 gói ngôn ngữ JSON độc lập (mở rộng không cần sửa mã)
    ├── Services/
    │   ├── Localization.swift      # Tải gói ngôn ngữ động, khớp ngôn ngữ hệ thống & định dạng tham số một lượt an toàn
    │   ├── UpdateService.swift     # Kiểm tra GitHub Release, tự kiểm SHA-256/chữ ký, thay thế nguyên tử & dọn sạch không để lại rác
    │   ├── TxService.swift         # Tạo giao dịch thống nhất, ước tính phí/tài nguyên thời gian thực, tính phí an toàn & phát sóng
    │   ├── MonitorEngine.swift     # Theo dõi định kỳ, dự phòng Multicall3, tiền kiểm/tự ngắt lỗi, xác minh ví lạnh & chuyển hàng loạt
    │   ├── WalletGenerator.swift   # Tạo ví lạnh BIP-39 và xác minh khép kín 3 lớp (suy xuất/ký kiểm/đọc lại đĩa)
    │   ├── WalletResolver.swift    # Suy xuất khóa và kiểm tra hợp lệ địa chỉ/tham số
    │   ├── ExplorerURL.swift       # Cấu hình sẵn mạng EVM và tạo liên kết trình khám phá khối
    │   ├── KeychainHelper.swift    # Lưu trữ tùy chọn trong Chuỗi khóa macOS
    │   ├── ConfigCrypto.swift      # Mã hóa toàn tệp tùy chọn PBKDF2-SHA512 + AES-256-GCM, mở khóa Touch ID & siêu dữ liệu lưu trữ
    │   ├── CloudSyncService.swift  # Đồng bộ cấu hình mã hóa iCloud Drive, tải tệp giữ chỗ & bảo vệ xung đột đa máy
    │   ├── Network.swift           # Giới hạn tốc độ tên miền toàn cục, thử lại DNS/mạng tạm thời & ngữ cảnh [host]
    │   ├── ChainApi.swift          # BTC Esplora & ETH JSON-RPC / Multicall3 / Blockscout
    │   ├── TronApi.swift           # Tổng quan TRONGrid, truy vấn hợp đồng & tài nguyên năng lượng/băng thông
    │   ├── PriceService.swift      # Báo giá hàng loạt CNY/USD từ CoinGecko & bộ nhớ đệm
    │   ├── TokenCatalog.swift      # Danh mục token TRC20 / ERC20 mainnet đã xác minh
    │   ├── AddressLookupService.swift
    │   ├── WalletDetector.swift
    │   └── EventLog.swift          # Đọc, ghi, xóa và xuất nhật ký sự kiện
    ├── UI/
    │   ├── DesignSystem.swift      # Thành phần dùng chung, hệ thống điều khiển biểu mẫu thống nhất, SurfaceCard, AllocationBar & MetricBar
    │   ├── PopoverView.swift       # Bảng chính, thanh tỷ trọng, phím tắt, kéo thả sắp xếp & cảnh báo chống sai sót chuyển tự động
    │   ├── TransferWizardView.swift# Trình hướng dẫn chuyển tiền 4 bước thống nhất (chẩn đoán/chọn ví hoặc tạo mới xác minh/xác nhận/thực thi)
    │   ├── WalletDetailView.swift  # Trang chi tiết, thanh tiến trình năng lượng TRON, địa chỉ đầy đủ & tỷ trọng tài sản
    │   ├── WalletEditorView.swift  # Thêm/sửa ví dạng thẻ, nhận diện thông minh, tạo mới ví lạnh xác minh & kiểm tra sẵn sàng trực tiếp
    │   ├── AddressLookupView.swift # Tra cứu trực tiếp số dư địa chỉ
    │   ├── SettingsView.swift      # Trung tâm Cài đặt hai cột gốc (Chung/Chuyển tự động/Node/Danh bạ/Mã hóa & Đồng bộ/Giới thiệu)
    │   ├── VaultSheets.swift       # Bảng khóa/mở khóa, bật/đổi mật khẩu/tắt mã hóa, khôi phục iCloud & hộp thoại xử lý xung đột
    │   ├── EventsView.swift        # Lọc, xuất và xóa nhật ký sự kiện
    │   ├── AboutView.swift         # Cửa sổ Giới thiệu, thông tin chẩn đoán phiên bản & hiển thị giấy phép MITNC-1.0
    │   ├── AppMain.swift           # Phản hồi trạng thái thanh menu, làm mới khi thức dậy từ ngủ & tự thu gọn khi mất tiêu điểm
    │   └── AppModel.swift          # View model, theo dõi cấu hình & đồng bộ xóa ví an toàn
    ├── CLI.swift                   # Triển khai các lệnh con CLI
    ├── SelfTest.swift              # 970 bài tự kiểm tra ngoại tuyến
    └── main.swift                  # Điểm khởi chạy ứng dụng
```
