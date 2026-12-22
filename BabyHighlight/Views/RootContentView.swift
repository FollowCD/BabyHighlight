import SwiftUI
import SwiftData

enum AppTab: Hashable {
    case scan
    case review
    case vault
}

struct RootContentView: View {
    @EnvironmentObject private var viewModel: AppViewModel
    @EnvironmentObject private var storeManager: StoreKitManager
    @Query(
        filter: #Predicate<CleanupRecord> { $0.isOriginalDeleted == false },
        sort: \CleanupRecord.createdAt,
        order: .reverse
    ) private var pendingRecords: [CleanupRecord]

    @State private var selectedTab: AppTab = .scan

    var body: some View {
        TabView(selection: $selectedTab) {
            HomeScanView(selectedTab: $selectedTab)
                .tabItem {
                    Label("空间体检", systemImage: "gauge.with.dots.needle.67percent")
                }
                .tag(AppTab.scan)

            HighlightReviewView(selectedTab: $selectedTab, pendingCount: pendingRecords.count)
                .tabItem {
                    Label("刷片提纯", systemImage: "sparkles.tv")
                }
                .tag(AppTab.review)

            CleanupVaultView()
                .tabItem {
                    Label("待清理池", systemImage: "externaldrive.badge.checkmark")
                }
                .badge(pendingRecords.count)
                .tag(AppTab.vault)
        }
        .tint(Color(red: 1.0, green: 0.42, blue: 0.29))
        .sheet(isPresented: $viewModel.showPaywall) {
            PaywallView()
                .environmentObject(storeManager)
        }
        .alert(
            "提示",
            isPresented: Binding(
                get: { viewModel.alertMessage != nil },
                set: { if !$0 { viewModel.alertMessage = nil } }
            )
        ) {
            Button("我知道了", role: .cancel) {
                viewModel.alertMessage = nil
            }
        } message: {
            Text(viewModel.alertMessage ?? "")
        }
    }
}
