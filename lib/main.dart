import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:geolocator/geolocator.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'clock_view.dart';
import 'home_widget.dart';
import 'l10n/l10n.dart';
import 'language.dart';
import 'location_model.dart';
import 'map_picker.dart';
import 'settings_sheet.dart';
import 'status_bar_clock.dart';
import 'update_check.dart';
import 'widget_editor.dart';
import 'year_charts.dart';
import 'zone.dart';

const appBackground = Color(0xFF1C1B17);

/// From this width (landscape phones, tablets) the home page uses two
/// columns.
const double wideLayoutWidth = 600;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  initZones();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    statusBarBrightness: Brightness.dark, // iOS: light status bar text
    systemNavigationBarColor: appBackground,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  final model = LocationModel()..load();
  final statusBar = StatusBarClock(model)..load();
  final language = LanguageSetting();
  // Before the first frame, so the app never flashes in the wrong language
  // or shows the home page when the launcher asked to set up a widget.
  await language.load();
  final configuring = await HomeWidgets.configLaunchId();
  final updates = UpdateChecker();
  runApp(SunClockApp(
      model: model,
      statusBar: statusBar,
      language: language,
      updates: updates,
      configureWidget: configuring));
  // After the first frame: an opted-in weekly check must not delay start.
  if (configuring == null && UpdateChecker.supported) updates.load();
}

class SunClockApp extends StatelessWidget {
  final LocationModel model;
  final StatusBarClock statusBar;
  final LanguageSetting language;

  /// The opt-in update check; null in tests.
  final UpdateChecker? updates;

  /// The widget to set up when the launcher opened the app for that.
  final int? configureWidget;

  const SunClockApp(
      {super.key,
      required this.model,
      required this.statusBar,
      required this.language,
      this.updates,
      this.configureWidget});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
            seedColor: Colors.amber, brightness: Brightness.dark)
        .copyWith(surface: appBackground);
    return ListenableBuilder(
        listenable: language,
        builder: (context, _) => MaterialApp(
              title: 'Sun Clock',
              locale: language.locale,
              builder: (context, child) =>
                  _NativeTexts(statusBar: statusBar, child: child!),
              debugShowCheckedModeBanner: false,
              localizationsDelegates: const [
                AppLocalizations.delegate,
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              theme: ThemeData(
                colorScheme: scheme,
                scaffoldBackgroundColor: appBackground,
                useMaterial3: true,
              ),
              home: configureWidget != null
                  ? WidgetEditorPage(
                      id: configureWidget!, model: model, configuring: true)
                  : HomePage(
                      model: model,
                      statusBar: statusBar,
                      language: language,
                      updates: updates),
            ));
  }
}

/// Sends the iOS widget its texts whenever the app's language changes, and
/// the native side the place name in that language.
class _NativeTexts extends StatefulWidget {
  final StatusBarClock statusBar;
  final Widget child;
  const _NativeTexts({required this.statusBar, required this.child});

  @override
  State<_NativeTexts> createState() => _NativeTextsState();
}

class _NativeTextsState extends State<_NativeTexts> {
  Locale? _sent;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final locale = Localizations.maybeLocaleOf(context);
    if (locale != null && locale != _sent) {
      _sent = locale;
      HomeWidgets.sendTexts(context.l10n);
      widget.statusBar.setTexts(context.l10n);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class HomePage extends StatelessWidget {
  final LocationModel model;
  final StatusBarClock statusBar;
  final LanguageSetting language;
  final UpdateChecker? updates;
  const HomePage(
      {super.key,
      required this.model,
      required this.statusBar,
      required this.language,
      this.updates});

  void _openMap(BuildContext context) => openMapPicker(context, model);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(children: [
          if (updates != null) _UpdateBanner(updates: updates!),
          Expanded(
            child: ListenableBuilder(
              listenable: model,
              builder: (context, _) => LayoutBuilder(
                builder: (context, box) {
                  // Landscape phones and tablets: two columns.
                  final wide = box.maxWidth >= wideLayoutWidth;
                  final textScale = textScaleOf(context);
                  // Room left beside the top bar, the scroll hint and the
                  // sun time under the dial.
                  final wideDial = (box.maxHeight - 170 - 110 * textScale)
                      .clamp(120.0, 300.0);
                  // How much the two columns shrink to fit the height: at
                  // larger text they may not shrink more than the default
                  // text does on this screen, or the text the user enlarged
                  // would come out smaller. Then the clock is one column
                  // at full size, and the page scrolls.
                  final slot = box.maxHeight - 100 - 16 * textScale;
                  double fit(double ts) => slot / wideClockHeight(wideDial, ts);
                  final wideFits = !model.hasPosition ||
                      fit(textScale) >= math.min(1.0, fit(1)) * 0.97;
                  final twoColumns = wide && wideFits;
                  final error = model.gpsError;
                  final clock = model.hasPosition
                      ? ClockView(
                          lat: model.latitude!,
                          lon: model.longitude!,
                          zone: model.zone!,
                          sourceLabel: model.source == LocationSource.gps
                              ? (model.isApproximate
                                  ? context.l10n.sourceGpsApprox
                                  : context.l10n.sourceGps)
                              : context.l10n.sourceMap,
                          approximate: model.isApproximate,
                          onLocationTap: () => _openMap(context),
                          warning: error == null
                              ? null
                              : gpsErrorText(context.l10n, error),
                          onRetry: model.useGps,
                          wide: twoColumns,
                          wideDial: wideDial,
                        )
                      : null;
                  final topBar = _TopBar(
                    onMap: () => _openMap(context),
                    model: model,
                    statusBar: statusBar,
                    language: language,
                    updates: updates,
                  );
                  // The wide first screen: the two columns in one screen,
                  // scaled down a little when they don't quite fit.
                  final wideFirst = Column(children: [
                    topBar,
                    Expanded(
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: clock ??
                              SizedBox(
                                width: 480,
                                child: _NoPosition(
                                    model: model,
                                    onMap: () => _openMap(context)),
                              ),
                        ),
                      ),
                    ),
                    _ScrollHint(visible: model.hasPosition),
                  ]);
                  // Two pages that snap: the clock, then the three charts
                  // and the map as four equal panels. Only when the panels
                  // have room for their titles and a chart.
                  final pages = twoColumns &&
                      model.hasPosition &&
                      (box.maxHeight - 24) / 2 >= 55 + 75 * textScale;
                  if (pages) {
                    return PageView(
                      scrollDirection: Axis.vertical,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: wideFirst,
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                          child: YearCharts(
                            lat: model.latitude!,
                            lon: model.longitude!,
                            zone: model.zone!,
                            map: (height) =>
                                MapPanel(model: model, height: height),
                            fill: true,
                          ),
                        ),
                      ],
                    );
                  }
                  return SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Column(children: [
                      if (twoColumns)
                        SizedBox(height: box.maxHeight, child: wideFirst)
                      else
                        // First screen: the clock, at least one viewport
                        // tall; taller with large text, and then it scrolls.
                        ConstrainedBox(
                          constraints: BoxConstraints(minHeight: box.maxHeight),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              topBar,
                              clock ??
                                  _NoPosition(
                                      model: model,
                                      onMap: () => _openMap(context)),
                              _ScrollHint(visible: model.hasPosition),
                            ],
                          ),
                        ),
                      if (model.hasPosition && wide) ...[
                        // Charts and map in two columns, two rows.
                        YearCharts(
                          lat: model.latitude!,
                          lon: model.longitude!,
                          zone: model.zone!,
                          map: (height) =>
                              MapPanel(model: model, height: height),
                          // Not enough room for one page: the same equal
                          // panels, each tall enough for its titles and a
                          // chart, and the page scrolls.
                          fill: true,
                          panelHeight: 55 + 75 * textScale + 120,
                        ),
                        const SizedBox(height: 16),
                      ] else if (model.hasPosition) ...[
                        YearCharts(
                          lat: model.latitude!,
                          lon: model.longitude!,
                          zone: model.zone!,
                        ),
                        const SizedBox(height: 16),
                        // Under the charts, so they can be watched while picking.
                        MapPanel(
                          model: model,
                          height: (box.maxHeight * 0.42).clamp(220, 420),
                        ),
                        const SizedBox(height: 32),
                      ],
                    ]),
                  );
                },
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// "Sun Clock 1.5.0 is available": shown while the opted-in check has found
/// a newer release that the user hasn't put off.
class _UpdateBanner extends StatelessWidget {
  final UpdateChecker updates;
  const _UpdateBanner({required this.updates});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: updates,
      builder: (context, _) {
        final r = updates.available;
        if (!updates.showBanner || r == null) return const SizedBox.shrink();
        final l = context.l10n;
        return MaterialBanner(
          leading: const Icon(Icons.system_update),
          content: Text(l.updateAvailable(r.version)),
          actions: [
            TextButton(onPressed: updates.dismiss, child: Text(l.later)),
            TextButton(
                onPressed: updates.openDownload, child: Text(l.download)),
          ],
        );
      },
    );
  }
}

class _TopBar extends StatelessWidget {
  final VoidCallback onMap;
  final LocationModel model;
  final StatusBarClock statusBar;
  final LanguageSetting language;
  final UpdateChecker? updates;
  const _TopBar(
      {required this.onMap,
      required this.model,
      required this.statusBar,
      required this.language,
      this.updates});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        IconButton(
          tooltip: context.l10n.aboutTooltip,
          icon: const Icon(Icons.info_outline),
          onPressed: () => showAbout(context),
        ),
        const Spacer(),
        if (statusBar.supported)
          ListenableBuilder(
            listenable: statusBar,
            builder: (context, _) => IconButton(
              tooltip: statusBar.enabled
                  ? context.l10n.statusBarHide
                  : context.l10n.statusBarShow,
              isSelected: statusBar.enabled,
              icon: const Icon(Icons.notifications_none),
              selectedIcon: const Icon(Icons.notifications_active),
              onPressed: () =>
                  toggleStatusBar(context, statusBar, !statusBar.enabled),
            ),
          ),
        IconButton(
          tooltip: context.l10n.settings,
          icon: const Icon(Icons.tune),
          onPressed: () =>
              showSettings(context, model, statusBar, language, updates),
        ),
        IconButton(
          tooltip: context.l10n.pickOnMapTooltip,
          icon: const Icon(Icons.map_outlined),
          onPressed: onMap,
        ),
      ]),
    );
  }
}

class _ScrollHint extends StatelessWidget {
  final bool visible;
  const _ScrollHint({required this.visible});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.onSurfaceVariant;
    return Opacity(
      opacity: visible ? 1 : 0,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8, top: 16),
        child: Column(children: [
          Text(context.l10n.theYear,
              style:
                  Theme.of(context).textTheme.labelMedium?.copyWith(color: c)),
          Icon(Icons.keyboard_arrow_down, color: c),
        ]),
      ),
    );
  }
}

class _NoPosition extends StatelessWidget {
  final LocationModel model;
  final VoidCallback onMap;
  const _NoPosition({required this.model, required this.onMap});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final error = model.gpsError;
    // Where the user can fix it: the system's location switch (on iOS
    // there is no way to open it, so that lands on the app's settings), or
    // the app's permissions. No settings help when there was no fix.
    final VoidCallback? openSettings = switch (error) {
      GpsError.servicesOff => Geolocator.openLocationSettings,
      GpsError.permissionDenied => Geolocator.openAppSettings,
      _ => null,
    };
    return Column(mainAxisSize: MainAxisSize.min, children: [
      if (error == null) ...[
        const CircularProgressIndicator(),
        const SizedBox(height: 16),
        Text(l.findingPosition),
      ] else ...[
        Icon(Icons.location_off, size: 48, color: theme.colorScheme.error),
        const SizedBox(height: 16),
        Text(
          '${gpsErrorText(l, error)}\n${l.needsPosition}',
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 8, alignment: WrapAlignment.center, children: [
          FilledButton(onPressed: model.useGps, child: Text(l.retry)),
          if (openSettings != null)
            OutlinedButton(onPressed: openSettings, child: Text(l.settings)),
        ]),
      ],
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: onMap,
        icon: const Icon(Icons.map_outlined),
        label: Text(l.pickPlaceOnMap),
      ),
      const SizedBox(height: 32),
      Ticker(builder: (context, now) => UtcLine(now: now)),
    ]);
  }
}

String gpsErrorText(AppLocalizations l, GpsError e) => switch (e) {
      GpsError.servicesOff => l.gpsServicesOff,
      GpsError.permissionDenied => l.gpsPermissionDenied,
      GpsError.noFix => l.gpsNoFix,
    };

/// "Version 1.4.3 (9)", read from the installed app (set in pubspec.yaml).
Future<String> appVersion(AppLocalizations l) async {
  try {
    final info = await PackageInfo.fromPlatform();
    return l.version(info.version, info.buildNumber);
  } catch (_) {
    return '';
  }
}

void showAbout(BuildContext context) {
  final theme = Theme.of(context);
  final l = context.l10n;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(l.sunTime, style: theme.textTheme.headlineSmall),
          const SizedBox(height: 12),
          Text(l.aboutBody),
          const SizedBox(height: 12),
          Text(l.mapCredit, style: theme.textTheme.bodySmall),
          const SizedBox(height: 16),
          FutureBuilder<String>(
            future: appVersion(l),
            builder: (context, snap) => Row(children: [
              Text(snap.data ?? '',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              const Spacer(),
              TextButton(
                onPressed: () => showLicensePage(
                    context: context,
                    applicationName: 'Sun Clock',
                    applicationVersion: snap.data),
                child: Text(l.licences),
              ),
            ]),
          ),
        ]),
      ),
    ),
  );
}
