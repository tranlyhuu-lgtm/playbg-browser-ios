import SwiftUI

struct VideoDownloadSheetView: View {
    @ObservedObject var downloadManager = VideoDownloadManager.shared
    let onRescan: () -> Void
    let onPlayDownloaded: (DownloadTaskState) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedType: DownloadMediaType = .video

    private let roseAccent = Color(red: 0.95, green: 0.25, blue: 0.42)
    private let violetAccent = Color(red: 0.49, green: 0.23, blue: 0.93)
    private let emeraldAccent = Color(red: 0.06, green: 0.65, blue: 0.48)

    private var videoOptions: [DetectedMediaOption] {
        downloadManager.detectedOptions.filter { $0.mediaType == .video }
    }

    private var audioOptions: [DetectedMediaOption] {
        downloadManager.detectedOptions.filter { $0.mediaType == .audio }
    }

    private var displayedOptions: [DetectedMediaOption] {
        selectedType == .video ? videoOptions : audioOptions
    }

    private var headerTitle: String {
        downloadManager.detectedOptions.first?.title ?? "Phát hiện Video & Âm thanh"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Tiêu đề video đang phát hiện
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Tải xuống 1 chạm")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(.white)
                            Text(headerTitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(2)
                        }
                        Spacer()
                        Button(action: onRescan) {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 34, height: 34)
                                .background(Color.white.opacity(0.10))
                                .clipShape(Circle())
                        }
                    }

                    // 2 nút tải nhanh 1 chạm
                    if !videoOptions.isEmpty || !audioOptions.isEmpty {
                        HStack(spacing: 10) {
                            if let bestVideo = videoOptions.first {
                                Button {
                                    downloadManager.startDownload(option: bestVideo)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "arrow.down.circle.fill")
                                            .font(.title3)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Tải nhanh Video")
                                                .font(.caption.weight(.bold))
                                            Text(bestVideo.height > 0 ? "\(bestVideo.height)p • \(bestVideo.fileExtension.uppercased())" : bestVideo.fileExtension.uppercased())
                                                .font(.caption2)
                                                .opacity(0.85)
                                        }
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 10)
                                    .background(
                                        LinearGradient(colors: [roseAccent, violetAccent], startPoint: .leading, endPoint: .trailing)
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                }
                            }

                            if let bestAudio = audioOptions.first {
                                Button {
                                    downloadManager.startDownload(option: bestAudio)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "music.note")
                                            .font(.title3)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text("Tải nhanh Nhạc")
                                                .font(.caption.weight(.bold))
                                            Text(bestAudio.bitrateKbps > 0 ? "\(bestAudio.fileExtension.uppercased()) • \(bestAudio.bitrateKbps) kbps" : bestAudio.fileExtension.uppercased())
                                                .font(.caption2)
                                                .opacity(0.85)
                                        }
                                    }
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 10)
                                    .background(
                                        LinearGradient(
                                            colors: [Color(red: 0.05, green: 0.62, blue: 0.43), Color(red: 0.01, green: 0.52, blue: 0.78)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                                }
                            }
                        }
                    }

                    // 2 tab chọn thể loại: Video vs Nhạc MP3/M4A
                    HStack(spacing: 8) {
                        categoryTab(
                            type: .video,
                            title: "Video (\(videoOptions.count))",
                            icon: "video.fill",
                            color: roseAccent
                        )
                        categoryTab(
                            type: .audio,
                            title: "Nhạc MP3/M4A (\(audioOptions.count))",
                            icon: "waveform",
                            color: emeraldAccent
                        )
                    }

                    // Danh sách lựa chọn chất lượng
                    if downloadManager.isScanning && displayedOptions.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                                .tint(.white)
                            Text("Đang phát hiện video & phân tích chất lượng...")
                                .font(.footnote)
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                    } else if displayedOptions.isEmpty {
                        VStack(spacing: 10) {
                            Text("Chưa bắt được luồng video trực tiếp")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Text("Hãy bấm Phát video 1–2 giây trên trình duyệt để iPhone tự bắt luồng gốc (HLS/MP4 có sẵn xác thực), rồi bấm nút bên dưới.")
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.68))
                                .multilineTextAlignment(.center)
                            Button(action: onRescan) {
                                Label("Tự phát & Quét luồng ngay", systemImage: "play.circle.fill")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 9)
                                    .background(
                                        LinearGradient(colors: [roseAccent, violetAccent], startPoint: .leading, endPoint: .trailing)
                                    )
                                    .clipShape(Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(18)
                        .background(Color.white.opacity(0.06))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    } else {
                        VStack(spacing: 8) {
                            ForEach(displayedOptions) { opt in
                                qualityOptionRow(opt)
                            }
                        }
                    }

                    // Tiến trình tải xuống
                    if !downloadManager.tasks.isEmpty {
                        Divider().background(Color.white.opacity(0.15))

                        HStack {
                            Text("Tiến trình tải xuống (\(downloadManager.tasks.count))")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                            Spacer()
                            if downloadManager.tasks.contains(where: { $0.status == .completed || $0.status == .failed || $0.status == .cancelled }) {
                                Button("Dọn lịch sử") {
                                    downloadManager.clearFinishedTasks()
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(roseAccent)
                            }
                        }

                        VStack(spacing: 8) {
                            ForEach(downloadManager.tasks.prefix(6)) { task in
                                DownloadTaskCardView(
                                    task: task,
                                    onCancel: { downloadManager.cancelDownload(taskId: task.id) },
                                    onRetry: {
                                        if let opt = task.retryOption {
                                            downloadManager.startDownload(option: opt)
                                        }
                                    },
                                    onPlay: {
                                        onPlayDownloaded(task)
                                        dismiss()
                                    }
                                )
                            }
                        }
                    }
                }
                .padding(16)
            }
            .background(Color(red: 0.06, green: 0.07, blue: 0.11).ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Đóng") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func categoryTab(type: DownloadMediaType, title: String, icon: String, color: Color) -> some View {
        let isSelected = selectedType == type
        return Button {
            selectedType = type
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.caption)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? color : .white.opacity(0.72))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isSelected ? color.opacity(0.20) : Color.white.opacity(0.07))
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isSelected ? color : Color.white.opacity(0.12), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12))
        }
    }

    private func qualityOptionRow(_ option: DetectedMediaOption) -> some View {
        let badgeText: String = {
            if option.mediaType == .audio { return option.fileExtension.uppercased() }
            if option.height >= 2160 { return "4K" }
            if option.height >= 1440 { return "2K" }
            if option.height > 0 { return "\(option.height)p" }
            return option.fileExtension.uppercased()
        }()

        let badgeColor: Color = {
            if option.mediaType == .audio { return emeraldAccent }
            if option.height >= 1080 { return roseAccent }
            if option.height >= 720 { return violetAccent }
            return .blue
        }()

        let metaParts: [String] = [
            option.sourceTag.isEmpty ? nil : option.sourceTag,
            option.estimatedSizeBytes > 0 ? "~\(BrowserURLHelper.formatFileSize(option.estimatedSizeBytes))" : "Dung lượng tự động",
            option.bitrateKbps > 0 ? "\(option.bitrateKbps) kbps" : nil
        ].compactMap { $0 }

        return Button {
            downloadManager.startDownload(option: option)
        } label: {
            HStack(spacing: 12) {
                Text(badgeText)
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(badgeColor)
                    .frame(width: 54, height: 32)
                    .background(badgeColor.opacity(0.20))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(badgeColor.opacity(0.65), lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                VStack(alignment: .leading, spacing: 2) {
                    Text(option.qualityLabel)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(metaParts.joined(separator: "  •  "))
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }

                Spacer()

                Image(systemName: "arrow.down.to.line")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(badgeColor)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            }
            .padding(10)
            .background(Color.white.opacity(0.07))
            .clipShape(RoundedRectangle(cornerRadius: 14))
        }
    }
}

struct DownloadTaskCardView: View {
    let task: DownloadTaskState
    let onCancel: () -> Void
    let onRetry: () -> Void
    let onPlay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(task.errorMessage ?? task.statusDetail)
                        .font(.caption2)
                        .foregroundStyle(task.status == .failed ? Color.red : Color.white.opacity(0.70))
                        .lineLimit(2)
                }

                Spacer()

                switch task.status {
                case .queued, .downloading, .processing:
                    Text("\(task.progressPercent)%")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color(red: 0.95, green: 0.25, blue: 0.42))
                    Button(action: onCancel) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.65))
                    }

                case .completed:
                    Button(action: onPlay) {
                        Label("Phát", systemImage: "play.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(Color(red: 0.06, green: 0.75, blue: 0.52))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color(red: 0.06, green: 0.65, blue: 0.48).opacity(0.22))
                            .clipShape(Capsule())
                    }

                case .failed:
                    Button(action: onRetry) {
                        Label("Thử lại", systemImage: "arrow.clockwise")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.red.opacity(0.7))
                            .clipShape(Capsule())
                    }

                case .cancelled:
                    Text("Đã hủy")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            if task.status == .queued || task.status == .downloading || task.status == .processing {
                ProgressView(value: Double(task.progressPercent), total: 100.0)
                    .tint(Color(red: 0.95, green: 0.25, blue: 0.42))
            }
        }
        .padding(10)
        .background(Color.white.opacity(0.07))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}
