import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/util.dart';
import 'package:noxray/state/app_state.dart';

// Exercise the preview on the desktop Flutter test runner.
class _PreviewState extends AppState {
  @override
  bool get supportsConnections => false;
}

void main() {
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
