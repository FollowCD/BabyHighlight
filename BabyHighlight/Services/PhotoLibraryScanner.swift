import Foundation
import Photos
import AVFoundation
import UIKit

final class PhotoLibraryScanner {
    /// 最小扫描时长（秒）与最小本地占盘体积（字节，默认 40 MB）
    private let minDuration: TimeInterval
    private let minAllocatedBytes: Int64

    init(minDuration: TimeInterval = 25.0, minAllocatedBytes: Int64 = 40 * 1024 * 1024) {
        self.minDuration = minDuration
        self.minAllocatedBytes = minAllocatedBytes
    }

    func requestReadWriteAuthorization() async -> PHAuthorizationStatus {
        let current = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if current == .authorized || current == .limited {
            return current
        }
        return await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// 扫描真正在占用本机闪存的大视频（100% 公开 API，自动跳过仅存于 iCloud 的卸载视频）
    func scanLocalHeavyVideos(
        excludingIDs: Set<String>,
        onProgress: @escaping @Sendable (Int, Int) -> Void
    ) async -> [VideoCandidate] {
        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "duration >= %f", minDuration)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]

        let assetsResult = PHAsset.fetchAssets(with: .video, options: fetchOptions)
        let totalCount = assetsResult.count
        guard totalCount > 0 else { return [] }

        var rawAssets: [PHAsset] = []
        rawAssets.reserveCapacity(totalCount)
        assetsResult.enumerateObjects { asset, _, _ in
            if !excludingIDs.contains(asset.localIdentifier) {
                rawAssets.append(asset)
            }
        }

        var candidates: [VideoCandidate] = []
        for (index, asset) in rawAssets.enumerated() {
            if let inspected = await inspectLocalAsset(asset) {
                candidates.append(inspected)
            }
            if index % 5 == 0 || index == rawAssets.count - 1 {
                onProgress(index + 1, rawAssets.count)
            }
        }
        return candidates
    }

    /// 校验视频是否在本地闪存（不触发 iCloud 网络下载）并读取真实磁盘占用字节
    func inspectLocalAsset(_ asset: PHAsset) async -> VideoCandidate? {
        guard asset.mediaType == .video, asset.duration >= minDuration else { return nil }
        guard let urlAsset = await Self.requestLocalURLAsset(for: asset) else { return nil }

        let resourceValues = try? urlAsset.url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
        let bytes = Int64(resourceValues?.totalFileAllocatedSize ?? resourceValues?.fileSize ?? 0)
        guard bytes >= minAllocatedBytes else { return nil }

        return VideoCandidate(
            id: asset.localIdentifier,
            asset: asset,
            creationDate: asset.creationDate,
            duration: asset.duration,
            allocatedBytes: bytes
        )
    }

    static func requestLocalURLAsset(for asset: PHAsset) async -> AVURLAsset? {
        let options = PHVideoRequestOptions()
        options.isNetworkAccessAllowed = false // 严禁偷偷下载 iCloud 视频占满用户空间
        options.deliveryMode = .highQualityFormat

        return await withCheckedContinuation { continuation in
            var didResume = false
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, info in
                guard !didResume else { return }
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if isDegraded { return }
                didResume = true

                let isInCloud = (info?[PHImageResultIsInCloudKey] as? Bool) ?? false
                let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
                guard !isInCloud, !isCancelled, let urlAsset = avAsset as? AVURLAsset else {
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: urlAsset)
            }
        }
    }

    static func requestThumbnail(for asset: PHAsset, targetSize: CGSize = CGSize(width: 360, height: 360)) async -> UIImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = false
        options.isSynchronous = false

        return await withCheckedContinuation { continuation in
            var didResume = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .aspectFill,
                options: options
            ) { image, info in
                guard !didResume else { return }
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if isDegraded { return }
                didResume = true
                continuation.resume(returning: image)
            }
        }
    }
}
