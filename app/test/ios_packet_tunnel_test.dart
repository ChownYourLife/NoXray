import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/config_builder.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/core/util.dart';
import 'package:noxray/main.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/fox.dart';

class _PacketTunnelState extends AppState {
  @override
  bool get usesPacketTunnel => true;

  @override
  bool get supportsSystemProxy => false;

  @override
  bool get supportsKillSwitch => false;

  @override
  Future<void> saveNow() async {}
}

class _Headers extends Fake implements HttpHeaders {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const vpn = MethodChannel('noxray/vpn');
  const channel = EventChannel('noxray/vpn/events');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _PacketTunnelState state;
  late MockStreamHandlerEventSink events;
  late Node server;
  late List<MethodCall> calls;
  late List<int?> probes;
  late String status;
  late Future<bool> Function() prepare;
  late void Function() start;

  setUp(() {
    final dir = Directory.systemTemp.createTempSync('noxray-ios');
    Paths.base = dir.path;
    addTearDown(() => dir.deleteSync(recursive: true));
    state = _PacketTunnelState()..ready = true;
    server = ProxyLink.parse('trojan://pw@a.example:443#First');
    state.store
      ..nodes = [server]
      ..selected = Target.node(server.id);
    probes = [];
    state.trafficProbeOverride = (_, {int? proxyPort, required Duration timeout}) async {
      probes.add(proxyPort);
      return HttpResult(204, Uint8List(0), _Headers());
    };
    calls = [];
    status = 'disconnected';
    prepare = () async => true;
    start = () => events.success({'state': 'connected'});
  });

  Future<void> restore() async {
    messenger.setMockStreamHandler(channel, MockStreamHandler.inline(onListen: (_, sink) {
      events = sink;
    }));
    messenger.setMockMethodCallHandler(vpn, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'status':
          return status;
        case 'prepare':
          return prepare();
        case 'start':
          start();
          return null;
        case 'stop':
          return null;
        default:
          fail('Unexpected call ${call.method}');
      }
    });
    addTearDown(state.dispose);
    await state.restoreVpn();
  }

  testWidgets('the iPhone dashboard connects through one TUN and disconnects without blocking', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // A restored Android or desktop profile must not enable listeners or per-app capture.
    state.store.settings
      ..vpnApps = ['test.package']
      ..vpnAppMode = VpnAppMode.only
      ..killSwitch.enabled = true
      ..killSwitch.keepOnDisconnect = true
      ..inbound.allowLAN = true
      ..inbound.httpPort = 0;
    await restore();
    await tester.pumpWidget(NoXrayApp(state: state));
    await tester.pumpAndSettle();
    expect(find.text('Test delay'), findsNothing);
    expect(find.text('Traffic'), findsNothing);
    expect(state.captureSummary, 'Every app on this device goes through the VPN.');
    await tester.tap(find.byType(FoxConnectButton));
    await tester.pump();
    expect(state.status, ConnStatus.connected);
    expect(calls.map((c) => c.method), ['status', 'prepare', 'start']);
    expect(calls[1].arguments['assets'], Paths.assetsDir);
    final args = calls.last.arguments;
    expect(args['assets'], Paths.assetsDir);
    expect(args['mtu'], 1500);
    expect(args['apps'], isEmpty);
    expect(args['appMode'], 'all');
    expect(args['killSwitch'], isFalse);
    final config = jsonDecode(args['config'] as String) as Map;
    expect(config.keys, isNot(anyElement(isIn(['api', 'metrics', 'stats']))));
    final tun = (config['inbounds'] as List).single as Map;
    expect(tun['protocol'], 'tun');
    expect(tun['settings'], {'name': 'xray0', 'mtu': 1500});
    expect(tun['sniffing']['enabled'], isTrue);
    expect(tun.containsKey('listen') || tun.containsKey('port'), isFalse);
    expect(config['routing']['rules'][0], {
      'type': 'field',
      'inboundTag': ['tun-in'],
      'port': '53',
      'outboundTag': 'dns-out',
    });
    expect((config['outbounds'] as List).any((o) => o['tag'] == 'dns-out' && o['protocol'] == 'dns'), isTrue);
    expect(probes, [null]);

    await state.disconnect();
    expect(calls.last.method, 'stop');
    expect(calls.last.arguments['block'], isFalse);
    expect(state.killSwitchEngaged, isFalse);
    expect(state.status, ConnStatus.disconnected);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('restarts only on a tunnel change and waits for the new connection', (tester) async {
    await restore();
    await state.connect();
    state.mutate((s) => s.settings.inbound.httpPort++);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((c) => c.method == 'start'), hasLength(1));
    final second = ProxyLink.parse('trojan://pw@b.example:443#Second');
    state.store.nodes.add(second);
    start = () => events.success({'state': 'connecting'});
    state.select(Target.node(second.id));
    await tester.pump(const Duration(seconds: 1));
    expect(state.status, ConnStatus.connecting);
    expect(calls.where((c) => c.method == 'start'), hasLength(2));
    expect(calls.last.arguments['config'], contains('b.example'));
    events.success({'state': 'connected'});
    await tester.pump();
    expect(state.activeTarget, Target.node(second.id));
    expect(state.status, ConnStatus.connected);
    expect(probes, [null, null]);
    events.success({'state': 'disconnected'});
    await tester.pump();
    expect(state.status, ConnStatus.disconnected);
  });

  testWidgets('reopening a connected VPN does not restart it on a subscription metadata change', (tester) async {
    await restore();
    await state.connect();
    status = 'connected';
    final reopened = _PacketTunnelState()..ready = true;
    addTearDown(reopened.dispose);
    reopened.store
      ..nodes = [server]
      ..selected = Target.node(server.id);
    reopened.trafficProbeOverride = state.trafficProbeOverride;
    await reopened.restoreVpn();
    reopened.mutate((s) => s.settings.subscriptionUserAgent = 'New agent');
    await tester.pump(const Duration(seconds: 1));
    expect(reopened.status, ConnStatus.connected);
    expect(calls.where((c) => c.method == 'start'), hasLength(1));
    expect(calls.where((c) => c.method == 'stop'), isEmpty);
    final saved = File('${Paths.runDir}/packet-tunnel.json').readAsStringSync();
    expect(saved, isNot(contains('a.example')));
    expect(saved, isNot(contains('password')));
  });

  testWidgets('restores the actual target and detects edits made while the app was closed', (tester) async {
    await restore();
    await state.connect();
    final second = ProxyLink.parse('trojan://pw@b.example:443#Second');
    final reopened = _PacketTunnelState()..ready = true;
    addTearDown(reopened.dispose);
    reopened.store
      ..nodes = [server, second]
      ..selected = Target.node(second.id);
    reopened.trafficProbeOverride = state.trafficProbeOverride;
    status = 'connected';
    await reopened.restoreVpn();
    expect(reopened.activeTarget, Target.node(server.id));
    reopened.mutate((s) => s.settings.inbound.httpPort++);
    await tester.pump(const Duration(seconds: 1));
    expect(calls.where((c) => c.method == 'start'), hasLength(2));
    expect(calls.last.arguments['config'], contains('b.example'));
    expect(reopened.activeTarget, Target.node(second.id));
  });

  testWidgets('resumes a connecting system VPN and reports a later failure', (tester) async {
    status = 'connecting';
    await restore();
    expect(state.status, ConnStatus.connecting);
    events.success({'state': 'connected'});
    await tester.pump();
    expect(state.isConnected, isTrue);
    events.success({'state': 'failed', 'message': 'Tunnel exited'});
    await tester.pump();
    expect(state.status, ConnStatus.failed);
    expect(state.failureMessage, 'Tunnel exited');
    expect(calls.map((c) => c.method), ['status']);
  });

  testWidgets('permission denial and failed starts tear down without reporting connected', (tester) async {
    await restore();
    prepare = () async => false;
    await state.connect();
    expect(state.status, ConnStatus.failed);
    expect(calls.map((c) => c.method), ['status', 'prepare', 'stop']);
    prepare = () async => true;
    start = () => events.success({'state': 'failed', 'message': 'Extension failed'});
    await state.connect();
    expect(state.status, ConnStatus.failed);
    expect(state.failureMessage, 'Extension failed');
    expect(calls.last.method, 'stop');
    expect(probes, isEmpty);
  });

  testWidgets('cancelling a permission prompt prevents a late start', (tester) async {
    final permission = Completer<bool>();
    prepare = () => permission.future;
    await restore();
    final connecting = state.connect();
    await tester.pump();
    await state.disconnect();
    permission.complete(true);
    await connecting;
    expect(state.status, ConnStatus.disconnected);
    expect(calls.map((c) => c.method), ['status', 'prepare', 'stop']);
  });

  test('Tailscale, delay tests and listener templates stay out of the packet tunnel', () async {
    addTearDown(state.dispose);
    state.openAppLink('noxray://add/trojan%3A%2F%2Fpw%40imported.example%3A443%23Imported');
    expect(state.store.nodes.last.name, 'Imported');
    expect(state.testing, isEmpty);
    await state.testAll();
    expect(state.banner?.message, 'Delay tests are unavailable on iOS.');
    final tail = Node()..proto = ProxyProtocol.tailscale;
    state.store.nodes.add(tail);
    await expectLater(state.signInToTailscale(tail), throwsA(isA<NxError>()));
    final builder = XrayConfigBuilder(state.store);
    expect(() => builder.buildMain(Target.node(tail.id), packetTunnel: true), throwsA(isA<ConfigBuildError>()));
    state.store.settings.configTemplate = '{"inbounds":[{"protocol":"http","port":1080}]}';
    expect(() => builder.buildMain(Target.node(server.id), packetTunnel: true), throwsA(isA<ConfigBuildError>()));
    expect(calls, isEmpty);
  });
}
