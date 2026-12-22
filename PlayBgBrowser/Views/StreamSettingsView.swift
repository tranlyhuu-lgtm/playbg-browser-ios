import SwiftUI

struct StreamSettingsView: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var tabManager: BrowserTabManager
    @ObservedObject var orientation = OrientationManager.shared
    let onOpenHistory: () -> Void
    let onPlayDirectURL: (URL, String) -> Void
    let onOpenBookmark: (URL) -> Void

    @State private var streamURLText: String = ""
    @State private var streamTitle: String = ""
    @State private var newBmTitle: String = ""
    @State private var newBmURL: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Phát link Video Online (MP4 / HLS .m3u8)") {
                    TextField("Dán link https://.../video.mp4 hoặc .m3u8", text: $streamURLText)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)

                    TextField("Tên hiển thị (tùy chọn)", text: $streamTitle)

                    HStack {
                        Button {
                            playEnteredStream()
                        } label: {
                            Label("Phát tắt màn hình", systemImage: "play.fill")
                        }
                        .disabled(streamURLText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                        Spacer()

                        Button("Link mẫu") {
                            let demo = "https://storage.googleapis.com/gtv-videos-bucket/sample/BigBuckBunny.mp4"
                            streamURLText = demo
                            streamTitle = "Big Buck Bunny (Demo)"
                            if let url = URL(string: demo) {
                                onPlayDirectURL(url, streamTitle)
                            }
                        }
                    }
                }

                Section("Phát nền, Chặn quảng cáo & Giao diện") {
                    Toggle("Phát nền khi tắt màn hình", isOn: $coordinator.backgroundPlayEnabled)
                    Toggle("Chặn quảng cáo YouTube & Web (2 tầng)", isOn: $coordinator.adBlockEnabled)
                    Toggle("Tự động ẩn thanh công cụ & thanh dưới", isOn: $coordinator.autoHideBarsEnabled)
                    Toggle("Tính năng tải Video / MP3", isOn: $coordinator.videoDownloadEnabled)
                    Toggle("Trình duyệt chế độ Máy tính (Desktop)", isOn: $coordinator.desktopMode)

                    Button(action: onOpenHistory) {
                        Label("Lịch sử duyệt web (\(tabManager.history.count) trang)", systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        orientation.toggleLandscape()
                    } label: {
                        Label(
                            orientation.isLandscapeLocked ? "Đang khóa xoay ngang — Nhấn để về dọc" : "Xoay ngang màn hình (Landscape)",
                            systemImage: orientation.isLandscapeLocked ? "iphone" : "iphone.landscape"
                        )
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text(
                            coordinator.sleepTimerRemainingSec > 0
                                ? "Hẹn giờ tắt: còn \(BrowserURLHelper.formatDuration(Double(coordinator.sleepTimerRemainingSec)))"
                                : "Hẹn giờ tự dừng phát"
                        )
                        .font(.subheadline)

                        HStack(spacing: 8) {
                            ForEach([15, 30, 45, 60], id: \.self) { mins in
                                Button("\(mins)p") {
                                    coordinator.startSleepTimer(minutes: mins)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            if coordinator.sleepTimerRemainingSec > 0 {
                                Button("Hủy", role: .destructive) {
                                    coordinator.startSleepTimer(minutes: 0)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Dấu trang trình duyệt") {
                    HStack {
                        TextField("Tên", text: $newBmTitle)
                        TextField("URL", text: $newBmURL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        Button {
                            let url = BrowserURLHelper.normalizeURL(newBmURL)
                            coordinator.addBookmark(
                                title: newBmTitle.isEmpty ? url.host ?? url.absoluteString : newBmTitle,
                                url: url.absoluteString
                            )
                            newBmTitle = ""
                            newBmURL = ""
                        } label: {
                            Image(systemName: "plus.circle.fill")
                        }
                        .disabled(newBmURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    ForEach(coordinator.bookmarks) { bm in
                        Button {
                            if let url = URL(string: bm.url) {
                                onOpenBookmark(url)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(bm.title)
                                    .foregroundStyle(.primary)
                                Text(bm.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                coordinator.removeBookmark(url: bm.url)
                            } label: {
                                Label("Xóa", systemImage: "trash")
                            }
                        }
                    }
                }

                Section("Mẹo xem YouTube & Liên kết Nova AI trên iPhone") {
                    Text("• Dòng nút Tắt MH/Chặn QC và thanh điều hướng dưới tự ẩn khi cuộn trang — vuốt lên hoặc chạm nút ▲ ở mép dưới để hiện lại.\n• Bật \"Tính năng tải Video / MP3\" ở trên khi cần tải video 1 chạm (mặc định tắt cho gọn nhẹ).\n• Hỗ trợ nhiều Tab (kèm Tab ẩn danh), Lịch sử duyệt web và liên kết trực tiếp từ Nova AI (playbg://).\n• Phiên bản: PlayBg Browser v1.7.1 (build 7) • iOS.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.05, green: 0.06, blue: 0.09))
            .navigationTitle("Link & Cài đặt")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func playEnteredStream() {
        let trimmed = streamURLText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            coordinator.showToast("Đường dẫn phải bắt đầu bằng http:// hoặc https://")
            return
        }
        let title = streamTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        onPlayDirectURL(url, title.isEmpty ? (url.lastPathComponent.isEmpty ? "Video Online" : url.lastPathComponent) : title)
    }
}
