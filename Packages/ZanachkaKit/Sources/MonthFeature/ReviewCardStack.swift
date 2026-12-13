import DesignSystem
import Domain
import Intelligence
import Store
import SwiftUI

/// Two cards as a stack: tap a likely category, swipe right for the first, swipe left for later.
struct ReviewCardStack: View {
    let items: [MonthOverview.ReviewItem]
    var suggestions: [String: Suggestion] = [:]
    /// The latest Review action, offered for undo until undone or replaced.
    var last: MonthModel.Reviewed?
    let choose: (String, String) async -> Void
    var later: (String) async -> Void = { _ in }
    var undo: () -> Void = {}
    var withdraw: (MonthOverview.Row) -> Void = { _ in }
    var invest: (MonthOverview.Row) -> Void = { _ in }
    /// "Always put X in Y" from the card, once the user chose the same category twice for this merchant.
    var always: (MonthOverview.Row, String) async -> Void = { _, _ in }
    /// "New category" in the picker; nil hides it.
    var create: CreateCategory?

    @State private var leaving: Set<String> = []
    @State private var drag: (id: String, x: CGFloat)?
    /// Whether the current drag is sideways; nil until it moved far enough to tell.
    @State private var sideways: Bool?
    /// Set while a swipe runs and just after, so lifting the finger over a button doesn't also press it.
    @State private var swiping = false
    @State private var width: CGFloat = 400
    @State private var picks = 0
    @State private var picking: MonthOverview.ReviewItem?
    /// Chosen in the picker; its own sheet opens once the picker is gone.
    @State private var withdrawing: MonthOverview.Row?
    @State private var investing: MonthOverview.Row?
    @Environment(\.features) private var features
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    static let threshold: CGFloat = 120

    enum Commit: Equatable {
        case sort(String)
        case always(String)
        case later
    }

    var visible: [MonthOverview.ReviewItem] { items.filter { !leaving.contains($0.id) } }

    var body: some View {
        VStack(spacing: 12) {
            if items.isEmpty {
                Done()
            } else {
                ZStack {
                    ForEach(Array(visible.prefix(2).enumerated()).reversed(), id: \.element.id) { index, item in
                        card(item, top: index == 0)
                    }
                }
                .frame(maxWidth: .infinity)
                // One line for the stack, not per card; only when a model pick is on screen.
                if visible.contains(where: { suggested($0) != nil || suggestions[$0.id] == .withdrawal }) {
                    Text("review.suggested.caveat", bundle: #bundle)
                        .font(.footnote)
                        .foregroundStyle(Color.textSecondary)
                }
            }
            if let last {
                undoRow(last)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .sensoryFeedback(.selection, trigger: picks)
        .sensoryFeedback(.selection, trigger: crossed) { _, new in new }
        .sensoryFeedback(.success, trigger: items.isEmpty) { old, new in !old && new }
        .sheet(item: $picking, onDismiss: {
            if let row = withdrawing {
                withdrawing = nil
                withdraw(row)
            } else if let row = investing {
                investing = nil
                invest(row)
            }
        }) { item in
            CategoryPicker(
                selected: nil, withdraw: { withdrawing = item.row },
                invest: features.contains(.investments) && item.row.kind == .expense && item.row.amountMinor < 0 ? { investing = item.row } : nil, create: create
            ) { key in
                picks += 1
                commit(item, .sort(key))
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(.horizontal, 0)
    }

    /// True while the top card is dragged past the point where letting go commits.
    var crossed: Bool { abs(drag?.x ?? 0) > Self.threshold }

    @ViewBuilder func card(_ item: MonthOverview.ReviewItem, top: Bool) -> some View {
        let x = drag?.id == item.id ? drag?.x ?? 0 : 0
        content(item)
            .overlay { if top { target(item, x: x) } }
            .scaleEffect(top ? 1 : 0.94, anchor: .bottom)
            .offset(x: x, y: top ? 0 : 10)
            .rotationEffect(.degrees(reduceMotion ? 0 : Double(x / 40)))
            .opacity(top ? 1 : 0.7)
            .allowsHitTesting(top)
            .accessibilityHidden(!top)
            .zIndex(top ? 1 : 0)
            .transition(reduceMotion ? .opacity : .identity)
            // Simultaneous, so a swipe that starts on a button still moves the card.
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onChanged { v in
                        if sideways == nil { sideways = abs(v.translation.width) > abs(v.translation.height) }
                        guard sideways == true else { return }
                        swiping = true
                        drag = (item.id, v.translation.width)
                    }
                    .onEnded { v in
                        defer {
                            sideways = nil
                            Task { swiping = false }
                        }
                        guard sideways == true else { return }
                        let x = v.translation.width
                        // A quick flick counts where the finger would have carried the card.
                        let reach = abs(v.predictedEndTranslation.width) > abs(x) ? v.predictedEndTranslation.width : x
                        if reach > Self.threshold, let key = keys(item).first {
                            commit(item, .sort(key), velocity: v.velocity.width)
                        } else if reach < -Self.threshold {
                            commit(item, .later, velocity: v.velocity.width)
                        } else if reduceMotion {
                            drag = nil
                        } else {
                            // Springs back carrying the release speed, with a slight overshoot.
                            let rel = x == 0 ? 0 : -v.velocity.width / x
                            withAnimation(Motion.springBack(velocity: rel)) { drag = nil }
                        }
                    },
                isEnabled: top)
    }

    /// Where letting go will send the card: the first category's stamp on the right, "Later" on the left.
    @ViewBuilder func target(_ item: MonthOverview.ReviewItem, x: CGFloat) -> some View {
        let strength = min(abs(x) / Self.threshold, 1)
        let sign: Double = x > 0 ? 1 : -1
        let stamp: (String, SwipeStamp.Tone, Text)? = if x > 0, let key = keys(item).first {
            (CategoryStyle.symbol(key), .confirm, Text(CategoryStyle.name(key)))
        } else if x < 0 {
            ("clock", .later, Text("review.later", bundle: #bundle))
        } else {
            nil
        }
        if let stamp {
            SwipeStamp(symbol: stamp.0, tone: stamp.1, title: stamp.2)
                .scaleEffect(reduceMotion ? 1 : 0.6 + 0.4 * strength + (crossed ? 0.06 : 0))
                .rotationEffect(.degrees(reduceMotion ? 0 : -8 * sign))
                .opacity(strength)
                .animation(reduceMotion ? nil : .spring(duration: 0.25, bounce: 0.5), value: crossed)
                .offset(x: -12 * sign, y: -10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: sign > 0 ? .topLeading : .topTrailing)
                .accessibilityHidden(true)
        }
    }

    /// The card flies off at the speed it was thrown, then the next rises; with Reduce Motion it crossfades.
    func commit(_ item: MonthOverview.ReviewItem, _ action: Commit, velocity: CGFloat = 0) {
        let leave = {
            withAnimation(reduceMotion ? Motion.fade : Motion.quick) {
                _ = leaving.insert(item.id)
                drag = nil
            }
            Task {
                switch action {
                case .sort(let key): await choose(key, item.id)
                case .always(let key):
                    await always(item.row, key)
                    await choose(key, item.id)
                case .later: await later(item.id)
                }
                leaving.remove(item.id)
            }
        }
        guard !reduceMotion else { return leave() }
        let direction: CGFloat = action == .later ? -1 : 1
        let from = drag?.id == item.id ? drag?.x ?? 0 : 0
        let to = direction * (width + 80)
        // A throw away from the exit, or a tap, still leaves at a brisk pace.
        let rel = max(velocity / (to - from), 2.5)
        withAnimation(Motion.fling(velocity: rel)) { drag = (item.id, to) } completion: { leave() }
    }

    func undoRow(_ last: MonthModel.Reviewed) -> some View {
        HStack {
            Group {
                switch last {
                case .sorted(_, let key): Text("review.sorted \(CategoryStyle.name(key))", bundle: #bundle)
                case .later: Text("review.later.done", bundle: #bundle)
                }
            }
            .font(.subheadline)
            .foregroundStyle(Color.textSecondary)
            Spacer()
            Button { undo() } label: {
                Label { Text("review.undo", bundle: #bundle) } icon: { Image(systemName: "arrow.uturn.backward") }
            }
            .buttonStyle(.bordered)
            .tint(Color.accent)
        }
        .transition(.opacity)
    }

    func content(_ item: MonthOverview.ReviewItem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            hint(item)
            VStack(alignment: .leading, spacing: 4) {
                let header = typeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
                header {
                    Text(item.row.description).font(.title3.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                    if !typeSize.isAccessibilitySize { Spacer() }
                    Text(Money(minor: -item.row.amountMinor, currency: item.row.currency).formatted(locale: locale))
                        .font(.amount(.title2))
                        .monospacedDigit()
                        .fontDesign(.rounded)
                }
                Text(item.row.occurredAt, format: .dateTime.day().month().hour().minute())
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
            }
            choices(item)
            Divider().padding(.horizontal, -20)
            // The same two buttons in the same place on every card.
            row {
                Button { if !swiping { picking = item } } label: { wide(Text("review.other", bundle: #bundle).lineLimit(2).multilineTextAlignment(.center)) }
                    .buttonStyle(.bordered)
                    .tint(Color.accent)
                Button { if !swiping { commit(item, .later) } } label: {
                    // The name alone at accessibility sizes, so the icon can't sit on the text.
                    wide(
                        HStack(spacing: 6) {
                            if !typeSize.isAccessibilitySize { Image(systemName: "clock") }
                            Text("review.later", bundle: #bundle).lineLimit(2).multilineTextAlignment(.center)
                        })
                }
                .buttonStyle(.bordered)
                .tint(.secondary)
            }
        }
        .controlSize(.large)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Color.ink)
        .padding(20)
        .paperElevation(RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.leaf, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: Text("review.later", bundle: #bundle)) { commit(item, .later) }
    }

    /// "← Later" and "Groceries →": which way to swipe; the side the card moves toward brightens.
    func hint(_ item: MonthOverview.ReviewItem) -> some View {
        let x = reduceMotion || drag?.id != item.id ? 0 : drag?.x ?? 0
        let lean = min(abs(x) / Self.threshold, 1)
        let later = HStack(spacing: 4) {
            Image(systemName: "arrow.left")
            Text("review.later", bundle: #bundle)
        }
        .opacity(x < 0 ? 0.6 + 0.4 * lean : 0.6 - 0.4 * lean)
        let pick = keys(item).first.map { key in
            HStack(spacing: 4) {
                Text(CategoryStyle.name(key))
                Image(systemName: "arrow.right")
            }
            .opacity(x > 0 ? 0.6 + 0.4 * lean : 0.6 - 0.4 * lean)
        }
        // When both don't fit on one line, each side gets its own, so no word breaks.
        return ViewThatFits(in: .horizontal) {
            HStack {
                later.fixedSize()
                Spacer()
                pick.fixedSize()
            }
            VStack(spacing: 4) {
                later.frame(maxWidth: .infinity, alignment: .leading)
                pick.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Color.textSecondary)
        .accessibilityHidden(true)
    }

    /// Two buttons of equal width side by side; one per row at accessibility sizes or when their names don't fit.
    @ViewBuilder func row(@ViewBuilder _ content: () -> some View) -> some View {
        let buttons = content()
        if typeSize.isAccessibilitySize {
            VStack(spacing: 10) { buttons }
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 10) { buttons }
            }
        }
    }

    /// Fills its share of the row and stays at least 50 pt tall, so it is easy to hit.
    func wide(_ label: some View) -> some View {
        label.frame(maxWidth: .infinity, minHeight: 36)
    }

    /// The model's pick; the user's own earlier choice for the merchant outranks it.
    func suggested(_ item: MonthOverview.ReviewItem) -> String? {
        guard item.remembered == nil, case .category(let key) = suggestions[item.id] else { return nil }
        return key
    }

    /// The user's earlier choice or the Apple Intelligence pick first, then the likely ones.
    func keys(_ item: MonthOverview.ReviewItem) -> [String] {
        guard let key = suggested(item) else { return item.candidates }
        return Array(([key] + item.candidates.filter { $0 != key }).prefix(3))
    }

    /// Says where the first pick comes from; history candidates alone get no header, so they never read as a pick.
    @ViewBuilder func source(_ item: MonthOverview.ReviewItem) -> some View {
        if item.remembered != nil {
            Label { Text("review.remembered", bundle: #bundle) } icon: { Image(systemName: "arrow.uturn.backward") }
        } else if suggested(item) != nil || suggestions[item.id] == .withdrawal {
            Label { Text("review.suggested.ai", bundle: #bundle) } icon: { Image(systemName: "apple.intelligence") }
        }
    }

    /// The first pick gets a whole row, the other two share the next.
    func choices(_ item: MonthOverview.ReviewItem) -> some View {
        let keys = keys(item)
        let lead = item.remembered ?? suggested(item)
        return VStack(alignment: .leading, spacing: 10) {
            source(item)
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color.textSecondary)
            let ai = item.remembered == nil && suggestions[item.id] == .withdrawal
            // Cash at an ATM or a bank counter needs no model to suggest it.
            if ai || [6010, 6011].contains(item.mcc) {
                Button { if !swiping { withdraw(item.row) } } label: {
                    wide(Label { Text("review.withdrawal", bundle: #bundle) } icon: { Image(systemName: ai ? "apple.intelligence" : "banknote") })
                }
                .buttonStyle(.bordered)
                .tint(Color.accent)
                .accessibilityLabel(ai ? Text("review.withdrawal.ai", bundle: #bundle) : Text("review.withdrawal", bundle: #bundle))
            }
            if let first = keys.first {
                if first == lead {
                    pick(item, first).buttonStyle(.borderedProminent).foregroundStyle(Color.onAccent)
                } else {
                    pick(item, first).buttonStyle(.bordered)
                }
            }
            if keys.count > 1 {
                row {
                    ForEach(keys.dropFirst(), id: \.self) { key in
                        pick(item, key).buttonStyle(.bordered)
                    }
                }
            }
            if item.offersRule, let key = item.remembered {
                Button {
                    guard !swiping else { return }
                    picks += 1
                    commit(item, .always(key))
                } label: {
                    wide(Text("receipt.always \(item.row.description) \(CategoryStyle.name(key))", bundle: #bundle).multilineTextAlignment(.center))
                }
                .buttonStyle(.bordered)
                .tint(Color.accent)
            }
        }
    }

    func pick(_ item: MonthOverview.ReviewItem, _ key: String) -> some View {
        let ai = key == suggested(item)
        return Button {
            guard !swiping else { return }
            picks += 1
            commit(item, .sort(key))
        } label: {
            // Icon and text spelled out: an automatic Label dropped its title in the one-line layout.
            // The icon goes first when the name doesn't fit beside it, then a second line, so a long name never breaks mid-word.
            let name = Text(CategoryStyle.name(key)).multilineTextAlignment(.center)
            wide(
                ViewThatFits(in: .horizontal) {
                    if !typeSize.isAccessibilitySize {
                        HStack(spacing: 6) { Image(systemName: CategoryStyle.symbol(key)); name }.lineLimit(1)
                    }
                    name.lineLimit(1)
                    name.lineLimit(2)
                })
        }
        .tint(Color.accent)
        .accessibilityLabel(
            ai ? Text("review.choose.ai \(CategoryStyle.name(key))", bundle: #bundle)
                : Text("review.choose \(CategoryStyle.name(key))", bundle: #bundle))
    }
}

/// Finishing the queue draws a check on a stamp, once.
private struct Done: View {
    @State private var drawn = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Label {
            Text("review.done", bundle: #bundle)
        } icon: {
            Image(systemName: "checkmark.seal")
                .symbolEffect(.drawOn, isActive: !drawn && !reduceMotion)
        }
        .foregroundStyle(Color.accent)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { drawn = true }
    }
}

struct CategoryPicker: View {
    let selected: String?
    /// Offers "Withdrawal" above the categories; nil hides it.
    var withdraw: (() -> Void)?
    /// Offers "Put into investment" beside it; nil hides it.
    var invest: (() -> Void)?
    /// Offers "New category" below them; the new one is chosen. nil hides it.
    var create: CreateCategory?
    let choose: (String) -> Void
    /// Set when pushed inside the receipt: no stack of its own, and choosing closes the receipt.
    var done: (() -> Void)?
    @State private var creating = false
    @State private var query = ""
    @ScaledMetric(relativeTo: .caption) private var stampWidth = 104.0
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize

    var keys: [String] {
        query.isEmpty ? CategoryStyle.allKeys : CategoryStyle.allKeys.filter { CategoryStyle.name($0).localizedStandardContains(query) }
    }

    var body: some View {
        Group {
                // Stamps can't fit a readable name at accessibility sizes, so it becomes a one-column list.
                if typeSize.isAccessibilitySize {
                    WalletList {
                        if let withdraw {
                            Button {
                                withdraw()
                                finish()
                            } label: {
                                Label { Text("review.withdrawal", bundle: #bundle) } icon: { Image(systemName: "banknote") }
                            }
                            .tint(Color.accent)
                        }
                        if let invest {
                            Button {
                                invest()
                                finish()
                            } label: {
                                Label { Text("month.investment", bundle: #bundle) } icon: { Image(systemName: "chart.line.uptrend.xyaxis") }
                            }
                            .tint(Color.accent)
                        }
                        ForEach(keys, id: \.self) { key in
                            Button {
                                choose(key)
                                finish()
                            } label: {
                                HStack {
                                    Label {
                                        Text(CategoryStyle.name(key)).foregroundStyle(Color.ink)
                                    } icon: {
                                        Image(systemName: CategoryStyle.symbol(key)).foregroundStyle(CategoryStyle.ink(key))
                                    }
                                    Spacer(minLength: 0)
                                    if key == selected {
                                        Image(systemName: "checkmark").foregroundStyle(Color.accent)
                                    }
                                }
                            }
                            .accessibilityAddTraits(key == selected ? .isSelected : [])
                        }
                        if create != nil {
                            Button { creating = true } label: {
                                Label { Text("categories.new", bundle: #bundle) } icon: { Image(systemName: "plus") }
                            }
                            .tint(Color.accent)
                        }
                    }
                } else {
                    ScrollView {
                        if let withdraw {
                            Button {
                                withdraw()
                                finish()
                            } label: {
                                Label { Text("review.withdrawal", bundle: #bundle) } icon: { Image(systemName: "banknote") }
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .tint(Color.accent)
                            .padding([.horizontal, .top])
                        }
                        if let invest {
                            Button {
                                invest()
                                finish()
                            } label: {
                                Label { Text("month.investment", bundle: #bundle) } icon: { Image(systemName: "chart.line.uptrend.xyaxis") }
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .tint(Color.accent)
                            .padding(.horizontal)
                        }
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: stampWidth), spacing: 12)], spacing: 12) {
                            ForEach(keys, id: \.self) { key in
                                Button {
                                    choose(key)
                                    finish()
                                } label: {
                                    CategoryStamp(key: key)
                                        .overlay(alignment: .topTrailing) {
                                            if key == selected {
                                                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.accent).padding(4)
                                            }
                                        }
                                        // The whole grid cell, not just the stamp's ink.
                                        .frame(maxWidth: .infinity)
                                        .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(key == selected ? .isSelected : [])
                            }
                        }
                        .padding()
                        if create != nil {
                            Button { creating = true } label: {
                                Label { Text("categories.new", bundle: #bundle) } icon: { Image(systemName: "plus") }
                                    .frame(maxWidth: .infinity, minHeight: 36)
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .tint(Color.accent)
                            .padding([.horizontal, .bottom])
                        }
                    }
                    .background(.leather)
                }
            }
            .searchable(text: $query)
            .navigationTitle(Text("picker.title", bundle: #bundle))
            .toolbar {
                if done == nil {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { dismiss() } label: { Text("picker.cancel", bundle: #bundle) }
                    }
                }
            }
            .sheet(isPresented: $creating) {
                CategoryEditor(editing: nil) { draft in
                    guard let key = await create?(draft) else { return false }
                    choose(key)
                    finish()
                    return true
                }
            }
            .sheetStack(done == nil)
    }

    func finish() {
        if let done { done() } else { dismiss() }
    }
}

#Preview("Review") {
    let review = try! Store.sample().monthOverview(MonthKey(Date(), calendar: .current)).review
    WalletList {
        ReviewCardStack(items: review, choose: { _, _ in })
    }
}

#Preview("Review, uk, largest text") {
    let review = try! Store.sample().monthOverview(MonthKey(Date(), calendar: .current)).review
    WalletList {
        ReviewCardStack(items: review, choose: { _, _ in })
    }
    .environment(\.locale, Locale(identifier: "uk"))
    .dynamicTypeSize(.accessibility5)
}

#Preview("Review, AI pick and memory") {
    let review = try! Store.sample().monthOverview(MonthKey(Date(), calendar: .current)).review
    var remembered = review.first!
    remembered.remembered = "subscriptions"
    remembered.candidates = ["subscriptions"] + remembered.candidates.filter { $0 != "subscriptions" }.prefix(2)
    remembered.offersRule = true
    return WalletList {
        ReviewCardStack(items: [remembered], choose: { _, _ in })
        ReviewCardStack(items: Array(review.dropFirst().prefix(1)), suggestions: [review[1].id: .category("subscriptions")], choose: { _, _ in })
    }
}

#Preview("Picker from Review") {
    CategoryPicker(selected: nil, withdraw: {}, invest: {}) { _ in }
}
