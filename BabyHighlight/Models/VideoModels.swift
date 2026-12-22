import Foundation
import Photos
import CoreMedia

enum HighlightReason: String, Codable, CaseIterable {
    case soundAndSmileSynergy
    case babyLaughter
    case happyExpression
    case activeMovement
    case steadyPortrait

    var badgeTitle: String {
        switch self {
        case .soundAndSmileSynergy:
            return "笑声 + 清晰正脸"
        case .babyLaughter:
            return "识别到宝宝笑声/互动声"
        case .happyExpression:
            return "表情生动 · 正脸清晰"
        case .activeMovement:
            return "精彩动作互动"
        case .steadyPortrait:
            return "画面稳定特写"
        }
    }

    var iconName: String {
        switch self {
        case .soundAndSmileSynergy:
            return "sparkles"
        case .babyLaughter:
            return "waveform.badge.mic"
        case .happyExpression:
            return "face.smiling.inverse"
        case .activeMovement:
            return "figure.child"
        case .steadyPortrait:
            return "camera.aperture"
        }
    }
}

struct HighlightSegment: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var startTime: Double
    var endTime: Double
    var peakScore: Double
    var primaryReason: HighlightReason
    var isSelected: Bool = true

    var duration: Double {
        max(0.5, endTime - startTime)
    }

    var cmTimeRange: CMTimeRange {
        let start = CMTime(seconds: max(0, startTime), preferredTimescale: 600)
        let dur = CMTime(seconds: duration, preferredTimescale: 600)
        return CMTimeRange(start: start, duration: dur)
    }
}

enum CandidateAnalysisState: String, Equatable {
    case pending
    case analyzing
    case ready
    case skipped
    case purified
}

enum ScanFilterMode: String, CaseIterable, Identifiable {
    case all = "全部长视频"
    case hugeOnly = "超大原片 (>200MB)"
    case burstClusters = "同场景连拍组"

    var id: String { rawValue }
}

struct VideoCandidate: Identifiable {
    let id: String // PHAsset.localIdentifier
    let asset: PHAsset
    let creationDate: Date?
    let duration: Double
    let allocatedBytes: Int64

    var clusterID: UUID?
    var clusterIndex: Int = 0
    var clusterCount: Int = 1
    var isBestInCluster: Bool = false

    /// 0.5 秒步长的综合评分曲线 (0.0 ... 1.0)，用于时间轴波峰可视化
    var timelineScores: [Double] = []
    var segments: [HighlightSegment] = []

    /// 默认 false：拆成独立无损短片（0.3秒直切保留杜比视界 HDR）；开启后合并重编码为 1 条短片
    var mergeSegmentsOnExport: Bool = false
    var analysisState: CandidateAnalysisState = .pending

    var selectedSegments: [HighlightSegment] {
        segments.filter(\.isSelected)
    }

    var selectedHighlightDuration: Double {
        selectedSegments.reduce(0) { $0 + $1.duration }
    }

    var estimatedHighlightBytes: Int64 {
        guard duration > 0 else { return 0 }
        let ratio = min(1.0, max(0.03, selectedHighlightDuration / duration))
        return Int64(Double(allocatedBytes) * ratio)
    }

    var estimatedSavedBytes: Int64 {
        guard !selectedSegments.isEmpty else { return 0 }
        return max(0, allocatedBytes - estimatedHighlightBytes)
    }

    var savingsPercentage: Int {
        guard allocatedBytes > 0 else { return 0 }
        return Int(round((Double(estimatedSavedBytes) / Double(allocatedBytes)) * 100.0))
    }
}

struct BurstCluster: Identifiable {
    let id: UUID
    let creationDate: Date
    var videoIDs: [String]
    var bestVideoID: String?
}

enum ByteFormatterHelper {
    static func string(from bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useGB]
        formatter.countStyle = .file
        formatter.includesUnit = true
        return formatter.string(fromByteCount: bytes)
    }

    static func durationString(seconds: Double) -> String {
        let total = max(0, Int(round(seconds)))
        let mins = total / 60
        let secs = total % 60
        return String(format: "%02d:%02d", mins, secs)
    }
}
