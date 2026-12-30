// Guards for frame cost: narrow AppScope rebuilds, lazy server lists, cached backdrop,
// lean dashboard, and GPU-friendly glass.
import 'dart:io';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/platform/engine.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/dashboard.dart';
import 'package:noxray/ui/fox.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/servers.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  testWidgets('a 1000-server subscription builds only the rows on screen and omits protocol subtitle', (tester) async {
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
        ..proto = ProxyProtocol.vless
        ..tls.security = 'reality'
        ..subscriptionID = sub.id);
    }
    final state = AppState()
      ..store = store
      ..ready = true;
    state.latencies[store.nodes[0].id] = LatencyResult.success(768);
    state.latencies[store.nodes[1].id] = LatencyResult.failure('Timeout');
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: ServersPage())),
    ));

    final built = find.byType(NodeRow).evaluate().length;
    expect(built, inInclusiveRange(1, 30));
    expect(find.textContaining('VLESS · REALITY'), findsNothing);
    expect(find.descendant(of: find.byType(NodeRow), matching: find.text('768 ms')), findsOneWidget);
    expect(find.descendant(of: find.byType(NodeRow), matching: find.text('Timeout')), findsOneWidget);

    tester.state<ScrollableState>(find.byType(Scrollable).first).position.jumpTo(20000);
    await tester.pump();
    expect(find.text('Server 0'), findsNothing);
    expect(find.byType(NodeRow).evaluate().length, inInclusiveRange(1, 30));
  });

  testWidgets('AppScope aspect subscriptions isolate latency and banner updates from unrelated widgets',
      (tester) async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-scope').path;
    final state = AppState()..ready = true;
    try {
      final node = Node()
        ..name = 'DE1'
        ..address = 'de.example';
      state.store.nodes.add(node);

      var statusBuilds = 0;
      var latencyBuilds = 0;
      var selectionBuilds = 0;

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            home: Column(children: [
              Builder(builder: (context) {
                AppScope.of(context, aspect: AppAspect.status);
                statusBuilds++;
                return const SizedBox.shrink();
              }),
              Builder(builder: (context) {
                AppScope.of(context, aspect: AppAspect.latencies);
                latencyBuilds++;
                return const SizedBox.shrink();
              }),
              Builder(builder: (context) {
                AppScope.of(context, aspect: AppAspect.selection);
                selectionBuilds++;
                return const SizedBox.shrink();
              }),
            ]),
          ),
        ),
      );
      expect([statusBuilds, latencyBuilds, selectionBuilds], [1, 1, 1]);

      state.select(Target.node(node.id));
      await tester.pump();
      expect([statusBuilds, latencyBuilds, selectionBuilds], [1, 1, 2]);

      state.show('Hello');
      await tester.pump();
      expect([statusBuilds, latencyBuilds, selectionBuilds], [1, 1, 2]);

      state.latencies[node.id] = LatencyResult.success(55);
      state.mutate((_) {}, aspects: const {AppAspect.latencies});
      await tester.pump();
      expect([statusBuilds, latencyBuilds, selectionBuilds], [1, 2, 2]);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
  });

  testWidgets('default Dashboard hides empty History card and local endpoints while keeping Fox staged ring',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    dashboardDetails.value = false;
    final state = AppState()
      ..ready = true
      ..status = ConnStatus.connecting
      ..connectStage = ConnectStage.settingProxy;
    try {
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(theme: buildTheme(), home: const Scaffold(body: DashboardPage())),
      ));

      expect(find.text('History'), findsNothing);
      expect(find.text('Local proxy'), findsNothing);
      expect(find.textContaining('Setting up proxy…'), findsOneWidget);
      expect(find.byType(FoxConnectButton), findsOneWidget);

      // Toggle details on -> leak test and history appear
      dashboardDetails.value = true;
      await tester.pump();
      expect(find.text('History'), findsOneWidget);
      expect(find.text('Leak test'), findsOneWidget);
    } finally {
      dashboardDetails.value = false;
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    }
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
    Widget frugal(Widget glass) => GlassTheme(style: const GlassStyle(liveBackdrop: false), child: glass);
    expect(await backdropLayers(tester, frugal(const GlassSurface())), 0);
    expect(await backdropLayers(tester, frugal(const GlassSurface(large: true))), 0);
    expect(
        await backdropLayers(
            tester, frugal(const GlassStillBackdrop(painter: _Fill(), child: GlassSurface(child: GlassSurface())))),
        0);
  });

  testWidgets('a folded tool does not paint its cached background over the shared lens', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(
        home: Center(
            child: RepaintBoundary(
      key: key,
      child: const GlassStillBackdrop(
        painter: _Fill(),
        child: GlassSurface(materialize: 0, child: SizedBox.square(dimension: 50)),
      ),
    ))));
    final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final alpha = await tester.runAsync(() async {
      final image = await boundary.toImage();
      final pixels = await image.toByteData();
      image.dispose();
      return pixels!.getUint8((25 * 50 + 25) * 4 + 3);
    });
    expect(alpha, 0);
  });

  testWidgets('NxBackdrop uses a cached image copy across platforms', (tester) async {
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
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      final mac = await shot();
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      expect(await shot(), mac);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('stationary GlassSurface does not schedule perpetual post-frame loops', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(width: 140, height: 48, child: GlassSurface(child: Text('Static'))),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    // After initial paint + one post-frame check, no frame should remain scheduled on idle glass.
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}

class _Fill extends CustomPainter {
  const _Fill();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF203050));

  @override
  bool shouldRepaint(_Fill old) => false;
}
