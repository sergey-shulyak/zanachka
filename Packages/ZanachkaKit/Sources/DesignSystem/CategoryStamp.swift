import Domain
import SwiftUI

/// A round ink stamp for one category: tinted disc, thin ring, symbol and name inside, optional amount below.
public struct CategoryStamp: View {
    let key: String
    let amount: Money?

    public init(key: String, amount: Money? = nil) {
        self.key = key
        self.amount = amount
    }

    @Environment(\.locale) private var locale

    public var body: some View {
        let tint = CategoryStyle.ink(key)
        VStack(spacing: 6) {
            ZStack {
                Circle().fill(tint.opacity(0.12))
                Circle().strokeBorder(tint, lineWidth: 1.2)
                Circle().inset(by: 5).strokeBorder(tint.opacity(0.35), lineWidth: 0.6)
                VStack(spacing: 4) {
                    Image(systemName: CategoryStyle.symbol(key))
                        .font(.title2)
                        .foregroundStyle(tint)
                    // One line scaled to fit the disc; a single long word never breaks mid-word.
                    Text(CategoryStyle.name(key))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Color.ink)
                }
                .padding(.horizontal, 14)
            }
            .aspectRatio(1, contentMode: .fit)
            .frame(minWidth: 80)
            if let amount {
                Text(amount.formatted(locale: locale))
                    .font(.amount(.subheadline))
                    .monospacedDigit()
                    .fontDesign(.rounded)
                    .foregroundStyle(Color.ink)
                    // Large amounts shrink instead of wrapping, so every stamp keeps one height.
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    HStack {
        CategoryStamp(key: "groceries", amount: .uah(1_234_567_800))
        CategoryStamp(key: "eatingOut", amount: .uah(310_000))
    }
    .frame(width: 240)
    .padding()
    .background(Color.leaf)
}

#Preview("Longest names, largest text") {
    // About the width a stamp gets on the narrowest iPhone at accessibility sizes.
    VStack {
        CategoryStamp(key: "entertainment", amount: .uah(1_234_500))
        CategoryStamp(key: "charity", amount: .uah(310_000))
    }
    .frame(width: 284)
    .padding()
    .background(Color.leaf)
    .dynamicTypeSize(.accessibility5)
}
