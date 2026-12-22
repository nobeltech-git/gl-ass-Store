import SwiftUI

@main
struct GlassStoreApp: App {
    @StateObject private var store = StoreModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(nil)
                .onChange(of: scenePhase) { phase in
                    if phase == .background { RefreshScheduler.schedule() }
                }
        }
        .backgroundTask(.appRefresh(RefreshScheduler.identifier)) {
            await store.refreshInBackground()
            RefreshScheduler.schedule()
        }
    }
}
