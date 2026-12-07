import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sun_clock/clock_view.dart';
import 'package:sun_clock/home_widget.dart';
import 'package:sun_clock/l10n/l10n.dart';
import 'package:sun_clock/location_model.dart';
import 'package:sun_clock/sun_clock.dart';
import 'package:sun_clock/widget_editor.dart';
import 'package:sun_clock/zone.dart';

void main() {
  setUpAll(initZones);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('WidgetConfig', () {
    // Every field away from its default, so a key read under the wrong
    // name (and so falling back to the default) fails the round trip.
    const changed = <String, WidgetConfig>{
      'clocks': WidgetConfig(clocks: WidgetClocks.both),
      'layout': WidgetConfig(layout: WidgetLayout.side),
      'first': WidgetConfig(first: WidgetFirst.local),
      'labels': WidgetConfig(labels: true),
      'dayNight': WidgetConfig(dayNight: false),
      'next': WidgetConfig(next: false),
      'hourLength': WidgetConfig(hourLength: true),
      'dayLength': WidgetConfig(dayLength: true),
      'offset': WidgetConfig(offset: true),
      'place': WidgetConfig(place: true),
      'switchTime': WidgetConfig(switchTime: true),
      'percent': WidgetConfig(percent: true),
      'progress': WidgetConfig(progress: true),
      'count': WidgetConfig(count: WidgetCount.up),
      'background': WidgetConfig(background: 0x80FFFFFF),
      'corners': WidgetConfig(corners: 28),
      'autoColors': WidgetConfig(autoColors: false),
      'timeColor': WidgetConfig(timeColor: 0xFF000000),
      'textColor': WidgetConfig(textColor: 0xDE000000),
    };

    test('round-trips through its map', () {
      const c = WidgetConfig(
        clocks: WidgetClocks.both,
        layout: WidgetLayout.side,
        first: WidgetFirst.local,
        labels: true,
        dayNight: false,
        next: false,
        hourLength: true,
        dayLength: true,
        offset: true,
        place: true,
        switchTime: true,
        percent: true,
        progress: true,
        count: WidgetCount.up,
        background: 0x80FFFFFF,
        corners: 28,
        autoColors: false,
        timeColor: 0xFF000000,
        textColor: 0xDE000000,
      );
      final m = c.toMap();
      expect(m.keys.toSet(), changed.keys.toSet());
      for (final k in m.keys) {
        expect(m[k], isNot(const WidgetConfig().toMap()[k]), reason: k);
      }
      expect(WidgetConfig.fromMap(m), c);
    });

    test('each field is written and read under its own key', () {
      const d = WidgetConfig();
      for (final MapEntry(key: k, value: c) in changed.entries) {
        final m = c.toMap();
        expect(m[k], isNot(d.toMap()[k]), reason: k);
        expect(WidgetConfig.fromMap(m), c, reason: k);
        // Only that key differs from the defaults.
        for (final other in m.keys.where((o) => o != k)) {
          expect(m[other], d.toMap()[other], reason: '$k changed $other');
        }
      }
    });

    test('reads colours sent back as negative ints and ignores junk', () {
      final c = WidgetConfig.fromMap({
        'background': 0x801C1B17 - 0x100000000, // as Android's Int
        'clocks': 'all',
        'corners': 5,
        'labels': 'yes',
      });
      expect(c.background, 0x801C1B17);
      expect(c.clocks, WidgetClocks.sun);
      expect(c.corners, 16);
      expect(c.labels, isFalse);
    });

    test('counts down unless an older bar was filling up', () {
      expect(const WidgetConfig().count, WidgetCount.down);
      expect(WidgetConfig.fromMap({}).count, WidgetCount.down);
      // Saved before the direction existed: the bar keeps filling up.
      expect(WidgetConfig.fromMap({'progress': true}).count, WidgetCount.up);
      expect(WidgetConfig.fromMap({'progress': true, 'count': 'down'}).count,
          WidgetCount.down);
      expect(
          WidgetConfig.fromMap({'progress': true, 'count': 'sideways'}).count,
          WidgetCount.down);
    });

    test('opacity keeps the colour', () {
      final c = const WidgetConfig(background: 0xFF123456).withOpacity(0.5);
      expect(c.background & 0xFFFFFF, 0x123456);
      expect(c.opacity, closeTo(0.5, 0.01));
    });

    test('primary and secondary clocks', () {
      expect(const WidgetConfig(clocks: WidgetClocks.local).primary,
          WidgetFirst.local);
      expect(const WidgetConfig(clocks: WidgetClocks.local).secondary, isNull);
      const both =
          WidgetConfig(clocks: WidgetClocks.both, first: WidgetFirst.local);
      expect(both.primary, WidgetFirst.local);
      expect(both.secondary, WidgetFirst.sun);
    });
  });

  test('day progress', () {
    expect(dayProgress(const Duration(hours: 6)), 0);
    expect(dayProgress(const Duration(hours: 12)), 0.5);
    expect(dayProgress(const Duration(hours: 0)), 0.5);
    expect(dayProgress(const Duration(hours: 3)), 0.75);
  });

  test('percent left and passed add up to 100', () {
    for (var m = 0; m < 1440; m += 7) {
      final t = Duration(minutes: m, seconds: 13);
      expect(
          countedPercent(WidgetCount.down, t) +
              countedPercent(WidgetCount.up, t),
          100);
    }
    expect(countedPercent(WidgetCount.up, const Duration(hours: 6)), 0);
    expect(countedPercent(WidgetCount.down, const Duration(hours: 6)), 100);
    // One second before sunset: 99 % passed, so 1 % (not 0 %) left.
    expect(
        countedPercent(WidgetCount.down,
            const Duration(hours: 17, minutes: 59, seconds: 59)),
        1);
    expect(countedProgress(WidgetCount.down, const Duration(hours: 9)), 0.75);
    expect(countedProgress(WidgetCount.up, const Duration(hours: 9)), 0.25);
  });

  test('countdown steps with the clock minute', () {
    final event = DateTime.utc(2026, 12, 7, 15, 42, 30);
    expect(
        clockMinutesBetween(DateTime.utc(2026, 12, 7, 15, 41, 59), event), 1);
    expect(clockMinutesBetween(DateTime.utc(2026, 12, 7, 15, 42, 0), event), 0);
    expect(
        clockMinutesBetween(DateTime.utc(2026, 12, 7, 13, 28, 50), event), 134);
  });

  group('bar', () {
    SunClockReading at(Duration sunTime, {bool polar = false}) =>
        SunClockReading(
          sunTime: sunTime,
          isDay: true,
          realMinutesPerSunHour: 60,
          previous: polar ? null : SunEvent(DateTime.utc(2026, 6, 21, 4), true),
          next: polar ? null : SunEvent(DateTime.utc(2026, 6, 21, 20), false),
          mode: polar ? SunClockMode.solarTimeFallback : SunClockMode.normal,
        );
    const on = WidgetConfig(progress: true);

    test('shows the part of the day left or passed', () {
      expect(barValue(on, at(const Duration(hours: 9))), 0.75);
      expect(
          barValue(
              on.copyWith(count: WidgetCount.up), at(const Duration(hours: 9))),
          0.25);
    });

    test('is hidden when off, without a position and in polar day', () {
      expect(
          barValue(const WidgetConfig(), at(const Duration(hours: 9))), isNull);
      expect(barValue(on, null), isNull);
      // Polar day at 02:00 solar time: no sunset to count to, so no bar
      // (it would otherwise use the night's arithmetic).
      expect(barValue(on, at(const Duration(hours: 2), polar: true)), isNull);
    });
  });

  group('automatic colours', () {
    test('a light background gets dark clocks', () {
      for (final bg in [0xFFFFFFFF, 0xFFFFF8E1, 0xFFFFB300, 0xFF90CAF9]) {
        expect(isLightBackground(bg), isTrue, reason: bg.toRadixString(16));
        expect(autoClockColor(bg, true), 0xFF8A5100);
        expect(autoClockColor(bg, false), 0xFF283593);
      }
      for (final bg in [0xFF1C1B17, 0xFF000000, 0xFF1A237E, 0xFF5D4037]) {
        expect(isLightBackground(bg), isFalse, reason: bg.toRadixString(16));
        expect(autoClockColor(bg, true), 0xFFFFB300);
        expect(autoClockColor(bg, false), 0xFF9FA8DA);
      }
      // Mostly see-through: the wallpaper shows, so it counts as dark.
      expect(isLightBackground(0x7FFFFFFF), isFalse);
      expect(isLightBackground(0x80FFFFFF), isTrue);
    });

    test('default text colours follow the background', () {
      const dark = WidgetConfig();
      final light = withBackground(dark, 0xFFFFF8E1);
      expect(light.background, 0xFFFFF8E1);
      expect(light.textColor, 0xDE000000);
      expect(withBackground(light, 0xFF263238).textColor, 0xB3FFFFFF);
      expect(
          withBackground(dark.copyWith(textColor: 0xFFFFFFFF), 0xFFFFFFFF)
              .textColor,
          0xDE000000);
      // A colour picked by hand stays.
      expect(
          withBackground(dark.copyWith(textColor: 0xFFFF7043), 0xFFFFFFFF)
              .textColor,
          0xFFFF7043);
      // Lowering the opacity of a white background below half.
      expect(withBackground(light, 0x66FFF8E1).textColor, 0xB3FFFFFF);
    });
  });

  test('screen readers name colours and their opacity', () {
    final l = lookupAppLocalizations(const Locale('en'));
    expect(colorName(l, 0xFFFFFFFF), l.colorWhite);
    expect(colorName(l, 0xB3FFFFFF), '${l.colorWhite}, ${l.opacity('70')}');
    expect(colorName(l, 0xDE000000), '${l.colorBlack}, ${l.opacity('87')}');
    expect(colorName(l, 0x8A000000), '${l.colorBlack}, ${l.opacity('54')}');
    expect(colorName(l, 0xFF123456), '#123456');
  });

  test('offset is the difference of the clocks as shown', () {
    // Sun 12:00:50 shows 12:00, local 11:59:10 shows 11:59: one minute,
    // although the exact difference is nearer two.
    expect(
        shownOffsetMinutes(const Duration(hours: 12, seconds: 50),
            DateTime(2026, 12, 7, 11, 59, 10)),
        1);
    // Sun 12:00:10 and local 11:59:50 are 20 s apart but show 1 min.
    expect(
        shownOffsetMinutes(const Duration(hours: 12, seconds: 10),
            DateTime(2026, 12, 7, 11, 59, 50)),
        1);
    // Across midnight, both ways.
    expect(
        shownOffsetMinutes(
            const Duration(seconds: 30), DateTime(2026, 12, 7, 23, 59)),
        1);
    expect(
        shownOffsetMinutes(const Duration(hours: 23, minutes: 59),
            DateTime(2026, 12, 7, 0, 1)),
        -2);
    expect(
        shownOffsetMinutes(
            const Duration(hours: 12), DateTime(2026, 12, 7, 12)),
        0);
  });

  test('bar keeps clear of rounded corners', () {
    expect(WidgetShape.barInsetFor(0), 0);
    expect(WidgetShape.barInsetFor(8), 0);
    expect(WidgetShape.barInsetFor(16), 8);
    expect(WidgetShape.barInsetFor(28), 20);
    expect(barTrack(0xB3FFFFFF), 0x40FFFFFF);
  });

  group('information line', () {
    final l = lookupAppLocalizations(const Locale('en'));
    // Day from 07:00 to 16:00 UTC; now 13:28:50, sun time 14:59.
    final rise = SunEvent(DateTime.utc(2026, 12, 7, 7), true);
    final set = SunEvent(DateTime.utc(2026, 12, 7, 16), false);
    final now = DateTime.utc(2026, 12, 7, 13, 28, 50);
    final reading = SunClockReading(
      sunTime: const Duration(hours: 14, minutes: 59),
      isDay: true,
      realMinutesPerSunHour: 45,
      previous: rise,
      next: set,
      mode: SunClockMode.normal,
    );
    // Items are glued with no-break spaces; compare with plain ones.
    String detail(WidgetConfig c, [SunClockReading? r]) =>
        widgetDetail(l, c, r ?? reading, now,
            place: 'Berlin',
            hasPosition: true,
            time: (t) => hm(t)).replaceAll('\u00A0', ' ');
    const none = WidgetConfig(dayNight: false, next: false);

    test('lines break only between items, not inside them', () {
      final line = widgetDetail(
          l, none.copyWith(switchTime: true, place: true), reading, now,
          place: 'Frankfurt am Main', hasPosition: true, time: (t) => hm(t));
      expect(line,
          'sunset\u00A0in\u00A02\u00A0h\u00A032\u00A0min\u00A0· Frankfurt am Main');
    });

    test('counts down to the next sunset', () {
      expect(detail(none.copyWith(switchTime: true)), 'sunset in 2 h 32 min');
      expect(detail(none.copyWith(next: true, switchTime: true)),
          contains('· in 2 h 32 min'));
    });

    test('counts up from the last sunrise', () {
      expect(detail(none.copyWith(switchTime: true, count: WidgetCount.up)),
          '6 h 28 min since sunrise');
    });

    test('percentages and length of the day', () {
      // 14:59 sun time: 74 % of the day passed.
      expect(detail(none.copyWith(percent: true)), '26 % of day left');
      expect(detail(none.copyWith(percent: true, count: WidgetCount.up)),
          '74 % of day passed');
      expect(detail(none.copyWith(dayLength: true)), 'day lasts 9 h 0 min');
    });

    test('offset follows the shown clocks', () {
      // Sun time 14:59, local 13:28 (now is 13:28:50).
      expect(detail(none.copyWith(offset: true)), 'sun time 1 h 31 min ahead');
    });

    test('left out in polar day or night', () {
      final polar = SunClockReading(
        sunTime: const Duration(hours: 12),
        isDay: true,
        realMinutesPerSunHour: 60,
        previous: null,
        next: null,
        mode: SunClockMode.solarTimeFallback,
      );
      expect(
          detail(
              none.copyWith(switchTime: true, percent: true, dayLength: true),
              polar),
          '');
    });
  });

  testWidgets('preview shows both clocks side by side without overflow',
      (tester) async {
    final model = LocationModel()..setFromMap(52.52, 13.405);
    // The Android size and the small square iOS widget.
    for (final size in const [Size(280, 130), Size(130, 130)]) {
      for (final c in const [
        WidgetConfig(),
        WidgetConfig(
            clocks: WidgetClocks.both,
            layout: WidgetLayout.side,
            labels: true,
            offset: true,
            hourLength: true,
            place: true,
            switchTime: true,
            percent: true,
            dayLength: true,
            progress: true),
        WidgetConfig(clocks: WidgetClocks.both, labels: true),
        WidgetConfig(
            clocks: WidgetClocks.both,
            labels: true,
            first: WidgetFirst.local,
            offset: true,
            place: true,
            progress: true),
        WidgetConfig(clocks: WidgetClocks.local),
      ]) {
        await tester.pumpWidget(MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Center(
            child: SizedBox(
                width: size.width,
                height: size.height,
                child: WidgetPreview(config: c, model: model)),
          ),
        ));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: '$size ${c.toMap()}');
        final texts = tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data ?? '')
            .toList();
        if (c.showsSun) {
          expect(texts.any((t) => RegExp(r'^\d\d:\d\d$').hasMatch(t)), isTrue,
              reason: 'sun time in $texts');
        }
        if (c.offset) {
          expect(texts.any((t) => t.replaceAll(' ', ' ').contains('sun time')),
              isTrue);
        }
        await tester.pumpWidget(const SizedBox());
      }
    }
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  group('editor', () {
    const channel = MethodChannel('sun_clock/widgets');
    final names = lookupAppLocalizations(const Locale('en')).clockNames;
    late List<String> calls;
    setUp(() {
      calls = [];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        return null;
      });
    });
    tearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null));

    Future<void> open(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size * 3;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final model = LocationModel()..setFromMap(52.52, 13.405);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<WidgetConfig>(
                    builder: (_) => WidgetEditorPage(id: 1, model: model))),
            child: const Text('open'),
          ),
        ),
      ));
      await tester.tap(find.text('open'));
      // The preview ticks, so it never settles: wait out the transition.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    for (final (name, size) in const [
      ('portrait', Size(390, 800)),
      ('landscape', Size(800, 380)),
      ('split screen', Size(390, 300)),
    ]) {
      testWidgets('lays out in $name', (tester) async {
        await open(tester, size);
        expect(tester.takeException(), isNull);
        expect(find.byType(WidgetPreview), findsOneWidget);
        expect(find.text(names, skipOffstage: false), findsOneWidget);
        // Landscape: the preview sits beside the options.
        final preview = tester.getRect(find.byType(WidgetPreview));
        final option = tester.getRect(find.text(names, skipOffstage: false));
        expect(preview.right < option.left, name == 'landscape');
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 1)); // saves the place
      });
    }

    testWidgets('Back sends the last change at once', (tester) async {
      await open(tester, const Size(390, 800));
      await tester.tap(find.text(names));
      await tester.pump();
      expect(calls, isNot(contains('setConfig')));
      // Back before the save timer: the change goes out during the pop,
      // ahead of the widget list's reload.
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(calls.where((c) => c == 'setConfig'), hasLength(1));
      // Not sent again by the timer or when the editor closes.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
      expect(calls.where((c) => c == 'setConfig'), hasLength(1));
    });

    testWidgets('a quick second Done closes only the editor', (tester) async {
      await open(tester, const Size(390, 800));
      final done = lookupAppLocalizations(const Locale('en')).done;
      // The phone takes a moment to store the settings: both taps land
      // before the first save has come back.
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return null;
      });
      await tester.tap(find.text(done));
      await tester.tap(find.text(done));
      await tester.pump(const Duration(milliseconds: 150));
      await tester.pump(const Duration(milliseconds: 500));
      expect(tester.takeException(), isNull);
      expect(find.byType(WidgetEditorPage), findsNothing);
      expect(find.text('open'), findsOneWidget);
      expect(calls.where((c) => c == 'setConfig'), hasLength(1));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });
}
