import SwiftUI

struct StreamSettingsView: View {
    @ObservedObject var coordinator: PlaybackCoordinator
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

                Section("Phát nền & Hẹn giờ tắt") {
                    Toggle("Phát khi tắt màn hình", isOn: $coordinator.backgroundPlayEnabled)
                    Toggle("Trình duyệt chế độ Máy tính (Desktop)", isOn: $coordinator.desktopMode)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(
                            coordinator.sleepTimerRemainingSec > 0
                                ? "Đang đếm ngược: \(BrowserURLHelper.formatDuration(Double(coordinator.sleepTimerRemainingSec)))"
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

                Section("Mẹo sử dụng trên iOS") {
                    Text("• Video Offline và link .mp4 / .m3u8 phát bằng AVPlayer chạy nền khi khóa màn hình 100% ổn định kèm nút điều khiển màn hình khóa.\n• Với trình duyệt web (như YouTube), hãy bật \"Chế độ Máy tính (Desktop)\" hoặc thu nhỏ Picture-in-Picture (PiP) nếu trang web tự dừng khi khóa màn hình — hoặc bấm nút Phát ngay trên màn hình khóa để tiếp tục nghe.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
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
