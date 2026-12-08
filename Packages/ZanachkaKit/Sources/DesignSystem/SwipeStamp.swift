import SwiftUI

/// A round postmark-style stamp for swipe targets: accent means confirm, muted ink means set aside.
public struct SwipeStamp: View {
    public enum Tone { case confirm, later }

    let symbol: String
    let tone: Tone
    let title: Text
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(symbol: String, tone: Tone, title: Text) {
        self.symbol = symbol
        self.tone = tone
        self.title = title
    }

    // Ink at 75% over paper, flattened so the stamp is opaque; 70% measured 4.50:1 in light mode.
    var fill: Color { tone == .confirm ? .accent : Color.ink.mix(with: .paper, by: 0.25) }

    public var body: some View {
        CircleFit(minimum: 80, maximum: 120) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 24, weight: .semibold))
                if !typeSize.isAccessibilitySize {
                    title.font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.85)
                }
            }
        }
        .foregroundStyle(Color.paper)
        .background(fill, in: .circle)
        .overlay(Circle().strokeBorder(Color.paper.opacity(0.9), lineWidth: 1.5).padding(3))
        .overlay(Circle().strokeBorder(Color.paper.opacity(0.7), style: StrokeStyle(lineWidth: 1, dash: [1.5, 2.5])).padding(8))
        .overlay(Circle().strokeBorder(fill, lineWidth: 2))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }
}

/// Sizes a circle to hold its content: the content's diagonal plus room for the rings, within the bounds.
struct CircleFit: Layout {
    let minimum: CGFloat
    let maximum: CGFloat
    /// Rings and breathing room on each side.
    let inset: CGFloat = 12

    func side(_ subviews: Subviews) -> CGFloat {
        guard let content = subviews.first else { return minimum }
        let size = content.sizeThatFits(.unspecified)
        return min(maximum, max(minimum, (size.width * size.width + size.height * size.height).squareRoot() + 2 * inset))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let side = side(subviews)
        return CGSize(width: side, height: side)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        // The widest line a circle of this side holds at the content's height, so long names shrink rather than spill.
        let side = bounds.width
        for subview in subviews {
            let height = subview.sizeThatFits(.unspecified).height
            let width = max(0, (side * side - height * height).squareRoot() - 2 * inset)
            subview.place(at: CGPoint(x: bounds.midX, y: bounds.midY), anchor: .center, proposal: ProposedViewSize(width: width, height: height))
        }
    }
}

#Preview {
    HStack(spacing: 12) {
        SwipeStamp(symbol: "cart", tone: .confirm, title: Text("Groceries"))
        SwipeStamp(symbol: "house", tone: .confirm, title: Text("Utilities and housing"))
        SwipeStamp(symbol: "clock", tone: .later, title: Text("Later"))
    }
    .padding()
    .background(Color.leaf)
}
