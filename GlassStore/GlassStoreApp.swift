import SwiftUI

@main
struct GlassStoreApp: App {
    @State private var store = StoreModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(nil)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .background { RefreshScheduler.schedule() }
                }
        }
        .backgroundTask(.appRefresh(RefreshScheduler.identifier)) {
            await store.refreshInBackground()
            RefreshScheduler.schedule()
        }
    }
}
