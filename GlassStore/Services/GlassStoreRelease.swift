import Foundation

/// A GlassStore build published on GitHub. Only releases whose name starts with
/// "GlassStore" and a version, and that carry an IPA, count: the same page also has
/// helper tools.
struct GlassStoreRelease: Equatable, Identifiable, Sendable {
    static let repository = "nobeltech-git/gl-ass-Store"
    /// The identifier of every GlassStore IPA before it is signed.
    static let bundleID = "com.illia.glassstore"

    let version: String
    let notes: String
    let ipa: URL

    var id: String { version }

    static func version(inTitle title: String) -> String? {
        guard let match = title.range(of: #"^\s*GlassStore\s+v?\d+(\.\d+)+"#, options: [.regularExpression, .caseInsensitive]),
              let number = title[match].range(of: #"\d+(\.\d+)+$"#, options: .regularExpression) else { return nil }
        return String(title[number])
    }

    static func isNewer(_ version: String, than current: String) -> Bool {
        guard let version = Version(version), let current = Version(current) else { return false }
        return version > current
    }

    /// The versions GitHub's release feed names. The feed has no download links.
    static func versions(inFeed data: Data) -> [String] {
        let text = String(decoding: data, as: UTF8.self)
        guard let expression = try? NSRegularExpression(pattern: #"<entry>.*?<title[^>]*>(.*?)</title>"#, options: .dotMatchesLineSeparators) else { return [] }
        return expression.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap {
            Range($0.range(at: 1), in: text).flatMap { version(inTitle: String(text[$0])) }
        }
    }

    /// The newest usable release in the answer of GitHub's releases API.
    static func newest(inAPI data: Data) throws -> GlassStoreRelease? {
        struct Release: Decodable {
            struct Asset: Decodable { let name: String; let browser_download_url: URL }
            let name: String?
            let body: String?
            let draft: Bool
            let assets: [Asset]
        }
        return try JSONDecoder().decode([Release].self, from: data).compactMap { release -> GlassStoreRelease? in
            guard !release.draft, let version = version(inTitle: release.name ?? ""),
                  let ipa = release.assets.first(where: { $0.name.lowercased().hasSuffix(".ipa") })?.browser_download_url,
                  ipa.absoluteString.hasPrefix("https://github.com/\(repository)/releases/download/") else { return nil }
            return GlassStoreRelease(version: version, notes: plainNotes(release.body ?? ""), ipa: ipa)
        }.max { isNewer($1.version, than: $0.version) }
    }

    /// The description without Markdown's marks.
    static func plainNotes(_ body: String) -> String {
        let rules = [(#"(?s)<!--.*?-->"#, ""), (#"(?m)^#{1,6}\s*"#, ""), (#"(?m)^(\s*)[-*+]\s+"#, "$1• "),
                     (#"!?\[([^\]]*)\]\([^)]*\)"#, "$1"), (#"\*\*|__|`"#, ""), (#"\n{3,}"#, "\n\n")]
        return rules.reduce(body.replacingOccurrences(of: "\r\n", with: "\n")) {
            $0.replacingOccurrences(of: $1.0, with: $1.1, options: .regularExpression)
        }.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
