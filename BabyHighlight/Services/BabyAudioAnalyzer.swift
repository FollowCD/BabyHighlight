import Foundation
import AVFoundation
import SoundAnalysis

struct AudioBucketResult {
    var score: Double
    var isBabyLaughter: Bool
}

/// 基于 Apple 内置离线 SoundAnalysis (version1) 的婴儿笑声与互动声极速扫描器
final class BabyAudioAnalyzer: NSObject, SNResultsObserving {
    private let bucketStep: Double
    private var bucketResults: [Int: AudioBucketResult] = [:]

    /// Apple SNClassifierIdentifier.version1 内置婴儿及互动声权重映射
    private let soundWeights: [String: Double] = [
        "baby_laughter": 1.00,
        "giggling": 0.95,
        "belly_laugh": 0.95,
        "chuckle_chortle": 0.85,
        "laughter": 0.78,
        "cheering": 0.75,
        "applause": 0.70,
        "child_speech_kid_speaking": 0.68,
        "babbling": 0.68,
        "singing": 0.65,
        "chatter": 0.50,
        "speech": 0.35,
        "baby_crying": 0.45
    ]

    private let laughterLabels: Set<String> = [
        "baby_laughter", "giggling", "belly_laugh", "chuckle_chortle", "laughter"
    ]

    init(bucketStep: Double = 0.5) {
        self.bucketStep = bucketStep
        super.init()
    }

    func analyze(urlAsset: AVURLAsset) async -> [Int: AudioBucketResult] {
        bucketResults.removeAll()

        // 防御无音轨视频（如静音录屏），避免 SNAudioFileAnalyzer 抛异常
        let audioTracks = (try? await urlAsset.loadTracks(withMediaType: .audio)) ?? []
        guard !audioTracks.isEmpty else { return [:] }

        do {
            let analyzer = try SNAudioFileAnalyzer(url: urlAsset.url)
            let request = try SNClassifySoundRequest(classifierIdentifier: .version1)
            request.windowDuration = CMTime(seconds: 1.0, preferredTimescale: 600)
            request.overlapFactor = 0.5
            try analyzer.add(request, withObserver: self)
            analyzer.analyze()
            return bucketResults
        } catch {
            return [:]
        }
    }

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let classification = result as? SNClassificationResult else { return }
        let midSeconds = classification.timeRange.start.seconds + (classification.timeRange.duration.seconds * 0.5)
        guard midSeconds.isFinite, midSeconds >= 0 else { return }
        let bucket = Int(midSeconds / bucketStep)

        var bestScore = 0.0
        var detectedLaughter = false

        for candidate in classification.classifications.prefix(6) {
            guard candidate.confidence >= 0.12 else { continue }
            if let weight = soundWeights[candidate.identifier] {
                let weighted = min(1.0, candidate.confidence * weight * 1.25)
                if weighted > bestScore {
                    bestScore = weighted
                }
                if laughterLabels.contains(candidate.identifier) && candidate.confidence >= 0.25 {
                    detectedLaughter = true
                }
            }
        }

        guard bestScore > 0.10 else { return }
        let previous = bucketResults[bucket]
        bucketResults[bucket] = AudioBucketResult(
            score: max(previous?.score ?? 0, bestScore),
            isBabyLaughter: (previous?.isBabyLaughter ?? false) || detectedLaughter
        )
    }
}
