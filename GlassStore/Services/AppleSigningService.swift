import Foundation
import Zsign

protocol AppleSigningStorage: Sendable {
    func load(_ account: String) throws -> Data?
    func save(_ data: Data, account: String) throws
    func delete(_ account: String)
}

struct KeychainSigningStorage: AppleSigningStorage {
    func load(_ account: String) throws -> Data? { Keychain.load(account: account) }
    func save(_ data: Data, account: String) throws { try Keychain.save(data, account: account) }
    func delete(_ account: String) { Keychain.delete(account: account) }
}

struct AppleSigningContext: Sendable {
    let client: AppleDeveloperClient
    let teamID: String
    let deviceUDID: String
    let deviceName: String
    var preserveBundleIdentifier = false
}

/// What an app needs from its App ID beyond a name.
struct AppSigningNeeds: Sendable {
    var kind = AppKind.ordinary
    var containsSideStore = false
    /// The app groups the app came signed with.
    var signedGroups: [String] = []
    /// The identifier it is installed under, kept so that a refresh keeps its data.
    var installedBundleID: String?

    /// Stores and containers do not work without their group; other apps mostly do.
    var requiresGroups: Bool { kind != .ordinary || containsSideStore }

    /// The groups to ask for. Each app looks its group up under these names.
    func groups(originalBundleID: String, teamID: String) -> [String] {
        func own(_ group: String) -> String { group.hasSuffix("." + teamID) ? group : group + "." + teamID }
        if containsSideStore { return [own("group.com.SideStore.SideStore")] }
        if kind != .ordinary { return [own("group." + originalBundleID)] }
        return signedGroups.reduce(into: []) { if !$0.contains(own($1)) { $0.append(own($1)) } }
    }
}

struct AppleSigningIdentity: Codable, Sendable {
    let certificate: Data
    let p12: Data
    let password: String
}

struct PendingSigningRequest: Codable, Sendable {
    let material: CertificateRequestMaterial
    let machineID: String
    // Persist Apple's response before converting it, so a failed local save
    // can be resumed without requesting another certificate.
    var issuedCertificate: Data?
}

/// Owns the provisioning workflow and serializes changes to a team's keypair.
/// Existing certificates and App IDs are never revoked/deleted automatically.
actor AppleSigningService {
    static let shared = AppleSigningService()
    let storage: any AppleSigningStorage
    private var busy = false

    init(storage: any AppleSigningStorage = KeychainSigningStorage()) { self.storage = storage }

    static func identityAccount(dsid: String, teamID: String) -> String { "appleSigning.\(dsid).\(teamID).identity" }
    static func pendingAccount(dsid: String, teamID: String) -> String { "appleSigning.\(dsid).\(teamID).pending" }

    func hasIdentity(dsid: String, teamID: String) -> Bool {
        guard let data = try? storage.load(Self.identityAccount(dsid: dsid, teamID: teamID)),
              let identity = try? JSONDecoder().decode(AppleSigningIdentity.self, from: data) else { return false }
        return ProvisioningIdentity.isCurrent(certificate: identity.certificate)
    }

    static func validUDID(_ value: String) -> Bool {
        value.range(of: #"^(?:[0-9a-fA-F]{40}|[0-9a-fA-F]{8}-[0-9a-fA-F]{16})$"#, options: .regularExpression) != nil
    }

    static func signingBundleID(original: String, teamID: String, preserve: Bool = false) throws -> String {
        let identifier = preserve ? original : original + ".gs." + teamID.lowercased()
        guard !original.isEmpty, !teamID.isEmpty, identifier.count <= 255,
              identifier.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ !$0.isEmpty }),
              identifier.unicodeScalars.allSatisfy({ CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-").contains($0) }) else {
            throw AppleDeveloperError.message("This app or team has an unsupported bundle identifier.")
        }
        return identifier
    }

    /// SideStore, AltStore and the containers go by `<original>.<team>`, the name
    /// every sideloading tool gives them, so a copy another tool installed with the
    /// same Apple ID is updated in place and keeps its data.
    static func signingBundleID(original: String, teamID: String, needs: AppSigningNeeds, preserve: Bool) throws -> String {
        // An update of GlassStore has to keep the exact name it runs under.
        if preserve, let installed = needs.installedBundleID {
            return try signingBundleID(original: installed, teamID: teamID, preserve: true)
        }
        if !preserve, let installed = needs.installedBundleID, installed.lowercased().hasSuffix("." + teamID.lowercased()) {
            return try signingBundleID(original: installed, teamID: teamID, preserve: true)
        }
        if !preserve, needs.kind != .ordinary {
            let name = original.hasSuffix("." + teamID) ? original : original + "." + teamID
            return try signingBundleID(original: name, teamID: teamID, preserve: true)
        }
        return try signingBundleID(original: original, teamID: teamID, preserve: preserve)
    }

    /// The signing certificate as SideStore and AltStore read it from inside
    /// themselves: opened with the machine ID Apple lists for it.
    func storeCertificate(context: AppleSigningContext) async throws -> (p12: Data, serialNumber: String) {
        try begin(context)
        defer { busy = false }
        let identity = try await identity(context: context)
        func plain(_ serial: String) -> String { String(serial.uppercased().drop { $0 == "0" }) }
        guard let serial = ProvisioningIdentity.serialNumber(certificate: identity.certificate),
              let listed = try await certificates(context: context).first(where: { plain($0.serialNumber) == plain(serial) }),
              let machineID = listed.machineID,
              let p12 = ProvisioningIdentity.repack(p12: identity.p12, password: identity.password, newPassword: machineID) else {
            throw AppleDeveloperError.message("Apple did not list the details this app needs to use the certificate. Try again, or install it with the certificate option off.")
        }
        return (p12, listed.serialNumber)
    }

    /// The signing certificate for a container app, under a password of its own.
    func exportIdentity(dsid: String, teamID: String, password: String) throws -> Data {
        guard let data = try storage.load(Self.identityAccount(dsid: dsid, teamID: teamID)) else {
            throw AppleDeveloperError.message("Finish Apple ID setup first: there is no certificate yet.")
        }
        let identity = try JSONDecoder().decode(AppleSigningIdentity.self, from: data)
        guard ProvisioningIdentity.isCurrent(certificate: identity.certificate) else {
            throw AppleDeveloperError.message("Your signing certificate has expired. Refresh the app, then give it the new certificate.")
        }
        guard let p12 = ProvisioningIdentity.repack(p12: identity.p12, password: identity.password, newPassword: password) else {
            throw AppleDeveloperError.message("The saved signing certificate could not be read.")
        }
        return p12
    }

    func prepare(context: AppleSigningContext) async throws {
        try begin(context)
        defer { busy = false }
        _ = try await identity(context: context)
        try await registerDevice(context: context)
    }

    /// The certificates that take up the team's room, for the user to choose from.
    func certificates(context: AppleSigningContext) async throws -> [ListedCertificate] {
        let result = try await context.client.request("listAllDevelopmentCerts", teamID: context.teamID)
        return (result.certificates ?? []).filter { !$0.serialNumber.isEmpty }
    }

    /// Only ever called for a certificate the user picked and confirmed: apps that
    /// another tool signed with it stop opening.
    func revoke(serialNumber: String, context: AppleSigningContext) async throws {
        try begin(context)
        defer { busy = false }
        _ = try await context.client.request("revokeDevelopmentCert", teamID: context.teamID, fields: ["serialNumber": serialNumber])
    }

    func credentials(originalBundleID: String, appName: String, context: AppleSigningContext,
                     needs: AppSigningNeeds = AppSigningNeeds()) async throws -> SigningCredentials {
        try begin(context)
        defer { busy = false }
        let bundleID = try Self.signingBundleID(original: originalBundleID, teamID: context.teamID,
            needs: needs, preserve: context.preserveBundleIdentifier)
        let identity = try await identity(context: context)
        try await registerDevice(context: context)
        let listed = try await context.client.request("listAppIds", teamID: context.teamID)
        guard let appIDs = listed.appIds else { throw AppleDeveloperError.invalidResponse }
        let appID: DeveloperAppID
        if let existing = appIDs.first(where: { $0.identifier == bundleID }) {
            appID = existing
        } else {
            let title = String(("GlassStore " + appName).unicodeScalars.filter {
                CharacterSet.alphanumerics.union(.whitespaces).contains($0)
            }.map(String.init).joined().prefix(80))
            let result = try await context.client.request("addAppId", teamID: context.teamID,
                fields: ["identifier": bundleID, "name": title])
            guard let created = result.appId, created.identifier == bundleID else { throw AppleDeveloperError.invalidResponse }
            appID = created
        }
        let groups = needs.groups(originalBundleID: originalBundleID, teamID: context.teamID)
        if !groups.isEmpty {
            do { try await assign(groups: groups, to: appID, context: context) }
            catch let error as AppleDeveloperError where !needs.requiresGroups {
                // Apps other than stores and containers were always signed without
                // their groups; Apple refusing one is no reason not to install.
                _ = error
            }
        }
        let result = try await context.client.request("downloadTeamProvisioningProfile", teamID: context.teamID,
            fields: ["appIdId": appID.appIdId])
        guard let profile = result.provisioningProfile?.encodedProfile else { throw AppleDeveloperError.invalidResponse }
        let credentials = SigningCredentials(certificate: identity.p12, profile: profile, password: identity.password,
            name: "Apple ID · \(context.teamID)", bundleIdentifierOverride: bundleID)
        try credentials.validate(bundleIdentifier: bundleID)
        let metadata = try credentials.profileMetadata()
        guard let teams = metadata["TeamIdentifier"] as? [String], teams.contains(context.teamID),
              let devices = metadata["ProvisionedDevices"] as? [String],
              devices.contains(where: { $0.caseInsensitiveCompare(context.deviceUDID) == .orderedSame }) else {
            throw AppleDeveloperError.message("Apple's profile does not include the selected team and device.")
        }
        if needs.requiresGroups {
            let given = (metadata["Entitlements"] as? [String: Any])?[SignedEntitlements.appGroups] as? [String] ?? []
            guard groups.allSatisfy(given.contains) else {
                throw AppleDeveloperError.message("Apple's profile does not include the app group \(appName) needs. Try again in a minute.")
            }
        }
        return credentials
    }

    private func assign(groups: [String], to appID: DeveloperAppID, context: AppleSigningContext) async throws {
        let listed = try await context.client.request("listApplicationGroups", teamID: context.teamID).applicationGroupList ?? []
        var ids: [String] = []
        for group in groups {
            if let existing = listed.first(where: { $0.identifier == group }) {
                ids.append(existing.applicationGroup)
            } else {
                let name = String(("GlassStore " + group).map { $0.isLetter || $0.isNumber ? $0 : " " })
                let created = try await context.client.request("addApplicationGroup", teamID: context.teamID,
                    fields: ["identifier": group, "name": name])
                guard let made = created.applicationGroup else { throw AppleDeveloperError.invalidResponse }
                ids.append(made.applicationGroup)
            }
        }
        if !appID.allowsAppGroups {
            _ = try await context.client.request("updateAppId", teamID: context.teamID,
                fields: ["appIdId": appID.appIdId, DeveloperAppID.appGroupsFeature: true])
        }
        _ = try await context.client.request("assignApplicationGroupToAppId", teamID: context.teamID,
            fields: ["appIdId": appID.appIdId, "applicationGroups": ids])
    }

    private func begin(_ context: AppleSigningContext) throws {
        guard !busy else { throw AppleDeveloperError.message("Another Apple ID signing operation is in progress.") }
        guard !context.teamID.isEmpty, !context.client.session.authToken.isEmpty else {
            throw AppleDeveloperError.message("Sign in and select a developer team first.")
        }
        guard Self.validUDID(context.deviceUDID) else {
            throw AppleDeveloperError.message("Enter this device's hardware UDID in Apple ID signing settings.")
        }
        busy = true
    }

    private func registerDevice(context: AppleSigningContext) async throws {
        let result = try await context.client.request("listDevices", teamID: context.teamID)
        guard let devices = result.devices else { throw AppleDeveloperError.invalidResponse }
        if !devices.contains(where: { $0.deviceNumber.caseInsensitiveCompare(context.deviceUDID) == .orderedSame }) {
            _ = try await context.client.request("addDevice", teamID: context.teamID,
                fields: ["deviceNumber": context.deviceUDID, "name": String(context.deviceName.prefix(80))])
        }
    }

    /// The certificate Apple issued for a pending request, if the team lists it.
    private func issuedCertificate(for pending: PendingSigningRequest, context: AppleSigningContext) async throws -> Data? {
        let certificates = try await context.client.certificates(teamID: context.teamID)
        // By name, else by key: only our own certificate fits the pending private key.
        guard let match = certificates.first(where: { $0.machineIdentifier == pending.machineID })
                ?? certificates.first(where: { certificate in
                    certificate.bytes.flatMap {
                        ProvisioningIdentity.pkcs12(privateKey: pending.material.privateKey, certificate: $0, password: "check")
                    } != nil
                }) else { return nil }
        guard let bytes = match.bytes else {
            throw AppleDeveloperError.message("Apple issued the pending certificate but did not return its contents. Retry later; no replacement was requested.")
        }
        return bytes
    }

    private func identity(context: AppleSigningContext) async throws -> AppleSigningIdentity {
        let account = Self.identityAccount(dsid: context.client.session.dsid, teamID: context.teamID)
        let pendingAccount = Self.pendingAccount(dsid: context.client.session.dsid, teamID: context.teamID)
        if let data = try storage.load(account) {
            // A damaged record must not silently consume another certificate slot.
            let identity = try JSONDecoder().decode(AppleSigningIdentity.self, from: data)
            if ProvisioningIdentity.isCurrent(certificate: identity.certificate) { return identity }
        }

        var pending: PendingSigningRequest
        let resuming: Bool
        if let data = try storage.load(pendingAccount) {
            pending = try JSONDecoder().decode(PendingSigningRequest.self, from: data)
            resuming = true
        } else {
            guard let material = ProvisioningIdentity.createRequest() else {
                throw AppleDeveloperError.message("Could not generate the local signing key and certificate request.")
            }
            pending = PendingSigningRequest(material: material, machineID: UUID().uuidString.uppercased())
            try storage.save(JSONEncoder().encode(pending), account: pendingAccount)
            resuming = false
        }

        if pending.issuedCertificate == nil, resuming,
           let recovered = try await issuedCertificate(for: pending, context: context) {
            pending.issuedCertificate = recovered
            try storage.save(JSONEncoder().encode(pending), account: pendingAccount)
        }
        if pending.issuedCertificate == nil {
            guard let csr = String(data: pending.material.csr, encoding: .utf8) else { throw AppleDeveloperError.invalidResponse }
            let response = try await context.client.request("submitDevelopmentCSR", teamID: context.teamID,
                fields: ["csrContent": csr, "machineId": pending.machineID,
                         "machineName": "GlassStore " + String(context.deviceName.prefix(50))])
            // Apple's answer usually only acknowledges the request; the certificate
            // itself is then in the team's list, sometimes a moment later.
            var certificate = response.certRequest?.bytes
            for delay in [0, 2, 4] as [UInt64] where certificate == nil {
                try await Task.sleep(nanoseconds: delay * 1_000_000_000)
                certificate = try await issuedCertificate(for: pending, context: context)
            }
            guard let certificate else {
                throw AppleDeveloperError.message("Apple issued a certificate but does not list it yet. Try again in a minute; the same request is resumed.")
            }
            pending.issuedCertificate = certificate
            try storage.save(JSONEncoder().encode(pending), account: pendingAccount)
        }
        guard let certificate = pending.issuedCertificate else { throw AppleDeveloperError.invalidResponse }
        let password = UUID().uuidString + UUID().uuidString
        guard let p12 = ProvisioningIdentity.pkcs12(privateKey: pending.material.privateKey,
                certificate: certificate, password: password) else {
            throw AppleDeveloperError.message("Apple's certificate is expired or does not match the retained private key. The pending key was kept for recovery.")
        }
        let identity = AppleSigningIdentity(certificate: certificate, p12: p12, password: password)
        try storage.save(JSONEncoder().encode(identity), account: account)
        storage.delete(pendingAccount)
        return identity
    }
}
