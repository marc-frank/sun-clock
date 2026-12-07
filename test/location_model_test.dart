import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sun_clock/location_model.dart';
import 'package:sun_clock/zone.dart';

/// Where the position comes from, and what is remembered of it.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initZones);

  test('a picked point comes back exactly, not rounded like approximate GPS',
      () async {
    SharedPreferences.setMockInitialValues(
        {'source': 'map', 'lat': 52.5163, 'lon': 13.3889});
    final model = LocationModel();
    addTearDown(model.dispose);
    await model.load();
    expect(model.source, LocationSource.map);
    expect(model.precision, LocationPrecision.approximate);
    expect(model.latitude, closeTo(52.5163, 1e-9));
    expect(model.longitude, closeTo(13.3889, 1e-9));
    expect(model.isApproximate, isFalse);
    expect(model.hasLivePosition, isTrue);
  });

  test('"My location" without a fix keeps the picked point and says why',
      () async {
    SharedPreferences.setMockInitialValues({});
    final model = LocationModel();
    addTearDown(model.dispose);
    model.setFromMap(48.1372, 11.5756);
    // No location plugin in tests: GPS fails at once.
    await model.useGps();
    expect(model.source, LocationSource.map);
    expect(model.gpsError, GpsError.noFix);
    expect(model.latitude, closeTo(48.1372, 1e-9));
    expect(model.longitude, closeTo(11.5756, 1e-9));
    expect(model.hasLivePosition, isTrue);
    // Picking again clears the message.
    model.setFromMap(48.2, 11.6);
    expect(model.gpsError, isNull);
  });

  test('a GPS position restored at start is not live', () async {
    SharedPreferences.setMockInitialValues(
        {'source': 'gps', 'lat': 52.52, 'lon': 13.4});
    final model = LocationModel();
    addTearDown(model.dispose);
    await model.load();
    expect(model.source, LocationSource.gps);
    expect(model.latitude, closeTo(52.52, 1e-9));
    expect(model.gpsError, GpsError.noFix);
    expect(model.hasLivePosition, isFalse,
        reason: 'it must not replace a newer native position');
  });
}
