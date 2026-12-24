import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/subscription.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';

Node server(String id, String name, String address, String uuid) => Node()
  ..id = id
  ..subscriptionID = 's'
  ..name = name
  ..address = address
  ..port = 443
  ..uuid = uuid;

void main() {
  test('servers keep their IDs when the panel rotates credentials or addresses', () {
    final merged = SubscriptionDecoder.reconcile([
      server('a', 'DE', 'de.example', 'u1'),
      server('b', 'FR', 'fr.example', 'u1'),
      server('c', 'Old name', 'nl.example', 'u1'),
    ], [
      server('x', 'FR', 'fr2.example', 'u2'),
      server('y', 'DE', 'de.example', 'u2'),
      server('z', 'Renamed', 'nl.example', 'u2'),
    ], 's');
    expect(merged.map((n) => n.id), ['b', 'a', 'c']);
  });

  test('lookalike servers are not guessed', () {
    final merged = SubscriptionDecoder.reconcile([
      server('a', 'CDN', 'cdn.example', 'u1'),
      server('b', 'CDN', 'cdn.example', 'u2'),
    ], [
      server('x', 'CDN', 'cdn.example', 'u3'),
      server('y', 'CDN', 'cdn.example', 'u2'),
    ], 's');
    expect(merged.map((n) => n.id), ['x', 'b']);
  });

  for (final (name, body) in [
    ('notice only', 'vless://u@127.0.0.1:1?security=none#Expire%3A%202026-01-01'),
    ('broken links', 'vless://broken'),
  ]) {
    test('a refresh with $name keeps servers and groups', () async {
      Paths.base = Directory.systemTemp.createTempSync('noxray-refresh').path;
      final http = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      http.listen((request) {
        request.response.headers.set('subscription-userinfo', 'expire=1700000000');
        request.response.write(body);
        request.response.close();
      });
      final state = AppState();
      state.store.subscriptions.add(ProxySubscription()
        ..id = 's'
        ..name = 'Sub'
        ..url = 'http://127.0.0.1:${http.port}/');
      state.store.nodes.add(server('a', 'DE', 'de.example', 'u1'));
      state.store.chains.add(ProxyChain()..hops = ['a']);
      await state.refreshSubscription('s');
      await http.close(force: true);
      expect(state.store.nodes.map((n) => n.id), ['a']);
      expect(state.store.chains.single.hops, ['a']);
      expect(state.store.subscriptions.single.lastError, isNotNull);
      expect(state.store.subscriptions.single.expiresAt?.year, 2023);
    });
  }
}
