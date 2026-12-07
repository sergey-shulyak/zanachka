#if os(iOS)
    import DesignSystem
    import Domain
    import SwiftUI
    import WidgetKit

    struct SnapshotEntry: TimelineEntry {
        let date: Date
        let snapshot: WidgetSnapshot?
    }

    /// Reads only the snapshot file; the app asks for a reload after each sync, so there is no schedule.
    struct SnapshotProvider: TimelineProvider {
        func placeholder(in context: Context) -> SnapshotEntry { SnapshotEntry(date: Date(), snapshot: .preview) }

        func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
            completion(SnapshotEntry(date: Date(), snapshot: context.isPreview ? .preview : WidgetSnapshot.load()))
        }

        func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
            completion(
                Timeline(entries: [SnapshotEntry(date: Date(), snapshot: WidgetSnapshot.load())], policy: .never))
        }
    }

    /// Home screen: the month at a glance. Lock screen: the next payment, never an amount.
    public struct MonthWidget: Widget {
        public init() {}

        public var body: some WidgetConfiguration {
            StaticConfiguration(kind: WidgetSnapshot.widgetKind, provider: SnapshotProvider()) { entry in
                MonthWidgetView(snapshot: entry.snapshot)
                    .containerBackground(.leather, for: .widget)
            }
            .configurationDisplayName(Text("widget.month.name", bundle: .module))
            .description(Text("widget.month.description", bundle: .module))
            .supportedFamilies([
                .systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline,
            ])
        }
    }

    struct MonthWidgetView: View {
        let snapshot: WidgetSnapshot?
        @Environment(\.widgetFamily) private var family

        var body: some View {
            if let snapshot {
                switch family {
                case .accessoryCircular:
                    NextDayCircle(payment: snapshot.nextPayment, month: snapshot.month).widgetURL(AppLink.upcoming)
                case .accessoryRectangular:
                    NextPaymentLines(payment: snapshot.nextPayment, month: snapshot.month).widgetURL(AppLink.upcoming)
                case .accessoryInline:
                    NextPaymentInline(payment: snapshot.nextPayment, month: snapshot.month).widgetURL(AppLink.upcoming)
                case .systemSmall:
                    CategoryShares(snapshot: snapshot).widgetURL(AppLink.month)
                case .systemMedium:
                    HStack(alignment: .top, spacing: 16) {
                        CategoryShares(snapshot: snapshot)
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text("widget.next", bundle: .module)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.ink)
                                .lineLimit(1)
                                .padding(.bottom, 6)
                            NextPaymentLines(
                                payment: snapshot.nextPayment, month: snapshot.month, onHomeScreen: true,
                                amount: snapshot.nextPayment?.amountMinor)
                            Spacer(minLength: 0)
                            Synced(date: snapshot.syncedAt)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // The two halves open their own tabs.
                        .overlay { Link(destination: AppLink.upcoming) { Color.clear.contentShape(.rect) } }
                    }
                    .widgetURL(AppLink.month)
                default: CategoryShares(snapshot: snapshot).widgetURL(AppLink.month)
                }
            } else {
                Text("widget.empty", bundle: .module)
                    .font(family == .systemSmall || family == .systemMedium ? .subheadline : .caption)
                    .foregroundStyle(family == .systemSmall || family == .systemMedium ? Color.ink : .primary)
            }
        }
    }

    /// Small widget and the medium one's left half: categories most spent first with their share; amounts under the names only while they are on.
    struct CategoryShares: View {
        let snapshot: WidgetSnapshot

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                SpentIn(month: snapshot.month)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.bottom, 4)
                ForEach(snapshot.categories.prefix(snapshot.showsAmounts ? 3 : 4), id: \.key) { category in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: CategoryStyle.symbol(category.key))
                            .foregroundStyle(CategoryStyle.ink(category.key))
                            .widgetAccentable()
                            .frame(width: 20)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(CategoryStyle.name(category.key)).lineLimit(1)
                            if let spent = category.spentMinor {
                                Text(Money.uah(abs(spent)).formatted())
                                    .font(.caption)
                                    .foregroundStyle(Color.textSecondary)
                                    .lineLimit(1)
                                    .privacySensitive()
                            }
                        }
                        Spacer(minLength: 4)
                        if let share = category.share {
                            Text(Double(share) / 1000, format: .percent.precision(.fractionLength(0)))
                                .monospacedDigit()
                                .fontDesign(.rounded)
                        }
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.ink)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// "Spent in December".
    struct SpentIn: View {
        let month: MonthKey

        var body: some View {
            Text("widget.spentIn \(month.start, format: .dateTime.month(.wide))", bundle: .module)
        }
    }

    struct NextPaymentLines: View {
        let payment: WidgetSnapshot.Payment?
        let month: MonthKey
        /// The lock screen shows the category, never the payment's name.
        var onHomeScreen = false
        /// Only home screen widgets pass it.
        var amount: Int? = nil

        var body: some View {
            if let payment {
                VStack(alignment: .leading, spacing: 2) {
                    if onHomeScreen {
                        // StandBy shows home screen widgets on a locked phone.
                        Text(payment.description).font(.headline).lineLimit(2).privacySensitive()
                    } else {
                        Text(payment.lockScreenName).font(.headline).lineLimit(2)
                    }
                    Text(month.date(day: payment.day), format: .dateTime.day().month())
                        .font(onHomeScreen ? .subheadline : .caption)
                    if let amount {
                        Text(Money.uah(abs(amount)).formatted())
                            .font(onHomeScreen ? .subheadline : .caption)
                            .foregroundStyle(Color.textSecondary)
                            .privacySensitive()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text("widget.noPayments", bundle: .module).font(.caption)
            }
        }
    }

    struct NextPaymentInline: View {
        let payment: WidgetSnapshot.Payment?
        let month: MonthKey

        var body: some View {
            if let payment {
                Text(
                    "widget.inline \(payment.lockScreenName) \(month.date(day: payment.day), format: .dateTime.day().month())",
                    bundle: .module)
            } else {
                Text("widget.noPayments", bundle: .module)
            }
        }
    }

    struct NextDayCircle: View {
        let payment: WidgetSnapshot.Payment?
        let month: MonthKey

        var body: some View {
            ZStack {
                AccessoryWidgetBackground()
                VStack(spacing: 0) {
                    Image(systemName: "calendar.badge.clock").font(.caption2)
                    if let payment {
                        Text(payment.day, format: .number).font(.title3.weight(.semibold))
                    } else {
                        Text(verbatim: "–").font(.title3)
                    }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(
                payment.map {
                    Text(
                        "widget.inline \($0.lockScreenName) \(month.date(day: $0.day), format: .dateTime.day().month())",
                        bundle: .module)
                } ?? Text("widget.noPayments", bundle: .module))
        }
    }

    struct Synced: View {
        let date: Date?

        var body: some View {
            if let date {
                Text("widget.synced \(date, format: .dateTime.day().month().hour().minute())", bundle: .module)
                    .font(.caption2)
                    .foregroundStyle(Color.textSecondary)
            }
        }
    }

    extension WidgetSnapshot.Payment {
        var lockScreenName: String { CategoryStyle.name(categoryKey ?? "other") }
    }

    extension MonthKey {
        var start: Date { interval(in: .current).start }

        func date(day: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: year, month: month, day: day)) ?? start
        }
    }

    extension WidgetSnapshot {
        /// Gallery and placeholder: fake data, no amounts.
        static let preview = WidgetSnapshot(
            month: MonthKey(Date(), calendar: .current), syncedAt: nil, spentMinor: nil,
            categories: [
                .init(key: "groceries", spentMinor: nil, share: 340), .init(key: "eatingOut", spentMinor: nil, share: 210),
                .init(key: "transport", spentMinor: nil, share: 150), .init(key: "subscriptions", spentMinor: nil, share: 120),
                .init(key: "health", spentMinor: nil, share: 100),
            ],
            nextPayment: .init(description: "Netflix", categoryKey: "subscriptions", day: 15, amountMinor: nil))
    }

    #Preview(as: .systemMedium) {
        MonthWidget()
    } timeline: {
        SnapshotEntry(date: .now, snapshot: .preview)
    }

    #Preview("Small", as: .systemSmall) {
        MonthWidget()
    } timeline: {
        SnapshotEntry(date: .now, snapshot: .preview)
        SnapshotEntry(date: .now, snapshot: { var s = WidgetSnapshot.preview; s.spentMinor = -2_345_600; return s }())
    }
#endif
