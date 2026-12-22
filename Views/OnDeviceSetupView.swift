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

    var body: some View {
        Form {
            Section { Image("Logo").resizable().scaledToFit().frame(height: 120).frame(maxWidth: .infinity) }
            Section {
                Button("1. Enable LocalDevVPN") {
                    guard let url = URL(string: "localdevvpn://enable") else { return }
                    UIApplication.shared.open(url) { opened in
                        if !opened { errorText = "LocalDevVPN is not installed. Its App Store listing has been removed; see the local VPN setup notes or use a desktop installer." }
                    }
                }
                Link("Local VPN setup notes", destination: URL(string: "https://github.com/jkcoxson/LocalDevVPN")!)
                Button(checking ? "Checking…" : "Check device connection") {
                    checking = true
                    Task {
                        defer { checking = false }
                        do { try await store.checkDeviceConnection() }
                        catch { errorText = error.localizedDescription }
                    }
                }
                .disabled(checking || store.installInProgress)
                LabeledContent("Connection", value: store.deviceConnectionStatus)
            } footer: {
                Text("LocalDevVPN must already be installed or available in your App Store purchase history; it is no longer offered for new downloads. Keep its local connection enabled for installs and refreshes. Enable Developer Mode and trust your signing certificate when iOS asks.")
            }
            Section {
                NavigationLink("2. Sign in with Apple ID") { AppleIDView() }
                NavigationLink("Developer team") { AppleSigningView() }
                NavigationLink("3. Import remote pairing file") { PairingView() }
                LabeledContent("Pairing", value: PairingStore.load()?.format == .remote ? "Remote pairing imported" : "Remote pairing required")
            } footer: {
                Text("Use GlassStore Pairing Helper on your Mac once over USB, then AirDrop the private pairing file to this iPhone. The helper also supplies the device UDID. You can close the Mac helper after importing.")
            }
            Section {
                DisclosureGroup("Advanced connection settings") {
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
            if let onReady {
                Section {
                    Button("Continue to install") { dismiss(); onReady() }
                        .disabled(!store.onDeviceSetupComplete)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background { GlassBackdrop().ignoresSafeArea() }
        .navigationTitle("On-device installation")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            host = store.deviceEndpoint.host
            port = String(store.deviceEndpoint.port)
        }
        .alert("Device connection", isPresented: Binding(
            get: { errorText != nil }, set: { if !$0 { errorText = nil } }
        )) { Button("OK", role: .cancel) { errorText = nil } } message: { Text(errorText ?? "") }
    }
}
