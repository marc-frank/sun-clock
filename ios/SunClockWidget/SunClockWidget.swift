// Home-screen and Lock Screen widgets (WidgetKit). The app stores the
// position, the settings and the texts in the shared App Group
// (SharedStore); this computes sun time itself (SunCalc.swift) and hands
// WidgetKit a timeline with an entry at every sun-minute and every real
// minute for the next two hours.

import SwiftUI
import WidgetKit

struct SunProvider: TimelineProvider {
    /// A made-up reading in the user's look, for the placeholder and the
    /// widget gallery before there is a position: 14:27 on a day of 12 real
    /// hours, sunset next (Android's picker shows 14:27 as well).
    static func sample(_ date: Date = Date()) -> SunEntry {
        let now = Int64(date.timeIntervalSince1970 * 1000)
        let minute: Int64 = 60_000
        let r = SunReading(sunMinutes: 14 * 60 + 27, isDay: true, msPerSunMinute: 60_000,
                           next: (now + (18 * 60 - (14 * 60 + 27)) * minute, false),
                           prev: (now - (14 * 60 + 27 - 6 * 60) * minute, true),
                           realMinutesPerHour: 60)
        return SunEntry(date: date, reading: r, settings: WidgetSettings(SharedStore.config()),
                        texts: WidgetTexts(t: SharedStore.texts()), place: "", hasPosition: true)
    }

    func placeholder(in context: Context) -> SunEntry {
        Self.sample()
    }

    func getSnapshot(in context: Context, completion: @escaping (SunEntry) -> Void) {
        // The gallery shows a sample rather than "Open Sun Clock to set a
        // location"; a placed widget without a position still says that.
        if context.isPreview && SharedStore.position() == nil {
            completion(Self.sample())
            return
        }
        completion(entries(from: Date(), limit: 1)[0])
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SunEntry>) -> Void) {
        let list = entries(from: Date(), limit: 240)
        completion(Timeline(entries: list, policy: .after(list.last!.date)))
    }

    func entries(from start: Date, limit: Int) -> [SunEntry] {
        let pos = SharedStore.position()
        let settings = WidgetSettings(SharedStore.config())
        let texts = WidgetTexts(t: SharedStore.texts())
        let now = Int64(start.timeIntervalSince1970 * 1000)
        let data = pos.map { SolarCalc.build(lat: $0.lat, lon: $0.lon, now: now) }

        // Every real minute (for the local clock) and every sun-minute.
        let end = now + 2 * 3_600_000
        var times = Set<Int64>([now])
        var m = (now / 60_000 + 1) * 60_000
        while m < end { times.insert(m); m += 60_000 }
        if let data = data {
            var t = now
            while t < end, times.count < 600, let r = SunTime.read(t, data) {
                t = SunTime.nextMinute(after: t, r)
                times.insert(t)
            }
        }
        return times.sorted().prefix(limit).map { ms in
            SunEntry(date: Date(timeIntervalSince1970: Double(ms) / 1000),
                     reading: data.flatMap { SunTime.read(ms, $0) },
                     settings: settings, texts: texts,
                     place: pos?.label ?? "", hasPosition: pos != nil)
        }
    }
}

struct SunClockWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: SunEntry

    var body: some View {
        switch family {
        case .accessoryInline: InlineWidgetView(entry: entry)
        case .accessoryCircular: CircularWidgetView(entry: entry)
        case .accessoryRectangular: RectangularWidgetView(entry: entry)
        default:
            // From iOS 17 the view learns when the system leaves out the
            // background (StandBy) and switches to readable colours.
            if #available(iOS 17.0, *) {
                HomeWidgetView17(entry: entry)
            } else {
                HomeWidgetView(entry: entry)
            }
        }
    }
}

struct SunClockWidget: Widget {
    let kind = SharedStore.widgetKind

    var body: some WidgetConfiguration {
        let t = WidgetTexts(t: SharedStore.texts())
        return StaticConfiguration(kind: kind, provider: SunProvider()) { entry in
            SunClockWidgetView(entry: entry)
        }
        .configurationDisplayName(t.s("nameSun", "Sun time"))
        .description(t.s("description", "Sun time and local time, with sunrise, sunset and more"))
        .supportedFamilies([.systemSmall, .systemMedium,
                            .accessoryInline, .accessoryCircular, .accessoryRectangular])
    }
}

@main
struct SunClockWidgets: WidgetBundle {
    var body: some Widget {
        SunClockWidget()
    }
}
