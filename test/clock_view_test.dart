import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sun_clock/clock_view.dart';

void main() {
  group('hoursToHm cuts to the minute like the clock and the widgets', () {
    for (final (h, text) in const [
      (7 + 42 / 60 + 40 / 3600, '07:42'), // 07:42:40 is not 07:43
      (7.7, '07:42'), // 461.99999 minutes in binary
      (0.0, '00:00'),
      (23 + 59 / 60 + 59 / 3600, '23:59'),
      (-0.5, '23:30'), // the evening before
      (24.25, '00:15'), // the morning after
    ]) {
      test('$h → $text', () => expect(hoursToHm(h), text));
    }
  });

  test('the hour hand follows day and night, not its position', () {
    final theme = ThemeData();
    final noon = DialPainter(const Duration(hours: 12), theme, isDay: false);
    expect(noon.shouldRepaint(DialPainter(const Duration(hours: 12), theme)),
        isTrue);
    expect(
        noon.shouldRepaint(
            DialPainter(const Duration(hours: 12), theme, isDay: false)),
        isFalse);
  });
}
