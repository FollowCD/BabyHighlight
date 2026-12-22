import Foundation
import Photos

enum ColdBackupError: LocalizedError {
    case noPendingAssets
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .noPendingAssets:
            return "当前没有可导出的待清理原视频。"
        case .exportFailed(let reason):
            return "导出原视频至外部存储准备失败：\(reason)"
        }
    }
}

/// 清理前冷备份服务：将待删原片无损打包为标准文件夹，供用户直插 Type-C U 盘、写入「文件」App 或 AirDrop 至电脑
final class ColdBackupExporter {
    func prepareBackupFolder(assetIDs: [String], onProgress: @escaping @Sendable (Int, Int) -> Void) async throws -> URL {
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
        guard fetchResult.count > 0 else {
            throw ColdBackupError.noPendingAssets
        }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd_HHmmss"
        let folderStamp = dateFormatter.string(from: .now)

        let backupDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("宝宝原片备份_\(folderStamp)", isDirectory: true)
        try? FileManager.default.removeItem(at: backupDir)
        try FileManager.default.createDirectory(at: backupDir, withIntermediateDirectories: true)

        var assets: [PHAsset] = []
        fetchResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }

        for (idx, asset) in assets.enumerated() {
            try await writeOriginalVideoResource(asset: asset, index: idx + 1, into: backupDir, formatter: dateFormatter)
            onProgress(idx + 1, assets.count)
        }

        return backupDir
    }

    private func writeOriginalVideoResource(
        asset: PHAsset,
        index: Int,
        into directory: URL,
        formatter: DateFormatter
    ) async throws {
        let resources = PHAssetResource.assetResources(for: asset)
        guard let videoRes = resources.first(where: { $0.type == .fullSizeVideo })
                ?? resources.first(where: { $0.type == .video }) else {
            return
        }

        let shotTime = asset.creationDate.map { formatter.string(from: $0) } ?? "UnknownDate"
        let ext = (videoRes.originalFilename as NSString).pathExtension
        let safeExt = ext.isEmpty ? "mov" : ext
        let fileName = String(format: "BabyRaw_%@_%03d.%@", shotTime, index, safeExt)
        let targetURL = directory.appendingPathComponent(fileName)

        let reqOptions = PHAssetResourceRequestOptions()
        reqOptions.isNetworkAccessAllowed = false

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            PHAssetResourceManager.default().writeData(
                for: videoRes,
                toFile: targetURL,
                options: reqOptions
            ) { error in
                if let error {
                    continuation.resume(throwing: ColdBackupError.exportFailed(error.localizedDescription))
                } else {
                    continuation.resume(returning: ())
                }
            }
        }
    }
}
