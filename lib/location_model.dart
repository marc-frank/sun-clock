// The position everything is computed for: either live GPS or a point the
// user picked on the map. Picked points are remembered across launches.

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:timezone/timezone.dart' as tz;

import 'zone.dart';

enum LocationSource { gps, map }

/// Why no GPS position is available; the UI turns it into text.
enum GpsError { servicesOff, permissionDenied, noFix }

/// How exactly GPS positions are used. Approximate is the default: it asks the
/// system for a coarse fix only and rounds it to 0.01° (about 1 km), which
/// changes sun times by a few seconds at most.
enum LocationPrecision { approximate, precise }

class LocationModel extends ChangeNotifier {
  LocationSource _source = LocationSource.gps;
  LocationPrecision _precision = LocationPrecision.approximate;
  bool _preciseDenied = false;
  double? _lat;
  double? _lon;
  tz.Location? _zone;
  GpsError? _gpsError;

  // GPS has given a fix since it was last switched on (not just a position
  // restored at start).
  bool _gpsFixed = false;

  // The GPS position restored at start is the one the native side holds
  // (or it holds none that follows the phone), so sending it back there
  // changes nothing and only restarts the status-bar service.
  bool _restoredFromNative = false;

  // The source to go back to when GPS was asked for but gives no fix: a
  // map point stays a map point instead of turning into stale "GPS".
  LocationSource? _fallback;

  // useGps() is waiting for the system (permission dialogs, first fix).
  bool _starting = false;

  StreamSubscription<Position>? _gpsSub;
  StreamSubscription<ServiceStatus>? _serviceSub;
  AppLifecycleListener? _lifecycle;
  Timer? _saveTimer;

  LocationSource get source => _source;
  LocationPrecision get precision => _precision;

  /// Precise was chosen, but the system only granted approximate location.
  bool get preciseDenied => _preciseDenied;

  /// Coordinates are rounded (approximate GPS).
  bool get isApproximate =>
      _source == LocationSource.gps &&
      _precision == LocationPrecision.approximate;
  double? get latitude => _lat;
  double? get longitude => _lon;
  tz.Location? get zone => _zone;
  bool get hasPosition => _lat != null && _lon != null;

  /// Why the last request for GPS gave no fix. Stays set after falling
  /// back to a map point, so the screen can say why "My location" failed.
  GpsError? get gpsError => _gpsError;

  /// The position may be sent to the native side: picked on the map, a GPS
  /// fix from this run of the app, or the native side's own position read
  /// at start. A GPS position restored only from the app's preferences is
  /// not, since the background follower may have stored a newer one.
  bool get hasLivePosition =>
      hasPosition &&
      (_source == LocationSource.map || _gpsFixed || _restoredFromNative);

  static const _kSource = 'source';
  static const _kLat = 'lat';
  static const _kLon = 'lon';
  static const _kPrecision = 'precision';

  Future<void> load() async {
    _watchSettings();
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_kPrecision) == LocationPrecision.precise.name) {
        _precision = LocationPrecision.precise;
      }
      final lat = prefs.getDouble(_kLat);
      final lon = prefs.getDouble(_kLon);
      if (prefs.getString(_kSource) == LocationSource.map.name &&
          lat != null &&
          lon != null) {
        // The source first: _set rounds approximate GPS positions, and a
        // picked point must stay exactly where it was put.
        _source = LocationSource.map;
        _set(lat, lon);
        return;
      }
      // GPS: show the newest position known until a fix arrives. The
      // background follower may have moved the native one while the app
      // was closed.
      final native = await _nativePosition();
      // Before _set, whose listeners may send the position on.
      _restoredFromNative = native.answered;
      if (native.followed case (final la, final lo)) {
        _set(la, lo);
      } else if (lat != null && lon != null) {
        _set(lat, lon);
      }
    } catch (_) {
      // Preferences unavailable: start from GPS.
    }
    await useGps();
  }

  /// The position the native side stores ('getPosition' gives null or
  /// {lat, lon, label, follow}). [followed] is set when the background
  /// follower moves it; [answered] is false on platforms without a native
  /// side or when it could not be asked.
  static Future<({bool answered, (double, double)? followed})>
      _nativePosition() async {
    const none = (answered: false, followed: null);
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return none;
    try {
      final m = await const MethodChannel('sun_clock/status_bar')
          .invokeMapMethod<String, Object?>('getPosition');
      final lat = m?['lat'], lon = m?['lon'];
      final follow = m?['follow'] ?? m?['followLocation'];
      if (follow != true || lat is! num || lon is! num) {
        return (answered: true, followed: null);
      }
      return (answered: true, followed: (lat.toDouble(), lon.toDouble()));
    } catch (_) {
      return none; // e.g. MissingPluginException from an older native side
    }
  }

  /// Retries GPS when the user comes back from turning location on or
  /// granting the permission in system settings.
  void _watchSettings() {
    _lifecycle ??= AppLifecycleListener(onResume: _recheck);
    if (kIsWeb || !(Platform.isAndroid || Platform.isIOS)) return;
    try {
      // Android's quick settings switch location on without pausing the app.
      _serviceSub ??= Geolocator.getServiceStatusStream().listen(
        (s) {
          if (s == ServiceStatus.enabled) _recheck();
        },
        onError: (Object _) {},
      );
    } catch (_) {}
  }

  /// Only re-checks and never asks: a permission dialog pauses and resumes
  /// the app itself, so asking from here could loop.
  Future<void> _recheck() async {
    final error = _gpsError;
    if (_starting ||
        (error != GpsError.servicesOff && error != GpsError.permissionDenied)) {
      return;
    }
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final p = await Geolocator.checkPermission();
      if (p != LocationPermission.whileInUse &&
          p != LocationPermission.always) {
        return;
      }
    } catch (_) {
      return;
    }
    if (_gpsError == error && !_starting) await useGps();
  }

  /// Point picked on the map. Called continuously while panning.
  void setFromMap(double lat, double lon) {
    _stopGps();
    _source = LocationSource.map;
    _fallback = null;
    _restoredFromNative = false;
    _gpsError = null;
    _set(lat, lon);
    _saveSoon();
  }

  Future<void> setPrecision(LocationPrecision p) async {
    if (p == _precision) return;
    _precision = p;
    _preciseDenied = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPrecision, p.name);
    } catch (_) {}
    if (_source == LocationSource.gps) {
      await useGps(); // restart the stream with the new accuracy
    } else {
      notifyListeners();
    }
  }

  Future<void> useGps() async {
    if (_source == LocationSource.map && hasPosition) {
      _fallback = LocationSource.map;
    }
    _source = LocationSource.gps;
    _gpsError = null;
    _preciseDenied = false;
    _gpsFixed = false;
    notifyListeners();
    // Saved only with the first fix: GPS that never works must not be
    // remembered in place of a picked point.
    _starting = true;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _fail(GpsError.servicesOff);
      }
      final precise = _precision == LocationPrecision.precise;
      var permission = await Geolocator.checkPermission();
      if (!kIsWeb && Platform.isAndroid) {
        // Ask with the chosen precision (coarse only for approximate);
        // also upgrades an earlier coarse grant when precise is chosen.
        if (permission != LocationPermission.deniedForever) {
          await const MethodChannel('sun_clock/location')
              .invokeMethod<bool>('requestLocation', {'precise': precise});
          permission = await Geolocator.checkPermission();
        }
      } else if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return _fail(GpsError.permissionDenied);
      }
      if (_source != LocationSource.gps) return; // user picked a point
      if (precise) {
        // Android 12+ and iOS 14+ let the user grant only approximate access.
        var status = await Geolocator.getLocationAccuracy();
        if (status == LocationAccuracyStatus.reduced) {
          try {
            // iOS: one-time prompt for full accuracy (no-op on Android).
            status = await Geolocator.requestTemporaryFullAccuracy(
                purposeKey: 'SunTimes');
          } catch (_) {}
        }
        _preciseDenied = status == LocationAccuracyStatus.reduced;
        notifyListeners();
      }
      final last = await Geolocator.getLastKnownPosition();
      if (last != null && _source == LocationSource.gps) {
        _fix(last);
      }
      _stopGps();
      _gpsSub = Geolocator.getPositionStream(
        locationSettings: LocationSettings(
          accuracy: precise ? LocationAccuracy.high : LocationAccuracy.low,
          distanceFilter: precise ? 50 : 1000,
        ),
      ).listen(
        (p) {
          if (_source == LocationSource.gps) _fix(p);
        },
        onError: (Object e) => _fail(GpsError.noFix),
      );
    } catch (e) {
      _fail(GpsError.noFix);
    } finally {
      _starting = false;
    }
  }

  void _fix(Position p) {
    _gpsFixed = true;
    _fallback = null;
    _gpsError = null;
    _set(p.latitude, p.longitude);
    _saveSoon();
  }

  void _fail(GpsError error) {
    if (_source != LocationSource.gps) return;
    _gpsError = error;
    final back = _fallback;
    if (back != null) {
      // No fix ever came: back to the picked point (still saved as such).
      _fallback = null;
      _source = back;
      _stopGps();
    }
    notifyListeners();
  }

  void _set(double lat, double lon) {
    lon = ((lon + 180) % 360 + 360) % 360 - 180; // map can wrap past ±180
    if (isApproximate) {
      lat = (lat * 100).roundToDouble() / 100;
      lon = (lon * 100).roundToDouble() / 100;
    }
    _lat = lat;
    _lon = lon;
    _zone = zoneAt(lat, lon);
    notifyListeners();
  }

  void _stopGps() {
    _gpsSub?.cancel();
    _gpsSub = null;
  }

  void _saveSoon() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_kSource, _source.name);
        if (_lat != null && _lon != null) {
          await prefs.setDouble(_kLat, _lat!);
          await prefs.setDouble(_kLon, _lon!);
        }
      } catch (_) {}
    });
  }

  @override
  void dispose() {
    _stopGps();
    _serviceSub?.cancel();
    _lifecycle?.dispose();
    _saveTimer?.cancel();
    super.dispose();
  }
}
