import SwiftUI
import UIKit

struct CustomizeView: View {
    @AppStorage("glassOn") private var glassOn = true
    @AppStorage("bgStyle") private var style = "system"
    @AppStorage("bgTop") private var top = "#1B8A3A"
    @AppStorage("bgBottom") private var bottom = "#000000"
    @AppStorage("accentHex") private var accent = ""

    var body: some View {
        NavigationStack {
            Form {
                if #available(iOS 26.0, *) {
                    Section { Toggle("Liquid Glass", isOn: $glassOn) }
                }
                Section("Background") {
                    Picker("Style", selection: $style) {
                        Text("System").tag("system")
                        Text("Solid").tag("solid")
                        Text("Gradient").tag("gradient")
                    }
                    .pickerStyle(.segmented)
                    if style != "system" { ColorPicker(style == "solid" ? "Color" : "Top", selection: color($top), supportsOpacity: false) }
                    if style == "gradient" { ColorPicker("Bottom", selection: color($bottom), supportsOpacity: false) }
                }
                Section("Tabs and buttons") {
                    ColorPicker("Accent color", selection: color($accent), supportsOpacity: false)
                    Button("Reset") { style = "system"; accent = ""; glassOn = true }
                }
            }
            .scrollContentBackground(.hidden)
            .background { GlassBackdrop() }
            .navigationTitle("Customize")
        }
    }

    private func color(_ hex: Binding<String>) -> Binding<Color> {
        Binding(get: { Color(hex: hex.wrappedValue) ?? .accentColor }, set: {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            UIColor($0).getRed(&r, green: &g, blue: &b, alpha: &a)
            let v = [r, g, b].map { Int((min(max($0, 0), 1) * 255).rounded()) }
            hex.wrappedValue = String(format: "#%02X%02X%02X", v[0], v[1], v[2])
        })
    }
}
