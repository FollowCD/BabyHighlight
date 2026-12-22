import Foundation
import AVFoundation
import Vision
import CoreGraphics

struct VisualBucketResult {
    var faceAndSmileScore: Double // V(t) in 0...1
    var movementScore: Double     // M(t) in 0...1
    var junkPenalty: Double       // P(t) in 0...1
    var hasClearFace: Bool
    var hasSmileOrOpenMouth: Bool
}

struct VideoVisualAnalysisOutput {
    var buckets: [Int: VisualBucketResult]
    var sceneFeaturePrint: VNFeaturePrintObservation?
}

/// 基于 Apple Vision 的关键帧极速人脸质量、笑容张口度、肢体动作及镜头晃动检测器
final class BabyVisionAnalyzer {
    private let bucketStep: Double

    init(bucketStep: Double = 0.5) {
        self.bucketStep = bucketStep
    }

    func analyze(urlAsset: AVURLAsset, duration: Double) -> VideoVisualAnalysisOutput {
        let generator = AVAssetImageGenerator(asset: urlAsset)
        generator.appliesPreferredTrackTransform = true // 必须开启，否则竖屏视频旋转 90 度会导致人脸漏检
        generator.maximumSize = CGSize(width: 512, height: 512)
        // 允许对齐最近硬件关键帧（I-Frame），解码速度提升 8~10 倍且不发烫
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance

        // 超长视频（>3分钟）自适应按 1.0 秒采样并插值到 0.5 秒桶，保证单条视频分析在 2~3 秒内完成
        let sampleInterval: Double = duration > 180 ? 1.0 : bucketStep
        let totalBuckets = max(1, Int(ceil(duration / bucketStep)))
        let midTime = duration * 0.5

        var results: [Int: VisualBucketResult] = [:]
        var previousCGImage: CGImage?
        var previousJointPoints: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
        var capturedFeaturePrint: VNFeaturePrintObservation?
        var consecutiveEmptySamples = 0

        var currentTime = 0.0
        while currentTime < duration {
            let cmTime = CMTime(seconds: currentTime, preferredTimescale: 600)
            let bucketIndex = Int(currentTime / bucketStep)

            autoreleasepool {
                guard let cgImage = try? generator.copyCGImage(at: cmTime, actualTime: nil) else {
                    return
                }

                let needFeaturePrint = (capturedFeaturePrint == nil && currentTime >= midTime * 0.8)
                let evaluation = evaluateFrame(
                    cgImage: cgImage,
                    previousCGImage: previousCGImage,
                    previousJoints: &previousJointPoints,
                    extractFeaturePrint: needFeaturePrint,
                    consecutiveEmptySamples: &consecutiveEmptySamples
                )

                if let fp = evaluation.featurePrint {
                    capturedFeaturePrint = fp
                }

                results[bucketIndex] = evaluation.bucket
                if sampleInterval > bucketStep && (bucketIndex + 1) < totalBuckets {
                    results[bucketIndex + 1] = evaluation.bucket
                }
                previousCGImage = cgImage
            }

            currentTime += sampleInterval
        }

        return VideoVisualAnalysisOutput(buckets: results, sceneFeaturePrint: capturedFeaturePrint)
    }

    private func evaluateFrame(
        cgImage: CGImage,
        previousCGImage: CGImage?,
        previousJoints: inout [VNHumanBodyPoseObservation.JointName: CGPoint],
        extractFeaturePrint: Bool,
        consecutiveEmptySamples: inout Int
    ) -> (bucket: VisualBucketResult, featurePrint: VNFeaturePrintObservation?) {
        let faceQualityReq = VNDetectFaceCaptureQualityRequest()
        let faceLandmarksReq = VNDetectFaceLandmarksRequest()
        let bodyPoseReq = VNDetectHumanBodyPoseRequest()
        var requests: [VNRequest] = [faceQualityReq, faceLandmarksReq, bodyPoseReq]

        var registrationReq: VNTrackTranslationalImageRegistrationRequest?
        if let prev = previousCGImage {
            let reg = VNTrackTranslationalImageRegistrationRequest(targetedCGImage: cgImage)
            registrationReq = reg
            // 帧间全局平移单独在上一帧上跑一次轻量配准
            let regHandler = VNImageRequestHandler(cgImage: prev, options: [:])
            try? regHandler.perform([reg])
        }

        var featurePrintReq: VNGenerateImageFeaturePrintRequest?
        if extractFeaturePrint {
            let fpReq = VNGenerateImageFeaturePrintRequest()
            featurePrintReq = fpReq
            requests.append(fpReq)
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform(requests)

        // 1. 计算镜头剧烈晃动惩罚
        var shakePenalty = 0.0
        if let alignment = registrationReq?.results?.first as? VNImageTranslationAlignmentObservation {
            let tx = Double(alignment.alignmentTransform.tx) / Double(max(1, cgImage.width))
            let ty = Double(alignment.alignmentTransform.ty) / Double(max(1, cgImage.height))
            let shift = hypot(tx, ty)
            if shift > 0.22 {
                shakePenalty = 0.85 // 甩镜头或边走边拍地板
            } else if shift > 0.12 {
                shakePenalty = 0.40
            }
        }

        // 2. 计算人脸正脸质量与笑容张口度 V(t)
        let qualityFaces = faceQualityReq.results ?? []
        let landmarkFaces = faceLandmarksReq.results ?? []

        var bestFaceScore = 0.0
        var hasClearFace = false
        var hasSmile = false

        for face in qualityFaces {
            let area = Double(face.boundingBox.width * face.boundingBox.height)
            // 宝宝脸占画面 3% ~ 55% 视觉观感最佳
            let sizeFactor: Double
            if area >= 0.04 && area <= 0.50 {
                sizeFactor = 1.0
            } else if area >= 0.015 {
                sizeFactor = 0.7
            } else {
                sizeFactor = 0.35
            }

            let yaw = abs(face.yaw?.doubleValue ?? 0.0)
            let frontalFactor = yaw < 0.45 ? 1.0 : (yaw < 0.85 ? 0.72 : 0.45)
            let captureQuality = Double(face.faceCaptureQuality ?? 0.45)

            // 匹配同一张脸的嘴部张开笑容程度
            let mouthOpenBonus = computeSmileOpenBonus(for: face.boundingBox, in: landmarkFaces)
            if mouthOpenBonus >= 0.15 {
                hasSmile = true
            }

            let score = min(1.0, (captureQuality * 0.65 + 0.20) * sizeFactor * frontalFactor + mouthOpenBonus)
            if score > bestFaceScore {
                bestFaceScore = score
            }
            if captureQuality >= 0.38 && frontalFactor >= 0.72 {
                hasClearFace = true
            }
        }

        // 3. 计算肢体互动动作分 M(t)（拍手、挥手、迈步）
        var movementScore = 0.0
        let trackedJoints: [VNHumanBodyPoseObservation.JointName] = [
            .leftWrist, .rightWrist, .leftAnkle, .rightAnkle
        ]
        if let pose = bodyPoseReq.results?.first {
            var currentJoints: [VNHumanBodyPoseObservation.JointName: CGPoint] = [:]
            var totalDelta = 0.0
            var validCount = 0

            for joint in trackedJoints {
                if let pt = try? pose.recognizedPoint(joint), pt.confidence > 0.3 {
                    let cgPt = pt.location
                    currentJoints[joint] = cgPt
                    if let prevPt = previousJoints[joint] {
                        totalDelta += hypot(Double(cgPt.x - prevPt.x), Double(cgPt.y - prevPt.y))
                        validCount += 1
                    }
                }
            }
            previousJoints = currentJoints
            if validCount > 0 && shakePenalty < 0.4 {
                let avgDelta = totalDelta / Double(validCount)
                movementScore = min(1.0, avgDelta * 6.5)
            }
        } else {
            previousJoints.removeAll()
        }

        // 4. 连续无人脸且无人体姿态（拍地板/天花板/遮挡空镜）惩罚
        let hasAnyPerson = !qualityFaces.isEmpty || !(bodyPoseReq.results ?? []).isEmpty
        if hasAnyPerson {
            consecutiveEmptySamples = 0
        } else {
            consecutiveEmptySamples += 1
        }

        var junkPenalty = shakePenalty
        if consecutiveEmptySamples >= 3 {
            junkPenalty = max(junkPenalty, 0.88)
        }

        let bucket = VisualBucketResult(
            faceAndSmileScore: bestFaceScore,
            movementScore: movementScore,
            junkPenalty: junkPenalty,
            hasClearFace: hasClearFace,
            hasSmileOrOpenMouth: hasSmile
        )
        let fp = featurePrintReq?.results?.first as? VNFeaturePrintObservation
        return (bucket, fp)
    }

    private func computeSmileOpenBonus(
        for targetBox: CGRect,
        in landmarkFaces: [VNFaceObservation]
    ) -> Double {
        guard let matched = landmarkFaces.min(by: {
            hypot($0.boundingBox.midX - targetBox.midX, $0.boundingBox.midY - targetBox.midY) <
            hypot($1.boundingBox.midX - targetBox.midX, $1.boundingBox.midY - targetBox.midY)
        }) else {
            return 0.0
        }

        guard let innerLips = matched.landmarks?.innerLips?.normalizedPoints,
              let outerLips = matched.landmarks?.outerLips?.normalizedPoints,
              innerLips.count >= 4, outerLips.count >= 4 else {
            return 0.0
        }

        let innerYs = innerLips.map(\.y)
        let outerXs = outerLips.map(\.x)
        guard let minY = innerYs.min(), let maxY = innerYs.max(),
              let minX = outerXs.min(), let maxX = outerXs.max() else {
            return 0.0
        }

        let mouthWidth = Double(max(0.05, maxX - minX))
        let innerHeight = Double(max(0.0, maxY - minY))
        let openRatio = innerHeight / mouthWidth

        // 宝宝大笑或惊喜张嘴时 openRatio 通常 > 0.18
        if openRatio >= 0.22 {
            return 0.25
        } else if openRatio >= 0.12 {
            return 0.15
        }
        return 0.0
    }
}
