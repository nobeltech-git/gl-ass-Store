import SwiftUI

/// Shared geometry so every glass shape nests concentrically instead of
/// fighting with the shapes around it.
enum GlassMetrics {
    static let cardRadius: CGFloat = 26
    static let sheetRadius: CGFloat = 34
    static let iconRadius: CGFloat = 22
    static let fieldRadius: CGFloat = 16
}

extension View {
    /// Liquid Glass on iOS 26+, frosted material on anything older.
    ///
    /// The fallback exists so the deployment target can be lowered without the
    /// UI collapsing into unreadable bare views.
    @ViewBuilder
    func glassSurface(
        cornerRadius: CGFloat = GlassMetrics.cardRadius,
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(glassStyle(tint: tint, interactive: interactive), in: shape)
        } else {
            frostedFallback(shape: shape)
        }
        #else
        // Swift 6.0 / 6.1 toolchains (Xcode 16 and older, e.g. the macos-15
        // runner) have no Liquid Glass symbols in their SDK at all.
        frostedFallback(shape: shape)
        #endif
    }

    /// Frosted-material stand-in used when Liquid Glass is unavailable.
    private func frostedFallback(shape: RoundedRectangle) -> some View {
        self.background {
            shape
                .fill(.ultraThinMaterial)
                .overlay {
                    shape.strokeBorder(.white.opacity(0.12), lineWidth: 1)
                }
        }
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private func glassStyle(tint: Color?, interactive: Bool) -> Glass {
        var glass: Glass = .regular
        if let tint { glass = glass.tint(tint) }
        if interactive { glass = glass.interactive() }
        return glass
    }
    #endif

    /// Softer top edge fade for scrolling content (iOS 26 only).
    @ViewBuilder
    func softTopEdge() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .top)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Minimise the tab bar while scrolling, iOS 26 only.
    @ViewBuilder
    func collapsibleTabBar() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }

    /// Prominent action button: Liquid Glass on iOS 26+, filled prominent
    /// button everywhere else.
    @ViewBuilder
    func prominentActionButton() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glassProminent)
        } else {
            self.buttonStyle(.borderedProminent)
        }
        #else
        self.buttonStyle(.borderedProminent)
        #endif
    }

    /// Secondary action button: Liquid Glass on iOS 26+, bordered elsewhere.
    @ViewBuilder
    func glassActionButton() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.buttonStyle(.glass)
        } else {
            self.buttonStyle(.bordered)
        }
        #else
        self.buttonStyle(.bordered)
        #endif
    }
}

/// Ambient background the glass refracts. A mesh gradient reads much better
/// under Liquid Glass than a flat fill.
struct GlassBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        MeshGradient(
            width: 3,
            height: 3,
            points: [
                [0.0, 0.0], [0.5, 0.0], [1.0, 0.0],
                [0.0, 0.5], [0.55, 0.45], [1.0, 0.5],
                [0.0, 1.0], [0.5, 1.0], [1.0, 1.0]
            ],
            colors: colorScheme == .dark ? [
                Color(red: 0.10, green: 0.13, blue: 0.32),
                Color(red: 0.16, green: 0.10, blue: 0.36),
                Color(red: 0.05, green: 0.16, blue: 0.30),
                Color(red: 0.20, green: 0.12, blue: 0.40),
                Color(red: 0.10, green: 0.22, blue: 0.42),
                Color(red: 0.30, green: 0.12, blue: 0.34),
                Color(red: 0.06, green: 0.10, blue: 0.24),
                Color(red: 0.14, green: 0.16, blue: 0.38),
                Color(red: 0.22, green: 0.10, blue: 0.28)
            ] : [
                Color(red: 0.91, green: 0.94, blue: 1.00),
                Color(red: 0.95, green: 0.91, blue: 1.00),
                Color(red: 0.88, green: 0.95, blue: 1.00),
                Color(red: 0.93, green: 0.88, blue: 0.99),
                Color(red: 0.88, green: 0.93, blue: 1.00),
                Color(red: 1.00, green: 0.91, blue: 0.96),
                Color(red: 0.93, green: 0.96, blue: 1.00),
                Color(red: 0.92, green: 0.92, blue: 1.00),
                Color(red: 0.96, green: 0.91, blue: 0.98)
            ]
        )
        .ignoresSafeArea()
    }
}

extension Color {
    /// Parses the `tintColor` field of AltStore-style sources ("#4A90D9").
    init?(hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6 || value.count == 8,
              let number = UInt64(value, radix: 16) else { return nil }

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
        self.init(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}
