import SwiftUI
import UIKit

struct RootView: View {
    @EnvironmentObject private var store: StoreModel
    @EnvironmentObject private var flow: InstallFlow
    @EnvironmentObject private var updates: UpdateChecker
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(GlassSetting.key) private var glassOn = true
    @AppStorage("accentHex") private var accent = ""
    @AppStorage(WelcomeView.doneKey) private var setupDone = false
    @State private var keyboardShown = false
    @State private var linkedSource: URL?

    var body: some View {
        bars
            .tint(Color(hex: accent) ?? .accentColor)
            .modifier(InstallFlowSheets())
            .task {
                await store.start()
                // Whoever set GlassStore up before this screen existed is done.
                if store.onDeviceSetupComplete { setupDone = true }
                if !setupDone { flow.showSetup = true }
                await store.reloadSources()
            }
            .task(id: scenePhase) { if scenePhase == .active { await updates.run() } }
            .onOpenURL { linkedSource = SourceLoader.linkedSource($0) }
            .background {
                Color.clear
                    .alert("Add this source?", isPresented: Binding(get: { linkedSource != nil }, set: { if !$0 { linkedSource = nil } }),
                           presenting: linkedSource) { url in
                        Button("Add") { flow.tab = .sources; flow.run { try await store.addSource(url.absoluteString) } }
                        Button("Cancel", role: .cancel) {}
                    } message: { Text("\($0.absoluteString)\n\nOnly add sources you trust.") }
            }
            .background {
                Color.clear.alert("Something went wrong", isPresented: Binding(
                    get: { store.lastError != nil }, set: { if !$0 { store.lastError = nil } }
                )) { Button("OK", role: .cancel) {} } message: { Text(store.lastError ?? "") }
            }
    }

    @ViewBuilder
    private var bars: some View {
        if #available(iOS 26.0, *), glassOn {
            tabs(hidingBar: false)
                .tabBarMinimizeBehavior(.onScrollDown)
                .tabViewBottomAccessory { MiniBar() }
        } else {
            VStack(spacing: 0) {
                tabs(hidingBar: true)
                if !keyboardShown { ClassicBar(tab: $flow.tab) }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboardShown = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboardShown = false }
        }
    }

    private func tabs(hidingBar: Bool) -> some View {
        TabView(selection: $flow.tab) {
            tab(.home, hidingBar) { HomeView() }
            tab(.sources, hidingBar) { SourcesView() }
            tab(.settings, hidingBar) { SettingsView() }
        }
    }

    private func tab<Content: View>(_ tab: AppTab, _ hidingBar: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .toolbar(hidingBar ? .hidden : .automatic, for: .tabBar)
            .tabItem { Label(tab.title, systemImage: tab.symbol) }
            .tag(tab)
    }
}
