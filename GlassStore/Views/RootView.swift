import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: StoreModel
    @AppStorage("glassOn") private var glassOn = true
    @AppStorage("accentHex") private var accent = ""

    var body: some View {
        TabView {
            HomeView().tabItem { Label("Home", systemImage: "house.fill") }
            CustomizeView().tabItem { Label("Customize", systemImage: "paintpalette.fill") }
            SettingsView().tabItem { Label("Settings", systemImage: "gearshape.fill") }
        }
        .id(glassOn)
        .tint(Color(hex: accent) ?? .accentColor)
        .task { await store.start() }
        .alert("Something went wrong", isPresented: Binding(
            get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } }
        )) { Button("OK", role: .cancel) {} } message: { Text(store.lastError ?? "") }
    }
}
