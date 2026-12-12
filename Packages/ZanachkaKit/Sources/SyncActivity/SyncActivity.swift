import DesignSystem
import Foundation

/// The sync Live Activity carries only the stage, a percent and whether it finished: no amounts, names or ids.
public struct SyncActivityState: Sendable, Hashable, Codable {
    public var stage: SyncStage
    public var percent: Int
    public var finished: Bool

    public init(stage: SyncStage, percent: Int, finished: Bool = false) {
        self.stage = stage
        self.percent = percent
        self.finished = finished
    }

    public static let done = SyncActivityState(stage: .recent, percent: 100, finished: true)

    /// One symbol per phase, so the compact Island says what is happening without text.
    public var symbol: String {
        if finished { return "checkmark.circle.fill" }
        return switch stage {
        case .starting: "link"
        case .recent: "arrow.down.circle"
        case .history, .older: "clock.arrow.circlepath"
        }
    }
}

#if os(iOS)
    import ActivityKit
    import SwiftUI
    import WidgetKit

    public struct SyncActivityAttributes: ActivityAttributes {
        public typealias ContentState = SyncActivityState
        public init() {}
    }

    /// Lock screen banner, Dynamic Island, and the small layout forwarded to Apple Watch, the Mac menu bar and CarPlay.
    public struct SyncLiveActivity: Widget {
        public init() {}

        public var body: some WidgetConfiguration {
            ActivityConfiguration(for: SyncActivityAttributes.self) { context in
                ActivityBanner(state: context.state, isStale: context.isStale)
                    .activityBackgroundTint(Color.paper)
                    .widgetURL(AppLink.month)
            } dynamicIsland: { context in
                DynamicIsland {
                    DynamicIslandExpandedRegion(.leading) {
                        SyncRing(state: context.state).frame(width: 32, height: 32)
                    }
                    DynamicIslandExpandedRegion(.trailing) {
                        if !context.state.finished {
                            Text(context.state.percent, format: .percent).font(.title3.monospacedDigit())
                        }
                    }
                    DynamicIslandExpandedRegion(.bottom) {
                        StatusLine(state: context.state, isStale: context.isStale).font(.subheadline)
                    }
                } compactLeading: {
                    StageSymbol(state: context.state)
                } compactTrailing: {
                    CompactRing(state: context.state)
                } minimal: {
                    SyncRing(state: context.state).frame(width: 18, height: 18)
                }
                .widgetURL(AppLink.month)
                .keylineTint(Color.accent)
            }
            .supplementalActivityFamilies([.small])
        }
    }

    struct ActivityBanner: View {
        let state: SyncActivityState
        let isStale: Bool
        @Environment(\.activityFamily) private var family

        var body: some View {
            let small = family == .small
            HStack(spacing: small ? 8 : 12) {
                SyncRing(state: state).frame(width: small ? 24 : 36, height: small ? 24 : 36)
                VStack(alignment: .leading, spacing: 2) {
                    Group {
                        if state.finished {
                            Text("activity.finished", bundle: .module)
                        } else {
                            Text("activity.title", bundle: .module)
                        }
                    }
                    .font(small ? .subheadline.weight(.semibold) : .headline)
                    .lineLimit(1)
                    StatusLine(state: state, isStale: isStale)
                        .font(small ? .caption : .subheadline)
                        .foregroundStyle(Color.textSecondary)
                        .lineLimit(small ? 1 : 2)
                }
                Spacer(minLength: 0)
            }
            .padding(small ? 8 : 16)
        }
    }

    /// The stage while it runs; a stalled sync says so instead of a frozen stage.
    struct StatusLine: View {
        let state: SyncActivityState
        let isStale: Bool

        var body: some View {
            if state.finished {
                Text("activity.finished.detail", bundle: .module)
            } else if isStale {
                Text("activity.stale", bundle: .module)
            } else {
                Text(state.stage.title)
            }
        }
    }

    struct StageSymbol: View {
        let state: SyncActivityState

        var body: some View {
            Image(systemName: state.symbol)
                .foregroundStyle(Color.accent)
                .contentTransition(.symbolEffect(.replace))
                .accessibilityHidden(true)
        }
    }

    /// Narrower in landscape, where the Island's compact sides have less room.
    struct CompactRing: View {
        let state: SyncActivityState
        var body: some View {
            if #available(iOS 27, *) {
                LimitedRing(state: state)
            } else {
                SyncRing(state: state).frame(width: 18, height: 18)
            }
        }
    }

    @available(iOS 27, *)
    struct LimitedRing: View {
        let state: SyncActivityState
        @Environment(\.isDynamicIslandLimitedInWidth) private var limited

        var body: some View {
            SyncRing(state: state).frame(width: limited ? 14 : 18, height: limited ? 14 : 18)
        }
    }

    /// Accent ring filled to the percent the app sends every few seconds; a check once the sync is done.
    struct SyncRing: View {
        let state: SyncActivityState

        var body: some View {
            Group {
                if state.finished {
                    Image(systemName: "checkmark.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(Color.accent)
                } else {
                    ProgressView(value: Double(state.percent), total: 100)
                        .progressViewStyle(.circular)
                        .tint(Color.accent)
                }
            }
            .accessibilityHidden(true)
        }
    }

    #Preview("Running", as: .content, using: SyncActivityAttributes()) {
        SyncLiveActivity()
    } contentStates: {
        SyncActivityState(stage: .recent, percent: 40)
        SyncActivityState.done
    }

    #Preview("Compact", as: .dynamicIsland(.compact), using: SyncActivityAttributes()) {
        SyncLiveActivity()
    } contentStates: {
        SyncActivityState(stage: .starting, percent: 0)
        SyncActivityState(stage: .recent, percent: 40)
        SyncActivityState.done
    }

    #Preview("Expanded", as: .dynamicIsland(.expanded), using: SyncActivityAttributes()) {
        SyncLiveActivity()
    } contentStates: {
        SyncActivityState(stage: .recent, percent: 40)
        SyncActivityState.done
    }
#endif
