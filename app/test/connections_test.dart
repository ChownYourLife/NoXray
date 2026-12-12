import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/access_log.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/platform/process_lookup.dart';
import 'package:noxray/state/app_state.dart';

void main() {
  group('ConnectionEntry.parse', () {
    test('extracts source port, host, port and route', () {
      final entry = ConnectionEntry.parse(
        '2026/12/09 20:55:36.690355 from 127.0.0.1:53422 accepted tcp:claude.ai:443 [http-in -> proxy]',
      );
      expect(entry, isNotNull);
      expect(entry!.sourceHost, '127.0.0.1');
      expect(entry.sourcePort, 53422);
      expect(entry.network, 'tcp');
      expect(entry.host, 'claude.ai');
      expect(entry.port, 443);
      expect(entry.inbound, 'http-in');
      expect(entry.outbound, 'proxy');
    });

    test('parses HTTP CONNECT, plain HTTP URLs without ports, and ==> detours', () {
      final connect = ConnectionEntry.parse('from 127.0.0.1:41000 accepted //www.example.com:8443 [http-in >> direct]');
      expect(connect?.host, 'www.example.com');
      expect(connect?.port, 8443);
      expect(connect?.outbound, 'direct');

      final httpNoPort = ConnectionEntry.parse('from 127.0.0.1:41001 accepted http://example.org/hello/world [http-in -> proxy]');
      expect(httpNoPort?.host, 'example.org');
      expect(httpNoPort?.port, 80);

      final httpsNoPort = ConnectionEntry.parse('from 127.0.0.1:41002 accepted https://example.org/app [http-in -> proxy]');
      expect(httpsNoPort?.host, 'example.org');
      expect(httpsNoPort?.port, 443);

      final detour = ConnectionEntry.parse('from [::1]:55555 accepted udp:[2606:4700::1]:443 [tun-in ==> rule-abcd1234]');
      expect(detour?.sourceHost, '::1');
      expect(detour?.sourcePort, 55555);
      expect(detour?.network, 'udp');
      expect(detour?.host, '2606:4700::1');
      expect(detour?.port, 443);
      expect(detour?.inbound, 'tun-in');
      expect(detour?.outbound, 'rule-abcd1234');
    });

    test('skips internal DNS queries and tracks rawIp on host override', () {
      expect(
        ConnectionEntry.parse('2026/12/12 10:00:00 from DNS accepted udp:1.1.1.1:53 [dns-direct -> direct]'),
        isNull,
      );
      final raw = ConnectionEntry.parse('from 127.0.0.1:50000 accepted tcp:160.79.104.10:443 [tun-in -> proxy]')!;
      final resolved = raw.withResolvedHost('claude.ai');
      expect(resolved.host, 'claude.ai');
      expect(resolved.rawIp, '160.79.104.10');
    });
  });

  group('DnsLogEntry & DnsCache', () {
    test('parses Xray DNS logs and strips trailing FQDN dot', () {
      final a = DnsLogEntry.parse('https://1.1.1.1/dns-query got answer: claude.ai. -> [160.79.104.10] 18ms');
      expect(a?.domain, 'claude.ai');
      expect(a?.ips, ['160.79.104.10']);

      final hit = DnsLogEntry.parse('1.1.1.1 cache HIT: api.github.com. -> [140.82.121.6 2606:4700:4700:0:0:0:0:1111] 0ms');
      expect(hit?.domain, 'api.github.com');
      expect(hit?.ips, ['140.82.121.6', '2606:4700:4700::1111']);

      expect(DnsLogEntry.parse('1.1.1.1 got answer: missing.example. -> [] 2ms'), isNull);
    });

    test('evicts oldest domains and IPs within bounds', () {
      final cache = DnsCache(maxDomains: 2, maxIps: 3);
      cache.record('a.com.', ['1.1.1.1', '1.1.1.2']);
      cache.record('b.com', ['2.2.2.2']);
      expect(cache.lookup('1.1.1.1'), 'a.com');
      expect(cache.ipsFor('a.com.'), containsAll(['1.1.1.1', '1.1.1.2']));

      cache.record('c.com', ['3.3.3.3']);
      expect(cache.domainCount, lessThanOrEqualTo(2));
      expect(cache.ipCount, lessThanOrEqualTo(3));
      expect(cache.lookup('3.3.3.3'), 'c.com');
      expect(cache.lookup('b.com'), isNull);
    });
  });

  group('ProcessLookup', () {
    test('appNameFromPath extracts outer bundle names and ignores xray/helper', () {
      expect(
        ProcessLookup.appNameFromPath(
          '/Applications/Claude.app/Contents/Frameworks/Claude Helper (Renderer).app/Contents/MacOS/Claude Helper (Renderer)',
        ),
        'Claude',
      );
      expect(
        ProcessLookup.appNameFromPath('/Users/hosi/Applications/Antigravity.app/Contents/MacOS/Electron'),
        'Antigravity',
      );
      expect(ProcessLookup.appNameFromPath('/usr/bin/curl'), 'curl');
      expect(ProcessLookup.appNameFromPath('/Applications/NoXray.app/Contents/Resources/NoXrayHelper'), isNull);
      expect(
        ProcessLookup.appNameFromPath('/Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper'),
        isNull,
      );
      expect(ProcessLookup.appNameFromPath('/tmp/core/xray'), isNull);
      expect(ProcessLookup.appNameFromPath(r'C:\NoXray\xray.exe'), isNull);
      expect(ProcessLookup.appNameFromPath(r'C:\NoXray\wxray.exe'), isNull);
    });

    test('attributes a live loopback socket on macOS via libproc', () async {
      if (!Platform.isMacOS) return;
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final client = await Socket.connect(InternetAddress.loopbackIPv4, server.port);
      try {
        final lookup = ProcessLookup(minRefreshInterval: Duration.zero);
        final refreshed = await lookup.refreshIfStale();
        expect(refreshed, isTrue);

        final byLocal = ConnectionEntry(
          time: DateTime.now(),
          network: 'tcp',
          host: 'claude.ai',
          port: 443,
          inbound: 'http-in',
          outbound: 'proxy',
          sourceHost: '127.0.0.1',
          sourcePort: client.port,
        );
        final byRemote = ConnectionEntry(
          time: DateTime.now(),
          network: 'tcp',
          host: '127.0.0.1',
          port: server.port,
          inbound: 'tun-in',
          outbound: 'proxy',
          sourceHost: '127.0.0.1',
          sourcePort: 65000,
        );

        final expected = ProcessLookup.appNameFromPath(Platform.resolvedExecutable);
        if (expected != null) {
          expect(lookup.lookup(byLocal), expected);
          expect(lookup.lookup(byRemote), expected);
        }
      } finally {
        await client.close();
        await server.close();
      }
    });
  });

  test('AppState.routeOf resolves rule-<id>, port-<id>, and .m<idx> names, and cleanup removes mixedPorts', () {
    final nodeA = Node()
      ..id = '12345678-aaaa-bbbb-cccc-000000000001'
      ..name = 'Germany';
    final nodeB = Node()
      ..id = 'abcdef12-aaaa-bbbb-cccc-000000000002'
      ..name = 'Turkey';
    final chain = ProxyChain()
      ..id = 'fedcba98-0000-0000-0000-000000000003'
      ..name = 'Work Group'
      ..strategy = 'leastPing'
      ..hops = [nodeA.id, nodeB.id];

    final state = AppState();
    state.store.nodes = [nodeA, nodeB];
    state.store.chains = [chain];
    state.store.settings.inbound.mixedPorts = [
      MixedPort()
        ..port = 10810
        ..target = Target.node(nodeA.id),
      MixedPort()
        ..port = 10811
        ..target = Target.chain(chain.id),
      MixedPort()
        ..port = 10812
        ..target = Target.node(nodeB.id),
    ];

    expect(state.routeOf('rule-12345678'), 'Germany');
    expect(state.routeOf('port-12345678'), 'Germany');
    expect(state.routeOf('rule-fedcba98'), 'Work Group');
    expect(state.routeOf('port-fedcba98'), 'Work Group');
    expect(state.routeOf('rule-fedcba98.m1'), 'Turkey');
    expect(state.routeOf('port-fedcba98.m1'), 'Turkey');
    expect(state.routeOf('direct'), 'Direct');
    expect(state.routeOf('block'), 'Blocked');
    expect(state.routeOf('proxy'), 'Proxy');

    state.deleteNodes({nodeA.id});
    expect(state.store.settings.inbound.mixedPorts.map((p) => p.port), [10811, 10812]);
    state.deleteChain(chain.id);
    expect(state.store.settings.inbound.mixedPorts.map((p) => p.port), [10812]);
  });
}
