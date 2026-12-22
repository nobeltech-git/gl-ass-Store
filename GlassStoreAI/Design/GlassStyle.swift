
import SwiftUI

enum GlassMetrics {
    static let cardRadius: CGFloat = 26
    static let sheetRadius: CGFloat = 34
    static let iconRadius: CGFloat = 22
    static let fieldRadius: CGFloat = 16
}

extension View {
    @ViewBuilder
    func glassSurface(
        cornerRadius: CGFloat = GlassMetrics.cardRadius,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(
            cornerRadius: cornerRadius,
            style: .continuous
        )

        #if compiler(>=6.2)
        if #available(iOS 26.0, *), UserDefaults.standard.object(forKey: "glassOn") as? Bool ?? true {
            self.glassEffect(
                glassStyle(tint: tint, interactive: interactive),
                in: shape
            )
        } else {
            frostedFallback(shape: shape)
        }
        #else
        frostedFallback(shape: shape)
        #endif
    }

    private func frostedFallback(
        shape: RoundedRectangle
    ) -> some View {
        self.background {
            shape
                .fill(.ultraThinMaterial)
                .overlay {
                    shape.strokeBorder(
                        .white.opacity(0.12),
                        lineWidth: 1
                    )
                }
        }
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func glassStyle(
        tint: Color?,
        interactive: Bool
    ) -> Glass {
        var glass: Glass = .regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
    #endif

    @ViewBuilder
    func softTopEdge() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), UserDefaults.standard.object(forKey: "glassOn") as? Bool ?? true {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func collapsibleTabBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), UserDefaults.standard.object(forKey: "glassOn") as? Bool ?? true {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }

    @ViewBuilder
    func prominentActionButton() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), UserDefaults.standard.object(forKey: "glassOn") as? Bool ?? true {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
        #else
        self.buttonStyle(.borderedProminent)
        #endif
    }

    @ViewBuilder
    func glassActionButton() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), UserDefaults.standard.object(forKey: "glassOn") as? Bool ?? true {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        self.buttonStyle(.bordered)
        #endif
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
