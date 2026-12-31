import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/util.dart';
import 'package:noxray/main.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/fox.dart';

// Exercise the preview on the desktop Flutter test runner.
class _PreviewState extends AppState {
  @override
  bool get supportsConnections => false;
}

void main() {
  testWidgets('the iPhone dashboard offers imports even with a server selected', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = _PreviewState()..ready = true;
    addTearDown(state.dispose);
    final server = Node()..address = 'imported.example';
    state.store.nodes.add(server);
    state.store.selected = Target.node(server.id);

    await tester.pumpWidget(NoXrayApp(state: state));
    await tester.pumpAndSettle();
    expect(find.textContaining(state.captureSummary, findRichText: true), findsOneWidget);
    await tester.tap(find.byType(FoxConnectButton));
    await tester.pumpAndSettle();
    expect(find.text('Paste from clipboard'), findsOneWidget);
    expect(find.text('Sign in to Tailscale…'), findsNothing);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  test('the iOS preview imports servers and stays disconnected', () async {
    final state = _PreviewState();
    addTearDown(state.dispose);
    state.openAppLink('noxray://add/trojan%3A%2F%2Fpw%40imported.example%3A443%23Imported');
    expect(state.store.nodes.single.name, 'Imported');
    expect(state.store.selected, isNotNull);
    expect(state.testing, isEmpty);

    await state.connect();
    expect(state.status, ConnStatus.disconnected);
    expect(state.captureSummary, 'VPN connections are unavailable in this iOS preview.');
    expect(state.banner?.message, state.captureSummary);
    expect(state.banner?.isError, isTrue);

    await expectLater(
      state.signInToTailscale(Node()..proto = ProxyProtocol.tailscale),
      throwsA(isA<NxError>().having((e) => e.message, 'message', contains('iOS preview'))),
    );
  });
}
