import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import 'animated_range.dart';
import 'clock_view.dart';
import 'day_offset_chart.dart';
import 'l10n/l10n.dart';
import 'year_data.dart';
import 'zone.dart';

/// The two year charts shown below the clock.
class YearCharts extends StatefulWidget {
  final double lat;
  final double lon;
  final tz.Location zone;

  /// The current time; replaceable in tests.
  final DateTime Function() clock;

  /// Given on wide screens: the charts and the map it builds are laid out
  /// in two columns and two rows. With [fill], each panel is half the given
  /// height and half the width, the charts stretched to fill it, and the
  /// map is built with a null height (fill its panel); otherwise the panels
  /// keep their natural height.
  final Widget Function(double? height)? map;

  /// The panels fill the height they are given (one page) instead of
  /// keeping their natural height.
  final bool fill;

  /// With [fill]: each row of panels this tall instead of half the given
  /// height, for when one page is too short (the page then scrolls).
  final double? panelHeight;

  const YearCharts(
      {super.key,
      required this.lat,
      required this.lon,
      required this.zone,
      this.clock = DateTime.now,
      this.map,
      this.fill = false,
      this.panelHeight});

  @override
  State<YearCharts> createState() => _YearChartsState();
}

class _YearChartsState extends State<YearCharts> {
  final _cache = YearDataCache();

  /// The day under the finger in a year chart, or null: the day chart
  /// between the year charts shows that day, and today otherwise.
  final _scrubDay = ValueNotifier<int?>(null);

  /// At most this many chart updates per second while the map is dragged.
  static const _minInterval = Duration(milliseconds: 100);

  // The position the charts show. While the map is dragged the location
  // changes every frame, and each change recomputes the whole year, so the
  // charts follow at most every [_minInterval], with a trailing update for
  // the final position.
  late double _lat = widget.lat;
  late double _lon = widget.lon;
  late tz.Location _zone = widget.zone;

  /// Runs for [_minInterval] after each update; changes meanwhile wait.
  Timer? _cooldown;

  // The "today" marker (and after New Year the whole year) moves at local
  // midnight in the location's zone. A timer set for that moment rebuilds
  // the charts once a day instead of with every clock tick.
  Timer? _midnight;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _newDay);
    _scheduleMidnight();
  }

  @override
  void didUpdateWidget(YearCharts old) {
    super.didUpdateWidget(old);
    // The first change after a pause shows at once (build follows this);
    // later ones wait for the cooldown to end.
    if (_cooldown == null && _behind) _follow();
  }

  void _onScrub(int? i) => _scrubDay.value = i;

  bool get _behind =>
      widget.lat != _lat || widget.lon != _lon || widget.zone != _zone;

  void _follow() {
    final zoneChanged = widget.zone != _zone;
    _lat = widget.lat;
    _lon = widget.lon;
    _zone = widget.zone;
    if (zoneChanged) _scheduleMidnight();
    _cooldown = Timer(_minInterval, _cooldownEnded);
  }

  void _cooldownEnded() {
    _cooldown = null;
    if (mounted && _behind) setState(_follow); // the trailing update
  }

  void _scheduleMidnight() {
    _midnight?.cancel();
    final now = inZone(widget.clock(), _zone);
    // Midnight is skipped on a few DST days; TZDateTime then moves it on.
    final next = tz.TZDateTime(_zone, now.year, now.month, now.day + 1);
    final wait = next.difference(now) + const Duration(seconds: 1);
    _midnight =
        Timer(wait.isNegative ? const Duration(seconds: 1) : wait, _newDay);
  }

  // Also called on resume: timers can run late while the phone sleeps.
  void _newDay() {
    if (!mounted) return;
    setState(() {});
    _scheduleMidnight();
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _cooldown?.cancel();
    _lifecycle.dispose();
    _scrubDay.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final today = inZone(widget.clock(), _zone);
    final days = _cache.get(today.year, _lat, _lon, _zone);
    final todayIndex = DateTime.utc(today.year, today.month, today.day)
        .difference(DateTime.utc(today.year))
        .inDays
        .toDouble();
    final hasPolar = days.any((d) => d.polar != PolarState.none);

    // Equal panels need room for the titles and a usable chart; with very
    // large text on a short screen the grid keeps its natural heights.
    final grid = widget.map != null && widget.fill;
    final sunTimes = _Section(
      fill: grid,
      title: l.sunriseAndSunset,
      subtitle: l.chartLocalTime('${today.year}', zoneLabel(_zone, today)),
      legend: [
        _LegendItem(dayColor, l.sunrise),
        _LegendItem(const Color(0xFFFF7043), l.sunset),
      ],
      chart:
          _SunTimesChart(days: days, todayIndex: todayIndex, onScrub: _onScrub),
    );
    // Next to or between the year charts, so it stays in view while either
    // is scrubbed.
    final offset = ValueListenableBuilder<int?>(
      valueListenable: _scrubDay,
      builder: (context, i, _) => DayOffsetSection(
        lat: _lat,
        lon: _lon,
        zone: _zone,
        day: i == null || i >= days.length ? null : days[i].date,
        clock: widget.clock,
        compact: grid,
        section: (title, subtitle, legend, chart,
                {trailing, subtitleReserve = const []}) =>
            _Section(
                fill: grid,
                title: title,
                subtitle: subtitle,
                legend: legend,
                chart: chart,
                trailing: trailing,
                subtitleReserve: subtitleReserve),
      ),
    );
    final hours = _Section(
      fill: grid,
      title: l.sunHourLengthTitle,
      subtitle: l.sunHourLengthSubtitle,
      legend: [
        _LegendItem(dayColor, l.dayHour),
        _LegendItem(nightColor, l.nightHour),
      ],
      chart: _HourLengthChart(
          days: days, todayIndex: todayIndex, onScrub: _onScrub),
    );
    final polarNote = Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      child: Text(
        l.polarGapsNote,
        style: Theme.of(context)
            .textTheme
            .bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );

    final buildMap = widget.map;
    if (buildMap != null && !grid) {
      Widget row(Widget a, Widget b) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: a),
              const SizedBox(width: 16),
              Expanded(child: b),
            ],
          );
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        row(sunTimes, offset),
        const SizedBox(height: 16),
        row(hours, buildMap(300)),
        if (hasPolar) polarNote,
      ]);
    }
    if (buildMap != null) {
      final map = buildMap(null);
      final rowHeight = widget.panelHeight;
      // Four equal panels: filling one screen, or each [panelHeight] tall.
      Widget row(Widget a, Widget b) {
        final r = Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: a),
            const SizedBox(width: 8),
            Expanded(child: b),
          ],
        );
        return rowHeight == null
            ? Expanded(child: r)
            : SizedBox(height: rowHeight, child: r);
      }

      final panels = [
        row(sunTimes, offset),
        const SizedBox(height: 8),
        row(hours, map),
      ];
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (rowHeight == null)
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: panels),
          )
        else
          ...panels,
        if (hasPolar) polarNote,
      ]);
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      sunTimes,
      const SizedBox(height: 16),
      offset,
      const SizedBox(height: 16),
      hours,
      if (hasPolar) polarNote,
    ]);
  }
}

/// Padding of a panel in the wide grid; the map panel uses it too, so the
/// four panel titles line up.
const gridPanelPadding = EdgeInsets.fromLTRB(12, 10, 12, 8);

class _Section extends StatelessWidget {
  final String title;
  final String subtitle;
  final List<Widget> legend;
  final Widget chart;

  /// In the wide grid: fill the panel, the chart taking whatever height is
  /// left, with tighter spacing and a one-line subtitle.
  final bool fill;

  /// With [fill]: a live value shown after the title; the title and
  /// subtitle are ellipsized first.
  final String? trailing;

  /// Without [fill]: other subtitles this section can switch to. The card
  /// keeps the height of the tallest, so it does not change height (and move
  /// the chart below under the finger) when the subtitle changes.
  final List<String> subtitleReserve;

  const _Section(
      {required this.title,
      required this.subtitle,
      required this.legend,
      required this.chart,
      this.fill = false,
      this.trailing,
      this.subtitleReserve = const []});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (fill) {
      return Card(
        elevation: 0,
        margin: EdgeInsets.zero,
        color:
            theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        child: Padding(
          padding: gridPanelPadding,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Title and subtitle on one line, to leave the chart room.
            LayoutBuilder(
              builder: (context, box) => Row(children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: title, style: theme.textTheme.titleSmall),
                      TextSpan(
                          text: '  $subtitle',
                          style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant)),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (trailing != null)
                  // Takes the room it needs first; only with very large
                  // text is it cut too, rather than overflowing the panel.
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: box.maxWidth),
                    child: Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: Text(trailing!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              fontFeatures: tabular)),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 4),
            Wrap(spacing: 12, children: legend),
            const SizedBox(height: 6),
            Expanded(child: chart),
          ]),
        ),
      );
    }
    final subtitleStyle = theme.textTheme.bodySmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: theme.textTheme.titleMedium),
          // The hidden reserves only take up room: the card is as tall as
          // the longest subtitle it can show.
          Stack(children: [
            for (final r in subtitleReserve)
              Visibility(
                visible: false,
                maintainSize: true,
                maintainAnimation: true,
                maintainState: true,
                child: Text(r, style: subtitleStyle),
              ),
            Text(subtitle, style: subtitleStyle),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 16, children: legend),
          const SizedBox(height: 16),
          SizedBox(height: 220, child: chart),
        ]),
      ),
    );
  }
}

class _LegendItem extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendItem(this.color, this.label);

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 14,
          height: 4,
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(2))),
      const SizedBox(width: 6),
      // Wraps instead of overflowing in a narrow grid column.
      Flexible(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
    ]);
  }
}

// ---------------------------------------------------------------------------

/// The style of the axis labels.
TextStyle? _axisStyle(BuildContext context) => Theme.of(context)
    .textTheme
    .labelSmall
    ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);

FlTitlesData _titles(BuildContext context,
    {required double yInterval,
    required String Function(double) yLabel,
    required int dayCount,
    required AxisMetrics metrics}) {
  final style = _axisStyle(context);
  // First letter of each month: J F M A M J J A S O N D.
  final months = [
    for (final m in monthNames(context.l10n)) m.substring(0, 1).toUpperCase()
  ];
  return FlTitlesData(
    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
    leftTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: metrics.left,
        interval: yInterval,
        getTitlesWidget: (v, meta) {
          // Only whole steps: the ends of a gliding range are fractional.
          if (!onInterval(v, yInterval)) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(right: axisLabelGap),
            // One line: a label that still does not fit runs out to the
            // left instead of breaking mid-number.
            child: Text(yLabel(v),
                style: style,
                textAlign: TextAlign.right,
                maxLines: 1,
                softWrap: false),
          );
        },
      ),
    ),
    bottomTitles: AxisTitles(
      sideTitles: SideTitles(
        showTitles: true,
        reservedSize: metrics.bottom,
        interval: dayCount / 12,
        getTitlesWidget: (v, meta) {
          final m = (v / (dayCount / 12)).round();
          if (m < 0 || m > 11) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.only(top: axisLabelGap),
            child: Text(months[m], style: style, maxLines: 1, softWrap: false),
          );
        },
      ),
    ),
  );
}

FlGridData _grid(BuildContext context, double yInterval, int dayCount) {
  final c = Theme.of(context).colorScheme.outlineVariant.withValues(alpha: 0.4);
  return FlGridData(
    drawVerticalLine: true,
    horizontalInterval: yInterval,
    verticalInterval: dayCount / 12,
    getDrawingHorizontalLine: (_) => FlLine(color: c, strokeWidth: 1),
    getDrawingVerticalLine: (_) => FlLine(color: c, strokeWidth: 1),
  );
}

/// The dashed "today" line. Its label goes on the side with more room:
/// fl_chart clips it at the plot's edge, and late in the year there is no
/// room to the right of the line.
VerticalLine _todayLine(BuildContext context, double x, double maxX) {
  final today = context.l10n.today;
  return VerticalLine(
    x: x,
    color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.7),
    strokeWidth: 1.5,
    dashArray: [4, 4],
    label: VerticalLineLabel(
      show: true,
      alignment: x > maxX / 2 ? Alignment.topLeft : Alignment.topRight,
      labelResolver: (_) => today,
      style: Theme.of(context).textTheme.labelSmall,
    ),
  );
}

/// A line chart you can scrub through with a finger.
///
/// A swipe that starts sideways belongs to the chart for its whole length
/// (the page does not take it over), a vertical swipe scrolls the page, and a
/// tap pins the infobox on that day until the next touch.
class _ScrubChart extends StatefulWidget {
  final LineChartData data;

  /// Width of the y labels; the plot starts this far from the left.
  final double reservedLeft;

  /// What a screen reader says for the chart, which it cannot see.
  final String summary;

  /// The day index under the finger, null when let go.
  final ValueChanged<int?>? onScrub;
  const _ScrubChart(this.data,
      {required this.reservedLeft, required this.summary, this.onScrub});

  @override
  State<_ScrubChart> createState() => _ScrubChartState();
}

class _ScrubChartState extends State<_ScrubChart> {
  int? _index;

  void _show(double dx, double width) {
    final d = widget.data;
    final plotWidth = width - widget.reservedLeft;
    if (plotWidth <= 0) return;
    final x =
        d.minX + (dx - widget.reservedLeft) / plotWidth * (d.maxX - d.minX);
    final i = x.round().clamp(d.minX.toInt(), d.maxX.toInt());
    if (i != _index) {
      setState(() => _index = i);
      widget.onScrub?.call(i);
    }
  }

  void _hide() {
    if (_index != null) {
      setState(() => _index = null);
      widget.onScrub?.call(null);
    }
  }

  LineChartData _withIndicators(LineChartData d) {
    final i = _index;
    if (i == null) return d;
    final spots = <LineBarSpot>[];
    final bars = <LineChartBarData>[];
    for (var b = 0; b < d.lineBarsData.length; b++) {
      final bar = d.lineBarsData[b];
      final hasSpot = i < bar.spots.length && bar.spots[i] != FlSpot.nullSpot;
      bars.add(bar.copyWith(showingIndicators: hasSpot ? [i] : []));
      if (hasSpot) spots.add(LineBarSpot(bar, b, bar.spots[i]));
    }
    return d.copyWith(
      lineBarsData: bars,
      showingTooltipIndicators:
          spots.isEmpty ? [] : [ShowingTooltipIndicators(spots)],
    );
  }

  @override
  Widget build(BuildContext context) {
    // A summary instead of the chart's own nodes: the drawing says nothing
    // to a screen reader, and the tap action it would offer pins the first
    // day of the year.
    return Semantics(
      container: true,
      label: widget.summary,
      child: ExcludeSemantics(child: _chart()),
    );
  }

  Widget _chart() {
    return LayoutBuilder(builder: (context, box) {
      final width = box.maxWidth;
      return RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: {
          HorizontalDragGestureRecognizer: GestureRecognizerFactoryWithHandlers<
              HorizontalDragGestureRecognizer>(
            HorizontalDragGestureRecognizer.new,
            (r) => r
              ..onDown = ((d) => _show(d.localPosition.dx, width))
              ..onUpdate = ((d) => _show(d.localPosition.dx, width))
              ..onEnd = ((_) => _hide())
              ..onCancel = _hide, // a vertical swipe went to the page
          ),
          TapGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<TapGestureRecognizer>(
            TapGestureRecognizer.new,
            (r) => r..onTapUp = ((d) => _show(d.localPosition.dx, width)),
          ),
        },
        child: LineChart(_withIndicators(widget.data), duration: Duration.zero),
      );
    });
  }
}

LineChartBarData _line(List<FlSpot> spots, Color color) => LineChartBarData(
      spots: spots,
      color: color,
      barWidth: 2.5,
      isCurved: false,
      dotData: const FlDotData(show: false),
    );

LineTouchData _touch(BuildContext context, List<DaySun> days,
    String Function(LineBarSpot s) valueText) {
  final theme = Theme.of(context);
  final l = context.l10n;
  return LineTouchData(
    // Touch is handled by _ScrubChart; fl_chart's own recognizers lose
    // swipes to the page scroll and flicker on tap-cancel.
    enabled: false,
    handleBuiltInTouches: false,
    touchTooltipData: LineTouchTooltipData(
      getTooltipColor: (_) => theme.colorScheme.inverseSurface,
      fitInsideHorizontally: true,
      fitInsideVertically: true,
      getTooltipItems: (spots) {
        return [
          for (var i = 0; i < spots.length; i++)
            LineTooltipItem(
              '${i == 0 ? '${dayMonthLabel(l, days[spots[i].x.toInt()].date)}\n' : ''}'
              '${valueText(spots[i])}',
              TextStyle(
                  color: spots[i].bar.color,
                  fontWeight: FontWeight.w600,
                  fontFeatures: tabular),
            ),
        ];
      },
    ),
  );
}

class _SunTimesChart extends StatelessWidget {
  final List<DaySun> days;
  final double todayIndex;
  final ValueChanged<int?> onScrub;
  const _SunTimesChart(
      {required this.days, required this.todayIndex, required this.onScrub});

  @override
  Widget build(BuildContext context) {
    final rise = <FlSpot>[];
    final set = <FlSpot>[];
    for (var i = 0; i < days.length; i++) {
      final d = days[i];
      rise.add(d.sunrise == null
          ? FlSpot.nullSpot
          : FlSpot(i.toDouble(), d.sunrise!));
      set.add(
          d.sunset == null ? FlSpot.nullSpot : FlSpot(i.toDouble(), d.sunset!));
    }
    final n = days.length;
    final l = context.l10n;
    final summary = [
      _range(l, l.sunrise, [for (final d in days) d.sunrise], hoursToHm),
      _range(l, l.sunset, [for (final d in days) d.sunset], hoursToHm),
    ].whereType<String>().join('\n');
    String yLabel(double v) => '${two(v.round())}:00';
    return LayoutBuilder(builder: (context, box) {
      final m = axisMetrics(context, _axisStyle(context), [
        for (var h = 0; h <= 24; h += 6) yLabel(h.toDouble()),
        ...chartLabelSamples(l),
      ]);
      final step = axisStep(6, 24, box.maxHeight, const [6, 12],
          minGap: m.minGap, bottomReserved: m.bottom);
      return _ScrubChart(
          LineChartData(
            minX: 0,
            maxX: n - 1,
            minY: 0,
            maxY: 24,
            clipData: const FlClipData.all(),
            titlesData: _titles(context,
                yInterval: step, yLabel: yLabel, dayCount: n, metrics: m),
            gridData: _grid(context, 3, n),
            borderData: FlBorderData(show: false),
            lineBarsData: [
              _line(rise, dayColor),
              _line(set, const Color(0xFFFF7043)),
            ],
            betweenBarsData: [
              BetweenBarsData(
                  fromIndex: 0,
                  toIndex: 1,
                  color: dayColor.withValues(alpha: 0.15)),
            ],
            extraLinesData: ExtraLinesData(verticalLines: [
              _todayLine(context, todayIndex, (n - 1).toDouble())
            ]),
            lineTouchData: _touch(
                context,
                days,
                (s) => s.barIndex == 0
                    ? l.sunriseAt(hoursToHm(s.y))
                    : l.sunsetAt(hoursToHm(s.y))),
          ),
          reservedLeft: m.left,
          summary: summary,
          onScrub: onScrub);
    });
  }
}

class _HourLengthChart extends StatelessWidget {
  final List<DaySun> days;
  final double todayIndex;
  final ValueChanged<int?> onScrub;
  const _HourLengthChart(
      {required this.days, required this.todayIndex, required this.onScrub});

  @override
  Widget build(BuildContext context) {
    final day = <FlSpot>[];
    final night = <FlSpot>[];
    var lo = 60.0, hi = 60.0;
    for (var i = 0; i < days.length; i++) {
      final d = days[i];
      final x = i.toDouble();
      if (d.dayHourMinutes != null) {
        day.add(FlSpot(x, d.dayHourMinutes!));
        lo = d.dayHourMinutes! < lo ? d.dayHourMinutes! : lo;
        hi = d.dayHourMinutes! > hi ? d.dayHourMinutes! : hi;
      } else {
        day.add(FlSpot.nullSpot);
      }
      if (d.nightHourMinutes != null) {
        night.add(FlSpot(x, d.nightHourMinutes!));
        lo = d.nightHourMinutes! < lo ? d.nightHourMinutes! : lo;
        hi = d.nightHourMinutes! > hi ? d.nightHourMinutes! : hi;
      } else {
        night.add(FlSpot.nullSpot);
      }
    }
    // Round the range outward to 15 minutes, with a little air.
    final n = days.length;
    final l = context.l10n;
    String minutes(double m) => l.minutesShort('${m.round()}');
    final summary = [
      _range(l, l.dayHour, [for (final d in days) d.dayHourMinutes], minutes),
      _range(
          l, l.nightHour, [for (final d in days) d.nightHourMinutes], minutes),
    ].whereType<String>().join('\n');
    String yLabel(double v) => l.axisMinutes('${v.round()}');
    return LayoutBuilder(builder: (context, box) {
      final base = (hi - lo) > 60 ? 30.0 : 15.0;
      // The range keeps the fine step; a short chart only labels fewer
      // lines.
      final minY = ((lo - 3) / base).floorToDouble() * base;
      final maxY = ((hi + 3) / base).ceilToDouble() * base;
      // An hour lasts at most 120 minutes: three digits are the widest.
      final m = axisMetrics(
          context, _axisStyle(context), [yLabel(120), ...chartLabelSamples(l)]);
      final interval = axisStep(
          base, maxY - minY, box.maxHeight, const [15, 30, 60],
          minGap: m.minGap, bottomReserved: m.bottom);
      // The range follows the place; it glides when the place changes.
      return AnimatedYRange(
        min: minY < 0 ? 0 : minY,
        max: maxY,
        builder: (context, minY, maxY) => _ScrubChart(
            LineChartData(
              minX: 0,
              maxX: n - 1,
              minY: minY,
              maxY: maxY,
              clipData: const FlClipData.all(),
              titlesData: _titles(context,
                  yInterval: interval, yLabel: yLabel, dayCount: n, metrics: m),
              gridData: _grid(context, interval, n),
              borderData: FlBorderData(show: false),
              lineBarsData: [_line(day, dayColor), _line(night, nightColor)],
              extraLinesData: ExtraLinesData(
                verticalLines: [
                  _todayLine(context, todayIndex, (n - 1).toDouble())
                ],
                horizontalLines: [
                  HorizontalLine(
                    y: 60,
                    color: Theme.of(context).colorScheme.outline,
                    strokeWidth: 1,
                    dashArray: [2, 3],
                    label: HorizontalLineLabel(
                      show: true,
                      alignment: Alignment.topLeft,
                      // The same unit as the axis next to it.
                      labelResolver: (_) => yLabel(60),
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                  ),
                ],
              ),
              lineTouchData: _touch(
                  context,
                  days,
                  (s) => s.barIndex == 0
                      ? l.dayHourValue(s.y.toStringAsFixed(1))
                      : l.nightHourValue(s.y.toStringAsFixed(1))),
            ),
            reservedLeft: m.left,
            summary: summary,
            onScrub: onScrub),
      );
    });
  }
}

/// "Sunrise: 04:43 to 08:17" for a screen reader: the lowest and highest of
/// [values] through the year, or null when there are none (polar night).
String? _range(AppLocalizations l, String label, List<double?> values,
    String Function(double) format) {
  final known = values.whereType<double>();
  if (known.isEmpty) return null;
  var lo = known.first, hi = known.first;
  for (final v in known) {
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  }
  return l.chartRange(label, format(lo), format(hi));
}
