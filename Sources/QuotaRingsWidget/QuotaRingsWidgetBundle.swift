import SwiftUI
import WidgetKit

struct SnapshotEntry: TimelineEntry {
    let date: Date
    let snapshot: Snapshot
}

struct SnapshotProvider: TimelineProvider {
    func placeholder(in context: Context) -> SnapshotEntry {
        SnapshotEntry(date: Date(), snapshot: Snapshot(generatedAt: Date(), items: QuotaCatalog.placeholders))
    }

    func getSnapshot(in context: Context, completion: @escaping (SnapshotEntry) -> Void) {
        let snapshot = context.isPreview
            ? Snapshot(generatedAt: Date(), items: QuotaCatalog.placeholders)
            : QuotaAppGroup.loadSnapshot()
        completion(SnapshotEntry(date: Date(), snapshot: snapshot))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SnapshotEntry>) -> Void) {
        let snapshot = QuotaAppGroup.loadSnapshot()
        let start = Date()
        completion(Timeline(entries: Self.entries(for: snapshot, start: start),
                            policy: .after(start.addingTimeInterval(15 * 60))))
    }

    static func entries(for snapshot: Snapshot, start: Date) -> [SnapshotEntry] {
        guard !snapshot.isEmptySnapshot else { return [SnapshotEntry(date: start, snapshot: snapshot)] }

        // 先保留陈旧切换和重置点，再用剩余帧更新倒计时。原生源最多有 7 个重置点。
        let stale = max(start, snapshot.generatedAt.addingTimeInterval(15 * 60 + 1))
        var dates: Set<Date> = [start, stale]
        let horizon = start.addingTimeInterval(30 * 60)
        for reset in snapshot.items.compactMap(\.resetsAt).sorted() where reset > start && reset <= horizon {
            dates.insert(reset)
            if dates.count == 16 { break }
        }
        let interval = dates.count <= 6 ? 90 : 120
        for seconds in stride(from: interval, through: 15 * 60, by: interval) where dates.count < 16 {
            dates.insert(start.addingTimeInterval(TimeInterval(seconds)))
        }
        return dates.sorted().map { SnapshotEntry(date: $0, snapshot: snapshot) }
    }
}

struct QuotaRingsWidget: Widget {
    let kind = "QuotaRingsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: SnapshotProvider()) { entry in
            QuotaRingsWidgetView(snapshot: entry.snapshot, now: entry.date)
        }
        .configurationDisplayName("额度圆环")
        .description("一眼看出各家 AI 额度的剩余情况。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

#if !QUOTA_RINGS_TESTS
@main
#endif
struct QuotaRingsWidgetBundle: WidgetBundle {
    var body: some Widget {
        QuotaRingsWidget()
    }
}
