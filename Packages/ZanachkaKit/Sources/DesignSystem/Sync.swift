import Domain
import SwiftUI

/// What the running sync is doing; also the Live Activity state, so it holds no amounts or names.
public enum SyncStage: Sendable, Hashable, Codable {
    case starting
    case recent
    case history(MonthKey)
    case older(MonthKey)

    public var title: String {
        switch self {
        case .starting: String(localized: "sync.stage.starting", bundle: .module)
        case .recent: String(localized: "sync.stage.recent", bundle: .module)
        case .history(let month), .older(let month):
            String(localized: "sync.stage.history \(month.interval(in: .current).start.formatted(.dateTime.month(.wide)))", bundle: .module)
        }
    }
}

public struct SyncProgress: Sendable, Equatable {
    public var stage: SyncStage
    /// Steps inside the stage, for the status row.
    public var done: Int
    public var total: Int
    /// Steps of the whole sync, planned before the first request.
    public var overallDone: Int
    public var overallTotal: Int
    /// When the running step began; the model keeps it while the step count stays, so the eased percent never steps back.
    public var stepStart: Date

    /// One step is about one paced bank request.
    public static let stepDuration: TimeInterval = 65

    public init(stage: SyncStage, done: Int = 0, total: Int = 0, overallDone: Int = 0, overallTotal: Int = 0, stepStart: Date = .now) {
        self.stage = stage
        self.done = done
        self.total = total
        self.overallDone = overallDone
        self.overallTotal = overallTotal
        self.stepStart = stepStart
    }

    /// Share of all steps done; 0...99 while running.
    public var percent: Int { percent(stepElapsed: 0) }

    /// The eased percent at a moment; what every progress display shows, redrawn each frame by `SyncPercent`.
    public func percent(at date: Date) -> Int { percent(stepElapsed: date.timeIntervalSince(stepStart)) }

    /// Steps done plus an eased share of the running step: about 80% of it after `stepDuration`, 95% after
    /// two minutes, never all of it, so a slow step crawls instead of stalling. 0...99 while running.
    public func percent(stepElapsed: TimeInterval) -> Int {
        guard overallTotal > 0 else { return 0 }
        let done = min(overallDone, overallTotal)
        guard done < overallTotal else { return 99 }
        let share = 1 - exp(-max(stepElapsed, 0) * log(5) / Self.stepDuration)
        let eased = (Double(done) + share) * 100 / Double(overallTotal)
        let nextStep = Double(done + 1) * 100 / Double(overallTotal) - 1
        return min(99, max(done * 100 / overallTotal, Int(min(eased, nextStep))))
    }
}

/// The model that runs bank sync; other tabs show its progress and start it from their pull.
@MainActor public protocol SyncSource: AnyObject, Observable, Sendable {
    var syncProgress: SyncProgress? { get }
    /// False once this device is known to have no bank connected; nil until checked.
    var hasBank: Bool? { get }
    func pullToSync() async
}

/// Redraws `content` every frame with the eased percent while a sync runs; with no sync nothing ticks.
public struct SyncPercent<Content: View>: View {
    let progress: SyncProgress?
    let content: (Int?) -> Content

    public init(_ progress: SyncProgress?, @ViewBuilder content: @escaping (Int?) -> Content) {
        self.progress = progress
        self.content = content
    }

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: progress == nil)) { context in
            content(progress?.percent(at: context.date))
        }
    }
}

/// One line with the stage and percent while a sync runs.
public struct SyncStageRow: View {
    let progress: SyncProgress
    @Environment(\.locale) private var locale

    public init(progress: SyncProgress) { self.progress = progress }

    public var body: some View {
        SyncPercent(progress) { value in
            let percent = (Double(value ?? progress.percent) / 100).formatted(.percent.locale(locale))
            Label {
                Text("sync.row \(progress.stage.title) \(percent)", bundle: .module)
            } icon: {
                ProgressView()
            }
            .foregroundStyle(Color.textSecondary)
        }
    }
}

/// What a pull updates on a screen, shown under the system spinner.
public enum RefreshTitle: Sendable {
    case bank
    case rates

    var text: String {
        switch self {
        case .bank: String(localized: "refresh.bank", bundle: .module)
        case .rates: String(localized: "refresh.rates", bundle: .module)
        }
    }
}

extension View {
    /// Pull to sync the bank, with its title; without a bank there is nothing to pull.
    @ViewBuilder public func bankPull(_ source: (any SyncSource)?) -> some View {
        if let source, source.hasBank != false {
            refreshable { await source.pullToSync() }.refreshTitle(.bank)
        } else {
            self
        }
    }

    /// SwiftUI has no label for the pull spinner; this sets the UIKit one of the nearest list. Without one it does nothing.
    public func refreshTitle(_ title: RefreshTitle) -> some View {
        #if os(iOS)
            background(RefreshTitleSetter(title: title.text).frame(width: 0, height: 0).accessibilityHidden(true))
        #else
            self
        #endif
    }
}

#if os(iOS)
    struct RefreshTitleSetter: UIViewRepresentable {
        let title: String

        func makeUIView(context: Context) -> Finder { Finder() }

        func updateUIView(_ view: Finder, context: Context) {
            view.title = title
            view.apply()
        }

        final class Finder: UIView {
            var title = ""

            override func didMoveToWindow() {
                super.didMoveToWindow()
                // The list may attach its refresh control after this view joins the window.
                DispatchQueue.main.async { self.apply() }
            }

            /// Searches outward from this view, so the closest list wins.
            func apply() {
                var ancestor = superview
                while let a = ancestor {
                    if let control = Self.refreshControl(in: a) {
                        if control.attributedTitle?.string != title { control.attributedTitle = NSAttributedString(string: title) }
                        return
                    }
                    ancestor = a.superview
                }
            }

            static func refreshControl(in view: UIView) -> UIRefreshControl? {
                if let control = (view as? UIScrollView)?.refreshControl { return control }
                for sub in view.subviews { if let control = refreshControl(in: sub) { return control } }
                return nil
            }
        }
    }
#endif

/// Links the widgets and the Live Activity open; the app only switches tabs on them.
public enum AppLink {
    public static let month = URL(string: "zanachka://month")!
    public static let upcoming = URL(string: "zanachka://upcoming")!
}
