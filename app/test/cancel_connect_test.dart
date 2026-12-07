// Pressing the connect button again while connecting cancels at once, instead of waiting out
// Xray's 30-second config check. Needs a fake core that hangs:
//   printf '#!/bin/sh\nsleep 60\n' > /tmp/hang && chmod +x /tmp/hang
//   NOXRAY_CORE=/tmp/hang flutter test test/cancel_connect_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/share_link.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';

void main() {
  final core = Platform.environment['NOXRAY_CORE'];

  test('disconnect while connecting cancels within a second', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-cancel').path;
    final state = AppState();
    final node = ProxyLink.parse('trojan://p@a.example:443#A');
    state.store
      ..nodes = [node]
      ..selected = Target.node(node.id)
      ..settings.captureMode = CaptureMode.manual;

    final connecting = state.connect();
    while (state.status != ConnStatus.connecting) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));

    final watch = Stopwatch()..start();
    await state.disconnect();
    await connecting;
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    expect(state.status, ConnStatus.disconnected);
    expect(state.failureMessage, isNull);
  }, skip: core == null ? 'set NOXRAY_CORE to a core that hangs (see the top of this file)' : null);
}
