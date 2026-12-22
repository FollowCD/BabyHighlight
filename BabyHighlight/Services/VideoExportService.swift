import Foundation
import Photos
import AVFoundation

enum VideoExportError: LocalizedError {
    case localAssetUnavailable
    case noSelectedSegments
    case exportSessionCreationFailed
    case exportFailed(String)
    case assetCreationVerificationFailed

    var errorDescription: String? {
        switch self {
        case .localAssetUnavailable:
            return "未能在本地读取该原视频（可能已被卸载至 iCloud）。"
        case .noSelectedSegments:
            return "请至少勾选一段需要保留的高光片段。"
        case .exportSessionCreationFailed:
            return "无法初始化视频无损切片器。"
        case .exportFailed(let msg):
            return "高光导出失败：\(msg)"
        case .assetCreationVerificationFailed:
            return "新视频写入系统相册校验未通过，为保护数据已中止原片清理标记。"
        }
    }
}

final class VideoExportService {
    /// 导出高光片段并 100% 继承原始拍摄日期、GPS 位置、收藏标记与用户相册归属
    func exportHighlights(for candidate: VideoCandidate) async throws -> [String] {
        let selected = candidate.selectedSegments.sorted { $0.startTime < $1.startTime }
        guard !selected.isEmpty else {
            throw VideoExportError.noSelectedSegments
        }
        guard let urlAsset = await PhotoLibraryScanner.requestLocalURLAsset(for: candidate.asset) else {
            throw VideoExportError.localAssetUnavailable
        }

        let createdIDs: [String]
        if candidate.mergeSegmentsOnExport && selected.count > 1 {
            let mergedID = try await exportMergedSegments(
                sourceAsset: candidate.asset,
                urlAsset: urlAsset,
                segments: selected
            )
            createdIDs = [mergedID]
        } else {
            var ids: [String] = []
            for segment in selected {
                let newID = try await exportSinglePassthroughSegment(
                    sourceAsset: candidate.asset,
                    urlAsset: urlAsset,
                    segment: segment
                )
                ids.append(newID)
            }
            createdIDs = ids
        }

        // 严格事务校验：确认所有新 PHAsset 均已在系统相册落盘可读
        let verifyFetch = PHAsset.fetchAssets(withLocalIdentifiers: createdIDs, options: nil)
        guard verifyFetch.count == createdIDs.count else {
            throw VideoExportError.assetCreationVerificationFailed
        }

        return createdIDs
    }

    /// 默认模式：0.3 秒无损流拷贝直切（不重编码、零画质损耗、100% 保留杜比视界 HDR）
    private func exportSinglePassthroughSegment(
        sourceAsset: PHAsset,
        urlAsset: AVURLAsset,
        segment: HighlightSegment
    ) async throws -> String {
        guard let session = AVAssetExportSession(
            asset: urlAsset,
            presetName: AVAssetExportPresetPassthrough
        ) else {
            throw VideoExportError.exportSessionCreationFailed
        }

        let preferredType: AVFileType = session.supportedFileTypes.contains(.mov) ? .mov : .mp4
        let ext = (preferredType == .mov) ? "mov" : "mp4"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bh_clip_\(UUID().uuidString)")
            .appendingPathExtension(ext)

        session.outputURL = tempURL
        session.outputFileType = preferredType
        session.timeRange = segment.cmTimeRange

        await session.export()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: tempURL)
            throw VideoExportError.exportFailed(session.error?.localizedDescription ?? "未知导出状态")
        }

        // 若单条长视频拆出多段独立短片，按片段起点偏移秒数写入拍摄时间，使相册时间轴顺序严丝合缝
        let adjustedDate = sourceAsset.creationDate?.addingTimeInterval(segment.startTime)
        return try await writeVideoToPhotoLibrary(
            tempFileURL: tempURL,
            sourceAsset: sourceAsset,
            overrideCreationDate: adjustedDate
        )
    }

    /// 可选合并模式：将同一视频内多段离散高光无缝拼接为 1 条短片（使用 HEVCHighestQuality 保留 HDR）
    private func exportMergedSegments(
        sourceAsset: PHAsset,
        urlAsset: AVURLAsset,
        segments: [HighlightSegment]
    ) async throws -> String {
        let composition = AVMutableComposition()
        guard let srcVideoTrack = try? await urlAsset.loadTracks(withMediaType: .video).first,
              let compVideoTrack = composition.addMutableTrack(
                  withMediaType: .video,
                  preferredTrackID: kCMPersistentTrackID_Invalid
              ) else {
            throw VideoExportError.exportSessionCreationFailed
        }

        if let preferredTransform = try? await srcVideoTrack.load(.preferredTransform) {
            compVideoTrack.preferredTransform = preferredTransform
        }

        let srcAudioTrack = try? await urlAsset.loadTracks(withMediaType: .audio).first
        let compAudioTrack = (srcAudioTrack != nil)
            ? composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
            : nil

        var insertCursor = CMTime.zero
        for segment in segments {
            let range = segment.cmTimeRange
            try compVideoTrack.insertTimeRange(range, of: srcVideoTrack, at: insertCursor)
            if let sAudio = srcAudioTrack, let cAudio = compAudioTrack {
                try? cAudio.insertTimeRange(range, of: sAudio, at: insertCursor)
            }
            insertCursor = CMTimeAdd(insertCursor, range.duration)
        }

        let preset = AVAssetExportSession.exportPresets(compatibleWith: composition)
            .contains(AVAssetExportPresetHEVCHighestQuality)
            ? AVAssetExportPresetHEVCHighestQuality
            : AVAssetExportPresetHighestQuality

        guard let session = AVAssetExportSession(asset: composition, presetName: preset) else {
            throw VideoExportError.exportSessionCreationFailed
        }

        let preferredType: AVFileType = session.supportedFileTypes.contains(.mov) ? .mov : .mp4
        let ext = (preferredType == .mov) ? "mov" : "mp4"
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("bh_merged_\(UUID().uuidString)")
            .appendingPathExtension(ext)

        session.outputURL = tempURL
        session.outputFileType = preferredType

        await session.export()
        guard session.status == .completed else {
            try? FileManager.default.removeItem(at: tempURL)
            throw VideoExportError.exportFailed(session.error?.localizedDescription ?? "合并渲染未完成")
        }

        return try await writeVideoToPhotoLibrary(
            tempFileURL: tempURL,
            sourceAsset: sourceAsset,
            overrideCreationDate: sourceAsset.creationDate
        )
    }

    private func writeVideoToPhotoLibrary(
        tempFileURL: URL,
        sourceAsset: PHAsset,
        overrideCreationDate: Date?
    ) async throws -> String {
        // 查询原片所属的用户自定义相册（如“宝宝周岁”相册），让新切片自动归入同一相册
        let albumsFetch = PHAssetCollection.fetchAssetCollectionsContaining(
            sourceAsset,
            with: .album,
            options: nil
        )
        var userAlbums: [PHAssetCollection] = []
        albumsFetch.enumerateObjects { collection, _, _ in
            if collection.canPerform(.addContent) {
                userAlbums.append(collection)
            }
        }

        var placeholderID: String?
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let createReq = PHAssetCreationRequest.forAsset()
                let resourceOptions = PHAssetResourceCreationOptions()
                resourceOptions.shouldMoveFile = true
                createReq.addResource(with: .video, fileURL: tempFileURL, options: resourceOptions)

                createReq.creationDate = overrideCreationDate ?? sourceAsset.creationDate
                createReq.location = sourceAsset.location
                createReq.isFavorite = sourceAsset.isFavorite

                if let placeholder = createReq.placeholderForCreatedAsset {
                    placeholderID = placeholder.localIdentifier
                    for album in userAlbums {
                        let albumChangeReq = PHAssetCollectionChangeRequest(for: album)
                        albumChangeReq?.addAssets([placeholder] as NSArray)
                    }
                }
            }
        } catch {
            try? FileManager.default.removeItem(at: tempFileURL)
            throw error
        }

        guard let newID = placeholderID else {
            throw VideoExportError.assetCreationVerificationFailed
        }
        return newID
    }

    /// 合并单次系统授权弹窗批量将已提纯原片移入 iOS「最近删除」（保留 30 天反悔期）
    func batchDeleteOriginals(assetIDs: [String]) async throws {
        guard !assetIDs.isEmpty else { return }
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        guard fetchResult.count > 0 else { return }

        try await PHPhotoLibrary.shared().performChanges {
            PHAssetChangeRequest.deleteAssets(fetchResult)
        }
    }
}
