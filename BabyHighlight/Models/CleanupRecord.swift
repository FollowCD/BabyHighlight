import Foundation
import SwiftData

@Model
final class CleanupRecord {
    @Attribute(.unique) var originalAssetID: String
    var createdHighlightIDs: [String]
    var originalDuration: Double
    var highlightDuration: Double
    var originalBytes: Int64
    var estimatedSavedBytes: Int64
    var originalCreationDate: Date?
    var createdAt: Date
    var isOriginalDeleted: Bool
    var isBackedUpExternally: Bool

    init(
        originalAssetID: String,
        createdHighlightIDs: [String],
        originalDuration: Double,
        highlightDuration: Double,
        originalBytes: Int64,
        estimatedSavedBytes: Int64,
        originalCreationDate: Date?,
        createdAt: Date = .now,
        isOriginalDeleted: Bool = false,
        isBackedUpExternally: Bool = false
    ) {
        self.originalAssetID = originalAssetID
        self.createdHighlightIDs = createdHighlightIDs
        self.originalDuration = originalDuration
        self.highlightDuration = highlightDuration
        self.originalBytes = originalBytes
        self.estimatedSavedBytes = estimatedSavedBytes
        self.originalCreationDate = originalCreationDate
        self.createdAt = createdAt
        self.isOriginalDeleted = isOriginalDeleted
        self.isBackedUpExternally = isBackedUpExternally
    }
}

/// 本地免费额度与终身会员持久化记录（免费提纯释放前 3 GB）
final class QuotaManager {
    static let shared = QuotaManager()

    /// 免费额度：3 GB
    static let freeQuotaBytes: Int64 = 3 * 1024 * 1024 * 1024

    private let freedBytesKey = "com.babyhighlight.quota.freedBytes"
    private let proUnlockedKey = "com.babyhighlight.quota.isProUnlocked"

    var totalFreedBytes: Int64 {
        get { Int64(UserDefaults.standard.integer(forKey: freedBytesKey)) }
        set { UserDefaults.standard.set(Int(newValue), forKey: freedBytesKey) }
    }

    var isProUnlocked: Bool {
        get { UserDefaults.standard.bool(forKey: proUnlockedKey) }
        set { UserDefaults.standard.set(newValue, forKey: proUnlockedKey) }
    }

    var remainingFreeBytes: Int64 {
        if isProUnlocked { return Int64.max }
        return max(0, Self.freeQuotaBytes - totalFreedBytes)
    }

    func canCleanWithoutPaywall(additionalBytes: Int64) -> Bool {
        if isProUnlocked { return true }
        return (totalFreedBytes + additionalBytes) <= Self.freeQuotaBytes
    }

    func recordFreed(bytes: Int64) {
        guard bytes > 0 else { return }
        totalFreedBytes += bytes
    }
}
