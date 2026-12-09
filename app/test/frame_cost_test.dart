// Guards for frame cost: long lists build only what's on screen, and glass reads back the screen
// (a full-window pass on the GPU) only when something can move beneath it.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/servers.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  testWidgets('a 1000-server subscription builds only the rows on screen', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = AppStore();
    final sub = ProxySubscription()..name = 'Big';
    store.subscriptions.add(sub);
    for (var i = 0; i < 1000; i++) {
      store.nodes.add(Node()
        ..name = 'Server $i'
        ..address = 'n$i.example.com'
        ..subscriptionID = sub.id);
    }
    final state = AppState()
      ..store = store
      ..ready = true;
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: ServersPage())),
    ));

    final built = find.byType(NodeRow).evaluate().length;
    expect(built, inInclusiveRange(1, 30));

    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(20000);
    await tester.pump();
    expect(find.text('Server 0'), findsNothing);
    expect(find.byType(NodeRow).evaluate().length, inInclusiveRange(1, 30));
  });

  Future<int> backdropLayers(WidgetTester tester, Widget glass) async {
    await tester.pumpWidget(MaterialApp(home: Center(child: SizedBox(width: 120, height: 48, child: glass))));
    return tester.layers.whereType<BackdropFilterLayer>().length;
  }

  testWidgets('glass reads the screen only when live and visible', (tester) async {
    expect(await backdropLayers(tester, const GlassSurface()), greaterThan(0));
    // A switch thumb at rest.
    expect(await backdropLayers(tester, const GlassSurface(materialize: 0)), 0);
    // Glass over smooth content (the connect button on Android).
    expect(await backdropLayers(tester, const GlassSurface(frost: false)), 0);
    // A sidebar over the still window background.
    expect(await backdropLayers(tester, const GlassStillBackdrop(painter: _Fill(), child: GlassSurface())), 0);
    // Glass on still glass still reads what's beneath it.
    expect(
        await backdropLayers(
            tester, const GlassStillBackdrop(painter: _Fill(), child: GlassSurface(child: GlassSurface()))),
        1);
  });

  testWidgets('with live backdrops off (Android, Windows) glass never reads the screen', (tester) async {
    Widget frugal(Widget glass) =>
        GlassTheme(style: const GlassStyle(liveBackdrop: false), child: glass);
    expect(await backdropLayers(tester, frugal(const GlassSurface())), 0);
    expect(await backdropLayers(tester, frugal(const GlassSurface(large: true))), 0);
    expect(
        await backdropLayers(
            tester, frugal(const GlassStillBackdrop(painter: _Fill(), child: GlassSurface(child: GlassSurface())))),
        0);
  });

  testWidgets('on Android the window background is redrawn from a cached copy that looks the same', (tester) async {
    tester.view.physicalSize = const Size(240, 160);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<List<int>> shot() async {
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: const NxBackdrop(child: SizedBox.expand())));
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await tester.runAsync(() async => (await boundary.toImage()).toByteData());
      return bytes!.buffer.asUint8List();
    }

    try {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      final painted = await shot();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await shot(), painted);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}

class _Fill extends CustomPainter {
  const _Fill();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF203050));

  @override
  bool shouldRepaint(_Fill old) => false;
}
