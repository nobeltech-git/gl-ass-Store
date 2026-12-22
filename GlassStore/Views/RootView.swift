import SwiftUI

struct RootView: View {
    @Environment(StoreModel.self) private var store
    @State private var selection: RootTab = .home

    enum RootTab: Hashable {
        case home
        case settings
    }

    var body: some View {
        ZStack {
            GlassBackdrop()

            TabView(selection: $selection) {
                Tab("Home", systemImage: "house.fill", value: RootTab.home) {
                    HomeView()
                }
                Tab("Settings", systemImage: "gearshape.fill", value: RootTab.settings) {
                    SettingsView()
                }
            }
            .collapsibleTabBar()
            .tint(.accentColor)
        }
        .task {
            await store.start()
        }
        .alert(
            "Something went wrong",
            isPresented: Binding(
                get: { store.lastError != nil },
                set: { if !$0 { store.lastError = nil } }
            ),
            actions: {
                Button("OK", role: .cancel) { store.lastError = nil }
            },
            message: {
                Text(store.lastError ?? "")
            }
        )
    }
}
