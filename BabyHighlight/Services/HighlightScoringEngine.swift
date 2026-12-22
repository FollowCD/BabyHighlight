import Foundation
import AVFoundation
import Vision

struct VideoHighlightAnalysisResult {
    let timelineScores: [Double]
    let segments: [HighlightSegment]
    let sceneFeaturePrint: VNFeaturePrintObservation?
    let maxPeakScore: Double
}

/// 多模态时间轴融合引擎：结合音频笑声、正脸表情、动作变化与防抖惩罚提取人性化高光区间
final class HighlightScoringEngine {
    private let bucketStep: Double = 0.5
    private let highTriggerThreshold: Double = 0.52
    private let lowSustainThreshold: Double = 0.32
    private let mergeGapSeconds: Double = 2.5
    private let preRollPadding: Double = 1.5
    private let postRollPadding: Double = 1.5
    private let minSegmentDuration: Double = 5.0
    private let maxSegmentDuration: Double = 20.0

    func analyzeVideo(urlAsset: AVURLAsset, duration: Double) async -> VideoHighlightAnalysisResult {
        let audioAnalyzer = BabyAudioAnalyzer(bucketStep: bucketStep)
        let visionAnalyzer = BabyVisionAnalyzer(bucketStep: bucketStep)

        async let audioTask = audioAnalyzer.analyze(urlAsset: urlAsset)
        let visionOutput = await Task.detached(priority: .userInitiated) {
            visionAnalyzer.analyze(urlAsset: urlAsset, duration: duration)
        }.value
        let audioBuckets = await audioTask

        let totalBuckets = max(1, Int(ceil(duration / bucketStep)))
        var rawScores = Array(repeating: 0.0, count: totalBuckets)
        var bucketReasons = Array(repeating: HighlightReason.steadyPortrait, count: totalBuckets)

        for i in 0..<totalBuckets {
            let v = visionOutput.buckets[i]?.faceAndSmileScore ?? 0.0
            let m = visionOutput.buckets[i]?.movementScore ?? 0.0
            let p = visionOutput.buckets[i]?.junkPenalty ?? 0.0
            let clearFace = visionOutput.buckets[i]?.hasClearFace ?? false
            let hasSmile = visionOutput.buckets[i]?.hasSmileOrOpenMouth ?? false

            let a = audioBuckets[i]?.score ?? 0.0
            let hasLaugh = audioBuckets[i]?.isBabyLaughter ?? false

            // 音画共振加成：镜头对准清晰正脸且出现笑声/互动声
            let synergyBonus = (v >= 0.52 && a >= 0.48) ? 0.25 : 0.0

            let combined = (0.45 * v + 0.40 * a + 0.15 * m + synergyBonus) * (1.0 - p)
            rawScores[i] = min(1.0, max(0.0, combined))

            if synergyBonus > 0 && (hasLaugh || hasSmile) {
                bucketReasons[i] = .soundAndSmileSynergy
            } else if hasLaugh || a >= 0.55 {
                bucketReasons[i] = .babyLaughter
            } else if hasSmile || (clearFace && v >= 0.55) {
                bucketReasons[i] = .happyExpression
            } else if m >= 0.50 {
                bucketReasons[i] = .activeMovement
            } else {
                bucketReasons[i] = .steadyPortrait
            }
        }

        // 3 点滑动滤波平滑，避免宝宝笑声换气瞬间断片
        var smoothed = rawScores
        if totalBuckets >= 3 {
            for i in 1..<(totalBuckets - 1) {
                smoothed[i] = min(1.0, 0.25 * rawScores[i - 1] + 0.50 * rawScores[i] + 0.25 * rawScores[i + 1])
            }
        }

        let segments = extractSegments(scores: smoothed, reasons: bucketReasons, duration: duration)
        let maxPeak = smoothed.max() ?? 0.0

        return VideoHighlightAnalysisResult(
            timelineScores: smoothed,
            segments: segments,
            sceneFeaturePrint: visionOutput.sceneFeaturePrint,
            maxPeakScore: maxPeak
        )
    }

    private func extractSegments(
        scores: [Double],
        reasons: [HighlightReason],
        duration: Double
    ) -> [HighlightSegment] {
        var rawIntervals: [(startBucket: Int, endBucket: Int)] = []
        var activeStart: Int?

        for (idx, score) in scores.enumerated() {
            if activeStart == nil {
                if score >= highTriggerThreshold {
                    activeStart = idx
                }
            } else if score < lowSustainThreshold {
                if let start = activeStart {
                    rawIntervals.append((start, max(start, idx - 1)))
                }
                activeStart = nil
            }
        }
        if let start = activeStart {
            rawIntervals.append((start, scores.count - 1))
        }

        // 合并间隔 < 2.5 秒的相邻碎片段
        let maxGapBuckets = Int(round(mergeGapSeconds / bucketStep))
        var merged: [(startBucket: Int, endBucket: Int)] = []
        for interval in rawIntervals {
            if let last = merged.last, (interval.startBucket - last.endBucket) <= maxGapBuckets {
                merged[merged.count - 1].endBucket = interval.endBucket
            } else {
                merged.append(interval)
            }
        }

        // 若全程安静（如熟睡特写）未突破高阈值，自动兜底选取分数最高且稳定的 8 秒精华
        if merged.isEmpty {
            return [buildFallbackBestWindow(scores: scores, reasons: reasons, duration: duration)]
        }

        // 添加呼吸感前后留白、限制单段长度并取峰值 Top 3 段
        var builtSegments: [HighlightSegment] = []
        for interval in merged {
            var startSec = max(0.0, Double(interval.startBucket) * bucketStep - preRollPadding)
            var endSec = min(duration, Double(interval.endBucket + 1) * bucketStep + postRollPadding)

            // 最短保底 5 秒
            if (endSec - startSec) < minSegmentDuration {
                let deficit = minSegmentDuration - (endSec - startSec)
                startSec = max(0.0, startSec - deficit * 0.5)
                endSec = min(duration, startSec + minSegmentDuration)
            }

            // 超长段围绕最高峰裁剪至 20 秒，确保真正起到瘦身提纯效果
            if (endSec - startSec) > maxSegmentDuration {
                let sIdx = max(0, Int(startSec / bucketStep))
                let eIdx = min(scores.count - 1, Int(endSec / bucketStep))
                var peakIdx = sIdx
                for i in sIdx...eIdx where scores[i] > scores[peakIdx] {
                    peakIdx = i
                }
                let peakTime = Double(peakIdx) * bucketStep
                startSec = max(0.0, min(duration - maxSegmentDuration, peakTime - maxSegmentDuration * 0.45))
                endSec = min(duration, startSec + maxSegmentDuration)
            }

            let sBucket = max(0, Int(startSec / bucketStep))
            let eBucket = min(scores.count - 1, Int(endSec / bucketStep))
            var peakScore = 0.0
            var bestReason: HighlightReason = .steadyPortrait
            if sBucket <= eBucket {
                for i in sBucket...eBucket where scores[i] >= peakScore {
                    peakScore = scores[i]
                    bestReason = reasons[i]
                }
            }

            builtSegments.append(
                HighlightSegment(
                    startTime: startSec,
                    endTime: endSec,
                    peakScore: peakScore,
                    primaryReason: bestReason,
                    isSelected: true
                )
            )
        }

        // 按峰值保留最多前 3 段，再按时间顺序排列，且防止重叠
        let topSegments = Array(builtSegments.sorted { $0.peakScore > $1.peakScore }.prefix(3))
            .sorted { $0.startTime < $1.startTime }

        var deduplicated: [HighlightSegment] = []
        for seg in topSegments {
            if let last = deduplicated.last, seg.startTime < last.endTime {
                var mergedLast = last
                mergedLast.endTime = min(duration, max(last.endTime, seg.endTime))
                mergedLast.peakScore = max(last.peakScore, seg.peakScore)
                deduplicated[deduplicated.count - 1] = mergedLast
            } else {
                deduplicated.append(seg)
            }
        }
        return deduplicated
    }

    private func buildFallbackBestWindow(
        scores: [Double],
        reasons: [HighlightReason],
        duration: Double
    ) -> HighlightSegment {
        let targetSec = min(8.0, duration)
        let windowBuckets = max(1, Int(round(targetSec / bucketStep)))
        guard scores.count > windowBuckets else {
            return HighlightSegment(
                startTime: 0,
                endTime: duration,
                peakScore: scores.max() ?? 0.3,
                primaryReason: .steadyPortrait,
                isSelected: true
            )
        }

        var bestStart = 0
        var bestSum = -1.0
        for start in 0...(scores.count - windowBuckets) {
            let sum = scores[start..<(start + windowBuckets)].reduce(0, +)
            if sum > bestSum {
                bestSum = sum
                bestStart = start
            }
        }

        let startSec = Double(bestStart) * bucketStep
        let endSec = min(duration, startSec + targetSec)
        var peakIdx = bestStart
        for i in bestStart..<(bestStart + windowBuckets) where scores[i] > scores[peakIdx] {
            peakIdx = i
        }

        return HighlightSegment(
            startTime: startSec,
            endTime: endSec,
            peakScore: scores[peakIdx],
            primaryReason: reasons[peakIdx],
            isSelected: true
        )
    }
}
