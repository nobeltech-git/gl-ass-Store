import Foundation
import ZIPFoundation
import Zsign

/// A serial actor keeps the native signer's global state off the main thread.
/// All certificates, keys and unpacked files are removed after each operation.
actor IPASigner {
    static let shared = IPASigner()
    private var activeWork: Set<URL> = []

    private func makeWritable(_ root: URL) throws {
        let fm = FileManager.default
        guard let files = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return }
        for case let file as URL in files {
            let attrs = try fm.attributesOfItem(atPath: file.path)
            let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0o644
            let directory = (try file.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true
            try fm.setAttributes([.posixPermissions: mode | (directory ? 0o700 : 0o600)], ofItemAtPath: file.path)
        }
    }

    /// Runs `change` on a bundle's Info.plist and writes it back.
    private func editInfo(of bundle: URL, _ change: (inout [String: Any]) -> Void) throws {
        let file = bundle.appendingPathComponent("Info.plist")
        guard var info = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil) as? [String: Any] else {
            throw SigningError.message("\(bundle.lastPathComponent) has an unreadable Info.plist.")
        }
        change(&info)
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: file)
    }

    /// The app's extensions. All of them are signed with the app's own profile, as
    /// SideStore's "Use Main Profile" does: iOS accepts that, and a free Apple ID
    /// has only ten App IDs to spend.
    private func extensions(of app: URL) throws -> [URL] {
        guard let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil) else { return [] }
        return files.compactMap { $0 as? URL }.filter { $0.pathExtension == "appex" }
    }

    func saveCredentials(_ credentials: SigningCredentials) throws {
        try SigningCredentialStore.save(credentials)
    }

    /// Also handles a process being killed before a signing operation's defer ran.
    func removeAbandonedWork() {
        let fm = FileManager.default
        for directory in (try? fm.contentsOfDirectory(at: fm.temporaryDirectory, includingPropertiesForKeys: nil)) ?? []
            where directory.lastPathComponent.hasPrefix("GlassStore-sign-") && !activeWork.contains(directory) {
            try? fm.removeItem(at: directory)
        }
    }

    func sign(downloadURL: URL, credentials: SigningCredentials) async throws -> URL {
        try await sign(downloadURL: downloadURL, identity: .imported(credentials))
    }

    func sign(downloadURL: URL, identity: SigningIdentitySource) async throws -> URL {
        guard downloadURL.scheme?.lowercased() == "https" else {
            throw SigningError.message("Local signing requires an HTTPS download URL.")
        }
        let request = URLRequest(url: downloadURL, timeoutInterval: 300)
        let (download, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: download) }
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              http.url?.scheme?.lowercased() == "https" else {
            throw SigningError.message("The IPA download failed or redirected to an insecure URL.")
        }
        try Task.checkCancellation()
        return try await signFile(download, identity: identity, options: SigningOptions())
    }

    func sign(localURL: URL, credentials: SigningCredentials) async throws -> URL {
        try await sign(localURL: localURL, identity: .imported(credentials))
    }

    func sign(localURL: URL, identity: SigningIdentitySource, options: SigningOptions = SigningOptions()) async throws -> URL {
        let scoped = localURL.startAccessingSecurityScopedResource()
        defer { if scoped { localURL.stopAccessingSecurityScopedResource() } }
        return try await signFile(localURL, identity: identity, options: options)
    }

    private func signFile(_ input: URL, identity: SigningIdentitySource, options: SigningOptions) async throws -> URL {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("GlassStore-sign-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        activeWork.insert(work)
        defer {
            activeWork.remove(work)
            try? fm.removeItem(at: work)
        }

        let archive = try Archive(url: input, accessMode: .read)
        var expandedSize: UInt64 = 0
        var count = 0
        for entry in archive {
            count += 1
            expandedSize += UInt64(entry.uncompressedSize)
            let parts = entry.path.split(separator: "/", omittingEmptySubsequences: false)
            guard !entry.path.hasPrefix("/"), !entry.path.contains("\\"),
                  !parts.contains(".."), entry.type != .symlink,
                  count <= 50_000, expandedSize <= 4 * 1024 * 1024 * 1024 else {
                throw SigningError.message("This IPA contains unsafe paths, symbolic links, or exceeds the 4 GB extraction limit.")
            }
        }

        let extracted = work.appendingPathComponent("archive", isDirectory: true)
        try fm.unzipItem(at: input, to: extracted)
        // Downloaded frameworks can be read-only, just like SwiftPM's OpenSSL.
        try makeWritable(extracted)
        try Task.checkCancellation()
        let payload = extracted.appendingPathComponent("Payload", isDirectory: true)
        let apps = try fm.contentsOfDirectory(at: payload, includingPropertiesForKeys: [.isDirectoryKey])
            .filter { $0.pathExtension == "app" && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
        guard apps.count == 1, let app = apps.first,
              let info = try PropertyListSerialization.propertyList(
                from: Data(contentsOf: app.appendingPathComponent("Info.plist")), format: nil
              ) as? [String: Any],
              let bundleID = info["CFBundleIdentifier"] as? String else {
            throw SigningError.message("Expected one application in the IPA’s Payload folder.")
        }
        guard !bundleID.isEmpty, bundleID.count < 256,
              bundleID.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }) else {
            throw SigningError.message("The app has an invalid bundle identifier.")
        }
        // A watch app needs a profile that lists the watch. iOS installs the
        // iPhone app without it, but refuses one it cannot verify.
        for folder in ["Watch", "com.apple.WatchPlaceholder"] {
            let watch = app.appendingPathComponent(folder)
            if fm.fileExists(atPath: watch.path) { try fm.removeItem(at: watch) }
        }
        let extensions = try extensions(of: app)
        let package = try PackageInfo.inspect(input)
        let executable = info["CFBundleExecutable"] as? String ?? ""
        let signed = executable.isEmpty || executable.contains("/") ? [:]
            : SignedEntitlements.read(app.appendingPathComponent(executable)) ?? [:]
        let credentials: SigningCredentials
        switch identity {
        case .imported(let imported): credentials = imported
        case .appleID(let context):
            credentials = try await AppleSigningService.shared.credentials(originalBundleID: bundleID,
                appName: info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? bundleID,
                context: context, needs: AppSigningNeeds(kind: package.kind, containsSideStore: package.containsSideStore,
                    signedGroups: signed[SignedEntitlements.appGroups] as? [String] ?? [], installedBundleID: options.installedBundleID))
        }
        try credentials.validate(bundleIdentifier: credentials.bundleIdentifierOverride ?? bundleID)

        let p12 = work.appendingPathComponent("identity.p12")
        let profile = work.appendingPathComponent("profile.mobileprovision")
        try credentials.certificate.write(to: p12, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        try credentials.profile.write(to: profile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])

        let provided = try credentials.profileMetadata()["Entitlements"] as? [String: Any] ?? [:]
        let groups = provided[SignedEntitlements.appGroups] as? [String] ?? []
        for bundle in [app] + extensions {
            let isApp = bundle == app
            try editInfo(of: bundle) { info in
                // Stores and the apps they install look their group up here.
                if case .appleID = identity, !groups.isEmpty { info["ALTAppGroups"] = groups }
                // iOS only accepts extensions named under their app.
                if !isApp, let id = info["CFBundleIdentifier"] as? String, !id.hasPrefix(bundleID + ".") {
                    info["CFBundleIdentifier"] = bundleID + "." + (id.split(separator: ".").last.map(String.init) ?? "extension")
                }
            }
            if !isApp { try credentials.profile.write(to: bundle.appendingPathComponent("embedded.mobileprovision")) }
        }
        if options.embedCertificate, package.canEmbedCertificate, case .appleID(let context) = identity {
            let (certificate, serialNumber) = try await AppleSigningService.shared.storeCertificate(context: context)
            let frameworks = PackageInfo.sideStoreFrameworks.map { app.appendingPathComponent("Frameworks/\($0)") }
            let target = frameworks.first { fm.fileExists(atPath: $0.path) } ?? app
            try certificate.write(to: target.appendingPathComponent("ALTCertificate.p12"))
            try editInfo(of: target) { $0["ALTCertificateID"] = serialNumber }
            if package.kind == .altStore { try editInfo(of: app) { $0["ALTDeviceID"] = context.deviceUDID } }
        }
        var entitlementsPath = ""
        if case .appleID = identity, let entitlements = SignedEntitlements.addingKeychainGroups(from: signed, to: provided) {
            let file = work.appendingPathComponent("entitlements.plist")
            try PropertyListSerialization.data(fromPropertyList: entitlements, format: .xml, options: 0).write(to: file)
            entitlementsPath = file.path
        }
        try Task.checkCancellation()

        guard Zsign.sign(appPath: app.path, provisionPath: profile.path,
                         p12Path: p12.path, p12Password: credentials.password,
                         entitlementsPath: entitlementsPath,
                         customIdentifier: credentials.bundleIdentifierOverride ?? "",
                         completion: { _ in }) else {
            throw SigningError.message("Signing failed. Use a supported Apple-issued development or distribution certificate, a matching profile and compatible app entitlements.")
        }
        try Task.checkCancellation()

        let exports = fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SignedIPAs", isDirectory: true)
        try fm.createDirectory(at: exports, withIntermediateDirectories: true)
        // Exports remain shareable for a week; never touch another job's files.
        for file in (try? fm.contentsOfDirectory(at: exports, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
               date < Date().addingTimeInterval(-7 * 24 * 60 * 60) {
                try? fm.removeItem(at: file)
            }
        }
        let output = exports.appendingPathComponent("\(bundleID)-\(UUID().uuidString.prefix(8))-signed.ipa")
        do {
            try fm.zipItem(at: payload, to: output, shouldKeepParent: true, compressionMethod: .deflate)
            try fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: output.path)
            return output
        } catch {
            try? fm.removeItem(at: output)
            throw error
        }
    }
}

struct SigningOptions: Sendable {
    /// Puts the signing certificate, with its private key, inside a store app.
    var embedCertificate = false
    var installedBundleID: String?
}

enum SigningIdentitySource: Sendable {
    case imported(SigningCredentials)
    case appleID(AppleSigningContext)
}
