import SwiftUI

/// What a pull updates on a screen, and what it says before and after letting go.
public enum PullKind: Sendable {
    case bank
    case rates

    var more: Text { Text(self == .bank ? "pull.bank.more" : "pull.rates.more", tableName: "Pull", bundle: .module) }
    var ready: Text { Text(self == .bank ? "pull.bank.ready" : "pull.rates.ready", tableName: "Pull", bundle: .module) }
    var running: Text { Text(self == .bank ? "refresh.bank" : "refresh.rates", bundle: .module) }
}

extension View {
    /// Pull to sync the bank; without a bank there is nothing to pull.
    @ViewBuilder public func bankPull(_ source: (any SyncSource)?) -> some View {
        if let source, source.hasBank != false {
            modifier(PullToRefresh(kind: .bank, progress: source.syncProgress) { await source.pullToSync() })
        } else {
            self
        }
    }

    /// A pull whose label follows the finger and never moves the list, unlike the system spinner, whose label can't change with the distance.
    public func pullToRefresh(_ kind: PullKind, action: @escaping @MainActor () async -> Void) -> some View {
        modifier(PullToRefresh(kind: kind, action: action))
    }
}

private struct PullToRefresh: ViewModifier {
    let kind: PullKind
    /// The running bank sync: the label shows its percent until it ends, whatever started it.
    var progress: SyncProgress?
    let action: @MainActor () async -> Void
    @State private var pull: CGFloat = 0
    /// Only a finger on the list counts as a pull, not the bounce of a fling to the top.
    @State private var dragging = false
    @State private var running = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far the list is pulled before letting go refreshes; the same as on Overview.
    private static let trigger: CGFloat = 90
    private var ready: Bool { pull >= Self.trigger }
    private var busy: Bool { running || progress != nil }

    func body(content: Content) -> some View {
        pulled(content)
            #if os(iOS)
                .toolbar {
                    // The bar's empty side: over the list it would cover the title or the total.
                    if busy || pull > Self.trigger * 0.15 {
                        ToolbarItem(placement: .topBarLeading) { label }.sharedBackgroundVisibility(.hidden)
                    }
                }
            #endif
    }

    @ViewBuilder private func pulled(_ content: Content) -> some View {
        if voiceOver {
            // VoiceOver's own gesture works only with the system control.
            content.refreshable { await action() }
        } else {
            content
                .onScrollGeometryChange(for: CGFloat.self) { max(0, -($0.contentOffset.y + $0.contentInsets.top)) } action: { _, new in
                    let next = dragging ? new : 0
                    if pull != next { pull = next }
                }
                .onScrollPhaseChange { old, new in
                    let letGo = old == .interacting && new != .interacting && ready
                    dragging = new == .interacting
                    if letGo, !busy { refresh() }
                    if !dragging { withAnimation(Motion.quick.unless(reduceMotion)) { pull = 0 } }
                }
                .sensoryFeedback(.impact(weight: .medium, intensity: 1), trigger: ready) { _, new in new }
        }
    }

    private func refresh() {
        running = true
        Task {
            // A quick answer would only flash the label.
            async let shown: Void? = try? await Task.sleep(for: .milliseconds(700))
            // The work starts once the list has sprung back, so it can't drop frames of the bounce.
            try? await Task.sleep(for: .milliseconds(400))
            await action()
            _ = await shown
            withAnimation(Motion.quick.unless(reduceMotion)) { running = false }
        }
    }

    private var label: some View {
        let shown = busy ? 1 : min(pull / Self.trigger, 1)
        return HStack(spacing: 8) {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "arrow.down")
                    .rotationEffect(.degrees(ready ? 180 : 0))
                    .animation(Motion.quick.unless(reduceMotion), value: ready)
            }
            if let progress {
                // Not the stage: a longer label pushes the bar's buttons into a menu.
                HStack(spacing: 4) {
                    kind.running
                    SyncPercent(progress) { value in
                        Text(Double(value ?? progress.percent) / 100, format: .percent).monospacedDigit()
                    }
                }
            } else {
                running ? kind.running : ready ? kind.ready : kind.more
            }
        }
        .font(.footnote.weight(.medium))
        .foregroundStyle(Color.ink)
        .lineLimit(1)
        .fixedSize()
        .dynamicTypeSize(...DynamicTypeSize.large)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassEffect(in: .capsule)
        // Starts a little into the pull, so a small overscroll shows nothing.
        .opacity(min(max((shown - 0.15) / 0.35, 0), 1))
        .allowsHitTesting(false)
        .accessibilityHidden(!busy)
    }
}
