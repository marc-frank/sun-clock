// The widget's views and its information line; the same rules as
// SunWidget.kt and the app's preview (lib/widget_editor.dart). Plain
// SwiftUI, so tool/ios/render_widget.swift can render them on CI.

import SwiftUI
import WidgetKit

/// Texts in the app's language, sent by the app (SharedStore.texts), with
/// English fallbacks for a widget placed before the app was opened.
struct WidgetTexts {
    let t: [String: String]

    func s(_ key: String, _ fallback: String, _ slots: [String: String] = [:]) -> String {
        var r = t[key] ?? fallback
        for (k, v) in slots { r = r.replacingOccurrences(of: "{\(k)}", with: v) }
        return r
    }
}

/// One widget's settings; keys and defaults as lib/home_widget.dart.
struct WidgetSettings {
    var clocks = "sun"
    var layout = "stacked"
    var first = "sun"
    var labels = false
    var dayNight = true
    var next = true
    var hourLength = false
    var dayLength = false
    var offset = false
    var place = false
    var switchTime = false
    var percent = false
    var progress = false
    /// "down" (what is left) or "up" (what has passed).
    var count = "down"
    var background: UInt32 = 0xFF1C_1B17
    var autoColors = true
    var timeColor: UInt32 = 0xFFFF_FFFF
    var textColor: UInt32 = 0xB3FF_FFFF

    init() {}

    init(_ d: [String: Any]) {
        func s(_ k: String, _ allowed: Set<String>, _ def: String) -> String {
            if let v = d[k] as? String, allowed.contains(v) { return v }
            return def
        }
        func b(_ k: String, _ def: Bool) -> Bool { d[k] as? Bool ?? def }
        func c(_ k: String, _ def: UInt32) -> UInt32 {
            if let n = d[k] as? NSNumber { return UInt32(truncatingIfNeeded: n.int64Value) }
            return def
        }
        clocks = s("clocks", ["sun", "local", "both"], clocks)
        layout = s("layout", ["stacked", "side"], layout)
        first = s("first", ["sun", "local"], first)
        labels = b("labels", labels)
        dayNight = b("dayNight", dayNight)
        next = b("next", next)
        hourLength = b("hourLength", hourLength)
        dayLength = b("dayLength", dayLength)
        offset = b("offset", offset)
        place = b("place", place)
        switchTime = b("switchTime", switchTime)
        percent = b("percent", percent)
        progress = b("progress", progress)
        // Settings saved before there was a direction keep their bar filling up.
        count = s("count", ["down", "up"], d["count"] != nil || !progress ? count : "up")
        background = c("background", background)
        autoColors = b("autoColors", autoColors)
        timeColor = c("timeColor", timeColor)
        textColor = c("textColor", textColor)
    }

    var both: Bool { clocks == "both" }
    var side: Bool { both && layout == "side" }
    var primaryIsSun: Bool { both ? first != "local" : clocks != "local" }
    var showsSun: Bool { clocks != "local" }
    var countsDown: Bool { count != "up" }
}

func argb(_ v: UInt32) -> Color {
    Color(.sRGB,
          red: Double((v >> 16) & 0xFF) / 255,
          green: Double((v >> 8) & 0xFF) / 255,
          blue: Double(v & 0xFF) / 255,
          opacity: Double(v >> 24) / 255)
}

/// The automatic clock colour, same rule as SunWidget.kt and the app's
/// preview: amber by day, lavender by night, and darker shades of both on a
/// light, mostly opaque background, where the bright ones would vanish.
func autoClockColor(background bg: UInt32, isDay: Bool) -> Color {
    let r = Double((bg >> 16) & 0xFF), g = Double((bg >> 8) & 0xFF), b = Double(bg & 0xFF)
    let light = bg >> 24 >= 0x80 && (299 * r + 587 * g + 114 * b) / 255_000 > 0.6
    return argb(isDay ? (light ? 0xFF8A_5100 : 0xFFFF_B300) : (light ? 0xFF28_3593 : 0xFF9F_A8DA))
}

struct SunEntry: TimelineEntry {
    let date: Date
    let reading: SunReading?
    let settings: WidgetSettings
    let texts: WidgetTexts
    let place: String
    let hasPosition: Bool
}

enum WidgetText {
    static func sun(_ r: SunReading?) -> String {
        guard let r = r else { return "--:--" }
        let total = Int(r.sunMinutes.rounded(.down))
        return String(format: "%02d:%02d", total / 60, total % 60)
    }

    /// The phone's 12/24-hour setting (part of Locale.current).
    static var uses24Hour: Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "")
            .contains("a")
    }

    /// The app's language (sent with the texts as "locale"; it can differ
    /// from the phone's) in the phone's region, so AM/PM is in the same
    /// language as the words around it, as on Android.
    static func locale(_ t: WidgetTexts) -> Locale {
        guard let lang = t.t["locale"], !lang.isEmpty else { return .current }
        let current = Locale.current as NSLocale
        if (current.object(forKey: .languageCode) as? String) == lang { return .current }
        if lang.contains("_") || lang.contains("-") { return Locale(identifier: lang) }
        let region = current.object(forKey: .countryCode) as? String
        return Locale(identifier: region.map { "\(lang)_\($0)" } ?? lang)
    }

    private static let lock = NSLock()
    private static var formatters: [String: DateFormatter] = [:]

    /// Formatters are kept: a timeline has up to 240 entries to draw. The
    /// time zone is part of the key: a formatter keeps the zone it was made
    /// in, and the extension can outlive a trip to another zone.
    private static func formatter(_ pattern: String, template: Bool, _ locale: Locale) -> DateFormatter {
        let zone = TimeZone.current
        let key = "\(locale.identifier) \(zone.identifier) \(template) \(pattern)"
        lock.lock()
        defer { lock.unlock() }
        if let f = formatters[key] { return f }
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = zone
        if template { f.setLocalizedDateFormatFromTemplate(pattern) } else { f.dateFormat = pattern }
        formatters[key] = f
        return f
    }

    /// A time with AM/PM where the phone uses 12 hours. The hour cycle is
    /// set explicitly: a locale from the app's language would ignore the
    /// phone's 24-hour switch.
    static func time(_ d: Date, _ t: WidgetTexts) -> String {
        formatter(uses24Hour ? "Hm" : "hma", template: true, locale(t)).string(from: d)
    }

    /// Large clocks leave out AM/PM (as on Android); the small one keeps it.
    static func local(_ d: Date, large: Bool, _ t: WidgetTexts) -> String {
        large ? formatter(uses24Hour ? "HH:mm" : "h:mm", template: false, locale(t)).string(from: d)
            : time(d, t)
    }

    /// How much of the current day (06:00–18:00 sun time) or night has passed.
    static func progress(_ m: Double) -> Double {
        m >= 360 && m < 1080 ? (m - 360) / 720 : ((m - 1080).truncatingRemainder(dividingBy: 1440) + 1440)
            .truncatingRemainder(dividingBy: 1440) / 720
    }

    /// The part of the day or night left (counting down) or passed (up).
    static func counted(_ c: WidgetSettings, _ m: Double) -> Double {
        c.countsDown ? 1 - progress(m) : progress(m)
    }

    /// The filled part of the bar and of the Lock Screen ring, or nil in
    /// polar day or night: the solar-time fallback has no sunrise and sunset
    /// to measure from, so there is no bar (as on Android and in the preview).
    static func bar(_ c: WidgetSettings, _ r: SunReading) -> Double? {
        r.next == nil ? nil : counted(c, r.sunMinutes)
    }

    /// "42 % of day left" and the like: the information line, and what
    /// VoiceOver says for the bar and the ring.
    static func percentText(_ t: WidgetTexts, _ c: WidgetSettings, _ r: SunReading) -> String {
        let v = ["p": "\(percent(c.countsDown, r.sunMinutes))"]
        return c.countsDown
            ? (r.isDay ? t.s("dayLeft", "{p} % of day left", v) : t.s("nightLeft", "{p} % of night left", v))
            : (r.isDay ? t.s("dayPassed", "{p} % of day passed", v) : t.s("nightPassed", "{p} % of night passed", v))
    }

    /// Sun time minus local time as the two clocks show them (whole minutes,
    /// no seconds, no rounding), wrapped to ±12 h, so the line always matches
    /// the clocks beside it. Same rule as SunWidget.kt and the preview.
    static func offsetMinutes(sunMinutes: Double, localMinutes: Int) -> Int {
        var d = (Int(sunMinutes.rounded(.down)) - localMinutes + 720) % 1440
        if d < 0 { d += 1440 }
        return d - 720
    }

    /// What VoiceOver says for the Lock Screen widgets: "Sun time 14:27",
    /// or why there is no time yet.
    static func spokenSun(_ e: SunEntry) -> String {
        let name = e.texts.s("nameSun", "Sun time")
        guard let r = e.reading else {
            return "\(name), \(e.texts.s("noPosition", "Open Sun Clock to set a location"))"
        }
        return "\(name) \(sun(r))"
    }

    /// Whole percent passed (rounded down) or left (100 minus that).
    static func percent(_ countsDown: Bool, _ m: Double) -> Int {
        let passed = min(100, max(0, Int((progress(m) * 100).rounded(.down))))
        return countsDown ? 100 - passed : passed
    }

    /// Minutes from a to b as clocks show them (the difference of their
    /// whole minutes), so a countdown steps together with the local clock.
    static func clockMinutes(from a: Int64, to b: Int64) -> Int {
        func minute(_ ms: Int64) -> Int64 { ms >= 0 ? ms / 60_000 : (ms - 59_999) / 60_000 }
        return Int(minute(b) - minute(a))
    }

    /// "45 min" or "2 h 5 min".
    static func duration(_ t: WidgetTexts, _ minutes: Int) -> String {
        let a = abs(minutes)
        return a < 60 ? t.s("minutes", "{n} min", ["n": "\(a)"])
            : t.s("hoursMinutes", "{h} h {m} min", ["h": "\(a / 60)", "m": "\(a % 60)"])
    }

    /// The information line, as SunWidget.kt builds it.
    static func detail(_ e: SunEntry) -> String {
        let t = e.texts, c = e.settings
        guard e.hasPosition, let r = e.reading else {
            return c.showsSun ? t.s("noPosition", "Open Sun Clock to set a location") : ""
        }
        var parts: [String] = []
        if c.dayNight { parts.append(r.isDay ? t.s("day", "Day") : t.s("night", "Night")) }
        if c.next {
            if let n = r.next {
                let at = time(Date(timeIntervalSince1970: Double(n.0) / 1000), t)
                parts.append(n.1 ? t.s("sunriseAt", "sunrise {time}", ["time": at])
                    : t.s("sunsetAt", "sunset {time}", ["time": at]))
            } else {
                parts.append(t.s("solar", "solar time"))
            }
        }
        // Sunrise to sunset or back; not in polar day or night.
        if let n = r.next, let p = r.prev {
            let now = Int64((e.date.timeIntervalSince1970 * 1000).rounded())
            if c.switchTime {
                if c.countsDown {
                    let d = duration(t, clockMinutes(from: now, to: n.0))
                    // Next to "sunset 17:42" a plain "in 2 h 14 min" is enough.
                    parts.append(c.next ? t.s("inDuration", "in {d}", ["d": d])
                        : n.1 ? t.s("sunriseIn", "sunrise in {d}", ["d": d])
                        : t.s("sunsetIn", "sunset in {d}", ["d": d]))
                } else {
                    let d = duration(t, clockMinutes(from: p.0, to: now))
                    parts.append(p.1 ? t.s("sinceSunrise", "{d} since sunrise", ["d": d])
                        : t.s("sinceSunset", "{d} since sunset", ["d": d]))
                }
            }
            if c.percent { parts.append(percentText(t, c, r)) }
            if c.dayLength {
                let d = duration(t, Int((Double(n.0 - p.0) / 60_000).rounded()))
                parts.append(r.isDay ? t.s("dayLength", "day lasts {d}", ["d": d])
                    : t.s("nightLength", "night lasts {d}", ["d": d]))
            }
        }
        if c.hourLength, let h = r.realMinutesPerHour {
            let n = "\(Int(h.rounded()))"
            parts.append(r.isDay ? t.s("dayHour", "day hour = {n} min", ["n": n])
                : t.s("nightHour", "night hour = {n} min", ["n": n]))
        }
        if c.offset {
            // The timeline has an entry at every real minute, so this follows
            // the local clock too.
            let cal = Calendar.current.dateComponents([.hour, .minute], from: e.date)
            let m = offsetMinutes(sunMinutes: r.sunMinutes, localMinutes: cal.hour! * 60 + cal.minute!)
            let dur = duration(t, m)
            parts.append(m > 0 ? t.s("offsetAhead", "sun time {d} ahead", ["d": dur])
                : m < 0 ? t.s("offsetBehind", "sun time {d} behind", ["d": dur])
                : t.s("offsetSame", "sun time in step"))
        }
        // Lines break only between items ("in 5 h 0 min" and "2:29 PM" stay
        // whole), after the dot, so no line starts with one; a long place
        // name may still wrap. As on Android.
        var items = parts.map { $0.replacingOccurrences(of: " ", with: "\u{00A0}") }
        if c.place && !e.place.isEmpty { items.append(e.place) }
        return items.joined(separator: "\u{00A0}· ")
    }
}

extension View {
    /// Home screen. iOS 17 draws the background itself (and leaves it out
    /// where the system wants, e.g. StandBy) and adds its content margins,
    /// 16 pt on an iPhone; before that the view paints both, with the same
    /// 16 pt (tool/ios/render_widget.swift adds them by hand too).
    @ViewBuilder func widgetBackground(_ color: Color) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            containerBackground(color, for: .widget)
        } else {
            padding(16).background(color)
        }
    }

    /// Lock Screen: no background and no margins on any iOS version
    /// (iOS 17's content margins are zero there as well).
    @ViewBuilder func accessoryBackground() -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            containerBackground(Color.clear, for: .widget)
        } else {
            self
        }
    }
}

struct HomeWidgetView: View {
    let entry: SunEntry
    /// False where the system leaves the background out (StandBy, the iPad
    /// Lock Screen): the content then sits on black or a system material.
    var backgroundShown = true

    var body: some View {
        let c = entry.settings, t = entry.texts, r = entry.reading
        // Colours picked for the background can vanish without it (black text
        // in StandBy): then use the defaults, which read well on dark.
        let shown = backgroundShown
        // iOS widgets can't show the wallpaper through: the background is
        // always opaque (the app's editor hides the opacity slider on iOS).
        let opaque = c.background | 0xFF00_0000
        let textArgb: UInt32 = shown ? c.textColor : 0xB3FF_FFFF
        let timeColor = c.autoColors || !shown
            ? autoClockColor(background: shown ? opaque : 0xFF00_0000, isDay: r?.isDay == true)
            : argb(c.timeColor)
        let textColor = argb(textArgb)
        let detail = WidgetText.detail(entry)
        var bar: Double? = nil
        if c.progress, let r = r { bar = WidgetText.bar(c, r) }

        func name(_ sun: Bool) -> String {
            sun ? t.s("nameSun", "Sun time") : t.s("nameLocal", "Local time")
        }
        /// What VoiceOver says for a clock: its name (also with the labels
        /// off), then the time; the local one with AM/PM, which the large
        /// clock leaves out. Without a reading the information line says why.
        func spoken(_ sun: Bool) -> String {
            if sun { return r == nil ? name(true) : "\(name(true)) \(WidgetText.sun(r))" }
            return "\(name(false)) \(WidgetText.local(entry.date, large: false, t))"
        }
        func clock(_ sun: Bool) -> some View {
            VStack(spacing: 0) {
                // Up to 128 pt and down to 16 pt, as on Android and in the
                // app's preview, so a big widget gets a big clock.
                Text(sun ? WidgetText.sun(r) : WidgetText.local(entry.date, large: true, t))
                    .font(.system(size: 128, weight: .medium))
                    .monospacedDigit()
                    .minimumScaleFactor(0.125)
                    .lineLimit(1)
                    .foregroundColor(timeColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if c.labels {
                    Text(name(sun)).font(.system(size: 10)).lineLimit(1).foregroundColor(textColor)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(spoken(sun)))
        }

        return VStack(spacing: 2) {
            HStack(spacing: 8) {
                clock(c.primaryIsSun)
                if c.side { clock(!c.primaryIsSun) }
            }
            if c.both && !c.side {
                let sun = !c.primaryIsSun
                HStack(spacing: 6) {
                    if c.labels { Text(name(sun)) }
                    Text(sun ? WidgetText.sun(r) : WidgetText.local(entry.date, large: false, t))
                        .monospacedDigit()
                }
                .font(.system(size: 14))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundColor(textColor)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(spoken(sun)))
            }
            if !detail.isEmpty {
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundColor(textColor)
                    .multilineTextAlignment(.center)
                    // Up to three lines, as on Android and in the app's
                    // preview: a narrow widget with several items needs them.
                    .lineLimit(3)
                    .minimumScaleFactor(0.6)
            }
            if let r = r, let p = bar {
                // Drawn by hand: ProgressView's look varies by iOS version.
                // Track and colours as on Android (SunWidget.barTrack).
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(argb((textArgb & 0xFF_FFFF) | 0x4000_0000))
                        Capsule().fill(timeColor)
                            .frame(width: g.size.width * p)
                    }
                }
                .frame(height: 4)
                .padding(.top, 2)
                .accessibilityElement()
                .accessibilityLabel(Text(WidgetText.percentText(t, c, r)))
                // The line above already says it (as on Android).
                .accessibilityHidden(c.percent)
            }
        }
        .widgetBackground(argb(opaque))
    }
}

/// HomeWidgetView, told whether the system shows the background. The
/// environment value exists from iOS 17 on, hence the separate view.
@available(iOS 17.0, macOS 14.0, *)
struct HomeWidgetView17: View {
    @Environment(\.showsWidgetContainerBackground) var backgroundShown
    let entry: SunEntry

    var body: some View {
        HomeWidgetView(entry: entry, backgroundShown: backgroundShown)
    }
}

/// Lock Screen: one line next to the date.
struct InlineWidgetView: View {
    let entry: SunEntry
    var body: some View {
        Text("☀︎ \(WidgetText.sun(entry.reading))")
            .accessibilityLabel(Text(WidgetText.spokenSun(entry)))
            .accessoryBackground()
    }
}

/// Lock Screen: the sun time inside a ring for the day or night, when the
/// bar is on (the same setting as on the home screen).
struct CircularWidgetView: View {
    let entry: SunEntry
    var body: some View {
        var ring: Double? = nil
        var value = ""
        if entry.settings.progress, let r = entry.reading, let p = WidgetText.bar(entry.settings, r) {
            ring = p
            value = WidgetText.percentText(entry.texts, entry.settings, r)
        }
        return ZStack {
            if let p = ring {
                Circle().stroke(lineWidth: 4).opacity(0.25)
                Circle()
                    .trim(from: 0, to: p)
                    .stroke(style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text(WidgetText.sun(entry.reading))
                .font(.system(size: 15, weight: .semibold))
                .monospacedDigit()
                .minimumScaleFactor(0.5)
        }
        .padding(2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(WidgetText.spokenSun(entry)))
        .accessibilityValue(Text(value))
        .accessoryBackground()
    }
}

/// Lock Screen: sun time large, the information line below.
struct RectangularWidgetView: View {
    let entry: SunEntry
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(WidgetText.sun(entry.reading))
                    .font(.system(size: 30, weight: .semibold))
                    .monospacedDigit()
                Text(entry.texts.s("nameSun", "Sun time"))
                    .font(.caption)
                    .lineLimit(1)
            }
            Text(WidgetText.detail(entry))
                .font(.caption)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessoryBackground()
    }
}
