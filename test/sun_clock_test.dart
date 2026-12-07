import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:sun_clock/solar.dart';
import 'package:sun_clock/sun_clock.dart';

// Rows sampled from NOAA_Solar_Calculations_day.xls and _year.xls:
// [lat, lon, tz, julianDay, declination, eqTime, solarNoon, sunrise, sunset]
const noaaRows = <List<double>>[
  [40.0, -105.0, -6.0, 2455368.754166667, 23.438312159513938, -1.7063078407232208, 0.5428516026671689, 0.23004508495329928, 0.8556581203810385],
  [40.0, -105.0, -6.0, 2455368.8541666665, 23.43843236593821, -1.7280499023661773, 0.5428667013210876, 0.23005981981003565, 0.8556735828321396],
  [40.0, -105.0, -6.0, 2455368.9541666666, 23.438483669457572, -1.7497872685925715, 0.5428817967143005, 0.23007475993606225, 0.8556888334925388],
  [40.0, -105.0, -6.0, 2455369.0541666667, 23.438466072522374, -1.77151954577589, 0.5428968885734554, 0.23008990505136273, 0.8557038720955481],
  [40.0, -105.0, -6.0, 2455369.154166667, 23.43837957785718, -1.7932463404233046, 0.542911976625294, 0.2301052548741751, 0.8557186983764129],
  [40.0, -105.0, -6.0, 2455369.254166667, 23.438224188460012, -1.8149672590802952, 0.5429270605965836, 0.23012080912092675, 0.8557333120722403],
  [40.0, -105.0, -6.0, 2455369.3541666665, 23.437999907603494, -1.8366819082377799, 0.542942140214054, 0.23013656750616768, 0.8557477129219402],
  [40.0, -105.0, -6.0, 2455369.4541666666, 23.43770673883029, -1.8583898947413635, 0.5429572152046814, 0.23015252974286848, 0.8557619006664944],
  [40.0, -105.0, -6.0, 2455369.5541666667, 23.43734468595933, -1.8800908251934032, 0.5429722852952731, 0.23016869554198627, 0.8557758750485599],
  [40.0, -105.0, -6.0, 2455369.654166667, 23.43691375308188, -1.9017843063633433, 0.5429873502127524, 0.2301850646127624, 0.8557896358127424],
  [40.0, -105.0, -7.0, 2455198.2916666665, -22.961508129687317, -3.685964577323522, 0.5025596976231413, 0.3069110291493019, 0.6982083660969807],
  [40.0, -105.0, -7.0, 2455213.2916666665, -20.844563002968986, -9.848185723804642, 0.5068390178637532, 0.3051962082731178, 0.7084818274543886],
  [40.0, -105.0, -7.0, 2455228.2916666665, -17.248931866631455, -13.499985009185512, 0.5093749895897122, 0.29805665892292854, 0.7206933202564958],
  [40.0, -105.0, -7.0, 2455243.2916666665, -12.514666492989209, -14.13792873026707, 0.5098180060626855, 0.28649121401744276, 0.7331447981079281],
  [40.0, -105.0, -7.0, 2455258.2916666665, -7.02569624365665, -12.097624577196312, 0.5084011281786085, 0.27183204360211877, 0.7449702127550982],
  [40.0, -105.0, -7.0, 2455273.2916666665, -1.1612684104591369, -8.275131202640248, 0.5057466188907225, 0.25543262980236364, 0.7560606079790814],
  [40.0, -105.0, -7.0, 2455288.2916666665, 4.721983981744021, -3.789437000208266, 0.5026315534723668, 0.23855130687142878, 0.7667118000733049],
  [40.0, -105.0, -7.0, 2455303.2916666665, 10.288878806418857, 0.2569160288157226, 0.49982158609110017, 0.22237309332063912, 0.7772700788615612],
  [40.0, -105.0, -7.0, 2455318.2916666665, 15.21926952007886, 2.930787649596659, 0.49796473079889125, 0.20808641172811876, 0.7878430498696638],
  [40.0, -105.0, -7.0, 2455333.2916666665, 19.208106667571148, 3.6319456633632305, 0.4974778155115533, 0.19690541717788873, 0.7980502138452179],
  [40.0, -105.0, -7.0, 2455348.2916666665, 21.980905206857773, 2.2896059217910882, 0.4984099958876451, 0.1899418160317022, 0.806878175743588],
  [40.0, -105.0, -7.0, 2455363.2916666665, 23.327107360977344, -0.522779190331529, 0.5003630411043969, 0.18789264043980142, 0.8128334417689924],
  [40.0, -105.0, -7.0, 2455378.2916666665, 23.14090072147484, -3.7042027577988326, 0.5025723630262492, 0.1906628321972216, 0.8144818938552768],
  [40.0, -105.0, -7.0, 2455393.2916666665, 21.446895865055197, -5.994427005336464, 0.5041627965314837, 0.19724984014221844, 0.8110757529207488],
  [40.0, -105.0, -7.0, 2455408.2916666665, 18.392673091314887, -6.427616351689039, 0.5044636224664507, 0.20613510778134297, 0.8027921371515584],
  [40.0, -105.0, -7.0, 2455423.2916666665, 14.212885526132185, -4.635061075390943, 0.5032187924134659, 0.21593846598306787, 0.790499118843864],
  [40.0, -105.0, -7.0, 2455438.2916666665, 9.187483159802937, -0.8759619514537711, 0.5006083069107318, 0.2258489140058639, 0.7753676998155997],
  [40.0, -105.0, -7.0, 2455453.2916666665, 3.613602070513654, 4.130173572960059, 0.49713182390766664, 0.23566153260820427, 0.7586021152071288],
  [40.0, -105.0, -7.0, 2455468.2916666665, -2.203508030456936, 9.399592940539153, 0.49347250490240335, 0.2455884124820454, 0.7413565973227614],
  [40.0, -105.0, -7.0, 2455483.2916666665, -7.945653294579095, 13.816667745437146, 0.49040509184344644, 0.25602001980087513, 0.7247901638860177],
  [40.0, -105.0, -7.0, 2455498.2916666665, -13.272196946576132, 16.263125534740556, 0.48870616282309687, 0.2672564093949367, 0.710155916251257],
  [40.0, -105.0, -7.0, 2455513.2916666665, -17.817194688310394, 15.858269246212924, 0.4889873130234632, 0.27916136998673885, 0.6988132560601875],
  [40.0, -105.0, -7.0, 2455528.2916666665, -21.206779232107458, 12.306818384281105, 0.49145359834424923, 0.290819078958505, 0.6920881177299935],
  [40.0, -105.0, -7.0, 2455543.2916666665, -23.108261711793812, 6.171441874466704, 0.49571427647606486, 0.30049066868464896, 0.6909378842674807],
  [40.0, -105.0, -7.0, 2455558.2916666665, -23.3056279499994, -1.1651096715423013, 0.500809103938571, 0.306159230201246, 0.695458977675896],
];

void main() {
  group('NOAA spreadsheet port', () {
    test('matches declination, equation of time, noon, sunrise, sunset', () {
      for (final r in noaaRows) {
        final p = solarParams(r[3]);
        expect(p.declination, closeTo(r[4], 1e-9));
        expect(p.equationOfTime, closeTo(r[5], 1e-9));
        final row = spreadsheetRow(r[3], r[0], r[1], r[2]);
        expect(row.solarNoon, closeTo(r[6], 1e-11));
        expect(row.sunrise!, closeTo(r[7], 1e-11));
        expect(row.sunset!, closeTo(r[8], 1e-11));
      }
    });

    test('event-iterated sunrise is within a minute of the spreadsheet', () {
      // Year sheet, 2010-06-21 at noon: sunrise 0.2300... LST (tz -7).
      final rise = sunEvent(DateTime.utc(2010, 6, 21), 40, -105, rising: true)!;
      final set = sunEvent(DateTime.utc(2010, 6, 21), 40, -105, rising: false)!;
      // Day sheet (tz -6): sunrise 05:31:16 MDT = 11:31:16 UTC, sunset 20:32:09 MDT.
      expect(rise.difference(DateTime.utc(2010, 6, 21, 11, 31, 16)).inSeconds.abs(),
          lessThan(60));
      expect(set.difference(DateTime.utc(2010, 6, 22, 2, 32, 9)).inSeconds.abs(),
          lessThan(60));
    });
  });

  group('sun clock', () {
    const lat = 52.52, lon = 13.405; // Berlin

    test('sunrise reads 06:00 and sunset 18:00', () {
      final day = DateTime.utc(2026, 11, 8);
      final rise = sunEvent(day, lat, lon, rising: true)!;
      final set = sunEvent(day, lat, lon, rising: false)!;
      final atRise = sunClock(rise, lat, lon);
      final atSet = sunClock(set, lat, lon);
      expect(atRise.sunTime.inSeconds, closeTo(6 * 3600, 1));
      expect(atSet.sunTime.inSeconds, closeTo(18 * 3600, 1));
      final mid = rise.add(set.difference(rise) ~/ 2);
      expect(sunClock(mid, lat, lon).sunTime.inSeconds, closeTo(12 * 3600, 1));
      // November in Berlin: short day hours, long night hours.
      expect(sunClock(mid, lat, lon).realMinutesPerSunHour, lessThan(60));
    });

    test('is continuous and monotonic over two days', () {
      var t = DateTime.utc(2026, 3, 20);
      var last = sunClock(t, lat, lon).sunTime.inSeconds;
      for (var i = 0; i < 2 * 24 * 60; i++) {
        t = t.add(const Duration(minutes: 1));
        final now = sunClock(t, lat, lon).sunTime.inSeconds;
        final step = (now - last) % (24 * 3600);
        expect(step, inInclusiveRange(1, 120), reason: 'at $t');
        last = now;
      }
    });

    test('falls back to solar time in polar day', () {
      final r = sunClock(DateTime.utc(2026, 6, 21, 12), 78.22, 15.65); // Svalbard
      expect(r.mode, SunClockMode.solarTimeFallback);
      expect(r.isDay, isTrue);
    });

    test('solar-time fallback is continuous across 00:00 UTC and midnight',
        () {
      // Utqiaġvik in polar night: solar noon is near 22:27 UTC and moves by
      // about 30 s a day, so a fixed noon per day would step back.
      const la = 71.29, lo = -156.79;
      var t = DateTime.utc(2026, 12, 20);
      var last = sunClock(t, la, lo).sunTime.inMilliseconds;
      for (var i = 0; i < 2 * 24 * 60; i++) {
        t = t.add(const Duration(minutes: 1));
        final r = sunClock(t, la, lo);
        expect(r.mode, SunClockMode.solarTimeFallback);
        final now = r.sunTime.inMilliseconds;
        final step = (now - last) % (24 * 3600 * 1000);
        expect(step, inInclusiveRange(59900, 60100), reason: 'at $t');
        last = now;
      }
      // 12:00 exactly at each solar noon.
      final noon = solarNoon(DateTime.utc(2026, 12, 21), lo);
      expect(sunClock(noon, la, lo).sunTime.inMilliseconds,
          closeTo(12 * 3600 * 1000, 1));
    });

    test('reads night in the last short night before the midnight sun', () {
      // Tromsø: sunset 22:29 UTC, sunrise 22:51 UTC. The sunrise used to be
      // lost, so the clock fell back to solar time and said "day".
      final r = sunClock(DateTime.utc(2026, 5, 17, 22, 40), 69.65, 18.96);
      expect(r.mode, SunClockMode.normal);
      expect(r.isDay, isFalse);
      expect(r.next!.isSunrise, isTrue);
    });
  });

  group('events next to polar day and night', () {
    // Elevation of the sun's centre (deg), without refraction.
    double elevation(DateTime t, double lat, double lon) {
      final p = solarParams(julianDay(t));
      final utcMin = t.hour * 60 + t.minute + t.second / 60;
      final ha = (utcMin + 4 * lon + p.equationOfTime) / 4 - 180;
      double r(double d) => d * math.pi / 180;
      final s = math.sin(r(lat)) * math.sin(r(p.declination)) +
          math.cos(r(lat)) * math.cos(r(p.declination)) * math.cos(r(ha));
      return math.asin(s) * 180 / math.pi;
    }

    // Lowest elevation between the solar noon of [day] and the noon a day
    // before (rising) or after (setting), sampled every minute.
    double lowest(DateTime day, double lat, double lon, bool rising) {
      final noon = solarNoon(day, lon);
      final from = rising ? noon.subtract(const Duration(days: 1)) : noon;
      var low = 90.0;
      for (var m = 0; m <= 24 * 60; m++) {
        low = math.min(
            low, elevation(from.add(Duration(minutes: m)), lat, lon));
      }
      return low;
    }

    // An event exists exactly when the sun really dips below the elevation
    // in that night. Days within 0.01° of the limit are left out.
    void check(String place, double lat, double lon, double elev,
        DateTime from, DateTime to,
        DateTime? Function(DateTime day, bool rising) event) {
      for (var d = from; d.isBefore(to); d = d.add(const Duration(days: 1))) {
        for (final rising in [true, false]) {
          final low = lowest(d, lat, lon, rising);
          if ((low - elev).abs() < 0.01) continue;
          expect(event(d, rising) != null, low < elev,
              reason: '$place ${d.toIso8601String()} rising: $rising, '
                  'lowest $low');
        }
      }
    }

    test('sunrise and sunset around the midnight sun (Tromsø, Kiruna)', () {
      for (final (place, lat, lon) in [
        ('Tromsø', 69.65, 18.96),
        ('Kiruna', 67.8557, 20.2253),
      ]) {
        check(place, lat, lon, -0.833, DateTime.utc(2026, 5, 10),
            DateTime.utc(2026, 8, 5),
            (d, rising) => sunEvent(d, lat, lon, rising: rising));
      }
      expect(sunEvent(DateTime.utc(2026, 5, 18), 69.65, 18.96, rising: true),
          DateTime.utc(2026, 5, 17, 22, 51, 5, 589));
      expect(sunEvent(DateTime.utc(2026, 7, 25), 69.65, 18.96, rising: false),
          DateTime.utc(2026, 7, 25, 22, 37, 40, 697));
    });

    test('polar night still has no sunrise or sunset', () {
      final d = DateTime.utc(2026, 12, 15);
      expect(sunEvent(d, 69.65, 18.96, rising: true), isNull);
      expect(sunEvent(d, 69.65, 18.96, rising: false), isNull);
    });

    test('blue-hour angle around the white nights (Anchorage)', () {
      const lat = 61.22, lon = -149.90;
      check('Anchorage', lat, lon, -6, DateTime.utc(2026, 5, 1),
          DateTime.utc(2026, 8, 15),
          (d, rising) => sunAtElevation(d, lat, lon, -6, rising: rising));
    });
  });
}
