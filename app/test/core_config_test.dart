// Every kind of config NoXray writes has to load in the core it ships. The second test runs
// `xray run -test` from build/core/ (skipped when it isn't built): run it after moving the pin in
// tool/xray_core.env.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/custom_config.dart';
import 'package:noxray/core/geo_index.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/tailscale.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/core/util.dart';
import 'package:noxray/platform/core_manager.dart';
import 'package:noxray/platform/mac_helper.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/platform/xray_tun.dart';
import 'package:noxray/state/app_state.dart';

const uuid = '00000000-0000-4000-8000-000000000001';

/// One outbound per protocol in the legacy "vnext" / "servers" form subscriptions still send.
final legacy = <Json>[
  {
    'protocol': 'vless',
    'settings': {
      'vnext': [
        {
          'address': 'l.example',
          'port': 443,
          'users': [
            {'id': uuid, 'encryption': 'none', 'flow': 'xtls-rprx-vision', 'level': 8}
          ]
        }
      ]
    },
    'streamSettings': {'security': 'tls', 'tlsSettings': {'serverName': 'l.example'}},
  },
  {
    'protocol': 'vmess',
    'settings': {
      'vnext': [
        {
          'address': 'm.example',
          'port': 443,
          'users': [
            {'id': uuid, 'alterId': 0, 'security': 'auto'}
          ]
        }
      ]
    },
  },
  {
    'protocol': 'trojan',
    'settings': {
      'servers': [
        {'address': 't.example', 'port': 443, 'password': 'p'}
      ]
    },
  },
  {
    'protocol': 'shadowsocks',
    'settings': {
      'servers': [
        {'address': 's.example', 'port': 8388, 'method': 'aes-256-gcm', 'password': 'p'}
      ]
    },
  },
  {
    'protocol': 'socks',
    'settings': {
      'servers': [
        {
          'address': 'k.example',
          'port': 1080,
          'users': [
            {'user': 'u', 'pass': 'p'}
          ]
        }
      ]
    },
  },
  {
    'protocol': 'http',
    'settings': {
      'servers': [
        {
          'address': 'p.example',
          'port': 8080,
          'users': [
            {'user': 'u', 'pass': 'p'}
          ]
        }
      ]
    },
  },
];

void main() {
  test('legacy vnext / servers outbounds become the flat form', () {
    Json built(Json outbound) => CustomConfig.buildOutbounds(jsonEncode(outbound), 'proxy', null).single;
    expect(built(legacy[0])['settings'],
        {'address': 'l.example', 'port': 443, 'id': uuid, 'encryption': 'none', 'flow': 'xtls-rprx-vision', 'level': 8});
    expect(built(legacy[4])['settings'], {'address': 'k.example', 'port': 1080, 'user': 'u', 'pass': 'p'});
    // Already flat, or not a protocol that had the legacy form: left alone.
    final flat = {
      'protocol': 'trojan',
      'settings': {'address': 'a.example', 'port': 443, 'password': 'p'}
    };
    expect(built(flat)['settings'], flat['settings']);
  });

  test('Mux goes into settings.multiplex, for VLESS and VMess only', () {
    final vless = ProxyLink.parse('vless://$uuid@v.example:443?security=tls&type=ws#v');
    final trojan = ProxyLink.parse('trojan://p@t.example:443#t');
    final store = AppStore()..nodes = [vless, trojan];
    store.settings.mux
      ..enabled = true
      ..xudpConcurrency = -1;
    Json proxy(Node n) =>
        (XrayConfigBuilder(store).buildMain(Target.node(n.id))['outbounds'] as List).firstWhere((o) => o['tag'] == 'proxy');
    expect(proxy(vless)['mux'], isNull);
    // The core refuses negatives.
    expect(at(proxy(vless), ['settings', 'multiplex']), {'concurrency': 8, 'xudpConcurrency': 0, 'xudpProxyUDP443': 'reject'});
    expect(at(proxy(trojan), ['settings', 'multiplex']), isNull);
  });

  final core = File('build/core/${CoreManager.platformFolder}/${Paths.xrayName}');

  test('Rules mode keeps user rules before built-ins and allows retry by IP', () {
    final node = ProxyLink.parse('trojan://p@127.0.0.1:443#test');
    final store = AppStore()
      ..nodes = [node]
      ..routing.blockQUIC = true
      ..routing.rules = [
        RoutingRule()
          ..network = 'udp'
          ..ports = '443'
          ..domains = ['override.ir']
          ..outbound = RuleOutbound.proxy,
      ];
    final builder = XrayConfigBuilder(store);
    final target = Target.node(node.id);
    final rules = (builder.buildMain(target)['routing']['rules'] as List).cast<Json>();
    final custom = rules.indexWhere((rule) => rule['outboundTag'] == 'proxy' && rule['domain'] != null);
    final quic = rules.indexWhere((rule) => rule['outboundTag'] == 'block' && rule['network'] == 'udp' && rule['port'] == '443');
    expect(custom, isNonNegative);
    expect(quic, greaterThan(custom));
    expect(rules.indexWhere((rule) => rule['ip'] == XrayConfigBuilder.privateCIDRs), greaterThan(quic));
    expect(rules.indexWhere((rule) => (rule['domain'] as List?)?.contains('domain:ir') == true), greaterThan(quic));
    expect(rules.any((rule) => rule['network'] == 'tcp,udp'), isFalse);
    store.routing.domainStrategy = 'AsIs';
    expect((builder.buildMain(target)['routing']['rules'] as List).last['network'], 'tcp,udp');
  });

  test('Rules mode checks user rules, built-ins and then the proxy in Xray', () async {
    final node = ProxyLink.parse('trojan://p@127.0.0.1:443#test');
    final ports = await Net.freePorts(3, udp: true);
    final store = AppStore()
      ..nodes = [node]
      ..settings.inbound.socksPort = ports.first
      ..settings.inbound.httpPort = ports[1]
      ..settings.dns.hosts = 'printer.test 192.168.1.5\niran.test 5.160.0.1\npublic.test 203.0.113.1\ncustom.test 10.1.2.3'
      ..routing.blockAds = true
      ..routing.rules = [
        RoutingRule()
          ..domains = ['override.ir', 'override.lan']
          ..ips = ['10.1.2.3']
          ..outbound = RuleOutbound.proxy,
      ];
    final config = XrayConfigBuilder(store, assets: GeoAssetIndex(core.parent.path))
        .buildMain(Target.node(node.id), apiPort: ports.last);
    config['dns']['hosts']['missing.test'] = '#3';
    for (final outbound in (config['outbounds'] as List).cast<Json>()) {
      if (outbound['protocol'] == 'loopback') continue;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) => (request.response..write(outbound['tag'])).close());
      outbound['protocol'] = 'freedom';
      outbound['settings'] = {'redirect': '127.0.0.1:${server.port}'};
      outbound.remove('streamSettings');
    }
    final dir = Directory.systemTemp.createTempSync('noxray-routing-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/config.json')..writeAsStringSync(jsonEncode(config));
    final xray = await Process.start(core.path, ['run', '-c', file.path],
        environment: {'XRAY_LOCATION_ASSET': core.parent.path});
    unawaited(xray.stdout.drain<void>());
    unawaited(xray.stderr.drain<void>());
    addTearDown(() async {
      xray.kill();
      await xray.exitCode;
    });
    const wait = Duration(seconds: 5);
    expect(await Net.waitForPort(ports[1], wait), isTrue);
    const expected = {
      'override.ir': 'proxy',
      'override.lan': 'proxy',
      'example.ir': 'direct',
      'printer.lan': 'direct',
      'doubleclick.net': 'block',
      'custom.test': 'proxy',
      'printer.test': 'direct',
      'iran.test': 'direct',
      'public.test': 'proxy',
      'missing.test': 'proxy',
    };
    final actual = <String, String>{};
    for (final host in expected.keys) {
      final response = await httpGet(Uri.http(host, '/'), proxyPort: ports[1], timeout: wait);
      actual[host] = utf8.decode(response.body);
    }
    expect(actual, expected);
  }, skip: core.existsSync() && ['geoip.dat', 'geosite.dat'].every((name) => File('${core.parent.path}/$name').existsSync())
      ? false : 'build the core with geo files first (tool/build_core.sh)');

  test('every config loads in the bundled core', () {
    String b64(String s) => base64Url.encode(utf8.encode(s));
    final vmess = jsonEncode(
        {'v': '2', 'ps': 'vmess ws', 'add': 'm.example', 'port': '443', 'id': uuid, 'aid': '0', 'net': 'ws', 'path': '/', 'tls': 'tls'});
    final links = [
      'vless://$uuid@v.example:443?security=reality&sni=www.example.com&pbk=6uhW0MO_b6xI8vLtt7SbN2YTV-1V1-5DJ9lNlxdxFnY&sid=ab&fp=chrome&flow=xtls-rprx-vision&type=tcp#vless reality',
      'vless://$uuid@x.example:443?security=tls&sni=x.example&type=xhttp&path=%2Fx&mode=auto#vless xhttp',
      'vless://$uuid@w.example:443?security=tls&type=ws&path=%2Fws&host=w.example#vless ws',
      'vless://$uuid@g.example:443?security=tls&type=grpc&serviceName=g#vless grpc',
      'vmess://${base64.encode(utf8.encode(vmess))}',
      'trojan://p@t.example:443?security=tls&sni=t.example#trojan',
      'ss://${b64('aes-256-gcm:p')}@s.example:8388#shadowsocks',
      'ss://${b64('2022-blake3-aes-128-gcm:AAAAAAAAAAAAAAAAAAAAAA==')}@s.example:8388#shadowsocks 2022',
      'socks://${b64('u:p')}@k.example:1080#socks',
      'hy2://secret@h.example:443,20000-30000?obfs=salamander&obfs-password=x&sni=h.example#hysteria2',
      'wireguard://${Uri.encodeComponent('sGmlml1NtJb+xzaRalhzhKmjTKpT1RI4BoUJW+b2VFQ=')}@wg.example:51820'
          '?publickey=${Uri.encodeComponent('J+9W9kaQM2IyY4bLyEpwCDr/edQdA1GbbhrHjRKIuic=')}&address=10.0.0.2%2F32#wireguard',
    ];
    final fragmentChain = {
      'outbounds': [
        {
          ...legacy[0],
          'tag': 'proxy',
          'streamSettings': {
            'security': 'tls',
            'tlsSettings': {'serverName': 'l.example'},
            'sockopt': {'dialerProxy': 'fragment'},
          },
        },
        {
          'tag': 'fragment',
          'protocol': 'freedom',
          'settings': {
            'fragment': {'packets': 'tlshello', 'length': '100-200', 'interval': '10-20'}
          },
        },
        {'tag': 'direct', 'protocol': 'freedom'},
      ],
    };
    final nodes = [
      for (final link in links) ProxyLink.parse(link),
      Node()
        ..proto = ProxyProtocol.http
        ..name = 'http'
        ..address = 'p.example'
        ..port = 8080
        ..username = 'u'
        ..password = 'p',
      for (final o in legacy) CustomConfig.nodesFromJson(o).single..name = 'legacy ${o['protocol']}',
      CustomConfig.nodesFromJson(fragmentChain).single..name = 'legacy config with a fragment chain',
    ];
    final chain = ProxyChain()
      ..name = 'chain'
      ..hops = [nodes[0].id, nodes[5].id];
    final groups = [
      for (final strategy in ProxyChain.strategies)
        ProxyChain()
          ..name = strategy
          ..strategy = strategy
          ..hops = [nodes[0].id, nodes[1].id, nodes[5].id],
    ];
    final builder = XrayConfigBuilder(AppStore()
      ..nodes = nodes
      ..chains = [chain, ...groups]
      ..routing.rules = [
        RoutingRule()
          ..name = 'to a group'
          ..domains = ['example.org']
          ..outbound = RuleOutbound.chain(groups.last.id)
      ]);
    final muxBuilder = XrayConfigBuilder(AppStore()
      ..nodes = nodes
      ..settings.mux.enabled = true);
    final latency = builder.buildLatencyTest([for (var i = 0; i < nodes.length; i++) (Target.node(nodes[i].id), 41000 + i)]);
    expect(latency.failures, isEmpty);
    final first = Target.node(nodes[0].id);
    final configs = [
      for (final n in nodes) (n.name, builder.buildMain(Target.node(n.id))),
      for (final n in nodes) ('${n.name} with Mux', muxBuilder.buildMain(Target.node(n.id))),
      ('chain', builder.buildMain(Target.chain(chain.id))),
      for (final g in groups) ('${g.strategy} group', builder.buildMain(Target.chain(g.id))),
      ('group in TUN', builder.buildMain(Target.chain(groups.first.id), tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['1.1.1.1']))),
      ('group latency test', builder.buildLatencyTest([(Target.chain(groups.first.id), 42000)]).config),
      ('Android VPN', builder.buildMain(first, vpn: true)),
      ('iOS packet tunnel', builder.buildMain(first, packetTunnel: true)),
      (
        'config template',
        XrayConfigBuilder(AppStore()
              ..nodes = nodes
              ..settings.configTemplate = jsonEncode({
                'outbounds': [
                  {'tag': 'extra', 'protocol': 'freedom'}
                ],
                'routing': {
                  'rules': [
                    {
                      'type': 'field',
                      'domain': ['domain:example.net'],
                      'outboundTag': 'extra'
                    }
                  ]
                },
                'dns': {
                  'servers': ['1.1.1.1']
                },
              }))
            .buildMain(first)
      ),
      ('Android VPN on Unix sockets', builder.buildMain(first, vpn: true, socketDir: Directory.systemTemp.path)),
      ('TUN', builder.buildMain(first, tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['1.1.1.1'], directPort: 40001))),
      ('Auto balancer', builder.buildMain(const Target.auto())),
      ('Auto single node', XrayConfigBuilder(AppStore()..nodes = [nodes.first]).buildMain(const Target.auto())),
      ('Hot-swap API config', builder.buildMain(first, apiPort: 19999, proxyOutboundTag: 'proxy-g1')),
      ('Persistent test base', builder.buildPersistentTestBase(const [43000, 43001], apiPort: 19998)),
      ('latency test', latency.config),
      ('Windows TUN', XrayTun.config(socksPort: 40000, mtu: 1500, logLevel: 'warning', apps: ['C:/Apps/Telegram.exe'])),
      for (final block in ['all', 'allexceptlan'])
        ('Windows kill switch ($block)',
            XrayTun.config(socksPort: 40000, mtu: 1500, logLevel: 'warning', apps: const [], block: block)),
      ('Windows full TUN', XrayTun.config(socksPort: 40000, mtu: 1500, logLevel: 'warning', apps: const [])),
      (
        'Linux full TUN',
        XrayTun.config(socksPort: 40000, mtu: 1500, logLevel: 'warning', apps: const [], windows: false)
      ),
    ];
    final file = File('${Directory.systemTemp.createTempSync('noxray-core').path}/config.json');
    for (final (name, config) in configs) {
      file.writeAsStringSync(jsonEncode(config));
      final run = Process.runSync(core.path, ['run', '-test', '-c', file.path],
          environment: {'XRAY_LOCATION_ASSET': core.parent.path});
      expect(run.exitCode, 0, reason: '$name: ${run.stdout}${run.stderr}');
    }
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');

  test('macOS helper version matches MacHelper and uses flat SOCKS config', () {
    final helperFile = File('../Sources/NoXrayHelper/main.swift');
    if (!helperFile.existsSync()) return;
    final src = helperFile.readAsStringSync();
    final verMatch = RegExp(r'let helperVersion = "([^"]+)"').firstMatch(src);
    expect(verMatch, isNotNull);
    expect(verMatch!.group(1), MacHelper.bundledVersion);

    final swiftService = File('../Sources/NoXray/Services/PrivilegedHelper.swift');
    if (swiftService.existsSync()) {
      expect(swiftService.readAsStringSync(), contains('bundledVersion = "${MacHelper.bundledVersion}"'));
    }

    final start = src.indexOf('func tunConfig(');
    expect(start, greaterThanOrEqualTo(0));
    final end = src.indexOf('return try? JSONSerialization', start);
    expect(end, greaterThan(start));
    final body = src.substring(start, end);
    expect(body, contains('"address": "127.0.0.1"'));
    expect(body, contains('"port": socksPort'));
    expect(body, contains('"sniffing"'));
    expect(body, contains('"ipsExcluded"'));
    expect(body, contains('"domainsExcluded"'));
    expect(src, contains('--gateway'));
    expect(src, contains('--dns-address'));
    expect(body, isNot(contains('"servers"')));
  });

  test('flat socks outbound dials without panicking in the bundled core', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final inPort = probe.port;
    await probe.close();

    final tmpDir = Directory.systemTemp.createTempSync('noxray-socks-');
    Process? proc;
    Socket? client;
    Socket? peer;
    try {
      final tunCfg = XrayTun.config(socksPort: server.port, mtu: 1500, logLevel: 'warning', apps: const []);
      final socksOutbound = (tunCfg['outbounds'] as List).first;
      final cfgFile = File('${tmpDir.path}/config.json')
        ..writeAsStringSync(jsonEncode({
          'log': {'loglevel': 'warning', 'access': 'none'},
          'inbounds': [
            {
              'tag': 'in',
              'listen': '127.0.0.1',
              'port': inPort,
              'protocol': 'dokodemo-door',
              'settings': {'address': '1.1.1.1', 'port': 443, 'network': 'tcp'},
            },
          ],
          'outbounds': [socksOutbound],
        }));

      proc = await Process.start(core.path, ['run', '-c', cfgFile.path],
          environment: {'XRAY_LOCATION_ASSET': core.parent.path});
      final output = StringBuffer();
      proc.stdout.transform(utf8.decoder).listen(output.write);
      proc.stderr.transform(utf8.decoder).listen(output.write);
      var exited = false;
      proc.exitCode.then((_) => exited = true);

      final nextConn = server.first.timeout(const Duration(seconds: 5));
      for (var i = 0; i < 30 && !exited; i++) {
        try {
          client = await Socket.connect(InternetAddress.loopbackIPv4, inPort);
          break;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
      expect(exited, isFalse, reason: 'xray exited early: $output');
      expect(client, isNotNull, reason: 'xray did not bind port $inPort: $output');

      client!.add(const [0x00]);
      await client.flush();

      peer = await nextConn;
      final greeting = <int>[];
      await for (final chunk in peer.timeout(const Duration(seconds: 5))) {
        greeting.addAll(chunk);
        if (greeting.length >= 3) break;
      }
      expect(greeting.take(3).toList(), [0x05, 0x01, 0x00]);
      expect(exited, isFalse, reason: 'xray exited after dial: $output');
    } finally {
      await client?.close();
      await peer?.close();
      await server.close();
      if (proc != null) {
        proc.kill();
        await proc.exitCode;
      }
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');

  test('only REALITY over TCP keeps connections ready, outside groups and delay tests', () {
    Node vless(String query) => ProxyLink.parse('vless://$uuid@v.example:443?sni=s.example&pbk=K&$query');
    final reality = vless('security=reality&type=tcp');
    final group = ProxyChain()
      ..hops = [reality.id, vless('security=reality&type=tcp').id]
      ..strategy = 'leastPing';
    final panel = CustomConfig.nodesFromJson({
      'outbounds': [
        {
          'tag': 'proxy',
          'protocol': 'vless',
          'settings': legacy.first['settings'],
          'streamSettings': {'network': 'raw', 'security': 'reality', 'realitySettings': <String, dynamic>{}},
        }
      ]
    }).single;
    final others = [vless('security=reality&type=xhttp'), vless('security=tls&type=tcp')];
    final store = AppStore()
      ..nodes = [reality, panel, ...others]
      ..chains = [group];
    store.nodes.add(vless('security=reality&type=tcp')..id = group.hops.last);
    final builder = XrayConfigBuilder(store);
    List<Object?> ready(Json config) => [
          for (final o in config['outbounds'] as List)
            if ('${o['protocol']}' == 'vless') (o['settings'] as Map)['testpre']
        ];
    for (final node in [reality, panel]) {
      expect(ready(builder.buildMain(Target.node(node.id))), [8]);
    }
    for (final node in others) {
      expect(ready(builder.buildMain(Target.node(node.id))), [null]);
    }
    expect(ready(builder.buildMain(Target.chain(group.id))), [null, null]);
    expect(ready(builder.buildLatencyTest([(Target.node(reality.id), 42000)]).config), [null]);
  });

  test('in TUN mode the direct inbound skips the proxy and needs its password', () async {
    final target = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    target.listen((request) => (request.response..write('direct')).close());
    final ports = await Net.freePorts(5, udp: true);
    // Nothing listens on the proxy's port and the LAN isn't bypassed: only a direct request gets through.
    final node = ProxyLink.parse('trojan://p@127.0.0.1:${ports[0]}?security=none#dead');
    final store = AppStore()
      ..nodes = [node]
      ..routing.mode = RoutingMode.global
      ..routing.bypassLAN = false
      ..settings.inbound.socksPort = ports[1]
      ..settings.inbound.httpPort = ports[2];
    final config = XrayConfigBuilder(store).buildMain(Target.node(node.id),
        tun: TunContext(
            inboundPort: ports[3], bindInterface: null, bootstrapDNS: const ['1.1.1.1'], directPort: ports[4]));
    final dir = Directory.systemTemp.createTempSync('noxray-direct-');
    final file = File('${dir.path}/config.json')..writeAsStringSync(jsonEncode(config));
    final xray = await Process.start(core.path, ['run', '-c', file.path],
        environment: {'XRAY_LOCATION_ASSET': core.parent.path});
    unawaited(xray.stdout.drain<void>());
    unawaited(xray.stderr.drain<void>());
    final url = Uri.parse('http://127.0.0.1:${target.port}/');
    const wait = Duration(seconds: 5);
    final password = localProxyPassword;
    try {
      for (var i = 0; i < 50 && !await Net.isPortOpen(ports[4]); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(utf8.decode((await httpGet(url, proxyPort: ports[4], timeout: wait)).body), 'direct');
      final proxied = await httpGet(url, proxyPort: ports[2], timeout: wait).then((r) => r.ok, onError: (_) => false);
      expect(proxied, isFalse);
      localProxyPassword = 'wrong';
      final open = await httpGet(url, proxyPort: ports[4], timeout: wait).then((r) => r.ok, onError: (_) => false);
      expect(open, isFalse);
    } finally {
      localProxyPassword = password;
      xray.kill();
      await xray.exitCode;
      await target.close(force: true);
      dir.deleteSync(recursive: true);
    }
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');

  test('Tailscale: an imported id stays in its folder, and only web links are opened', () {
    expect(TailscaleStatus.folder('/base', '../../Documents'), '/base/device-______Documents');
    expect(TailscaleStatus.folder('/base', ''), '/base/device-');
    final base = Directory.systemTemp.createTempSync('noxray-tailscale');
    addTearDown(() => base.deleteSync(recursive: true));
    final node = Node();
    for (final (link, opened) in [('https://login.tailscale.com/a/1', 'https://login.tailscale.com/a/1'), ('file:///etc/passwd', '')]) {
      TailscaleStatus.file(base.path, node)
        ..createSync(recursive: true)
        ..writeAsStringSync('{"state":"sign-in","url":"$link"}');
      expect(TailscaleStatus.read(base.path, node).url, opened);
    }
  });

  test('Tailscale: devices are reachable with any server once signed in, in configs the core takes', () async {
    final base = Directory.systemTemp.createTempSync('noxray-tailscale');
    addTearDown(() => base.deleteSync(recursive: true));
    final vless = Node()
      ..id = 'aaaa1111'
      ..address = 'example.com'
      ..uuid = '00000000-0000-0000-0000-000000000001';
    final tailscale = Node()
      ..id = 'bbbb2222'
      ..proto = ProxyProtocol.tailscale
      ..address = 'home'
      ..controlURL = 'https://headscale.example.org';
    final store = AppStore()
      ..nodes = [vless, tailscale]
      ..chains = [ProxyChain()..id = 'chain'..hops = ['aaaa1111', 'bbbb2222']];
    const tunContext = TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['8.8.8.8']);
    Json build(Target target, {TunContext? tun}) =>
        XrayConfigBuilder(store, tailscaleDir: base.path).buildMain(target, tun: tun);
    List<Map> rulesOf(Json config) => (at(config, ['routing', 'rules']) as List).cast<Map>();

    // Not signed in: it can't carry anything yet, and the other servers work without it.
    expect(() => build(const Target.node('bbbb2222')), throwsA(isA<ConfigBuildError>()));
    expect((build(const Target.node('aaaa1111'))['outbounds'] as List).map((o) => o['protocol']), isNot(contains('tailscale')));

    TailscaleStatus.file(base.path, tailscale)
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('{"state":"signed-in"}');
    expect(XrayConfigBuilder(store).autoCandidates(), [vless]);

    // At the end of a chain it connects only through the servers before it, also while another server is
    // selected: around them, the network would see the Tailscale server the chain hides.
    List<Map> devices(Json config) =>
        (config['outbounds'] as List).cast<Map>().where((o) => o['protocol'] == 'tailscale').toList();
    final chained = build(const Target.chain('chain'), tun: tunContext);
    expect(devices(chained).single['tag'], 'proxy');
    expect(devices(chained).single['streamSettings'], {'sockopt': {'dialerProxy': 'proxy-hop1'}});
    final besideChain = build(const Target.node('aaaa1111'), tun: tunContext);
    expect(devices(besideChain).single['streamSettings'], {'sockopt': {'dialerProxy': 'tailnet-hop1'}});
    expect((besideChain['outbounds'] as List).map((o) => o['tag']), containsAll(['proxy', 'tailnet-hop1', 'tailnet']));
    // One device can't run twice: a rule for it alone is skipped.
    store.routing.rules.add(RoutingRule()..domains = ['example.net']..outbound = const RuleOutbound.node('bbbb2222'));
    expect(devices(build(const Target.chain('chain'))), hasLength(1));
    store.routing.rules.removeLast();
    store.chains.single.hops = ['bbbb2222', 'aaaa1111'];
    expect(() => build(const Target.chain('chain')), throwsA(isA<ConfigBuildError>()));
    store.chains.single
      ..hops = ['aaaa1111', 'bbbb2222']
      ..strategy = ProxyChain.strategies.first;
    expect(() => build(const Target.chain('chain')), throwsA(isA<ConfigBuildError>()));
    store.chains.clear();

    final beside = build(const Target.node('aaaa1111'), tun: tunContext);
    expect((beside['outbounds'] as List).where((o) => o['protocol'] == 'tailscale').single, {
      'tag': 'tailnet',
      'protocol': 'tailscale',
      'settings': {
        'stateDir': '${base.path}/device-bbbb2222',
        'hostname': 'noxray',
        'controlUrl': 'https://headscale.example.org',
        'exitNode': 'home',
      },
    });
    final rules = rulesOf(beside);
    int ruleFor(String ip) => rules.indexWhere((r) => (r['ip'] as List?)?.contains(ip) ?? false);
    expect(rules[ruleFor('100.64.0.0/10')]['outboundTag'], 'tailnet');
    expect(ruleFor('100.64.0.0/10'), lessThan(ruleFor('192.168.0.0/16')));
    final servers = (at(beside, ['dns', 'servers']) as List).whereType<Map>();
    expect(servers.singleWhere((s) => s['address'] == '100.100.100.100')['domains'], ['domain:ts.net']);
    expect(servers.firstWhere((s) => s['address'] == '8.8.8.8')['domains'],
        containsAll(['domain:tailscale.com', 'full:headscale.example.org']),
        reason: 'Tailscale must not look up its servers through itself');

    // As the selected server it runs once, for the internet and the devices.
    final selected = build(const Target.node('bbbb2222'), tun: tunContext);
    expect((selected['outbounds'] as List).where((o) => o['protocol'] == 'tailscale').single['tag'], 'proxy');
    expect(rulesOf(selected).firstWhere((r) => (r['ip'] as List?)?.contains('100.64.0.0/10') ?? false)['outboundTag'], 'proxy');

    if (!core.existsSync()) return;
    for (final config in [beside, selected, chained, besideChain, build(const Target.node('aaaa1111'))]) {
      final file = File('${base.path}/config.json')..writeAsStringSync(jsonEncode(config));
      final run = await Process.run(core.path, ['run', '-test', '-c', file.path],
          environment: {'XRAY_LOCATION_ASSET': core.parent.path});
      expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
    }
  });

  test('split DNS looks up everything routed direct with the direct resolver only, in rule order', () {
    final node = Node()
      ..id = 'aaaa1111'
      ..proto = ProxyProtocol.vless
      ..address = 'example.com'
      ..port = 443
      ..uuid = '00000000-0000-0000-0000-000000000001';
    RoutingRule rule(String domain, RuleOutbound outbound) => RoutingRule()
      ..domains = [domain]
      ..outbound = outbound;
    final store = AppStore()
      ..nodes = [node]
      ..routing.mode = RoutingMode.rule
      ..routing.bypassIran = false
      ..routing.bypassLAN = false
      ..routing.rules = [
        rule('a.shop.com', RuleOutbound.direct),
        rule('ads.com', RuleOutbound.block),
        rule('shop.com', RuleOutbound.proxy),
        rule('bank.com', RuleOutbound.direct),
        rule('late.com', RuleOutbound.proxy),
      ]
      ..settings.dns.directServer = 'https://dns.example.ir/dns-query';
    List<Map> split({TunContext? tun}) =>
        (at(XrayConfigBuilder(store).buildMain(Target.node(node.id), tun: tun), ['dns', 'servers']) as List)
            .whereType<Map>()
            .where((s) => s['domains'] != null)
            .toList();
    Map direct(List<String> domains) => {
          'address': 'https://dns.example.ir/dns-query',
          'domains': domains,
          'skipFallback': true,
          'finalQuery': true,
          'tag': XrayConfigBuilder.dnsDirectTag,
        };

    final servers = split();
    expect(servers, hasLength(3), reason: 'a trailing proxied group needs no entry of its own');
    expect(servers[0], direct(['domain:a.shop.com']));
    expect(servers[1]['domains'], ['domain:shop.com']);
    expect(servers[1]['tag'], XrayConfigBuilder.dnsRemoteTag);
    expect(servers[2], direct(['domain:bank.com']));

    // In TUN mode the direct resolver's own name must come from the bootstrap DNS, or it waits on itself.
    final tun = split(tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['8.8.8.8']));
    expect(tun.first['address'], '8.8.8.8');
    expect(tun.first['domains'], ['full:example.com', 'full:dns.example.ir']);

    store.routing.mode = RoutingMode.global;
    expect(split(), isEmpty);
    store.routing.bypassLAN = true;
    expect(split().single, direct(['full:localhost', 'domain:local', 'domain:lan']));
  });

  test('TUN bootstrap never falls back through the proxy or the system resolver', () {
    final node = ProxyLink.parse('trojan://p@edge.test:443#test');
    final store = AppStore()
      ..nodes = [node]
      ..settings.killSwitch.enabled = true
      ..settings.killSwitch.allowDNS = false
      ..settings.dns.remoteServer = 'https+local+one://resolver.test/dns-query'
      ..settings.dns.directServer = 'tcp+local://lan.test:5353'
      ..routing.rules = [RoutingRule()..domains = ['edge.test']..outbound = RuleOutbound.proxy];
    final target = Target.node(node.id);
    final builder = XrayConfigBuilder(store);
    for (final interface in ['en0', null]) {
      final tun = TunContext(inboundPort: 40000, bindInterface: interface, bootstrapDNS: const [
        '127.0.0.53', '198.18.0.2', '::ffff:c612:2', '::ffff:127.0.0.53', '::', 'bad::ip', 'fe80::1',
        '192.0.2.1', '192.0.2.1', '[2001:db8::1]', '2001:0db8:0::1',
      ]);
      final cfg = builder.buildMain(target, tun: tun);
      final servers = (cfg['dns']['servers'] as List).cast<Map>();
      expect(servers.first['address'], 'https+one://resolver.test/dns-query');
      expect(servers[1]['address'], '192.0.2.1');
      expect(servers[1]['finalQuery'], isNot(true));
      expect(servers[2]['address'], '2001:db8::1');
      expect(servers[2]['finalQuery'], isTrue);
      for (final server in servers.skip(1).take(2)) {
        expect(server['domains'], containsAll(['full:edge.test', 'full:resolver.test', 'full:lan.test']));
        expect(server['skipFallback'], isTrue);
        expect(server['tag'], XrayConfigBuilder.dnsDirectTag);
      }
      for (final outbounds in [
        cfg['outbounds'] as List,
        builder.buildLatencyTest([(target, 40001)], tun: tun).config['outbounds'] as List,
        builder.buildPersistentTestBase([40001], apiPort: 40002, tun: tun)['outbounds'] as List,
        builder.buildPersistentTestBatch([(target, 0)], prefix: 'test', tun: tun).outbounds,
      ]) {
        for (final outbound in outbounds.where((o) => o['tag'] != 'block' && o['protocol'] != 'dns')) {
          expect(at(outbound, ['streamSettings', 'sockopt', 'domainStrategy']), 'ForceIP');
          expect(at(outbound, ['streamSettings', 'sockopt', 'interface']), interface);
        }
      }
    }
  });

  test('TUN templates keep DNS capture and bootstrap ahead of catch-all rules', () {
    final node = ProxyLink.parse('trojan://p@edge.test:443#test');
    final store = AppStore()
      ..nodes = [node]
      ..settings.dns.hosts = 'edge.test alias.test'
      ..settings.configTemplate = jsonEncode({
        'dns': {'servers': ['https://resolver.test/dns-query']},
        'outbounds': [
          {'tag': 'extra', 'protocol': 'socks', 'settings': {'address': 'extra.test', 'port': 1080}},
        ],
        'routing': {
          'rules': [
            {'network': 'tcp,udp', 'outboundTag': 'extra'},
          ],
        },
      });
    final builder = XrayConfigBuilder(store);
    const tun = TunContext(inboundPort: 40000, bindInterface: null, bootstrapDNS: ['192.0.2.1']);
    final config = builder.buildMain(Target.node(node.id), tun: tun);
    expect(at(config, ['dns', 'servers', 1, 'domains']),
        containsAll(['full:edge.test', 'full:alias.test', 'full:resolver.test', 'full:extra.test']));
    final rules = config['routing']['rules'] as List;
    expect(rules.first['outboundTag'], 'dns-out');
    expect(rules.indexWhere((r) => r['outboundTag'] == 'extra'),
        greaterThan(rules.indexWhere((r) => r['outboundTag'] == 'direct')));
  });

  test('TUN and Android respect DNS strategy and direct domain rules without Iran bypass', () {
    final node = ProxyLink.parse('trojan://p@192.0.2.7:443#test');
    final store = AppStore()
      ..nodes = [node]
      ..settings.dns.queryStrategy = 'UseIP'
      ..settings.dns.directServer = '192.0.2.10'
      ..settings.dns.remoteServer = 'udp://198.18.0.2:53'
      ..routing.bypassIran = false
      ..routing.rules = [
        RoutingRule()..domains = ['work.test']..outbound = RuleOutbound.direct,
        RoutingRule()..domains = ['conditional.test']..ports = '443'..outbound = RuleOutbound.direct,
      ];
    const tun = TunContext(inboundPort: 40000, bindInterface: null, bootstrapDNS: []);
    for (final vpn in [true, false]) {
      final cfg = XrayConfigBuilder(store).buildMain(Target.node(node.id), tun: vpn ? null : tun, vpn: vpn);
      final dns = cfg['dns'];
      expect(dns['queryStrategy'], 'UseIP');
      expect(dns['servers'].first['address'], 'https://1.1.1.1/dns-query');
      final direct = (dns['servers'] as List).where((s) => s['address'] == '192.0.2.10');
      final domains = direct.expand((s) => s['domains'] as List);
      expect(domains, containsAll(['domain:work.test', 'domain:lan']));
      expect(domains, isNot(contains('domain:conditional.test')));
    }
  });

  test('Forward DNS uses names for routing and temporary addresses only in full capture', () {
    final node = ProxyLink.parse('trojan://p@edge.test:443#test');
    final store = AppStore()
      ..nodes = [node]
      ..settings.dns.remoteServer = 'https://unused.test/dns-query'
      ..settings.dns.directServer = '192.0.2.10'
      ..routing.domainStrategy = 'IPOnDemand'
      ..routing.rules = [
        RoutingRule()..domains = ['proxy.lan']..outbound = RuleOutbound.proxy,
        RoutingRule()..domains = ['work.test']..outbound = RuleOutbound.direct,
      ];
    final target = Target.node(node.id);
    final builder = XrayConfigBuilder(store);
    const tun = TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['192.0.2.1']);
    expect(DNSSettings.fromJson({}).forwardToProxy, isFalse);
    expect(builder.buildMain(target, tun: tun), isNot(contains('fakeDns')));
    store.settings.dns.forwardToProxy = true;
    expect(DNSSettings.fromJson(store.settings.dns.toJson()).forwardToProxy, isTrue);
    final manual = builder.buildMain(target);
    expect(manual['routing']['domainStrategy'], 'AsIs');
    expect(manual, isNot(contains('fakeDns')));
    for (final cfg in [builder.buildMain(target, tun: tun), builder.buildMain(target, vpn: true)]) {
      expect(cfg['routing']['domainStrategy'], 'AsIs');
      expect(cfg['routing']['rules'].last['network'], 'tcp,udp');
      final inbound = (cfg['inbounds'] as List).singleWhere((i) => i['tag'] == 'tun-in');
      expect(inbound['sniffing']['destOverride'], contains('fakedns'));
      final servers = (cfg['dns']['servers'] as List).cast<Map>();
      expect(servers.first['address'], 'fakedns');
      expect(jsonEncode(servers), isNot(contains('unused.test')));
      Map matching(String domain) => servers.firstWhere((s) => s['domains']?.contains(domain) == true);
      expect(matching('domain:proxy.lan')['address'], 'fakedns');
      expect(matching('domain:work.test')['address'], '192.0.2.10');
      if (inbound['protocol'] == 'socks') {
        expect(matching('full:edge.test')['address'], '192.0.2.1');
        expect(jsonEncode(servers), isNot(contains('full:fakedns')));
      }
    }
    store.settings.configTemplate = '{"dns":{"enableParallelQuery":true}}';
    expect(() => builder.buildMain(target, tun: tun), throwsA(isA<ConfigBuildError>()));
    store.settings.configTemplate = '';
    store.settings.tun.apps = ['Example'];
    expect(builder.buildMain(target, tun: tun), isNot(contains('fakeDns')));
    store.settings.tun.enabled = true;
    expect(builder.buildMain(target, tun: tun), contains('fakeDns'));
    store.routing.mode = RoutingMode.direct;
    expect(builder.buildMain(target, tun: tun), isNot(contains('fakeDns')));
  });

  const wait = Duration(seconds: 4);
  final loopback = InternetAddress.loopbackIPv4;

  Future<void> startCore(Json config, int port) async {
    final dir = Directory.systemTemp.createTempSync('noxray-tun-dns-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/config.json')..writeAsStringSync(jsonEncode(config));
    final xray = await Process.start(core.path, ['run', '-c', file.path]);
    final log = StringBuffer();
    xray.stdout.transform(utf8.decoder).listen(log.write);
    xray.stderr.transform(utf8.decoder).listen(log.write);
    addTearDown(() async {
      xray.kill();
      await xray.exitCode;
    });
    expect(await Net.waitForPort(port, wait), isTrue, reason: log.toString());
  }

  Future<void> startTunProbe(Json config, List<int> ports) async {
    // Replace only the privileged adapter with a local port, keeping the real SOCKS hop.
    final frontend = XrayTun.config(socksPort: ports[2], mtu: 1500, logLevel: 'warning', apps: const []);
    (config['outbounds'] as List).add(frontend['outbounds'].first);
    (config['inbounds'] as List).add({
      'tag': 'probe', 'listen': '127.0.0.1', 'port': ports[3], 'protocol': 'dokodemo-door',
      'settings': {'address': XrayConfigBuilder.tunDNSAddress, 'port': 53, 'network': 'tcp,udp'},
    });
    (config['routing']['rules'] as List).insert(0, {'inboundTag': ['probe'], 'outboundTag': 'noxray'});
    await startCore(config, ports[3]);
  }

  final query = [0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 3, ...ascii.encode('one'), 4, ...ascii.encode('test'), 0, 0, 1, 0, 1];
  Future<Uint8List> lookup(int port, {bool ipv6 = false}) async {
    final udp = await RawDatagramSocket.bind(loopback, 0);
    addTearDown(udp.close);
    udp.send(ipv6 ? ([...query]..[query.length - 3] = 28) : query, loopback, port);
    final reply = await udp.where((e) => e == RawSocketEvent.read).map((_) => udp.receive()!.data).first.timeout(wait);
    expect(reply.take(2), query.take(2));
    return reply;
  }

  test('Only the upstream Xray resolves the hostname recovered from a TUN DNS answer', () async {
    final localDNS = await RawDatagramSocket.bind(loopback, 0);
    addTearDown(localDNS.close);
    var queried = false;
    localDNS.listen((_) {
      if (localDNS.receive() != null) queried = true;
    });
    final target = await ServerSocket.bind(loopback, 0);
    addTearDown(target.close);
    target.listen((socket) => socket.listen(socket.add, onDone: socket.close));
    final ports = await Net.freePorts(5, udp: true);
    // Only the upstream has the record. Block anything that arrives as an IP.
    await startCore({
      'dns': {'hosts': {'one.test': '127.0.0.1'}, 'servers': ['127.0.0.1']},
      'inbounds': [
        {
          'listen': '127.0.0.1', 'port': ports[4], 'protocol': 'vless',
          'settings': {'decryption': 'none', 'users': [{'id': uuid}]},
        },
      ],
      'outbounds': [
        {'tag': 'deny', 'protocol': 'blackhole'},
        {
          'tag': 'allow', 'protocol': 'freedom',
          'settings': {
            'firewall': [
              {'action': 'allow', 'ip': ['127.0.0.1'], 'port': target.port},
            ],
          },
          'streamSettings': {'sockopt': {'domainStrategy': 'ForceIP'}},
        },
      ],
      'routing': {'rules': [{'domain': ['full:one.test'], 'outboundTag': 'allow'}]},
    }, ports[4]);
    final node = ProxyLink.parse('vless://$uuid@127.0.0.1:${ports[4]}?security=none#test');
    final store = AppStore()
      ..nodes = [node]
      ..settings.inbound.socksPort = ports[0]
      ..settings.inbound.httpPort = ports[1]
      ..settings.dns.forwardToProxy = true
      ..settings.dns.queryStrategy = 'UseIP'
      ..settings.dns.remoteServer = 'udp://127.0.0.1:${localDNS.port}'
      ..settings.dns.directServer = 'udp://127.0.0.1:${localDNS.port}';
    final cfg = XrayConfigBuilder(store).buildMain(Target.node(node.id),
        tun: TunContext(inboundPort: ports[2], bindInterface: null, bootstrapDNS: const ['192.0.2.1']));
    await startTunProbe(cfg, ports);
    for (final ipv6 in [false, true]) {
      final response = await lookup(ports[3], ipv6: ipv6);
      final ip = response.sublist(response.length - (ipv6 ? 16 : 4));
      expect(ip.take(2), ipv6 ? [0xfd, 0] : [198, 19]);
      // SOCKS5 to the temporary IP, with no HTTP host or TLS name to sniff.
      final socket = await Socket.connect(loopback, ports[2]);
      addTearDown(socket.destroy);
      final payload = ascii.encode('upstream');
      socket.add([5, 1, 0, 5, 1, 0, ipv6 ? 4 : 1, ...ip, target.port >> 8, target.port & 255, ...payload]);
      final echo = await socket.expand((chunk) => chunk).take(12 + payload.length).toList().timeout(wait);
      expect(echo.skip(12), payload);
    }
    expect(queried, isFalse);
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');

  for (final mode in [RoutingMode.direct, RoutingMode.rule]) {
    test('TUN uses direct DNS over UDP and TCP via SOCKS in ${mode.name} mode', () async {
      final resolver = await RawDatagramSocket.bind(loopback, 0);
      addTearDown(resolver.close);
      resolver.listen((event) {
        final packet = resolver.receive();
        if (packet == null) return;
        final question = packet.data;
        resolver.send([
          ...question.take(2), 0x81, 0x80, 0, 1, 0, 1, 0, 0, 0, 0,
          ...question.sublist(12, 26), 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 192, 0, 2, 7,
        ], packet.address, packet.port);
      });
      expect(await Net.udpPortAvailable(resolver.port), isFalse);
      final ports = await Net.freePorts(4, udp: true);
      final node = ProxyLink.parse('trojan://p@127.0.0.1:443#test');
      final store = AppStore()
        ..nodes = [node]
        ..settings.inbound.socksPort = ports[0]
        ..settings.inbound.httpPort = ports[1]
        ..settings.dns.remoteServer = 'tcp://127.0.0.1:1'
        ..settings.dns.directServer = 'udp+local://127.0.0.1:${resolver.port}'
        ..settings.dns.forwardToProxy = mode == RoutingMode.rule
        ..routing.rules = [RoutingRule()..domains = ['one.test']]
        ..routing.mode = mode;
      final config = XrayConfigBuilder(store).buildMain(Target.node(node.id),
          tun: TunContext(inboundPort: ports[2], bindInterface: null, bootstrapDNS: const ['192.0.2.1']));
      await startTunProbe(config, ports);
      final reply = await lookup(ports[3]);
      expect(reply.skip(reply.length - 4), [192, 0, 2, 7]);
      final tcp = await Socket.connect(loopback, ports[3]);
      addTearDown(tcp.destroy);
      tcp.add([0, query.length, ...query]);
      final answer = await tcp.expand((bytes) => bytes).take(reply.length + 2).toList().timeout(wait);
      expect(answer.take(4), [0, reply.length, 0x12, 0x34]);
      expect(answer.skip(answer.length - 4), [192, 0, 2, 7]);
    }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');
  }

  test('TUN DNS uses tag-based routing, strips +local://, and orders proxied domains before bypassIran', () {
    final node = Node()
      ..name = 'edge'
      ..proto = ProxyProtocol.vless
      ..address = 'example.com'
      ..port = 443
      ..uuid = '00000000-0000-0000-0000-000000000001';
    final store = AppStore()
      ..nodes = [node]
      ..routing.mode = RoutingMode.rule
      ..routing.bypassIran = true
      ..routing.rules = [
        RoutingRule()
          ..name = 'proxy-ir'
          ..domains = ['claude.ir', 'full:sanjesh.ir']
          ..outbound = RuleOutbound.proxy,
        RoutingRule()
          ..name = 'disabled-ir'
          ..enabled = false
          ..domains = ['disabled.ir']
          ..outbound = RuleOutbound.proxy,
        RoutingRule()
          ..name = 'direct-ir'
          ..domains = ['bank.ir']
          ..outbound = RuleOutbound.direct,
      ]
      ..settings.dns.remoteServer = 'https+local://8.8.8.8/dns-query'
      ..settings.dns.directServer = 'udp+local://8.8.8.8';

    final cfg = XrayConfigBuilder(store).buildMain(
      Target.node(node.id),
      tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['8.8.8.8']),
    );
    final servers = at(cfg, ['dns', 'servers']) as List;
    expect(servers.first, {'address': 'https://8.8.8.8/dns-query', 'tag': XrayConfigBuilder.dnsRemoteTag});

    final bootstrapIdx = servers.indexWhere(
      (s) => s is Map && s['tag'] == XrayConfigBuilder.dnsDirectTag && (s['domains'] as List).contains('full:example.com'),
    );
    final proxiedIdx = servers.indexWhere((s) => s is Map && (s['domains'] as List?)?.contains('domain:claude.ir') == true);
    final iranIdx = servers.indexWhere((s) => s is Map && (s['domains'] as List?)?.contains('domain:ir') == true);
    expect(bootstrapIdx, greaterThan(0));
    expect(proxiedIdx, greaterThan(bootstrapIdx));
    expect(iranIdx, greaterThan(proxiedIdx));
    expect((servers[proxiedIdx] as Map)['tag'], XrayConfigBuilder.dnsRemoteTag);
    expect((servers[proxiedIdx] as Map)['domains'], ['domain:claude.ir', 'full:sanjesh.ir']);
    expect((servers[iranIdx] as Map)['tag'], XrayConfigBuilder.dnsDirectTag);

    final rules = at(cfg, ['routing', 'rules']) as List;
    expect(rules.first['outboundTag'], XrayConfigBuilder.dnsTag);
    expect(rules, contains(equals({'type': 'field', 'inboundTag': [XrayConfigBuilder.dnsDirectTag], 'outboundTag': XrayConfigBuilder.directTag})));
    expect(rules, contains(equals({'type': 'field', 'inboundTag': [XrayConfigBuilder.dnsRemoteTag], 'outboundTag': XrayConfigBuilder.proxyTag})));
    expect(rules.any((r) => r is Map && (r['ip'] as List?)?.contains('8.8.8.8') == true && r['port'] == '53'), isFalse);

    // Xray supports local-only DoQ. It treats quic:// as a literal UDP hostname.
    store.settings.dns.remoteServer = 'quic+local://dns.adguard.com';
    expect(
      () => XrayConfigBuilder(store).buildMain(Target.node(node.id),
          tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['1.1.1.1'])),
      throwsA(isA<ConfigBuildError>()),
    );

    if (core.existsSync()) {
      final dir = Directory.systemTemp.createTempSync('noxray-dns-test-');
      try {
        final f = File('${dir.path}/config.json')..writeAsStringSync(prettyJson(cfg));
        final run = Process.runSync(core.path, ['run', '-test', '-c', f.path],
            environment: {'XRAY_LOCATION_ASSET': core.parent.path});
        expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      } finally {
        dir.deleteSync(recursive: true);
      }
    }
  });

  test('MixedPort JSON round-trips and stays backwards-compatible when absent', () {
    final legacy = InboundSettings.fromJson({'socksPort': 10808, 'httpPort': 10809});
    expect(legacy.mixedPorts, isEmpty);
    expect(legacy.listeningPorts, [10808, 10809]);
    expect(legacy.toJson().containsKey('mixedPorts'), isFalse);

    final p1 = MixedPort()
      ..port = 10810
      ..listenAddress = '192.168.32.1'
      ..target = const Target.node('n1')
      ..enabled = true;
    final p2 = MixedPort()
      ..port = 10811
      ..target = const Target.chain('c1')
      ..enabled = false;
    final parsed = InboundSettings.fromJson(
      (InboundSettings()..mixedPorts = [p1, p2]).toJson(),
    );
    expect(parsed.mixedPorts.length, 2);
    expect(parsed.mixedPorts[0].id, p1.id);
    expect(parsed.mixedPorts[0].port, 10810);
    expect(parsed.mixedPorts[0].listenAddress, '192.168.32.1');
    expect(parsed.mixedPorts[0].target, const Target.node('n1'));
    expect(parsed.mixedPorts[0].enabled, isTrue);
    expect(parsed.mixedPorts[1].target, const Target.chain('c1'));
    expect(parsed.mixedPorts[1].enabled, isFalse);
    expect(parsed.listeningPorts, [10808, 10809, 10810]);
  });

  test('extra mixed ports emit isolated mixed inbounds, route overrides, TUN bindings, and group balancers', () {
    final mainNode = Node()
      ..id = 'aaaa1111-0000-0000-0000-000000000001'
      ..name = 'Main'
      ..proto = ProxyProtocol.vless
      ..address = 'main.example.com'
      ..port = 443
      ..uuid = '00000000-0000-0000-0000-000000000001';
    final extraNode = Node()
      ..id = 'bbbb2222-0000-0000-0000-000000000002'
      ..name = 'Extra'
      ..proto = ProxyProtocol.vless
      ..address = 'extra.example.com'
      ..port = 443
      ..uuid = '00000000-0000-0000-0000-000000000002';
    final groupNode = Node()
      ..id = 'cccc3333-0000-0000-0000-000000000003'
      ..name = 'GroupHop'
      ..proto = ProxyProtocol.trojan
      ..address = 'group.example.com'
      ..port = 443
      ..password = 'pw';
    final group = ProxyChain()
      ..id = 'dddd4444-0000-0000-0000-000000000004'
      ..name = 'Multi'
      ..strategy = 'leastPing'
      ..hops = [extraNode.id, groupNode.id];

    final store = AppStore()
      ..nodes = [mainNode, extraNode, groupNode]
      ..chains = [group]
      ..routing.mode = RoutingMode.direct
      ..settings.inbound.mixedPorts = [
        MixedPort()
          ..port = 10810
          ..listenAddress = '192.168.32.1'
          ..target = Target.node(extraNode.id),
        MixedPort()
          ..port = 10811
          ..target = Target.node(mainNode.id),
        MixedPort()
          ..port = 10812
          ..target = Target.chain(group.id),
        MixedPort()
          ..port = 10813
          ..target = Target.node(groupNode.id)
          ..enabled = false,
        MixedPort()
          ..port = 10814
          ..target = const Target.node(''),
      ];

    final builder = XrayConfigBuilder(store);
    final cfg = builder.buildMain(
      Target.node(mainNode.id),
      tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['1.1.1.1']),
    );
    expect(builder.warnings, anyElement(contains('Port 10814')));

    final inbounds = (cfg['inbounds'] as List).cast<Map>();
    for (final tag in [XrayConfigBuilder.socksInboundTag, XrayConfigBuilder.httpInboundTag]) {
      expect(inbounds.firstWhere((i) => i['tag'] == tag)['protocol'], 'mixed', reason: tag);
    }
    final mixed10 = inbounds.firstWhere((i) => i['tag'] == 'mixed-10810');
    expect(mixed10['protocol'], 'mixed');
    expect(mixed10['listen'], '192.168.32.1');
    expect(mixed10['port'], 10810);
    expect(mixed10['settings'], {'auth': 'noauth', 'udp': true});
    expect(inbounds.any((i) => i['tag'] == 'mixed-10811'), isTrue);
    expect(inbounds.any((i) => i['tag'] == 'mixed-10812'), isTrue);
    expect(inbounds.any((i) => i['port'] == 10813 || i['port'] == 10814), isFalse);

    final outbounds = (cfg['outbounds'] as List).cast<Map>();
    final portExtra = outbounds.firstWhere((o) => o['tag'] == 'port-bbbb2222');
    expect(at(portExtra, ['streamSettings', 'sockopt', 'interface']), 'en0');
    // Port 10811 points at the main target, so it reuses `proxy` rather than cloning it.
    expect(outbounds.any((o) => o['tag'] == 'port-aaaa1111'), isFalse);

    final servers = at(cfg, ['dns', 'servers']) as List;
    final bootDomains = (servers.whereType<Map>().firstWhere((s) => s['tag'] == 'dns-direct' && s['domains'] != null)['domains'] as List);
    expect(bootDomains, containsAll(['full:main.example.com', 'full:extra.example.com', 'full:group.example.com']));

    final rules = (cfg['routing']['rules'] as List).cast<Map>();
    expect(rules.first['outboundTag'], XrayConfigBuilder.dnsTag);
    final r10 = rules.firstWhere((r) => (r['inboundTag'] as List?)?.contains('mixed-10810') == true);
    expect(r10['outboundTag'], 'port-bbbb2222');
    final r11 = rules.firstWhere((r) => (r['inboundTag'] as List?)?.contains('mixed-10811') == true);
    expect(r11['outboundTag'], XrayConfigBuilder.proxyTag);
    final r12 = rules.firstWhere((r) => (r['inboundTag'] as List?)?.contains('mixed-10812') == true);
    expect(r12['balancerTag'], 'port-dddd4444');
    // Mixed port rules sit ahead of Direct mode's catch-all rule.
    final directCatchAll = rules.indexWhere((r) => r['network'] == 'tcp,udp' && r['outboundTag'] == 'direct');
    expect(rules.indexOf(r10), lessThan(directCatchAll));

    // Duplicate port check rejects overlaps with main or sibling enabled ports.
    store.settings.inbound.mixedPorts.add(MixedPort()
      ..port = 10808
      ..target = Target.node(extraNode.id));
    expect(() => XrayConfigBuilder(store).buildMain(Target.node(mainNode.id)), throwsA(isA<ConfigBuildError>()));

    store.settings.inbound.mixedPorts.removeLast();
    store.settings.inbound.mixedPorts.first.listenAddress = 'not-an-ip';
    expect(() => XrayConfigBuilder(store).buildMain(Target.node(mainNode.id)), throwsA(isA<ConfigBuildError>()));

    if (core.existsSync()) {
      final dir = Directory.systemTemp.createTempSync('noxray-mixed-test-');
      try {
        store.settings.inbound.mixedPorts.first.listenAddress = '';
        final validCfg = XrayConfigBuilder(store).buildMain(
          Target.node(mainNode.id),
          tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['1.1.1.1']),
        );
        final f = File('${dir.path}/config.json')..writeAsStringSync(prettyJson(validCfg));
        final run = Process.runSync(core.path, ['run', '-test', '-c', f.path],
            environment: {'XRAY_LOCATION_ASSET': core.parent.path});
        expect(run.exitCode, 0, reason: '${run.stdout}${run.stderr}');
      } finally {
        dir.deleteSync(recursive: true);
      }
    }
  });

  test('bundled core serves both SOCKS5 and HTTP CONNECT on a mixed inbound port', () async {
    final echo = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    echo.listen((client) {
      client.listen(client.add, onDone: client.close, onError: (_) => client.close());
    });
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final mixPort = probe.port;
    await probe.close();

    final tmpDir = Directory.systemTemp.createTempSync('noxray-live-mixed-');
    Process? proc;
    Socket? s5;
    Socket? httpSock;
    try {
      final cfgFile = File('${tmpDir.path}/config.json')
        ..writeAsStringSync(jsonEncode({
          'log': {'loglevel': 'warning', 'access': 'none'},
          'inbounds': [
            {
              'tag': 'mixed-test',
              'listen': '127.0.0.1',
              'port': mixPort,
              'protocol': 'mixed',
              'settings': {'auth': 'noauth', 'udp': true},
            },
          ],
          'outbounds': [
            {'tag': 'direct', 'protocol': 'freedom'},
          ],
          'routing': {
            'rules': [
              {
                'type': 'field',
                'inboundTag': ['mixed-test'],
                'outboundTag': 'direct',
              },
            ],
          },
        }));

      proc = await Process.start(core.path, ['run', '-c', cfgFile.path],
          environment: {'XRAY_LOCATION_ASSET': core.parent.path});
      final output = StringBuffer();
      proc.stdout.transform(utf8.decoder).listen(output.write);
      proc.stderr.transform(utf8.decoder).listen(output.write);
      var exited = false;
      proc.exitCode.then((_) => exited = true);

      for (var i = 0; i < 40 && !exited; i++) {
        try {
          s5 = await Socket.connect(InternetAddress.loopbackIPv4, mixPort);
          break;
        } on SocketException {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      }
      expect(exited, isFalse, reason: 'xray exited early: $output');
      expect(s5, isNotNull, reason: 'mixed port $mixPort never opened: $output');

      Future<List<int>> readUntil(StreamIterator<Uint8List> it, bool Function(List<int>) done) async {
        final buf = <int>[];
        while (!done(buf)) {
          expect(await it.moveNext().timeout(const Duration(seconds: 3)), isTrue);
          buf.addAll(it.current);
        }
        return buf;
      }

      // 1) SOCKS5 handshake + CONNECT to echo server
      final s5It = StreamIterator(s5!);
      s5.add(const [0x05, 0x01, 0x00]);
      await s5.flush();
      final authReply = await readUntil(s5It, (b) => b.length >= 2);
      expect(authReply.take(2).toList(), [0x05, 0x00]);

      s5.add([0x05, 0x01, 0x00, 0x01, 127, 0, 0, 1, (echo.port >> 8) & 0xff, echo.port & 0xff]);
      await s5.flush();
      final connectReply = await readUntil(s5It, (b) => b.length >= 10);
      expect(connectReply.take(2).toList(), [0x05, 0x00]);

      s5.add(utf8.encode('hello-socks'));
      await s5.flush();
      final socksEcho = await readUntil(s5It, (b) => utf8.decode(b, allowMalformed: true).contains('hello-socks'));
      expect(utf8.decode(socksEcho), contains('hello-socks'));
      await s5It.cancel();

      // 2) HTTP CONNECT on the exact same port
      httpSock = await Socket.connect(InternetAddress.loopbackIPv4, mixPort);
      final httpIt = StreamIterator(httpSock);
      httpSock.write('CONNECT 127.0.0.1:${echo.port} HTTP/1.1\r\nHost: 127.0.0.1:${echo.port}\r\n\r\n');
      await httpSock.flush();
      final httpHeaders = await readUntil(httpIt, (b) => utf8.decode(b, allowMalformed: true).contains('\r\n\r\n'));
      expect(utf8.decode(httpHeaders), contains('200'));

      httpSock.add(utf8.encode('hello-http'));
      await httpSock.flush();
      final httpEcho = await readUntil(httpIt, (b) => utf8.decode(b, allowMalformed: true).contains('hello-http'));
      expect(utf8.decode(httpEcho), contains('hello-http'));
      await httpIt.cancel();
    } finally {
      await s5?.close();
      await httpSock?.close();
      await echo.close();
      if (proc != null) {
        proc.kill();
        await proc.exitCode;
      }
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    }
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');

  test('Auto balancer caps at 32 eligible servers when a 33rd is present and tracks failover choice & reason', () {
    Paths.base = Directory.systemTemp.createTempSync('noxray-auto-cap').path;
    final state = AppState();
    addTearDown(state.dispose);

    // 33 eligible servers plus 1 Tailscale node and 1 provider notice (both excluded from Auto).
    final eligible = [
      for (var i = 1; i <= 33; i++)
        ProxyLink.parse('trojan://pw$i@node$i.example:443#Server$i'),
    ];
    final tailscale = Node()
      ..name = 'TailscaleExit'
      ..proto = ProxyProtocol.tailscale
      ..address = 'home';
    final notice = ProxyLink.parse('vless://$uuid@127.0.0.1:1?security=none#Expire%3A%202027-01-01');
    state.store.nodes = [...eligible, tailscale, notice];

    final builder = XrayConfigBuilder(state.store);
    expect(builder.eligibleAutoNodes().length, 33);
    expect(builder.autoCandidates().length, XrayConfigBuilder.autoCandidateLimit);
    expect(builder.autoCandidates().map((n) => n.id), isNot(contains(eligible.last.id)),
        reason: '33rd eligible server is excluded by the 32-server Auto cap');
    expect(state.autoEligibleCount, 33);
    expect(state.autoConsideredCount, 32);
    expect(state.autoCapLimit, 32);
    expect(state.autoIsCapped, isTrue);
    expect(state.balancerTotalEligibleCount(const Target.auto()), 33);
    expect(state.balancerEligibleCount(const Target.auto()), 32);
    expect(state.detailOf(const Target.auto()), contains('32 of 33'));

    // Built Auto config includes exactly 32 balancer members and observatory probe targets.
    final config = builder.buildMain(const Target.auto());
    final balancers = (at(config, ['routing', 'balancers']) as List).cast<Json>();
    expect(balancers.single['selector'], hasLength(32));
    expect((balancers.single['selector'] as List).first, 'proxy.m0');
    expect((balancers.single['selector'] as List).last, 'proxy.m31');
    expect(balancers.single['fallbackTag'], 'proxy.m0');
    expect(at(config, ['observatory', 'subjectSelector']), hasLength(32));

    // Simulate initial choice on member 0 followed by an outage failover to member 1.
    state.observeAccessLineForTest(
      '2026/12/24 10:00:00.000000 from 127.0.0.1:50001 accepted tcp:example.com:443 [http-in -> proxy.m0]',
      runningTarget: const Target.auto(),
    );
    expect(state.autoActiveNodeId, eligible[0].id);
    expect(state.activeBalancerNode?.id, eligible[0].id);
    expect(state.balancerSwitchReason, 'Initial selection');
    expect(state.balancerSwitchedAt, isNotNull);

    final firstSwitchTime = state.balancerSwitchedAt!;
    state.observeAccessLineForTest(
      '2026/12/24 10:01:05.000000 from 127.0.0.1:50002 accepted tcp:example.com:443 [http-in -> proxy.m1]',
      runningTarget: const Target.auto(),
    );
    expect(state.autoActiveNodeId, eligible[1].id);
    expect(state.activeBalancerNode?.id, eligible[1].id);
    expect(state.balancerSwitchReason, 'Failover / faster server');
    expect(state.balancerSwitchedAt!.isAfter(firstSwitchTime), isTrue);

    // Also verify failover visibility for a named failover group.
    final group = ProxyChain()
      ..id = 'grp-auto-vis'
      ..name = 'BackupGroup'
      ..strategy = 'leastPing'
      ..hops = [eligible[0].id, eligible[1].id, eligible[2].id];
    state.store.chains = [group];
    expect(state.balancerEligibleCount(Target.chain(group.id)), 3);
    state.observeAccessLineForTest(
      '2026/12/24 10:02:00.000000 from 127.0.0.1:50003 accepted tcp:example.com:443 [http-in -> proxy.m2]',
      runningTarget: Target.chain(group.id),
    );
    expect(state.activeBalancerNode?.id, eligible[2].id);
    expect(state.balancerSwitchReason, 'Initial selection');
  });

  test('Auto balancer fails over to a healthy member when the primary member suffers an outage (live core)', () async {
    final probeServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => probeServer.close(force: true));
    probeServer.listen((req) {
      req.response.statusCode = 204;
      req.response.close();
    });

    final healthyEcho = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => healthyEcho.close(force: true));
    healthyEcho.listen((req) {
      req.response.write('via-healthy-member');
      req.response.close();
    });

    final ports = await Net.freePorts(4, udp: true);
    // Build 33 eligible servers; index 0 is dead (unreachable port), index 1 will be healthy,
    // and index 32 (the 33rd server) verifies the 32-server cap is accepted and enforced.
    final nodes = [
      for (var i = 0; i < 33; i++)
        ProxyLink.parse('trojan://pw@127.0.0.1:${ports[3]}?security=none#Srv${i + 1}'),
    ];
    final store = AppStore()
      ..nodes = nodes
      ..routing.bypassIran = false
      ..routing.bypassLAN = false
      ..settings.inbound.socksPort = ports[0]
      ..settings.inbound.httpPort = ports[1]
      ..settings.latencyTestURL = 'http://127.0.0.1:${probeServer.port}/generate_204';

    final config = XrayConfigBuilder(store).buildMain(const Target.auto());
    // Speed up observatory probe interval for the live outage test.
    (config['observatory'] as Map)['probeInterval'] = '1s';
    final outbounds = (config['outbounds'] as List).cast<Json>();
    expect(outbounds.where((o) => '${o['tag']}'.startsWith('proxy.m')).length, 32);

    // Replace member outbounds: proxy.m0 -> dead/blackhole (outage), proxy.m1 -> healthy freedom
    // redirecting to healthyEcho (and probeServer works via freedom for m1 while dead for others).
    for (final o in outbounds) {
      final tag = '${o['tag']}';
      if (!tag.startsWith('proxy.m')) continue;
      o.remove('streamSettings');
      if (tag == 'proxy.m1') {
        o['protocol'] = 'freedom';
        o['settings'] = <String, dynamic>{};
      } else {
        o['protocol'] = 'freedom';
        o['settings'] = {
          'firewall': [
            {'action': 'block', 'logLevel': 'none'}
          ]
        };
      }
    }

    final dir = Directory.systemTemp.createTempSync('noxray-failover-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/config.json')..writeAsStringSync(jsonEncode(config));
    final xray = await Process.start(core.path, ['run', '-c', file.path],
        environment: {'XRAY_LOCATION_ASSET': core.parent.path});
    unawaited(xray.stdout.drain<void>());
    unawaited(xray.stderr.drain<void>());
    addTearDown(() async {
      xray.kill();
      await xray.exitCode;
    });

    expect(await Net.waitForPort(ports[1], const Duration(seconds: 5)), isTrue);
    // Wait up to 8s for observatory to detect proxy.m0 outage and route traffic through healthy proxy.m1.
    String? body;
    final deadline = DateTime.now().add(const Duration(seconds: 8));
    while (DateTime.now().isBefore(deadline)) {
      try {
        final res = await httpGet(Uri.http('127.0.0.1:${healthyEcho.port}', '/'),
            proxyPort: ports[1], timeout: const Duration(seconds: 2));
        if (res.ok) {
          body = utf8.decode(res.body);
          break;
        }
      } on Object {
        // Observatory still probing.
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    expect(body, 'via-healthy-member', reason: 'Auto balancer must fail over from dead proxy.m0 to healthy proxy.m1');
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');
}
