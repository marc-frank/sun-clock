// What the app hands to the widget, in the shared App Group: the position,
// the widget settings (same keys as lib/home_widget.dart and
// WidgetConfig.kt) and the widget's texts in the app's language. Used by
// both the app (Runner) and the widget extension.

import Foundation

enum SharedStore {
    static let defaultGroup = "group.com.sunriseclock.sunClock"

    /// The widget's kind (SunClockWidget.swift), which the app looks for
    /// among the placed widgets.
    static let widgetKind = "SunClockWidget"

    /// Sideloading tools (AltStore, SideStore) re-sign the app under the
    /// installer's team and rename its app groups; they list the real ones
    /// in the Info.plist key ALTAppGroups. The extension looks in its own
    /// Info.plist and in the containing app's.
    static let groupId: String = {
        if let g = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String])?.first {
            return g
        }
        let appInfo = Bundle.main.bundleURL
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Info.plist")
        if let d = NSDictionary(contentsOf: appInfo),
           let g = (d["ALTAppGroups"] as? [String])?.first {
            return g
        }
        return defaultGroup
    }()

    static var defaults: UserDefaults { UserDefaults(suiteName: groupId) ?? .standard }

    struct Position: Equatable {
        var lat: Double
        var lon: Double
        /// Place name from the app's time-zone lookup; coordinates once the
        /// phone moved far.
        var label: String
        /// The app uses GPS (not a place picked on the map).
        var follow: Bool
        var precise: Bool
        /// Where the label was made for: the app's position when it set the
        /// name. Moves are measured from here, so many small steps add up.
        var labelLat: Double
        var labelLon: Double

        init(lat: Double, lon: Double, label: String, follow: Bool, precise: Bool,
             labelLat: Double? = nil, labelLon: Double? = nil) {
            self.lat = lat
            self.lon = lon
            self.label = label
            self.follow = follow
            self.precise = precise
            self.labelLat = labelLat ?? lat
            self.labelLon = labelLon ?? lon
        }
    }

    static func position() -> Position? {
        let d = defaults
        guard d.object(forKey: "lat") != nil, d.object(forKey: "lon") != nil else { return nil }
        // Stored before there was an anchor: the position itself.
        return Position(
            lat: d.double(forKey: "lat"), lon: d.double(forKey: "lon"),
            label: d.string(forKey: "label") ?? "",
            follow: d.bool(forKey: "follow"), precise: d.bool(forKey: "precise"),
            labelLat: d.object(forKey: "labelLat") as? Double,
            labelLon: d.object(forKey: "labelLon") as? Double)
    }

    static func save(_ p: Position) {
        let d = defaults
        d.set(p.lat, forKey: "lat")
        d.set(p.lon, forKey: "lon")
        d.set(p.label, forKey: "label")
        d.set(p.follow, forKey: "follow")
        d.set(p.precise, forKey: "precise")
        d.set(p.labelLat, forKey: "labelLat")
        d.set(p.labelLon, forKey: "labelLon")
    }

    /// Widget settings; one set for all widgets on iOS.
    static func config() -> [String: Any] {
        defaults.dictionary(forKey: "widgetConfig") ?? [:]
    }

    static func saveConfig(_ c: [String: Any]) {
        defaults.set(c, forKey: "widgetConfig")
    }

    /// Texts in the app's language, with {time}, {d}, {n}, {h}, {m} slots.
    static func texts() -> [String: String] {
        (defaults.dictionary(forKey: "widgetTexts") as? [String: String]) ?? [:]
    }

    static func saveTexts(_ t: [String: String]) {
        defaults.set(t, forKey: "widgetTexts")
    }

    /// The user opted in to following the location in the background.
    static var backgroundOptIn: Bool {
        get { defaults.bool(forKey: "backgroundLocation") }
        set { defaults.set(newValue, forKey: "backgroundLocation") }
    }

    /// The app has asked to upgrade "While Using" to "Always". iOS shows
    /// that prompt only once; later requests get no answer at all.
    static var askedAlways: Bool {
        get { defaults.bool(forKey: "askedAlways") }
        set { defaults.set(newValue, forKey: "askedAlways") }
    }

    /// The stored position moved to (lat, lon), or nil when it hasn't moved
    /// enough or the app uses a place picked on the map. Same rule as
    /// LocationFollower.kt.
    static func moved(_ p: Position, lat latitude: Double, lon longitude: Double) -> Position? {
        if !p.follow { return nil }
        var lat = latitude, lon = longitude
        if !p.precise { // same rounding as the app: about 1 km
            lat = (lat * 100).rounded() / 100
            lon = (lon * 100).rounded() / 100
        }
        let threshold = p.precise ? 0.002 : 0.01
        if abs(lat - p.lat) < threshold && abs(lon - p.lon) < threshold { return nil }
        // The place name came from the app's time-zone lookup at (labelLat,
        // labelLon); drop it once the phone is more than ~25 km from there,
        // however small the steps. Coordinates follow every move.
        let coords = p.label.isEmpty || p.label == coordLabel(p.lat, p.lon, precise: p.precise)
        let far = abs(lat - p.labelLat) > 0.25 || abs(lon - p.labelLon) > 0.25
        if far || coords {
            return Position(lat: lat, lon: lon, label: coordLabel(lat, lon, precise: p.precise),
                            follow: p.follow, precise: p.precise)
        }
        return Position(lat: lat, lon: lon, label: p.label, follow: p.follow, precise: p.precise,
                        labelLat: p.labelLat, labelLon: p.labelLon)
    }

    static func coordLabel(_ lat: Double, _ lon: Double, precise: Bool) -> String {
        let f = precise ? "%.3f" : "%.2f"
        let ns = lat >= 0 ? "N" : "S", ew = lon >= 0 ? "E" : "W"
        return "\(String(format: f, abs(lat)))° \(ns) \(String(format: f, abs(lon)))° \(ew)"
    }
}
