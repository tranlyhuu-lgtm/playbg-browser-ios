import Foundation

enum DownloadMediaType: String, CaseIterable, Equatable {
    case video
    case audio

    var label: String {
        switch self {
        case .video: return "Video"
        case .audio: return "Nhạc MP3/M4A"
        }
    }
}

enum StreamKind: String, Equatable {
    case directVideo
    case directAudio
    case hlsMaster
    case hlsMedia
    case adaptiveVideoAudioPair
}

struct DetectedMediaOption: Identifiable, Equatable {
    let id: String
    let title: String
    let sourcePageUrl: String
    let mediaUrl: String
    let mediaType: DownloadMediaType
    let streamKind: StreamKind
    let qualityLabel: String
    var height: Int = 0
    var bitrateKbps: Int = 0
    var fileExtension: String = "mp4"
    var estimatedSizeBytes: Int64 = 0
    var audioPairUrl: String? = nil
    var audioPairIsHls: Bool = false
    var headers: [String: String] = [:]
    var extractAudioAfterDownload: Bool = false
    var isLiveCaptured: Bool = false
    var itag: Int = 0
    var sourceTag: String = ""

    var sortScore: Int {
        let liveBonus = isLiveCaptured ? 2_000 : 0
        switch mediaType {
        case .video:
            return height * 10_000 + bitrateKbps + liveBonus
        case .audio:
            let mp3Bonus = fileExtension.lowercased() == "mp3" ? 50 : 0
            return bitrateKbps * 10 + liveBonus + mp3Bonus
        }
    }
}

enum DownloadTaskStatus: Equatable {
    case queued
    case downloading
    case processing
    case completed
    case failed
    case cancelled
}

struct DownloadTaskState: Identifiable, Equatable {
    let id: String
    let title: String
    let qualityLabel: String
    let mediaType: DownloadMediaType
    var status: DownloadTaskStatus = .queued
    var progressPercent: Int = 0
    var downloadedBytes: Int64 = 0
    var totalBytes: Int64 = 0
    var statusDetail: String = "Đang chuẩn bị..."
    var savedFileURL: URL? = nil
    var errorMessage: String? = nil
    var retryOption: DetectedMediaOption? = nil
}
