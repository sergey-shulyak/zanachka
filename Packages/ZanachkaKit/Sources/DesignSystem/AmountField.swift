import Domain
import SwiftUI

/// The point of a sheet: one large centred amount above the other sections, the currency beside it and not editable.
public struct AmountEntry<Header: View, Footer: View>: View {
    private let label: Text
    @Binding private var text: String
    private let currency: String
    private let autofocus: Bool
    private let refocus: Int
    private let header: Header
    private let footer: Footer
    @FocusState private var focus: AmountPart?
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        _ label: Text, text: Binding<String>, currency: String, autofocus: Bool = true, refocus: Int = 0,
        @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer
    ) {
        self.label = label
        _text = text
        self.currency = currency
        self.autofocus = autofocus
        self.refocus = refocus
        self.header = header()
        self.footer = footer()
    }

    public var body: some View {
        let isSum = AmountSum.isSum(text)
        Section {
            VStack(spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Spacer(minLength: 0)
                    Text(verbatim: Money.symbol(currency, locale: locale))
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityHidden(true)
                    ZStack(alignment: .leading) {
                        // The hidden copy sizes the field to its digits so the pair stays centred.
                        ZStack {
                            Text(verbatim: text.isEmpty ? "0" : text).hidden().lineLimit(1).accessibilityHidden(true)
                            TextField(text: $text, prompt: Text(verbatim: "0")) { label }
                                .multilineTextAlignment(.leading)
                                .focused($focus, equals: .amount)
                                #if os(iOS)
                                    .keyboardType(.decimalPad)
                                #endif
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .sumHidden(isSum, axis: .horizontal)
                        if isSum { SumResult(text: text, currency: currency) }
                    }
                    .monospacedDigit()
                    Spacer(minLength: 0)
                }
                .font(.amount(.largeTitle))
                // Past this the symbol and digits would no longer fit one line at their own sizes.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                .accessibilityLabel(isSum ? SumResult.name : label)
                .contentShape(.rect)
                // A sum is typed in its own line only.
                .onTapGesture { focus = isSum ? .sum : .amount }
                SumLine(text: $text, focus: $focus, alignment: .center)
                    .font(.amount(.title3))
                    .sumHidden(!isSum, axis: .vertical)
            }
            .animation(Motion.quick.unless(reduceMotion), value: isSum)
            .modifier(SumKeys(text: $text, shown: focus != nil))
            .modifier(SumFocus(text: $text, focus: $focus))
            .listRowBackground(Color.clear)
        } header: {
            header.foregroundStyle(Color.textSecondary)
        } footer: {
            footer.foregroundStyle(Color.textSecondary)
        }
        .onAppear { if autofocus { focus = AmountSum.isSum(text) ? .sum : .amount } }
        .onChange(of: refocus) { focus = AmountSum.isSum(text) ? .sum : .amount }
    }
}

extension AmountEntry where Header == EmptyView, Footer == EmptyView {
    public init(_ label: Text, text: Binding<String>, currency: String, autofocus: Bool = true, refocus: Int = 0) {
        self.init(label, text: text, currency: currency, autofocus: autofocus, refocus: refocus, header: { EmptyView() }, footer: { EmptyView() })
    }
}

extension AmountEntry where Header == EmptyView {
    public init(
        _ label: Text, text: Binding<String>, currency: String, autofocus: Bool = true, refocus: Int = 0,
        @ViewBuilder footer: () -> Footer
    ) {
        self.init(label, text: text, currency: currency, autofocus: autofocus, refocus: refocus, header: { EmptyView() }, footer: footer)
    }
}

/// A normal form row: label leading, value trailing in the body size, currency (when it is money) after it.
public struct AmountRow: View {
    private let label: Text
    @Binding private var text: String
    private let currency: String?
    @FocusState private var focus: AmountPart?
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ label: Text, text: Binding<String>, currency: String?) {
        self.label = label
        _text = text
        self.currency = currency
    }

    public var body: some View {
        // A row without a currency is a rate, not money.
        let isSum = currency != nil && AmountSum.isSum(text)
        VStack(alignment: .trailing, spacing: 0) {
            LabeledContent {
                HStack(spacing: 4) {
                    ZStack(alignment: .trailing) {
                        TextField(text: $text, prompt: Text(verbatim: "0")) { label }
                            .multilineTextAlignment(.trailing)
                            .focused($focus, equals: .amount)
                            #if os(iOS)
                                .keyboardType(.decimalPad)
                            #endif
                            .opacity(isSum ? 0 : 1)
                            .allowsHitTesting(!isSum)
                            .accessibilityHidden(isSum)
                        if isSum, let currency {
                            SumResult(text: text, currency: currency)
                                .accessibilityLabel(SumResult.name)
                                .contentShape(.rect)
                                .onTapGesture { focus = .sum }
                        }
                    }
                    .monospacedDigit()
                    if let currency {
                        Text(verbatim: Money.symbol(currency, locale: locale))
                            .foregroundStyle(Color.textSecondary)
                            .accessibilityHidden(true)
                    }
                }
                .font(.body)
                .fontDesign(.rounded)
            } label: {
                label
            }
            if currency != nil {
                SumLine(text: $text, focus: $focus, alignment: .trailing)
                    .font(.body)
                    .fontDesign(.rounded)
                    .sumHidden(!isSum, axis: .vertical)
            }
        }
        .animation(Motion.quick.unless(reduceMotion), value: isSum)
        .modifier(SumKeys(text: $text, shown: focus != nil && currency != nil))
        .modifier(SumFocus(text: $text, focus: $focus))
    }
}

/// Where the cursor is: a plain amount is typed in place, a sum in its own line below the result.
private enum AmountPart { case amount, sum }

/// What the sum comes to, in the amount's place; "–" while it can't be saved.
private struct SumResult: View {
    let text: String
    let currency: String
    @Environment(\.locale) private var locale

    static var name: Text { Text("sum.result", tableName: "AmountSum", bundle: .module) }

    var body: some View {
        let minor = Money.parse(text, currency: currency, locale: locale)
        let value = minor.map {
            Money(minor: $0, currency: currency).decimal
                .formatted(.number.precision(.fractionLength(0...Money.fractionDigits(currency))).locale(locale))
        }
        Text(verbatim: value ?? "–")
            .foregroundStyle(value == nil ? Color.textSecondary : Color.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
    }
}

/// The sum being typed: outlined, with the cursor in it, so it reads as the field and the result doesn't.
private struct SumLine: View {
    @Binding var text: String
    let focus: FocusState<AmountPart?>.Binding
    let alignment: TextAlignment

    var body: some View {
        ZStack {
            Text(verbatim: text.isEmpty ? "0" : text).lineLimit(1).hidden().accessibilityHidden(true)
            TextField(text: $text, prompt: Text(verbatim: "")) { Text("sum.field", tableName: "AmountSum", bundle: .module) }
                .multilineTextAlignment(alignment)
                .focused(focus, equals: .sum)
                #if os(iOS)
                    .keyboardType(.decimalPad)
                #endif
        }
        .monospacedDigit()
        .foregroundStyle(Color.ink)
        // Room for the cursor after the last digit.
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accent.opacity(0.08), in: .capsule)
        .overlay(Capsule().strokeBorder(Color.accent, lineWidth: 1.5))
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }
}

/// Moves the cursor between the two fields as the first operator is typed or the last one deleted.
private struct SumFocus: ViewModifier {
    @Binding var text: String
    let focus: FocusState<AmountPart?>.Binding

    func body(content: Content) -> some View {
        content.onChange(of: AmountSum.isSum(text)) { _, isSum in
            if !isSum { text = text.trimmingCharacters(in: .whitespaces) }
            if focus.wrappedValue != nil { focus.wrappedValue = isSum ? .sum : .amount }
        }
    }
}

extension View {
    /// Both fields stay in the tree, so the keyboard stays up while the cursor moves between them.
    fileprivate func sumHidden(_ hidden: Bool, axis: Axis) -> some View {
        frame(width: hidden && axis == .horizontal ? 0 : nil, height: hidden && axis == .vertical ? 0 : nil)
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .accessibilityHidden(hidden)
    }
}

/// +, −, × and ÷ above the number keyboard, which has none.
private struct SumKeys: ViewModifier {
    @Binding var text: String
    /// Only the focused field's keys: every field on a form would add its own row.
    let shown: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
            content.toolbar {
                if shown {
                    // One item with its own circles: the system joins separate keyboard items into one capsule.
                    ToolbarItem(placement: .keyboard) {
                        GlassEffectContainer(spacing: 0) {
                            HStack(spacing: 16) {
                                ForEach(AmountSum.Operator.allCases, id: \.self) { key($0) }
                            }
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
            }
        #else
            content
        #endif
    }

    private func key(_ op: AmountSum.Operator) -> some View {
        Button { text = AmountSum.appending(op, to: text) } label: {
            Image(systemName: op.symbolName)
                .font(.title3.weight(.medium))
                .foregroundStyle(Color.accent)
                .frame(width: 48, height: 48)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(Text(op.name))
    }
}

extension AmountSum.Operator {
    var symbolName: String {
        switch self {
        case .add: "plus"
        case .subtract: "minus"
        case .multiply: "multiply"
        case .divide: "divide"
        }
    }

    var name: String {
        switch self {
        case .add: String(localized: "sum.add", table: "AmountSum", bundle: .module)
        case .subtract: String(localized: "sum.subtract", table: "AmountSum", bundle: .module)
        case .multiply: String(localized: "sum.multiply", table: "AmountSum", bundle: .module)
        case .divide: String(localized: "sum.divide", table: "AmountSum", bundle: .module)
        }
    }
}
