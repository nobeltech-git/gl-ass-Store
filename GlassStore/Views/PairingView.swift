import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PairingView: View {
    @EnvironmentObject private var store: StoreModel
    @StateObject private var pairing = LocalPairing()
    @State private var text = ""
    @State private var showImporter = false
    @State private var exportDocument: ExportDocument?
    @State private var showExporter = false
    @State private var checking = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Pairing", value: store.isPaired ? "Done" : "Not paired")
                if store.isPaired {
                    LabeledContent("Connection", value: store.deviceConnectionStatus)
                    Button(checking ? "Checking…" : "Check connection") { check() }.disabled(checking || store.installInProgress)
                }
            } footer: { Text("Pairing lets GlassStore install apps on this iPhone. You do it once. The VPN has to be on to check the connection.") }

            if LocalPairing.isSupported { onThisPhone }
            file
        }
        .glassStoreBackground()
        .navigationTitle("Pairing")
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { pairing.stop() }
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .data,
            defaultFilename: PairingStore.load()?.format == .remote ? "GlassStore-remote-pairing.plist" : "GlassStore.mobiledevicepairing"
        ) { result in
            exportDocument = nil
            if case .failure(let error) = result { errorText = error.localizedDescription }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .xml, .propertyList]) { result in
            attempt { try store.importPairing(fileURL: result.get()) }
        }
        .alert("Pairing", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    // MARK: - Without a file

    private var onThisPhone: some View {
        Section {
            switch pairing.phase {
            case .idle:
                start("Start pairing")
            case .waiting:
                guide
            case .wrongCode:
                Label("That code did not match. Tap “Pair with GlassStore” again.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                guide
            case .code(let code):
                VStack(spacing: 6) {
                    Text("Type this code in Settings").font(.subheadline).foregroundStyle(.secondary)
                    Text(code).font(.system(size: 44, weight: .bold, design: .monospaced)).textSelection(.enabled)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                cancel
            case .paired:
                Label("Paired with this iPhone", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .failed(let reason):
                Text(reason).foregroundStyle(.red)
                start("Try again")
            }
        } header: { Text("Pair on this iPhone") } footer: {
            Text("No computer and no pairing file needed. Join Wi-Fi, and allow notifications and local network access when iOS asks: the code appears in a notification.")
        }
    }

    private func start(_ title: String) -> some View {
        Button { Task { await pairing.start { try store.importPairing($0); check() } } } label: {
            Label(title, systemImage: "link").font(.headline)
        }
    }

    @ViewBuilder
    private var guide: some View {
        Label("1 · Open Settings → Privacy & Security → Developer Mode", systemImage: "gearshape.fill")
        Label("2 · Turn Developer Mode on if it is off, then start again here", systemImage: "hammer.fill")
        Label("3 · Tap “Pair with GlassStore”", systemImage: "hand.tap.fill")
        Label("4 · Type the code from the notification", systemImage: "number")
        Button("Open Settings") { openSettings() }
        cancel
    }

    private var cancel: some View { Button("Cancel", role: .destructive) { pairing.stop() } }

    private func openSettings() {
        // Goes straight to the page where iOS still allows it.
        guard let page = URL(string: "App-prefs:root=Privacy&path=DEVELOPER_MODE"), let own = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(page) { if !$0 { UIApplication.shared.open(own) } }
    }

    // MARK: - With a file

    private var file: some View {
        Section {
            Button("Import pairing file") { showImporter = true }
            DisclosureGroup("Paste it as text") {
                TextEditor(text: $text).font(.caption.monospaced()).frame(minHeight: 120)
                Button("Save pasted file") { attempt { try store.importPairing(text: text); text = "" } }.disabled(text.isEmpty)
            }
            if store.pairingSummary != nil {
                Button("Export pairing file") {
                    attempt {
                        exportDocument = ExportDocument(data: try PairingStore.exportData())
                        showExporter = true
                    }
                }
                Button("Forget pairing", role: .destructive) { store.forgetPairing() }
            }
        } header: { Text("Pairing file") } footer: { Text(fileNote) }
    }

    private var fileNote: String {
        let secret = " It holds private keys, so do not share it."
        if StoreModel.usesLockdownPairing {
            return "This iPhone needs a .mobiledevicepairing file, made on a computer with idevice_pair or iloader." + secret
        }
        return (LocalPairing.isSupported ? "Only needed if pairing on this iPhone does not work."
            : "Pairing without a file needs iOS 27. On this iPhone, make a remote pairing file on a computer with GlassStore Pairing Helper, idevice_pair or iloader, and import it here.") + secret
    }

    private func check() {
        checking = true
        Task {
            defer { checking = false }
            do { try await store.checkDeviceConnection() } catch { errorText = error.localizedDescription }
        }
    }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { errorText = error.localizedDescription }
    }
}
