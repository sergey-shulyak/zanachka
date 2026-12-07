import DesignSystem
import Domain
import Intelligence
import Store
import SwiftUI

/// The month at a glance as one bubble: up to 4 insights from the app's own numbers, plus an Apple Intelligence
/// headline and reading order on request.
struct RecapView: View {
    let items: [RecapItem]
    let notes: RecapNotes?
    var canAsk = false
    var asking = false
    var ask: () -> Void = {}
    /// What is on screen; trails `notes` so the old words fade out before the new ones reveal.
    @State private var shown: RecapNotes?
    @State private var fading = false
    @State private var revision = 0
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    init(items: [RecapItem], notes: RecapNotes?, canAsk: Bool = false, asking: Bool = false, ask: @escaping () -> Void = {}) {
        self.items = items
        self.notes = notes
        self.canAsk = canAsk
        self.asking = asking
        self.ask = ask
        _shown = State(initialValue: notes)
    }

    /// The model's order first, then the rest as built.
    var ordered: [RecapItem] {
        let ids = shown?.order ?? []
        let first = ids.compactMap { id in items.first { $0.id == id } }
        return first + items.filter { !ids.contains($0.id) }
    }

    /// Paper with a leaf fill: glass stays on the navigation layer and the bubble's button.
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if canAsk { header }
            if let headline = shown?.headline {
                Text(headline)
                    .font(.title3.weight(.semibold))
                    .modifier(Reveal(revision: revision))
                    .opacity(fading ? 0 : 1)
                    .accessibilityHint(Text("recap.ai", bundle: #bundle))
            } else if let direction = shown?.direction {
                // The model's headline was dropped as contradicting the numbers: the app's own line, not marked as written by it.
                fallback(direction)
                    .font(.title3.weight(.semibold))
                    .modifier(Reveal(revision: revision))
                    .opacity(fading ? 0 : 1)
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(ordered) { item in
                    bullet(item).transition(.opacity)
                }
            }
        }
        .foregroundStyle(Color.ink)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(18)
        .background(Color.leaf.opacity(0.45), in: .rect(cornerRadius: 24))
        .background(Color.paper, in: .rect(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.leaf, lineWidth: 1))
        .onChange(of: notes) { _, notes in
            withAnimation(Motion.quick) { fading = true } completion: {
                withAnimation(reduceMotion ? Motion.fade : Motion.value) {
                    shown = notes
                    fading = false
                    revision += 1
                }
            }
        }
    }

    /// One Apple Intelligence mark: on the header once there is a headline, on the button before.
    var header: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            if shown != nil {
                Image(systemName: "apple.intelligence")
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
            }
            Text("recap.title", bundle: #bundle)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.textSecondary)
                .accessibilityAddTraits(.isHeader)
            if !typeSize.isAccessibilitySize { Spacer(minLength: 8) }
            Button(action: ask) {
                Label {
                    if asking {
                        Text("recap.analyzing", bundle: #bundle)
                    } else if shown == nil {
                        Text("recap.insights", bundle: #bundle)
                    } else {
                        Text("recap.refresh", bundle: #bundle)
                    }
                } icon: {
                    Image(systemName: shown == nil ? "apple.intelligence" : "arrow.clockwise")
                }
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accent)
            }
            .buttonStyle(.glass)
            .disabled(asking)
        }
    }

    func fallback(_ direction: RecapDirection) -> Text {
        switch direction {
        case .more: Text("recap.headline.more", bundle: #bundle)
        case .less: Text("recap.headline.less", bundle: #bundle)
        case .usual: Text("recap.headline.usual", bundle: #bundle)
        }
    }

    func bullet(_ item: RecapItem) -> some View {
        let warn = switch item.kind {
        case .budget: true
        case .bills(let due, let left): due > left
        default: false
        }
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: symbol(item.kind))
                .foregroundStyle(warn ? Color.amber : Color.accent)
                .frame(minWidth: 22)
                .fixedSize()
                .accessibilityHidden(true)
            text(item.kind)
                .foregroundStyle(warn ? Color.amber : Color.ink)
        }
        .accessibilityElement(children: .combine)
    }

    func symbol(_ kind: RecapItem.Kind) -> String {
        switch kind {
        case .pace, .total: "speedometer"
        case .kept: "banknote"
        case .above: "arrow.up.right"
        case .below: "arrow.down.right"
        case .due: "calendar"
        case .budget, .budgetPace: "gauge.with.dots.needle.67percent"
        case .drivers: "chart.pie"
        case .bigPurchase: "bag"
        case .newRegular, .regularChanged: "repeat"
        case .bills: "calendar.badge.exclamationmark"
        case .visits: "storefront"
        case .incomeTiming: "clock.arrow.circlepath"
        }
    }

    /// One whole sentence per insight from the String Catalog, no text built from fragments.
    func text(_ kind: RecapItem.Kind) -> Text {
        switch kind {
        case .pace(let minor, let usual):
            switch change(minor, usual) {
            case 0: return Text("recap.pace.same", bundle: #bundle)
            case let p where p > 0: return Text("recap.pace.more \(percent(p))", bundle: #bundle)
            case let p: return Text("recap.pace.less \(percent(-p))", bundle: #bundle)
            }
        case .total(let minor, let usual):
            switch change(minor, usual) {
            case 0: return Text("recap.total.same", bundle: #bundle)
            case let p where p > 0: return Text("recap.total.more \(percent(p))", bundle: #bundle)
            case let p: return Text("recap.total.less \(percent(-p))", bundle: #bundle)
            }
        case .kept(let income, let spent):
            return income >= spent
                ? Text("recap.kept \(percent((income - spent) * 100 / income)) \(money(income - spent))", bundle: #bundle)
                : Text("recap.overspent \(money(spent - income))", bundle: #bundle)
        case .above(let key, let minor, let usual):
            return Text("recap.above \(CategoryStyle.name(key)) \(money(minor)) \(money(usual))", bundle: #bundle)
        case .below(let key, let minor, let usual):
            return Text("recap.below \(CategoryStyle.name(key)) \(money(minor)) \(money(usual))", bundle: #bundle)
        case .due(let count, let minor):
            return Text("recap.due \(count) \(money(minor))", bundle: #bundle)
        case .budget(let key, let minor, let budget, let left):
            let used = percent(minor * 100 / max(budget, 1))
            switch (key.map(CategoryStyle.name), minor > budget, left) {
            case (let name?, true, _): return Text("recap.budget.over \(name) \(money(minor - budget))", bundle: #bundle)
            case (let name?, false, let left?): return Text("recap.budget.near \(left) \(name) \(used)", bundle: #bundle)
            case (let name?, false, nil): return Text("recap.budget.used \(name) \(used)", bundle: #bundle)
            case (nil, true, _): return Text("recap.budget.total.over \(money(minor - budget))", bundle: #bundle)
            case (nil, false, let left?): return Text("recap.budget.total.near \(left) \(used)", bundle: #bundle)
            case (nil, false, nil): return Text("recap.budget.total.used \(used)", bundle: #bundle)
            }
        case .budgetPace(let key, _, _):
            if let key { return Text("recap.budget.pace \(CategoryStyle.name(key))", bundle: #bundle) }
            return Text("recap.budget.total.pace", bundle: #bundle)
        case .drivers(let keys, let more):
            let names = keys.map(CategoryStyle.name).formatted(.list(type: .and).locale(locale))
            return more ? Text("recap.drivers.more \(names)", bundle: #bundle) : Text("recap.drivers.less \(names)", bundle: #bundle)
        case .bigPurchase(let key, let minor, let usual):
            return Text("recap.purchase \(CategoryStyle.name(key)) \(money(minor)) \(money(usual))", bundle: #bundle)
        case .newRegular(let name, _, let minor):
            return Text("recap.regular.new \(name) \(money(minor))", bundle: #bundle)
        case .regularChanged(let name, _, let minor, let before):
            return Text("recap.regular.changed \(name) \(money(minor)) \(money(before))", bundle: #bundle)
        case .bills(let due, let left):
            return due > left
                ? Text("recap.bills.short \(money(due)) \(money(left))", bundle: #bundle)
                : Text("recap.bills.most \(money(due)) \(money(left))", bundle: #bundle)
        case .visits(let name, _, let count, let minor):
            return Text("recap.visits \(name) \(count) \(money(minor))", bundle: #bundle)
        case .incomeTiming(let days, let pending):
            if pending { return Text("recap.income.pending \(days)", bundle: #bundle) }
            return days < 0 ? Text("recap.income.earlier \(-days)", bundle: #bundle) : Text("recap.income.later \(days)", bundle: #bundle)
        }
    }

    /// Whole percent of change against the usual; within 10% counts as the same.
    func change(_ minor: Int, _ usual: Int) -> Int {
        let p = Int((Double(minor - usual) * 100 / Double(max(usual, 1))).rounded())
        return abs(p) < 10 ? 0 : p
    }

    func percent(_ p: Int) -> String { (Double(p) / 100).formatted(.percent.locale(locale)) }

    /// Whole hryvnias: kopecks only slow the reading here.
    func money(_ minor: Int) -> String {
        (Decimal((minor + 50) / 100)).formatted(.currency(code: "UAH").presentation(.narrow).precision(.fractionLength(0)).locale(locale))
    }
}

/// Reveals model text once per new answer; a row scrolled back in starts revealed.
struct Reveal: ViewModifier {
    let revision: Int
    var delay = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let reduceMotion = reduceMotion
        content.keyframeAnimator(initialValue: 1.0, trigger: revision) { content, progress in
            content
                .textRenderer(LineReveal(progress: reduceMotion ? 1 : progress))
                .opacity(reduceMotion ? progress : 1)
        } keyframes: { _ in
            MoveKeyframe(0.0)
            LinearKeyframe(0.0, duration: reduceMotion ? 0 : delay)
            LinearKeyframe(1.0, duration: reduceMotion ? 0.3 : 0.9)
        }
    }
}

/// Lines fade and rise in one after another as progress goes from 0 to 1.
struct LineReveal: TextRenderer {
    var progress: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func draw(layout: Text.Layout, in ctx: inout GraphicsContext) {
        let count = Double(max(layout.count, 1))
        for (index, line) in layout.enumerated() {
            let p = min(max(progress * count - Double(index), 0), 1)
            var c = ctx
            c.opacity = p
            c.translateBy(x: 0, y: (1 - p) * 6)
            c.draw(line)
        }
    }
}


#Preview("Recap, no insights yet") {
    ScrollView {
        RecapView(
            items: recapItems(
                spent: 1_702_713, income: 12_572_915, categories: [("groceries", 831_686), ("health", 289_963)],
                past: [
                    .init(spentMinor: 3_000_000, spentByDayMinor: 2_100_000, categories: ["groceries": 900_000, "health": 58_051]),
                    .init(spentMinor: 2_800_000, spentByDayMinor: 1_900_000, categories: ["groceries": 800_000, "health": 40_000]),
                ],
                day: 5, due: (3, 420_000)),
            notes: nil, canAsk: true)
            .padding()
    }
    .background(.leather)
}

#Preview("Recap, budgets") {
    ScrollView {
        RecapView(
            items: recapItems(
                spent: 2_450_000, income: 0, categories: [("groceries", 720_000), ("eatingOut", 210_000)], past: [], day: 18, due: nil,
                budgets: [
                    BudgetUse(key: nil, spentMinor: 2_450_000, budgetMinor: 3_000_000),
                    BudgetUse(key: "groceries", spentMinor: 720_000, budgetMinor: 800_000),
                    BudgetUse(key: "eatingOut", spentMinor: 210_000, budgetMinor: 300_000),
                ],
                monthDays: 31),
            notes: nil)
            .padding()
    }
    .background(.leather)
}

#Preview("Recap, past month") {
    ScrollView {
        RecapView(
            items: recapItems(
                spent: 3_400_000, income: 3_000_000, categories: [("groceries", 900_000), ("eatingOut", 90_000)],
                past: [
                    .init(spentMinor: 2_900_000, spentByDayMinor: 0, categories: ["groceries": 850_000, "eatingOut": 240_000]),
                    .init(spentMinor: 2_700_000, spentByDayMinor: 0, categories: ["groceries": 800_000, "eatingOut": 260_000]),
                ],
                day: nil, due: nil),
            notes: RecapNotes(headline: "A pricier month than usual", order: ["kept", "total"]),
            canAsk: true)
            .padding()
    }
    .background(.leather)
}
