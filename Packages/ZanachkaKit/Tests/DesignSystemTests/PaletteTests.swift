import Foundation
import Testing

@testable import DesignSystem

@Suite struct PaletteTests {
    // MARK: Colour sources

    /// Reads the asset catalog's values so Paper and Leather are checked against what ships.
    static func asset(_ name: String, dark: Bool, high: Bool = false) -> RGB {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/DesignSystem/Colors.xcassets/\(name).colorset/Contents.json")
        let json = try! JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        let entries = json["colors"] as! [[String: Any]]
        func modes(_ e: [String: Any]) -> Set<String> {
            Set((e["appearances"] as? [[String: String]] ?? []).compactMap { $0["value"] })
        }
        var want: Set<String> = []
        if dark { want.insert("dark") }
        if high { want.insert("high") }
        let entry = entries.first { modes($0) == want } ?? entries.first { modes($0) == (dark ? ["dark"] : []) }!
        let c = (entry["color"] as! [String: Any])["components"] as! [String: String]
        func v(_ k: String) -> Double {
            let t = c[k]!
            return t.hasPrefix("0x") ? Double(Int(t.dropFirst(2), radix: 16)!) / 255 : Double(t)!
        }
        return RGB(red: v("red"), green: v("green"), blue: v("blue"))
    }

    static func surface(_ s: Surface, _ p: Palette, high: Bool = false) -> RGB {
        s.override(in: p, highContrast: high) ?? asset(s.rawValue, dark: p.isDark, high: high)
    }

    static func shared(_ name: String, _ p: Palette, high: Bool = false) -> RGB { asset(name, dark: p.isDark, high: high) }

    static func luminance(_ c: RGB) -> Double {
        func lin(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
    }

    static func contrast(_ a: RGB, _ b: RGB) -> Double {
        let (x, y) = (luminance(a), luminance(b))
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    static func mix(_ a: RGB, _ b: RGB, by t: Double) -> RGB {
        RGB(red: a.r + (b.r - a.r) * t, green: a.g + (b.g - a.g) * t, blue: a.b + (b.b - a.b) * t)
    }

    static let families = ["inkEssentials", "inkLifestyle", "inkObligations", "inkGiving", "inkOther"]

    // MARK: Resolution

    @Test func defaultsAreTheOriginalPalettes() throws {
        let defaults = UserDefaults(suiteName: "palette-\(UUID().uuidString)")!
        #expect(Appearance.palette(dark: false, in: defaults) == .paper)
        #expect(Appearance.palette(dark: true, in: defaults) == .leather)
    }

    @Test func storedChoiceResolvesPerMode() {
        let defaults = UserDefaults(suiteName: "palette-\(UUID().uuidString)")!
        defaults.set("white", forKey: Appearance.lightKey)
        defaults.set("black", forKey: Appearance.darkKey)
        #expect(Appearance.palette(dark: false, in: defaults) == .white)
        #expect(Appearance.palette(dark: true, in: defaults) == .black)
    }

    @Test func wrongModeOrJunkFallsBack() {
        let defaults = UserDefaults(suiteName: "palette-\(UUID().uuidString)")!
        defaults.set("black", forKey: Appearance.lightKey)
        defaults.set("nonsense", forKey: Appearance.darkKey)
        #expect(Appearance.palette(dark: false, in: defaults) == .paper)
        #expect(Appearance.palette(dark: true, in: defaults) == .leather)
    }

    @Test func paperAndLeatherKeepTheCatalogValues() {
        for s in Surface.allCases {
            #expect(s.override(in: .paper, highContrast: false) == nil)
            #expect(s.override(in: .leather, highContrast: true) == nil)
        }
    }

    @Test func blackPageIsTrueBlack() {
        #expect(Surface.leather.override(in: .black, highContrast: false) == RGB(red: 0, green: 0, blue: 0))
        #expect(Surface.leatherDeep.override(in: .black, highContrast: true) == RGB(red: 0, green: 0, blue: 0))
    }

    @Test func blackCardsStayVisibleOnThePage() {
        let page = Self.surface(.leather, .black), card = Self.surface(.paper, .black)
        #expect(Self.contrast(card, page) >= 1.1)
    }

    // MARK: Contrast, all four looks

    @Test(arguments: Palette.allCases, [false, true]) func textPairsReach4_5(palette: Palette, high: Bool) {
        let paper = Self.surface(.paper, palette, high: high)
        let accent = Self.shared("accent", palette, high: high)
        let ink = Self.shared("ink", palette)
        let secondary = Self.shared("textSecondary", palette, high: high)
        let onAccent = Self.shared("onAccent", palette)
        #expect(Self.contrast(ink, paper) >= 4.5, "ink/paper \(palette) \(high)")
        #expect(Self.contrast(secondary, paper) >= 4.5, "textSecondary/paper \(palette) \(high)")
        #expect(Self.contrast(onAccent, accent) >= 4.5, "onAccent/accent \(palette)")
        #expect(Self.contrast(paper, accent) >= 4.5, "paper on accent stamp \(palette) \(high)")
        #expect(Self.contrast(paper, Self.mix(ink, paper, by: 0.25)) >= 4.5, "paper on skip stamp \(palette) \(high)")
        let page = Self.surface(.leather, palette, high: high)
        #expect(Self.contrast(secondary, page) >= 4.5, "textSecondary/page \(palette) \(high)")
        #expect(Self.contrast(ink, page) >= 4.5, "ink/page \(palette) \(high)")
    }

    @Test(arguments: Palette.allCases, [false, true]) func categoryInksReach3OnThePage(palette: Palette, high: Bool) {
        let page = Self.surface(.leather, palette, high: high)
        let deep = Self.surface(.leatherDeep, palette, high: high)
        let paper = Self.surface(.paper, palette, high: high)
        for name in Self.families + ["accent", "amber"] {
            let ink = Self.shared(name, palette, high: high)
            #expect(Self.contrast(ink, page) >= 3, "\(name) on page \(palette) \(high)")
            #expect(Self.contrast(ink, deep) >= 3, "\(name) on deep \(palette) \(high)")
            #expect(Self.contrast(ink, paper) >= 3, "\(name) on paper \(palette) \(high)")
        }
    }
}
