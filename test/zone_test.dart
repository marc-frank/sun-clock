import 'dart:ui' show Locale;

import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:sun_clock/l10n/l10n.dart';
import 'package:sun_clock/zone.dart';

/// The map's polygons name some zones by aliases or old names; they must
/// resolve to real zones with their summer time, not a fixed offset.
void main() {
  setUpAll(initZones);

  for (final (lat, lon, name) in const [
    (50.45, 30.52, 'Europe/Kyiv'), // Kyiv; the map says Europe/Kiev
    (49.84, 24.03, 'Europe/Kyiv'), // Lviv
    (46.48, 30.73, 'Europe/Kyiv'), // Odesa
    (52.37, 4.90, 'Europe/Amsterdam'),
    (59.33, 18.07, 'Europe/Stockholm'),
    (55.68, 12.57, 'Europe/Copenhagen'),
    (55.75, 37.62, 'Europe/Moscow'),
    (64.18, -51.72, 'America/Nuuk'),
  ]) {
    test('$lat,$lon is $name', () {
      expect(zoneAt(lat, lon).name, name);
    });
  }

  test('Kyiv has summer time', () {
    final kyiv = zoneAt(50.45, 30.52);
    expect(tz.TZDateTime(kyiv, 2026, 1, 15).timeZoneOffset.inHours, 2);
    expect(tz.TZDateTime(kyiv, 2026, 7, 15).timeZoneOffset.inHours, 3);
  });

  test('zones are named by their city, at sea by their offset', () {
    final t = DateTime.utc(2026, 1, 15);
    expect(zoneLabel(zoneAt(52.52, 13.405), t), 'Berlin');
    expect(zoneLabel(zoneAt(-34.6, -58.38), t), 'Buenos Aires');
    // What zoneAt falls back to over the sea at 75° E: Etc/GMT-5 is UTC+5.
    final sea = tz.getLocation('Etc/GMT-5');
    expect(isSeaZone(sea), isTrue);
    expect(zoneLabel(sea, t), 'UTC+5');
  });

  test('the open sea is named in the app language', () {
    final sea = tz.getLocation('Etc/GMT-5');
    final de = lookupAppLocalizations(const Locale('de'));
    expect(zoneCity(sea, de), de.openSea);
    expect(zoneCity(sea), 'Open sea');
    expect(zoneCity(zoneAt(52.52, 13.405), de), 'Berlin');
  });
}
