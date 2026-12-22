import Foundation
import StoreKit

@MainActor
final class StoreKitManager: ObservableObject {
    static let monthlyID = "com.babyhighlight.pro.monthly"
    static let yearlyID = "com.babyhighlight.pro.yearly"
    static let lifetimeID = "com.babyhighlight.pro.lifetime"

    static let allProductIDs: [String] = [lifetimeID, yearlyID, monthlyID]

    @Published private(set) var products: [Product] = []
    @Published private(set) var isProUnlocked: Bool = QuotaManager.shared.isProUnlocked
    @Published var isLoading: Bool = false
    @Published var errorMessage: String?

    private var updatesTask: Task<Void, Never>?

    init() {
        updatesTask = listenForTransactions()
        Task {
            await loadProducts()
            await refreshPurchasedStatus()
        }
    }

    deinit {
        updatesTask?.cancel()
    }

    func loadProducts() async {
        do {
            let fetched = try await Product.products(for: Self.allProductIDs)
            // 按终身买断 -> 年卡 -> 月卡顺序排列
            products = fetched.sorted { lhs, rhs in
                let lOrder = Self.allProductIDs.firstIndex(of: lhs.id) ?? 99
                let rOrder = Self.allProductIDs.firstIndex(of: rhs.id) ?? 99
                return lOrder < rOrder
            }
        } catch {
            errorMessage = "无法加载商店价格：\(error.localizedDescription)"
        }
    }

    func purchase(_ product: Product) async -> Bool {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                await transaction.finish()
                await refreshPurchasedStatus()
                return true
            case .userCancelled, .pending:
                return false
            @unknown default:
                return false
            }
        } catch {
            errorMessage = "支付未完成：\(error.localizedDescription)"
            return false
        }
    }

    func restorePurchases() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            try await AppStore.sync()
            await refreshPurchasedStatus()
        } catch {
            errorMessage = "恢复购买失败：\(error.localizedDescription)"
        }
    }

    func refreshPurchasedStatus() async {
        var unlocked = false
        for await result in Transaction.currentEntitlements {
            if let transaction = try? checkVerified(result),
               Self.allProductIDs.contains(transaction.productID),
               transaction.revocationDate == nil {
                unlocked = true
                break
            }
        }
        isProUnlocked = unlocked
        QuotaManager.shared.isProUnlocked = unlocked
    }

    private func listenForTransactions() -> Task<Void, Never> {
        Task.detached { [weak self] in
            for await result in Transaction.updates {
                if case .verified(let transaction) = result {
                    await transaction.finish()
                    await self?.refreshPurchasedStatus()
                }
            }
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .unverified(_, let error):
            throw error
        case .verified(let safe):
            return safe
        }
    }
}
