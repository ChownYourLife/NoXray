import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';

void main() {
  test('moving a server reorders only its group', () {
    Paths.base = Directory.systemTemp.createTempSync('noxray-reorder').path;
    final state = AppState();
    final a = ProxyLink.parse('trojan://p@a.example:443#A');
    final b = ProxyLink.parse('trojan://p@b.example:443#B');
    final s = ProxyLink.parse('trojan://p@s.example:443#S')..subscriptionID = 'sub';
    final c = ProxyLink.parse('trojan://p@c.example:443#C');
    state.store.nodes = [a, b, s, c];
    String names() => state.store.nodes.map((n) => n.name).join();

    state.moveNode(null, 0, 3); // A after C, as ReorderableList reports it
    expect(names(), 'BCSA');
    state.moveNode(null, 2, 0);
    expect(names(), 'ABSC');
    state.moveNode(null, 1, 1);
    expect(names(), 'ABSC');
  });
}
