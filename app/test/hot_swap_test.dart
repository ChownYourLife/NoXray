import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/platform/core_manager.dart';
import 'package:noxray/platform/engine.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/platform/xray_api.dart';

void main() {
  final core = File('build/core/${CoreManager.platformFolder}/${Paths.xrayName}');

  test('XrayApi hot-swaps outbounds and rules on a running core without restarting', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-hotswap').path;
    final ports = await Net.freePorts(2);
    final apiPort = ports[0];
    final socksPort = ports[1];
    final nodeA = ProxyLink.parse('trojan://pw@127.0.0.1:443#A');
    final nodeB = ProxyLink.parse('trojan://pw@127.0.0.2:8443#B');
    final store = AppStore()
      ..nodes = [nodeA, nodeB]
      ..settings.inbound.socksPort = socksPort
      ..settings.inbound.httpPort = socksPort + 1
      ..routing.bypassIran = false
      ..routing.bypassLAN = false;

    final baseConfig = XrayConfigBuilder(store).buildMain(Target.node(nodeA.id), apiPort: apiPort);
    final cfgFile = File('${Paths.runDir}/hotswap-test.json')..writeAsStringSync(jsonEncode(baseConfig));
    final proc = await Process.start(core.path, ['run', '-c', cfgFile.path],
        environment: {'XRAY_LOCATION_ASSET': core.parent.path});
    addTearDown(() async {
      proc.kill();
      await proc.exitCode.timeout(const Duration(seconds: 2), onTimeout: () => -1);
    });

    final ready = await Net.waitForPort(apiPort, const Duration(seconds: 5));
    expect(ready, isTrue);
    final initialPid = proc.pid;

    final nextConfig = XrayConfigBuilder(store).buildMain(
      Target.node(nodeB.id),
      apiPort: apiPort,
      proxyOutboundTag: 'proxy-g1',
    );
    final newOutbounds = [
      for (final o in (nextConfig['outbounds'] as List).cast<Map<String, dynamic>>())
        if (o['tag'] == 'proxy-g1') o,
    ];
    final api = XrayApi(core.path, apiPort);
    await api.addOutbounds(newOutbounds);
    await api.replaceRules(nextConfig['routing'] as Map<String, dynamic>);

    final outbounds = await api.listOutbounds();
    final rules = await api.listRules();
    expect(outbounds, contains('proxy'));
    expect(outbounds, contains('proxy-g1'));
    expect(rules, contains('proxy-g1'));
    expect(proc.pid, initialPid);
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');

  test('PersistentTestCore reuses the same Xray PID across sequential latency tests', () async {
    addTearDown(LatencyTester.shutdown);
    Paths.base = Directory.systemTemp.createTempSync('noxray-persist').path;
    final node1 = ProxyLink.parse('trojan://p@10.255.255.1:1001#One');
    final node2 = ProxyLink.parse('trojan://p@10.255.255.1:1002#Two');
    final store = AppStore()..nodes = [node1, node2];

    await LatencyTester.realDelay(
      store: store,
      targets: [Target.node(node1.id)],
      xrayPath: core.path,
      launchThroughHelper: false,
      log: (_) {},
      timeout: const Duration(milliseconds: 500),
    );
    final firstPid = LatencyTester.persistentPid;
    expect(firstPid, isNotNull);

    await LatencyTester.realDelay(
      store: store,
      targets: [Target.node(node2.id)],
      xrayPath: core.path,
      launchThroughHelper: false,
      log: (_) {},
      timeout: const Duration(milliseconds: 500),
    );
    expect(LatencyTester.persistentPid, firstPid);
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');
}
