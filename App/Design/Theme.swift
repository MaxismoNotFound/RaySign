import SwiftUI

/// The accent color the user chose. Views that use `Color.ray` follow it by themselves.
@Observable
final class Theme {
    static let shared = Theme()

    struct Preset: Identifiable {
        let name: LocalizedStringKey
        /// Dark enough for white text on it, and what is saved when the user picks this color.
        let light: String
        let dark: String
        var id: String { light }
    }

    static let presets = [
        Preset(name: "Ray", light: "#C84B00", dark: "#FF8A3D"),
        Preset(name: "Berry", light: "#B8274C", dark: "#FF7A93"),
        Preset(name: "Violet", light: "#7A3FC8", dark: "#B99CFF"),
        Preset(name: "Indigo", light: "#4450C8", dark: "#909DFF"),
        Preset(name: "Blue", light: "#0A62C9", dark: "#5AA7FF"),
        Preset(name: "Teal", light: "#00757A", dark: "#3CC8CC"),
        Preset(name: "Green", light: "#1F7A3A", dark: "#4CD07A"),
        Preset(name: "Graphite", light: "#55565C", dark: "#B5B6BE")
    ]

    /// A preset's `light`, or any other color as "#RRGGBB".
    var accent: String {
        didSet {
            UserDefaults.standard.set(accent, forKey: Preference.accent)
            tintAlerts()
        }
    }

    private init() { accent = UserDefaults.standard.string(forKey: Preference.accent) ?? Self.presets[0].light }

    var color: Color { Self.color(accent) }

    static func color(_ accent: String) -> Color {
        let preset = presets.first { $0.light == accent } ?? (Color(hex: accent) == nil ? presets[0] : nil)
        guard let preset, let light = Color(hex: preset.light), let dark = Color(hex: preset.dark) else { return Color(hex: accent) ?? .orange }
        return Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(dark) : UIColor(light) })
    }

    /// Alerts ignore SwiftUI's tint.
    func tintAlerts() { UIView.appearance(whenContainedInInstancesOf: [UIAlertController.self]).tintColor = UIColor(color) }
}

extension Color {
    /// The accent color. In code instead of the asset catalog, because xtool can't compile asset catalogs.
    static var ray: Color { Theme.shared.color }

    /// The color as "#RRGGBB", without its opacity. Colors outside sRGB move to the nearest one inside.
    var hex: String {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
        UIColor(self).getRed(&red, green: &green, blue: &blue, alpha: nil)
        let parts = [red, green, blue].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", parts[0], parts[1], parts[2])
    }
}
