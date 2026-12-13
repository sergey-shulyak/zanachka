import SwiftUI

/// A glass jar filled to `fill` (0...1); the level rises once on appear or value change, then stays still.
public struct GlassJar: View {
    let fill: Double
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(fill: Double) { self.fill = min(max(fill, 0), 1) }

    public var body: some View {
        let jar = RoundedRectangle(cornerRadius: 14, style: .continuous)
        ZStack(alignment: .bottom) {
            jar.fill(Color.leaf.opacity(0.25))
            JarLevel(fill: shown).fill(Color.accent.gradient)
            jar.strokeBorder(Color.ink.opacity(0.35), lineWidth: 1.5)
            Capsule()
                .fill(Color.ink.opacity(0.35))
                .frame(height: 5)
                .padding(.horizontal, 6)
                .frame(maxHeight: .infinity, alignment: .top)
                .offset(y: -3)
        }
        .clipShape(jar)
        .accessibilityHidden(true)
        .onAppear { settle() }
        .onChange(of: fill) { settle() }
    }

    private func settle() {
        withAnimation(Motion.reveal.unless(reduceMotion)) { shown = fill }
    }
}

private struct JarLevel: Shape {
    var fill: Double
    var animatableData: Double {
        get { fill }
        set { fill = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let h = rect.height * fill
        return Path(CGRect(x: rect.minX, y: rect.maxY - h, width: rect.width, height: h))
    }
}

/// One mark on a calendar day: a filled dot, or a ring when `filled` is false, so marks differ by shape as well as colour.
public struct DayMark: Hashable, Sendable {
    let color: Color
    let filled: Bool

    public init(_ color: Color, filled: Bool = true) {
        self.color = color
        self.filled = filled
    }
}

/// A paper strip of the month's days; marked days carry one dot per mark and, with `onSelect`, can be tapped.
public struct CalendarStrip: View {
    let days: Int
    let today: Int?
    let marks: [Int: [DayMark]]
    let labels: [Int: Text]
    let onSelect: ((Int) -> Void)?
    @ScaledMetric(relativeTo: .footnote) private var cellWidth = 44.0
    @ScaledMetric(relativeTo: .footnote) private var dot = 7.0

    /// `labels` are what VoiceOver reads for a marked day; unmarked days are skipped.
    public init(days: Int, today: Int?, marks: [Int: [DayMark]], labels: [Int: Text] = [:], onSelect: ((Int) -> Void)? = nil) {
        self.days = days
        self.today = today
        self.marks = marks
        self.labels = labels
        self.onSelect = onSelect
    }

    public var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(1...days, id: \.self) { day in
                    if let colors = marks[day], let onSelect {
                        Button { onSelect(day) } label: { cell(day, colors) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(labels[day] ?? Text(day, format: .number))
                    } else {
                        cell(day, marks[day] ?? []).accessibilityHidden(true)
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        // Today's share of the month, so its whole cell is in view on the first and the last day too.
        .defaultScrollAnchor(today.map { UnitPoint(x: Double($0 - 1) / Double(max(days - 1, 1)), y: 0.5) } ?? .leading)
        .background(Color.paper, in: .rect(cornerRadius: 8))
    }

    private func cell(_ day: Int, _ marks: [DayMark]) -> some View {
        VStack(spacing: 6) {
            Text(day, format: .number)
                .font(.footnote.monospacedDigit())
                .fontWeight(day == today ? .bold : .regular)
                .foregroundStyle(day == today ? Color.onAccent : Color.ink)
                .fixedSize()
                .background {
                    if day == today {
                        Capsule().fill(Color.accent).padding(.horizontal, -8).padding(.vertical, -3)
                    }
                }
            HStack(spacing: 2) {
                ForEach(marks.indices, id: \.self) { i in
                    let mark = marks[i]
                    Circle()
                        .fill(mark.filled ? mark.color : .clear)
                        .strokeBorder(mark.color, lineWidth: 1.5)
                        .frame(width: dot, height: dot)
                }
            }
            .frame(height: dot)
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .frame(minWidth: cellWidth, minHeight: cellWidth)
        .contentShape(.rect)
        .overlay(alignment: .trailing) {
            Rectangle().fill(Color.ink.opacity(0.12)).frame(width: 0.5)
        }
    }
}
