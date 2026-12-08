import SwiftUI

/// The page and card surfaces: Paper and Leather are the wallet's own, White and Black the plain alternatives.
public enum Palette: String, CaseIterable, Sendable {
    case paper, white, leather, black

    public static let lightChoices: [Palette] = [.paper, .white]
    public static let darkChoices: [Palette] = [.leather, .black]

    public var isDark: Bool { self == .leather || self == .black }
}

public struct RGB: Equatable, Sendable {
    public let r: Double, g: Double, b: Double

    public init(red: Double, green: Double, blue: Double) { (r, g, b) = (red, green, blue) }

    public init(_ hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }
}

/// The surfaces a palette can change; every other colour is the same in all four looks.
public enum Surface: String, CaseIterable, Sendable {
    case paper, leather, leatherDeep

    /// nil for Paper and Leather, which keep the asset catalog's values (normal and Increase Contrast).
    public func override(in palette: Palette, highContrast: Bool) -> RGB? {
        switch (palette, self) {
        case (.white, .paper): RGB(highContrast ? 0xE5E5EA : 0xF2F2F7)
        case (.white, .leather), (.white, .leatherDeep): RGB(0xFFFFFF)
        case (.black, .paper): RGB(highContrast ? 0x2C2C2E : 0x1C1C1E)
        case (.black, .leather), (.black, .leatherDeep): RGB(0x000000)
        default: nil
        }
    }
}

/// The chosen palettes, kept in the App Group so the widgets follow the app.
public enum Appearance {
    public static let lightKey = "zanachka.palette.light"
    public static let darkKey = "zanachka.palette.dark"
    static let suite = "group.dev.void-echo.zanachka"

    public static var defaults: UserDefaults { UserDefaults(suiteName: suite) ?? .standard }

    /// A stored value of the wrong mode counts as unset.
    public static func palette(dark: Bool, in defaults: UserDefaults = Appearance.defaults) -> Palette {
        let stored = defaults.string(forKey: dark ? darkKey : lightKey).flatMap(Palette.init(rawValue:))
        if let stored, stored.isDark == dark { return stored }
        return dark ? .leather : .paper
    }
}

extension Color {
    /// Follows the light/dark mode and the stored palette; Paper and Leather read the asset catalog.
    static func surface(_ surface: Surface) -> Color {
        #if canImport(UIKit)
            Color(uiColor: UIColor { traits in
                let palette = Appearance.palette(dark: traits.userInterfaceStyle == .dark)
                if let rgb = surface.override(in: palette, highContrast: traits.accessibilityContrast == .high) {
                    return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
                }
                return UIColor(named: surface.rawValue, in: .module, compatibleWith: traits) ?? .clear
            })
        #else
            Color(surface.rawValue, bundle: .module)
        #endif
    }
}
