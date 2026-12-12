// Every kind of config NoXray writes has to load in the core it ships. The second test runs
// `xray run -test` from build/core/ (skipped when it isn't built): run it after moving the pin in
// tool/xray_core.env.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/custom_config.dart';
import 'package:noxray/core/models.dart';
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
      ('TUN', builder.buildMain(first, tun: const TunContext(inboundPort: 40000, bindInterface: 'en0', bootstrapDNS: ['1.1.1.1']))),
      ('latency test', latency.config),
      ('Windows TUN', XrayTun.config(socksPort: 40000, mtu: 1500, logLevel: 'warning', apps: ['C:/Apps/Telegram.exe'])),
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

    final start = src.indexOf('func tunConfig(');
    expect(start, greaterThanOrEqualTo(0));
    final end = src.indexOf('return try? JSONSerialization', start);
    expect(end, greaterThan(start));
    final body = src.substring(start, end);
    expect(body, contains('"address": "127.0.0.1"'));
    expect(body, contains('"port": socksPort'));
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
}
