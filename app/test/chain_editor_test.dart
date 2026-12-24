// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/chains.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  testWidgets('a chain takes one Tailscale server and keeps it last', (tester) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Node server(String name) => Node()
      ..id = name
      ..name = name;
    final state = AppState();
    addTearDown(state.dispose);
    state.store.nodes = [server('One'), server('Two'), server('Tail')..proto = ProxyProtocol.tailscale];
    final chain = ProxyChain();
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(onPressed: () => showChainEditor(context, chain), child: const Text('open')),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    Future<void> add(String name) async {
      await tester.tap(find.text('Add server'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ListTile, name));
      await tester.pumpAndSettle();
    }

    await add('One');
    await add('Tail');
    await add('Two');
    expect(chain.hops, ['One', 'Two', 'Tail']);
    expect(find.textContaining('Tailscale stays last'), findsOneWidget);

    // Nothing moves past it, and it doesn't move.
    bool enabled(String tooltip, int row) =>
        tester.widgetList<IconButton>(find.ancestor(of: find.byTooltip(tooltip), matching: find.byType(IconButton))).elementAt(row).onPressed != null;
    expect([for (var i = 0; i < 3; i++) enabled('Move up', i)], [false, true, false]);
    expect([for (var i = 0; i < 3; i++) enabled('Move down', i)], [true, false, false]);

    await tester.tap(find.text('Add server'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ListTile, 'Tail'), findsNothing);
  });
}
