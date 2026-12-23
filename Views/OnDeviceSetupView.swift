import SwiftUI
import UIKit

struct OnDeviceSetupView: View {
    @EnvironmentObject private var store: StoreModel
    @Environment(\.dismiss) private var dismiss
    @State private var checking = false
    @State private var errorText: String?
    @State private var host = "10.7.0.1"
    @State private var port = "49152"
    var onReady: (() -> Void)?

    private var pairingDone: Bool { PairingStore.load()?.format == .remote }

    var body: some View {
        Form {
            Section {
                Image("Logo").resizable().scaledToFit().frame(height: 120).frame(maxWidth: .infinity)
            }

            Section {
                Button("Open LocalDevVPN") {
                    guard let url = URL(string: "localdevvpn://enable") else { return }
                    UIApplication.shared.open(url) { opened in
                        if !opened { errorText = "LocalDevVPN is not installed on this iPhone." }
                    }
                }
                Button(checking ? "Checking…" : "Check connection") {
                    checking = true
                    Task {
                        defer { checking = false }
                        do { try await store.checkDeviceConnection() }
                        catch { errorText = error.localizedDescription }
                    }
                }
                .disabled(checking || store.installInProgress)
                LabeledContent("Connection", value: store.deviceConnectionStatus)
            } header: {
                Text("Step 1 · Turn on the VPN")
            } footer: {
                Text("Turn on LocalDevVPN and keep it on. Turn on Developer Mode in Settings → Privacy & Security → Developer Mode.")
            }

            Section {
                NavigationLink {
                    PairingView()
                } label: {
                    Label(pairingDone ? "Pairing file imported" : "Import pairing file",
                          systemImage: pairingDone ? "checkmark.circle.fill" : "doc.badge.plus")
                }
            } header: {
                Text("Step 2 · Pairing file")
            } footer: {
                Text("Choose the remote pairing file made by GlassStore Pairing Helper. A file from another tool is not enough.")
            }

            Section {
                NavigationLink {
                    AppleSigningView()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Apple ID & team")
                        Text("Sign in, then pick your team")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Step 3 · Sign in")
            }

            if let onReady {
                Section {
                    Button("Continue to install") { dismiss(); onReady() }
                        .disabled(!store.onDeviceSetupComplete)
                }
            }

            Section {
                DisclosureGroup("Advanced connection") {
                    TextField("VPN IPv4 address", text: $host)
                        .keyboardType(.decimalPad)
                        .textInputAutocapitalization(.never)
                    TextField("Port", text: $port).keyboardType(.numberPad)
                    Button("Save connection") {
                        do {
                            guard let value = UInt16(port) else { throw DeviceInstallError.setup("Enter a valid port.") }
                            try store.configureDeviceEndpoint(host: host, port: value)
                        } catch { errorText = error.localizedDescription }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("Set up installs")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            host = store.deviceEndpoint.host
            port = String(store.deviceEndpoint.port)
        }
        .alert("Setup", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) { Button("OK", role: .cancel) { errorText = nil } } message: { Text(errorText ?? "") }
    }
}
