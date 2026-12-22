import SwiftUI

@main
struct GlassStoreApp: App {
    @State private var store = StoreModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .preferredColorScheme(nil)
        }
    }
}
