// The quick check after adding servers (AppState.pickFastest) must end within 3 seconds, however
// many servers there are. Runs against the real core in build/core/; skipped when it isn't built.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/platform/core_manager.dart';
import 'package:noxray/platform/engine.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';

void main() {
  final core = File('build/core/${CoreManager.platformFolder}/${Paths.xrayName}');

  test('spam ping of 40 silent servers ends within 3 seconds', () async {
    addTearDown(LatencyTester.shutdown);
    Paths.base = Directory.systemTemp.createTempSync('noxray').path;
    // 10.255.255.1 never answers, so every request runs into the timeout. 40 servers are two batches.
    final nodes = [for (var i = 0; i < 40; i++) ProxyLink.parse('trojan://p@10.255.255.1:${1000 + i}#n$i')];
    final store = AppStore()..nodes = nodes;
    final watch = Stopwatch()..start();
    final results = await LatencyTester.realDelay(
      store: store,
      targets: [for (final n in nodes) Target.node(n.id)],
      xrayPath: core.path,
      launchThroughHelper: false,
      log: (_) {},
      rounds: 5,
      timeout: AppState.pickFastestTimeout,
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 3)));
    expect(results.values.map((r) => r.error), everyElement('Timeout'));
  }, skip: core.existsSync() ? false : 'build the core first (tool/build_core.sh)');
}
