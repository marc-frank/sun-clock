import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;

import 'animated_range.dart';
import 'clock_view.dart';
import 'day_offset.dart';
import 'l10n/l10n.dart';
import 'year_data.dart';
import 'zone.dart';

/// "+1h", "−30m", "−1h30", "0" for the offset chart's y axis, with the
/// language's short units.
String offsetAxisLabel(AppLocalizations l, double v) {
  final m = v.round();
  if (m == 0) return '0';
  final sign = m > 0 ? '+' : '−';
  final a = m.abs();
  if (a < 60) return '$sign${l.axisMinutes('$a')}';
  if (a % 60 == 0) return '$sign${l.axisHours('${a ~/ 60}')}';
  return '$sign${l.axisHoursMinutes('${a ~/ 60}', two(a % 60))}';
}

/// The widest y labels of the three stacked charts (sun times, offset, hour
/// length). Each chart measures all of them, so their label slots are equally
/// wide in every language and the plots, and their "today" lines, line up.
List<String> chartLabelSamples(AppLocalizations l) =>
    ['24:00', l.axisMinutes('120'), offsetAxisLabel(l, -150)];

/// "23 min ahead", "1 h 5 min behind" or "in step".
String offsetText(AppLocalizations l, double minutes) {
  final m = minutes.round();
  if (m == 0) return l.offsetInStep;
  final a = m.abs();
  final d =
      a < 60 ? l.minutesShort('$a') : l.hoursMinutes('${a ~/ 60}', '${a % 60}');
  return m > 0 ? l.offsetAhead(d) : l.offsetBehind(d);
}

/// Card with how far sun time is ahead of or behind the local clock through
/// one day: [day] (a date from the year data) or, when null, today with a
/// marker at the current time. [section] lays it out like the year charts.
class DayOffsetSection extends StatefulWidget {
  final double lat;
  final double lon;
  final tz.Location zone;
  final DateTime? day;
  final DateTime Function() clock;

  /// Lays the card out. [trailing] is the live "Now: …" value of a compact
  /// card, shown on the title line where it is cut off last;
  /// [subtitleReserve] are the other subtitles the card switches to while a
  /// year chart is scrubbed, so it can keep the height of the tallest.
  final Widget Function(
      String title, String subtitle, List<Widget> legend, Widget chart,
      {String? trailing, List<String> subtitleReserve}) section;

  /// For a short panel: "Now: …" goes on the title line instead of taking a
  /// line of its own, and the zone (shown on the sunrise chart) is left out.
  final bool compact;

  const DayOffsetSection(
      {super.key,
      required this.lat,
      required this.lon,
      required this.zone,
      required this.section,
      this.day,
      this.clock = DateTime.now,
      this.compact = false});

  @override
  State<DayOffsetSection> createState() => _DayOffsetSectionState();
}

class _DayOffsetSectionState extends State<DayOffsetSection> {
  final _cache = DayOffsetCache();

  /// Moves the "now" marker along while today is shown.
  Timer? _minute;

  @override
  void initState() {
    super.initState();
    _minute = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted && widget.day == null) setState(() {});
    });
  }

  @override
  void dispose() {
    _minute?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final now = widget.clock();
    final local = inZone(now, widget.zone);
    final today = DateTime.utc(local.year, local.month, local.day);
    final date = widget.day ?? today;
    final isToday = date == today;
    final points = _cache.get(date, widget.lat, widget.lon, widget.zone);
    final sun = daySun(date, widget.lat, widget.lon, widget.zone);
    final style = Theme.of(context).textTheme.bodySmall;

    final dayName = isToday ? l.offsetToday : dayMonthLabel(l, date);
    // Always worked out, also for another day: its hidden slot keeps the
    // legend's height while a year chart is scrubbed.
    final nowValue = l.offsetNow(
        offsetText(l, offsetAt(now, widget.lat, widget.lon, widget.zone)));
    return widget.section(
      l.offsetTitle,
      widget.compact
          ? dayName
          : l.offsetSubtitle(dayName, zoneLabel(widget.zone, DateTime.now())),
      [
        _Swatch(dayColor, l.legendAhead),
        _Swatch(nightColor, l.legendBehind),
        if (!widget.compact)
          Visibility(
            visible: isToday,
            maintainSize: true,
            maintainAnimation: true,
            maintainState: true,
            child: Text(nowValue,
                style: style?.copyWith(
                    fontWeight: FontWeight.w600, fontFeatures: tabular)),
          ),
      ],
      DayOffsetChart(
        points: points,
        sunrise: sun.sunrise,
        sunset: sun.sunset,
        nowHour: isToday
            ? local.hour + local.minute / 60 + local.second / 3600
            : null,
      ),
      trailing: widget.compact && isToday ? nowValue : null,
      subtitleReserve: widget.compact
          ? const []
          : [
              l.offsetSubtitle(
                  l.offsetToday, zoneLabel(widget.zone, DateTime.now())),
              l.offsetSubtitle(
                  _longestDayName(l), zoneLabel(widget.zone, DateTime.now())),
            ],
    );
  }
}

/// The date label with the most letters ("28 September"), to reserve room
/// for any day's subtitle.
String _longestDayName(AppLocalizations l) {
  var longest = '';
  for (var m = 1; m <= 12; m++) {
    final s = dayMonthLabel(l, DateTime.utc(2000, m, 28));
    if (s.length > longest.length) longest = s;
  }
  return longest;
}

class _Swatch extends StatelessWidget {
  final Color color;
  final String label;
  const _Swatch(this.color, this.label);

  @override
  Widget build(BuildContext context) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 14,
          height: 10,
          decoration: BoxDecoration(
              color: color.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(2))),
      const SizedBox(width: 6),
      // Wraps instead of overflowing with very large text.
      Flexible(
          child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
    ]);
  }
}

class DayOffsetChart extends StatelessWidget {
  final List<OffsetPoint?> points;
  final double? sunrise;
  final double? sunset;
  final double? nowHour;

  const DayOffsetChart(
      {super.key,
      required this.points,
      this.sunrise,
      this.sunset,
      this.nowHour});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final spots = [
      for (final p in points)
        p == null ? FlSpot.nullSpot : FlSpot(p.hour, p.minutes)
    ];
    var lo = 0.0, hi = 0.0;
    for (final p in points) {
      if (p == null) continue;
      if (p.minutes < lo) lo = p.minutes;
      if (p.minutes > hi) hi = p.minutes;
    }
    final span = hi - lo;
    final baseStep = span <= 90
        ? 15.0
        : span <= 180
            ? 30.0
            : span <= 420
                ? 60.0
                : 120.0;

    final labelStyle = theme.textTheme.labelSmall
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final grid = theme.colorScheme.outlineVariant.withValues(alpha: 0.4);

    // The label goes on the side of the line with more room: fl_chart clips
    // it at the plot's edge, so late in the day it goes to the left.
    VerticalLine marker(double x, Color color, String text,
            {bool top = false}) =>
        VerticalLine(
          x: x,
          color: color,
          strokeWidth: 1.5,
          dashArray: [4, 4],
          label: VerticalLineLabel(
            show: true,
            alignment: x > 12
                ? (top ? Alignment.topLeft : Alignment.bottomLeft)
                : (top ? Alignment.topRight : Alignment.bottomRight),
            labelResolver: (_) => text,
            style: labelStyle?.copyWith(color: color),
          ),
        );

    bool inDay(double? h) => h != null && h > 0 && h < 24;

    // For a screen reader, which cannot see the curve: its lowest and
    // highest value (lo and hi above also take in zero). The "now" value is
    // in the legend as text.
    final values = [
      for (final p in points)
        if (p != null) p.minutes
    ];
    final summary = values.isEmpty
        ? l.offsetTitle
        : l.chartRange(
            l.offsetTitle,
            offsetText(l, values.reduce((a, b) => a < b ? a : b)),
            offsetText(l, values.reduce((a, b) => a > b ? a : b)));

    final chart = LayoutBuilder(builder: (context, box) {
      // The range keeps the fine step; a short chart only labels fewer
      // lines.
      final minY = ((lo - baseStep / 4) / baseStep).floorToDouble() * baseStep;
      final maxY = ((hi + baseStep / 4) / baseStep).ceilToDouble() * baseStep;
      // Room for the labels this range can get (the coarser steps label
      // fewer of the same lines, or ones as wide).
      final m = axisMetrics(context, labelStyle, [
        for (var v = minY; v <= maxY; v += baseStep) offsetAxisLabel(l, v),
        ...chartLabelSamples(l),
      ]);
      final interval = axisStep(baseStep, span + baseStep / 2, box.maxHeight,
          const [15, 30, 60, 120, 180, 360],
          minGap: m.minGap, bottomReserved: m.bottom);
      return AnimatedYRange(
        min: minY,
        max: maxY,
        builder: (context, minY, maxY) => LineChart(
          duration: Duration.zero,
          LineChartData(
            minX: 0,
            maxX: 24,
            minY: minY,
            maxY: maxY,
            clipData: const FlClipData.all(),
            lineTouchData: const LineTouchData(enabled: false),
            borderData: FlBorderData(show: false),
            gridData: FlGridData(
              drawVerticalLine: true,
              horizontalInterval: interval,
              verticalInterval: 3,
              getDrawingHorizontalLine: (_) =>
                  FlLine(color: grid, strokeWidth: 1),
              getDrawingVerticalLine: (_) =>
                  FlLine(color: grid, strokeWidth: 1),
            ),
            titlesData: FlTitlesData(
              topTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              rightTitles:
                  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              leftTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: m.left,
                  interval: interval,
                  getTitlesWidget: (v, meta) => !onInterval(v, interval)
                      ? const SizedBox.shrink()
                      : Padding(
                          padding: const EdgeInsets.only(right: axisLabelGap),
                          child: Text(offsetAxisLabel(l, v),
                              style: labelStyle,
                              textAlign: TextAlign.right,
                              maxLines: 1,
                              softWrap: false),
                        ),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: m.bottom,
                  interval: 6,
                  getTitlesWidget: (v, meta) => Padding(
                    padding: const EdgeInsets.only(top: axisLabelGap),
                    child: Text(two(v.round()),
                        style: labelStyle, maxLines: 1, softWrap: false),
                  ),
                ),
              ),
            ),
            lineBarsData: [
              LineChartBarData(
                spots: spots,
                color: theme.colorScheme.onSurface.withValues(alpha: 0.85),
                barWidth: 2.5,
                dotData: const FlDotData(show: false),
                // Between the line and zero: sun time ahead (line above zero)
                // or behind (below).
                belowBarData: BarAreaData(
                    show: true,
                    color: dayColor.withValues(alpha: 0.3),
                    cutOffY: 0,
                    applyCutOffY: true),
                aboveBarData: BarAreaData(
                    show: true,
                    color: nightColor.withValues(alpha: 0.3),
                    cutOffY: 0,
                    applyCutOffY: true),
              ),
            ],
            extraLinesData: ExtraLinesData(
              horizontalLines: [
                HorizontalLine(
                    y: 0,
                    color: theme.colorScheme.outline,
                    strokeWidth: 1,
                    dashArray: [2, 3]),
              ],
              verticalLines: [
                if (inDay(sunrise)) marker(sunrise!, dayColor, '↑'),
                if (inDay(sunset))
                  marker(sunset!, const Color(0xFFFF7043), '↓'),
                if (nowHour != null)
                  marker(nowHour!, theme.colorScheme.onSurface, l.nowLabel,
                      top: true),
              ],
            ),
          ),
        ),
      );
    });
    return Semantics(
        container: true, label: summary, child: ExcludeSemantics(child: chart));
  }
}
