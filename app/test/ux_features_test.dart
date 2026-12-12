import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/app_link.dart';
import 'package:noxray/core/country.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/core/subscription.dart';
import 'package:noxray/platform/engine.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/platform/system_proxy.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/desktop.dart';
import 'package:noxray/ui/gpu_guard.dart';

void main() {
  group('Auto target & override', () {
    test('Target.auto serializes cleanly and addNodes defaults to Auto when usable nodes exist', () {
      Paths.base = Directory.systemTemp.createTempSync('noxray-auto').path;
      final auto = const Target.auto();
      final decoded = Target.fromJson(jsonDecode(jsonEncode(auto.toJson())));
      expect(decoded, auto);
      expect(decoded!.isAuto, isTrue);

      final state = AppState();
      final a = ProxyLink.parse('trojan://p@a.example:443#DE1');
      final b = ProxyLink.parse('trojan://p@b.example:443#NL1');
      state.addNodes([a, b]);
      expect(state.store.selected, const Target.auto());

      // User can override Auto with a specific server.
      state.select(Target.node(b.id));
      expect(state.store.selected, Target.node(b.id));

      // Deleting the selected server falls back to Auto while usable servers remain.
      state.deleteNodes({b.id});
      expect(state.store.selected, const Target.auto());

      // Deleting the last server clears selection.
      state.deleteNodes({a.id});
      expect(state.store.selected, isNull);
    });

    test('hotSwap defaults to false in AppSettings and round-trips', () {
      final s = AppSettings();
      expect(s.hotSwap, isFalse);
      s.hotSwap = true;
      final again = AppSettings.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map<String, dynamic>);
      expect(again.hotSwap, isTrue);
    });
  });

  group('Clipboard offer detection', () {
    test('detects NoDelay / sub URLs, noxray:// links, and novel share links while ignoring regular URLs', () {
      final store = AppStore();
      expect(detectImportableClipboard('https://google.com', store), isNull);
      expect(detectImportableClipboard('https://github.com/ChownYourLife/NoXray', store), isNull);

      final subOffer = detectImportableClipboard('https://sub.nodelay.example/api/v1/client/subscribe?token=abc', store);
      expect(subOffer, isNotNull);
      expect(subOffer!.isSubscription, isTrue);

      final wrapped = detectImportableClipboard('noxray://import/https%3A%2F%2Fpanel.example.com%2Fsub%2Fxyz', store);
      expect(wrapped, isNotNull);
      expect(wrapped!.isSubscription, isTrue);
      expect(wrapped.rawText, 'https://panel.example.com/sub/xyz');

      // Already added subscription is skipped.
      store.subscriptions.add(ProxySubscription()..url = subOffer.rawText);
      expect(detectImportableClipboard(subOffer.rawText, store), isNull);

      const link = 'trojan://pw@de.example:443#Germany';
      final nodeOffer = detectImportableClipboard(link, store);
      expect(nodeOffer, isNotNull);
      expect(nodeOffer!.isSubscription, isFalse);
      expect(nodeOffer.title, 'Germany');

      // Already imported node is skipped.
      store.nodes.add(ProxyLink.parse(link));
      expect(detectImportableClipboard(link, store), isNull);
    });
  });

  group('Account expiry & quota alerts', () {
    test('triggers at >= 80% used or <= 3 days left and skips disabled subscriptions', () {
      final now = DateTime.utc(2026, 12, 12, 12, 0);
      final ok = ProxySubscription()
        ..id = 'ok'
        ..name = 'OK'
        ..uploadBytes = 79
        ..downloadBytes = 0
        ..totalBytes = 100
        ..expiresAt = now.add(const Duration(days: 4));
      expect(computeAccountAlerts([ok], now), isEmpty);

      final warn80 = ProxySubscription()
        ..id = 'w80'
        ..name = 'NoDelay'
        ..uploadBytes = 40
        ..downloadBytes = 40
        ..totalBytes = 100
        ..expiresAt = now.add(const Duration(days: 10));
      final a1 = computeAccountAlerts([warn80], now);
      expect(a1.length, 1);
      expect(a1.single.urgent, isFalse);
      expect(a1.single.message, contains('80%'));

      final warnDays = ProxySubscription()
        ..id = 'wd'
        ..name = 'NoDelay'
        ..expiresAt = now.add(const Duration(days: 2, hours: 12));
      final a2 = computeAccountAlerts([warnDays], now);
      expect(a2.length, 1);
      expect(a2.single.urgent, isFalse);

      final expired = ProxySubscription()
        ..id = 'exp'
        ..name = 'NoDelay'
        ..uploadBytes = 100
        ..totalBytes = 100
        ..expiresAt = now.subtract(const Duration(hours: 1));
      final a3 = computeAccountAlerts([expired], now);
      expect(a3.single.urgent, isTrue);

      expired.enabled = false;
      expect(computeAccountAlerts([expired], now), isEmpty);
    });
  });

  group('Country detection & popover payload', () {
    test('detects emoji flags and English keywords', () {
      expect(detectCountry('🇩🇪 Nodelay 3')?.code, 'DE');
      expect(detectCountry('Frankfurt Fast-01')?.code, 'DE');
      expect(detectCountry('Netherlands VIP')?.code, 'NL');
      expect(detectCountry('Random Node 9'), isNull);
      expect(stripFlagEmoji('🇩🇪 Nodelay 3'), 'Nodelay 3');
    });

    test('buildPopoverPayload ranks top 3 fastest servers and formats Auto/speeds', () {
      Paths.base = Directory.systemTemp.createTempSync('noxray-popover').path;
      final state = AppState();
      final slow = ProxyLink.parse('trojan://p@a.example:443#US1');
      final fast = ProxyLink.parse('trojan://p@b.example:443#DE1');
      final mid = ProxyLink.parse('trojan://p@c.example:443#NL1');
      final dead = ProxyLink.parse('trojan://p@d.example:443#TR1');
      state.store
        ..nodes = [slow, fast, mid, dead]
        ..selected = const Target.auto();
      state.latencies[slow.id] = LatencyResult.success(420);
      state.latencies[fast.id] = LatencyResult.success(48);
      state.latencies[mid.id] = LatencyResult.success(115);
      state.latencies[dead.id] = LatencyResult.failure('Timeout');

      final payload = buildPopoverPayload(state);
      expect(payload['selectedKey'], 'auto');
      final top = payload['topServers']! as List<Map<String, Object?>>;
      expect(top.map((e) => e['name']).toList(), ['DE1', 'NL1', 'US1']);
      expect(top.first['msText'], '48 ms');
    });
  });

  group('MacSystemProxy optimization', () {
    test('uses single helper call when helperAvailable is true', () async {
      final helperCalls = <List<String>>[];
      final cmdCalls = <List<String>>[];
      final proxy = MacSystemProxy(
        runner: (exe, args, {timeout = const Duration(seconds: 15)}) async {
          cmdCalls.add(args);
          return const RunResult(0, '', '');
        },
        helperRunner: (args, {timeout = const Duration(seconds: 60)}) async {
          helperCalls.add(args);
          return 'OK';
        },
      );
      await proxy.apply(httpPort: 10809, socksPort: 10808, bypass: const ['localhost'], helperAvailable: true);
      await proxy.clear(helperAvailable: true);
      expect(cmdCalls, isEmpty);
      expect(helperCalls.length, 2);
      expect(helperCalls[0].first, 'proxy-set');
      expect(helperCalls[1], ['proxy-clear']);
    });

    test('retries only failed networksetup commands sequentially on transient lock errors', () async {
      var firstPass = true;
      final calls = <List<String>>[];
      final proxy = MacSystemProxy(
        runner: (exe, args, {timeout = const Duration(seconds: 15)}) async {
          calls.add(args);
          if (args.first == '-listallnetworkservices') {
            return const RunResult(0, 'Wi-Fi\nEthernet\n', '');
          }
          if (firstPass && args.first == '-setsecurewebproxy' && args[1] == 'Ethernet') {
            firstPass = false;
            return const RunResult(1, '', 'Error: lock');
          }
          return const RunResult(0, '', '');
        },
        helperRunner: (args, {timeout = const Duration(seconds: 60)}) async => 'OK',
      );
      await proxy.apply(httpPort: 10809, socksPort: 10808, bypass: const [], helperAvailable: false);
      expect(calls.where((c) => c.first == '-setsecurewebproxy' && c[1] == 'Ethernet').length, 2);
    });
  });

  group('GpuFrameGuard', () {
    test('ignores warmup and occasional spikes, triggers on sustained slow raster frames', () {
      final guard = GpuFrameGuard(warmupFrames: 3, windowSize: 6, slowThresholdMs: 32, slowTriggerCount: 4);
      // Warmup frames > 32ms are ignored
      for (var i = 0; i < 3; i++) {
        expect(guard.recordRasterMs(80), isFalse);
      }
      // Occasional slow frame doesn't trigger
      expect(guard.recordRasterMs(50), isFalse);
      for (var i = 0; i < 5; i++) {
        expect(guard.recordRasterMs(8), isFalse);
      }
      // Sustained slow frames trigger once
      expect(guard.recordRasterMs(40), isFalse);
      expect(guard.recordRasterMs(45), isFalse);
      expect(guard.recordRasterMs(48), isFalse);
      expect(guard.recordRasterMs(50), isTrue);
      // Does not re-trigger after firing once
      expect(guard.recordRasterMs(60), isFalse);
    });
  });
}
