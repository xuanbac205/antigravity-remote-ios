# Antigravity Remote cho iOS 13+ (Gecko 162)

Ứng dụng điều khiển từ xa **Google Antigravity** (`https://antigravity.google.com`) dành cho iPhone/iPad chạy **iOS 13+ (tối ưu riêng cho iOS 16.3 + TrollStore)**, được xây dựng dựa trên nhân trình duyệt **Gecko 162.0** từ [reynard-browser](https://github.com/minh-ton/reynard-browser).

Nhờ sử dụng nhân Gecko hiện đại thay cho WebKit cũ đi kèm iOS 16.3, web app Antigravity Remote, các phiên `/remote-control`, OAuth Google/GitHub, Terminal tương tác và Preview đều hoạt động ổn định.

---

## Tính năng nổi bật

- **Mở thẳng vào Antigravity Remote:** Vào app là mở ngay `https://antigravity.google.com/` ở chế độ toàn màn hình giống app native (ẩn thanh địa chỉ & toolbar thừa).
- **Nút điều khiển nổi (Floating Pill):** Kéo thả tự do và tự dính sát cạnh màn hình, chạm để mở bảng điều khiển nhanh:
  - **Dán & Mở link `/remote-control`:** Nhận trực tiếp link `https://antigravity.google.com/r/...`, đường dẫn `/r/...`, hoặc link tunnel.
  - **Chạy nền & Thông báo xong task:** Giữ Gecko chạy ngầm (audio im lặng `.mixWithOthers`, không ngắt nhạc đang nghe, tự ngắt sau 2 giờ để tiết kiệm pin) kết hợp WebExtension theo dõi trang `antigravity.google.com` — tự bắn thông báo iOS (Màn hình khóa / Banner + âm báo) khi Agent hoàn thành task hoặc cần bạn duyệt quyền, hỗ trợ cả **Remote Agents (cloud)** lẫn **Remote Control**.
  - **Chuyển nhanh Mobile ↔ Desktop UI:** Bật Desktop UI ngay trên iPhone/iPad để mở bảng **Overview (Interactive Terminal, Review Changes, Live Previews, Live Browser)**.
  - **Chuyển khung hiển thị:** Bật/tắt thanh công cụ trình duyệt truyền thống khi cần.
  - **Quản lý nhiều phiên & popup OAuth:** Chuyển nhanh giữa các tab/phiên đang mở hoặc tạo phiên mới.
- **Sửa lỗi User-Agent trên Google:** Không giả danh Chrome trên nhân Gecko tại `antigravity.google.com` và `accounts.google.com` để tránh lỗi giao diện và đăng nhập.
- **Cài song song độc lập:** Sử dụng Bundle ID riêng (`com.antigravity.remote`) và URL scheme `antigravity-remote://`, không ghi đè lên Reynard Browser gốc.

---

## Cài đặt trên iOS 16.3 (TrollStore)

Tải trực tiếp file `AntigravityRemote-TrollStore.tipa` từ trang [Releases](https://github.com/xuanbac205/antigravity-remote-ios/releases/latest) (hỗ trợ TrollStore trên iOS 14 – 16.6.1, 17.0; cài vĩnh viễn và **tự động bật JIT** cho hiệu năng tối đa).

### Cài nhanh 1 chạm qua TrollStore
Mở link sau bằng Safari trên iPhone/iPad đã cài TrollStore (bật *URL Scheme Enabled* trong cài đặt TrollStore):

```text
apple-magnifier://install?url=https://github.com/xuanbac205/antigravity-remote-ios/releases/latest/download/AntigravityRemote-TrollStore.tipa
```

> **Lưu ý micro (Microphone):** Trên TrollStore, nếu không thấy mục bật/tắt Microphone trong *Cài đặt iOS*, hãy mở TrollStore → chọn **Antigravity** → chuyển **Switch Registration** sang **User** (**User Registration**) rồi cấp quyền micro (xem [reynard-browser#591](https://github.com/minh-ton/reynard-browser/issues/591)).

---

## Quy trình build (GitHub Actions ~5 phút)

Thay vì biên dịch lại toàn bộ mã nguồn Firefox C++/Rust (mất ~15 giờ), workflow [build-antigravity.yml](.github/workflows/build-antigravity.yml) chạy `tools/ci/prepare-prebuilt-gecko.sh` để tái sử dụng trực tiếp runtime Gecko 162.0 (`arm64`) đã biên dịch sẵn từ bản phát hành `0.25.1` của Reynard, kết hợp tái tạo bộ header C/Objective-C++ tương ứng rồi biên dịch tầng app Swift bằng Xcode 26.6.

---

## Giấy phép & Ghi công

- Dựa trên mã nguồn xuất sắc của [minh-ton/reynard-browser](https://github.com/minh-ton/reynard-browser) (tag `0.25.1`).
- Dự án tuân thủ giấy phép **GNU General Public License v3.0** (`LICENSE`), ngoại trừ thư mục `patches/` áp dụng **Mozilla Public License 2.0** (`LICENSE.firefox`).
