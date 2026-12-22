import Foundation
import Photos
import Vision
import SwiftData
import UIKit

@MainActor
final class AppViewModel: ObservableObject {
    @Published var authStatus: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var candidates: [VideoCandidate] = []
    @Published var clusters: [BurstCluster] = []
    @Published var filterMode: ScanFilterMode = .all

    @Published var isScanning: Bool = false
    @Published var scanProcessedCount: Int = 0
    @Published var scanTotalCount: Int = 0
    @Published var analyzedCount: Int = 0

    @Published var isExportingClip: Bool = false
    @Published var isPreparingBackup: Bool = false
    @Published var backupProgressText: String = ""
    @Published var exportedBackupFolderURL: URL?

    @Published var showPaywall: Bool = false
    @Published var alertMessage: String?
    @Published var lastFreedToastBytes: Int64?

    private let scanner = PhotoLibraryScanner()
    private let scoringEngine = HighlightScoringEngine()
    private let clusterService = BurstClusterService()
    private let exportService = VideoExportService()
    private let coldBackupExporter = ColdBackupExporter()

    private var featurePrints: [String: VNFeaturePrintObservation] = [:]
    private var analysisTask: Task<Void, Never>?

    // MARK: - 统计与过滤派生属性

    var totalScannedBytes: Int64 {
        candidates.reduce(0) { $0 + $1.allocatedBytes }
    }

    var totalEstimatedReclaimableBytes: Int64 {
        candidates.reduce(0) { acc, item in
            if item.analysisState == .ready {
                return acc + item.estimatedSavedBytes
            }
            // 未完成 AI 分析的长视频按平均 75% 瘦身比预估展示
            return acc + Int64(Double(item.allocatedBytes) * 0.75)
        }
    }

    var hugeCandidatesCount: Int {
        candidates.filter { $0.allocatedBytes >= 200 * 1024 * 1024 && $0.analysisState != .purified }.count
    }

    var reviewQueue: [VideoCandidate] {
        candidates.filter { item in
            guard item.analysisState != .purified && item.analysisState != .skipped else { return false }
            switch filterMode {
            case .all:
                return true
            case .hugeOnly:
                return item.allocatedBytes >= 200 * 1024 * 1024
            case .burstClusters:
                return item.clusterID != nil
            }
        }
    }

    // MARK: - 扫描与渐进式离线 AI 分析

    func requestPermissionAndScan(existingRecords: [CleanupRecord]) async {
        let status = await scanner.requestReadWriteAuthorization()
        authStatus = status
        guard status == .authorized || status == .limited else { return }
        await startLibraryScan(existingRecords: existingRecords)
    }

    func startLibraryScan(existingRecords: [CleanupRecord]) async {
        analysisTask?.cancel()
        isScanning = true
        scanProcessedCount = 0
        scanTotalCount = 0
        analyzedCount = 0
        featurePrints.removeAll()

        // 排除已提纯原片及本 App 刚导出的高光新片，防止重复扫描
        var excluded = Set<String>()
        for rec in existingRecords {
            excluded.insert(rec.originalAssetID)
            for hid in rec.createdHighlightIDs {
                excluded.insert(hid)
            }
        }

        let scanned = await scanner.scanLocalHeavyVideos(excludingIDs: excluded) { [weak self] current, total in
            Task { @MainActor in
                self?.scanProcessedCount = current
                self?.scanTotalCount = total
            }
        }

        candidates = scanned
        clusters = clusterService.clusterCandidates(candidates: &candidates, featurePrints: featurePrints)
        isScanning = false

        startProgressiveAnalysis()
    }

    private func startProgressiveAnalysis() {
        analysisTask?.cancel()
        analysisTask = Task { [weak self] in
            guard let self else { return }
            let ids = self.candidates.map(\.id)

            for id in ids {
                if Task.isCancelled { break }
                await self.analyzeSingleCandidateIfNeeded(id: id)
            }
        }
    }

    func analyzeSingleCandidateIfNeeded(id: String) async {
        guard let idx = candidates.firstIndex(where: { $0.id == id }) else { return }
        guard candidates[idx].analysisState == .pending else { return }

        candidates[idx].analysisState = .analyzing
        let targetAsset = candidates[idx].asset
        let duration = candidates[idx].duration

        guard let urlAsset = await PhotoLibraryScanner.requestLocalURLAsset(for: targetAsset) else {
            if let i = candidates.firstIndex(where: { $0.id == id }) {
                candidates[i].analysisState = .skipped
            }
            return
        }

        let output = await scoringEngine.analyzeVideo(urlAsset: urlAsset, duration: duration)
        guard !Task.isCancelled else { return }

        if let fp = output.sceneFeaturePrint {
            featurePrints[id] = fp
        }

        if let i = candidates.firstIndex(where: { $0.id == id }) {
            candidates[i].timelineScores = output.timelineScores
            candidates[i].segments = output.segments
            candidates[i].analysisState = .ready
            analyzedCount += 1
        }

        // 每完成 4 条特征提取，刷新一次场景指纹连拍聚类与最佳高光标记
        if analyzedCount % 4 == 0 || analyzedCount == candidates.count {
            clusters = clusterService.clusterCandidates(candidates: &candidates, featurePrints: featurePrints)
        }
    }

    // MARK: - 刷片微调与一键无损提纯

    func updateSegmentTrim(candidateID: String, segmentID: UUID, newStart: Double, newEnd: Double) {
        guard let cIdx = candidates.firstIndex(where: { $0.id == candidateID }),
              let sIdx = candidates[cIdx].segments.firstIndex(where: { $0.id == segmentID }) else { return }

        let maxDur = candidates[cIdx].duration
        let clampedStart = max(0.0, min(newStart, maxDur - 1.5))
        let clampedEnd = min(maxDur, max(newEnd, clampedStart + 1.5))

        candidates[cIdx].segments[sIdx].startTime = clampedStart
        candidates[cIdx].segments[sIdx].endTime = clampedEnd
    }

    func toggleSegmentSelected(candidateID: String, segmentID: UUID) {
        guard let cIdx = candidates.firstIndex(where: { $0.id == candidateID }),
              let sIdx = candidates[cIdx].segments.firstIndex(where: { $0.id == segmentID }) else { return }

        let currentlySelected = candidates[cIdx].segments[sIdx].isSelected
        // 至少保留 1 段选中
        if currentlySelected && candidates[cIdx].selectedSegments.count <= 1 {
            return
        }
        candidates[cIdx].segments[sIdx].isSelected.toggle()
    }

    func setMergeSegmentsMode(candidateID: String, merge: Bool) {
        guard let cIdx = candidates.firstIndex(where: { $0.id == candidateID }) else { return }
        candidates[cIdx].mergeSegmentsOnExport = merge
    }

    func skipCandidate(candidateID: String) {
        guard let cIdx = candidates.firstIndex(where: { $0.id == candidateID }) else { return }
        candidates[cIdx].analysisState = .skipped
    }

    func purifyCandidate(candidateID: String, modelContext: ModelContext) async {
        guard let cIdx = candidates.firstIndex(where: { $0.id == candidateID }) else { return }
        let candidate = candidates[cIdx]
        isExportingClip = true
        defer { isExportingClip = false }

        do {
            let newIDs = try await exportService.exportHighlights(for: candidate)
            let record = CleanupRecord(
                originalAssetID: candidate.id,
                createdHighlightIDs: newIDs,
                originalDuration: candidate.duration,
                highlightDuration: candidate.selectedHighlightDuration,
                originalBytes: candidate.allocatedBytes,
                estimatedSavedBytes: candidate.estimatedSavedBytes,
                originalCreationDate: candidate.creationDate
            )
            modelContext.insert(record)
            try? modelContext.save()

            if let updatedIdx = candidates.firstIndex(where: { $0.id == candidateID }) {
                candidates[updatedIdx].analysisState = .purified
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    // MARK: - 清理前 U盘 / 文件冷备份与单次弹窗批量释放

    func exportPendingOriginalsForColdBackup(pendingRecords: [CleanupRecord]) async {
        let ids = pendingRecords.map(\.originalAssetID)
        guard !ids.isEmpty else { return }

        isPreparingBackup = true
        backupProgressText = "正在准备第 1 / \(ids.count) 条原片..."
        defer {
            isPreparingBackup = false
            backupProgressText = ""
        }

        do {
            let folderURL = try await coldBackupExporter.prepareBackupFolder(assetIDs: ids) { [weak self] current, total in
                Task { @MainActor in
                    self?.backupProgressText = "正在打包原片 \(current) / \(total)..."
                }
            }
            exportedBackupFolderURL = folderURL
        } catch {
            alertMessage = error.localizedDescription
        }
    }

    func markPendingRecordsBackedUp(pendingRecords: [CleanupRecord], modelContext: ModelContext) {
        for rec in pendingRecords {
            rec.isBackedUpExternally = true
        }
        try? modelContext.save()
    }

    func performBatchDeleteOriginals(pendingRecords: [CleanupRecord], modelContext: ModelContext) async {
        guard !pendingRecords.isEmpty else { return }
        let totalToFree = pendingRecords.reduce(Int64(0)) { $0 + $1.estimatedSavedBytes }

        // 检查 3GB 免费提纯释放额度
        guard QuotaManager.shared.canCleanWithoutPaywall(additionalBytes: totalToFree) else {
            showPaywall = true
            return
        }

        let ids = pendingRecords.map(\.originalAssetID)
        do {
            try await exportService.batchDeleteOriginals(assetIDs: ids)
            for rec in pendingRecords {
                rec.isOriginalDeleted = true
            }
            try? modelContext.save()

            QuotaManager.shared.recordFreed(bytes: totalToFree)
            lastFreedToastBytes = totalToFree
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        } catch {
            alertMessage = "未完成原片清理（您可能取消了系统确认弹窗）：\(error.localizedDescription)"
        }
    }
}
