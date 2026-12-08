// Guards for frame cost: long lists build only what's on screen, and glass reads back the screen
// (a full-window pass on the GPU) only when something can move beneath it.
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
    // A sidebar over the still window background.
    expect(await backdropLayers(tester, const GlassStillBackdrop(painter: _Fill(), child: GlassSurface())), 0);
    // Glass on still glass still reads what's beneath it.
    expect(
        await backdropLayers(
            tester, const GlassStillBackdrop(painter: _Fill(), child: GlassSurface(child: GlassSurface()))),
        1);
  });
}

class _Fill extends CustomPainter {
  const _Fill();

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF203050));

  @override
  bool shouldRepaint(_Fill old) => false;
}
