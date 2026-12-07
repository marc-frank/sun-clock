import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'clock_view.dart';
import 'l10n/l10n.dart';
import 'location_model.dart';
import 'sun_clock.dart';
import 'world_map.dart';
import 'year_charts.dart' show gridPanelPadding;
import 'year_data.dart';
import 'zone.dart';

/// Zoom shared by the panel and the full-screen map, so maximizing and
/// coming back keep the same view. Only the user's zooming sets it, not a
/// map that follows the other one.
double _sharedZoom = 5;

/// The map with a centre pin. The point under the pin is the location; every
/// pan updates the model, so the clock and charts follow live. When the
/// location changes elsewhere (GPS, the other map), the map follows it.
class SunMap extends StatefulWidget {
  final LocationModel model;
  const SunMap({super.key, required this.model});

  @override
  State<SunMap> createState() => SunMapState();
}

class SunMapState extends State<SunMap> {
  final _map = MapController();
  bool _ready = false;
  bool _picking = false; // the model change came from this map

  /// The location changed while this map was covered by another page.
  bool _stale = false;

  LocationModel get model => widget.model;

  /// The offline map, parsed once for the whole app.
  WorldMapData? _data = WorldMapData.loaded;

  @override
  void initState() {
    super.initState();
    model.addListener(_follow);
    if (_data == null) {
      WorldMapData.load().then((d) {
        if (mounted) setState(() => _data = d);
      });
    }
  }

  @override
  void dispose() {
    model.removeListener(_follow);
    _map.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Runs again when the page above (the full-screen map) is closed, as
    // build depends on the route: catch up with what was picked there.
    if (_stale && ModalRoute.of(context)?.isCurrent != false) {
      _stale = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _follow();
      });
    }
  }

  void _follow() {
    if (_picking || !_ready || !model.hasPosition) return;
    // Under another page (the full-screen map being dragged) nobody sees
    // this map: moving it would only render tiles for nothing.
    if (ModalRoute.of(context)?.isCurrent == false) {
      _stale = true;
      return;
    }
    final c = _map.camera.center;
    final p = LatLng(model.latitude!, model.longitude!);
    // The map repeats east–west, so compare longitudes modulo 360°.
    final dLon = (c.longitude - p.longitude + 540) % 360 - 180;
    if ((c.latitude - p.latitude).abs() < 1e-7 && dLon.abs() < 1e-7) return;
    _map.move(p, _map.camera.zoom);
  }

  /// Re-centre on the model and take over the shared zoom.
  void sync() {
    if (!_ready || !model.hasPosition) return;
    _map.move(LatLng(model.latitude!, model.longitude!), _sharedZoom);
  }

  void _pick(double lat, double lon) {
    _picking = true;
    try {
      model.setFromMap(lat, lon);
    } finally {
      _picking = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final data = _data;
    // Makes didChangeDependencies run when the route is covered or shown.
    ModalRoute.of(context);
    final start = model.hasPosition
        ? LatLng(model.latitude!, model.longitude!)
        : const LatLng(20, 0);
    final map = Stack(children: [
      FlutterMap(
        mapController: _map,
        options: MapOptions(
          initialCenter: start,
          initialZoom: model.hasPosition ? _sharedZoom : 2,
          minZoom: worldMinZoom,
          maxZoom: worldMaxZoom,
          backgroundColor: sea,
          interactionOptions: const InteractionOptions(
              flags: InteractiveFlag.all & ~InteractiveFlag.rotate),
          onMapReady: () => _ready = true,
          // The map repeats east–west without limit; the model folds the
          // longitude back into ±180°.
          onPositionChanged: (camera, hasGesture) {
            // Moves made in code (following the other map) report here too;
            // they must not overwrite the zoom the user chose there.
            if (hasGesture) {
              _sharedZoom = camera.zoom;
              _pick(camera.center.latitude, camera.center.longitude);
            }
          },
          onTap: (_, p) {
            _map.move(p, _map.camera.zoom);
            _pick(p.latitude, p.longitude);
          },
        ),
        children: [
          if (data != null) ...[
            TileLayer(
              tileProvider: WorldTileProvider(
                  data, MediaQuery.devicePixelRatioOf(context).clamp(1, 3)),
              maxNativeZoom: worldMaxZoom.toInt(),
              tileDisplay: const TileDisplay.instantaneous(),
            ),
            CityLabels(data: data),
          ],
          const NaturalEarthCredit(),
        ],
      ),
      // Centre pin: the tip of the icon marks the point.
      IgnorePointer(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 44),
            child: Icon(Icons.location_on,
                size: 48,
                color: theme.colorScheme.primary,
                shadows: const [Shadow(blurRadius: 6)]),
          ),
        ),
      ),
    ]);
    // A screen reader hears the place under the pin instead of the map's
    // tiles and labels, which it cannot use.
    return ListenableBuilder(
      listenable: model,
      builder: (context, child) => Semantics(
        container: true,
        label: model.hasPosition
            ? '${coords(model.latitude!, model.longitude!, approximate: model.isApproximate)}'
                ' · ${zoneCity(model.zone!, context.l10n)}'
            : context.l10n.dragMapToPick,
        child: ExcludeSemantics(child: child),
      ),
      child: map,
    );
  }
}

/// "My location" button that shows whether GPS is the source.
class _GpsButton extends StatelessWidget {
  final LocationModel model;
  final bool extended;

  /// Smaller, for the header of a grid panel.
  final bool dense;
  const _GpsButton(
      {required this.model, this.extended = false, this.dense = false});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        final icon = Icon(model.source == LocationSource.gps
            ? Icons.my_location
            : Icons.location_searching);
        return extended
            ? FloatingActionButton.extended(
                heroTag: 'gps',
                onPressed: model.useGps,
                icon: icon,
                label: Text(context.l10n.myLocation),
              )
            : IconButton(
                tooltip: context.l10n.myLocation,
                visualDensity: dense ? VisualDensity.compact : null,
                onPressed: model.useGps,
                icon: icon,
              );
      },
    );
  }
}

/// The map as a panel on the home page, under the charts, so they can be
/// watched while picking a place. Can be maximized to the full-screen map.
class MapPanel extends StatefulWidget {
  final LocationModel model;

  /// Height of the map below the header; null fills the panel's height
  /// (the parent must then give it one).
  final double? height;
  const MapPanel({super.key, required this.model, this.height});

  @override
  State<MapPanel> createState() => _MapPanelState();
}

class _MapPanelState extends State<MapPanel> {
  final _map = GlobalKey<SunMapState>();

  Future<void> _maximize() async {
    await openMapPicker(context, widget.model);
    _map.currentState?.sync();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final model = widget.model;
    // In the wide grid (no height of its own) the header matches the chart
    // panels beside it: their padding, title size and one line.
    final compact = widget.height == null;
    final muted = theme.textTheme.bodySmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant, fontFeatures: tabular);
    String place() => model.hasPosition
        ? '${coords(model.latitude!, model.longitude!, approximate: model.isApproximate)}'
            ' · ${zoneCity(model.zone!, context.l10n)}'
        : context.l10n.dragMapToPick;
    final buttons = [
      _GpsButton(model: model, dense: compact),
      IconButton(
        tooltip: context.l10n.fullScreenMap,
        visualDensity: compact ? VisualDensity.compact : null,
        onPressed: _maximize,
        icon: const Icon(Icons.open_in_full),
      ),
    ];
    final header = compact
        ? Padding(
            // The buttons sit in the top padding; the title starts where
            // the chart titles do.
            padding: EdgeInsets.only(left: gridPanelPadding.left, right: 4),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Padding(
                  padding: EdgeInsets.only(top: gridPanelPadding.top),
                  child: ListenableBuilder(
                    listenable: model,
                    builder: (context, _) => Text.rich(
                      TextSpan(children: [
                        TextSpan(
                            text: context.l10n.location,
                            style: theme.textTheme.titleSmall),
                        TextSpan(text: '  ${place()}', style: muted),
                      ]),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
              ...buttons,
            ]),
          )
        : Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 4, 8),
            child: Row(children: [
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(context.l10n.location,
                          style: theme.textTheme.titleMedium),
                      ListenableBuilder(
                        listenable: model,
                        builder: (context, _) => Text(place(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: muted),
                      ),
                    ]),
              ),
              ...buttons,
            ]),
          );
    return Card(
      elevation: 0,
      margin: compact ? EdgeInsets.zero : null,
      clipBehavior: Clip.antiAlias,
      color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        if (widget.height != null)
          SizedBox(
              height: widget.height, child: SunMap(key: _map, model: model))
        else
          Expanded(child: SunMap(key: _map, model: model)),
      ]),
    );
  }
}

Future<void> openMapPicker(BuildContext context, LocationModel model) =>
    Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => MapPickerPage(model: model)));

/// Full-screen map with a live preview of the clock.
class MapPickerPage extends StatelessWidget {
  final LocationModel model;
  const MapPickerPage({super.key, required this.model});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        SunMap(model: model),
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                IconButton.filledTonal(
                  tooltip: context.l10n.back,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.arrow_back),
                ),
                const SizedBox(width: 8),
                Expanded(child: _LivePreview(model: model)),
              ]),
              const Spacer(),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                _GpsButton(model: model, extended: true),
                const SizedBox(width: 12),
                FloatingActionButton.extended(
                  heroTag: 'done',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.check),
                  label: Text(context.l10n.done),
                ),
              ]),
              const SizedBox(height: 24), // keep clear of the attribution
            ]),
          ),
        ),
      ]),
    );
  }
}

class _LivePreview extends StatelessWidget {
  final LocationModel model;
  const _LivePreview({required this.model});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) {
        if (!model.hasPosition) {
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(context.l10n.tapOrDragMap),
            ),
          );
        }
        final lat = model.latitude!, lon = model.longitude!;
        final zone = model.zone!;
        return Ticker(builder: (context, now) {
          final l = context.l10n;
          final r = sunClock(now, lat, lon);
          final today = inZone(now, zone);
          final d = daySun(today, lat, lon, zone);
          final muted = theme.textTheme.bodySmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
          return Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
              child: Row(children: [
                SizedBox(
                  width: 56,
                  height: 56,
                  child: CustomPaint(
                      painter: DialPainter(r.sunTime, theme,
                          labels: false, minuteHands: false, isDay: r.isDay)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(hms(r.sunTime),
                            style: theme.textTheme.headlineSmall
                                ?.copyWith(fontFeatures: tabular)),
                        Text(
                          d.sunrise != null && d.sunset != null
                              ? l.sunriseSunsetLine(
                                  hoursToHm(d.sunrise!), hoursToHm(d.sunset!))
                              : d.polar == PolarState.polarDay
                                  ? l.polarDay
                                  : l.polarNight,
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(fontFeatures: tabular),
                        ),
                        Text(
                          l.hourLine(_min(l, d.dayHourMinutes),
                              _min(l, d.nightHourMinutes)),
                          style: muted?.copyWith(fontFeatures: tabular),
                        ),
                        Text(
                            '${coords(lat, lon, approximate: model.isApproximate)} · ${zoneCity(zone, l)}',
                            style: muted,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ]),
                ),
              ]),
            ),
          );
        });
      },
    );
  }

  static String _min(AppLocalizations l, double? m) =>
      m == null ? '—' : l.minutesShort(m.toStringAsFixed(0));
}
