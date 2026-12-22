import Foundation
import Vision

/// 同场景连拍视频归并服务：时间间隔 <= 180 秒 + Vision FeaturePrint 场景指纹校验
final class BurstClusterService {
    private let maxTimeGapSeconds: TimeInterval = 180.0
    private let maxFeatureDistance: Float = 14.0

    func clusterCandidates(
        candidates: inout [VideoCandidate],
        featurePrints: [String: VNFeaturePrintObservation]
    ) -> [BurstCluster] {
        guard candidates.count >= 2 else { return [] }

        // 按拍摄时间升序寻找相邻连拍簇
        let indexed = candidates.enumerated().compactMap { idx, item -> (Int, Date, Double, String)? in
            guard let date = item.creationDate else { return nil }
            return (idx, date, item.duration, item.id)
        }.sorted { $0.1 < $1.1 }

        guard indexed.count >= 2 else { return [] }

        var rawGroups: [[Int]] = []
        var currentGroup: [Int] = [indexed[0].0]
        var prevEndTime = indexed[0].1.addingTimeInterval(indexed[0].2)
        var prevID = indexed[0].3

        for item in indexed.dropFirst() {
            let gap = item.1.timeIntervalSince(prevEndTime)
            var isSameScene = gap <= maxTimeGapSeconds

            if isSameScene,
               let fp1 = featurePrints[prevID],
               let fp2 = featurePrints[item.3] {
                var distance: Float = 0
                if (try? fp1.computeDistance(&distance, to: fp2)) != nil {
                    isSameScene = distance <= maxFeatureDistance
                }
            }

            if isSameScene {
                currentGroup.append(item.0)
            } else {
                if currentGroup.count >= 2 {
                    rawGroups.append(currentGroup)
                }
                currentGroup = [item.0]
            }
            prevEndTime = item.1.addingTimeInterval(item.2)
            prevID = item.3
        }
        if currentGroup.count >= 2 {
            rawGroups.append(currentGroup)
        }

        var clusters: [BurstCluster] = []
        for group in rawGroups {
            let clusterID = UUID()
            let groupCount = group.count

            // 找出组内高光峰值最高的一条标为 👑最佳
            let bestArrayIndex = group.max { lhs, rhs in
                let lhsPeak = candidates[lhs].segments.map(\.peakScore).max() ?? 0
                let rhsPeak = candidates[rhs].segments.map(\.peakScore).max() ?? 0
                return lhsPeak < rhsPeak
            }

            for (pos, candidateIdx) in group.enumerated() {
                candidates[candidateIdx].clusterID = clusterID
                candidates[candidateIdx].clusterIndex = pos + 1
                candidates[candidateIdx].clusterCount = groupCount
                candidates[candidateIdx].isBestInCluster = (candidateIdx == bestArrayIndex)
            }

            let videoIDs = group.map { candidates[$0].id }
            let clusterDate = candidates[group[0]].creationDate ?? .now
            let bestID = bestArrayIndex.map { candidates[$0].id }
            clusters.append(
                BurstCluster(
                    id: clusterID,
                    creationDate: clusterDate,
                    videoIDs: videoIDs,
                    bestVideoID: bestID
                )
            )
        }

        return clusters
    }
}
