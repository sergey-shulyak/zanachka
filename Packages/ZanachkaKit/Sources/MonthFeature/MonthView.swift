import Charts
import DesignSystem
import Domain
import Store
import SwiftUI

public struct MonthView: View {
    @Bindable var model: MonthModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var action: RowAction?
    /// The lobe tapped on the rosette; the centre follows it.
    @State private var lobe: String?
    /// The legend chip tapped; its fins stay lit and the centre shows its total.
    @State private var group: CategoryFamily?
    /// The month whose rosette last drew in; a switch plays it again, scrolling back to the header does not.
    @State private var drawnMonth: MonthKey?
    /// The header page under the finger; the month follows it once the page settles.
    @State private var page: MonthKey?
    /// The list's full width, kept here so the header's pages keep their size when its row is rebuilt.
    @State private var rowWidth: CGFloat = 0
    @Namespace private var categories
    /// The list's side margin, read from a card row; full-width sections align to it.
    @State private var sectionMargin = ListMarginReader.margin
    /// False on another tab or under a pushed page, so the rosette's sync loop stops there.
    @State private var onScreen = false
    /// How far the list is pulled past its top.
    @Environment(\.features) private var features
    @State private var pull: CGFloat = 0
    /// Released past the trigger: the wind-up holds and the growth follows the bounce until the spin takes over.
    @State private var launched = false
    /// A finger is on the list: only then does overscroll count as a pull, not the bounce of a fling to the top.
    @State private var dragging = false
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(DisplayCurrency.key) private var storedCurrency = DisplayCurrency.uah.rawValue
    @Environment(\.locale) private var locale
    /// False on the onboarding sample, where nothing is added.

    /// The zoom's namespace when the app's stack builds the pushed category page itself.
    private var zoom: Namespace.ID?

    public init(model: MonthModel, zoom: Namespace.ID? = nil) {
        self.model = model
        self.zoom = zoom
    }

    private var currency: DisplayCurrency { DisplayCurrency(stored: storedCurrency) }

    public var body: some View {
        WalletList {
            if let o = model.overview {
                WalletSection {
                    MonthHeader(
                        months: model.pageMonths, shown: model.month, pages: model.pages, page: $page, selection: $lobe, group: $group,
                        currency: currency, rate: model.rate(currency, for: model.month),
                        width: rowWidth, drawnMonth: drawnMonth, sync: rosetteSync,
                        syncProgress: model.syncProgress,
                        pull: canPull || launched ? pull : 0, launched: launched, onPull: canPull ? { Task { await model.pullToSync() } } : nil,
                        onDraw: { drawnMonth = $0 },
                        go: { month in Task { await model.show(month) } }
                    )
                    // The row, not the list: on wide screens the row is narrower, and the pager must centre in it.
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                    .listRowBackground(Color.clear)
                } header: {
                    UpdateNote(
                        synced: model.hasBank == false ? nil : model.lastSynced, progress: model.syncProgress, pull: canPull || launched ? pull : 0,
                        side: MonthHeader.side(for: rowWidth)
                    )
                    .padding(.horizontal, sectionMargin)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    if o.hasUncounted {
                        // Without a bank Month has no pull; Savings' pull loads the rates.
                        Text(model.hasBank == false ? "month.uncounted.manual" : "month.uncounted", bundle: #bundle)
                            .padding(.horizontal, sectionMargin)
                    }
                }
                // Full width so the neighbouring months peek in from the screen edges.
                .fullWidthSection()
                #if os(iOS)
                    .listSectionMargins(.top, 0)
                #endif
                .environment(\.defaultMinListHeaderHeight, 0)
                if let status {
                    Section { status }
                }
                ForEach(model.vanished) { payment in
                    Section {
                        VanishedCard(payment: payment) {
                            Task { await model.removeVanished(payment.id) }
                        } keep: {
                            Task { await model.keepVanished(payment.id) }
                        }
                    }
                }
                if !model.conflicts.isEmpty {
                    WalletSection {
                        ForEach(model.conflicts) { conflict in
                            ConflictRow(conflict: conflict) { option in
                                Task { await model.resolve(conflict, with: option) }
                            }
                        }
                    } header: {
                        Text("conflict.title", bundle: #bundle)
                    }
                }
                let recap = features.contains(.upcoming) ? o.recap : o.recap.filter { $0.id != "due" }
                if !recap.isEmpty {
                    Section {
                        RecapView(
                            items: recap, notes: model.recapNotes, canAsk: model.hasIntelligence, asking: model.summarizing,
                            ask: model.summarize)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                    }
                }
                // Stays while an action can be undone, so finishing shows its check.
                if !o.review.isEmpty || !model.reviewed.isEmpty {
                    WalletSection {
                        ReviewCardStack(
                            items: o.review, suggestions: model.suggestions, last: model.reviewed.last,
                            choose: { key, id in await model.sort(key, for: id) },
                            later: { await model.later($0) },
                            undo: { Task { await model.undoReview() } },
                            withdraw: { action = .withdraw($0) },
                            invest: { action = .invest($0) },
                            always: { await model.alwaysPut($0, in: $1) },
                            create: { await model.addCategory($0) })
                        .padding(.horizontal, sectionMargin)
                        .listRowSeparator(.hidden)
                    } header: {
                        if !o.review.isEmpty {
                            Text("month.review.count \(o.review.count)", bundle: #bundle).padding(.leading, sectionMargin)
                        }
                    }
                    // Full width so card shadows and the fly-off aren't cut at the row edge.
                    .fullWidthSection()
                }
                if !o.categories.isEmpty {
                    WalletSection {
                        TopCategories(categories: o.categories, namespace: zoom ?? categories, currency: currency, rate: model.rate(currency, for: model.month))
                            .listRowBackground(marginReader)
                    } header: {
                        Text("month.categoriesHeader", bundle: #bundle)
                    }
                    WalletSection { HistoryChart(history: o.history) } header: { Text("month.history", bundle: #bundle) }
                } else {
                    // Budgets, rules and custom categories live behind it, so it stays before any spending.
                    Section {
                        DetailLink(value: CategoriesRoute()) { Text("month.categories", bundle: #bundle) }
                            .listRowBackground(marginReader)
                    }
                }
                if o.days.isEmpty {
                    Section { EngravedNote { emptyNote(for: o.month) } }
                } else {
                    // The latest few; the full day list is one push away.
                    WalletSection {
                        ForEach(o.latest) { PaymentRow(row: $0, model: model, action: $action, showsDay: true) }
                        // The count sits before the chevron, as in Settings.
                        DetailLink(value: PaymentsRoute()) {
                            LabeledContent {
                                Text(o.paymentCount, format: .number)
                            } label: {
                                Text("month.payments.all", bundle: #bundle)
                            }
                        }
                        .listRowBackground(marginReader)
                    } header: {
                        Text("month.payments.latest", bundle: #bundle)
                    }
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        #if os(iOS)
            .listStyle(.insetGrouped)
        #endif
        .coordinateSpace(.named(ListMarginReader.space))
        .navigationTitle(Text(model.month.date, format: .dateTime.month(.wide).year()))
        #if os(iOS)
            // Inline, so the title menu's chevron shows: swiping the rosette is not the only way to change month.
            .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbarTitleMenu {
            ForEach(model.months, id: \.self) { month in
                Button { Task { await model.show(month) } } label: {
                    Text(month.date, format: .dateTime.month(.wide).year())
                }
                .accessibilityAddTraits(month == model.month ? .isSelected : [])
            }
        }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task { await model.reload() }
        .task { await model.followChanges() }
        // After a currency switch or a swipe, only the missing month-end rates are fetched; sums are not recomputed.
        .task(id: "\(storedCurrency)|\(model.month)|\(model.pages.count)") { await model.loadRates(for: currency) }
        .monthDestinations(model: model, namespace: zoom ?? categories)
        .paymentActions($action, model: model)
        .onChange(of: model.month, initial: true) {
            lobe = nil
            group = nil
            page = model.month
        }
        .sensoryFeedback(.selection, trigger: model.month)
        .onScrollGeometryChange(for: CGFloat.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { _, new in
            let next = dragging || launched ? new : 0
            if pull != next { pull = next }
            if launched, next == 0, model.syncProgress != nil { launched = false }
        }
        // Letting go past the threshold starts the sync; the rosette's spin takes over from the pull.
        .onScrollPhaseChange { old, new in
            dragging = new == .interacting
            if old == .interacting, new != .interacting, canPull, pull >= MonthHeader.trigger {
                launched = true
                Task {
                    await model.pullToSync()
                    // Lets the started sync report itself.
                    await Task.yield()
                    if model.syncProgress == nil {
                        withAnimation(Motion.quick.unless(reduceMotion)) { launched = false }
                    } else if pull == 0 {
                        launched = false
                    }
                }
            }
        }
        .onChange(of: model.syncProgress == nil) { _, idle in
            if idle { launched = false } else { lobe = nil; group = nil }
        }
    }

    /// A card row's background that reports the list's side margin; the header row has none to read.
    private var marginReader: some View {
        Color.paper.overlay(ListMarginReader { sectionMargin = $0 })
    }

    /// Before the oldest month with payments: a pull loads it, or the bank has nothing older.
    @ViewBuilder private func emptyNote(for month: MonthKey) -> some View {
        let monthName = month.interval(in: .current).start.formatted(.dateTime.month(.wide).locale(locale))
        if model.pullLoadsOlder {
            Text("month.empty.pullOlder \(monthName)", bundle: #bundle)
        } else if model.showsOlderMonth, model.nothingOlder {
            Text("month.empty.nothingOlder", bundle: #bundle)
        } else {
            Text(model.hasBank == false ? "month.empty.manual" : "month.empty", bundle: #bundle)
        }
    }

    /// No pull without a bank, or while a sync runs.
    var canPull: Bool { model.hasBank != false && model.syncProgress == nil }

    /// Locking removes Month from the tree, so `onScreen` covers it too.
    var rosetteSync: RosetteSync {
        guard model.syncProgress != nil else { return .none }
        return onScreen && scenePhase == .active ? .turning : .held
    }

    /// A failure pill under the rosette; progress and the last update are the note above it.
    var status: AnyView? {
        if model.saveFailed {
            return AnyView(Label { Text("save.failed", bundle: #bundle) } icon: { Image(systemName: "exclamationmark.triangle") }
                .foregroundStyle(Color.amber))
        }
        if model.syncFailed {
            return AnyView(Label { Text("month.sync.failed", bundle: #bundle) } icon: { Image(systemName: "exclamationmark.triangle") }
                .foregroundStyle(Color.amber))
        }
        return nil
    }
}

/// Empty states drawn like a banknote's engraved frame; the text stays the content.
struct EngravedNote<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        content
            .font(.body.italic())
            .foregroundStyle(Color.ink.opacity(0.85))
            .multilineTextAlignment(.center)
            .padding(.vertical, 20)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity)
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accent.opacity(0.45), lineWidth: 0.6)
                RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accent.opacity(0.3), lineWidth: 0.6).padding(3)
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
    }
}

extension MonthOverview {
    /// Overview's latest payments, newest first.
    var latest: [Row] { Array(days.lazy.flatMap(\.rows).prefix(5)) }
    var paymentCount: Int { days.reduce(0) { $0 + $1.rows.count } }
}

extension MonthKey {
    var date: Date { DateComponents(calendar: .current, year: year, month: month, day: 1).date! }
}

/// The rosette as a horizontal pager, one month per page, oldest first; the months beside peek in at the edges, faint.
/// The centre stays put while the pages slide under its glass, and shows the shown month.
struct MonthHeader: View {
    let months: [MonthKey]
    let shown: MonthKey
    let pages: [MonthKey: MonthPage]
    @Binding var page: MonthKey?
    @Binding var selection: String?
    @Binding var group: CategoryFamily?
    /// The totals in the centre are shown in this currency at `rate`; percentages stay as computed.
    var currency: DisplayCurrency = .uah
    var rate: Double?
    /// The header row's width.
    var width: CGFloat
    var drawnMonth: MonthKey?
    var sync: RosetteSync = .none
    /// Set while a sync runs; the centre shows its eased percent instead of the total.
    var syncProgress: SyncProgress?
    var syncPercent: Int? { syncProgress?.percent }
    /// The pull distance in points: the rosette grows with it, the card says whether it is far enough.
    var pull: CGFloat = 0
    var launched = false
    /// VoiceOver's way to sync; nil when there is nothing to sync.
    var onPull: (() -> Void)?
    var onDraw: (MonthKey) -> Void = { _ in }
    /// A page settled, or VoiceOver asked for another month.
    var go: (MonthKey) -> Void = { _ in }
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    /// The narrowest strip a neighbour peeks through, and how far its partial rosette reaches past it.
    nonisolated static let peek: CGFloat = 28
    nonisolated static let reveal: CGFloat = 10

    var side: CGFloat { Self.side(for: width) }
    nonisolated static func side(for width: CGFloat) -> CGFloat { max(0, min(400, width - 2 * peek)) }
    var inset: CGFloat { max(0, (width - side) / 2) }
    var rosette: RosetteGeometry { pages[shown]?.rosette ?? Self.blank }
    var lobe: RosetteGeometry.Lobe? { rosette.lobes.first { $0.key == selection } }
    var groupTotal: RosetteGeometry.FamilyTotal? { group.flatMap { rosette.total(of: $0) } }
    /// How far the list is pulled before letting go syncs.
    nonisolated static let trigger: CGFloat = 90
    var ready: Bool { pull >= Self.trigger }
    /// The rosette winds back up to 20 degrees as the pull nears the trigger, against the sync spin; letting go spins it forward.
    var pullTurn: Double { reduceMotion ? 0 : -20 * (launched ? 1 : Double(min(pull, Self.trigger) / Self.trigger)) }
    static let blank = RosetteGeometry(categories: [])

    var body: some View {
        // At accessibility sizes the total would cover the rosette, so it moves under it.
        let stack = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(ZStackLayout())
        VStack(spacing: 8) {
            stack {
                pager
                    .scaleEffect(reduceMotion ? 1 : 1 + 0.12 * min(pull, Self.trigger) / Self.trigger)
                    .animation(Motion.quick.unless(reduceMotion), value: pull == 0)
                centre
            }
            if currency != .uah {
                Text(rate == nil ? "currency.note.none" : "currency.note.rate", bundle: #bundle)
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
            }
            if !rosette.lobes.isEmpty { RosetteLegend(rosette, selection: $group) }
        }
        // A fin and a group are one choice: the latest tap wins.
        .onChange(of: selection) { if selection != nil { group = nil } }
        .onChange(of: group) { if group != nil { selection = nil } }
        .sensoryFeedback(.impact(weight: .medium, intensity: 1), trigger: ready) { _, new in new }
        .sensoryFeedback(.impact(weight: .light, intensity: 0.6), trigger: ready) { old, _ in old }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 0))
    }

    private var pager: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(months, id: \.self) { month in pageView(month) }
            }
            .scrollTargetLayout()
        }
        .scrollIndicators(.hidden)
        // The fin symbols sit just outside the square; clipping to it shaved the top one.
        .scrollClipDisabled()
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollPosition(id: $page, anchor: .center)
        .contentMargins(.horizontal, inset, for: .scrollContent)
        // The margins land a frame after the first scroll, and a new width keeps the old offset; either leaves the
        // month off-centre, so scroll back to it.
        .onScrollGeometryChange(for: CGSize.self) { CGSize(width: $0.containerSize.width, height: $0.contentInsets.leading) } action: { old, new in
            guard old != new, let target = page else { return }
            page = nil
            Task { page = target }
        }
        // Month's content switches once the page comes to rest, not while it slides.
        .onScrollPhaseChange { _, phase in
            if phase == .idle, let page, page != shown { go(page) }
        }
        .frame(height: side)
        .animation(Motion.quick.unless(reduceMotion), value: shown)
    }

    /// The shown month is live; the others are faint, cached drawings that grow in as they slide to the middle.
    private func pageView(_ month: MonthKey) -> some View {
        let geometry = pages[month]?.rosette ?? Self.blank
        let isShown = month == shown
        let side = side
        return ZStack {
            if isShown {
                RosetteView(geometry, selection: $selection, highlight: group, drawsIn: drawnMonth != month, sync: sync, pullTurn: pullTurn, onDraw: { onDraw(month) })
                    .opacity(geometry.lobes.isEmpty ? 0.35 : 1)
                    // While syncing the centre speaks for the rosette: "Syncing, 40%".
                    .accessibilityHidden(geometry.lobes.isEmpty || syncPercent != nil)
                    .transition(.opacity)
            } else {
                RosetteView(geometry, drawsIn: false)
                    .opacity(0.3)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .animation(Motion.quick, value: isShown)
        .frame(width: side, height: side)
        // A neighbour shrinks to 60% and leans in, so part of it shows in the strip at the edge.
        .visualEffect { content, proxy in
            let v = Self.position(proxy.frame(in: .scrollView(axis: .horizontal)), visible: side)
            return content
                .scaleEffect(1 - 0.4 * abs(v))
                .offset(x: -v * (Self.reveal + 0.2 * side))
        }
        .overlay { names(month) }
    }

    /// The month's name at the top of the strip it peeks through, clear of the faint neighbour; trailing for the
    /// previous month, leading for the next.
    private func names(_ month: MonthKey) -> some View {
        let side = side
        // Short names fit the strip at full caption size: "Oct", "жовт.".
        let name = Text(month.date, format: .dateTime.month(.abbreviated))
            .font(.caption2.weight(.medium))
            .foregroundStyle(Color.ink.opacity(0.85))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .frame(width: max(0, inset + Self.reveal - 4))
        return ZStack {
            name.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .visualEffect { content, proxy in
                    let v = Self.position(proxy.frame(in: .scrollView(axis: .horizontal)), visible: side)
                    return content.opacity(min(1, max(0, -2 * v - 1))).offset(x: -v * Self.reveal)
                }
            name.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .visualEffect { content, proxy in
                    let v = Self.position(proxy.frame(in: .scrollView(axis: .horizontal)), visible: side)
                    return content.opacity(min(1, max(0, 2 * v - 1))).offset(x: -v * Self.reveal)
                }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// A page's place in the pager: 0 in the middle, -1 one page to the left, 1 one to the right.
    /// `visible` is the strip between the content margins, where the scroll view's coordinate space starts.
    nonisolated static func position(_ frame: CGRect, visible: CGFloat) -> CGFloat {
        guard frame.width > 0 else { return 0 }
        return min(1, max(-1, (frame.midX - visible / 2) / frame.width))
    }

    private func step(_ delta: Int) {
        guard let i = months.firstIndex(of: shown), months.indices.contains(i + delta) else { return }
        go(months[i + delta])
    }

    /// The month's total, or the tapped lobe's category; tapping it goes back to the total.
    private var centre: some View {
        let spent = pages[shown]?.spentMinor ?? 0
        return VStack(spacing: 4) {
            if let groupTotal {
                Text(groupTotal.family.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(groupTotal.family.ink)
            } else if let lobe {
                Label { Text(CategoryStyle.name(lobe.key)) } icon: { Image(systemName: CategoryStyle.symbol(lobe.key)) }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(CategoryStyle.ink(lobe.key))
            } else {
                Text("month.spent", bundle: #bundle)
                    .font(.subheadline)
                    .foregroundStyle(Color.ink.opacity(0.85))
            }
            let amount = groupTotal?.spentMinor ?? lobe?.spentMinor ?? spent
            let shownAmount = currency.money(amount, rate: rate)
            Text(shownAmount.formatted(locale: locale))
                .contentTransition(.numericText(value: Double(shownAmount.minor)))
                .font(.amount())
                .monospacedDigit()
                .fontDesign(.rounded)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .foregroundStyle(Color.ink)
            Group {
                if let groupTotal {
                    Text(groupTotal.shareText(locale: locale))
                } else if let lobe {
                    Text(lobe.shareText(locale: locale))
                    Text(lobe.deltaText(locale: locale))
                } else if let income = rosette.incomeText(locale: locale) {
                    Text(income).foregroundStyle((rosette.incomeShare ?? 0) > 1 ? Color.amber : Color.ink.opacity(0.85))
                }
            }
            .font(.footnote)
            // A plain colour: hierarchical styles turn vibrant on glass and fall below AA.
            .foregroundStyle(Color.ink.opacity(0.85))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        // Glass so the rosette refracts through the total; an agreed exception to glass on navigation only.
        .glassEffect(.regular, in: .rect(cornerRadius: 18))
        .contentShape(.rect(cornerRadius: 18))
        .onTapGesture { selection = nil; group = nil }
        // With no lobe picked, taps and swipes reach the pages under the label.
        .allowsHitTesting(selection != nil || group != nil)
        .animation(Motion.quick.unless(reduceMotion), value: selection)
        .animation(Motion.quick.unless(reduceMotion), value: group)
        .animation(Motion.value.unless(reduceMotion), value: currency.money(spent, rate: rate).minor)
        .accessibilityElement(children: .combine)
        // Stays in place across months, so VoiceOver keeps its focus while adjusting.
        .accessibilityValue(Text(shown.date, format: .dateTime.month(.wide).year()))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
        .accessibilityActions {
            if let onPull {
                Button(action: onPull) { Text("month.sync", bundle: #bundle) }
            }
            if shown != months.first {
                Button { step(-1) } label: { Text("month.previous", bundle: #bundle) }
            }
            if shown != months.last {
                Button { step(1) } label: { Text("month.next", bundle: #bundle) }
            }
        }
    }
}

/// A clear row background that reports how far the list's rows sit from its edge.
struct ListMarginReader: View {
    let read: (CGFloat) -> Void
    nonisolated static let margin: CGFloat = 16
    nonisolated static let space = "list"

    var body: some View {
        Color.clear.onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.space)).minX } action: { read($0) }
    }
}

/// A Month page by its route; nil is every payment of the month, Overview's detail in regular width.
public struct MonthDestination: View {
    let route: AnyHashable?
    let model: MonthModel
    let namespace: Namespace.ID

    public init(route: AnyHashable?, model: MonthModel, namespace: Namespace.ID) {
        self.route = route
        self.model = model
        self.namespace = namespace
    }

    /// The route of the page shown with no route.
    public static var allPayments: AnyHashable { PaymentsRoute() }

    public var body: some View {
        switch route?.base {
        case is CategoriesRoute: CategoriesView(model: model, namespace: namespace)
        case is CustomCategoriesRoute: CustomCategoriesView(model: model)
        case is RulesRoute: RulesView(model: model)
        case let category as CategoryRoute: CategoryView(key: category.key, model: model).modifier(CategoryZoom(key: category.key, namespace: namespace))
        default: PaymentsView(model: model)
        }
    }
}

/// The zoom needs its source row in the same stack, which only compact width has.
struct CategoryZoom: ViewModifier {
    let key: String
    let namespace: Namespace.ID
    @Environment(\.horizontalSizeClass) private var sizeClass

    func body(content: Content) -> some View {
        #if os(iOS)
            if sizeClass == .compact {
                content.navigationTransition(.zoom(sourceID: key, in: namespace))
            } else {
                content
            }
        #else
            content
        #endif
    }
}

public struct CategoryRoute: Hashable {
    let key: String

    public init(key: String) {
        self.key = key
    }
}

extension View {
    /// The pages Month pushes, also registered by the sidebar's category tabs and the detail column.
    public func monthDestinations(model: MonthModel, namespace: Namespace.ID) -> some View {
        navigationDestination(for: CategoriesRoute.self) { MonthDestination(route: $0, model: model, namespace: namespace) }
            .navigationDestination(for: CustomCategoriesRoute.self) { MonthDestination(route: $0, model: model, namespace: namespace) }
            .navigationDestination(for: RulesRoute.self) { MonthDestination(route: $0, model: model, namespace: namespace) }
            .navigationDestination(for: PaymentsRoute.self) { MonthDestination(route: $0, model: model, namespace: namespace) }
            .navigationDestination(for: CategoryRoute.self) { MonthDestination(route: $0, model: model, namespace: namespace) }
    }

    /// A section that spans the list's full width; its content applies the list margin itself.
    func fullWidthSection() -> some View {
        #if os(iOS)
            listSectionSeparator(.hidden).listSectionMargins(.horizontal, 0)
        #else
            listSectionSeparator(.hidden)
        #endif
    }
}

struct HistoryChart: View {
    let history: [MonthOverview.MonthTotal]
    @Environment(\.locale) private var locale

    var body: some View {
        Chart(history) { m in
            let current = m.month == history.last?.month
            BarMark(
                x: .value(Text("month.title", bundle: #bundle), m.month.date, unit: .month),
                y: .value(Text("month.spent", bundle: #bundle), Double(m.spentMinor) / 100))
            .foregroundStyle(current ? Color.accent.opacity(0.4) : Color.accent.opacity(0.75))
            .annotation(position: .top, spacing: 2) {
                if current { Text("month.soFar", bundle: #bundle).font(.caption2).foregroundStyle(Color.textSecondary) }
            }
        }
        .chartXAxis { AxisMarks(values: .stride(by: .month)) { AxisValueLabel(format: .dateTime.month(.abbreviated)) } }
        .chartYAxis {
            AxisMarks { value in
                AxisGridLine()
                AxisValueLabel {
                    if let v = value.as(Double.self) {
                        Text(v, format: .currency(code: "UAH").notation(.compactName).precision(.fractionLength(0)).locale(locale))
                    }
                }
            }
        }
        .accessibilityChartDescriptor(HistoryDescriptor(key: nil, history: history, locale: locale))
        .frame(height: 140)
    }
}

public struct DayRow: View {
    let row: MonthOverview.Row
    /// Adds the day before the category, where rows of several days share a section.
    var showsDay = false
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(row: MonthOverview.Row, showsDay: Bool = false) {
        self.row = row
        self.showsDay = showsDay
    }

    public var body: some View {
        // At accessibility sizes the amount and the day move under the name, so no word breaks mid-letter.
        let tall = typeSize.isAccessibilitySize
        HStack(alignment: tall ? .top : .center, spacing: 12) {
            Image(systemName: symbol)
                .foregroundStyle(ink)
                .frame(minWidth: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title).foregroundStyle(Color.ink)
                let details = tall ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2)) : AnyLayout(HStackLayout(spacing: 4))
                details {
                    if showsDay {
                        Text(row.occurredAt, format: .dateTime.day().month(.abbreviated))
                        if !tall { Text(verbatim: "·").accessibilityHidden(true) }
                    }
                    subtitle
                }
                .font(.footnote)
                .foregroundStyle(Color.textSecondary)
                if tall { amountText }
            }
            if !tall {
                Spacer(minLength: 8)
                amountText
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    var amountText: some View {
        Text(amount)
            .monospacedDigit()
            .fontDesign(.rounded)
            .foregroundStyle(row.amountMinor > 0 ? Color.accent : Color.ink)
    }

    var amount: String { Self.amountText(row, locale: locale) }

    /// Callers outside the view tree pass their own locale; a `DayRow` built there has only the default one.
    static func amountText(_ row: MonthOverview.Row, locale: Locale) -> String {
        let text = Money(minor: abs(row.amountMinor), currency: row.currency).formatted(locale: locale)
        return row.amountMinor > 0 ? "+\(text)" : text
    }

    var ink: Color {
        row.kind == .expense ? row.categoryKey.map(CategoryStyle.ink) ?? .accent : .accent
    }

    var symbol: String {
        switch row.kind {
        case .transfer where row.investmentID != nil: "chart.line.uptrend.xyaxis"
        case .transfer: "arrow.left.arrow.right"
        case .exchange: "dollarsign.arrow.circlepath"
        default: row.categoryKey.map(CategoryStyle.symbol) ?? "questionmark.circle"
        }
    }

    @ViewBuilder var subtitle: some View {
        switch row.kind {
        case .transfer where row.isManual: Text("row.transfer", bundle: #bundle)
        case .transfer where row.debtID != nil: Text("row.repayment", bundle: #bundle)
        case .transfer where row.loanDebtID != nil: Text("row.loan", bundle: #bundle)
        case .transfer where row.investmentID != nil: Text("row.investment", bundle: #bundle)
        case .transfer where row.holdingID != nil: Text("row.withdrawal", bundle: #bundle)
        case .transfer: Text("row.transfer", bundle: #bundle)
        case .exchange: Text("row.exchange", bundle: #bundle)
        default:
            if let key = row.categoryKey {
                HStack(spacing: 4) {
                    Text(CategoryStyle.name(key))
                    if row.isManual {
                        Image(systemName: "hand.raised")
                            .accessibilityLabel(Text("row.manual", bundle: #bundle))
                    }
                }
            } else if row.kind == .income {
                Text("row.income", bundle: #bundle)
            } else {
                Text("row.unsorted", bundle: #bundle)
            }
        }
    }
}

#Preview("Month") {
    NavigationStack {
        MonthView(model: MonthModel(store: try! .sample()))
    }
}

#Preview("Month, uk, largest text") {
    NavigationStack {
        MonthView(model: MonthModel(store: try! .sample()))
    }
    .environment(\.locale, Locale(identifier: "uk"))
    .dynamicTypeSize(.accessibility5)
}

#Preview("Latest payments, uk, largest text") {
    let overview = try? Store.sample().monthOverview(MonthKey(Date(), calendar: .current))
    List {
        WalletSection {
            ForEach(overview?.latest ?? []) { DayRow(row: $0, showsDay: true) }
            Text("month.payments.all", bundle: #bundle).badge(overview?.paymentCount ?? 0)
        } header: {
            Text("month.payments.latest", bundle: #bundle)
        }
    }
    .environment(\.locale, Locale(identifier: "uk"))
    .dynamicTypeSize(.accessibility5)
}

#Preview("Header, syncing") {
    @Previewable @State var lobe: String?
    let page = MonthPage(
        rosette: RosetteGeometry(
            categories: [("groceries", 1_200_00, 0), ("rent", 800_00, 0), ("eatingOut", 400_00, 0), ("subscriptions", 300_00, 0), ("other", 90_00, 0)],
            spentMinor: 2_790_00, incomeMinor: 4_500_00),
        spentMinor: 2_790_00)
    let month = MonthKey(year: 2026, month: 12)
    List {
        MonthHeader(
            months: [month.shifted(-1), month], shown: month, pages: [month: page], page: .constant(month), selection: $lobe, group: .constant(nil),
            width: 402, sync: .turning, syncProgress: SyncProgress(stage: .recent, overallDone: 2, overallTotal: 5))
    }
}

/// Small text above the rosette. The first line says when the data was updated (while pulling, or when it is older than
/// yesterday); the second line follows a pull and then the running sync. Only the amber stale line takes room (one line).
struct UpdateNote: View {
    let synced: Date?
    let progress: SyncProgress?
    let pull: CGFloat
    /// The rosette's square: it grows while pulled, so the note clears the larger square.
    var side: CGFloat = 0
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .footnote) private var line: CGFloat = 18
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        let old = synced.map { !Calendar.current.isDateInToday($0) && !Calendar.current.isDateInYesterday($0) } ?? false
        let pulling = pull > 2
        let ready = pull >= MonthHeader.trigger
        let growth = reduceMotion ? 0 : 0.06 * side * min(pull, MonthHeader.trigger) / MonthHeader.trigger
        // The reserved height must not change with the pull: the list measures the pull from it, so a change feeds back.
        let lines = Self.lineCount(synced: synced, progress: progress, restingStale: old)
        let reserved = lines > 0 ? CGFloat(lines) * line + 8 : 0
        VStack(spacing: 2) {
            if let synced, progress != nil ? textSize <= .xLarge || old : pulling || old {
                Text("month.updated \(Self.day(synced)) \(synced.formatted(date: .omitted, time: .shortened))", bundle: #bundle)
                    .foregroundStyle(old ? Color.amber : Color.textSecondary)
            }
            if let progress {
                SyncPercent(progress) { percent in
                    Group { Self.progressLines(progress, percent: (Double(percent ?? progress.percent) / 100).formatted(.percent.locale(locale))) }
                        .monospacedDigit()
                }
            } else if pulling {
                Text(ready ? "month.pull.ready" : "month.pull.more", bundle: #bundle)
            }
        }
        .font(.footnote)
        // Taller text would reach under the bar's buttons.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .textCase(nil)
        .multilineTextAlignment(.center)
        .foregroundStyle(Color.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 8)
        // Lifted, not padded: the note is the list's header, so a size change on every pull frame would re-measure it mid-drag.
        .offset(y: -growth)
        .frame(maxWidth: .infinity, alignment: .bottom)
        .frame(height: reserved, alignment: .bottom)
        .animation(Motion.quick.unless(reduceMotion), value: reserved)
        .animation(.default, value: pulling)
        .animation(.default, value: ready)
        .animation(.default, value: progress == nil)
        .accessibilityElement(children: .combine)
        .accessibilityValue(Text(verbatim: progress.map { (Double($0.percent) / 100).formatted(.percent) } ?? ""))
    }

    static func lineCount(synced: Date?, progress: SyncProgress?, restingStale: Bool) -> Int {
        let resting = restingStale ? 1 : 0
        // Two lines fit above the rosette. Room added as a sync starts would shove the list while it springs back.
        guard case .history = progress?.stage else { return resting }
        return max(resting, synced == nil ? 0 : 1)
    }

    /// "yesterday" for today and yesterday, else "Oct 2".
    static func day(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) || cal.isDateInYesterday(date) {
            return date.formatted(.relative(presentation: .named))
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }

    @ViewBuilder static func progressLines(_ p: SyncProgress, percent: String) -> some View {
        switch p.stage {
        case .starting, .recent:
            Text("month.syncing \(percent)", bundle: #bundle)
        case .history(let month):
            let name = month.interval(in: .current).start.formatted(.dateTime.month(.wide))
            Text("month.syncing.history \(name) \(percent)", bundle: #bundle)
            Text("month.syncing.history.note", bundle: #bundle)
        case .older(let month):
            let name = month.interval(in: .current).start.formatted(.dateTime.month(.wide))
            Text("month.syncing.older \(name) \(percent)", bundle: #bundle)
        }
    }
}

extension MonthOverview.Row {
    /// Entries typed without a description show their category, or "transfer".
    var title: String {
        if !description.isEmpty { return description }
        if kind == .transfer { return String(localized: "entry.kind.transfer", bundle: .module) }
        return categoryKey.map(CategoryStyle.name) ?? ""
    }
}
