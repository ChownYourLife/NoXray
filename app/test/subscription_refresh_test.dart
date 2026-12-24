import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/subscription.dart';
import 'package:noxray/platform/engine.dart';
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
      addTearDown(state.dispose);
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

  test('subscription edit revision prevents slow fetch A from overwriting URL B nodes and usage', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-sub-race').path;
    final state = AppState();
    addTearDown(state.dispose);

    final fetchA = Completer<SubscriptionResponse>();
    final fetchB = Completer<SubscriptionResponse>();
    final startedA = Completer<void>();
    final startedB = Completer<void>();

    state.subscriptionFetchOverride = (url, {required String userAgent, int? proxyPort}) {
      if (url.toString().contains('/sub-a')) {
        if (!startedA.isCompleted) startedA.complete();
        return fetchA.future;
      }
      if (!startedB.isCompleted) startedB.complete();
      return fetchB.future;
    };

    final sub = ProxySubscription()
      ..id = 'sub-1'
      ..name = 'Provider'
      ..url = 'https://provider.example/sub-a';
    state.store.subscriptions.add(sub);

    // 1. Start fetch A for URL A.
    final refreshA = state.refreshSubscription('sub-1');
    await startedA.future;

    // 2. While A is still in flight, edit the subscription to URL B (which bumps revision & triggers fetch B).
    final edited = sub.copy()..url = 'https://provider.example/sub-b';
    state.saveSubscription(edited);
    await startedB.future;

    // 3. Complete fetch B with B's server and usage.
    final usageB = SubscriptionUsage()
      ..upload = 100
      ..download = 200
      ..total = 1000;
    fetchB.complete(SubscriptionResponse(
      utf8.encode('trojan://pwB@b.example:443#ServerB'),
      usageB,
      'SubB',
    ));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(state.nodesIn('sub-1').map((n) => n.name), ['ServerB']);
    expect(state.store.subscription('sub-1')!.usedBytes, 300);

    // 4. Now complete older fetch A last — it MUST be discarded and not overwrite B's nodes or usage.
    final usageA = SubscriptionUsage()
      ..upload = 9999
      ..download = 8888
      ..total = 50000;
    fetchA.complete(SubscriptionResponse(
      utf8.encode('trojan://pwA@a.example:443#ServerA'),
      usageA,
      'SubA',
    ));
    await refreshA;

    final savedSub = state.store.subscription('sub-1')!;
    expect(savedSub.url, 'https://provider.example/sub-b');
    expect(state.nodesIn('sub-1').map((n) => n.name), ['ServerB']);
    expect(savedSub.uploadBytes, 100);
    expect(savedSub.downloadBytes, 200);
    expect(savedSub.totalBytes, 1000);
    expect(state.refreshing.contains('sub-1'), isFalse);
  });

  test('deleted subscription ignores late in-flight refresh response and error', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-sub-del-race').path;
    final state = AppState();
    addTearDown(state.dispose);

    final fetchA = Completer<SubscriptionResponse>();
    final startedA = Completer<void>();
    state.subscriptionFetchOverride = (url, {required String userAgent, int? proxyPort}) {
      startedA.complete();
      return fetchA.future;
    };

    state.store.subscriptions.add(ProxySubscription()
      ..id = 'sub-del'
      ..name = 'Gone'
      ..url = 'https://provider.example/gone');

    final refreshA = state.refreshSubscription('sub-del');
    await startedA.future;
    state.deleteSubscription('sub-del');

    fetchA.complete(SubscriptionResponse(
      utf8.encode('trojan://pw@ghost.example:443#Ghost'),
      null,
      null,
    ));
    await refreshA;

    expect(state.store.subscription('sub-del'), isNull);
    expect(state.store.nodes, isEmpty);
    expect(state.refreshing.contains('sub-del'), isFalse);
  });

  test('failover groups drop missing hops on refresh while sequential chains stay incomplete and fail config build', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-chain-hops').path;
    final state = AppState();
    addTearDown(state.dispose);

    final hop1 = server('hop1', 'Entry', 'entry.example', 'u1');
    final hop2 = server('hop2', 'Exit', 'exit.example', 'u2');
    final seqChain = ProxyChain()
      ..id = 'seq-1'
      ..name = 'TwoHop'
      ..hops = [hop1.id, hop2.id];
    final failoverGroup = ProxyChain()
      ..id = 'grp-1'
      ..name = 'Failover'
      ..strategy = 'leastPing'
      ..hops = [hop1.id, hop2.id];

    state.store
      ..subscriptions = [
        ProxySubscription()
          ..id = 's'
          ..name = 'Sub'
          ..url = 'https://provider.example/sub',
      ]
      ..nodes = [hop1, hop2]
      ..chains = [seqChain, failoverGroup]
      ..selected = Target.chain(seqChain.id);

    // Subscription refresh returns ONLY hop1 (hop2 disappeared).
    state.subscriptionFetchOverride = (url, {required String userAgent, int? proxyPort}) async => SubscriptionResponse(
          utf8.encode('vless://u1@entry.example:443?security=none#Entry'),
          null,
          null,
        );

    await state.refreshSubscription('s');

    // Failover group drops missing hop2 and stays valid.
    expect(failoverGroup.hops, ['hop1']);
    expect(failoverGroup.isIncompleteIn(state.store), isFalse);
    expect(() => XrayConfigBuilder(state.store).buildMain(Target.chain(failoverGroup.id)), returnsNormally);

    // Sequential chain MUST NOT silently shorten to 1 hop: hop2 stays referenced so chain is incomplete.
    expect(seqChain.hops, ['hop1', 'hop2']);
    expect(seqChain.isIncompleteIn(state.store), isTrue);
    expect(state.isChainIncomplete(seqChain), isTrue);
    expect(state.missingHopsOf(seqChain), ['hop2']);
    expect(state.activeTargetIncomplete, isTrue);
    expect(state.incompleteChains.map((c) => c.id), ['seq-1']);
    expect(state.detailOf(Target.chain(seqChain.id)), contains('Incomplete chain'));

    // XrayConfigBuilder's missing-hop check still rejects the incomplete sequential chain.
    expect(
      () => XrayConfigBuilder(state.store).buildMain(Target.chain(seqChain.id)),
      throwsA(isA<ConfigBuildError>().having((e) => e.message, 'message', contains('deleted'))),
    );

    // Attempting to connect also rejects the incomplete chain with a replacement prompt.
    await state.connect();
    expect(state.status, ConnStatus.failed);
    expect(state.failureMessage, contains('replacement'));
  });
}
