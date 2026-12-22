import SwiftUI
import SwiftData

@main
struct BabyHighlightApp: App {
    @StateObject private var appViewModel = AppViewModel()
    @StateObject private var storeManager = StoreKitManager()

    var body: some Scene {
        WindowGroup {
            RootContentView()
                .environmentObject(appViewModel)
                .environmentObject(storeManager)
        }
        .modelContainer(for: CleanupRecord.self)
    }
}
