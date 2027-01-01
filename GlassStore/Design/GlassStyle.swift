
import SwiftUI

enum GlassMetrics {
    static let cardRadius: CGFloat = 26
}

/// Whether Liquid Glass is on. iOS 26 gives apps no switch for its own glass, so with
/// this off GlassStore draws its bar, cards and buttons itself, without it.
enum GlassSetting { static let key = "glassOn" }

private struct GlassSurface: ViewModifier {
    @AppStorage(GlassSetting.key) private var glassOn = true
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(iOS 26.0, *), glassOn {
            content.glassEffect(.regular, in: shape)
        } else if glassOn {
            content.background { shape.fill(.ultraThinMaterial).overlay { shape.strokeBorder(.white.opacity(0.12)) } }
        } else {
            content.background { shape.fill(Color(.secondarySystemBackground)).overlay { shape.strokeBorder(Color(.separator).opacity(0.5)) } }
        }
    }
}

private struct ActionButton: ViewModifier {
    @AppStorage(GlassSetting.key) private var glassOn = true
    let prominent: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), glassOn {
            if prominent { content.buttonStyle(.glassProminent) } else { content.buttonStyle(.glass) }
        } else if prominent {
            content.buttonStyle(.borderedProminent)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

extension View {
    func glassSurface(cornerRadius: CGFloat = GlassMetrics.cardRadius) -> some View { modifier(GlassSurface(cornerRadius: cornerRadius)) }
    func prominentActionButton() -> some View { modifier(ActionButton(prominent: true)) }
    func glassActionButton() -> some View { modifier(ActionButton(prominent: false)) }

    /// The background every screen has in place of the system's.
    func glassStoreBackground() -> some View {
        scrollContentBackground(.hidden).background { GlassBackdrop() }
    }
}

extension ToolbarContent {
    /// Takes the glass from behind a navigation bar button when it is turned off.
    @ToolbarContentBuilder
    func glass(_ on: Bool) -> some ToolbarContent {
        if #available(iOS 26.0, *) { sharedBackgroundVisibility(on ? .automatic : .hidden) } else { self }
    }
}

struct GlassBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    @AppStorage("bgStyle") private var style = "system"
    @AppStorage("bgTop") private var top = "#1B8A3A"
    @AppStorage("bgBottom") private var bottom = "#000000"

    var body: some View {
        let base: Color = scheme == .dark ? .black : .white
        let first = Color(hex: top) ?? base
        let last = style == "solid" ? first : Color(hex: bottom) ?? base
        LinearGradient(colors: style == "system" ? [base, base] : [first, last],
                       startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea()
    }
}

extension Color {
    init?(hex: String) {
        var value = hex.trimmingCharacters(
            in: .whitespacesAndNewlines
        )

        if value.hasPrefix("#") {
            value.removeFirst()
        }

        guard value.count == 6 || value.count == 8,
              let number = UInt64(value, radix: 16) else {
            return nil
        }

        let r, g, b, a: Double

        if value.count == 8 {
            r = Double((number >> 24) & 0xFF) / 255
            g = Double((number >> 16) & 0xFF) / 255
            b = Double((number >> 8) & 0xFF) / 255
            a = Double(number & 0xFF) / 255
        } else {
            r = Double((number >> 16) & 0xFF) / 255
            g = Double((number >> 8) & 0xFF) / 255
            b = Double(number & 0xFF) / 255
            a = 1
        }

        self.init(
            .sRGB,
            red: r,
            green: g,
            blue: b,
            opacity: a
        )
    }
}
