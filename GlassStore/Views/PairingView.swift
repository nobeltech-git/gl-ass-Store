import SwiftUI
import UniformTypeIdentifiers

struct PairingView: View {
    @EnvironmentObject private var store: StoreModel

    @State private var text = ""
    @State private var showImporter = false
    @State private var errorText: String?
    @State private var exportDocument: ExportDocument?
    @State private var showExporter = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: store.pairingSummary ?? "Not imported")
                LabeledContent("Device UDID") {
                    Text(store.pairedUDID ?? "not in pairing file")
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            } header: {
                Text("Pairing")
            } footer: {
                Text("For on-device installs, create a remote pairing file once with GlassStore Pairing Helper on your Mac, then import it here. It stays in the Keychain. Legacy lockdown files can still be imported for export and compatibility.")
            }

            Section {
                TextEditor(text: $text)
                    .font(.caption.monospaced())
                    .frame(minHeight: 150)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Paste the XML from your pairing file")
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 5)
                                .allowsHitTesting(false)
                        }
                    }

                Button("Save pasted record") {
                    store.importPairing(text: text)
                    if store.lastError == nil { text = "" }
                }
                .disabled(text.isEmpty)
            } header: {
                Text("Paste record")
            }

            Section {
                Button("Import pairing file") {
                    showImporter = true
                }

                if store.pairingSummary != nil {
                    Button {
                        do {
                            exportDocument = ExportDocument(data: try PairingStore.exportData())
                            showExporter = true
                        } catch {
                            errorText = error.localizedDescription
                        }
                    } label: {
                        Label("Export pairing file", systemImage: "square.and.arrow.up")
                    }

                    Button("Forget pairing", role: .destructive) {
                        store.forgetPairing()
                    }
                }
            } footer: {
                Text("An exported record contains private keys and can allow access to your device. Save it somewhere private.")
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("Pairing")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $showExporter,
            document: exportDocument,
            contentType: .data,
            defaultFilename: PairingStore.load()?.format == .remote ? "GlassStore-remote-pairing.plist" : "GlassStore.mobiledevicepairing"
        ) { result in
            exportDocument = nil
            if case .failure(let error) = result { errorText = error.localizedDescription }
        }
        .fileImporter(
            isPresented: $showImporter,
            allowedContentTypes: [.data, .xml, .propertyList]
        ) { result in
            switch result {
            case .success(let url):
                store.importPairing(fileURL: url)
            case .failure(let error):
                errorText = error.localizedDescription
            }
        }
        .alert(
            "Pairing file error",
            isPresented: Binding(
                get: { errorText != nil },
                set: { if !$0 { errorText = nil } }
            ),
            actions: {
                Button("OK", role: .cancel) { errorText = nil }
            },
            message: {
                Text(errorText ?? "")
            }
        )
    }
}
