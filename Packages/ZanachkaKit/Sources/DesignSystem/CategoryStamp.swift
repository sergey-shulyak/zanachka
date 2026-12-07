import Domain
import SwiftUI

/// A postage stamp for one category: perforated edge, symbol, name and optional amount.
public struct CategoryStamp: View {
    let key: String
    let amount: Money?

    public init(key: String, amount: Money? = nil) {
        self.key = key
        self.amount = amount
    }

    @Environment(\.locale) private var locale

    public var body: some View {
        VStack(spacing: 6) {
            Image(systemName: CategoryStyle.symbol(key))
                .font(.title2)
                .foregroundStyle(CategoryStyle.ink(key))
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(CategoryStyle.ink(key).opacity(0.12), in: .rect(cornerRadius: 10))
            let name = CategoryStyle.name(key)
            // Text breaks a single long word mid-word, so one-word names stay on one line and shrink;
            // the hidden two lines keep every stamp the same height.
            ZStack {
                Text(verbatim: " \n ").hidden().accessibilityHidden(true)
                Text(name)
                    .lineLimit(name.contains(" ") ? 2 : 1)
                    .minimumScaleFactor(0.7)
            }
            .font(.caption.weight(.medium))
            .multilineTextAlignment(.center)
            if let amount {
                Text(amount.formatted(locale: locale))
                    .font(.amount(.subheadline))
                    .monospacedDigit()
                    .fontDesign(.rounded)
                    // Large amounts shrink instead of wrapping, so every stamp keeps one height.
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
            }
        }
        .foregroundStyle(Color.ink)
        .padding(13)
        .frame(minWidth: 96)
        .overlay { StampEdge().inset(by: 6).stroke(Color.accent.opacity(0.3), lineWidth: 0.6) }
        .background {
            StampEdge().fill(.background).shadow(color: .black.opacity(0.12), radius: 6, y: 3)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A rectangle with half-circle perforations cut along every edge.
public struct StampEdge: InsettableShape {
    var inset: CGFloat = 0
    var hole: CGFloat = 3

    public init() {}

    public func inset(by amount: CGFloat) -> StampEdge {
        var s = self
        s.inset += amount
        return s
    }

    public func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: inset, dy: inset)
        guard inset == 0 else { return Path(r) }
        var p = Path()
        let corners = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY)]
        p.move(to: corners[0])
        for i in 0..<4 {
            let a = corners[i], b = corners[(i + 1) % 4]
            let length = hypot(b.x - a.x, b.y - a.y)
            let count = max(1, Int(length / (hole * 3.5)))
            let step = length / CGFloat(count)
            let dx = (b.x - a.x) / length, dy = (b.y - a.y) / length
            let angle = atan2(dy, dx)
            for j in 0..<count {
                let c = CGPoint(x: a.x + dx * step * (CGFloat(j) + 0.5), y: a.y + dy * step * (CGFloat(j) + 0.5))
                p.addLine(to: CGPoint(x: c.x - dx * hole, y: c.y - dy * hole))
                p.addArc(center: c, radius: hole, startAngle: .radians(angle + .pi), endAngle: .radians(angle), clockwise: true)
            }
            p.addLine(to: b)
        }
        p.closeSubpath()
        return p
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
