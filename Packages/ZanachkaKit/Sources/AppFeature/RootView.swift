import BankSync
import DesignSystem
import Domain
import Foundation
import HomeWidgets
import Intelligence
import MonoAPI
import MonthFeature
import OnboardingFeature
import Rates
import SavingsFeature
import SearchFeature
import SettingsFeature
import SQLiteData
import Store
import SwiftUI
import UpcomingFeature

public struct RootView: View {
    @State private var month: MonthModel
    /// Held here because the month model keeps only a weak reference.
    @State private var syncSession: SyncSession
    @State private var upcoming = UpcomingModel(store: Self.store, remindsOfDebts: !Self.usesFixtures)
    @State private var savings = SavingsModel(store: Self.store, refreshRates: Self.savingsRates, chosenCards: { SyncChoice.chosenAccountIDs() })
    @State private var search = SearchModel(store: Self.store)
    @State private var lock = AppLock(defaults: Self.lockDefaults, isAvailable: !Self.usesFixtures)
    @State private var showsSettings = false
    @State private var offersFaceID = false
    @State private var replaceFailed = false
    /// Hides content in the app switcher and until the lock has decided on return.
    @State private var covered = true
    /// The lock screen's tint stays over the content until it fades after unlocking; a tap ends it early.
    @State private var veiled = true
    /// The content's blur, cleared with the tint; Reduce Motion drops it at once and fades only the tint.
    @State private var blurred = true
    /// Bumped as the lock screen starts to clear, for the success haptic.
    @State private var unveils = 0
    /// Bumped on lock: rebuilding the content then closes its sheets and leaves it loaded for the unlock.
    @State private var locks = 0
    static let blurRadius = 14.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("zanachka.onboarded") private var onboarded = false
    @AppStorage(Appearance.lightKey, store: Appearance.defaults) private var lightPalette = Palette.paper
    @AppStorage(Appearance.darkKey, store: Appearance.defaults) private var darkPalette = Palette.leather
    @AppStorage(AppleIntelligence.settingKey) private var usesAppleIntelligence = false
    @AppStorage(WidgetSnapshot.amountsSettingKey) private var widgetAmounts = false
    private var features = FeatureSettings()
    @State private var tab = AppTab.overview
    /// Each tab's pushed pages, so a link from a widget or notification can return to the tab's first page.
    /// In regular width the first one is the detail column's page; typed so the size classes can share it.
    @State private var paths: [AppTab: [AnyHashable]] = [:]
    /// A tab's receipt in regular width: in the inspector, or Search's detail column.
    @State private var receipts: [AppTab: MonthOverview.Row] = [:]
    @Namespace private var detailZoom
    /// The tab's width beside any inspector.
    @State private var pageWidth = CGFloat.infinity
    private let pending = PendingActions.shared
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var sizeClass
    private let extraSettings: (@MainActor (Store) -> AnyView)?

    /// `extraSettings` adds Settings sections only one app target links, e.g. import in internal TestFlight builds.
    public init(extraSettings: (@MainActor (Store) -> AnyView)? = nil) {
        self.extraSettings = extraSettings
        let month = MonthModel(store: Self.store, sync: Self.sync, loadOlder: Self.loadOlder, nothingOlder: UserDefaults.standard.bool(forKey: Self.nothingOlderKey), refreshRates: Self.refreshRates, loadRate: Self.loadRate)
        let session = SyncSession()
        month.reporter = session
        month.synced = { await Self.writeWidgetSnapshot() }
        month.nothingOlderChanged = { UserDefaults.standard.set($0, forKey: Self.nothingOlderKey) }
        _month = State(initialValue: month)
        _syncSession = State(initialValue: session)
    }

    public var body: some View {
        ZStack {
            if Self.opened == nil {
                StoreFailedView()
            } else {
                // The lock screen is the live content blurred past reading, so unlocking only clears it.
                content
                    .id("\(locks)-\(lightPalette.rawValue)-\(darkPalette.rawValue)")
                    // A see-through blur fades into the paper at the safe area, where an opaque one would end in a hard band.
                    .background(Color.paper.ignoresSafeArea().id("\(lightPalette.rawValue)-\(darkPalette.rawValue)"))
                    .blur(radius: blurred ? Self.blurRadius : 0)
                    .allowsHitTesting(!lock.isLocked)
                    .accessibilityHidden(lock.isLocked)
                    .simultaneousGesture(TapGesture().onEnded { endUnveil() }, including: veiled && !lock.isLocked ? .all : .subviews)
                if lock.isLocked || veiled {
                    LockVeil(lock: lock, tinted: veiled)
                }
            }
        }
        #if os(iOS)
            // Sheets and alerts sit above the content, so the same veil also gets a window over them.
            .background { CoverWindow(shown: covered).accessibilityHidden(true) }
        #endif
        #if os(iOS)
            // UIKit tells us before the app switcher captures the app; scenePhase's inactive can arrive too late for it.
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                if !lock.isUnlocking { cover() }
            }
        #endif
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .background:
                cover()
                lock.noteBackground()
            // Our own Face ID prompt also makes the app inactive; the veil already hides the content then.
            case .inactive: if !lock.isUnlocking { cover() }
            case .active:
                lock.lockIfIdle()
                withAnimation(Motion.quick) { covered = false }
                // Apple Intelligence may have finished getting ready while the app was away.
                if usesAppleIntelligence, !month.hasIntelligence { month.useIntelligence(.onDevice()) }
                startSync(phase: phase)
                openPendingEntry(phase: phase)
                Task { await lock.unlockOnForeground() }
            default: break
            }
        }
        // Settings sits outside `content`, so it is closed by hand on lock; else its Face ID switch would unlock the app.
        .sheet(isPresented: Binding(get: { showsSettings && !lock.isLocked }, set: { showsSettings = $0 })) {
            SettingsView(
                faceID: $lock.isEnabled, cloud: Self.usesFixtures ? nil : Self.cloud,
                store: Self.store, extraSections: extraSettings, bankChanged: bankChanged)
        }
        .onChange(of: lock.isLocked, initial: true) { _, locked in
            // Keeps the lock screen up after Face ID until it has cleared.
            if locked {
                var still = Transaction(animation: nil)
                still.disablesAnimations = true
                withTransaction(still) {
                    veiled = true
                    blurred = true
                }
                showsSettings = false
                locks += 1
            }
            startSync(phase: scenePhase)
            openPendingEntry(phase: scenePhase)
        }
        // Clears only once the app-switcher cover has lifted; Face ID leaves the app inactive, which covers it.
        .onChange(of: !lock.isLocked && !covered) { _, opens in
            if opens, veiled { unveil() }
        }
        .sensoryFeedback(.success, trigger: unveils)
        .onChange(of: onboarded) { _, _ in startSync(phase: scenePhase) }
        .onChange(of: pending.addExpense, initial: true) { _, _ in openPendingEntry(phase: scenePhase) }
        .onChange(of: pending.link, initial: true) { _, link in
            guard let link else { return }
            pending.link = nil
            open(link)
        }
        .onChange(of: widgetAmounts) { _, _ in Task { await Self.writeWidgetSnapshot() } }
        .onChange(of: features.shown, initial: true) { old, shown in
            if tab == .upcoming && !shown.contains(.upcoming) || tab == .savings && !shown.contains(.savings) { tab = .overview }
            Task {
                await upcoming.showDebts(shown.contains(.debts))
                await savings.showInvestments(shown.contains(.investments))
                if old.contains(.upcoming) != shown.contains(.upcoming) { await Self.writeWidgetSnapshot() }
            }
        }
        .environment(\.features, features.shown)
        .onOpenURL(perform: open)
        .onChange(of: usesAppleIntelligence, initial: true) { _, on in month.useIntelligence(on ? .onDevice() : nil) }
        .alert(accountChangeTitle, isPresented: accountChangePresented) {
            if Self.cloud.pendingAccountChange == .switchAccounts {
                Button(role: .destructive) {
                    replaceWithICloud()
                } label: {
                    Text("icloud.switch.replace", bundle: #bundle)
                }
            }
            Button(role: .cancel) { Self.cloud.keepLocalData() } label: { Text("icloud.keep", bundle: #bundle) }
        } message: {
            if Self.cloud.pendingAccountChange == .switchAccounts {
                Text("icloud.switch.message", bundle: #bundle)
            } else {
                Text("icloud.signOut.message", bundle: #bundle)
            }
        }
        .alert(Text("icloud.replace.failed.title", bundle: #bundle), isPresented: $replaceFailed) {
            Button { replaceWithICloud() } label: { Text("icloud.replace.retry", bundle: #bundle) }
            Button(role: .cancel) {} label: { Text("icloud.replace.later", bundle: #bundle) }
        } message: {
            Text("icloud.replace.failed.message", bundle: #bundle)
        }
        .alert(Text("faceID.offer.title", bundle: #bundle), isPresented: $offersFaceID) {
            Button { lock.isEnabled = true } label: { Text("faceID.offer.accept", bundle: #bundle) }
            Button(role: .cancel) {} label: { Text("faceID.offer.decline", bundle: #bundle) }
        } message: {
            Text("faceID.offer.message", bundle: #bundle)
        }
    }


    /// The app switcher shows the lock screen's blur; set without animation so the system snapshot already has it.
    private func cover() {
        var still = Transaction(animation: nil)
        still.disablesAnimations = true
        withTransaction(still) {
            covered = true
            veiled = true
            blurred = true
        }
    }

    private func unveil() {
        unveils += 1
        if reduceMotion {
            blurred = false
            withAnimation(Motion.fade) { veiled = false }
        } else {
            withAnimation(Motion.unveil) {
                blurred = false
                veiled = false
            }
        }
    }

    private func endUnveil() {
        var still = Transaction(animation: nil)
        still.disablesAnimations = true
        withTransaction(still) {
            blurred = false
            veiled = false
        }
    }

    /// Bank and iCloud sync start only once the app is open, unlocked and in the foreground.
    private func startSync(phase: ScenePhase) {
        guard SyncGate.allows(phase: phase, isLocked: lock.isLocked, onboarded: onboarded || Self.usesFixtures),
            Self.opened != nil
        else { return }
        Task {
            if Self.usesFixtures {
                month.setBank(true)
            } else {
                await Task.detached { KeychainTokenStore().upgradeAccessibility() }.value
                month.setBank(await Connection.isConnected())
            }
            await Self.cloud.resume()
            await month.refresh(force: false, waitForSync: false)
        }
    }

    /// Widget, Live Activity and notification links pick a tab and show its first page; AppLock still covers the app.
    private func open(_ url: URL) {
        let target: AppTab
        switch url {
        case AppLink.month: target = .overview
        case AppLink.upcoming: target = features.shown.contains(.upcoming) ? .upcoming : .overview
        default: return
        }
        showsSettings = false
        paths[target] = []
        tab = target
    }

    /// Connecting in Settings runs the usual first sync on Overview, where its progress shows; typed entries stay.
    private func bankChanged(_ connected: Bool) {
        month.setBank(connected)
        guard connected else { return }
        showsSettings = false
        tab = .overview
        Task { await month.refresh(force: true, waitForSync: false) }
    }

    /// The Control Center button's sheet opens only once the app is active, unlocked and onboarded.
    private func openPendingEntry(phase: ScenePhase) {
        guard pending.addExpense, SyncGate.allows(phase: phase, isLocked: lock.isLocked, onboarded: onboarded || Self.usesFixtures),
            Self.opened != nil
        else { return }
        pending.addExpense = false
        showsSettings = false
        tab = .overview
        month.entering = true
    }

    @ViewBuilder private var content: some View {
        if onboarded || Self.usesFixtures {
            tabs
        } else {
            OnboardingView(
                enableICloud: Self.usesFixtures ? nil : { try await Self.cloud.setEnabled(true) },
                firstSync: month, store: Self.store
            ) {
                onboarded = true
                offersFaceID = true
            }
        }
    }

    private func replaceWithICloud() {
        Task {
            do { try await Self.cloud.replaceWithICloud() } catch { replaceFailed = true }
            // The replaced data must not stay on the widgets.
            await Self.writeWidgetSnapshot()
        }
    }

    private var accountChangeTitle: Text {
        Self.cloud.pendingAccountChange == .switchAccounts
            ? Text("icloud.switch.title", bundle: #bundle) : Text("icloud.signOut.title", bundle: #bundle)
    }

    private var accountChangePresented: Binding<Bool> {
        // Asked only once unlocked: "Replace" deletes this device's rows.
        Binding(
            get: { Self.cloud.pendingAccountChange != nil && !lock.isLocked },
            set: { if !$0, !lock.isLocked { Self.cloud.keepLocalData() } })
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            Tab(value: AppTab.overview) {
                page(.overview) { MonthView(model: month, zoom: detailZoom) } detail: { MonthDestination(route: $0, model: month, namespace: detailZoom) }
            } label: {
                Label { Text("tab.overview", bundle: #bundle) } icon: { Image(systemName: "chart.pie") }
            }
            if features.shown.contains(.upcoming) {
                Tab(value: AppTab.upcoming) {
                    page(.upcoming) { UpcomingView(model: upcoming, sync: month) } detail: { route in
                        if let route {
                            UpcomingDestination(route: route, model: upcoming)
                        } else {
                            nothingChosen(Text("detail.choosePayment", bundle: #bundle), symbol: "calendar.badge.clock")
                        }
                    }
                } label: {
                    Label { Text("tab.upcoming", bundle: #bundle) } icon: { Image(systemName: "calendar.badge.clock") }
                }
            }
            if features.shown.contains(.savings) {
                Tab(value: AppTab.savings) {
                    page(.savings) { SavingsView(model: savings) } detail: { route in
                        if let route {
                            SavingsDestination(route: route, model: savings)
                        } else {
                            nothingChosen(Text("detail.chooseAccount", bundle: #bundle), symbol: "banknote")
                        }
                    }
                } label: {
                    Label { Text("tab.savings", bundle: #bundle) } icon: { Image.piggyBank }
                }
            }
            Tab(value: AppTab.search, role: .search) {
                page(.search) { SearchView(model: search, month: month) } detail: { _ in
                    if let row = receipts[.search] {
                        ReceiptPage(row: row, model: month) { receipts[.search] = nil }.id(row.id)
                    } else {
                        nothingChosen(Text("detail.choosePayment", bundle: #bundle), symbol: "doc.text")
                    }
                }
            }
            if sizeClass == .regular {
                TabSection {
                    ForEach(month.overview?.categories ?? []) { c in
                        Tab(value: AppTab.category(c.key)) { page(.category(c.key)) { CategoriesTab(model: month, key: c.key) } } label: {
                            Label { Text(CategoryStyle.name(c.key)) } icon: { Image(systemName: CategoryStyle.symbol(c.key)) }
                        }
                    }
                    Tab(value: AppTab.allCategories) {
                        page(.allCategories) { CategoriesTab(model: month) } detail: { route in
                            if let route {
                                MonthDestination(route: route, model: month, namespace: detailZoom)
                            } else {
                                nothingChosen(Text("detail.chooseCategory", bundle: #bundle), symbol: "square.grid.2x2")
                            }
                        }
                    } label: {
                        Label { Text("tab.categories.all", bundle: #bundle) } icon: { Image(systemName: "square.grid.2x2") }
                    }
                } header: {
                    Text("tab.categories", bundle: #bundle)
                }
                .defaultVisibility(.hidden, for: .tabBar)
            }
        }
        .tabViewStyle(.sidebarAdaptable)
        .tint(Color.accent)
        .manualEntrySheet(model: month)
        #if os(iOS)
            .tabBarMinimizeBehavior(.onScrollDown)
            .addEntryAccessory(isEnabled: sizeClass != .regular) { month.entering = true }
        #endif
        .onChange(of: sizeClass) { _, size in
            if size == .compact { keepPlaceInCompact() }
        }
        // A month without the picked category drops its tab; its list is the nearest place.
        .onChange(of: month.overview?.categories.map(\.key)) { _, keys in
            if case .category(let key) = tab, let keys, !keys.contains(key) { tab = .allCategories }
        }
        // Here rather than on one tab, so a pull on Upcoming or an entry saved from Search plays them too.
        .sensoryFeedback(.success, trigger: month.entriesSaved)
        .sensoryFeedback(.success, trigger: month.syncsSucceeded)
        .sensoryFeedback(.warning, trigger: month.syncFailed) { _, failed in failed }
    }

    /// The tab bar has no category tabs: the same place is reached through Overview's pages.
    private func keepPlaceInCompact() {
        guard let path = tab.overviewPath(paths[tab] ?? []) else { return }
        paths[.overview] = path
        tab = .overview
    }

    private func page(_ tab: AppTab, @ViewBuilder list: () -> some View) -> some View {
        page(tab, list: list, detail: Optional<(AnyHashable?) -> EmptyView>.none)
    }

    private func page(_ tab: AppTab, @ViewBuilder list: () -> some View, @ViewBuilder detail: @escaping (AnyHashable?) -> some View) -> some View {
        page(tab, list: list, detail: Optional(detail))
    }

    /// Compact width is one stack, as on iPhone. Regular width keeps the list at about iPhone width
    /// and shows what it opens beside it; the same `paths` entry serves both, so rotating keeps the place.
    private func page<Detail: View>(_ tab: AppTab, list: () -> some View, detail: ((AnyHashable?) -> Detail)?) -> some View {
        let regular = sizeClass == .regular
        // Two columns need about 320 pt each; an open inspector on a small iPad leaves less, so the list stacks pages again.
        let split = regular && detail != nil && pageWidth >= 641
        return HStack(spacing: 0) {
            NavigationStack(path: split ? listPath(tab) : path(tab)) {
                list()
                    .toolbar { if !split { actions(tab) } }
                    // A typed path looks destinations up by its element type, so one entry serves every route.
                    .navigationDestination(for: AnyHashable.self) { route in detail?(route) }
            }
            .frame(minWidth: split ? 320 : nil, maxWidth: split ? 400 : .infinity)
            if split, let detail {
                Divider().ignoresSafeArea()
                NavigationStack(path: detailPath(tab)) {
                    detail(paths[tab]?.first)
                        .id(paths[tab]?.first)
                        .toolbar { actions(tab) }
                        .navigationDestination(for: AnyHashable.self) { detail($0) }
                        #if os(iOS)
                            .background { SystemBarMargins().accessibilityHidden(true) }
                        #endif
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { pageWidth = $0 }
        .environment(\.shownInDetail, regular ? shownInDetail(tab, split: split) : [])
        .environment(\.showReceipt, regular ? ShowReceipt { receipts[tab] = $0 } : nil)
        .inspector(isPresented: Binding(get: { regular && tab != .search && receipts[tab] != nil }, set: { if !$0 { receipts[tab] = nil } })) {
            if let row = receipts[tab] {
                ReceiptPage(row: row, model: month) { receipts[tab] = nil }.id(row.id)
            }
        }
    }

    /// What the page shows beside the list, so its row looks selected; Overview's detail starts on every payment.
    private func shownInDetail(_ tab: AppTab, split: Bool) -> Set<AnyHashable> {
        var shown: Set<AnyHashable> = []
        if let row = receipts[tab] { shown.insert(ShownReceipt(id: row.id)) }
        if split, let route = paths[tab]?.first ?? (tab == .overview ? MonthDestination.allPayments : nil) { shown.insert(route) }
        return shown
    }

    private func path(_ tab: AppTab) -> Binding<[AnyHashable]> {
        Binding(get: { paths[tab] ?? [] }, set: { paths[tab] = $0 })
    }

    /// Stays empty: what the list opens becomes the detail column's page instead of covering the list.
    private func listPath(_ tab: AppTab) -> Binding<[AnyHashable]> {
        Binding(get: { [] }, set: { if let route = $0.last { paths[tab] = [route] } })
    }

    private func detailPath(_ tab: AppTab) -> Binding<[AnyHashable]> {
        Binding(
            get: { Array((paths[tab] ?? []).dropFirst()) },
            set: { pushed in paths[tab] = (paths[tab]?.first).map { [$0] + pushed } ?? pushed })
    }

    private func nothingChosen(_ title: Text, symbol: String) -> some View {
        ContentUnavailableView { Label { title } icon: { Image(systemName: symbol) } }
            .foregroundStyle(Color.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { Rectangle().fill(.leather).ignoresSafeArea() }
    }

    @ToolbarContentBuilder private func actions(_ tab: AppTab) -> some ToolbarContent {
        // Regular width has no bottom accessory, so adding moves to the toolbar.
        if sizeClass == .regular, tab.addsEntries {
            ToolbarItem(placement: .primaryAction) {
                Button { month.entering = true } label: {
                    Label { Text("tab.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
                }
            }
        }
        ToolbarItem(placement: .primaryAction) {
            HStack(spacing: 0) {
                // On every tab, so the capsule never jumps between them.
                DisplayCurrencyMenu()
                Divider().frame(height: 20)
                Button { showsSettings = true } label: {
                    Label { Text("settings.open", bundle: #bundle) } icon: { Image(systemName: "gearshape") }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
            }
        }
    }

    /// Sample data for development only: a release build ignores the argument, so it cannot touch real settings.
    static let usesFixtures: Bool = {
        #if DEBUG
            ProcessInfo.processInfo.arguments.contains("-fixtures")
        #else
            false
        #endif
    }()

    /// Fixtures keep the Face ID setting in a throwaway suite, never in the real defaults.
    static var lockDefaults: UserDefaults {
        guard usesFixtures, let suite = UserDefaults(suiteName: "fixtures") else { return .standard }
        suite.removePersistentDomain(forName: "fixtures")
        return suite
    }

    /// nil when the database file cannot be opened or migrated; the app then explains instead of crashing.
    static let opened: Store? = {
        if usesFixtures { return try? .sample() }
        guard let file = try? DatabaseLocation.prepare(in: .applicationSupportDirectory) else { return nil }
        var config = Configuration()
        config.prepareDatabase { db in try db.attachMetadatabase(containerIdentifier: CloudSync.containerID) }
        return try? Store(database: DatabasePool(path: file.path(percentEncoded: false), configuration: config))
    }()

    /// Created stopped; it starts only if the user turned iCloud on. Without an engine the toggle does nothing.
    static let cloud: CloudSync = {
        guard !usesFixtures, let opened else { return CloudSync(engine: nil) }
        let delegate = KeepRowsDelegate()
        let sync = CloudSync(engine: try? CloudSync.makeEngine(for: opened, delegate: delegate))
        delegate.sync = sync
        return sync
    }()

    /// The models need a store even when the file failed; this one is never shown.
    static let store: Store = opened ?? (try! .inMemory())

    /// NBU rates need no token; off with fixtures so previews stay offline.
    static var refreshRates: MonthModel.RefreshRates? {
        guard !usesFixtures else { return nil }
        let rates = RatesService(store: store)
        return { try? await rates.refresh(onlyIfStale: $0) }
    }

    /// A month's display rate: one NBU request for that date when it is not stored.
    static var loadRate: MonthModel.LoadRate? {
        guard !usesFixtures else { return nil }
        let rates = RatesService(store: store)
        return { currency, day in _ = try? await rates.rate(currency, on: day) }
    }

    /// For Savings: rates and coin prices; also reports when rates were last fetched.
    static var savingsRates: SavingsModel.RefreshRates? {
        guard !usesFixtures else { return nil }
        let rates = RatesService(store: store)
        return { onlyIfStale in
            try? await rates.refresh(onlyIfStale: onlyIfStale)
            try? await rates.refreshPrices()
            return rates.fetchedAt
        }
    }

    /// Nil with fixtures. The Keychain is read inside the closure, off the main thread, to avoid a QoS hang.
    #if DEBUG
        nonisolated(unsafe) static var fakeLaunched = false
    #endif

    static var sync: MonthModel.Sync? {
        #if DEBUG
            // Fixtures have no bank: a short fake sync, so the pull and the spin can be seen. The first call (launch) is skipped.
            if usesFixtures {
                return { progress in
                    guard Self.fakeLaunched else { Self.fakeLaunched = true; return }
                    progress(SyncProgress(stage: .recent, done: 1, total: 3))
                    try await Task.sleep(for: .seconds(3))
                }
            }
        #else
            guard !usesFixtures else { return nil }
        #endif
        let store = store
        return { progress in
            guard let client = MonobankAPI.once(KeychainTokenStore()) else { return }
            let bank = BankSync(client: client, store: store)
            // Months already read are skipped, so 3 only finishes a first load that was cut short.
            try await bank.sync(months: 3, only: SyncChoice.chosenAccountIDs(), info: Connection.takeRecentInfo(), progress: forward(progress))
        }
    }

    /// Fixtures never write, so a demo run leaves the real widgets alone.
    static func writeWidgetSnapshot() async {
        guard !usesFixtures, opened != nil else { return }
        await WidgetSnapshotWriter.write(store: store, showsAmounts: UserDefaults.standard.bool(forKey: WidgetSnapshot.amountsSettingKey),
            showsUpcoming: Feature.shown(in: .standard).contains(.upcoming))
    }

    /// Bank steps as the progress the status row, task and Live Activity show.
    static func forward(_ progress: @escaping MonthModel.Progress) -> @Sendable (SyncStep) -> Void {
        { step in
            let stage: SyncStage =
                switch step.phase {
                case .recent: .recent
                case .history(let month): .history(month)
                case .older(let month): .older(month)
                }
            progress(
                SyncProgress(stage: stage, done: step.done, total: step.total, overallDone: step.overallDone, overallTotal: step.overallTotal))
        }
    }

    static let nothingOlderKey = "bank.nothingOlder"

    static var loadOlder: MonthModel.LoadOlder? {
        #if DEBUG
            // Fixtures have no bank: a short fake load that finds nothing older.
            if usesFixtures {
                return { progress in
                    progress(SyncProgress(stage: .recent, done: 1, total: 3))
                    try await Task.sleep(for: .seconds(3))
                    return false
                }
            }
        #else
            guard !usesFixtures else { return nil }
        #endif
        let store = store
        return { progress in
            guard let client = MonobankAPI.once(KeychainTokenStore()) else { return true }
            return try await BankSync(client: client, store: store).loadOlder(only: SyncChoice.chosenAccountIDs(), progress: forward(progress))
        }
    }
}

/// The database could not be opened: nothing is deleted, the user is told to restart or update.
struct StoreFailedView: View {
    var body: some View {
        ContentUnavailableView {
            Label { Text("store.failed.title", bundle: #bundle) } icon: { Image(systemName: "externaldrive.badge.exclamationmark") }
        } description: {
            Text("store.failed.body", bundle: #bundle)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.leather)
    }
}

/// Over the blurred content while locked: a leather-tinted material and the lock mark; the system prompt comes first,
/// the button asks again after a cancel, and a failure shakes the mark.
struct LockVeil: View {
    let lock: AppLock
    /// The tint, faded with the blur after unlocking.
    let tinted: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shakes = !reduceMotion
        LockMark(showsButton: true) { Task { await lock.unlock() } }
            .keyframeAnimator(initialValue: 0.0, trigger: lock.failedAttempts) { view, x in
                view.offset(x: shakes ? x : 0)
            } keyframes: { _ in
                KeyframeTrack {
                    SpringKeyframe(-10.0, duration: 0.06)
                    SpringKeyframe(9.0, duration: 0.06)
                    SpringKeyframe(-6.0, duration: 0.06)
                    SpringKeyframe(4.0, duration: 0.06)
                    SpringKeyframe(0.0, duration: 0.1)
                }
            }
            .opacity(lock.isLocked ? 1 : 0)
            .animation(Motion.quick, value: lock.isLocked)
            .allowsHitTesting(lock.isLocked)
            .accessibilityHidden(!lock.isLocked)
            .sensoryFeedback(.warning, trigger: lock.failedAttempts)
            .background {
                Rectangle().fill(.leather).opacity(0.25)
                .opacity(tinted ? 1 : 0)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
    }
}

/// The lock symbol, title and Unlock button, centred.
struct LockMark: View {
    let showsButton: Bool
    let unlock: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(Color.accent)
                .accessibilityHidden(true)
            Text("lock.title", bundle: #bundle)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Color.ink)
            Button(action: unlock) { Text("lock.unlock", bundle: #bundle) }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.onAccent)
                .tint(Color.accent)
                .hiddenKeepingSpace(!showsButton)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

#if os(iOS)
    /// A system blur in a window above sheets and alerts, only while one is presented; the content blurs itself otherwise.
    struct CoverWindow: UIViewRepresentable {
        let shown: Bool

        func makeUIView(context: Context) -> Anchor { Anchor() }

        func updateUIView(_ view: Anchor, context: Context) { view.shown = shown }

        static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.cover?.isHidden = true }

        final class Anchor: UIView {
            var shown = true {
                didSet { apply() }
            }
            private(set) var cover: UIWindow?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                apply()
            }

            private func apply() {
                if cover == nil, let scene = window?.windowScene {
                    let cover = UIWindow(windowScene: scene)
                    cover.windowLevel = .alert + 1
                    let controller = UIViewController()
                    controller.view = UIVisualEffectView(effect: UIBlurEffect(style: .systemThinMaterial))
                    cover.backgroundColor = .clear
                    cover.rootViewController = controller
                    self.cover = cover
                }
                guard let cover else { return }
                let shown = shown && window?.rootViewController?.presentedViewController != nil
                cover.isUserInteractionEnabled = shown
                if shown {
                    cover.layer.removeAllAnimations()
                    cover.alpha = 1
                    cover.isHidden = false
                } else if !cover.isHidden {
                    // Fades over the lock screen, which places the same mark alike.
                    UIView.animate(Motion.quick) { cover.alpha = 0 } completion: {
                        if cover.alpha == 0 { cover.isHidden = true }
                    }
                }
            }
        }
    }
#endif

extension View {
    /// Keeps the space so the cover and the lock screen place the mark alike.
    @ViewBuilder fileprivate func hiddenKeepingSpace(_ hides: Bool) -> some View {
        if hides { hidden().accessibilityHidden(true) } else { self }
    }
}

#if os(iOS)
    /// UIKit gives a view controller's view its system minimum margins only along the window's edges,
    /// so the detail column, which starts at the divider, put its bar's large title on the divider.
    struct SystemBarMargins: UIViewControllerRepresentable {
        func makeUIViewController(context: Context) -> Controller { Controller() }
        func updateUIViewController(_ controller: Controller, context: Context) {}

        final class Controller: UIViewController {
            override func viewDidLayoutSubviews() {
                super.viewDidLayoutSubviews()
                guard let stack = navigationController, let root = view.window?.rootViewController else { return }
                let leading = root.systemMinimumLayoutMargins.leading
                if stack.view.directionalLayoutMargins.leading != leading { stack.view.directionalLayoutMargins.leading = leading }
            }
        }
    }

    extension View {
        @ViewBuilder fileprivate func addEntryAccessory(isEnabled: Bool, action: @escaping () -> Void) -> some View {
            if #available(iOS 26.1, *) {
                tabViewBottomAccessory(isEnabled: isEnabled) { AddExpenseAccessory(action: action) }
            } else {
                tabViewBottomAccessory { AddExpenseAccessory(action: action) }
            }
        }
    }

    /// Full label at rest, a bare plus once the tab bar minimizes while scrolling.
    struct AddExpenseAccessory: View {
        let action: () -> Void
        @Environment(\.tabViewBottomAccessoryPlacement) private var placement

        var body: some View {
            Button(action: action) {
                Group {
                    if placement == .inline {
                        Image(systemName: "plus")
                    } else {
                        Label { Text("tab.add", bundle: #bundle) } icon: { Image(systemName: "plus") }
                    }
                }
                // A plain button only hits drawn pixels; the whole capsule should take the tap.
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("tab.add", bundle: #bundle))
        }
    }
#endif

enum AppTab: Hashable {
    case overview, upcoming, savings, search
    case category(String)
    case allCategories

    /// A sidebar category tab's place as Overview's pushed pages; nil for tabs compact width also has.
    func overviewPath(_ pushed: [AnyHashable]) -> [AnyHashable]? {
        switch self {
        case .allCategories: [CategoriesRoute()] + pushed
        case .category(let key): [CategoriesRoute(), CategoryRoute(key: key)] + pushed
        default: nil
        }
    }

    var addsEntries: Bool {
        switch self {
        case .overview, .category: true
        default: false
        }
    }
}

enum SyncGate {
    static func allows(phase: ScenePhase, isLocked: Bool, onboarded: Bool) -> Bool {
        phase == .active && !isLocked && onboarded
    }
}

extension DisplayCurrency {
    /// SF Symbols, so the currency matches the settings gear in size and weight.
    var symbolName: String {
        switch self {
        case .uah: "hryvniasign"
        case .usd: "dollarsign"
        case .eur: "eurosign"
        case .pln: "polishzlotysign"
        case .gbp: "sterlingsign"
        }
    }
}

/// The symbol of the currency Savings and Overview totals are shown in; picking another only changes the display.
struct DisplayCurrencyMenu: View {
    @AppStorage(DisplayCurrency.key) private var stored = DisplayCurrency.uah.rawValue
    @Environment(\.locale) private var locale

    var body: some View {
        let current = DisplayCurrency(stored: stored)
        Menu {
            Picker(selection: $stored) {
                ForEach(DisplayCurrency.allCases) { c in
                    Text(Money.pickerName(c.rawValue, locale: locale)).tag(c.rawValue)
                }
            } label: { Text("currency.display", bundle: #bundle) }
        } label: {
            Image(systemName: current.symbolName)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel(Text("currency.display", bundle: #bundle))
        .accessibilityValue(Text(Money.pickerName(current.rawValue, locale: locale)))
    }
}
