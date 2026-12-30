// Per-app mode: picked apps go through Xray by a TUN that starts on its own.
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/platform/xray_tun.dart';
import 'package:noxray/state/app_state.dart';

void main() {
  test('Windows TUN sends only the picked apps and DNS to NoXray, and never loops NoXray\'s own Xray', () {
    final config = XrayTun.config(socksPort: 40000, mtu: 1500, logLevel: 'warning', apps: ['C:/Apps/Telegram.exe']);
    final rules = (config['routing'] as Map)['rules'] as List;
    expect(rules.first, {
      'process': ['xray/'],
      'outboundTag': 'direct',
    });
    expect(rules[1]['outboundTag'], 'noxray');
    expect(rules[1]['ip'], ['${XrayConfigBuilder.tunDNSAddress}/32']);
    expect(rules[2], {
      'process': ['C:/Apps/Telegram.exe'],
      'outboundTag': 'noxray',
    });
    expect(rules.last['outboundTag'], 'direct');
    final tun = ((config['inbounds'] as List).single as Map)['settings'] as Map;
    expect(tun['dns'], [XrayConfigBuilder.tunDNSAddress]);
    expect(tun['autoSystemWfpBlockLeak'], ['dns']);
    // Routing only IPv4 into the TUN let IPv6 (an app's own DoH, IPv6 literals) leave outside it.
    expect(tun['autoSystemRoutingTable'], contains('::/0'));
  });

  test('full TUN sends everything but NoXray\'s own Xray to NoXray; Linux skips the Windows-only DNS keys', () {
    for (final windows in [true, false]) {
      final config =
          XrayTun.config(socksPort: 40000, mtu: 1500, logLevel: 'warning', apps: const [], windows: windows);
      final rules = (config['routing'] as Map)['rules'] as List;
      expect(rules.first['outboundTag'], 'direct');
      expect(rules.where((r) => (r as Map).containsKey('process')).length, 1);
      expect(rules.last, {'network': 'tcp,udp', 'outboundTag': 'noxray'});
      final tun = ((config['inbounds'] as List).single as Map)['settings'] as Map;
      expect(tun['name'], windows ? 'NoXray' : 'noxray0');
      expect(tun.containsKey('autoSystemWfpBlockLeak'), windows);
    }
  });

  test('TUN without an interface to bind (Windows) leaves the outbounds unbound', () {
    final a = ProxyLink.parse('trojan://p@a.example:443#A');
    final store = AppStore()..nodes = [a];
    final config = XrayConfigBuilder(store)
        .buildMain(Target.node(a.id), tun: const TunContext(inboundPort: 40000, bindInterface: null, bootstrapDNS: ['1.1.1.1']));
    final proxy = (config['outbounds'] as List).firstWhere((o) => o['tag'] == 'proxy') as Map;
    expect(jsonEncode(proxy).contains('"interface"'), isFalse);
  });

  test('picked apps survive a save', () {
    final settings = TunSettings()
      ..apps = ['/Applications/Telegram.app/']
      ..interfaceAddress = '192.168.32.2/30'
      ..dnsAddress = '192.168.32.3';
    final saved = TunSettings.fromJson(jsonDecode(jsonEncode(settings.toJson())) as Map<String, dynamic>);
    expect(saved.apps, ['/Applications/Telegram.app/']);
    expect(saved.interfaceAddress, '192.168.32.2/30');
    expect(saved.dnsAddress, '192.168.32.3');
  });

  test('custom TUN addresses reach the platform config', () {
    final config = XrayTun.config(
      socksPort: 40000,
      mtu: 1500,
      logLevel: 'warning',
      apps: const [],
      interfaceAddress: '192.168.32.2/30',
      dnsAddress: '192.168.32.3',
    );
    final tun = ((config['inbounds'] as List).single as Map)['settings'] as Map;
    expect(tun['gateway'], ['192.168.32.2/30', 'fd00:198:18::1/126']);
    expect(tun['dns'], ['192.168.32.3']);
    final rules = (config['routing'] as Map)['rules'] as List;
    expect((rules[1] as Map)['ip'], ['192.168.32.3/32']);
    expect((rules[1] as Map)['outboundTag'], 'noxray');
  });

  test('app labels', () {
    expect(AppState.appLabel('/Applications/Telegram.app/'), 'Telegram');
    expect(AppState.appLabel('C:/Program Files/Mozilla Firefox/firefox.EXE'), 'firefox');
  });
}
