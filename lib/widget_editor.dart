// Screens for the Android home-screen widgets: a list of the placed widgets
// and an editor with a live preview. The editor also opens on its own when
// the launcher asks to set up a new widget (WidgetConfigActivity.kt).

import 'dart:async';

import 'package:flutter/material.dart';

import 'clock_view.dart';
import 'day_offset_chart.dart';
import 'home_widget.dart';
import 'l10n/l10n.dart';
import 'location_model.dart';
import 'sun_clock.dart';
import 'zone.dart';

/// The placed widgets, each with a preview; tap one to change it.
class WidgetsPage extends StatefulWidget {
  final LocationModel model;
  const WidgetsPage({super.key, required this.model});

  @override
  State<WidgetsPage> createState() => _WidgetsPageState();
}

class _WidgetsPageState extends State<WidgetsPage> {
  List<int>? _ids;
  final _configs = <int, WidgetConfig>{};
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // A widget added from the launcher shows up when the app comes back.
    _lifecycle = AppLifecycleListener(onResume: _reload);
    _reload();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final ids = await HomeWidgets.ids();
    for (final id in ids) {
      _configs[id] = await HomeWidgets.load(id);
    }
    if (mounted) setState(() => _ids = ids);
  }

  Future<void> _add() async {
    final ok = await HomeWidgets.pin();
    if (!ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(HomeWidgets.isIOS
              ? context.l10n.addWidgetManualIos
              : context.l10n.addWidgetManual)));
    }
  }

  Future<void> _edit(int id) async {
    final c = await Navigator.of(context).push(MaterialPageRoute<WidgetConfig>(
        builder: (_) => WidgetEditorPage(id: id, model: widget.model)));
    // Done hands back the settings; show them without waiting for the
    // reload. After Back the editor has already sent its last change, so
    // the reload reads it (the channel keeps the order of the calls).
    if (c != null && mounted) setState(() => _configs[id] = c);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final ids = _ids;
    return Scaffold(
      appBar: AppBar(title: Text(l.widgetsTitle)),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add_to_home_screen),
        label: Text(l.addWidget),
      ),
      body: ids == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              // The app draws behind the navigation bar and beside side
              // cutouts (edge to edge): keep the cards clear of them, and
              // the last card clear of the button.
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 96) +
                  MediaQuery.paddingOf(context).copyWith(top: 0),
              children: [
                Text(
                    ids.isEmpty
                        ? l.noWidgets
                        : (HomeWidgets.isIOS
                            ? l.widgetsHelpIos
                            : l.widgetsHelp),
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                const SizedBox(height: 16),
                for (final (i, id) in ids.indexed) ...[
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => _edit(id),
                      child: Column(children: [
                        _Wallpaper(
                            config: _configs[id] ?? const WidgetConfig(),
                            model: widget.model),
                        ListTile(
                          title: Text(l.widgetN('${i + 1}')),
                          trailing: const Icon(Icons.edit_outlined),
                        ),
                      ]),
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            ),
    );
  }
}

/// From this width, in landscape, the preview goes beside the options: the
/// home page's breakpoint (wideLayoutWidth in main.dart).
const double _wideLayoutWidth = 600;

/// Changes one widget. Every change is applied to the widget at once.
class WidgetEditorPage extends StatefulWidget {
  final int id;
  final LocationModel model;

  /// Opened by the launcher to set up a new widget: Done closes the app's
  /// configuration screen instead of going back.
  final bool configuring;

  const WidgetEditorPage(
      {super.key,
      required this.id,
      required this.model,
      this.configuring = false});

  @override
  State<WidgetEditorPage> createState() => _WidgetEditorPageState();
}

class _WidgetEditorPageState extends State<WidgetEditorPage> {
  WidgetConfig? _config;
  Timer? _save;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    HomeWidgets.load(widget.id).then((c) {
      if (mounted) setState(() => _config = c);
    });
  }

  @override
  void dispose() {
    _flush();
    super.dispose();
  }

  void _set(WidgetConfig c) {
    setState(() => _config = c);
    _save?.cancel();
    _save = Timer(const Duration(milliseconds: 250),
        () => HomeWidgets.save(widget.id, c));
  }

  /// Sends a change still waiting for its timer now. The channel message
  /// goes out before this returns, so it is ahead of the widget list's
  /// reload when the editor is left with Back.
  void _flush() {
    if (_save?.isActive ?? false) HomeWidgets.save(widget.id, _config!);
    _save?.cancel();
    _save = null;
  }

  Future<void> _done() async {
    // A second tap while the first one is still saving must not pop again:
    // that would close the page below the editor too.
    if (_closing) return;
    _closing = true;
    _save?.cancel();
    _save = null;
    if (_config != null) await HomeWidgets.save(widget.id, _config!);
    if (widget.configuring) {
      await HomeWidgets.finishConfig();
    } else if (mounted) {
      Navigator.of(context).pop(_config);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final c = _config;
    return PopScope<Object?>(
      // Back skips Done: save the last change before the list reloads.
      onPopInvokedWithResult: (didPop, result) => _flush(),
      child: Scaffold(
        appBar: AppBar(
          title: Text(l.widgetsTitle),
          actions: [
            TextButton(onPressed: _done, child: Text(l.done)),
          ],
        ),
        body: c == null
            ? const Center(child: CircularProgressIndicator())
            // Clear of side cutouts and a side navigation bar; the options
            // add the bottom inset themselves so they scroll behind it.
            : SafeArea(
                top: false,
                bottom: false,
                child: LayoutBuilder(builder: (context, box) {
                  // Landscape: the preview beside the options, so the
                  // options get the whole height.
                  if (box.maxWidth >= _wideLayoutWidth &&
                      box.maxWidth > box.maxHeight) {
                    return Row(children: [
                      SizedBox(
                          width: 280 + 2 * 16,
                          child: _Wallpaper(
                              config: c, model: widget.model, fill: true)),
                      Expanded(child: _Options(config: c, onChanged: _set)),
                    ]);
                  }
                  final preview = _Wallpaper(config: c, model: widget.model);
                  // Too short for a fixed preview band (split screen): the
                  // preview scrolls with the options.
                  if (box.maxHeight < 400) {
                    return _Options(
                        config: c, onChanged: _set, leading: preview);
                  }
                  return Column(children: [
                    preview,
                    Expanded(child: _Options(config: c, onChanged: _set)),
                  ]);
                }),
              ),
      ),
    );
  }
}

class _Options extends StatelessWidget {
  final WidgetConfig config;
  final ValueChanged<WidgetConfig> onChanged;

  /// Scrolls above the options, edge to edge.
  final Widget? leading;
  const _Options({required this.config, required this.onChanged, this.leading});

  static const _backgrounds = [
    0x1C1B17, 0x000000, 0x263238, 0x1A237E, 0x004D40, 0x3E2723, //
    0x5D4037, 0x37474F, 0xFFFFFF, 0xFFF8E1, 0xFFB300, 0x90CAF9,
  ];

  static const _textColors = [
    0xFFFFFFFF, 0xB3FFFFFF, 0xFFFFB300, 0xFF9FA8DA, 0xFFFF7043, //
    0xFF80CBC4, 0xDE000000, 0x8A000000, 0xFF1A237E, 0xFF5D4037,
  ];

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = Theme.of(context);
    final c = config;
    void set(WidgetConfig n) => onChanged(n);

    Widget header(String text) => Padding(
          padding: const EdgeInsets.fromLTRB(0, 20, 0, 8),
          child: Text(text,
              style: theme.textTheme.titleSmall
                  ?.copyWith(color: theme.colorScheme.primary)),
        );
    Widget label(String text) => Padding(
          padding: const EdgeInsets.only(top: 12, bottom: 6),
          child: Text(text, style: theme.textTheme.bodyMedium),
        );
    Widget toggle(String title, bool value, ValueChanged<bool> on) =>
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(title),
          value: value,
          onChanged: on,
        );
    Widget full(Widget w) => SizedBox(width: double.infinity, child: w);
    // Text and clock colours over the widget's own background, so a
    // see-through one looks as it will on the widget.
    final backdrop = Color(0xFF000000 | (c.background & 0xFFFFFF));

    return CustomScrollView(slivers: [
      if (leading != null) SliverToBoxAdapter(child: leading),
      SliverPadding(
        // The last options end above the navigation bar (edge to edge).
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32) +
            MediaQuery.paddingOf(context).copyWith(top: 0),
        sliver: SliverList.list(children: [
          header(l.sectionClocks),
          full(SegmentedButton<WidgetClocks>(
            segments: [
              ButtonSegment(value: WidgetClocks.sun, label: Text(l.sunTime)),
              ButtonSegment(value: WidgetClocks.local, label: Text(l.local)),
              ButtonSegment(value: WidgetClocks.both, label: Text(l.clockBoth)),
            ],
            showSelectedIcon: false,
            selected: {c.clocks},
            onSelectionChanged: (s) => set(c.copyWith(clocks: s.first)),
          )),
          if (c.clocks == WidgetClocks.both) ...[
            label(l.clockLayout),
            full(SegmentedButton<WidgetLayout>(
              segments: [
                ButtonSegment(
                    value: WidgetLayout.stacked, label: Text(l.layoutStacked)),
                ButtonSegment(
                    value: WidgetLayout.side, label: Text(l.layoutSide)),
              ],
              showSelectedIcon: false,
              selected: {c.layout},
              onSelectionChanged: (s) => set(c.copyWith(layout: s.first)),
            )),
            label(c.layout == WidgetLayout.side ? l.leftClock : l.largeClock),
            full(SegmentedButton<WidgetFirst>(
              segments: [
                ButtonSegment(value: WidgetFirst.sun, label: Text(l.sunTime)),
                ButtonSegment(value: WidgetFirst.local, label: Text(l.local)),
              ],
              showSelectedIcon: false,
              selected: {c.first},
              onSelectionChanged: (s) => set(c.copyWith(first: s.first)),
            )),
          ],
          toggle(l.clockNames, c.labels, (v) => set(c.copyWith(labels: v))),
          header(l.sectionInfo),
          toggle(
              l.infoDayNight, c.dayNight, (v) => set(c.copyWith(dayNight: v))),
          toggle(l.infoNext, c.next, (v) => set(c.copyWith(next: v))),
          toggle(
              l.infoLength, c.dayLength, (v) => set(c.copyWith(dayLength: v))),
          toggle(l.infoHourLength, c.hourLength,
              (v) => set(c.copyWith(hourLength: v))),
          toggle(l.infoOffset, c.offset, (v) => set(c.copyWith(offset: v))),
          toggle(l.infoPlace, c.place, (v) => set(c.copyWith(place: v))),
          header(l.infoProgress),
          toggle(l.progressTime, c.switchTime,
              (v) => set(c.copyWith(switchTime: v))),
          toggle(
              l.progressPercent, c.percent, (v) => set(c.copyWith(percent: v))),
          toggle(
              l.progressBar, c.progress, (v) => set(c.copyWith(progress: v))),
          if (c.switchTime || c.percent || c.progress) ...[
            label(l.countLabel),
            full(SegmentedButton<WidgetCount>(
              segments: [
                ButtonSegment(
                    value: WidgetCount.down, label: Text(l.countDown)),
                ButtonSegment(value: WidgetCount.up, label: Text(l.countUp)),
              ],
              showSelectedIcon: false,
              selected: {c.count},
              onSelectionChanged: (s) => set(c.copyWith(count: s.first)),
            )),
          ],
          header(l.sectionLook),
          label(l.background),
          _Swatches(
            colors: [for (final rgb in _backgrounds) 0xFF000000 | rgb],
            selected: 0xFF000000 | (c.background & 0xFFFFFF),
            onSelected: (argb) => set(withBackground(
                c, (c.background & 0xFF000000) | (argb & 0xFFFFFF))),
          ),
          // iOS widgets cannot be see-through: the system draws them over an
          // opaque backing, not the wallpaper.
          if (!HomeWidgets.isIOS) ...[
            label(l.opacity('${(c.opacity * 100).round()}')),
            Slider(
              value: c.opacity,
              divisions: 20,
              label: '${(c.opacity * 100).round()} %',
              onChanged: (v) =>
                  set(withBackground(c, c.withOpacity(v).background)),
            ),
          ],
          if (!HomeWidgets.isIOS) label(l.corners),
          if (!HomeWidgets.isIOS)
            full(SegmentedButton<int>(
              segments: [
                ButtonSegment(value: 0, label: Text(l.cornersNone)),
                ButtonSegment(value: 8, label: Text(l.cornersSmall)),
                ButtonSegment(value: 16, label: Text(l.cornersMedium)),
                ButtonSegment(value: 28, label: Text(l.cornersLarge)),
              ],
              showSelectedIcon: false,
              selected: {c.corners},
              onSelectionChanged: (s) => set(c.copyWith(corners: s.first)),
            )),
          const SizedBox(height: 8),
          toggle(l.autoColors, c.autoColors,
              (v) => set(c.copyWith(autoColors: v))),
          if (!c.autoColors) ...[
            label(l.clockColor),
            _Swatches(
              colors: _textColors,
              selected: c.timeColor,
              backdrop: backdrop,
              onSelected: (v) => set(c.copyWith(timeColor: v)),
            ),
          ],
          label(l.textColor),
          _Swatches(
            colors: _textColors,
            selected: c.textColor,
            backdrop: backdrop,
            onSelected: (v) => set(c.copyWith(textColor: v)),
          ),
        ]),
      ),
    ]);
  }
}

class _Swatches extends StatelessWidget {
  final List<int> colors;
  final int selected;
  final ValueChanged<int> onSelected;

  /// Drawn under each colour, so see-through colours show as they will on
  /// the widget.
  final Color? backdrop;
  const _Swatches(
      {required this.colors,
      required this.selected,
      required this.onSelected,
      this.backdrop});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final outline = Theme.of(context).colorScheme.outline;
    return Wrap(children: [
      for (final argb in colors)
        Builder(builder: (context) {
          final shown = backdrop == null
              ? Color(argb)
              : Color.alphaBlend(Color(argb), backdrop!);
          // The ring and the tick contrast with the colour itself, so they
          // show on white too.
          final mark =
              shown.computeLuminance() > 0.5 ? Colors.black : Colors.white;
          final on = argb == selected;
          return Semantics(
            button: true,
            inMutuallyExclusiveGroup: true,
            selected: on,
            label: colorName(l, argb),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: () => onSelected(argb),
              // 48 dp to tap (the minimum touch target), 38 dp to see.
              child: SizedBox.square(
                dimension: 48,
                child: Center(
                  child: Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: shown,
                      shape: BoxShape.circle,
                      border: Border.all(
                          color: on ? mark : outline, width: on ? 3 : 1),
                    ),
                    child: on ? Icon(Icons.check, size: 20, color: mark) : null,
                  ),
                ),
              ),
            ),
          );
        }),
    ]);
  }
}

/// A colour's name for screen readers, with its opacity when it is
/// see-through (white and 70 % white must not sound the same).
String colorName(AppLocalizations l, int argb) {
  final name = switch (argb & 0xFFFFFF) {
    0x1C1B17 => l.colorWarmBlack,
    0x000000 => l.colorBlack,
    0x263238 => l.colorSlate,
    0x1A237E => l.colorNavy,
    0x004D40 => l.colorDarkGreen,
    0x3E2723 => l.colorDarkBrown,
    0x5D4037 => l.colorBrown,
    0x37474F => l.colorBlueGrey,
    0xFFFFFF => l.colorWhite,
    0xFFF8E1 => l.colorCream,
    0xFFB300 => l.colorAmber,
    0x90CAF9 => l.colorLightBlue,
    0x9FA8DA => l.colorLavender,
    0xFF7043 => l.colorOrange,
    0x80CBC4 => l.colorMint,
    final rgb => '#${rgb.toRadixString(16).padLeft(6, '0')}',
  };
  final alpha = (argb >> 24) & 0xFF;
  return alpha == 0xFF
      ? name
      : '$name, ${l.opacity('${(alpha * 100 / 255).round()}')}';
}

/// A stand-in home screen with the widget on it. On Android a see-through
/// background shows the gradient through it. iOS has one set of settings
/// for its small (square) and medium widgets, so both are shown there.
class _Wallpaper extends StatelessWidget {
  final WidgetConfig config;
  final LocationModel model;

  /// Fills the height of a side pane and puts the iOS sizes one above the
  /// other.
  final bool fill;
  const _Wallpaper(
      {required this.config, required this.model, this.fill = false});

  @override
  Widget build(BuildContext context) {
    Widget preview(double width, double height) => SizedBox(
        width: width,
        height: height,
        child: WidgetPreview(config: config, model: model));
    // iOS: 158 × 158 and 338 × 158 points, scaled to the preview's height
    // (WidgetShape.of scales the corners and margins the same way).
    final Widget widgets = !HomeWidgets.isIOS
        ? preview(280, 130)
        : fill
            ? Column(mainAxisSize: MainAxisSize.min, children: [
                preview(278, 130),
                const SizedBox(height: 16),
                preview(130, 130),
              ])
            : Row(mainAxisSize: MainAxisSize.min, children: [
                preview(130, 130),
                const SizedBox(width: 16),
                preview(278, 130),
              ]);
    return Container(
      width: double.infinity,
      height: fill ? double.infinity : null,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3F6E8C), Color(0xFF8C5A7A), Color(0xFFE0A15E)],
        ),
      ),
      // Smaller, never larger, when there is not enough room.
      child: Center(child: FittedBox(fit: BoxFit.scaleDown, child: widgets)),
    );
  }
}

/// What the widget will look like, drawn by Flutter (the real one is drawn
/// by SunWidget.kt with the same rules).
class WidgetPreview extends StatelessWidget {
  final WidgetConfig config;
  final LocationModel model;
  const WidgetPreview({super.key, required this.config, required this.model});

  @override
  Widget build(BuildContext context) =>
      Ticker(builder: (context, now) => _build(context, now));

  Widget _build(BuildContext context, DateTime now) {
    final l = context.l10n;
    final c = config;
    final hasPos = model.hasPosition;
    final reading =
        hasPos ? sunClock(now, model.latitude!, model.longitude!) : null;
    final isDay = reading?.isDay ?? false;
    final background = shownBackground(c.background);
    final timeColor =
        Color(c.autoColors ? autoClockColor(background, isDay) : c.timeColor);
    final textColor = Color(c.textColor);

    String sunText() {
      if (reading == null) return '--:--';
      final t = reading.sunTime;
      return '${two(t.inHours % 24)}:${two(t.inMinutes % 60)}';
    }

    final use24 = MediaQuery.alwaysUse24HourFormatOf(context);
    final localText = MaterialLocalizations.of(context).formatTimeOfDay(
        TimeOfDay.fromDateTime(now),
        alwaysUse24HourFormat: use24);
    // Large clocks leave out AM/PM, as on the widget.
    final localShort = use24
        ? hm(now)
        : '${TimeOfDay.fromDateTime(now).hourOfPeriod == 0 ? 12 : TimeOfDay.fromDateTime(now).hourOfPeriod}:${two(now.minute)}';
    String text(WidgetFirst w) => w == WidgetFirst.sun ? sunText() : localText;
    String large(WidgetFirst w) =>
        w == WidgetFirst.sun ? sunText() : localShort;
    String name(WidgetFirst w) =>
        w == WidgetFirst.sun ? l.sunTime : l.localTime;

    // Side by side the clocks are 8 apart, as on Android and iOS.
    Widget clockColumn(WidgetFirst w) => Expanded(
          child: Column(children: [
            // Shrinks to fit but never grows past the widgets' largest
            // clock.
            Expanded(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(large(w),
                    style: TextStyle(
                        color: timeColor,
                        fontWeight: FontWeight.w500,
                        fontSize: widgetClockMax,
                        fontFeatures: tabular)),
              ),
            ),
            if (c.labels)
              Text(name(w),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: textColor, fontSize: 10)),
          ]),
        );

    final secondary = c.secondary;
    final side = secondary != null && c.layout == WidgetLayout.side;
    final detail = widgetDetail(l, c, reading, now,
        place: hasPos ? zoneCity(model.zone!, l) : '',
        hasPosition: hasPos,
        time: (t) => MaterialLocalizations.of(context).formatTimeOfDay(
            TimeOfDay.fromDateTime(t),
            alwaysUse24HourFormat: use24));
    final shape = WidgetShape.of(c);
    final bar = barValue(c, reading);
    final smallStyle = TextStyle(color: textColor, fontSize: 14);

    return ClipRRect(
      borderRadius: BorderRadius.circular(shape.radius),
      child: Container(
        color: Color(background),
        padding: EdgeInsets.all(shape.padding),
        child: Column(children: [
          Expanded(
            child: Row(children: [
              clockColumn(c.primary),
              if (side) ...[
                const SizedBox(width: 8),
                clockColumn(secondary),
              ],
            ]),
          ),
          // One line, 6 apart as on Android and iOS; the name gives way
          // to the time when it is too long.
          if (secondary != null && !side)
            LayoutBuilder(builder: (context, box) {
              final timeStyle = smallStyle.copyWith(fontFeatures: tabular);
              final time = Text(text(secondary),
                  maxLines: 1, softWrap: false, style: timeStyle);
              // Too narrow even for the time and the gap: the time alone,
              // shrunk to fit.
              final timeWidth = (TextPainter(
                text: TextSpan(
                    text: text(secondary),
                    style: DefaultTextStyle.of(context).style.merge(timeStyle)),
                textDirection: Directionality.of(context),
                textScaler: MediaQuery.textScalerOf(context),
                maxLines: 1,
              )..layout())
                  .width;
              if (!c.labels || timeWidth + 6 > box.maxWidth) {
                return FittedBox(fit: BoxFit.scaleDown, child: time);
              }
              return Row(mainAxisSize: MainAxisSize.min, children: [
                Flexible(
                  child: Text(name(secondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: smallStyle),
                ),
                const SizedBox(width: 6),
                time,
              ]);
            }),
          if (detail.isNotEmpty)
            // Up to three lines, as on Android and iOS: a narrow widget
            // with several items needs them.
            Text(detail,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(color: textColor, fontSize: 12)),
          if (bar != null) ...[
            const SizedBox(height: 4),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: shape.barInset),
              child: LinearProgressIndicator(
                value: bar,
                color: timeColor,
                backgroundColor: Color(barTrack(c.textColor)),
                minHeight: WidgetShape.barHeight,
                borderRadius: BorderRadius.circular(WidgetShape.barHeight / 2),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}

/// Corners and margins of the widget as the phone draws it.
class WidgetShape {
  /// Corner radius of the background.
  final double radius;

  /// Space between the background's edge and the content.
  final double padding;

  /// Extra space on both sides of the bar, so that its ends keep the same
  /// distance from the rounded corners as the content keeps from the edges
  /// (SunWidget.kt `barInset`).
  final double barInset;

  const WidgetShape(this.radius, this.padding, this.barInset);

  static const barHeight = 4.0;

  /// Android: the chosen corners and 8 dp of padding. iOS draws its own
  /// corners and margins (about 22 and 16 points on the small and medium
  /// widgets, here scaled by 130/158 to the preview's size) and has no
  /// corner setting.
  factory WidgetShape.of(WidgetConfig c) => HomeWidgets.isIOS
      ? const WidgetShape(18, 13, 0)
      : WidgetShape(c.corners.toDouble(), 8, barInsetFor(c.corners).toDouble());

  /// Android: the bar ends must sit at least [corners] from the side edges
  /// to keep the 8 dp margin from the curve of the corners.
  static int barInsetFor(int corners) => corners > 8 ? corners - 8 : 0;
}

/// The largest clock on the widgets (sp on Android, points on iOS). The
/// clocks shrink to fit below that; the preview does the same.
const widgetClockMax = 128.0;

/// The background as the phone draws it: iOS widgets cannot be see-through,
/// so iOS draws the colour opaque.
int shownBackground(int background) =>
    HomeWidgets.isIOS ? background | 0xFF000000 : background;

/// Whether a background is light enough to need the dark clock colours.
/// A mostly see-through background counts as dark: the wallpaper behind it
/// usually is. Same rule as SunWidget.kt and WidgetViews.swift.
bool isLightBackground(int argb) {
  final a = (argb >> 24) & 0xFF;
  final r = (argb >> 16) & 0xFF, g = (argb >> 8) & 0xFF, b = argb & 0xFF;
  return a >= 0x80 && (299 * r + 587 * g + 114 * b) / 255000.0 > 0.6;
}

/// The automatic clock colour: amber by day and blue by night, darker on a
/// light background so the clock stays readable (on amber, for one).
int autoClockColor(int background, bool isDay) {
  final light = isLightBackground(background);
  return isDay
      ? (light ? 0xFF8A5100 : 0xFFFFB300)
      : (light ? 0xFF283593 : 0xFF9FA8DA);
}

/// [c] with a new [background]. Text still in a default light colour turns
/// dark on a light background, and dark text back to the default light one
/// on a dark background; a colour the user chose otherwise stays.
WidgetConfig withBackground(WidgetConfig c, int background) {
  final light = isLightBackground(shownBackground(background));
  var text = c.textColor;
  if (light && (text == 0xB3FFFFFF || text == 0xFFFFFFFF)) text = 0xDE000000;
  if (!light && (text == 0xDE000000 || text == 0x8A000000)) text = 0xB3FFFFFF;
  return c.copyWith(background: background, textColor: text);
}

/// The bar's value, or null when there is no bar: it is off, there is no
/// position, or it is polar day or night, with no sunrise or sunset to
/// count to (the widgets hide it then too).
double? barValue(WidgetConfig c, SunClockReading? r) =>
    c.progress && r != null && r.next != null
        ? countedProgress(c.count, r.sunTime)
        : null;

/// The bar's track: the text colour at a quarter opacity.
int barTrack(int textColor) => (textColor & 0xFFFFFF) | 0x40000000;

/// How much of the current day (06:00–18:00 sun time) or night has passed.
double dayProgress(Duration sunTime) {
  final m = sunTime.inMicroseconds / Duration.microsecondsPerMinute;
  final day = m >= 360 && m < 1080;
  return day ? (m - 360) / 720 : ((m - 1080) % 1440 + 1440) % 1440 / 720;
}

/// What the bar shows: the part of the day or night left when counting
/// down, the part passed when counting up.
double countedProgress(WidgetCount count, Duration sunTime) {
  final p = dayProgress(sunTime);
  return count == WidgetCount.down ? 1 - p : p;
}

/// Whole percent of the day or night passed (rounded down) or left (100
/// minus that), so the two always add up to 100.
int countedPercent(WidgetCount count, Duration sunTime) {
  final passed = (dayProgress(sunTime) * 100).floor().clamp(0, 100);
  return count == WidgetCount.down ? 100 - passed : passed;
}

/// Minutes from [a] to [b] as clocks show them (the difference of their
/// whole minutes), so a countdown steps together with the local clock and
/// agrees with the sunrise or sunset time shown next to it.
int clockMinutesBetween(DateTime a, DateTime b) =>
    (b.millisecondsSinceEpoch / 60000).floor() -
    (a.millisecondsSinceEpoch / 60000).floor();

/// Sun time minus local time as the two clocks show them: whole minutes,
/// no seconds and no rounding, between −720 and 719. So the offset always
/// matches the two clocks beside it (SunWidget.kt and WidgetViews.swift
/// use the same rule).
int shownOffsetMinutes(Duration sunTime, DateTime local) {
  final sun = sunTime.inMinutes; // rounds down: sun time is never negative
  return (sun - (local.hour * 60 + local.minute) + 720) % 1440 - 720;
}

/// "45 min" or "2 h 5 min".
String durationText(AppLocalizations l, int minutes) {
  final a = minutes.abs();
  return a < 60
      ? l.minutesShort('$a')
      : l.hoursMinutes('${a ~/ 60}', '${a % 60}');
}

/// The widget's information line, as SunWidget.kt builds it. [time] formats
/// a local clock time the way the phone does (12 or 24 hours).
String widgetDetail(
    AppLocalizations l, WidgetConfig c, SunClockReading? reading, DateTime now,
    {required String place,
    required bool hasPosition,
    required String Function(DateTime local) time}) {
  if (!hasPosition) return c.showsSun ? l.widgetNoPosition : '';
  final parts = <String>[];
  final r = reading;
  if (r != null) {
    final next = r.next, prev = r.previous;
    if (c.dayNight) parts.add(r.isDay ? l.dayWord : l.nightWord);
    if (c.next) {
      if (next != null) {
        final at = time(next.time.toLocal());
        parts
            .add(next.isSunrise ? l.widgetSunriseAt(at) : l.widgetSunsetAt(at));
      } else {
        parts.add(l.widgetSolar);
      }
    }
    // Sunrise to sunset or back; not in polar day or night.
    if (r.mode == SunClockMode.normal && next != null && prev != null) {
      if (c.switchTime) {
        if (c.count == WidgetCount.down) {
          final d = durationText(l, clockMinutesBetween(now, next.time));
          // Next to "sunset 17:42" a plain "in 2 h 14 min" is enough.
          parts.add(c.next
              ? l.widgetIn(d)
              : (next.isSunrise ? l.widgetSunriseIn(d) : l.widgetSunsetIn(d)));
        } else {
          final d = durationText(l, clockMinutesBetween(prev.time, now));
          parts.add(prev.isSunrise
              ? l.widgetSinceSunrise(d)
              : l.widgetSinceSunset(d));
        }
      }
      if (c.percent) {
        final p = '${countedPercent(c.count, r.sunTime)}';
        parts.add(switch ((c.count, r.isDay)) {
          (WidgetCount.down, true) => l.widgetDayLeft(p),
          (WidgetCount.down, false) => l.widgetNightLeft(p),
          (WidgetCount.up, true) => l.widgetDayPassed(p),
          (WidgetCount.up, false) => l.widgetNightPassed(p),
        });
      }
      if (c.dayLength) {
        final d = durationText(
            l, (next.time.difference(prev.time).inSeconds / 60).round());
        parts.add(r.isDay ? l.widgetDayLength(d) : l.widgetNightLength(d));
      }
    }
    if (c.hourLength && r.mode == SunClockMode.normal) {
      final n = '${r.realMinutesPerSunHour.round()}';
      parts.add(r.isDay ? l.dayHourEquals(n) : l.nightHourEquals(n));
    }
    if (c.offset) {
      final m = shownOffsetMinutes(r.sunTime, now);
      parts.add(l.widgetOffset(offsetText(l, m.toDouble())));
    }
  }
  // Lines break only between items ("in 5 h 0 min" and "2:29 PM" stay
  // whole), after the dot, so no line starts with one; a long place name
  // may still wrap. As on Android and iOS.
  return [
    for (final p in parts) p.replaceAll(' ', '\u00A0'),
    if (c.place && place.isNotEmpty) place,
  ].join('\u00A0· ');
}
