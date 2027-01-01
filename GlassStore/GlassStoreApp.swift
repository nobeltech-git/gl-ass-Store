import SwiftUI

@main
struct GlassStoreApp: App {
    @StateObject private var store: StoreModel
    @StateObject private var flow: InstallFlow
    @StateObject private var updates = UpdateChecker()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Icons and screenshots of the sources stay, so lists do not load them again.
        URLCache.shared = URLCache(memoryCapacity: 64 << 20, diskCapacity: 256 << 20)
        let store = StoreModel()
        _store = StateObject(wrappedValue: store)
        _flow = StateObject(wrappedValue: InstallFlow(store: store))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environmentObject(flow)
                .environmentObject(updates)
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
