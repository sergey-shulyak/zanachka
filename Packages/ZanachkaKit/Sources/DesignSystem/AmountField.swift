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
    @FocusState private var focused: Bool
    @Environment(\.locale) private var locale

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
        Section {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Spacer(minLength: 0)
                Text(verbatim: Money.symbol(currency, locale: locale))
                    .foregroundStyle(Color.textSecondary)
                    .accessibilityHidden(true)
                // The hidden copy sizes the field to its digits so the pair stays centred.
                ZStack {
                    Text(verbatim: text.isEmpty ? "0" : text).hidden().lineLimit(1).accessibilityHidden(true)
                    TextField(text: $text, prompt: Text(verbatim: "0")) { label }
                        .multilineTextAlignment(.leading)
                        .focused($focused)
                        #if os(iOS)
                            .keyboardType(.decimalPad)
                        #endif
                }
                .monospacedDigit()
                .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
            }
            .font(.amount(.largeTitle))
            // Past this the symbol and digits would no longer fit one line at their own sizes.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(label)
            .listRowBackground(Color.clear)
        } header: {
            header.foregroundStyle(Color.textSecondary)
        } footer: {
            footer.foregroundStyle(Color.textSecondary)
        }
        .onAppear { if autofocus { focused = true } }
        .onChange(of: refocus) { focused = true }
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
    @Environment(\.locale) private var locale

    public init(_ label: Text, text: Binding<String>, currency: String?) {
        self.label = label
        _text = text
        self.currency = currency
    }

    public var body: some View {
        LabeledContent {
            HStack(spacing: 4) {
                TextField(text: $text, prompt: Text(verbatim: "0")) { label }
                    .multilineTextAlignment(.trailing)
                    .font(.body)
                    .fontDesign(.rounded)
                    .monospacedDigit()
                    #if os(iOS)
                        .keyboardType(.decimalPad)
                    #endif
                if let currency {
                    Text(verbatim: Money.symbol(currency, locale: locale))
                        .font(.body)
                        .fontDesign(.rounded)
                        .foregroundStyle(Color.textSecondary)
                        .accessibilityHidden(true)
                }
            }
        } label: {
            label
        }
    }
}
