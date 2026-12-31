import CoreTransferable
import Foundation
import UniformTypeIdentifiers

/// A saved IPA as it is shared: under the app's name instead of the cache's.
struct SavedIPA: Transferable, Sendable {
    static let shareFolder = "GlassStore-share"

    let file: URL
    let name: String

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: UTType(filenameExtension: "ipa") ?? .data) { ipa in
            let fm = FileManager.default
            let folder = fm.temporaryDirectory.appendingPathComponent(shareFolder)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            let safe = ipa.name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            let copy = folder.appendingPathComponent("\(safe).ipa")
            if fm.fileExists(atPath: copy.path) { try fm.removeItem(at: copy) }
            try fm.copyItem(at: ipa.file, to: copy)
            return SentTransferredFile(copy)
        }
    }
}
