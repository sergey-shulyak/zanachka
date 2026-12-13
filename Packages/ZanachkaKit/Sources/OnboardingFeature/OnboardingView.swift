import Domain
import DesignSystem
import Intelligence
import MonoAPI
import MonthFeature
import Observation
import Store
import SwiftUI

/// What the token check found; read by the accounts step's own body, so it updates when the answer arrives.
@MainActor @Observable
final class OnboardingFlow {
    /// nil until the token check answered.
    var accounts: [MonobankAccount]?
    var selection: Set<String> = []
}

/// Sample data, connect, choose accounts, first month, iCloud, Apple Intelligence on capable devices. Face ID is offered by the caller afterwards.
/// "Skip, track by hand" goes straight to iCloud: the app then works from typed entries until a bank is connected in Settings.
public struct OnboardingView: View {
    let onFinish: () -> Void
    /// nil hides the button (fixtures, or no sync engine).
    let enableICloud: (() async throws -> Void)?
    /// The app's Month model and store; the ready step starts the first sync on them. nil in fixtures and previews.
    let firstSync: MonthModel?
    let store: Store?
    /// Untyped, so the sample month's own links (categories, payments) push too; a typed path ignores them.
    @State private var path = NavigationPath()
    /// The depth the bank step was pushed at, while it is on the stack; the step captions count the bank steps then.
    @State private var connectDepth: Int?
    @State private var flow = OnboardingFlow()
    @State private var sample = MonthModel(store: try! .sample())

    enum Step: Hashable { case sample, connect, accounts, ready, features, icloud, intelligence }

    public init(
        enableICloud: (() async throws -> Void)? = nil, firstSync: MonthModel? = nil, store: Store? = nil,
        onFinish: @escaping () -> Void
    ) {
        self.enableICloud = enableICloud
        self.firstSync = firstSync
        self.store = store
        self.onFinish = onFinish
    }

    public var body: some View {
        NavigationStack(path: $path) {
            welcome
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .sample: sampleMonth
                    case .connect:
                        TokenEntryView { info in
                            flow.accounts = info.accounts
                            flow.selection = Set(info.accounts.map(\.id))
                            path.append(Step.accounts)
                        }
                        .stepCaption(caption(.connect))
                    case .accounts:
                        ChooseAccountsView(flow: flow) { path.append(Step.ready) }
                            .stepCaption(caption(.accounts))
                    case .ready:
                        ReadyStep(sync: firstSync, store: store) { path.append(Step.features) }
                            .stepCaption(caption(.ready))
                    case .features: FeaturesStep(step: caption(.features)) { path.append(Step.icloud) }
                    case .icloud:
                        ICloudStep(enable: enableICloud, step: caption(.icloud)) {
                            if AppleIntelligence.support == .notEligible { onFinish() } else { path.append(Step.intelligence) }
                        }
                    case .intelligence: IntelligenceStep(step: caption(.intelligence), onFinish: onFinish)
                    }
                }
        }
        .onChange(of: path.count) { _, count in
            if let depth = connectDepth, count < depth { connectDepth = nil }
        }
    }

    private func connect() {
        path.append(Step.connect)
        connectDepth = path.count
    }

    /// "Step 2 of 4" on the steps after the welcome; the bank steps count only when the user chose to connect.
    private func caption(_ step: Step) -> Text? {
        let bank: [Step] = connectDepth != nil ? [.connect, .accounts, .ready] : []
        let steps = bank + [.features, .icloud] + (AppleIntelligence.support == .notEligible ? [] : [.intelligence])
        guard steps.count > 1, let index = steps.firstIndex(of: step) else { return nil }
        return Text("onboarding.step \(index + 1) \(steps.count)", bundle: #bundle)
    }

    private var welcome: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // The sample month's rosette, drawn in once: the app's signature before any real data.
                RosetteView(sample.rosette)
                    .frame(maxWidth: 220)
                    .frame(maxWidth: .infinity)
                    .accessibilityHidden(true)
                Text("onboarding.title", bundle: #bundle)
                    .font(.largeTitle.bold())
                    .foregroundStyle(Color.ink)
                Text("onboarding.body", bundle: #bundle)
                Text("onboarding.privacy", bundle: #bundle)
                    .foregroundStyle(Color.textSecondary)
                NotAffiliatedNote()
                    .font(.footnote)
                    .foregroundStyle(Color.textSecondary)
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(.leather)
        .task { await sample.reload() }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 12) {
                Button { connect() } label: {
                    Text("onboarding.connect", bundle: #bundle).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.onAccent)
                .tint(Color.accent)
                Button { path.append(Step.sample) } label: {
                    Text("onboarding.sample", bundle: #bundle).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                Button { path.append(Step.features) } label: {
                    Text("onboarding.skip", bundle: #bundle).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .tint(Color.accent)
            }
            .controlSize(.large)
            .frame(maxWidth: 560)
            .padding()
        }
    }

    /// The real Month screen on sample rows; its Review cards double as the demo. The bar says so and keeps the next steps in view.
    private var sampleMonth: some View {
        MonthView(model: sample)
            .safeAreaBar(edge: .bottom) {
                VStack(spacing: 12) {
                    Label { Text("onboarding.sample.note", bundle: #bundle) } icon: { Image(systemName: "info.circle") }
                        .font(.footnote)
                        .foregroundStyle(Color.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button { connect() } label: {
                        Text("onboarding.connect", bundle: #bundle).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .foregroundStyle(Color.onAccent)
                    .tint(Color.accent)
                    Button { path.append(Step.features) } label: {
                        Text("onboarding.trackByHand", bundle: #bundle).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .tint(Color.accent)
                }
                .controlSize(.large)
                .frame(maxWidth: 560)
                .padding()
                // At the largest sizes the bar would cover most of the sample it describes.
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
    }
}

/// Starts the first sync and fills in each of its months as it arrives; the sync goes on through the next steps.
struct ReadyStep: View {
    let sync: MonthModel?
    let store: Store?
    let onContinue: () -> Void
    @State private var started = false
    @State private var totals: [MonthKey: Int] = [:]
    private let months = (0..<3).map { MonthKey(.now, calendar: .current).shifted(-$0) }

    var body: some View {
        WalletForm {
            Section {
                Text("onboarding.ready.body", bundle: #bundle)
                if let progress = sync?.syncProgress { SyncStageRow(progress: progress) }
                if sync?.syncFailed == true {
                    Text("onboarding.ready.failed", bundle: #bundle).foregroundStyle(Color.amber)
                }
            }
            WalletSection {
                ForEach(months, id: \.self) { month in
                    MonthArrival(month: month, total: totals[month], loading: sync?.syncProgress?.stage == .history(month))
                }
            } header: {
                Text("onboarding.ready.months", bundle: #bundle)
            }
        }
        .navigationTitle(Text("onboarding.ready.title", bundle: #bundle))
        .navigationBarBackButtonHidden()
        .safeAreaInset(edge: .bottom) {
            Button(action: onContinue) { Text("onboarding.continue", bundle: #bundle).frame(maxWidth: .infinity) }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.onAccent)
                .tint(Color.accent)
                .controlSize(.large)
                .frame(maxWidth: 560)
                .padding()
        }
        .task {
            guard !started else { return }
            started = true
            // The prompt appears while the sync runs, so it is answered before the user leaves.
            if sync != nil { Task { await SyncNotice.requestPermission() } }
            await sync?.refresh(force: false, waitForSync: false)
            // No sync ran (already synced once, or a preview): show what is there.
            if sync?.syncProgress == nil, sync?.syncFailed != true { await loadTotals(months) }
        }
        .onChange(of: sync?.syncProgress?.stage) { _, stage in
            // A month is in once the sync moved past it, or the sync ended.
            let arrived = switch stage {
            case .history(let current): months.filter { $0 > current }
            case nil where sync?.syncFailed == false: months
            default: [MonthKey]()
            }
            Task { await loadTotals(arrived) }
        }
    }

    private func loadTotals(_ arrived: [MonthKey]) async {
        guard let store else { return }
        for month in arrived where totals[month] == nil {
            if let spent = try? await store.perform({ try $0.monthOverview(month).spentMinor }) {
                withAnimation(Motion.value) { totals[month] = spent }
            }
        }
    }
}

/// One month of the first sync: waiting, loading, or in with its spending.
struct MonthArrival: View {
    let month: MonthKey
    let total: Int?
    let loading: Bool
    @Environment(\.locale) private var locale

    var body: some View {
        LabeledContent {
            if let total {
                Text(Money.uah(total).formatted(locale: locale))
                    .contentTransition(.numericText(value: Double(total)))
                    .foregroundStyle(Color.ink)
            } else if loading {
                ProgressView()
            } else {
                Text("onboarding.ready.waiting", bundle: #bundle).foregroundStyle(Color.textSecondary)
            }
        } label: {
            Label {
                Text(month.interval(in: .current).start, format: .dateTime.month(.wide).year())
            } icon: {
                Image(systemName: total == nil ? "circle.dotted" : "checkmark.circle.fill")
                    .foregroundStyle(Color.accent)
                    .contentTransition(.symbolEffect(.replace))
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Which parts of the app to show, starting from the recommended ones; saved when the user continues.
struct FeaturesStep: View {
    var step: Text?
    let onFinish: () -> Void
    @State private var chosen = Set(Feature.allCases.filter(\.isRecommended))

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StepTitle(step: step) { Text("onboarding.features.title", bundle: #bundle) }
                Text("onboarding.features.body", bundle: #bundle)
                ForEach(Feature.tabs, id: \.self) { tab in
                    VStack(spacing: 16) {
                        FeatureToggles(tab) { feature in
                            Binding {
                                chosen.contains(feature)
                            } set: { on in
                                if on { chosen.insert(feature) } else { chosen.remove(feature) }
                            }
                        }
                    }
                    .padding(16)
                    .background(Color.paper, in: .rect(cornerRadius: 20))
                }
                if typeSize.isAccessibilitySize { button }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(.leather)
        .safeAreaInset(edge: .bottom) {
            if !typeSize.isAccessibilitySize { button }
        }
    }

    /// At accessibility sizes the button scrolls with the content, as on the other steps.
    private var button: some View {
        Button {
            for feature in Feature.allCases { UserDefaults.standard.set(chosen.contains(feature), forKey: feature.key) }
            onFinish()
        } label: {
            Text("onboarding.continue", bundle: #bundle).frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .foregroundStyle(Color.onAccent)
        .tint(Color.accent)
        .controlSize(.large)
        .frame(maxWidth: 560)
        .padding()
    }
}

/// The last step: data stays on the device; iCloud sync is the user's choice.
struct ICloudStep: View {
    let enable: (() async throws -> Void)?
    var step: Text?
    let onFinish: () -> Void
    @State private var turningOn = false
    @State private var failed = false

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "lock.icloud")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
                StepTitle(step: step) { Text("onboarding.icloud.title", bundle: #bundle) }
                Text("onboarding.icloud.sync", bundle: #bundle)
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("onboarding.icloud.device", bundle: #bundle)
                        Text("onboarding.icloud.encryption", bundle: #bundle)
                        Text("onboarding.icloud.note", bundle: #bundle)
                    }
                    .padding(.top, 8)
                    .foregroundStyle(Color.textSecondary)
                } label: {
                    Text("onboarding.icloud.more", bundle: #bundle)
                }
                .tint(Color.accent)
                if failed {
                    Text("onboarding.icloud.failed", bundle: #bundle).foregroundStyle(Color.amber)
                }
                if typeSize.isAccessibilitySize { buttons }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(.leather)
        .safeAreaInset(edge: .bottom) {
            if !typeSize.isAccessibilitySize { buttons }
        }
    }

    /// At accessibility sizes the buttons scroll with the content: pinned, they would cover most of the step.
    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            if let enable {
                Button {
                    turningOn = true
                    Task {
                        do {
                            try await enable()
                            onFinish()
                        } catch {
                            failed = true
                        }
                        turningOn = false
                    }
                } label: {
                    Text("onboarding.icloud.on", bundle: #bundle).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
                .foregroundStyle(Color.onAccent)
                .tint(Color.accent)
                .disabled(turningOn)
            }
            Button(action: onFinish) {
                Text("onboarding.icloud.later", bundle: #bundle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .controlSize(.large)
        .frame(maxWidth: 560)
        .padding()
    }
}

/// The last step on capable devices: Apple Intelligence is the user's choice, off until chosen.
struct IntelligenceStep: View {
    var step: Text?
    let onFinish: () -> Void
    @AppStorage(AppleIntelligence.settingKey) private var usesAppleIntelligence = false

    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "apple.intelligence")
                    .font(.system(size: 56))
                    .foregroundStyle(Color.accent)
                    .accessibilityHidden(true)
                StepTitle(step: step) { Text("onboarding.ai.title", bundle: #bundle) }
                Text("onboarding.ai.body", bundle: #bundle)
                Text("onboarding.ai.private", bundle: #bundle)
                if AppleIntelligence.support == .turnedOff {
                    Text("onboarding.ai.turnedOff", bundle: #bundle).foregroundStyle(Color.amber)
                }
                Text("onboarding.ai.note", bundle: #bundle)
                    .foregroundStyle(Color.textSecondary)
                if typeSize.isAccessibilitySize { buttons }
            }
            .frame(maxWidth: 560, alignment: .leading)
            .padding()
            .frame(maxWidth: .infinity)
        }
        .background(.leather)
        .safeAreaInset(edge: .bottom) {
            if !typeSize.isAccessibilitySize { buttons }
        }
    }

    /// At accessibility sizes the buttons scroll with the content: pinned, they would cover most of the step.
    @ViewBuilder private var buttons: some View {
        VStack(spacing: 12) {
            Button {
                usesAppleIntelligence = true
                onFinish()
            } label: {
                Text("onboarding.ai.on", bundle: #bundle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Color.onAccent)
            .tint(Color.accent)
            Button {
                usesAppleIntelligence = false
                onFinish()
            } label: {
                Text("onboarding.ai.off", bundle: #bundle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .controlSize(.large)
        .frame(maxWidth: 560)
        .padding()
    }
}

/// Connecting monobank after onboarding, from Settings: token, then cards. The caller starts the usual first sync.
public struct ConnectBankView: View {
    let onConnected: () -> Void
    @State private var flow = OnboardingFlow()
    @State private var choosing = false

    public init(onConnected: @escaping () -> Void) { self.onConnected = onConnected }

    public var body: some View {
        TokenEntryView { info in
            flow.accounts = info.accounts
            flow.selection = Set(info.accounts.map(\.id))
            choosing = true
        }
        .navigationDestination(isPresented: $choosing) {
            ChooseAccountsView(flow: flow, onContinue: onConnected)
        }
    }
}

/// The cards to sync, all on by default.
struct ChooseAccountsView: View {
    @Bindable var flow: OnboardingFlow
    let onContinue: () -> Void

    var body: some View {
        WalletForm {
            if let accounts = flow.accounts {
                if accounts.isEmpty {
                    ContentUnavailableView { Text("accounts.none", bundle: #bundle) }
                } else {
                    AccountPicker(accounts: accounts, selection: $flow.selection)
                }
            } else {
                Section { ProgressView().frame(maxWidth: .infinity) }
            }
        }
        .navigationTitle(Text("accounts.title", bundle: #bundle))
        .safeAreaInset(edge: .bottom) {
            Button {
                SyncChoice.save(flow.selection)
                onContinue()
            } label: {
                Text("onboarding.continue", bundle: #bundle).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            .foregroundStyle(Color.onAccent)
            .tint(Color.accent)
            .controlSize(.large)
            .disabled(flow.selection.isEmpty)
            .frame(maxWidth: 560)
            .padding()
        }
    }
}

/// A step's large title with "Step 2 of 4" above it.
struct StepTitle<Title: View>: View {
    let step: Text?
    @ViewBuilder let title: Title

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let step {
                step.font(.subheadline).foregroundStyle(Color.textSecondary)
            }
            title
                .font(.largeTitle.bold())
                .foregroundStyle(Color.ink)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// The step count under the navigation title, on steps that have one.
    @ViewBuilder func stepCaption(_ caption: Text?) -> some View {
        if let caption { navigationSubtitle(caption) } else { self }
    }
}

#Preview("Choose accounts") {
    let flow = OnboardingFlow()
    let json = #"[{"id":"fake-1","type":"black","currencyCode":980,"balance":1250000},{"id":"fake-2","type":"white","currencyCode":840,"balance":30000}]"#
    flow.accounts = try? JSONDecoder().decode([MonobankAccount].self, from: Data(json.utf8))
    flow.selection = ["fake-1", "fake-2"]
    return NavigationStack { ChooseAccountsView(flow: flow) {} }
}

#Preview("Ready") {
    NavigationStack { ReadyStep(sync: nil, store: try! .sample()) {} }
}

#Preview("Ready, uk, largest text") {
    NavigationStack { ReadyStep(sync: nil, store: try! .sample()) {} }
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}

#Preview("Onboarding") {
    OnboardingView {}
}

#Preview("Onboarding, uk, largest text") {
    OnboardingView {}
        .environment(\.locale, Locale(identifier: "uk"))
        .dynamicTypeSize(.accessibility5)
}
