import 'package:flutter_test/flutter_test.dart';
import 'package:sun_clock/light_hours.dart';
import 'package:sun_clock/solar.dart';
import 'package:sun_clock/year_data.dart';
import 'package:sun_clock/zone.dart';

void main() {
  setUpAll(initZones);

  test('Berlin in June: blue, then golden around sunrise and sunset', () {
    const lat = 52.52, lon = 13.405;
    final zone = zoneAt(lat, lon);
    final date = DateTime.utc(2026, 6, 21);
    final h = lightHours(date, lat, lon, zone);
    final day = daySun(date, lat, lon, zone);
    expect(h.golden, hasLength(2));
    expect(h.blue, hasLength(2));

    double local(DateTime t) {
      final l = inZone(t, zone);
      return l.hour + l.minute / 60 + l.second / 3600;
    }

    final [mBlue, eBlue] = h.blue;
    final [mGold, eGold] = h.golden;
    // Morning: blue hour runs into golden hour, which spans sunrise.
    expect(mBlue.end, mGold.start);
    expect(local(mGold.start), lessThan(day.sunrise!));
    expect(local(mGold.end), greaterThan(day.sunrise!));
    // Evening: golden hour spans sunset and runs into blue hour.
    expect(local(eGold.start), lessThan(day.sunset!));
    expect(local(eGold.end), greaterThan(day.sunset!));
    expect(eGold.end, eBlue.start);
    // Plausible lengths for Berlin in June.
    expect(
        mBlue.end.difference(mBlue.start).inMinutes, inInclusiveRange(10, 40));
    expect(
        mGold.end.difference(mGold.start).inMinutes, inInclusiveRange(60, 120));
  });

  test('on the dial the morning golden band contains 06:00', () {
    const lat = 52.52, lon = 13.405;
    final zone = zoneAt(lat, lon);
    final h = lightHours(DateTime.utc(2026, 3, 20), lat, lon, zone);
    final bands = dialBands(h, lat, lon);
    final morningGold =
        bands.firstWhere((b) => b.color == goldenColor && b.start < 12);
    expect(morningGold.start, lessThan(6));
    expect(morningGold.end, greaterThan(6));
    final eveningBlue =
        bands.lastWhere((b) => b.color == blueHourColor && b.start > 12);
    expect(eveningBlue.start, greaterThan(18));
  });

  test('Tromsø in December: one long golden twilight or none, no crash', () {
    const lat = 69.65, lon = 18.96;
    final h =
        lightHours(DateTime.utc(2026, 12, 21), lat, lon, zoneAt(lat, lon));
    expect(h.golden.length, lessThanOrEqualTo(1));
  });

  // A period that runs from the evening through solar midnight into the
  // next morning (local time).
  void expectThroughMidnight(LightPeriod p, String zoneName, double lat,
      double lon, {required int minMinutes}) {
    final zone = zoneAt(lat, lon);
    expect(zone.name, zoneName);
    final start = inZone(p.start, zone), end = inZone(p.end, zone);
    expect(start.hour, greaterThanOrEqualTo(18), reason: '$start');
    expect(end.day, start.day + 1, reason: '$end');
    expect(end.hour, lessThan(8), reason: '$end');
    expect(p.end.difference(p.start).inMinutes, greaterThan(minMinutes));
  }

  test('Tromsø at midsummer: golden hour through midnight, no blue hour', () {
    const lat = 69.65, lon = 18.96;
    final h = lightHours(DateTime.utc(2026, 6, 21), lat, lon, zoneAt(lat, lon));
    expect(h.blue, isEmpty);
    // The sun stays above 4° below but sinks under 6°.
    expect(h.golden, hasLength(1));
    expectThroughMidnight(h.golden.single, 'Europe/Oslo', lat, lon,
        minMinutes: 60);
  });

  test('Trondheim at midsummer: one golden hour across midnight', () {
    const lat = 63.43, lon = 10.39;
    final h = lightHours(DateTime.utc(2026, 6, 21), lat, lon, zoneAt(lat, lon));
    expect(h.blue, isEmpty);
    expect(h.golden, hasLength(1));
    // About 21:51–04:49 CEST.
    expectThroughMidnight(h.golden.single, 'Europe/Oslo', lat, lon,
        minMinutes: 6 * 60);
  });

  test('Anchorage at midsummer: blue hour through midnight', () {
    const lat = 61.22, lon = -149.90;
    final zone = zoneAt(lat, lon);
    final h = lightHours(DateTime.utc(2026, 6, 21), lat, lon, zone);
    // The sun dips below 4° but not 6° below: about 00:46–03:16 AKDT.
    expect(h.golden, hasLength(2));
    expect(h.blue, hasLength(1));
    final blue = h.blue.single;
    expect(blue.start, h.golden.last.end);
    final end = inZone(blue.end, zone);
    expect(end.day, 22);
    expect(end.hour, inInclusiveRange(2, 4));
    expect(blue.end.difference(blue.start).inMinutes, inInclusiveRange(120, 180));
    // It ends where the next day's morning golden hour starts.
    final next = lightHours(DateTime.utc(2026, 6, 22), lat, lon, zone);
    expect(next.golden.first.start.difference(blue.end).inSeconds.abs(),
        lessThan(60));
  });

  test('Utqiaġvik in December: no golden hour, blue hour around noon', () {
    const lat = 71.29, lon = -156.79;
    final h =
        lightHours(DateTime.utc(2026, 12, 21), lat, lon, zoneAt(lat, lon));
    // The sun peaks at about 4.7° below the horizon.
    expect(h.golden, isEmpty);
    expect(h.blue, hasLength(1));
    final noon = solarNoon(DateTime.utc(2026, 12, 21), lon);
    expect(h.blue.single.start.isBefore(noon), isTrue);
    expect(h.blue.single.end.isAfter(noon), isTrue);
  });
}
