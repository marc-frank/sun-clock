import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sun_clock/location_model.dart';
import 'package:sun_clock/map_picker.dart';
import 'package:sun_clock/world_map.dart';
import 'package:sun_clock/zone.dart';

/// The map panel sits in the scrolling home page under the charts.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    initZones();
    await WorldMapData.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Future<(LocationModel, ScrollController)> pumpPanel(
      WidgetTester tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = LocationModel()..setFromMap(52.52, 13.405);
    final scroll = ScrollController();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          controller: scroll,
          child: Column(children: [
            MapPanel(model: model, height: 300),
            const SizedBox(height: 1500),
          ]),
        ),
      ),
    ));
    await tester.pump();
    return (model, scroll);
  }

  testWidgets('the map is drawn from the bundled data, not the network',
      (tester) async {
    await pumpPanel(tester);
    final tiles = tester.widget<TileLayer>(find.byType(TileLayer));
    expect(tiles.tileProvider, isA<WorldTileProvider>());
    expect(tiles.urlTemplate, isNull);
    expect(find.text('Natural Earth'), findsOneWidget);
    expect(find.text('Berlin'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  testWidgets('dragging the panel map moves the location, not the page',
      (tester) async {
    final (model, scroll) = await pumpPanel(tester);
    final map = tester.getCenter(find.byType(FlutterMap));

    // Drag down: the map shows what is further north.
    await tester.dragFrom(map, const Offset(0, 120));
    await tester.pump(const Duration(seconds: 1));
    expect(model.latitude!, greaterThan(52.52));
    expect(scroll.offset, 0);

    // Drag sideways: further west.
    final lat = model.latitude!;
    await tester.dragFrom(map, const Offset(150, 0));
    await tester.pump(const Duration(seconds: 1));
    expect(model.longitude!, lessThan(13.405));
    expect(model.latitude!, closeTo(lat, 0.5));
    expect(scroll.offset, 0);
  });

  testWidgets('the panel map follows a location set elsewhere', (tester) async {
    final (model, _) = await pumpPanel(tester);
    model.setFromMap(-33.87, 151.21);
    await tester.pump();
    final camera = MapCamera.of(tester.element(find.byType(TileLayer)));
    expect(camera.center.latitude, closeTo(-33.87, 1e-6));
    expect(camera.center.longitude, closeTo(151.21, 1e-6));
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  MapCamera panelCamera(WidgetTester tester) =>
      MapCamera.of(tester.element(find.descendant(
          of: find.byType(MapPanel, skipOffstage: false),
          matching: find.byType(TileLayer, skipOffstage: false),
          skipOffstage: false)));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  testWidgets('the covered panel map waits, then catches up', (tester) async {
    final (model, _) = await pumpPanel(tester);
    await tester.tap(find.byIcon(Icons.open_in_full));
    await settle(tester);
    expect(find.byType(MapPickerPage), findsOneWidget);

    // Picked on the full-screen map: the hidden panel map stays put.
    model.setFromMap(-33.87, 151.21);
    await tester.pump();
    expect(panelCamera(tester).center.latitude, closeTo(52.52, 1e-6));

    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(panelCamera(tester).center.latitude, closeTo(-33.87, 1e-6));
    expect(panelCamera(tester).center.longitude, closeTo(151.21, 1e-6));
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  testWidgets('zooming the full-screen map carries back to the panel',
      (tester) async {
    await pumpPanel(tester);
    final zoom = panelCamera(tester).zoom;
    await tester.tap(find.byIcon(Icons.open_in_full));
    await settle(tester);

    // Scroll-wheel zoom away from the centre also moves the centre, which
    // picks a place and used to make the hidden panel reset the zoom.
    final map = tester.getRect(find
        .descendant(
            of: find.byType(MapPickerPage), matching: find.byType(FlutterMap))
        .first);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    final at = map.center + const Offset(60, 40);
    await tester.sendEventToBinding(pointer.hover(at));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -200)));
    await tester.pump();
    final picked = MapCamera.of(tester.element(find
            .descendant(
                of: find.byType(MapPickerPage),
                matching: find.byType(TileLayer))
            .first))
        .zoom;
    expect(picked, greaterThan(zoom));

    await tester.tap(find.text('Done'));
    await settle(tester);
    expect(panelCamera(tester).zoom, closeTo(picked, 1e-9));
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  testWidgets('in the grid the header lines up with the chart panels',
      (tester) async {
    tester.view.physicalSize = const Size(400, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final model = LocationModel()..setFromMap(52.52, 13.405);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child:
              SizedBox(width: 360, height: 300, child: MapPanel(model: model)),
        ),
      ),
    ));
    await tester.pump();
    final card = tester.getRect(find.byType(Card));
    final title = find.textContaining('Location', findRichText: true);
    final text = tester.widget<RichText>(title);
    expect(text.maxLines, 1);
    expect(text.text.toPlainText(), contains('52.520'));
    final r = tester.getRect(title);
    expect(r.left - card.left, 12);
    expect(r.top - card.top, 10);
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  testWidgets('the full-screen map keeps its credit clear of the system bars',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 48, top: 24);
    addTearDown(tester.view.reset);
    final model = LocationModel()..setFromMap(52.52, 13.405);
    await tester.pumpWidget(MaterialApp(home: MapPickerPage(model: model)));
    await tester.pump();
    final credit = tester.getRect(find.text('Natural Earth'));
    expect(credit.bottom, lessThanOrEqualTo(800 - 48 - 4));
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  testWidgets('a screen reader hears the place under the pin', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpPanel(tester);
    expect(find.bySemanticsLabel(RegExp(r'52\.520.*Berlin')), findsWidgets);
    semantics.dispose();
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });

  testWidgets('city labels stay inside their markers with large text',
      (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpPanel(tester);
    final label = tester.renderObject<RenderParagraph>(find.descendant(
        of: find.text('Berlin'), matching: find.byType(RichText)));
    expect(label.textScaler.scale(11), lessThanOrEqualTo(11 * 1.2));
    expect(label.didExceedMaxLines, isFalse);
    expect(label.size.height, lessThanOrEqualTo(16));
    await tester.pump(const Duration(seconds: 1)); // let the save timer run
  });
}
