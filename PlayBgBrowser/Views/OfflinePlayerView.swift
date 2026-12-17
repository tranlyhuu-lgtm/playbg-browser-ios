import AVKit
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

private struct ImportedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let tempCopy = FileManager.default.temporaryDirectory
                .appendingPathComponent("import_\(UUID().uuidString).\(received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension)")
            try FileManager.default.copyItem(at: received.file, to: tempCopy)
            return Self(url: tempCopy)
        }
    }
}

struct OfflinePlayerView: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    let onOpenSleepTimer: () -> Void

    @State private var searchText: String = ""
    @State private var showFileImporter: Bool = false
    @State private var selectedPhotoItem: PhotosPickerItem?

    private var filteredItems: [OfflineMediaItem] {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return coordinator.offlineItems
        }
        return coordinator.offlineItems.filter {
            $0.title.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Trình phát AVPlayer (hỗ trợ PiP và tắt màn hình vẫn phát âm thanh)
                if coordinator.source == .avPlayer, coordinator.activeMediaURL != nil {
                    if coordinator.audioOnlyMode {
                        audioOnlyBanner
                    } else {
                        BackgroundAVPlayerView(
                            player: coordinator.avPlayer,
                            detachVideoLayer: coordinator.isAppInBackground && coordinator.backgroundPlayEnabled
                        )
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(Color.black)
                    }

                    // Hàng điều khiển nhanh
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Button {
                                coordinator.audioOnlyMode.toggle()
                            } label: {
                                Label(
                                    coordinator.audioOnlyMode ? "Hiện hình" : "Ẩn hình",
                                    systemImage: coordinator.audioOnlyMode ? "eye" : "eye.slash"
                                )
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color(.secondarySystemBackground))
                                .clipShape(Capsule())
                            }

                            Button {
                                coordinator.cyclePlaybackSpeed()
                            } label: {
                                Label(String(format: "%.2gx", coordinator.playbackSpeed), systemImage: "speedometer")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }

                            Button {
                                coordinator.repeatOne.toggle()
                            } label: {
                                Label(
                                    coordinator.repeatOne ? "Lặp 1: BẬT" : "Lặp 1",
                                    systemImage: coordinator.repeatOne ? "repeat.1" : "repeat"
                                )
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(coordinator.repeatOne ? Color.accentColor.opacity(0.2) : Color(.secondarySystemBackground))
                                .clipShape(Capsule())
                            }

                            Button(action: onOpenSleepTimer) {
                                Label("Hẹn giờ", systemImage: "timer")
                                    .font(.caption.weight(.medium))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color(.secondarySystemBackground))
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                }

                // Nút nhập video từ Tệp (Files) và Thư viện Ảnh (Photos)
                HStack(spacing: 10) {
                    Button {
                        showFileImporter = true
                    } label: {
                        Label("Nhập từ Tệp", systemImage: "folder.badge.plus")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.accentColor.opacity(0.14))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }

                    PhotosPicker(selection: $selectedPhotoItem, matching: .videos) {
                        Label("Nhập từ Ảnh", systemImage: "photo.on.rectangle.angled")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(Color.teal.opacity(0.15))
                            .foregroundStyle(.teal)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

                if filteredItems.isEmpty {
                    VStack(spacing: 12) {
                        Spacer()
                        Image(systemName: "film.stack")
                            .font(.system(size: 46))
                            .foregroundStyle(.secondary)
                        Text("Chưa có video offline nào")
                            .font(.headline)
                        Text("Bấm \"Nhập từ Tệp\" hoặc \"Nhập từ Ảnh\" để thêm video/nhạc. Bạn cũng có thể chép file trực tiếp vào thư mục PlayBg Browser trong ứng dụng Tệp (Files) trên iPhone.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Spacer()
                    }
                } else {
                    List {
                        ForEach(filteredItems) { item in
                            Button {
                                coordinator.playWithAVPlayer(
                                    url: item.fileURL,
                                    title: item.title,
                                    subtitle: "Offline • \(BrowserURLHelper.formatDuration(item.durationSeconds))"
                                )
                            } label: {
                                HStack(spacing: 12) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(item.isAudioOnly ? Color.purple.opacity(0.16) : Color.accentColor.opacity(0.15))
                                            .frame(width: 48, height: 48)
                                        Image(systemName: item.isAudioOnly ? "music.note" : "play.rectangle.fill")
                                            .foregroundStyle(item.isAudioOnly ? .purple : .accentColor)
                                            .font(.title3)
                                    }

                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.title)
                                            .font(.body.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Text("\(BrowserURLHelper.formatDuration(item.durationSeconds))  •  \(BrowserURLHelper.formatFileSize(item.fileSizeBytes))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }

                                    Spacer()

                                    if coordinator.activeMediaURL == item.fileURL {
                                        Image(systemName: coordinator.isPlaying ? "waveform" : "pause.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    coordinator.deleteOfflineItem(item)
                                } label: {
                                    Label("Xóa", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Video Offline")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "Tìm video / âm thanh offline...")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        coordinator.refreshOfflineLibrary()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .fileImporter(
                isPresented: $showFileImporter,
                allowedContentTypes: [.movie, .video, .audio, .mpeg4Movie, .quickTimeMovie, .mp3],
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    for url in urls {
                        coordinator.importOfflineFile(from: url)
                    }
                case .failure(let error):
                    coordinator.showToast("Lỗi chọn tệp: \(error.localizedDescription)")
                }
            }
            .onChange(of: selectedPhotoItem) { newItem in
                guard let newItem else { return }
                Task {
                    if let movie = try? await newItem.loadTransferable(type: ImportedMovie.self) {
                        await MainActor.run {
                            coordinator.importOfflineFile(from: movie.url)
                            try? FileManager.default.removeItem(at: movie.url)
                        }
                    } else {
                        await MainActor.run {
                            coordinator.showToast("Không đọc được video đã chọn từ Thư viện Ảnh")
                        }
                    }
                    await MainActor.run {
                        selectedPhotoItem = nil
                    }
                }
            }
        }
    }

    private var audioOnlyBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.accentColor.opacity(0.25))
                    .frame(width: 48, height: 48)
                Image(systemName: "headphones")
                    .foregroundStyle(.white)
                    .font(.title3)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(coordinator.currentTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("Chế độ chỉ nghe âm thanh • Tắt màn hình vẫn phát")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Spacer()
            Button {
                coordinator.togglePlayPause()
            } label: {
                Image(systemName: coordinator.isPlaying ? "pause.fill" : "play.fill")
                    .foregroundStyle(.white)
                    .font(.title3)
            }
        }
        .padding(14)
        .background(Color(red: 0.08, green: 0.11, blue: 0.18))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}

/// Bọc AVPlayerViewController kèm hỗ trợ PiP và kỹ thuật tách layer video khi vào nền (Apple QA1668)
/// để iOS không tự động tạm dừng âm thanh khi người dùng khóa màn hình.
private struct BackgroundAVPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer
    let detachVideoLayer: Bool

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = false
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        if detachVideoLayer {
            if uiViewController.player != nil {
                uiViewController.player = nil
            }
        } else {
            if uiViewController.player !== player {
                uiViewController.player = player
            }
        }
    }
}
