// Core tests (no UI): run with `flutter test`.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/access_log.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/custom_config.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/core/subscription.dart';
import 'package:noxray/core/util.dart';
import 'package:noxray/platform/engine.dart';

void main() {
  test('spam ping shows the median of the answered pings', () {
    final ok = LatencyResult.success, fail = LatencyResult.failure;
    expect(LatencyTester.median([ok(90), fail('Timeout'), ok(30), ok(300), ok(50)]).milliseconds, 90);
    expect(LatencyTester.median([fail('Timeout'), fail('Failed')]).error, 'Timeout');
  });

  group('share links', () {
    test('VLESS REALITY', () {
      final node = ProxyLink.parse(
          'vless://11111111-2222-3333-4444-555555555555@example.com:443?security=reality&pbk=PUB&sid=ab&fp=chrome&sni=www.apple.com&flow=xtls-rprx-vision&type=tcp#My%20server');
      expect(node.proto, ProxyProtocol.vless);
      expect(node.address, 'example.com');
      expect(node.port, 443);
      expect(node.tls.security, 'reality');
      expect(node.tls.realityPublicKey, 'PUB');
      expect(node.flow, 'xtls-rprx-vision');
      expect(node.name, 'My server');
    });

    test('VMess base64 JSON', () {
      final json = jsonEncode({
        'v': '2', 'ps': 'vm', 'add': '1.2.3.4', 'port': 8443, 'id': 'abc', 'net': 'ws', //
        'path': '/ws', 'host': 'h.example', 'tls': 'tls',
      });
      final node = ProxyLink.parse('vmess://${base64.encode(utf8.encode(json))}');
      expect(node.port, 8443);
      expect(node.transport.network, 'ws');
      expect(node.transport.path, '/ws');
      expect(node.tls.security, 'tls');
    });

    test('Shadowsocks SIP002 and legacy', () {
      final sip = ProxyLink.parse('ss://${B64.encodeUrlSafe('aes-256-gcm:pw')}@5.6.7.8:8388#ss');
      expect(sip.method, 'aes-256-gcm');
      expect(sip.password, 'pw');
      final legacy = ProxyLink.parse('ss://${B64.encode('chacha20-ietf-poly1305:pw@9.9.9.9:1234')}');
      expect(legacy.address, '9.9.9.9');
      expect(legacy.port, 1234);
    });

    test('Hysteria2 with port hopping', () {
      final node = ProxyLink.parse('hy2://secret@h.example:443,20000-30000?obfs=salamander&obfs-password=x&sni=h.example#hy');
      expect(node.port, 443);
      expect(node.hysteria.hopPorts, '443,20000-30000');
      expect(node.hysteria.obfsType, 'salamander');
    });

    test('export round trip', () {
      final node = ProxyLink.parse('trojan://p%40ss@t.example:443?security=tls&sni=t.example&type=ws&path=%2Fx#T');
      final again = ProxyLink.parse(ProxyLink.export(node)!);
      expect(again.password, 'p@ss');
      expect(again.transport.path, '/x');
      expect(again.name, 'T');
    });

    test('export keeps Hysteria2, WireGuard and VMess extras', () {
      final hy = ProxyLink.parse('hy2://s@h.example:443?hopinterval=10&upmbps=50&downmbps=100#hy');
      final hyAgain = ProxyLink.parse(ProxyLink.export(hy)!);
      expect([hyAgain.hysteria.hopInterval, hyAgain.hysteria.upMbps, hyAgain.hysteria.downMbps], [10, 50, 100]);

      final wg = ProxyLink.parse('wireguard://key@w.example:51820?publickey=PUB&keepalive=25#wg');
      expect(ProxyLink.parse(ProxyLink.export(wg)!).wireguard.keepAlive, 25);

      final json = jsonEncode({'v': '2', 'add': 'v.example', 'port': 443, 'id': 'abc', 'net': 'grpc', 'path': 'svc', 'host': 'auth.example'});
      final grpc = ProxyLink.parse('vmess://${base64.encode(utf8.encode(json))}');
      expect(grpc.transport.authority, 'auth.example');
      expect(ProxyLink.parse(ProxyLink.export(grpc)!).transport.authority, 'auth.example');
    });

    test('VMess with a bad UTF-8 byte in its name still parses', () {
      final bytes = [...utf8.encode('{"add":"v.example","port":443,"id":"abc","ps":"DE '), 0xF0, 0x9F, ...utf8.encode('"}')];
      expect(ProxyLink.parse('vmess://${base64.encode(bytes)}').address, 'v.example');
    });

    test('canExport says which nodes export gives a link for', () {
      for (final proto in ProxyProtocol.values) {
        final node = Node()..proto = proto;
        expect(ProxyLink.canExport(node), ProxyLink.export(node) != null, reason: proto.name);
      }
    });
  });

  group('subscriptions', () {
    test('base64 list', () {
      final body = base64.encode(utf8.encode('trojan://a@b.example:443#one\nvless://u@c.example:443#two\n'));
      final result = SubscriptionDecoder.decode(utf8.encode(body));
      expect(result.nodes.length, 2);
      expect(result.format, 'Base64 share links');
    });

    test('userinfo header', () {
      final usage = SubscriptionDecoder.parseUserInfo('upload=10; download=20; total=100; expire=1700000000');
      expect(usage.upload, 10);
      expect(usage.total, 100);
      expect(usage.expire!.year, 2023);
      // Milliseconds, and values that would overflow DateTime.
      expect(SubscriptionDecoder.parseUserInfo('expire=1700000000000').expire!.year, 2023);
      expect(SubscriptionDecoder.parseUserInfo('expire=99999999999999999').expire, isNull);
    });

    test('one bad UTF-8 byte in a base64 list keeps the other servers', () {
      final bytes = [...utf8.encode('trojan://a@b.example:443#DE '), 0xF0, 0x9F, ...utf8.encode('\nvless://u@c.example:443#two\n')];
      expect(SubscriptionDecoder.decode(utf8.encode(base64.encode(bytes))).nodes.length, 2);
    });
  });

  group('access log', () {
    test('reads domains, IPv6, UDP and both arrow forms', () {
      final a = ConnectionEntry.parse(
          '2026/12/09 20:55:36.690355 from 127.0.0.1:53422 accepted tcp:www.example.com:443 [http-in -> proxy.m1]')!;
      expect([a.network, a.host, a.port, a.inbound, a.outbound], ['tcp', 'www.example.com', 443, 'http-in', 'proxy.m1']);
      final b = ConnectionEntry.parse('from 127.0.0.1:1 accepted udp:[2001:db8::1]:53 [tun-in >> direct]')!;
      expect([b.network, b.host, b.port, b.outbound], ['udp', '2001:db8::1', 53, 'direct']);
      final c = ConnectionEntry.parse('from 1.2.3.4:5 accepted tcp:10.0.0.1:80 [socks-in -> block] email: x')!;
      expect([c.host, c.outbound], ['10.0.0.1', 'block']);
      final d = ConnectionEntry.parse(
          '2026/12/09 21:16:18.062337 from 127.0.0.1:59277 accepted //www.example.com:443 [http-in >> proxy]')!;
      expect([d.network, d.host, d.port, d.inbound, d.outbound], ['tcp', 'www.example.com', 443, 'http-in', 'proxy']);
      expect(ConnectionEntry.parse('[Warning] core: something else'), isNull);
    });
  });

  group('config builder', () {
    AppStore storeWith(List<Node> nodes) => AppStore()..nodes = nodes;

    test('chain uses dialerProxy from entry to exit', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final b = ProxyLink.parse('trojan://p@b.example:443#B');
      final store = storeWith([a, b]);
      final chain = ProxyChain()
        ..name = 'AB'
        ..hops = [a.id, b.id];
      store.chains = [chain];
      final config = XrayConfigBuilder(store).buildMain(Target.chain(chain.id));
      final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
      final exit = outbounds.firstWhere((o) => o['tag'] == 'proxy');
      expect(at(exit, ['streamSettings', 'sockopt', 'dialerProxy']), 'proxy-hop1');
    });

    test('group becomes a balancer that the proxy and rule routes point at', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final b = ProxyLink.parse('trojan://p@b.example:443#B');
      final store = storeWith([a, b]);
      final group = ProxyChain()
        ..name = 'AB'
        ..strategy = 'leastPing'
        ..hops = [a.id, b.id];
      store.chains = [group];
      store.routing.bypassIran = false;
      store.routing.rules = [
        RoutingRule()
          ..name = 'r'
          ..domains = ['example.org']
          ..outbound = RuleOutbound.chain(group.id)
      ];
      final config = XrayConfigBuilder(store).buildMain(Target.chain(group.id));
      final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
      expect(outbounds.map((o) => o['tag']), containsAll(['proxy.m0', 'proxy.m1']));
      expect(outbounds.where((o) => o['tag'] == 'proxy'), isEmpty);
      // The members carry no dialerProxy: a group isn't a chain.
      expect(outbounds.where((o) => at(o, ['streamSettings', 'sockopt', 'dialerProxy']) != null), isEmpty);
      final balancers = (at(config, ['routing', 'balancers']) as List).cast<Map<String, dynamic>>();
      expect(balancers.single, {
        'tag': 'proxy',
        'selector': ['proxy.m0', 'proxy.m1'],
        'strategy': {'type': 'leastPing'},
        'fallbackTag': 'proxy.m0',
      });
      final rules = (at(config, ['routing', 'rules']) as List).cast<Map<String, dynamic>>();
      expect(rules.where((r) => r['outboundTag'] == 'proxy'), isEmpty);
      expect(rules.last['balancerTag'], 'proxy');
      // The rule's target is the same group, so it shares the main balancer.
      expect(rules.firstWhere((r) => r['domain'] != null)['balancerTag'], 'proxy');
      expect(at(config, ['observatory', 'subjectSelector']), ['proxy.m0', 'proxy.m1']);
      expect(config['burstObservatory'], isNull);
    });

    test('leastLoad groups are probed by the burst observatory', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final b = ProxyLink.parse('trojan://p@b.example:443#B');
      final store = storeWith([a, b]);
      final group = ProxyChain()
        ..strategy = 'leastLoad'
        ..hops = [a.id, b.id];
      store.chains = [group];
      final config = XrayConfigBuilder(store).buildMain(Target.chain(group.id));
      expect(config['observatory'], isNull);
      expect(at(config, ['burstObservatory', 'subjectSelector']), ['proxy.m0', 'proxy.m1']);
      expect(at(config, ['burstObservatory', 'pingConfig', 'destination']), store.settings.latencyTestURL);
    });

    test('a group keeps its strategy through JSON and a chain stays a chain', () {
      final group = ProxyChain.fromJson((ProxyChain()..strategy = 'roundRobin').toJson());
      expect(group.isGroup, isTrue);
      expect(group.strategy, 'roundRobin');
      final chain = ProxyChain.fromJson(ProxyChain().toJson());
      expect(chain.isGroup, isFalse);
      expect(chain.toJson().containsKey('strategy'), isFalse);
    });

    test('block outbound is freedom with a block firewall rule, not the deprecated blackhole', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final config = XrayConfigBuilder(storeWith([a])).buildMain(Target.node(a.id));
      final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
      final block = outbounds.firstWhere((o) => o['tag'] == 'block');
      expect(block['protocol'], 'freedom');
      expect(at(block, ['settings', 'firewall']), [
        {'action': 'block', 'logLevel': 'none'}
      ]);
      expect(outbounds.where((o) => o['protocol'] == 'blackhole'), isEmpty);
    });

    test('rule with domains and IPs becomes two Xray rules', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final store = storeWith([a]);
      store.routing.bypassIran = false;
      store.routing.rules = [
        RoutingRule()
          ..name = 'r'
          ..domains = ['example.org']
          ..ips = ['10.1.0.0/16']
          ..outbound = RuleOutbound.direct
      ];
      final config = XrayConfigBuilder(store).buildMain(Target.node(a.id));
      final rules = (at(config, ['routing', 'rules']) as List).cast<Map<String, dynamic>>();
      expect(rules.where((r) => r['outboundTag'] == 'direct' && r['domain'] != null).first['domain'], ['domain:example.org']);
      expect(rules.any((r) => r['ip'] is List && (r['ip'] as List).contains('10.1.0.0/16')), isTrue);
    });

    test('TUN binds outbounds and hijacks DNS', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final config = XrayConfigBuilder(storeWith([a]))
          .buildMain(Target.node(a.id), tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['192.168.1.1']));
      final proxy = (config['outbounds'] as List).firstWhere((o) => o['tag'] == 'proxy');
      expect(at(proxy, ['streamSettings', 'sockopt', 'interface']), 'en0');
      final first = at(config, ['routing', 'rules', 0]) as Map;
      expect(first['outboundTag'], 'dns-out');
    });

    test('Android VPN reads packets through a tun inbound and answers its DNS', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final config = XrayConfigBuilder(storeWith([a])).buildMain(Target.node(a.id), vpn: true);
      final tun = (config['inbounds'] as List).firstWhere((i) => i['tag'] == 'tun-in');
      expect(tun['protocol'], 'tun');
      // Without a name Xray lists the system's interfaces, which Android doesn't allow.
      expect(at(tun, ['settings', 'name']), isNotEmpty);
      expect((config['outbounds'] as List).any((o) => o['tag'] == 'dns-out'), isTrue);
      final proxy = (config['outbounds'] as List).firstWhere((o) => o['tag'] == 'proxy');
      expect(at(proxy, ['streamSettings', 'sockopt', 'interface']), isNull);
      expect(at(config, ['routing', 'rules', 0]), containsPair('outboundTag', 'dns-out'));
    });

    test('Android VPN has no open SOCKS port and a password on HTTP', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final inbounds = XrayConfigBuilder(storeWith([a])).buildMain(Target.node(a.id), vpn: true)['inbounds'] as List;
      expect(inbounds.any((i) => i['protocol'] == 'socks'), isFalse);
      final http = inbounds.firstWhere((i) => i['protocol'] == 'http');
      expect(at(http, ['settings', 'accounts', 0, 'pass']), localProxyPassword);
    });

    test('Android VPN with a socket folder opens no 127.0.0.1 port at all', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final config =
          XrayConfigBuilder(storeWith([a])).buildMain(Target.node(a.id), metricsPort: 1234, vpn: true, socketDir: '/d');
      final inbounds = (config['inbounds'] as List).cast<Map<String, dynamic>>();
      expect(inbounds.where((i) => '${i['listen']}'.startsWith('127.') || '${i['listen']}'.startsWith('0.')), isEmpty);
      expect(inbounds.firstWhere((i) => i['protocol'] == 'http')['listen'], '/d/http.sock,0600');
      expect(inbounds.firstWhere((i) => i['tag'] == 'metrics-in')['listen'], '/d/metrics.sock,0600');
      expect(config['metrics'], {'tag': 'metrics'});
      final rules = (at(config, ['routing', 'rules']) as List).cast<Map<String, dynamic>>();
      expect(rules.first, {
        'type': 'field',
        'inboundTag': ['metrics-in'],
        'outboundTag': 'metrics'
      });
    });

    test('config template adds outbounds and rules, and overrides other settings', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final store = storeWith([a]);
      store.settings.configTemplate = jsonEncode({
        'dns': {
          'servers': ['9.9.9.9']
        },
        'outbounds': [
          {'tag': 'tor', 'protocol': 'socks'}
        ],
        'routing': {
          'domainStrategy': 'IPOnDemand',
          'rules': [
            {
              'type': 'field',
              'domain': ['domain:onion'],
              'outboundTag': 'tor'
            }
          ]
        },
        'policy': {
          'levels': {
            '0': {'handshake': 2}
          }
        },
      });
      final config = XrayConfigBuilder(store).buildMain(Target.node(a.id));
      final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
      expect(outbounds.first['tag'], 'proxy');
      expect(outbounds.last['tag'], 'tor');
      expect(at(config, ['routing', 'rules', 0, 'outboundTag']), 'tor');
      expect(at(config, ['routing', 'domainStrategy']), 'IPOnDemand');
      expect(at(config, ['dns', 'servers']), ['9.9.9.9']);
      // Maps merge: the generated stats switches stay beside the template's levels.
      expect(at(config, ['policy', 'system', 'statsOutboundUplink']), true);
      expect(at(config, ['policy', 'levels', '0', 'handshake']), 2);
    });

    test('a broken config template stops the build with a clear error', () {
      final a = ProxyLink.parse('trojan://p@a.example:443#A');
      final store = storeWith([a])..settings.configTemplate = '{"dns": ';
      expect(() => XrayConfigBuilder(store).buildMain(Target.node(a.id)), throwsA(isA<ConfigBuildError>()));
    });

    test('Hysteria2 port hopping comes before salamander', () {
      final h = ProxyLink.parse('hy2://secret@h.example:443,20000-30000?obfs=salamander&obfs-password=x&sni=h.example#hy');
      final config = XrayConfigBuilder(storeWith([h])).buildMain(Target.node(h.id));
      final proxy = (config['outbounds'] as List).firstWhere((o) => o['tag'] == 'proxy');
      final masks = (at(proxy, ['streamSettings', 'finalmask', 'udp']) as List).cast<Map<String, dynamic>>();
      expect(masks.map((m) => m['type']), ['udphop', 'salamander']);
      expect(at(masks.first, ['settings', 'remotePorts']), '443,20000-30000');
    });

    test('never emits allowInsecure, which NoDelay\'s core rejects', () {
      final a = ProxyLink.parse('trojan://p@a.example:443?security=tls&allowInsecure=1#A');
      expect(a.tls.allowInsecure, isTrue);
      final store = storeWith([a])..settings.legacyAllowInsecure = true;
      final config = XrayConfigBuilder(store).buildMain(Target.node(a.id));
      expect(jsonEncode(config).contains('allowInsecure'), isFalse);
    });
  });

  test('sing-box outbounds without "protocol" are never picked as the proxy', () {
    expect(CustomConfig.mainOutboundIndex([{'type': 'selector', 'tag': 'proxy'}, {'type': 'vless'}]), isNull);
    expect(CustomConfig.mainOutboundIndex([{'protocol': 'freedom', 'tag': 'proxy'}, {'protocol': 'vless'}]), 1);
  });

  test('subscriptions update directly unless switched to the proxy', () {
    expect(ProxySubscription().updateViaProxy, isFalse);
    expect(AppSettings().subscriptionsViaProxyByDefault, isFalse);
    // Saved before the per-subscription switch existed: stays direct.
    expect(ProxySubscription.fromJson({'url': 'https://example.com/sub'}).updateViaProxy, isFalse);
    final sub = ProxySubscription()..updateViaProxy = true;
    expect(ProxySubscription.fromJson(jsonDecode(jsonEncode(sub.toJson())) as Map<String, dynamic>).updateViaProxy, isTrue);
  });

  test('state.json stays Swift compatible', () {
    final store = AppStore()..selected = const Target.node('ABC');
    store.routing.rules = [RoutingRule()..outbound = RuleOutbound.proxy];
    final json = store.toJson();
    expect(json['selected'], {
      'node': {'_0': 'ABC'}
    });
    expect((json['routing']['rules'] as List).first['outbound'], {'proxy': <String, dynamic>{}});
    final again = AppStore.fromJson(jsonDecode(jsonEncode(json)) as Map<String, dynamic>);
    expect(again.selected, const Target.node('ABC'));
    expect(again.routing.rules.first.outbound, RuleOutbound.proxy);
    // Android's per-app VPN; a state.json without the keys reads as every app.
    expect(again.settings.vpnAppMode, VpnAppMode.all);
    store.settings
      ..vpnAppMode = VpnAppMode.bypass
      ..vpnApps = ['org.telegram.messenger'];
    final apps = AppStore.fromJson(jsonDecode(jsonEncode(store.toJson())) as Map<String, dynamic>).settings;
    expect(apps.vpnAppMode, VpnAppMode.bypass);
    expect(apps.vpnApps, ['org.telegram.messenger']);
  });
}
