import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sun_clock/l10n/l10n.dart';
import 'package:sun_clock/year_charts.dart';
import 'package:sun_clock/zone.dart';

/// Layout of the year charts and the day-offset card: label room, label
/// sides, steady card height, the live value in the grid, screen readers.
void main() {
  setUpAll(initZones);

  const lat = 52.52, lon = 13.405; // Berlin

  Future<void> pump(WidgetTester tester,
      {required DateTime now,
      Size size = const Size(360, 1600),
      double textScale = 1,
      Locale? locale,
      bool grid = false}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final charts = YearCharts(
        lat: lat,
        lon: lon,
        zone: zoneAt(lat, lon),
        clock: () => now,
        map: grid ? (_) => const Card(child: SizedBox.expand()) : null,
        fill: grid);
    await tester.pumpWidget(MaterialApp(
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: grid
            ? Padding(padding: const EdgeInsets.all(16), child: charts)
            : SingleChildScrollView(child: charts),
      ),
    ));
    await tester.pump();
  }

  List<LineChart> charts(WidgetTester tester) =>
      tester.widgetList<LineChart>(find.byType(LineChart)).toList();

  testWidgets('the label slots grow with the text size', (tester) async {
    final now = DateTime.utc(2026, 3, 10, 12);
    await pump(tester, now: now);
    final small = [
      for (final c in charts(tester)) c.data.titlesData.leftTitles.sideTitles
    ];
    final smallBottom = charts(tester)
        .first
        .data
        .titlesData
        .bottomTitles
        .sideTitles
        .reservedSize;

    await pump(tester, now: now, textScale: 2);
    final large = [
      for (final c in charts(tester)) c.data.titlesData.leftTitles.sideTitles
    ];
    for (var i = 0; i < large.length; i++) {
      expect(large[i].reservedSize, greaterThan(small[i].reservedSize));
    }
    expect(
        charts(tester)
            .first
            .data
            .titlesData
            .bottomTitles
            .sideTitles
            .reservedSize,
        greaterThan(smallBottom));

    // Every y label fits its slot on one line.
    for (final c in charts(tester)) {
      final slot = c.data.titlesData.leftTitles.sideTitles.reservedSize;
      final paragraphs = find.descendant(
          of: find.byWidget(c), matching: find.byType(RichText));
      for (final e in paragraphs.evaluate()) {
        final p = e.renderObject! as RenderParagraph;
        expect(p.getMaxIntrinsicWidth(double.infinity), lessThanOrEqualTo(slot),
            reason: (p.text as TextSpan).toPlainText());
      }
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('the stacked charts keep one label slot, so the plots line up',
      (tester) async {
    // Large text, and a language whose minute and hour labels are wider
    // than "24:00".
    for (final (scale, locale) in [(2.0, 'en'), (1.0, 'de'), (1.0, 'ru')]) {
      await pump(tester,
          now: DateTime.utc(2026, 3, 10, 12),
          textScale: scale,
          locale: Locale(locale));
      final slots = {
        for (final c in charts(tester))
          c.data.titlesData.leftTitles.sideTitles.reservedSize
      };
      expect(slots, hasLength(1), reason: '$locale at ${scale}x: $slots');
    }
  });

  testWidgets('"today" and "now" are labelled on the side with room',
      (tester) async {
    Alignment todayAlign(int chart) => charts(tester)[chart]
        .data
        .extraLinesData
        .verticalLines
        .single
        .label
        .alignment;
    Alignment nowAlign() => charts(tester)[1]
        .data
        .extraLinesData
        .verticalLines
        .last
        .label
        .alignment;

    // 7 December, 22:30 in Berlin: late in the year and late in the day.
    await pump(tester, now: DateTime.utc(2026, 12, 7, 21, 30));
    expect(todayAlign(0), Alignment.topLeft);
    expect(todayAlign(2), Alignment.topLeft);
    expect(nowAlign(), Alignment.topLeft);

    // 10 March, 09:00: room to the right.
    await pump(tester, now: DateTime.utc(2026, 3, 10, 8));
    expect(todayAlign(0), Alignment.topRight);
    expect(todayAlign(2), Alignment.topRight);
    expect(nowAlign(), Alignment.topRight);
  });

  testWidgets('scrubbing a year chart does not change the offset card height',
      (tester) async {
    await pump(tester, now: DateTime.utc(2026, 3, 10, 12));
    final card = find
        .ancestor(
            of: find.text('Sun time vs local time'),
            matching: find.byType(Card))
        .first;
    final before = tester.getSize(card).height;

    // Scrub the hour chart near the end of the year, far from today.
    final hours = tester.getRect(find.byType(LineChart).last);
    final g = await tester.startGesture(hours.centerRight - const Offset(8, 0));
    await tester.pump();
    await g.moveBy(const Offset(-4, 0));
    await tester.pump();
    expect(find.textContaining('Now:'), findsOneWidget,
        reason: 'the slot is kept, hidden');
    expect(tester.getSize(card).height, before);
    await g.up();
    await tester.pump();
    expect(tester.getSize(card).height, before);
  });

  testWidgets('the grid keeps the live value in full', (tester) async {
    await pump(tester,
        now: DateTime.utc(2026, 3, 10, 12),
        size: const Size(640, 400),
        locale: const Locale('de'),
        grid: true);
    final value = find.textContaining('Jetzt:');
    expect(value, findsOneWidget);
    final p = tester.renderObject<RenderParagraph>(
        find.descendant(of: value, matching: find.byType(RichText)));
    expect(p.didExceedMaxLines, isFalse);
    expect(p.size.width,
        greaterThanOrEqualTo(p.getMaxIntrinsicWidth(double.infinity) - 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('screen readers get a summary of each chart', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, now: DateTime.utc(2026, 3, 10, 12));
    expect(find.bySemanticsLabel(RegExp(r'^Sunrise: \d\d:\d\d to \d\d:\d\d')),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Day hour: \d+ min to \d+ min')),
        findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Sun time vs local time: .+ to ')),
        findsOneWidget);
    semantics.dispose();
  });
}
