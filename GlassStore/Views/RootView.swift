import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: StoreModel
    @State private var selection: RootTab = .home

    enum RootTab: Hashable {
        case home
        case settings
    }

    var body: some View {
        ZStack {
            GlassBackdrop()

            TabView(selection: $selection) {
                HomeView()
                    .tabItem { Label("Home", systemImage: "house.fill") }
                    .tag(RootTab.home)
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape.fill") }
                    .tag(RootTab.settings)
            }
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
