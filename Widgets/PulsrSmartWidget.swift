import SwiftUI
import WidgetKit

/// The Home Screen widget, design "D · Smart": one widget whose content follows the moment (workout,
/// weigh-in morning, evening, the day). It reads only the snapshot the app writes into the App Group.
struct PulsrSmartWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetSnapshotStore.widgetKind, provider: SmartTimelineProvider()) { entry in
            SmartWidgetEntryView(entry: entry)
        }
        .configurationDisplayName(L("Your day"))
        .description(L("Recovery and strain during the day, your workout while you train, bedtime in the evening and your weight on weigh-in mornings."))
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct SmartEntry: TimelineEntry {
    var date: Date
    var content: SmartWidgetContent
    var relevance: TimelineEntryRelevance?
}

struct SmartTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> SmartEntry {
        let now = Date.now
        return SmartEntry(date: now, content: SmartWidgetContent(date: now, snapshot: .sample(now: now), state: .today,
                                                                 isStale: false, isPlaceholder: true))
    }

    /// The gallery shows example numbers; on the Home Screen, the real snapshot.
    func getSnapshot(in context: Context, completion: @escaping (SmartEntry) -> Void) {
        let now = Date.now
        let snapshot = context.isPreview ? (WidgetSnapshotStore.load() ?? .sample(now: now)) : WidgetSnapshotStore.load()
        completion(SmartEntry(date: now, content: SmartWidgetContent(snapshot: snapshot, at: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SmartEntry>) -> Void) {
        let now = Date.now
        let calendar = Calendar.current
        let snapshot = WidgetSnapshotStore.load()
        let entries = WidgetTimelinePlanner.entries(snapshot, now: now, calendar: calendar).map { planned in
            SmartEntry(date: planned.date,
                       content: SmartWidgetContent(date: planned.date, snapshot: snapshot, state: planned.state, isStale: planned.isStale),
                       relevance: Self.relevance(planned.state))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(WidgetTimelinePlanner.refreshInterval))))
    }

    /// For Smart Stacks: a workout in progress matters most, then a weigh-in morning and the evening.
    static func relevance(_ state: WidgetState) -> TimelineEntryRelevance {
        switch state {
        case .workout: return TimelineEntryRelevance(score: 1)
        case .body: return TimelineEntryRelevance(score: 0.6)
        case .evening: return TimelineEntryRelevance(score: 0.5)
        case .today: return TimelineEntryRelevance(score: 0.3)
        case .noData: return TimelineEntryRelevance(score: 0)
        }
    }
}

struct SmartWidgetEntryView: View {
    var entry: SmartEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        SmartWidgetView(content: entry.content, family: family)
            .containerBackground(for: .widget) { SmartWidgetBackground() }
    }
}

#if DEBUG
private extension SmartEntry {
    init(sample i: Int) {
        let c = SmartWidgetSamples.all()[i].content
        self.init(date: c.date, content: c)
    }
}

#Preview("Small", as: .systemSmall) {
    PulsrSmartWidget()
} timeline: {
    SmartEntry(sample: 0)
    SmartEntry(sample: 1)
    SmartEntry(sample: 2)
    SmartEntry(sample: 3)
    SmartEntry(sample: 4)
    SmartEntry(sample: 5)
    SmartEntry(sample: 6)
    SmartEntry(sample: 7)
    SmartEntry(sample: 8)
}

#Preview("Medium", as: .systemMedium) {
    PulsrSmartWidget()
} timeline: {
    SmartEntry(sample: 0)
    SmartEntry(sample: 1)
    SmartEntry(sample: 2)
    SmartEntry(sample: 3)
    SmartEntry(sample: 4)
    SmartEntry(sample: 5)
    SmartEntry(sample: 6)
    SmartEntry(sample: 7)
    SmartEntry(sample: 8)
}
#endif
