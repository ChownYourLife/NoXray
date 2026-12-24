// Frame-time benchmark. It runs the real interface with 1,220 made-up servers through scrolling,
// page switching, list rebuilds and the connecting animation, in a wide window and then a phone-sized
// one. The core never starts, and the bench keeps its data in a temporary folder, away from the app's
// own. On desktop it sizes its window itself; leave the window in front for the minute it runs. On a
// phone it runs the phone scenarios only; keep the screen on.
//
//   flutter run --profile -d macos -t tool/frame_bench.dart    (or -d windows, -d linux, or a phone)
//
// Each scenario prints a line with its frame count, how many frames went over the display's refresh
// budget, and build and raster times in ms (average, 90th percentile, worst). Frame counts depend on
// how often the system gives the window a vsync, which changes between runs, so compare the
// per-frame times. On macOS, tool/frame_bench_gpu.sh adds GPU time per frame.
//
// With --dart-define=BENCH_DIR=<dir>, the bench keeps its data and log in <dir> and waits for a file
// named <dir>/go before it starts.
import 'dart:async';
import 'dart:developer' as dev;
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:noxray/core/access_log.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/main.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/state/log_store.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/theme.dart';
import 'package:window_manager/window_manager.dart';

const _benchDir = String.fromEnvironment('BENCH_DIR');

class _BenchState extends AppState {
  void poke() => notifyListeners();

  void pushConnection(ConnectionEntry entry) {
    connections.add(entry);
    if (connections.length > 500) connections.removeRange(0, connections.length - 500);
    connectionsVersion.value++;
  }

  // Quitting the bench must leave the real app's connection alone: the app's own teardown stops any
  // TUN it finds running and restores the system DNS.
  @override
  Future<void> prepareForQuit() async {}
}

final _timings = <FrameTiming>[];
late _BenchState _state;
late String _dir;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (isDesktop) await windowManager.ensureInitialized();
  _dir = _benchDir.isEmpty ? Directory.systemTemp.createTempSync('noxray_bench').path : _benchDir;
  Paths.base = '$_dir/data';
  Directory(Paths.base).createSync(recursive: true);
  _state = _BenchState()
    ..store = _demoStore()
    ..ready = true;
  if (NX.glass) await GlassRefraction.load();
  SchedulerBinding.instance.addTimingsCallback(_timings.addAll);
  runApp(NoXrayApp(state: _state));
  if (isDesktop) {
    await windowManager.setSize(const Size(1280, 860));
    await windowManager.center();
    // Hidden or covered windows get no vsync, which would read as dropped frames, and macOS slows an app
    // that stays in the background (fewer vsyncs, slower frames).
    await windowManager.setAlwaysOnTop(true);
    await windowManager.focus();
  }
  while (_benchDir.isNotEmpty && !File('$_dir/go').existsSync()) {
    await _ms(200);
  }
  await _ms(1500);
  _log('BENCH refresh ${PlatformDispatcher.instance.views.first.display.refreshRate.toStringAsFixed(0)} Hz');

  await _scenario('idle', () => _ms(2000));
  if (isDesktop) await _wide();
  await _scenario('compact dashboard scroll', _scrollDownUp);
  await _scenario('compact dashboard connecting', _connecting);
  _tap('Servers');
  await _ms(800);
  await _scenario('compact servers scroll', _scrollDownUp);
  await _scenario('compact tab switching', () async {
    for (final s in ['Home', 'Subscriptions', 'Routing', 'Servers', 'Home']) {
      _tap(s);
      await _ms(450);
    }
  });

  _log('BENCH DONE');
  await stdout.flush();
  exit(0);
}

Future<void> _connecting() async {
  _state.status = ConnStatus.connecting;
  _state.poke();
  await _ms(2500);
  _state.status = ConnStatus.disconnected;
  _state.poke();
  await _ms(400);
}

/// Wide window (desktop layout), then a phone-sized one for the compact scenarios.
Future<void> _wide() async {
  await _scenario('wide dashboard scroll', _scrollDownUp);
  await _scenario('wide dashboard connecting', _connecting);
  await _go('Servers');
  await _scenario('wide servers scroll', _scrollDownUp);
  await _scenario('wide servers 30 rebuilds', () async {
    for (var i = 0; i < 30; i++) {
      _state.poke();
      await _ms(60);
    }
  });
  await _go('Settings');
  await _scenario('wide settings scroll', _scrollDownUp);
  await _go('Routing');
  await _scenario('wide routing scroll', _scrollDownUp);
  await _go('Connections');
  await _scenario('wide connections live updates', _liveConnectionsUpdates);
  await _scenario('wide connections scroll', _scrollDownUp);
  await _go('Logs');
  await _scenario('wide logs live updates', _liveLogsUpdates);
  await _go('Dashboard');
  await _scenario('wide page switching', () async {
    for (final s in ['Servers', 'Subscriptions', 'Chains', 'Routing', 'Connections', 'Logs', 'Settings', 'Dashboard']) {
      _tap(s);
      await _ms(450);
    }
  });

  // Phone-sized window (compact layout with the floating tab bar).
  await windowManager.setSize(const Size(420, 880));
  await _ms(1200);
}

Future<void> _liveConnectionsUpdates() async {
  const hosts = ['api.github.com', 'cdn.example.net', 'video.example.org', 'auth.example.com', 'dns.google'];
  const apps = ['Browser', 'curl', 'Telegram', 'Code'];
  const routes = ['proxy', 'direct', 'block'];
  for (var batch = 0; batch < 16; batch++) {
    for (var j = 0; j < 25; j++) {
      final n = batch * 25 + j;
      _state.pushConnection(ConnectionEntry(
        time: DateTime.now(),
        network: n % 5 == 0 ? 'udp' : 'tcp',
        host: hosts[n % hosts.length],
        port: n % 5 == 0 ? 443 : (n % 2 == 0 ? 443 : 80),
        inbound: 'http-in',
        outbound: routes[n % routes.length],
        sourceHost: '127.0.0.1',
        sourcePort: 40000 + (n % 20000),
        app: apps[n % apps.length],
      ));
    }
    await _ms(150);
  }
}

Future<void> _liveLogsUpdates() async {
  for (var batch = 0; batch < 25; batch++) {
    for (var j = 0; j < 40; j++) {
      final n = batch * 40 + j;
      final level = switch (n % 10) {
        0 => LogLevel.warning,
        9 => LogLevel.error,
        _ => LogLevel.info,
      };
      _state.logs.add('bench[$n] accepted tcp:node${n % 20}.example.com:443 [http-in -> proxy]', level);
    }
    await _ms(100);
  }
}

/// To the console (logcat on a phone) and to `<dir>/bench.log`, which the GPU script reads.
void _log(String line) {
  debugPrint(line);
  File('$_dir/bench.log').writeAsStringSync('$line\n', mode: FileMode.append, flush: true);
}

/// A scenario's start or end on the wall clock, for frame_bench_gpu.py to find it in the GPU trace.
void _mark(String edge, String name) =>
    File('$_dir/bench.log').writeAsStringSync('BENCH-T $edge ${DateTime.now().microsecondsSinceEpoch} $name\n',
        mode: FileMode.append, flush: true);

Future<void> _ms(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

Future<void> _go(String section) async {
  _tap(section);
  await _ms(900);
}

Future<void> _scenario(String name, Future<void> Function() body) async {
  await _ms(600);
  // Frame timings use the timeline clock.
  final start = dev.Timeline.now;
  _mark('start', name);
  final watch = Stopwatch()..start();
  await body();
  final seconds = watch.elapsedMilliseconds / 1000;
  final end = dev.Timeline.now;
  _mark('end', name);
  await _ms(1500); // FrameTimings arrive in batches.
  final frames = _timings.where((t) {
    final vsync = t.timestampInMicroseconds(FramePhase.vsyncStart);
    return vsync >= start && vsync <= end;
  }).toList();
  _timings.clear();
  final budget = 1e6 / PlatformDispatcher.instance.views.first.display.refreshRate;
  double ms(Duration d) => d.inMicroseconds / 1000;
  final build = frames.map((t) => ms(t.buildDuration)).toList()..sort();
  final raster = frames.map((t) => ms(t.rasterDuration)).toList()..sort();
  final slow = frames.where((t) => t.totalSpan.inMicroseconds > budget).length;
  String stats(List<double> v) => v.isEmpty
      ? '-'
      : 'avg ${(v.reduce((a, b) => a + b) / v.length).toStringAsFixed(2)} '
          'p90 ${v[math.min(v.length - 1, (v.length * 0.9).floor())].toStringAsFixed(2)} '
          'max ${v.last.toStringAsFixed(2)}';
  _log('BENCH | $name | ${frames.length} frames in ${seconds.toStringAsFixed(1)} s '
      '(${(frames.length / seconds).toStringAsFixed(0)} fps) | over budget $slow | '
      'build ${stats(build)} | raster ${stats(raster)}');
}

Future<void> _scrollDownUp() async {
  final position = _mainScroll();
  if (position == null) {
    _log('BENCH no scrollable');
    return;
  }
  final extent = math.min(position.maxScrollExtent, 2400.0);
  await position.animateTo(extent, duration: const Duration(milliseconds: 1600), curve: Curves.linear);
  await position.animateTo(0, duration: const Duration(milliseconds: 1600), curve: Curves.linear);
}

/// The vertical scrollable with the largest viewport: the page.
ScrollPosition? _mainScroll() {
  ScrollPosition? best;
  var area = 0.0;
  void visit(Element e) {
    if (e is StatefulElement && e.state is ScrollableState) {
      final position = (e.state as ScrollableState).position;
      final box = e.renderObject;
      if (position.axis == Axis.vertical &&
          box is RenderBox &&
          box.hasSize &&
          position.hasContentDimensions &&
          position.maxScrollExtent > 0) {
        final a = box.size.width * box.size.height;
        if (a > area) {
          area = a;
          best = position;
        }
      }
    }
    e.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  return best;
}

var _pointer = 1;

/// Taps the last text on screen that reads [label] (the sidebar and tab bar paint after the page).
void _tap(String label) {
  RenderBox? target;
  void visit(Element e) {
    final w = e.widget;
    if (w is RichText && w.text.toPlainText() == label) {
      final box = e.renderObject;
      if (box is RenderBox && box.hasSize && box.attached) target = box;
    }
    e.visitChildElements(visit);
  }

  WidgetsBinding.instance.rootElement?.visitChildElements(visit);
  final box = target;
  if (box == null) {
    _log('BENCH no "$label" to tap');
    return;
  }
  final at = box.localToGlobal(box.size.center(Offset.zero));
  final id = _pointer++;
  GestureBinding.instance.handlePointerEvent(PointerDownEvent(pointer: id, position: at));
  GestureBinding.instance.handlePointerEvent(PointerUpEvent(pointer: id, position: at));
}

AppStore _demoStore() {
  final store = AppStore();
  final flags = ['🇩🇪', '🇳🇱', '🇫🇮', '🇺🇸', '🇬🇧', '🇫🇷', '🇸🇪', '🇯🇵'];
  for (var s = 0; s < 3; s++) {
    final sub = ProxySubscription()
      ..name = 'Provider ${s + 1}'
      ..url = 'https://sub${s + 1}.example.com/link'
      ..lastUpdated = DateTime.now().subtract(Duration(hours: s + 1))
      ..totalBytes = 100 * 1024 * 1024 * 1024
      ..downloadBytes = 30 * 1024 * 1024 * 1024
      ..uploadBytes = 2 * 1024 * 1024 * 1024
      ..expiresAt = DateTime.now().add(Duration(days: 20 + s));
    store.subscriptions.add(sub);
    for (var i = 0; i < 400; i++) {
      store.nodes.add(Node()
        ..name = '${flags[i % flags.length]} Server ${s + 1}-${i + 1} | VLESS Reality'
        ..address = 'node$i.sub$s.example.com'
        ..port = 443
        ..uuid = '00000000-0000-4000-8000-${i.toString().padLeft(12, '0')}'
        ..subscriptionID = sub.id);
    }
  }
  for (var i = 0; i < 20; i++) {
    store.nodes.add(Node()
      ..name = 'Manual ${i + 1}'
      ..address = 'manual$i.example.com'
      ..uuid = '11111111-0000-4000-8000-${i.toString().padLeft(12, '0')}');
  }
  for (var i = 0; i < 4; i++) {
    store.chains.add(ProxyChain()
      ..name = 'Chain ${i + 1}'
      ..hops = [store.nodes[i].id, store.nodes[i + 10].id]);
  }
  for (var i = 0; i < 30; i++) {
    store.routing.rules.add(RoutingRule()
      ..name = 'Rule ${i + 1}'
      ..domains = ['domain:site$i.example.com', 'geosite:category-ads']
      ..enabled = i.isEven);
  }
  store.selected = Target.node(store.nodes[3].id);
  return store;
}
