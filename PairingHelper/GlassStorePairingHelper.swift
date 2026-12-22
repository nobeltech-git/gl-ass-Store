import AppKit
import SwiftUI

@main
struct GlassStorePairingHelperApp: App {
    var body: some Scene {
        WindowGroup {
            PairingHelperView()
                .frame(width: 520, height: 410)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class PairingHelperModel: ObservableObject {
    @Published var devices: [String] = []
    @Published var selected = ""
    @Published var busy = false
    @Published var status = "Connect your unlocked iPhone over USB and trust this Mac."

    private func run(_ tool: String, arguments: [String]) async throws -> String {
        #if arch(arm64)
        let suffix = "arm64"
        #else
        let suffix = "x86_64"
        #endif
        guard let executable = Bundle.main.url(forResource: "\(tool)-\(suffix)", withExtension: nil) else {
            throw NSError(domain: "GlassStore", code: 1, userInfo: [NSLocalizedDescriptionKey: "Pairing tool is missing from this helper."])
        }
        return try await Task.detached {
            let process = Process()
            let output = Pipe()
            process.executableURL = executable
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            guard process.terminationStatus == 0 else {
                throw NSError(domain: "GlassStore", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(text.suffix(1200))])
            }
            return text
        }.value
    }

    func scan() async {
        busy = true
        defer { busy = false }
        do {
            let text = try await run("idevice_id", arguments: [])
            let expression = try NSRegularExpression(pattern: #"\b(?:[0-9A-Fa-f]{8}-[0-9A-Fa-f]{16}|[0-9A-Fa-f]{40})\b"#)
            devices = Array(Set(expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
                Range($0.range, in: text).map { String(text[$0]) }
            })).sorted()
            selected = devices.count == 1 ? devices[0] : ""
            status = devices.isEmpty ? "No device found. Unlock your iPhone, connect USB and accept Trust on both devices." : "Choose your iPhone, then create its pairing file."
        } catch { status = error.localizedDescription }
    }

    func create() async {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "GlassStore-remote-pairing.plist"
        panel.title = "Save private pairing file"
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        busy = true
        status = "Pairing over USB. Keep your iPhone unlocked and accept any trust prompt."
        defer { busy = false }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let file = directory.appendingPathComponent("pairing.plist")
            let output = try await run("idevice-tools", arguments: ["--udid", selected, "rppairing", "pair", "GlassStore", file.path])
            guard FileManager.default.fileExists(atPath: file.path) else {
                throw NSError(domain: "GlassStore", code: 2, userInfo: [NSLocalizedDescriptionKey: String(output.suffix(1200))])
            }
            var record = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any]
            guard record?["private_key"] is Data, record?["public_key"] is Data, record?["identifier"] is String else {
                throw NSError(domain: "GlassStore", code: 3, userInfo: [NSLocalizedDescriptionKey: "The device did not return a remote pairing record."])
            }
            record?["DeviceUDID"] = selected
            let bytes = try PropertyListSerialization.data(fromPropertyList: record!, format: .xml, options: 0)
            try bytes.write(to: destination, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: destination.path)
            status = "Saved. AirDrop this file to your iPhone and import it in GlassStore → On-device installation → Pairing file. You can close this helper afterwards."
        } catch { status = error.localizedDescription }
    }
}

struct PairingHelperView: View {
    @StateObject private var model = PairingHelperModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Label("GlassStore Pairing Helper", systemImage: "iphone.and.arrow.right.outward")
                .font(.title2.bold())
            Text("One-time USB setup. Signing, installation and refresh run on your iPhone afterwards using your local VPN.")
                .foregroundStyle(.secondary)
            Picker("iPhone", selection: $model.selected) {
                Text("Choose a device").tag("")
                ForEach(model.devices, id: \.self) { Text($0).tag($0) }
            }
            HStack {
                Button("Find devices") { Task { await model.scan() } }
                Button("Create pairing file") { Task { await model.create() } }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.selected.isEmpty)
                if model.busy { ProgressView().controlSize(.small) }
            }
            Text(model.status).font(.callout).textSelection(.enabled)
            Spacer(minLength: 0)
            Text("The exported file contains private pairing credentials. Keep it private. This helper does not request your Apple ID password.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(24)
        .disabled(model.busy)
        .task { await model.scan() }
    }
}
