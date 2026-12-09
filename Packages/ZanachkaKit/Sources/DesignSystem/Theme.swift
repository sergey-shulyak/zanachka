import Domain
import SwiftUI

extension Color {
    public static var paper: Color { .surface(.paper) }
    public static let leaf = Color("leaf", bundle: .module)
    public static let accent = Color("accent", bundle: .module)
    /// Swipe action fill: the light accent in both modes, since the system draws its labels white;
    /// the dark accent under white measures 2.2:1, this one 6.1:1.
    public static let actionFill = Color(red: 0x1B / 255, green: 0x70 / 255, blue: 0x43 / 255)
    public static let ink = Color("ink", bundle: .module)
    public static let amber = Color("amber", bundle: .module)
    /// Label on the accent: white on the light accent, dark ink on the light dark-mode accent (white is 2.2:1 there).
    public static let onAccent = Color("onAccent", bundle: .module)
    /// Secondary text in a warm brown: the system grey falls below AA on tan.
    public static let textSecondary = Color("textSecondary", bundle: .module)
}

extension ShapeStyle where Self == LinearGradient {
    /// The wallet's leather behind every page, lighter at the top as on the icon; content sits on paper.
    public static var leather: LinearGradient {
        LinearGradient(colors: [Color.surface(.leather), Color.surface(.leatherDeep)], startPoint: .top, endPoint: .bottom)
    }
}

/// A list on the wallet: leather behind, rows on paper; a row that sets its own background keeps it.
public struct WalletList<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        List { content.listRowBackground(Color.paper) }
            .scrollContentBackground(.hidden)
            .background(.leather)
    }
}

/// `WalletList` for forms.
public struct WalletForm<Content: View>: View {
    private let content: Content

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    public var body: some View {
        Form { content.listRowBackground(Color.paper) }
            .scrollContentBackground(.hidden)
            .background(.leather)
    }
}

/// A section whose header and footer use `textSecondary`: the system grey falls below AA on leather.
/// Styled per section, as a list-wide style would also take the tint from buttons in rows.
public struct WalletSection<Content: View, Header: View, Footer: View>: View {
    private let content: Content
    private let header: Header
    private let footer: Footer

    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.content = content()
        self.header = header()
        self.footer = footer()
    }

    public var body: some View {
        Section {
            content
        } header: {
            header.foregroundStyle(Color.textSecondary)
        } footer: {
            footer.foregroundStyle(Color.textSecondary)
        }
    }
}

extension WalletSection where Footer == EmptyView {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension WalletSection where Header == EmptyView {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.init(content: content, header: { EmptyView() }, footer: footer)
    }
}

extension View {
    /// Menu pickers clip their value at accessibility sizes; a pushed list has room for it.
    @ViewBuilder public func pickerStyle(navigationLinkAt typeSize: DynamicTypeSize) -> some View {
        #if os(iOS)
            if typeSize.isAccessibilitySize {
                pickerStyle(.navigationLink)
            } else {
                pickerStyle(.automatic)
            }
        #else
            self
        #endif
    }

    /// Large titles truncate at accessibility sizes, so the title goes inline there.
    public func inlineTitleAtAccessibilitySizes() -> some View {
        modifier(InlineTitleAtAccessibilitySizes())
    }
}

private struct InlineTitleAtAccessibilitySizes: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        #if os(iOS)
            content.navigationBarTitleDisplayMode(typeSize.isAccessibilitySize ? .inline : .automatic)
        #else
            content
        #endif
    }
}

extension Font {
    /// SF Rounded for large amounts, matching row amounts; scales with Dynamic Type.
    public static func amount(_ style: Font.TextStyle = .largeTitle) -> Font {
        .system(style, design: .rounded).weight(.semibold)
    }
}

extension Money {
    public static func uah(_ minor: Int) -> Money { Money(minor: minor, currency: "UAH") }
}

/// Category keys mapped to names and symbols: built-in ones from the catalog, the user's as typed.
/// A user's category deleted on another device shows as Other, where its rows go.
public enum CategoryStyle {
    public static func name(_ key: String) -> String {
        if CustomCategories.isCustom(key) { return CustomCategories.shared.info(key)?.name ?? name("other") }
        if let family = CategoryFamily(widgetKey: key) { return family.name }
        return String(localized: String.LocalizationValue("category." + key), bundle: .module)
    }

    public static func symbol(_ key: String) -> String {
        if CustomCategories.isCustom(key) { return CustomCategories.shared.info(key)?.symbol ?? "square.grid.2x2.fill" }
        return symbols[key] ?? "square.grid.2x2.fill"
    }

    /// Spending categories to pick from: built-in, then the user's, then Other.
    public static var expenseKeys: [String] {
        BuiltInCategory.expense.filter { $0 != "other" } + CustomCategories.shared.all.map(\.key) + ["other"]
    }

    /// Every category to pick from, income last.
    public static var allKeys: [String] { expenseKeys + BuiltInCategory.income }

    /// Symbols offered for a new category.
    public static let customSymbols = [
        "cup.and.saucer.fill", "wineglass.fill", "birthday.cake.fill", "carrot.fill", "fuelpump.fill", "car.fill",
        "bicycle", "airplane", "bed.double.fill", "house.fill", "wrench.and.screwdriver.fill", "hammer.fill",
        "leaf.fill", "tree.fill", "pawprint.fill", "figure.and.child.holdinghands", "stroller.fill", "graduationcap.fill",
        "book.fill", "gamecontroller.fill", "music.note", "film.fill", "camera.fill", "desktopcomputer",
        "iphone", "tshirt.fill", "bag.fill", "gift.fill", "heart.fill", "cross.case.fill",
        "pills.fill", "dumbbell.fill", "scissors", "sparkles", "building.2.fill", "star.fill",
    ]

    /// The family's engraving ink; income and unknown keys keep the accent, so spending never reads as income.
    public static func ink(_ key: String) -> Color {
        CategoryFamily(key: key)?.ink ?? .accent
    }

    static let symbols: [String: String] = [
        "rent": "house.fill", "utilities": "bolt.fill", "groceries": "cart.fill", "eatingOut": "fork.knife",
        "transport": "tram.fill", "household": "sofa.fill", "personalCare": "comb.fill", "shopping": "bag.fill",
        "installments": "calendar.badge.clock", "clothing": "tshirt.fill", "health": "cross.case.fill",
        "sport": "figure.run", "entertainment": "theatermasks.fill", "hobbies": "paintpalette.fill",
        "subscriptions": "repeat", "pets": "pawprint.fill", "gifts": "gift.fill", "charity": "heart.fill",
        "taxes": "building.columns.fill", "other": "square.grid.2x2.fill", "salary": "banknote.fill",
        "businessIncome": "briefcase.fill", "otherIncome": "arrow.down.circle.fill",
    ]
}

/// What a spending category is for; one muted ink each, shared by the rosette, stamps and rows.
public enum CategoryFamily: String, CaseIterable, Sendable {
    case essentials, lifestyle, obligations, giving, other

    public init?(key: String) {
        if CustomCategories.isCustom(key) {
            self = CustomCategories.shared.info(key).flatMap { CategoryFamily(rawValue: $0.family) } ?? .other
            return
        }
        if let family = CategoryFamily(widgetKey: key) {
            self = family
            return
        }
        guard let family = Self.families[key] else {
            if BuiltInCategory.income.contains(key) { return nil }
            self = .other
            return
        }
        self = family
    }

    /// "family.<raw value>": the widgets' stand-in for the user's categories, whose names stay out of the snapshot.
    init?(widgetKey key: String) {
        guard key.hasPrefix("family."), let family = CategoryFamily(rawValue: String(key.dropFirst(7))) else { return nil }
        self = family
    }

    public var ink: Color {
        switch self {
        case .essentials: Color("inkEssentials", bundle: .module)
        case .lifestyle: Color("inkLifestyle", bundle: .module)
        case .obligations: Color("inkObligations", bundle: .module)
        case .giving: Color("inkGiving", bundle: .module)
        case .other: Color("inkOther", bundle: .module)
        }
    }

    public var name: String {
        String(localized: String.LocalizationValue("family." + rawValue), bundle: .module)
    }

    static let families: [String: CategoryFamily] = [
        "rent": .essentials, "utilities": .essentials, "groceries": .essentials, "transport": .essentials,
        "health": .essentials, "household": .essentials, "pets": .essentials,
        "eatingOut": .lifestyle, "personalCare": .lifestyle, "shopping": .lifestyle, "clothing": .lifestyle,
        "sport": .lifestyle, "entertainment": .lifestyle, "hobbies": .lifestyle,
        "installments": .obligations, "subscriptions": .obligations, "taxes": .obligations,
        "gifts": .giving, "charity": .giving, "other": .other,
    ]
}

/// An editor's Cancel: asks before throwing typed changes away. Pair it with `interactiveDismissDisabled(isDirty)`.
public struct DiscardButton: View {
    let isDirty: Bool
    let discard: () -> Void
    @State private var asking = false

    public init(isDirty: Bool, discard: @escaping () -> Void) {
        self.isDirty = isDirty
        self.discard = discard
    }

    public var body: some View {
        Button(role: .cancel) { if isDirty { asking = true } else { discard() } }
            .confirmationDialog(Text("discard.title", bundle: #bundle), isPresented: $asking, titleVisibility: .visible) {
                Button(role: .destructive) { discard() } label: { Text("discard.confirm", bundle: #bundle) }
            }
    }
}

/// Text that wraps only between words; a word wider than the line shrinks instead of breaking or hyphenating.
public struct WholeWords: View {
    let words: [String]

    public init(_ text: String) {
        words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    public var body: some View {
        WordFlow {
            ForEach(words.indices, id: \.self) { i in
                Text(verbatim: words[i]).lineLimit(1).minimumScaleFactor(0.4)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: words.joined(separator: " ")))
    }
}

/// Lays words out in lines, a space apart, leading-aligned on a shared baseline.
private struct WordFlow: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let lines = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: lines.map(\.width).max() ?? 0, height: lines.reduce(0) { $0 + $1.height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for line in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for item in line.items {
                subviews[item.index].place(
                    at: CGPoint(x: x, y: y + line.baseline - item.baseline), proposal: ProposedViewSize(item.size))
                x += item.size.width + line.gap
            }
            y += line.height
        }
    }

    private struct Item {
        let index: Int
        let size: CGSize
        let baseline: CGFloat
    }

    private struct Line {
        var items: [Item] = []
        var width: CGFloat = 0
        var baseline: CGFloat = 0
        var descent: CGFloat = 0
        var gap: CGFloat = 0
        var height: CGFloat { baseline + descent }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Line] {
        var lines: [Line] = []
        var line = Line()
        for index in subviews.indices {
            let ideal = subviews[index].sizeThatFits(.unspecified)
            // A space is about a quarter of the line height.
            let gap = (ideal.height * 0.25).rounded()
            let size = ideal.width > width ? subviews[index].sizeThatFits(ProposedViewSize(width: width, height: ideal.height)) : ideal
            let baseline = subviews[index].dimensions(in: ProposedViewSize(size))[VerticalAlignment.lastTextBaseline]
            if !line.items.isEmpty, line.width + gap + size.width > width {
                lines.append(line)
                line = Line()
            }
            line.width += (line.items.isEmpty ? 0 : gap) + size.width
            line.gap = gap
            line.baseline = max(line.baseline, baseline)
            line.descent = max(line.descent, size.height - baseline)
            line.items.append(Item(index: index, size: size, baseline: baseline))
        }
        if !line.items.isEmpty { lines.append(line) }
        return lines
    }
}

private struct PaperElevation<S: Shape>: ViewModifier {
    let shape: S
    let fill: AnyShapeStyle
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content.background {
            if scheme == .dark {
                // Ink is light in dark mode, so a light shadow would glow: lift the paper and edge-light it instead.
                shape.fill(fill)
                    .overlay(shape.fill(Color.white.opacity(0.05)))
                    .overlay(shape.stroke(Color.white.opacity(contrast == .increased ? 0.2 : 0.08), lineWidth: 1)
                        .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.25))))
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
            } else {
                shape.fill(fill).shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            }
        }
    }
}

extension View {
    /// Paper surface lifted off the page: soft shadow in light mode, lighter tone with a top-edge highlight in dark mode.
    public func paperElevation<S: Shape>(_ shape: S, fill: some ShapeStyle = Color.paper) -> some View {
        modifier(PaperElevation(shape: shape, fill: AnyShapeStyle(fill)))
    }
}
