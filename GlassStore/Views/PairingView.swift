import SwiftUI
import UniformTypeIdentifiers

struct PairingView: View {
    @Environment(StoreModel.self) private var store

    @State private var text = ""
    @State private var showImporter = false
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                LabeledContent("Status", value: store.pairingSummary ?? "Not imported")
                LabeledContent("Device UDID") {
                    Text(store.deviceUDID ?? "unavailable")
                        .font(.caption2.monospaced())
                        .textSelection(.enabled)
                }
            } header: {
                Text("Pairing")
            } footer: {
                Text("A pairing record is signed with Apple's lockdown keys, so it must be generated once on a computer with jitterbugpair or ilibswift. After that it lives in the Keychain.")
            }

            Section {
                TextEditor(text: $text)
                    .font(.caption.monospaced())
                    .frame(minHeight: 150)
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Paste the XML from your .mobiledevicepairing file")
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
                Button("Import .mobiledevicepairing file") {
                    showImporter = true
                }

                if store.pairingSummary != nil {
                    Button("Forget pairing", role: .destructive) {
                        store.forgetPairing()
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("Pairing")
        .navigationBarTitleDisplayMode(.inline)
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
            "Import failed",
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
