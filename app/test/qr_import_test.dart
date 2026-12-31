import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noxray/core/models.dart';
import 'package:noxray/state/app_state.dart';

import 'qr_test.dart' show qrPicture;

class _ScanState extends AppState {
  final refreshes = <String>[];

  @override
  Future<void> refreshSubscription(String id) async => refreshes.add(id);

  @override
  Future<void> pickFastest(List<Node> nodes) async {}
}

void main() {
  const link = 'trojan://pw@imported.example:443#Imported';
  late _ScanState state;

  setUp(() => state = _ScanState());
  tearDown(() => state.dispose());

  test('camera scans accept raw links and encoded NoXray links', () {
    state.importScanned(link);
    state.importScanned(' NOXRAY://add/${Uri.encodeComponent('trojan://pw@other.example:443#Other')} ');
    expect(state.store.nodes.map((n) => n.name), ['Imported', 'Other']);
  });

  test('an image containing a wrapped profile follows the camera import path', () {
    final png = img.encodePng(qrPicture('noxray://import/${Uri.encodeComponent(link)}'));
    state.importFile(png);
    expect(state.store.nodes.single.name, 'Imported');
  });

  test('scanning the same subscription refreshes its original entry', () {
    const url = 'https://panel.example/sub/abc?flag=1';
    state.importScanned('noxray://install-sub?url=${Uri.encodeComponent(url)}');
    final sub = state.store.subscriptions.single;
    expect(sub.url, url);
    state.importScanned(url);
    state.importScanned('noxray://add/$url');
    expect(state.store.subscriptions.single, same(sub));
    expect(state.refreshes, [sub.id, sub.id, sub.id]);
  });

  test('an empty NoXray QR link is rejected without changing the store', () {
    final message = state.importScanned('noxray://add/');
    expect(state.banner?.message, message);
    expect(state.banner?.isError, isTrue);
    expect(state.store.nodes, isEmpty);
    expect(state.store.subscriptions, isEmpty);
  });
}
