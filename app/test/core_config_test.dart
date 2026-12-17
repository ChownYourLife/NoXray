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
import 'package:noxray/core/models.dart';
import 'package:noxray/core/tailscale.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/core/util.dart';
import 'package:noxray/platform/core_manager.dart';
import 'package:noxray/platform/mac_helper.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/platform/xray_tun.dart';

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
    final ports = await Net.freePorts(5);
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
    final iranIdx = servers.indexWhere((s) => s is Map && s['address'] == 'udp://8.8.8.8');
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

    final qCfg = XrayConfigBuilder(AppStore()
      ..nodes = [node]
      ..settings.dns.remoteServer = 'quic+local://dns.adguard.com')
        .buildMain(Target.node(node.id), tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['1.1.1.1']));
    expect((at(qCfg, ['dns', 'servers']) as List).first, {'address': 'quic://dns.adguard.com', 'tag': XrayConfigBuilder.dnsRemoteTag});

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
    final bootDomains = (servers.whereType<Map>().firstWhere((s) => s['tag'] == 'dns-direct')['domains'] as List);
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

    if (core.existsSync()) {
      final dir = Directory.systemTemp.createTempSync('noxray-mixed-test-');
      try {
        store.settings.inbound.mixedPorts.removeLast();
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
}
