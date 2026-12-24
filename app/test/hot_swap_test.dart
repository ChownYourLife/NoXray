import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/platform/core_manager.dart';
import 'package:noxray/platform/engine.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/platform/xray_api.dart';
import 'package:noxray/state/app_state.dart';

void main() {
  final core = File('build/core/${CoreManager.platformFolder}/${Paths.xrayName}');

  test('planHotSwapOutbounds falls back to full restart when a loaded secondary endpoint changes with same ID', () {
    final primary = ProxyLink.parse('trojan://pw@127.0.0.1:443#Primary');
    final secondary = ProxyLink.parse('trojan://pw@127.0.0.2:8443#Secondary');
    final store = AppStore()
      ..nodes = [primary, secondary]
      ..routing.bypassIran = false
      ..routing.bypassLAN = false
      ..routing.rules = [
        RoutingRule()
          ..name = 'Work'
          ..domains = ['work.example']
          ..outbound = RuleOutbound.node(secondary.id),
      ];

    final running = XrayConfigBuilder(store).buildMain(
      Target.node(primary.id),
      apiPort: 19999,
      proxyOutboundTag: 'proxy',
    );
    final loadedDefs = <String, String>{
      for (final o in (running['outbounds'] as List).cast<Map<String, dynamic>>())
        if (o['tag'] is String) o['tag'] as String: jsonEncode(o),
    };

    // Pure rule change (same secondary definition) can hot-swap without adding duplicate tags.
    store.routing.rules.first.domains = ['work.example', 'corp.example'];
    final ruleOnlyNext = XrayConfigBuilder(store).buildMain(
      Target.node(primary.id),
      apiPort: 19999,
      proxyOutboundTag: 'proxy',
    );
    final ruleOnlyAdd = AppState.planHotSwapOutbounds(
      running: running,
      next: ruleOnlyNext,
      loadedOutboundDefs: loadedDefs,
    );
    expect(ruleOnlyAdd, isNotNull);
    expect(ruleOnlyAdd, isEmpty);

    // Edit the secondary server's endpoint WITHOUT changing its ID (so its `rule-<shortId>` tag is unchanged).
    secondary
      ..address = '127.0.0.99'
      ..port = 9443;
    final editedNext = XrayConfigBuilder(store).buildMain(
      Target.node(primary.id),
      apiPort: 19999,
      proxyOutboundTag: 'proxy-g1',
    );
    final secondaryTag = (editedNext['outbounds'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((o) => '${o['tag']}'.startsWith('rule-'))['tag'] as String;
    expect(loadedDefs.containsKey(secondaryTag), isTrue, reason: 'tag is still derived from the unchanged node ID');

    final editedPlan = AppState.planHotSwapOutbounds(
      running: running,
      next: editedNext,
      loadedOutboundDefs: loadedDefs,
    );
    expect(
      editedPlan,
      isNull,
      reason: 'changed definition on an already-loaded secondary tag must force a full core restart',
    );
  });

  test('planHotSwapOutbounds falls back to restart when a mixed-port secondary endpoint changes with same ID', () {
    final primary = ProxyLink.parse('trojan://pw@127.0.0.1:443#Primary');
    final secondary = ProxyLink.parse('trojan://pw@127.0.0.3:8443#PortServer');
    final store = AppStore()
      ..nodes = [primary, secondary]
      ..routing.bypassIran = false
      ..routing.bypassLAN = false
      ..settings.inbound.mixedPorts = [
        MixedPort()
          ..port = 10815
          ..target = Target.node(secondary.id),
      ];

    final running = XrayConfigBuilder(store).buildMain(Target.node(primary.id), apiPort: 19999);
    final loadedDefs = <String, String>{
      for (final o in (running['outbounds'] as List).cast<Map<String, dynamic>>())
        if (o['tag'] is String) o['tag'] as String: jsonEncode(o),
    };

    // Edit secondary password without changing its ID.
    secondary.password = 'rotated-secret';
    final next = XrayConfigBuilder(store).buildMain(Target.node(primary.id), apiPort: 19999, proxyOutboundTag: 'proxy-g1');
    expect(
      AppState.planHotSwapOutbounds(running: running, next: next, loadedOutboundDefs: loadedDefs),
      isNull,
    );
  });

  test('late traffic check result from an old target is ignored after swapping to a new target', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-traffic-race').path;
    final state = AppState();
    addTearDown(state.dispose);

    final nodeA = ProxyLink.parse('trojan://pw@127.0.0.1:443#OldServer');
    final nodeB = ProxyLink.parse('trojan://pw@127.0.0.2:443#NewServer');
    state.store.nodes = [nodeA, nodeB];

    final probeA = Completer<HttpResult>();
    final probeB = Completer<HttpResult>();
    var calls = 0;
    state.trafficProbeOverride = (url, {int? proxyPort, required Duration timeout}) {
      calls++;
      return calls == 1 ? probeA.future : probeB.future;
    };

    // Start traffic check for target A.
    final checkA = state.runTrafficCheckForTest(Target.node(nodeA.id));
    expect(state.connectStage, ConnectStage.checkingTraffic);
    expect(state.trafficProblem, isNull);

    // Swap to target B while A's probe is still in flight.
    final checkB = state.runTrafficCheckForTest(Target.node(nodeB.id));
    expect(state.connectStage, ConnectStage.checkingTraffic);

    // Complete B cleanly first.
    final fakeHttp = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => fakeHttp.close(force: true));
    fakeHttp.listen((req) {
      req.response.statusCode = 204;
      req.response.close();
    });
    final okResponse = await httpGet(Uri.http('127.0.0.1:${fakeHttp.port}', '/'), timeout: const Duration(seconds: 3));
    probeB.complete(HttpResult(204, Uint8List(0), okResponse.headers));
    await checkB;

    expect(state.connectStage, isNull);
    expect(state.trafficProblem, isNull);
    expect(state.failedStage, isNull);

    // Now complete A's stale probe with an error — must be ignored and not pollute B's clean state.
    probeA.completeError(TimeoutException('stale timeout'));
    await checkA;

    expect(state.connectStage, isNull);
    expect(state.trafficProblem, isNull);
    expect(state.failedStage, isNull);

    // Also verify starting a new check clears a previous trafficProblem immediately.
    final probeC = Completer<HttpResult>();
    state.trafficProbeOverride = (url, {int? proxyPort, required Duration timeout}) => probeC.future;
    state.trafficProblem = 'previous error';
    state.failedStage = ConnectStage.checkingTraffic;
    final checkC = state.runTrafficCheckForTest(Target.node(nodeA.id));
    expect(state.trafficProblem, isNull);
    expect(state.failedStage, isNull);
    expect(state.connectStage, ConnectStage.checkingTraffic);
    probeC.complete(HttpResult(204, Uint8List(0), okResponse.headers));
    await checkC;
    expect(state.connectStage, isNull);
    expect(state.trafficProblem, isNull);
  });

  test('plainLook fallback state stays synced with AppState and notifies settings listeners', () {
    Paths.base = Directory.systemTemp.createTempSync('noxray-plain-look').path;
    final state = AppState();
    addTearDown(state.dispose);

    final settingsRevBefore = state.revisionOf(AppAspect.settings);
    expect(state.isPlainLookActive, isFalse);
    expect(state.plainLookAutoActive, isFalse);

    state.activateAutoPlainLook(48.2);
    expect(state.isPlainLookActive, isTrue);
    expect(state.plainLook.value, isTrue);
    expect(state.plainLookAutoActive, isTrue);
    expect(state.store.settings.plainLook, isFalse, reason: 'auto fallback does not silently overwrite saved preference');
    expect(state.revisionOf(AppAspect.settings), greaterThan(settingsRevBefore));

    // User explicitly turns Plain look off in Settings: dismisses auto-fallback and turns off plainLook.
    state.setPlainLook(false);
    expect(state.isPlainLookActive, isFalse);
    expect(state.plainLookAutoActive, isFalse);
    expect(state.plainLookAutoDismissed, isTrue);

    // Subsequent auto trigger is suppressed after user dismissed it.
    state.activateAutoPlainLook(60.0);
    expect(state.isPlainLookActive, isFalse);

    // Turning it on manually activates plainLook without marking it as auto-fallback.
    state.setPlainLook(true);
    expect(state.isPlainLookActive, isTrue);
    expect(state.plainLookAutoActive, isFalse);
    expect(state.store.settings.plainLook, isTrue);
  });

  test('XrayApi hot-swaps outbounds and rules on a running core without restarting', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-hotswap').path;
    final ports = await Net.freePorts(3);
    final apiPort = ports[0];
    final socksPort = ports[1];
    final nodeA = ProxyLink.parse('trojan://pw@127.0.0.1:443#A');
    final nodeB = ProxyLink.parse('trojan://pw@127.0.0.2:8443#B');
    final store = AppStore()
      ..nodes = [nodeA, nodeB]
      ..settings.inbound.socksPort = socksPort
      ..settings.inbound.httpPort = ports[2]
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
