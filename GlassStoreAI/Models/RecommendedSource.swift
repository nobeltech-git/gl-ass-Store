import Foundation

struct RecommendedSource: Identifiable {
    let name: String
    let detail: String
    let url: URL
    var id: String { url.absoluteString }

    // Publisher URLs checked in December 2026. Users opt in to each source.
    static let all: [RecommendedSource] = [
        .init(name: "Orbyte", detail: "Orbyte and Byte browsers", url: URL(string: "https://as.orbyte.fun/source.json")!),
        .init(name: "AltStore", detail: "Delta, Clip and AltStore Classic", url: URL(string: "https://apps.altstore.io")!),
        .init(name: "UTM", detail: "Virtual machines for iPhone and iPad", url: URL(string: "https://alt.getutm.app")!),
        .init(name: "DolphiniOS", detail: "GameCube and Wii emulation from OatmealDome", url: URL(string: "https://altstore.oatmealdome.me")!),
        .init(name: "Provenance", detail: "Multi-system game emulation", url: URL(string: "https://provenance-emu.com/apps.json")!)
    ]
}
