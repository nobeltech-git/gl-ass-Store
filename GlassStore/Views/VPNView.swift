import SwiftUI
import UIKit

/// Chooses and checks the VPN that lets GlassStore reach the iPhone it runs on.
struct VPNView: View {
    @EnvironmentObject private var store: StoreModel
    @State private var checking = false
    @State private var works: Bool?
    @State private var configuration: ExportDocument?
    @State private var exporting = false
    @State private var host = ""
    @State private var port = ""
    @State private var errorText: String?

    var body: some View {
        Form {
            Section {
                Picker("VPN", selection: Binding(get: { store.vpn }, set: { choose($0) })) {
                    ForEach(VPNKind.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text("iOS only lets an app install others through a VPN that leads back to this iPhone. Your internet traffic does not go through it. Join Wi-Fi too.")
            }
            steps
            Section {
                Button(checking ? "Checking…" : "Check VPN") { check() }.disabled(checking)
                if let works {
                    Label(works ? "The VPN works" : "No answer. Check that the VPN is switched on.",
                          systemImage: works ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(works ? .green : .red)
                }
            }
            Section {
                DisclosureGroup("Advanced") {
                    TextField("Device address", text: $host).keyboardType(.decimalPad)
                    TextField("Port", text: $port).keyboardType(.numberPad)
                    Button("Save") { saveEndpoint() }
                }
            } footer: { Text("Leave 10.7.0.1 and 49152 unless your VPN uses another address.") }
        }
        .glassStoreBackground()
        .navigationTitle("VPN")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            host = store.deviceEndpoint.host
            port = String(store.deviceEndpoint.port)
        }
        .fileExporter(isPresented: $exporting, document: configuration, contentType: .data, defaultFilename: "GlassStore.conf") { result in
            configuration = nil
            if case .failure(let error) = result { errorText = error.localizedDescription }
        }
        .alert("VPN", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorText ?? "") }
    }

    @ViewBuilder
    private var steps: some View {
        switch store.vpn {
        case .localDevVPN:
            Section {
                Button("Open LocalDevVPN") {
                    guard let url = URL(string: "localdevvpn://enable") else { return }
                    UIApplication.shared.open(url) { if !$0 { errorText = "LocalDevVPN is not installed. Choose WireGuard above instead." } }
                }
            } header: { Text("LocalDevVPN") } footer: {
                Text("Open it and switch it on. If you cannot find it in the App Store, use WireGuard.")
            }
        case .wireGuard:
            Section {
                if let store = URL(string: "https://apps.apple.com/app/id1441195209") { Link("1 · Get WireGuard", destination: store) }
                Button("2 · Save the tunnel file") {
                    do {
                        configuration = ExportDocument(data: try store.wireGuardConfiguration())
                        exporting = true
                    } catch { errorText = error.localizedDescription }
                }
                Text("3 · In WireGuard, tap +, choose “Create from file or archive” and pick GlassStore.conf.")
                Text("4 · Switch the tunnel on, then come back here.")
            } header: { Text("WireGuard (beta)") } footer: {
                Text("GlassStore is the other end of this tunnel, so it needs no server and only works while GlassStore is open. The file holds a private key for this tunnel: do not share it.")
            }
        case .other:
            Section {
                Text("Any VPN that sends what goes to 10.7.0.1 straight back to this iPhone works.")
            } header: { Text("Other VPN") }
        }
    }

    private func choose(_ kind: VPNKind) {
        works = nil
        do { try store.use(kind) } catch { errorText = error.localizedDescription }
    }

    private func check() {
        checking = true
        Task {
            defer { checking = false }
            do { works = try await store.checkVPN() } catch { errorText = error.localizedDescription }
        }
    }

    private func saveEndpoint() {
        do {
            guard let value = UInt16(port) else { throw DeviceInstallError.setup("Enter a valid port.") }
            try store.configureDeviceEndpoint(host: host, port: value)
            works = nil
        } catch { errorText = error.localizedDescription }
    }
}
