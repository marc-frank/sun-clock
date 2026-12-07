import CoreLocation
import Flutter
import UIKit
import WidgetKit

/// The iOS side of the app's channels (the Android side is MainActivity.kt):
/// - sun_clock/status_bar: stores the position for the widget and follows
///   the location in the background when the user opted in. There is no
///   status-bar clock on iOS, so its switches report "off".
/// - sun_clock/widgets: the widget settings and texts (one set for all
///   widgets), read by the widget extension from the shared App Group.
/// - sun_clock/system: opens the release page for the update check.
@main
@objc class AppDelegate: FlutterAppDelegate, CLLocationManagerDelegate {
    private let location = CLLocationManager()
    /// The open requestBackgroundLocation call and its number, so a late
    /// answer for an older request can't answer a newer one.
    private var pendingAlways: FlutterResult?
    private var alwaysRequestId = 0
    private var alwaysPromptShown = false
    private var alwaysObservers: [NSObjectProtocol] = []

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {
        GeneratedPluginRegistrant.register(with: self)
        if let registrar = registrar(forPlugin: "SunClockNative") {
            let m = registrar.messenger()
            FlutterMethodChannel(name: "sun_clock/status_bar", binaryMessenger: m)
                .setMethodCallHandler { [weak self] call, result in self?.statusBar(call, result) }
            FlutterMethodChannel(name: "sun_clock/widgets", binaryMessenger: m)
                .setMethodCallHandler { [weak self] call, result in self?.widgets(call, result) }
            FlutterMethodChannel(name: "sun_clock/system", binaryMessenger: m)
                .setMethodCallHandler { call, result in Self.system(call, result) }
        }
        // Also when iOS relaunches the app in the background for a
        // significant location change.
        location.delegate = self
        syncLocation()
        // Widgets are mostly removed while the app is closed: check again
        // whenever it comes to the front.
        _ = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.syncLocation() }
        return super.application(application, didFinishLaunchingWithOptions: launchOptions)
    }

    // MARK: Channels

    private func args(_ call: FlutterMethodCall) -> [String: Any] {
        call.arguments as? [String: Any] ?? [:]
    }

    private func statusBar(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        switch call.method {
        case "isEnabled", "requestNotificationPermission":
            result(false)
        case "setPosition", "start":
            let a = args(call)
            if let lat = a["lat"] as? Double, let lon = a["lon"] as? Double {
                // The app looked up the label for this very point.
                let incoming = SharedStore.Position(
                    lat: lat, lon: lon, label: a["label"] as? String ?? "",
                    follow: a["followLocation"] as? Bool ?? false,
                    precise: a["precise"] as? Bool ?? false)
                let stored = SharedStore.position()
                // Relaunched in the background for a location change, the app
                // starts from the position it saved itself, which is older
                // than the one the follower just stored: keep that one.
                let behind = UIApplication.shared.applicationState == .background
                    && incoming.follow && stored?.follow == true
                // Only on a change: every reload counts against WidgetKit's
                // daily budget.
                if !behind && incoming != stored {
                    SharedStore.save(incoming)
                    reloadWidgets()
                }
                syncLocation()
            }
            result(nil)
        case "getPosition":
            // What the widget uses; the follower may have moved it while the
            // app was closed.
            if let p = SharedStore.position() {
                let m: [String: Any] = ["lat": p.lat, "lon": p.lon, "label": p.label, "follow": p.follow]
                result(m)
            } else {
                result(nil)
            }
        case "stop", "setTextChip", "openPromotionSettings", "setLanguage":
            result(nil)
        case "textChipStatus":
            result(["supported": false, "on": false, "allowed": false])
        case "backgroundLocationStatus":
            result(["optedIn": SharedStore.backgroundOptIn, "granted": alwaysGranted])
        case "requestBackgroundLocation":
            // iOS shows no prompt when the user has already decided; answer
            // at once then, so the app can point to Settings.
            switch location.authorizationStatus {
            case .authorizedAlways:
                result(true)
            case .denied, .restricted:
                result(false)
            case .authorizedWhenInUse where SharedStore.askedAlways:
                result(false)
            default:
                if location.authorizationStatus == .authorizedWhenInUse {
                    SharedStore.askedAlways = true
                }
                beginAlwaysRequest(result)
            }
        case "setBackgroundLocation":
            SharedStore.backgroundOptIn = args(call)["on"] as? Bool == true
            syncLocation()
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private func widgets(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        switch call.method {
        case "ids":
            // One set of settings for all widgets; [0] once one is placed.
            WidgetCenter.shared.getCurrentConfigurations { r in
                var placed = false
                if case .success(let infos) = r {
                    placed = infos.contains { $0.kind == SharedStore.widgetKind }
                }
                DispatchQueue.main.async { result(placed ? [0] : [Int]()) }
            }
        case "getConfig":
            result(SharedStore.config())
        // Saved and reloaded only when changed: the app sends both on every
        // start, also in the background, and reloads count against
        // WidgetKit's daily budget.
        case "setConfig":
            if let c = args(call)["config"] as? [String: Any],
               !(SharedStore.config() as NSDictionary).isEqual(c as NSDictionary) {
                SharedStore.saveConfig(c)
                reloadWidgets()
            }
            result(nil)
        case "setTexts":
            if let t = args(call)["texts"] as? [String: String], t != SharedStore.texts() {
                SharedStore.saveTexts(t)
                reloadWidgets()
            }
            result(nil)
        case "pin":
            result(false) // iOS has no API to add a widget for the user
        case "configLaunchId", "finishConfig":
            result(nil)
        default:
            result(FlutterMethodNotImplemented)
        }
    }

    private static func system(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
        let url = (call.arguments as? [String: Any])?["url"] as? String ?? ""
        guard call.method == "openUrl",
              url.hasPrefix("https://github.com/marc-frank/sun-clock/"),
              let u = URL(string: url)
        else {
            result(FlutterMethodNotImplemented)
            return
        }
        UIApplication.shared.open(u) { ok in result(ok) }
    }

    private func reloadWidgets() {
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Background location

    private var alwaysGranted: Bool {
        location.authorizationStatus == .authorizedAlways
    }

    /// Asks for "Always" and answers once the user has decided: when the
    /// permission changes, or shortly after the app is active again behind
    /// the prompt ("Keep Only While Using" changes nothing, so the delegate
    /// isn't called). If no prompt took the app out of the front within 2 s,
    /// iOS showed none: answer then. No long timeout that could answer while
    /// the user is still reading the prompt.
    private func beginAlwaysRequest(_ result: @escaping FlutterResult) {
        finishAlways(alwaysRequestId) // an older request gets the current state
        alwaysRequestId += 1
        let id = alwaysRequestId
        pendingAlways = result
        alwaysPromptShown = false
        let nc = NotificationCenter.default
        alwaysObservers = [
            nc.addObserver(forName: UIApplication.willResignActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
                self?.alwaysPromptShown = true
            },
            nc.addObserver(forName: UIApplication.didBecomeActiveNotification,
                           object: nil, queue: .main) { [weak self] _ in
                // A changed permission may arrive just after this.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self?.finishAlways(id) }
            },
        ]
        location.requestAlwaysAuthorization()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self = self, !self.alwaysPromptShown else { return }
            self.finishAlways(id)
        }
    }

    /// Answers request [id] if it is still the open one.
    private func finishAlways(_ id: Int) {
        guard id == alwaysRequestId, let r = pendingAlways else { return }
        pendingAlways = nil
        alwaysObservers.forEach { NotificationCenter.default.removeObserver($0) }
        alwaysObservers = []
        r(alwaysGranted)
    }

    /// Opted in, "Always" granted and the app uses GPS rather than a place
    /// from the map.
    private var wantsLocation: Bool {
        SharedStore.backgroundOptIn && alwaysGranted &&
            (SharedStore.position()?.follow ?? false) &&
            CLLocationManager.significantLocationChangeMonitoringAvailable()
    }

    /// Significant-change monitoring: low power, about every 500 m or more,
    /// and iOS relaunches the app for it. Only while a widget is placed: on
    /// iOS the widget is the only user of the position while the app is
    /// closed (Android also stops without widgets and status-bar clock).
    private func syncLocation() {
        guard wantsLocation else {
            location.stopMonitoringSignificantLocationChanges()
            return
        }
        WidgetCenter.shared.getCurrentConfigurations { [weak self] r in
            DispatchQueue.main.async {
                guard let self = self else { return }
                // Unknown (an error) counts as placed: better to keep
                // following than to stop by mistake. Not starting is no
                // option either: an app relaunched for a location change
                // must start the service again to be handed that change.
                var placed = true
                if case .success(let infos) = r {
                    placed = infos.contains { $0.kind == SharedStore.widgetKind }
                }
                if self.wantsLocation && placed {
                    self.location.startMonitoringSignificantLocationChanges()
                } else {
                    self.location.stopMonitoringSignificantLocationChanges()
                }
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus != .notDetermined { finishAlways(alwaysRequestId) }
        syncLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        // Stops at the first event after the last widget was removed.
        syncLocation()
        guard let l = locations.last,
              l.timestamp.timeIntervalSinceNow > -6 * 3600,
              let p = SharedStore.position(),
              let moved = SharedStore.moved(p, lat: l.coordinate.latitude, lon: l.coordinate.longitude)
        else { return }
        SharedStore.save(moved)
        reloadWidgets()
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}
