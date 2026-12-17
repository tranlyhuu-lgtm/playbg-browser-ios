# PlayBg Browser cho iOS (SwiftUI + GitHub Actions)

Phiên bản iOS Native (iOS 16.0+) của **PlayBg Browser** — trình duyệt xem video Online & trình phát video Offline hỗ trợ **phát nền khi tắt màn hình**, **Picture-in-Picture (PiP)**, **điều khiển màn hình khóa**, và **hẹn giờ tắt phát**.

## Cách build tự động file `.ipa` bằng GitHub Actions (không cần máy Mac)

### Bước 1: Đưa dự án lên GitHub
1. Tạo một repository mới trên GitHub (ví dụ `PlayBgBrowserIOS`, có thể để **Public** hoặc **Private**).
2. Mở PowerShell trong thư mục `PlayBgBrowserIOS` và đẩy mã nguồn lên:
   ```powershell
   git init
   git add .
   git commit -m "Initial iOS PlayBg Browser"
   git branch -M main
   git remote add origin https://github.com/<TEN_TAI_KHOAN>/PlayBgBrowserIOS.git
   git push -u origin main
   ```

### Bước 2: Tải file `.ipa` từ GitHub Actions
1. Vào tab **Actions** trên repository GitHub của bạn.
2. Chọn workflow **Build iOS IPA (PlayBg Browser)** (tự động chạy khi push, hoặc bấm **Run workflow**).
3. Chờ khoảng 2–3 phút để máy chủ `macos-15` cài XcodeGen, biên dịch bằng Xcode và đóng gói `.ipa`.
4. Khi báo màu xanh (Success), kéo xuống mục **Artifacts** → tải **PlayBgBrowser-iOS-IPA** → giải nén lấy file `PlayBgBrowser-unsigned.ipa`.

### Bước 3: Cài file `.ipa` lên iPhone / iPad từ máy Windows
Do file `.ipa` là bản chưa ký chứng chỉ Apple (unsigned), bạn dùng một trong các công cụ miễn phí sau trên Windows để ký bằng Apple ID cá nhân và cài trực tiếp lên iPhone:
- **Sideloadly** (khuyên dùng trên Windows — đơn giản nhất):
  1. Cài iTunes & iCloud (bản từ web Apple, không phải Microsoft Store) + tải **Sideloadly**.
  2. Cắm iPhone vào máy tính bằng cáp USB → kéo thả `PlayBgBrowser-unsigned.ipa` vào Sideloadly → nhập Apple ID → bấm **Start**.
  3. Trên iPhone: vào *Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị* → **Tin cậy** chứng chỉ Apple ID của bạn, và bật *Chế độ nhà phát triển (Developer Mode)* nếu được hỏi.
- Hoặc dùng **AltStore / SideStore** (tự động gia hạn mỗi 7 ngày qua Wi-Fi) hoặc **TrollStore** (nếu máy hỗ trợ).

## Tính năng trên bản iOS
- **Trình duyệt Video Online (`WKWebView`)**: Chế độ phát nền (`UIBackgroundModes: audio`), hỗ trợ PiP, chế độ Máy tính (Desktop Safari), Dấu trang, điều khiển màn hình khóa (`MPNowPlayingInfoCenter`).
- **Video Offline (`AVPlayer` + kỹ thuật tách video layer khi khóa màn hình)**: Nhập video từ ứng dụng **Tệp (Files)** hoặc **Thư viện Ảnh (Photos)**, chế độ Ẩn hình tiết kiệm pin, tốc độ `0.5x–2.0x`, lặp 1 bài.
- **Link Video Online (`.mp4`, `.m3u8` HLS)** & **Hẹn giờ tự tắt** (15 / 30 / 45 / 60 phút).
