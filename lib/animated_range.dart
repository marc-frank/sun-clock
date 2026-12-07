import 'dart:math' as math;

import 'package:flutter/widgets.dart';

/// Glides a chart's y-axis range to new limits instead of jumping, while
/// the data itself changes at once. The first build shows [min]–[max]
/// directly; later changes animate from wherever the range is at that
/// moment, so fast changes (scrubbing through days) stay smooth.
class AnimatedYRange extends StatelessWidget {
  final double min;
  final double max;
  final Widget Function(BuildContext context, double min, double max) builder;
  final Duration duration;

  const AnimatedYRange({
    super.key,
    required this.min,
    required this.max,
    required this.builder,
    this.duration = const Duration(milliseconds: 350),
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<Offset>(
      tween: Tween<Offset>(end: Offset(min, max)),
      duration: duration,
      curve: Curves.easeInOutCubic,
      builder: (context, v, _) => builder(context, v.dx, v.dy),
    );
  }
}

/// True when [v] is a whole multiple of [interval]. While the range glides,
/// the chart also offers labels at its (fractional) ends; only multiples get
/// one.
bool onInterval(double v, double interval) {
  final q = v / interval;
  return (q - q.roundToDouble()).abs() < 1e-6;
}

/// Room for a chart's axis labels, measured with the user's text size, so
/// larger text gets wider and taller label slots instead of labels that
/// wrap mid-number or are cut off.
class AxisMetrics {
  /// Width reserved left of the plot for the y labels (with their gap).
  final double left;

  /// Height reserved under the plot for the x labels (with their gap).
  final double bottom;

  /// Height of one label line.
  final double labelHeight;

  const AxisMetrics(this.left, this.bottom, this.labelHeight);

  /// The space between two y labels: a line and a gap (22 px at the
  /// default text size, as before).
  double get minGap => math.max(22, labelHeight + axisLabelGap);
}

/// Gap between a y label and the plot, and between the plot and an x label.
const double axisLabelGap = 6;

/// Measures [samples] (the widest y labels the chart can show) in [style].
/// At the default text size this keeps the old fixed 40 px and 22 px slots.
AxisMetrics axisMetrics(
    BuildContext context, TextStyle? style, Iterable<String> samples) {
  final scaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.maybeOf(context) ?? TextDirection.ltr;
  var w = 0.0, h = 0.0;
  // The month letters and hour numbers under the plot are one line too.
  for (final s in [...samples, 'M']) {
    final tp = TextPainter(
        text: TextSpan(text: s, style: style),
        textScaler: scaler,
        textDirection: direction,
        maxLines: 1)
      ..layout();
    w = math.max(w, tp.width);
    h = math.max(h, tp.height);
    tp.dispose();
  }
  return AxisMetrics(
    math.max(40, (w + axisLabelGap + 1).ceilToDouble()),
    math.max(22, (h + axisLabelGap).ceilToDouble()),
    h,
  );
}

/// The y-axis step for a chart [height] pixels tall showing [span] units:
/// the first of [steps] that is at least [minStep] and leaves the labels
/// at least [minGap] pixels apart, so short charts (the wide grid) get
/// fewer labels instead of overlapping ones. [bottomReserved] is the room
/// taken by the x labels under the plot ([AxisMetrics.bottom]).
double axisStep(double minStep, double span, double height, List<double> steps,
    {double minGap = 22, double bottomReserved = 22}) {
  // Plus a little air above the top label: 28 px at the default text size.
  final usable = height - bottomReserved - axisLabelGap;
  for (final step in steps) {
    if (step < minStep) continue;
    final labels = span / step + 1;
    if (usable / labels >= minGap) return step;
  }
  return steps.last;
}
