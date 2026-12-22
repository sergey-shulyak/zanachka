import Accessibility
import Domain
import SwiftUI

/// The month's guilloche: one mirrored lobe per category in card order, clockwise from 12 o'clock.
/// Reach grows with the square root of the share, so area tracks spending. Built once per data change, off the main actor.
public struct RosetteGeometry: Sendable, Equatable {
    public struct Lobe: Sendable, Equatable, Identifiable {
        public let key: String
        public let spentMinor: Int
        public let previousMinor: Int
        /// The days of the month before that `previousMinor` covers, when the month is not over.
        public let comparedRange: ClosedRange<Date>?
        /// Of the month's categorised spending, 0…1.
        public let share: Double
        /// Nil for a key that is income.
        public let family: CategoryFamily?
        let angle: Double
        let halfWidth: Double
        let reach: Double
        let lines: Path
        /// The wedge from the centre to the lobe's edge, tinted when selected.
        let outline: Path
        /// The lobe's whole slice out to the edge, so a small lobe is tappable beyond its tip.
        let hit: Path
        let tip: CGPoint
        let showsSymbol: Bool
        public var id: String { key }
    }

    public let lobes: [Lobe]
    /// Spent over income; nil when the month has no income.
    public let incomeShare: Double?
    /// The base rings the lobes grow from; an empty month adds faint stand-in lobes.
    let guide: Path

    public init(categories: [(key: String, spentMinor: Int, previousMinor: Int)], spentMinor: Int = 0, incomeMinor: Int = 0,
        comparedRange: ClosedRange<Date>? = nil
    ) {
        let spending = categories.filter { $0.spentMinor > 0 }
        let total = Double(spending.map(\.spentMinor).reduce(0, +))
        let peak = Double(spending.map(\.spentMinor).max() ?? 1)
        let n = Double(spending.count)
        lobes = spending.enumerated().map { i, c in
            let angle = Double(i) / n * 2 * .pi, halfWidth = .pi / n
            // Small lobes keep 40% of the longest reach so they stay visible and tappable; order and shares stay exact.
            let reach = Self.base + (Self.top - Self.base) * (0.4 + 0.6 * (Double(c.spentMinor) / peak).squareRoot())
            let share = Double(c.spentMinor) / total
            return Lobe(
                key: c.key, spentMinor: c.spentMinor, previousMinor: c.previousMinor, comparedRange: comparedRange, share: share,
                family: CategoryFamily(key: c.key),
                angle: angle, halfWidth: halfWidth, reach: reach,
                lines: Self.lines(angle: angle, halfWidth: halfWidth, reach: reach),
                outline: Self.outline(angle: angle, halfWidth: halfWidth, reach: reach),
                hit: Self.slice(angle: angle, halfWidth: halfWidth),
                tip: Self.point(angle, reach + 0.035),
                // Only lobes wide enough to hold a symbol get one, so the picture stays a glance.
                showsSymbol: share >= 0.08 && 2 * halfWidth * reach >= 0.11)
        }
        incomeShare = incomeMinor > 0 ? Double(spentMinor) / Double(incomeMinor) : nil
        var guide = Path()
        for r in [Self.base, Self.base - 0.012, Self.base - 0.024] {
            guide.addEllipse(in: CGRect(x: 0.5 - r, y: 0.5 - r, width: 2 * r, height: 2 * r))
        }
        if spending.isEmpty {
            for i in 0..<6 { guide.addPath(Self.lines(angle: Double(i) / 6 * 2 * .pi, halfWidth: .pi / 6, reach: 0.3)) }
        }
        self.guide = guide
    }

    static let base = 0.17, top = 0.455
    static let lineCount = 12, samples = 96

    /// Twelve nested engraved lines, mirrored about the lobe's axis, meeting on the base circle at its edges.
    /// `wave` runs a ripple through the lines once per whole step; at whole numbers the lines are at rest.
    static func lines(angle: Double, halfWidth: Double, reach: Double, wave: Double = 0) -> Path {
        var path = Path()
        let span = reach - base
        let swell = 1 + 1.2 * sin(.pi * (wave - wave.rounded(.down)))
        for k in 0..<lineCount {
            let scale = 1 - Double(k) * 0.075
            for s in 0...samples {
                let u = (Double(s) / Double(samples) * 2 - 1) * .pi / 2
                let ripple = 0.009 * swell * cos(u) * cos(14 * abs(u) + Double(k) * 0.9 - 2 * .pi * wave) * min(1, span * 8)
                let p = point(angle + u * 2 / .pi * halfWidth, base + span * scale * pow(cos(u), 2) + ripple)
                s == 0 ? path.move(to: p) : path.addLine(to: p)
            }
        }
        return path
    }

    static func outline(angle: Double, halfWidth: Double, reach: Double) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0.5, y: 0.5))
        for s in 0...samples {
            let u = (Double(s) / Double(samples) * 2 - 1) * .pi / 2
            path.addLine(to: point(angle + u * 2 / .pi * halfWidth, base + (reach - base) * pow(cos(u), 2)))
        }
        path.closeSubpath()
        return path
    }

    static func slice(angle: Double, halfWidth: Double) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0.5, y: 0.5))
        for s in 0...samples {
            path.addLine(to: point(angle - halfWidth + 2 * halfWidth * Double(s) / Double(samples), 0.5))
        }
        path.closeSubpath()
        return path
    }

    /// Angle clockwise from 12 o'clock, radius in the unit square.
    static func point(_ angle: Double, _ r: Double) -> CGPoint {
        CGPoint(x: 0.5 + r * sin(angle), y: 0.5 - r * cos(angle))
    }

    static func fit(_ rect: CGRect) -> CGAffineTransform {
        let side = min(rect.width, rect.height)
        return CGAffineTransform(translationX: rect.midX - side / 2, y: rect.midY - side / 2).scaledBy(x: side, y: side)
    }
}

extension RosetteGeometry.Lobe {
    /// "31% of spending".
    public func shareText(locale: Locale) -> String {
        String(localized: "rosette.share \(share.formatted(.percent.precision(.fractionLength(0)).locale(locale)))", bundle: .module)
    }

    /// "+12% vs last month", or that it is new or unchanged.
    public func deltaText(locale: Locale) -> String {
        guard previousMinor > 0 else { return String(localized: "rosette.delta.new", bundle: .module) }
        let change = Double(spentMinor) / Double(previousMinor) - 1
        guard abs(change) >= 0.01 else { return String(localized: "rosette.delta.same", bundle: .module) }
        let text = change.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always()).locale(locale))
        if let comparedRange {
            let days = (comparedRange.lowerBound..<comparedRange.upperBound).formatted(.interval.month(.abbreviated).day().locale(locale))
                // Word joiners keep "1–7" from breaking at the dash.
                .replacingOccurrences(of: "–", with: "\u{2060}–\u{2060}")
            return String(localized: "rosette.delta.range \(text) \(days)", bundle: .module)
        }
        return String(localized: "rosette.delta \(text)", bundle: .module)
    }
}

extension RosetteGeometry.FamilyTotal {
    /// "29% of spending".
    public func shareText(locale: Locale) -> String {
        String(localized: "rosette.share \(share.formatted(.percent.precision(.fractionLength(0)).locale(locale)))", bundle: .module)
    }
}

extension RosetteGeometry {
    /// "64% of income".
    public func incomeText(locale: Locale) -> String? {
        incomeShare.map { String(localized: "rosette.income \($0.formatted(.percent.precision(.fractionLength(0)).locale(locale)))", bundle: .module) }
    }

    /// One family's spending: what its chips and the centre card show.
    public struct FamilyTotal: Sendable, Equatable {
        public let family: CategoryFamily
        public let spentMinor: Int
        /// Of the month's categorised spending, 0…1.
        public let share: Double
    }

    /// Totals per family in lobe order, each once.
    public var familyTotals: [FamilyTotal] {
        families.map { family in
            let members = lobes.filter { $0.family == family }
            return FamilyTotal(family: family, spentMinor: members.map(\.spentMinor).reduce(0, +), share: members.map(\.share).reduce(0, +))
        }
    }

    public func total(of family: CategoryFamily) -> FamilyTotal? { familyTotals.first { $0.family == family } }

    /// Families in lobe order, each once.
    public var families: [CategoryFamily] {
        var seen: [CategoryFamily] = []
        for lobe in lobes { if let f = lobe.family, !seen.contains(f) { seen.append(f) } }
        return seen
    }
}

/// What a running bank sync does to the rosette.
public enum RosetteSync: Sendable, Equatable {
    case none
    /// A sync runs out of sight: still, on the data from the sync's start.
    case held
    /// A sync runs on a visible screen in the foreground: the only loop in the app, a slow turn with breathing fins.
    case turning
}

/// The rosette, drawn in on open, morphed on data change, then still.
/// With a selection binding each lobe is a button and an accessibility element.
public struct RosetteView: View {
    let geometry: RosetteGeometry
    let selection: Binding<String?>?
    let highlight: CategoryFamily?
    let drawsIn: Bool
    let sync: RosetteSync
    let pullTurn: Double
    let onDraw: () -> Void
    @State private var replay = 0
    /// The data at the sync's start; the fins settle into the new data once it ends.
    @State private var held: RosetteGeometry?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    public init(
        _ geometry: RosetteGeometry, selection: Binding<String?>? = nil, highlight: CategoryFamily? = nil, drawsIn: Bool = true, sync: RosetteSync = .none,
        pullTurn: Double = 0, onDraw: @escaping () -> Void = {}
    ) {
        self.geometry = geometry
        self.selection = selection
        self.highlight = highlight
        self.drawsIn = drawsIn
        self.sync = sync
        self.pullTurn = pullTurn
        self.onDraw = onDraw
    }

    var shown: RosetteGeometry { held ?? geometry }

    public var body: some View {
        RosetteDrawing(
            geometry: shown, selection: sync == .none ? selection : nil, highlight: highlight, sync: sync, pullTurn: pullTurn,
            startsDrawn: reduceMotion || !(drawsIn || replay > 0)
        )
            .id(replay)
            .onAppear { if drawsIn { onDraw() } }
            .onChange(of: sync == .none, initial: true) { _, idle in held = idle ? nil : geometry }
            // The first data of an empty month grows in like an open.
            .onChange(of: shown.lobes.isEmpty) { wasEmpty, isEmpty in
                if wasEmpty, !isEmpty, !reduceMotion { replay += 1 }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(Text("rosette.label \(shown.lobes.count)", bundle: .module))
            .accessibilityChartDescriptor(RosetteDescriptor(lobes: shown.lobes, locale: locale))
    }
}

struct RosetteDrawing: View {
    let geometry: RosetteGeometry
    let selection: Binding<String?>?
    let highlight: CategoryFamily?
    let sync: RosetteSync
    /// Degrees from the pull, on top of the sync pose.
    let pullTurn: Double
    /// The last pull angle, so the spin can start from it when the pull lets go into a sync.
    @State private var lastPull: Double = 0
    @State private var progress: Double
    @State private var symbolsShown: Bool
    /// Whole steps; each event adds one, so a wave runs through the lines once.
    @State private var waves: Double = 0
    /// Degrees; the rosette turns into place while it draws in.
    @State private var turn: Double
    /// The lobe under a gliding finger; nil when not gliding, so taps make no haptic.
    @State private var glided: String?
    /// Set while the sync loop runs; the pose is computed from it per frame, never stored.
    @State private var spinStart: Date?
    /// Degrees the spin began at: the pull angle it continues.
    @State private var spinFrom: Double = 0
    /// The spin began from a pull, so it starts with a flick.
    @State private var spinKick = false
    /// Full frame rate while the flick is fast; 30 fps is enough for the slow turn.
    @State private var flicking = false
    /// The pose when the loop is not running; animates to still as a sync ends.
    @State private var rest = SyncPose.still
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    init(geometry: RosetteGeometry, selection: Binding<String?>?, highlight: CategoryFamily? = nil, sync: RosetteSync = .none, pullTurn: Double = 0, startsDrawn: Bool) {
        self.geometry = geometry
        self.selection = selection
        self.highlight = highlight
        self.sync = sync
        self.pullTurn = pullTurn
        _progress = State(initialValue: startsDrawn ? 1 : 0)
        _symbolsShown = State(initialValue: startsDrawn)
        _turn = State(initialValue: startsDrawn ? 0 : -20)
    }

    var selected: String? { selection?.wrappedValue }
    var moving: Bool { sync == .turning && !reduceMotion }
    /// The pull's share of the angle. Held while the spin takes it over: dropped a frame early, it would ease out on top of the spin.
    var pulled: Double { spinStart != nil ? 0 : moving ? handedOver : pullTurn }
    private var handedOver: Double { pullTurn != 0 ? pullTurn : lastPull }

    var body: some View {
        // Ticks only while a sync turns the rosette; paused, it draws nothing new.
        TimelineView(.animation(minimumInterval: flicking ? nil : 1.0 / 30, paused: spinStart == nil)) { context in
            drawing(spinStart.map { SyncPose(elapsed: context.date.timeIntervalSince($0), count: geometry.lobes.count, startTurn: spinFrom, kick: spinKick) } ?? rest)
        }
        .onAppear {
            guard progress < 1 else { return }
            withAnimation(.linear(duration: 1)) { progress = 1 }
            withAnimation(.easeOut(duration: 1.5)) { turn = 0 }
            withAnimation(.easeInOut(duration: 1.5)) { waves += 1 }
            // After the last fin has finished growing, so no symbol sits at a fin still on its way out.
            withAnimation(.easeIn(duration: 0.2).delay(1.0)) { symbolsShown = true }
        }
        .onChange(of: geometry) {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.5)) { waves += 1 }
        }
        .onChange(of: pullTurn) { _, new in if new != 0 { lastPull = new } }
        .onChange(of: moving, initial: true) { _, moving in
            if moving {
                rest = .still
                spinFrom = handedOver
                spinKick = spinFrom != 0
                lastPull = 0
                spinStart = .now
                if spinKick {
                    flicking = true
                    Task {
                        try? await Task.sleep(for: .seconds(SyncPose.flickTime))
                        flicking = false
                    }
                }
                return
            }
            guard let start = spinStart else { return }
            spinStart = nil
            // Leaving the screen stops at once; the end of a sync winds forward to rest while the fins settle.
            guard sync == .none, !reduceMotion else {
                rest = .still
                return
            }
            let pose = SyncPose(elapsed: Date.now.timeIntervalSince(start), count: geometry.lobes.count, startTurn: spinFrom, kick: spinKick)
            rest = pose
            let target = (pose.turn / 360).rounded(.up) * 360
            withAnimation(.easeInOut(duration: 0.6 + (target - pose.turn) / 360)) {
                rest = SyncPose(turn: target)
            } completion: {
                if spinStart == nil { rest = .still }
            }
        }
    }

    private func drawing(_ pose: SyncPose) -> some View {
        ZStack {
            engraving(pose)
            GeometryReader { proxy in
                let fit = RosetteGeometry.fit(CGRect(origin: .zero, size: proxy.size))
                let side = fit.a
                symbols(fit: fit, side: side, pose: pose)
                if let selection {
                    ZStack { targets(fit: fit, side: side, selection: selection) }
                        .frame(width: proxy.size.width, height: proxy.size.height)
                        .contentShape(.rect)
                    #if os(iOS)
                        // Hold, then glide: UIKit's long press wins over the list's scroll, as context menus do.
                        .gesture(GlideRecognizer { point in glide(to: point, in: proxy.size, selection: selection) })
                    #endif
                }
            }
        }
        .sensoryFeedback(.selection, trigger: glided) { _, new in new != nil }
        .rotationEffect(.degrees(turn + pose.turn + pulled))
        .aspectRatio(1, contentMode: .fit)
    }

    private func engraving(_ pose: SyncPose) -> some View {
        ZStack {
            GuideShape(path: geometry.guide, progress: progress)
                .stroke(Color.accent.opacity(0.45), lineWidth: 0.6)
            ForEach(Array(geometry.lobes.enumerated()), id: \.element.key) { i, lobe in
                LobeLayer(lobe: lobe, index: i, count: geometry.lobes.count, progress: progress, wave: waves, selected: selected, group: highlight, breath: pose.breath(i))
                    .equatable()
                    .transition(.opacity)
            }
        }
        .animation(Motion.reveal.unless(reduceMotion), value: geometry)
        .animation(Motion.quick.unless(reduceMotion), value: selected)
        .animation(Motion.quick.unless(reduceMotion), value: highlight)
        // Flattened while still: stroking every fin each frame made scrolling past the rosette hitch. Not while the
        // sync spins, where every frame would re-stroke all fins; unflattened, the turn stays a transform.
        .modifier(Flattened(spinStart == nil))
    }

    private func symbols(fit: CGAffineTransform, side: CGFloat, pose: SyncPose) -> some View {
        let center = CGPoint(x: 0.5, y: 0.5).applying(fit)
        return ForEach(Array(geometry.lobes.enumerated()).filter { $1.showsSymbol || $1.key == selected }, id: \.element.key) { i, lobe in
            Image(systemName: CategoryStyle.symbol(lobe.key))
                .font(.system(size: side * 0.045, weight: .semibold))
                .foregroundStyle(CategoryStyle.ink(lobe.key))
                .opacity(!symbolsShown ? 0 : (selected == nil || selected == lobe.key) && (highlight == nil || highlight == lobe.family) ? 1 : 0.25)
                // The rosette's turn carries the position round with the fin; this keeps the glyph upright.
                .rotationEffect(.degrees(-(turn + pose.turn + pulled)))
                .position(center)
                // Follows the fin's angle and reach (animated like the lobe itself) and its breath.
                .modifier(SymbolPlacement(angle: lobe.angle, reach: lobe.reach, breath: pose.breath(i), fit: fit))
                .transition(.opacity)
                .accessibilityHidden(true)
        }
        .animation(Motion.reveal.unless(reduceMotion), value: geometry)
    }

    /// Picks the lobe under a held finger; nil ends the glide.
    private func glide(to point: CGPoint?, in size: CGSize, selection: Binding<String?>) {
        guard let point, !geometry.lobes.isEmpty else {
            // Lifting after a glide returns to the month's total; a tap keeps its selection.
            if glided != nil { selection.wrappedValue = nil }
            glided = nil
            return
        }
        // Clockwise from 12 o'clock, shifted half a lobe so each lobe's slice is centred on its axis.
        let step = 2 * Double.pi / Double(geometry.lobes.count)
        let angle = atan2(point.x - size.width / 2, size.height / 2 - point.y)
        let turned = (angle + step / 2 + 2 * .pi).truncatingRemainder(dividingBy: 2 * .pi)
        let key = geometry.lobes[min(Int(turned / step), geometry.lobes.count - 1)].key
        if glided != key {
            glided = key
            selection.wrappedValue = key
        }
    }

    /// One tap target and accessibility element per lobe, framed to the lobe so touch exploration finds it.
    private func targets(fit: CGAffineTransform, side: CGFloat, selection: Binding<String?>) -> some View {
        ForEach(geometry.lobes) { lobe in
            let box = lobe.hit.boundingRect
            let isSelected = selection.wrappedValue == lobe.key
            Color.clear
                .frame(width: box.width * side, height: box.height * side)
                .contentShape(BoxedPath(path: lobe.hit, box: box))
                .position(CGPoint(x: box.midX, y: box.midY).applying(fit))
                .onTapGesture { selection.wrappedValue = isSelected ? nil : lobe.key }
                .accessibilityElement()
                .accessibilityLabel(CategoryStyle.name(lobe.key))
                .accessibilityValue(
                    [Money.uah(lobe.spentMinor).formatted(locale: locale), lobe.shareText(locale: locale), lobe.deltaText(locale: locale)]
                        .joined(separator: ", "))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { selection.wrappedValue = isSelected ? nil : lobe.key }
        }
    }
}

/// Moves a view from the rosette's centre to a fin's tip; angle and reach animate with the fin's own shape.
struct SymbolPlacement: GeometryEffect {
    var angle: Double
    var reach: Double
    let breath: Double
    let fit: CGAffineTransform

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(angle, reach) }
        set {
            angle = newValue.first
            reach = newValue.second
        }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let tip = RosetteGeometry.point(angle, reach * breath + 0.035)
        let at = tip.applying(fit), centre = CGPoint(x: 0.5, y: 0.5).applying(fit)
        return ProjectionTransform(CGAffineTransform(translationX: at.x - centre.x, y: at.y - centre.y))
    }
}

/// One fin; equal while only the sync pose changes, so the loop never re-evaluates or rebuilds it.
struct LobeLayer: View, Equatable {
    let lobe: RosetteGeometry.Lobe
    let index: Int
    let count: Int
    let progress: Double
    let wave: Double
    let selected: String?
    var group: CategoryFamily?
    var breath = 1.0

    var body: some View {
        let ink = CategoryStyle.ink(lobe.key)
        let dimmed = (selected != nil && selected != lobe.key) || (group != nil && group != lobe.family)
        ZStack {
            if selected == lobe.key {
                LobeShape(lobe: lobe, index: index, count: count, progress: progress, wave: wave, breath: breath, outlined: true)
                    .fill(ink.opacity(0.14))
            }
            LobeShape(lobe: lobe, index: index, count: count, progress: progress, wave: wave, breath: breath)
                .stroke(ink.opacity(dimmed ? 0.25 : 0.85), lineWidth: selected == lobe.key ? 0.9 : 0.6)
        }
    }

    // Compares the lobe's numbers, not its paths, which follow from them.
    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.lobe.key == b.lobe.key && a.lobe.angle == b.lobe.angle && a.lobe.halfWidth == b.lobe.halfWidth && a.lobe.reach == b.lobe.reach
            && a.index == b.index && a.count == b.count && a.progress == b.progress && a.wave == b.wave && a.selected == b.selected && a.group == b.group && a.breath == b.breath
    }
}

/// The sync loop at a moment: the whole rosette's turn and each fin's breath.
struct SyncPose: Equatable {
    /// Degrees.
    var turn: Double = 0
    var breaths: [Double] = []

    static let still = SyncPose()

    func breath(_ index: Int) -> Double { index < breaths.count ? breaths[index] : 1 }

    /// Degrees per second of the steady turn, and of the flick a released pull starts with.
    static let speed = 4.0
    static let flickSpeed = 240.0
    /// The flick's decay time; it is spent after about three of them.
    static let flickDecay = 0.5
    static var flickTime: Double { 3 * flickDecay }

    /// A full turn in 90 s; each fin swells up to 4% on its own 2.6–3.8 s rhythm, easing in over the first 1.5 s.
    /// With a kick it starts at the flick speed and slows like a wheel to the steady turn, with no jump in angle or speed.
    init(elapsed: TimeInterval, count: Int, startTurn: Double = 0, kick: Bool = false) {
        let t = max(0, elapsed)
        let flick = kick ? (Self.flickSpeed - Self.speed) * Self.flickDecay * (1 - exp(-t / Self.flickDecay)) : 0
        turn = startTurn + t * Self.speed + flick
        let depth = 0.04 * min(1, t / 1.5)
        breaths = (0..<count).map { i in
            1 + depth * sin(2 * .pi * t / (2.6 + 1.2 * Double((i * 3) % 7) / 6))
        }
    }

    init(turn: Double = 0, breaths: [Double] = []) {
        self.turn = turn
        self.breaths = breaths
    }
}

#if os(iOS)
    /// A long press that reports where the finger is from the moment the hold is recognised.
    struct GlideRecognizer: UIGestureRecognizerRepresentable {
        let moved: (CGPoint?) -> Void

        func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
            let recognizer = UILongPressGestureRecognizer()
            recognizer.minimumPressDuration = 0.25
            return recognizer
        }

        func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
            switch recognizer.state {
            case .began, .changed: moved(context.converter.localLocation)
            default: moved(nil)
            }
        }
    }
#endif

/// A lobe's lines, or its wedge when outlined; cached paths at rest, computed only while it grows or morphs.
struct LobeShape: Shape {
    let lobe: RosetteGeometry.Lobe
    let index: Int
    let count: Int
    var angle: Double
    var halfWidth: Double
    var reach: Double
    var progress: Double
    var wave: Double
    /// Scales the reach only; the fin's base stays on the inner circle.
    var breath = 1.0
    var outlined = false

    init(lobe: RosetteGeometry.Lobe, index: Int, count: Int, progress: Double, wave: Double, breath: Double = 1, outlined: Bool = false) {
        self.lobe = lobe
        self.index = index
        self.count = count
        angle = lobe.angle
        halfWidth = lobe.halfWidth
        reach = lobe.reach
        self.progress = progress
        self.wave = wave
        self.breath = breath
        self.outlined = outlined
    }

    var animatableData: AnimatablePair<AnimatablePair<Double, Double>, AnimatablePair<AnimatablePair<Double, Double>, Double>> {
        get { AnimatablePair(AnimatablePair(angle, halfWidth), AnimatablePair(AnimatablePair(reach, progress), wave)) }
        set {
            angle = newValue.first.first
            halfWidth = newValue.first.second
            reach = newValue.second.first.first
            progress = newValue.second.first.second
            wave = newValue.second.second
        }
    }

    /// Lobes grow one by one after the base rings, all done within the second.
    var growth: Double {
        guard progress < 1 else { return 1 }
        let start = count > 1 ? 0.25 + 0.45 * Double(index) / Double(count - 1) : 0.25
        let t = min(1, max(0, (progress - start) / 0.3))
        return t * t * (3 - 2 * t)
    }

    func path(in rect: CGRect) -> Path {
        let g = growth
        let unit: Path
        if g == 1, breath == 1, angle == lobe.angle, halfWidth == lobe.halfWidth, reach == lobe.reach, wave == wave.rounded(.down) {
            unit = outlined ? lobe.outline : lobe.lines
        } else {
            let r = RosetteGeometry.base + (reach * breath - RosetteGeometry.base) * g
            unit = outlined
                ? RosetteGeometry.outline(angle: angle, halfWidth: halfWidth, reach: r)
                : RosetteGeometry.lines(angle: angle, halfWidth: halfWidth, reach: r, wave: wave)
        }
        return unit.applying(RosetteGeometry.fit(rect))
    }
}

/// The base rings, drawn in over the first third.
struct GuideShape: Shape {
    let path: Path
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        (progress < 1 ? path.trimmedPath(from: 0, to: min(1, progress / 0.3)) : path).applying(RosetteGeometry.fit(rect))
    }
}

/// A unit-square path shown inside a frame sized to `box`.
struct BoxedPath: Shape {
    let path: Path
    let box: CGRect

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / max(box.width, .ulpOfOne)
        return path.applying(CGAffineTransform(scaleX: scale, y: scale).translatedBy(x: -box.minX, y: -box.minY))
    }
}

/// Which colour is which family; a chip highlights its family's fins and puts its total in the centre.
public struct RosetteLegend: View {
    let totals: [RosetteGeometry.FamilyTotal]
    let selection: Binding<CategoryFamily?>?
    @ScaledMetric(relativeTo: .caption) private var dot = 8.0
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ geometry: RosetteGeometry, selection: Binding<CategoryFamily?>? = nil) {
        totals = geometry.familyTotals
        self.selection = selection
    }

    public var body: some View {
        // One centred row; only the chips that don't fit wrap onto the next.
        ChipRows { items }
        .font(.caption)
        .foregroundStyle(Color.textSecondary)
        // Without a binding the chips are only a key to the colours; VoiceOver has the fins.
        .accessibilityHidden(selection == nil)
    }

    private var items: some View {
        ForEach(totals, id: \.family) { total in
            let family = total.family
            let isSelected = selection?.wrappedValue == family
            let chip = HStack(spacing: 4) {
                Circle().fill(family.ink).frame(width: dot, height: dot)
                Text(family.name)
            }
            if let selection {
                Button {
                    withAnimation(Motion.quick.unless(reduceMotion)) { selection.wrappedValue = isSelected ? nil : family }
                } label: {
                    chip
                        .padding(.horizontal, 8)
                        // HIG: a 44 pt tall target, though the chip itself stays a caption.
                        .frame(minHeight: 44)
                        .background { if isSelected { Capsule().fill(family.ink.opacity(0.14)).overlay(Capsule().stroke(family.ink, lineWidth: 1)).padding(.vertical, 6) } }
                        .foregroundStyle(isSelected ? Color.ink : Color.textSecondary)
                        .fontWeight(isSelected ? .semibold : .regular)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: "\(family.name), \(Money.uah(total.spentMinor).formatted(locale: locale)), \(total.shareText(locale: locale))"))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            } else {
                chip.padding(.horizontal, 6)
            }
        }
    }
}

/// Centred rows: as many chips as fit on each, the rest wrap below.
struct ChipRows: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: rows.map(\.width).max() ?? 0, height: rows.reduce(0) { $0 + $1.height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.midX - row.width / 2
            for (index, size) in row.items {
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width
            }
            y += row.height
        }
    }

    private struct Row {
        var items: [(Int, CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if !row.items.isEmpty && row.width + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.items.append((index, size))
            row.width += size.width
            row.height = max(row.height, size.height)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}

/// Audio Graph and VoiceOver's chart rotor: one data point per lobe, in card order.
struct RosetteDescriptor: AXChartDescriptorRepresentable {
    let lobes: [RosetteGeometry.Lobe]
    let locale: Locale

    func makeChartDescriptor() -> AXChartDescriptor {
        let locale = locale
        let names = lobes.map { CategoryStyle.name($0.key) }
        let top = Double(lobes.map(\.spentMinor).max() ?? 0) / 100
        let x = AXCategoricalDataAxisDescriptor(title: String(localized: "rosette.axis.category", bundle: .module), categoryOrder: names)
        let y = AXNumericDataAxisDescriptor(
            title: String(localized: "rosette.axis.spent", bundle: .module), range: 0...max(1, top), gridlinePositions: []
        ) { Money.uah(Int(($0 * 100).rounded())).formatted(locale: locale) }
        let title = String(localized: "rosette.label \(lobes.count)", bundle: .module)
        let series = AXDataSeriesDescriptor(
            name: title, isContinuous: false,
            dataPoints: zip(names, lobes).map { AXDataPoint(x: $0, y: Double($1.spentMinor) / 100) })
        return AXChartDescriptor(title: title, summary: nil, xAxis: x, yAxis: y, additionalAxes: [], series: [series])
    }
}

#Preview {
    @Previewable @State var selection: String?
    let geometry = RosetteGeometry(
        categories: [
            ("groceries", 1_200_00, 1_000_00), ("rent", 800_00, 800_00), ("eatingOut", 400_00, 0),
            ("subscriptions", 300_00, 350_00), ("gifts", 120_00, 0), ("other", 90_00, 40_00),
        ],
        spentMinor: 2_910_00, incomeMinor: 4_500_00)
    VStack {
        RosetteView(geometry, selection: $selection)
        RosetteLegend(geometry)
    }
    .padding()
    .background(.leather)
}

/// One Metal-drawn layer instead of a layer per stroke.
private struct Flattened: ViewModifier {
    let isOn: Bool

    init(_ isOn: Bool) { self.isOn = isOn }

    func body(content: Content) -> some View {
        if isOn { content.drawingGroup() } else { content }
    }
}
