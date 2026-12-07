// Dart side of the Android status-bar sun clock. The native service
// (SunClockService.kt) computes sun times itself with a Kotlin port of the
// NOAA formulas (SolarCalc.kt), so it only needs the position and settings.
// When the app uses GPS, the service also follows the phone's location while
// the app is closed. The position is stored natively whenever it changes,
// also with the status-bar clock off, for the home-screen widget
// (SunWidget.kt).

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'l10n/l10n.dart';
import 'location_model.dart';
import 'zone.dart';

class StatusBarClock extends ChangeNotifier with WidgetsBindingObserver {
  static const _channel = MethodChannel('sun_clock/status_bar');

  final LocationModel model;
  bool _enabled = false;
  bool _backgroundOptIn = false;
  bool _backgroundGranted = false;
  bool _chipSupported = false;
  bool _chipOn = false;
  bool _chipAllowed = false;
  Timer? _debounce;
  bool _loaded = false;

  // The app's texts, for the place name sent with the position.
  AppLocalizations? _texts;

  StatusBarClock(this.model) {
    model.addListener(_onLocationChanged);
  }

  /// The status-bar clock itself: Android only (iOS has no such thing).
  bool get supported => !kIsWeb && Platform.isAndroid;

  /// The native side that stores the position for the widget and follows
  /// the location in the background: Android and iOS.
  bool get backgroundSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  bool get enabled => _enabled;

  /// The user turned on "Follow location after a restart".
  bool get backgroundOptIn => _backgroundOptIn;

  /// Android grants "Allow all the time"; when this turns false after an
  /// opt-in, the service silently falls back to the stored position.
  bool get backgroundGranted => _backgroundGranted;

  /// Android 16+: the status bar can show the sun time as a text chip.
  bool get chipSupported => _chipSupported;
  bool get chipOn => _chipOn;

  /// Live Updates are allowed for the app in system settings.
  bool get chipAllowed => _chipAllowed;

  Future<void> load() async {
    if (!backgroundSupported) return;
    WidgetsBinding.instance.addObserver(this);
    try {
      _enabled = await _channel.invokeMethod<bool>('isEnabled') ?? false;
    } catch (_) {
      _enabled = false;
    }
    await refreshBackground();
    _loaded = true;
    notifyListeners();
    // Refresh the service's event horizon (or the widget's position).
    await _sync();
  }

  /// The app's language changed (and once at start). The place name is
  /// sent in that language; only the open sea has a translated name, so
  /// only then is the position sent again.
  void setTexts(AppLocalizations l) {
    if (_texts?.localeName == l.localeName) return;
    _texts = l;
    final zone = model.zone;
    if (_loaded && zone != null && isSeaZone(zone)) _sync();
  }

  /// Returns false when notifications were not allowed.
  Future<bool> setEnabled(bool on) async {
    if (!supported) return false;
    if (on) {
      final allowed =
          await _channel.invokeMethod<bool>('requestNotificationPermission') ??
              false;
      if (!allowed) return false;
      _enabled = true;
      notifyListeners();
      // The service needs a position to start with, even one restored
      // from the last run.
      await _sync(force: true);
    } else {
      _enabled = false;
      notifyListeners();
      await _channel.invokeMethod<void>('stop');
    }
    return true;
  }

  /// Re-reads the background-location state; the permission can be changed
  /// in system settings at any time.
  Future<void> refreshBackground() async {
    if (!backgroundSupported) return;
    try {
      final c = await _channel.invokeMapMethod<String, bool>('textChipStatus');
      _chipSupported = c?['supported'] ?? false;
      _chipOn = c?['on'] ?? false;
      _chipAllowed = c?['allowed'] ?? false;
    } catch (_) {}
    try {
      final s = await _channel
          .invokeMapMethod<String, bool>('backgroundLocationStatus');
      _backgroundOptIn = s?['optedIn'] ?? false;
      _backgroundGranted = s?['granted'] ?? false;
    } catch (_) {
      return;
    }
    notifyListeners();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) refreshBackground();
  }

  /// Turning on asks for "Allow all the time" (the caller shows the
  /// disclosure first). Returns false when Android did not grant it.
  Future<bool> setBackgroundLocation(bool on) async {
    if (!backgroundSupported) return false;
    if (on) {
      final granted =
          await _channel.invokeMethod<bool>('requestBackgroundLocation', {
                'precise': model.precision == LocationPrecision.precise,
              }) ??
              false;
      if (!granted) {
        await refreshBackground();
        return false;
      }
    }
    await _channel.invokeMethod<void>('setBackgroundLocation', {'on': on});
    await refreshBackground();
    return true;
  }

  Future<void> setTextChip(bool on) async {
    if (!supported) return;
    await _channel.invokeMethod<void>('setTextChip', {'on': on});
    await refreshBackground();
  }

  Future<void> openPromotionSettings() =>
      _channel.invokeMethod<void>('openPromotionSettings');

  void _onLocationChanged() {
    if (!backgroundSupported) return;
    _debounce?.cancel();
    _debounce = Timer(const Duration(seconds: 2), _sync);
  }

  /// Sends the position: 'start' (re)starts the status-bar service,
  /// 'setPosition' only stores it for the home-screen widget.
  ///
  /// A GPS position restored only from the app's preferences is not sent
  /// (unless [force]d): the background follower may have stored a newer one
  /// natively while the app was closed. The first fix of this run replaces
  /// it. One read from the native side is sent, so opening the app still
  /// restarts the status-bar service without a fix.
  Future<void> _sync({bool force = false}) async {
    if (!backgroundSupported || !model.hasPosition) return;
    if (!force && !model.hasLivePosition) return;
    try {
      await _channel.invokeMethod<void>(_enabled ? 'start' : 'setPosition', {
        'lat': model.latitude!,
        'lon': model.longitude!,
        'label': zoneCity(model.zone!, _texts),
        'followLocation': model.source == LocationSource.gps,
        'precise': model.precision == LocationPrecision.precise,
      });
    } catch (e) {
      debugPrint('status bar clock: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    model.removeListener(_onLocationChanged);
    _debounce?.cancel();
    super.dispose();
  }
}
