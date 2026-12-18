import AVFoundation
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
            let ext = received.file.pathExtension.isEmpty ? "mov" : received.file.pathExtension
            let tempCopy = FileManager.default.temporaryDirectory
                .appendingPathComponent("import_\(UUID().uuidString).\(ext)")
            try FileManager.default.copyItem(at: received.file, to: tempCopy)
            return Self(url: tempCopy)
        }
    }
}

struct OfflinePlayerView: View {
    @ObservedObject var coordinator: PlaybackCoordinator
    @ObservedObject var orientation = OrientationManager.shared
    @ObservedObject var downloadManager = VideoDownloadManager.shared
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
        ZStack(alignment: .topTrailing) {
            Color(red: 0.05, green: 0.06, blue: 0.09)
                .ignoresSafeArea()

            if coordinator.isFullscreen && coordinator.source == .avPlayer && coordinator.activeMediaURL != nil {
                // Chế độ xem Video Offline Toàn màn hình 100%
                BackgroundAVPlayerView(
                    coordinator: coordinator,
                    detachVideoLayer: coordinator.isAppInBackground && coordinator.backgroundPlayEnabled
                )
                .ignoresSafeArea()

                HStack(spacing: 8) {
                    Button {
                        orientation.toggleLandscape()
                    } label: {
                        Image(systemName: orientation.isLandscapeLocked ? "iphone" : "iphone.landscape")
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(Color.black.opacity(0.6))
                            .clipShape(Circle())
                    }
                    Button {
                        withAnimation { coordinator.isFullscreen = false }
                        if orientation.isLandscapeLocked { orientation.unlockToPortrait() }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.down.right.and.arrow.up.left")
                            Text("Thoát")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 36)
                        .background(Color.black.opacity(0.65))
                        .clipShape(Capsule())
                    }
                }
                .padding(.top, 12)
                .padding(.trailing, 14)
            } else {
                NavigationStack {
                    VStack(spacing: 0) {
                        if coordinator.source == .avPlayer, coordinator.activeMediaURL != nil {
                            if coordinator.audioOnlyMode {
                                audioOnlyBanner
                            } else {
                                BackgroundAVPlayerView(
                                    coordinator: coordinator,
                                    detachVideoLayer: coordinator.isAppInBackground && coordinator.backgroundPlayEnabled
                                )
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 16))
                                .padding(.horizontal, 12)
                                .padding(.top, 6)
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    playerChip(
                                        title: coordinator.backgroundPlayEnabled ? "Tắt MH: BẬT" : "Tắt MH: TẮT",
                                        icon: "headphones",
                                        active: coordinator.backgroundPlayEnabled
                                    ) {
                                        coordinator.backgroundPlayEnabled.toggle()
                                        coordinator.showToast(
                                            coordinator.backgroundPlayEnabled
                                                ? "Đã BẬT phát nền khi tắt màn hình"
                                                : "Đã TẮT phát nền"
                                        )
                                    }

                                    playerChip(
                                        title: "Full",
                                        icon: "arrow.up.left.and.arrow.down.right",
                                        active: false
                                    ) {
                                        withAnimation { coordinator.isFullscreen = true }
                                        orientation.lockLandscape()
                                    }

                                    playerChip(
                                        title: orientation.isLandscapeLocked ? "Dọc" : "Xoay ngang",
                                        icon: orientation.isLandscapeLocked ? "iphone" : "iphone.landscape",
                                        active: orientation.isLandscapeLocked
                                    ) {
                                        orientation.toggleLandscape()
                                    }

                                    playerChip(
                                        title: coordinator.audioOnlyMode ? "Hiện hình" : "Ẩn hình",
                                        icon: coordinator.audioOnlyMode ? "eye" : "eye.slash",
                                        active: coordinator.audioOnlyMode
                                    ) {
                                        coordinator.audioOnlyMode.toggle()
                                    }

                                    playerChip(
                                        title: String(format: "%.2gx", coordinator.playbackSpeed),
                                        icon: "speedometer",
                                        active: coordinator.playbackSpeed != 1.0
                                    ) {
                                        coordinator.cyclePlaybackSpeed()
                                    }

                                    playerChip(
                                        title: coordinator.repeatOne ? "Lặp 1" : "Lặp",
                                        icon: coordinator.repeatOne ? "repeat.1" : "repeat",
                                        active: coordinator.repeatOne
                                    ) {
                                        coordinator.repeatOne.toggle()
                                    }

                                    playerChip(title: "Hẹn giờ", icon: "timer", active: coordinator.sleepTimerRemainingSec > 0) {
                                        onOpenSleepTimer()
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                            }
                        }

                        // Hiển thị tiến trình đang tải ngay đầu tab Video Offline
                        if !downloadManager.tasks.isEmpty {
                            VStack(spacing: 6) {
                                ForEach(downloadManager.tasks.prefix(2)) { task in
                                    DownloadTaskCardView(
                                        task: task,
                                        onCancel: { downloadManager.cancelDownload(taskId: task.id) },
                                        onRetry: {
                                            if let opt = task.retryOption {
                                                downloadManager.startDownload(option: opt)
                                            }
                                        },
                                        onPlay: {
                                            if let url = task.savedFileURL {
                                                coordinator.playWithAVPlayer(
                                                    url: url,
                                                    title: task.title,
                                                    subtitle: "Đã tải • \(task.qualityLabel)"
                                                )
                                            }
                                        }
                                    )
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.top, 6)
                        }

                        // Nút nhập video hiện đại
                        HStack(spacing: 10) {
                            Button {
                                showFileImporter = true
                            } label: {
                                Label("Nhập từ Tệp", systemImage: "folder.badge.plus")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(
                                        LinearGradient(
                                            colors: [Color(red: 0.95, green: 0.25, blue: 0.42), Color(red: 0.65, green: 0.18, blue: 0.55)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            }

                            PhotosPicker(selection: $selectedPhotoItem, matching: .videos) {
                                Label("Nhập từ Ảnh", systemImage: "photo.on.rectangle.angled")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                                    .background(
                                        LinearGradient(
                                            colors: [Color(red: 0.08, green: 0.58, blue: 0.68), Color(red: 0.25, green: 0.35, blue: 0.85)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 14))
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)

                        if filteredItems.isEmpty {
                            VStack(spacing: 12) {
                                Spacer()
                                Image(systemName: "film.stack")
                                    .font(.system(size: 48))
                                    .foregroundStyle(.white.opacity(0.4))
                                Text("Chưa có video offline nào")
                                    .font(.headline)
                                    .foregroundStyle(.white)
                                Text("Nhấn \"Nhập từ Tệp\" hoặc \"Nhập từ Ảnh\" để thêm video/nhạc, hoặc chép trực tiếp vào thư mục PlayBg Browser trong ứng dụng Tệp (Files).")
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
                                            OfflineThumbnailView(item: item)

                                            VStack(alignment: .leading, spacing: 4) {
                                                Text(item.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(.white)
                                                    .lineLimit(2)
                                                Text("\(BrowserURLHelper.formatDuration(item.durationSeconds))  •  \(BrowserURLHelper.formatFileSize(item.fileSizeBytes))")
                                                    .font(.caption)
                                                    .foregroundStyle(.secondary)
                                            }

                                            Spacer()

                                            if coordinator.activeMediaURL == item.fileURL {
                                                Image(systemName: coordinator.isPlaying ? "waveform" : "pause.circle.fill")
                                                    .foregroundStyle(Color(red: 0.96, green: 0.28, blue: 0.45))
                                            }
                                        }
                                        .padding(.vertical, 4)
                                    }
                                    .listRowBackground(
                                        coordinator.activeMediaURL == item.fileURL
                                            ? Color(red: 0.95, green: 0.25, blue: 0.42).opacity(0.16)
                                            : Color(red: 0.09, green: 0.11, blue: 0.16)
                                    )
                                    .swipeActions(edge: .trailing) {
                                        Button(role: .destructive) {
                                            coordinator.deleteOfflineItem(item)
                                        } label: {
                                            Label("Xóa", systemImage: "trash")
                                        }
                                    }
                                }
                            }
                            .listStyle(.insetGrouped)
                            .scrollContentBackground(.hidden)
                        }
                    }
                    .background(Color(red: 0.05, green: 0.06, blue: 0.09))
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

    private func playerChip(title: String, icon: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(title)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(active ? Color(red: 0.95, green: 0.25, blue: 0.42) : Color.white.opacity(0.11))
            .foregroundStyle(.white)
            .clipShape(Capsule())
        }
    }

    private var audioOnlyBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(red: 0.95, green: 0.25, blue: 0.42).opacity(0.28))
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
        .background(Color(red: 0.11, green: 0.13, blue: 0.20))
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }
}

private struct OfflineThumbnailView: View {
    let item: OfflineMediaItem
    @State private var thumbnail: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let img = thumbnail {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 82, height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(item.isAudioOnly ? Color.purple.opacity(0.25) : Color.white.opacity(0.10))
                    .frame(width: 82, height: 52)
                    .overlay(
                        Image(systemName: item.isAudioOnly ? "music.note" : "play.rectangle.fill")
                            .foregroundStyle(.white.opacity(0.8))
                    )
            }

            Text(BrowserURLHelper.formatDuration(item.durationSeconds))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.72))
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .padding(3)
        }
        .task(id: item.id) {
            guard !item.isAudioOnly, thumbnail == nil else { return }
            let url = item.fileURL
            let generated: UIImage? = await Task.detached(priority: .utility) {
                let asset = AVURLAsset(url: url)
                let gen = AVAssetImageGenerator(asset: asset)
                gen.appliesPreferredTrackTransform = true
                gen.maximumSize = CGSize(width: 240, height: 160)
                let time = CMTime(seconds: 1.0, preferredTimescale: 600)
                if let cg = try? gen.copyCGImage(at: time, actualTime: nil) {
                    return UIImage(cgImage: cg)
                }
                return nil
            }.value
            await MainActor.run {
                self.thumbnail = generated
            }
        }
    }
}

private struct BackgroundAVPlayerView: UIViewControllerRepresentable {
    let coordinator: PlaybackCoordinator
    let detachVideoLayer: Bool

    func makeCoordinator() -> PiPDelegate {
        PiPDelegate(playbackCoordinator: coordinator)
    }

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.delegate = context.coordinator
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.updatesNowPlayingInfoCenter = false
        controller.player = detachVideoLayer ? nil : coordinator.avPlayer
        coordinator.activePlayerViewController = controller
        return controller
    }

    func updateUIViewController(_ uiViewController: AVPlayerViewController, context: Context) {
        coordinator.activePlayerViewController = uiViewController
        if detachVideoLayer && !coordinator.isPictureInPictureActive {
            if uiViewController.player != nil {
                uiViewController.player = nil
            }
        } else if !detachVideoLayer {
            if uiViewController.player !== coordinator.avPlayer {
                uiViewController.player = coordinator.avPlayer
            }
        }
    }

    static func dismantleUIViewController(_ uiViewController: AVPlayerViewController, coordinator: PiPDelegate) {
        uiViewController.player = nil
        if coordinator.playbackCoordinator?.activePlayerViewController === uiViewController {
            coordinator.playbackCoordinator?.activePlayerViewController = nil
        }
    }

    final class PiPDelegate: NSObject, AVPlayerViewControllerDelegate {
        weak var playbackCoordinator: PlaybackCoordinator?

        init(playbackCoordinator: PlaybackCoordinator) {
            self.playbackCoordinator = playbackCoordinator
        }

        func playerViewControllerWillStartPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor in
                playbackCoordinator?.isPictureInPictureActive = true
            }
        }

        func playerViewControllerDidStopPictureInPicture(_ playerViewController: AVPlayerViewController) {
            Task { @MainActor in
                playbackCoordinator?.isPictureInPictureActive = false
            }
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            failedToStartPictureInPictureWithError error: Error
        ) {
            Task { @MainActor in
                playbackCoordinator?.isPictureInPictureActive = false
            }
        }

        func playerViewController(
            _ playerViewController: AVPlayerViewController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }
    }
}
