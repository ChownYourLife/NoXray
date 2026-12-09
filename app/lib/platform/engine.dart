// Running Xray on desktop: the long-running core, real-delay tests, traffic counters,
// subscription downloads and certificate pins.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../core/config_builder.dart';
import '../core/models.dart';
import '../core/subscription.dart';
import '../core/util.dart';
import 'core_manager.dart';
import 'mobile_vpn.dart';
import 'system.dart';

/// Owns the long-running Xray process and streams its output line by line.
class CoreProcess {
  void Function(String line)? onLine;

  /// Called when the process exits: (exit code, stop was requested).
  void Function(int code, bool requested)? onExit;

  Process? _process;
  bool _stopRequested = false;

  bool get isRunning => _process != null;
  int? get pid => _process?.pid;

  Future<void> start(String executable, List<String> arguments, {Map<String, String>? environment}) async {
    final existing = _process;
    if (existing != null) {
      _stopRequested = true;
      existing.kill();
    }
    final process = await Process.start(executable, arguments, environment: environment);
    _stopRequested = false;
    _process = process;
    unawaited(process.stdin.close().catchError((_) {}));
    for (final stream in [process.stdout, process.stderr]) {
      stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) => onLine?.call(line), onError: (_) {});
    }
    unawaited(process.exitCode.then((code) {
      // Ignore exits of a process that has already been replaced.
      if (!identical(_process, process)) return;
      final requested = _stopRequested;
      _process = null;
      onExit?.call(code, requested);
    }));
  }

  /// Marks the next exit as intentional (call before killing Xray by other means).
  void prepareToStop() => _stopRequested = true;

  /// SIGTERM, then SIGKILL after [timeout].
  Future<void> stop({Duration timeout = const Duration(milliseconds: 2500)}) async {
    final process = _process;
    if (process == null) return;
    _stopRequested = true;
    process.kill();
    try {
      await process.exitCode.timeout(timeout);
    } on TimeoutException {
      process.kill(ProcessSignal.sigkill);
    }
  }
}

class LatencyResult {
  LatencyResult.success(int this.milliseconds) : error = null;
  LatencyResult.failure(String this.error) : milliseconds = null;

  final int? milliseconds;
  final String? error;
  final DateTime date = DateTime.now();
}

class LatencyTester {
  /// "Real delay": a temporary Xray with one HTTP inbound per server, and a timed request
  /// through each of them. This measures the full path (handshake, TLS, upstream), like v2rayN.
  /// [tun]: set while TUN mode runs, so the test connects around the TUN. On Android the test core
  /// runs inside the app (MobileVpn.startTest) and [xrayPath] is unused. [timeout] overrides the
  /// per-request timeout from the settings.
  static Future<Map<String, LatencyResult>> realDelay({
    required AppStore store,
    required List<Target> targets,
    required String xrayPath,
    required bool launchThroughHelper,
    TunContext? tun,
    required void Function(String) log,
    int rounds = 1,
    Duration? timeout,
  }) async {
    final results = <String, LatencyResult>{};
    final url = Uri.tryParse(store.settings.latencyTestURL) ?? Uri.parse('https://www.gstatic.com/generate_204');
    final wait = timeout ?? Duration(seconds: store.settings.latencyTimeout < 2 ? 2 : store.settings.latencyTimeout);
    // All ports at once, so batches running side by side never get the same one.
    final allPorts = await Net.freePorts(targets.length);
    if (allPorts.length != targets.length) {
      for (final t in targets) {
        results[t.id] = LatencyResult.failure('No free local ports');
      }
      return results;
    }
    // Batches run side by side, so a test takes about one timeout however many servers there are.
    const batchSize = 32;
    Future<void> runBatch(int start) async {
      final end = start + batchSize > targets.length ? targets.length : start + batchSize;
      final batch = targets.sublist(start, end);
      final ports = allPorts.sublist(start, end);
      final built = XrayConfigBuilder(store).buildLatencyTest(
        [for (var i = 0; i < batch.length; i++) (batch[i], ports[i])],
        tun: tun,
      );
      built.failures.forEach((index, message) => results[batch[index].id] = LatencyResult.failure(message));
      final testable = [for (var i = 0; i < batch.length; i++) if (!built.failures.containsKey(i)) i];
      if (testable.isEmpty) return;

      if (Platform.isAndroid) {
        final id = newId();
        try {
          final error = await MobileVpn.startTest(id: id, config: jsonEncode(built.config), assets: Paths.assetsDir);
          if (error != null) {
            log('Latency test: Xray didn\'t start. $error');
            for (final i in testable) {
              results[batch[i].id] = LatencyResult.failure('Test core failed to start');
            }
            return;
          }
          final measured = await Future.wait(testable.map((i) => burst(url, ports[i], wait, rounds)));
          for (var k = 0; k < testable.length; k++) {
            results[batch[testable[k]].id] = measured[k];
          }
        } finally {
          await MobileVpn.stopTest(id);
        }
        return;
      }

      final configPath = p.join(Paths.runDir, 'test-${newId()}.json');
      await Paths.writePrivate(configPath, jsonEncode(built.config));
      Process? process;
      try {
        process = launchThroughHelper
            ? await Process.start('/usr/bin/sudo',
                ['-n', Paths.helperInstallPath, 'launch-core', xrayPath, configPath, Paths.assetsDir])
            : await Process.start(CoreManager.runnable(xrayPath), ['run', '-c', configPath],
                environment: {'XRAY_LOCATION_ASSET': Paths.assetsDir});
        final output = StringBuffer();
        process.stdout.transform(const Utf8Decoder(allowMalformed: true)).listen(output.write, onError: (_) {});
        process.stderr.transform(const Utf8Decoder(allowMalformed: true)).listen(output.write, onError: (_) {});
        var exited = false;
        unawaited(process.exitCode.then((_) => exited = true));
        final ready = await Net.waitForPort(ports[testable.first], const Duration(seconds: 5));
        if (!ready || exited) {
          log('Latency test: Xray didn\'t start. ${output.toString().trim()}');
          for (final i in testable) {
            results[batch[i].id] = LatencyResult.failure('Test core failed to start');
          }
          return;
        }
        final measured = await Future.wait(testable.map((i) => burst(url, ports[i], wait, rounds)));
        for (var k = 0; k < testable.length; k++) {
          results[batch[testable[k]].id] = measured[k];
        }
      } on ProcessException {
        for (final i in testable) {
          results[batch[i].id] = LatencyResult.failure('Couldn\'t start Xray');
        }
      } finally {
        if (process != null) await _stop(process, configPath);
        try {
          File(configPath).deleteSync();
        } on FileSystemException {
          // ignore
        }
      }
    }

    await Future.wait([for (var start = 0; start < targets.length; start += batchSize) runBatch(start)]);
    return results;
  }

  /// The test core runs as the current user even when started through sudo, so it's also
  /// stopped by matching its unique config path.
  static Future<void> _stop(Process process, String configPath) async {
    process.kill();
    if (!Platform.isWindows) await runCommand('pkill', ['-f', configPath], timeout: const Duration(seconds: 5));
    try {
      await process.exitCode.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      if (!Platform.isWindows) await runCommand('pkill', ['-9', '-f', configPath]);
      process.kill(ProcessSignal.sigkill);
    }
  }

  /// [rounds] requests started 200 ms apart (five fit in one second), reduced to their median.
  static Future<LatencyResult> burst(Uri url, int proxyPort, Duration timeout, int rounds) async => median(await Future.wait([
        for (var i = 0; i < rounds; i++)
          Future<void>.delayed(Duration(milliseconds: 200 * i)).then((_) => measure(url, proxyPort, timeout)),
      ]));

  /// Median of the answered requests (the upper one of the middle two for an even count),
  /// or the first failure when none answered.
  static LatencyResult median(List<LatencyResult> results) {
    final ms = [for (final r in results) if (r.milliseconds != null) r.milliseconds!]..sort();
    return ms.isEmpty ? results.first : LatencyResult.success(ms[ms.length ~/ 2]);
  }

  static Future<LatencyResult> measure(Uri url, int proxyPort, Duration timeout) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = ((_) => 'PROXY 127.0.0.1:$proxyPort');
    final stopwatch = Stopwatch()..start();
    try {
      // One deadline for the whole request.
      final code = await () async {
        final request = await client.getUrl(url);
        request.followRedirects = false;
        final response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      }()
          .timeout(timeout);
      return code >= 200 && code < 400
          ? LatencyResult.success(stopwatch.elapsedMilliseconds)
          : LatencyResult.failure('HTTP $code');
    } on TimeoutException {
      return LatencyResult.failure('Timeout');
    } on Object {
      return LatencyResult.failure('Failed');
    } finally {
      client.close(force: true);
    }
  }
}

/// Polls Xray's metrics endpoint (/debug/vars) once a second for traffic counters.
class TrafficMonitor extends ChangeNotifier {
  /// Bytes per second through the proxy.
  double upload = 0;
  double download = 0;

  /// Bytes per second sent directly (bypass rules).
  double directUpload = 0;
  double directDownload = 0;

  /// Totals since the core started.
  int totalUpload = 0;
  int totalDownload = 0;
  int totalDirect = 0;

  Timer? _timer;
  HttpClient? _client;
  ({DateTime date, int up, int down, int directUp, int directDown})? _previous;

  /// Polls 127.0.0.1:[port], or the Unix socket at [socket] (Android).
  void start(int? port, {String? socket}) {
    stop();
    if (port == null && socket == null) return;
    _client = (socket == null ? HttpClient() : Paths.unixClient(socket))
      ..connectionTimeout = const Duration(seconds: 2)
      ..findProxy = ((_) => 'DIRECT');
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _poll(port ?? 80));
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
    _client?.close(force: true);
    _client = null;
    _previous = null;
    upload = download = directUpload = directDownload = 0;
    notifyListeners();
  }

  Future<void> _poll(int port) async {
    final client = _client;
    if (client == null) return;
    Object? json;
    try {
      final request = await client.getUrl(Uri.parse('http://127.0.0.1:$port/debug/vars'));
      final response = await request.close().timeout(const Duration(seconds: 2));
      json = jsonDecode(await response.transform(utf8.decoder).join());
    } on Object {
      return;
    }
    final outbound = at(json, ['stats', 'outbound']);
    if (outbound is! Map) return;
    var up = 0, down = 0, directUp = 0, directDown = 0;
    outbound.forEach((key, value) {
      final u = at(value, ['uplink']);
      final d = at(value, ['downlink']);
      final uplink = u is int ? u : 0;
      final downlink = d is int ? d : 0;
      final tag = '$key';
      if (tag == XrayConfigBuilder.directTag) {
        directUp += uplink;
        directDown += downlink;
      } else if (tag == XrayConfigBuilder.blockTag ||
          tag == XrayConfigBuilder.dnsTag ||
          tag.contains('-hop') ||
          tag.contains('~')) {
        // Chain hops and helper outbounds would double count; DNS is answered locally.
      } else {
        up += uplink;
        down += downlink;
      }
    });
    final now = DateTime.now();
    final previous = _previous;
    if (previous != null) {
      final elapsed = now.difference(previous.date).inMilliseconds / 1000;
      if (elapsed > 0.2) {
        upload = ((up - previous.up) / elapsed).clamp(0, double.infinity).toDouble();
        download = ((down - previous.down) / elapsed).clamp(0, double.infinity).toDouble();
        directUpload = ((directUp - previous.directUp) / elapsed).clamp(0, double.infinity).toDouble();
        directDownload = ((directDown - previous.directDown) / elapsed).clamp(0, double.infinity).toDouble();
      }
    }
    _previous = (date: now, up: up, down: down, directUp: directUp, directDown: directDown);
    totalUpload = up;
    totalDownload = down;
    totalDirect = directUp + directDown;
    notifyListeners();
  }
}

class SubscriptionResponse {
  SubscriptionResponse(this.body, this.usage, this.title);
  final List<int> body;
  final SubscriptionUsage? usage;
  final String? title;
}

class SubscriptionFetcher {
  /// Downloads a subscription. [proxyPort] routes the request through NoXray's own HTTP inbound.
  static Future<SubscriptionResponse> fetch(Uri url, {required String userAgent, int? proxyPort}) async {
    final result = await httpGet(url,
        proxyPort: proxyPort,
        headers: {'User-Agent': userAgent, 'Accept': '*/*'},
        timeout: const Duration(seconds: 45));
    if (!result.ok) throw NxError('The server answered HTTP ${result.status}.');
    final info = result.headers.value('subscription-userinfo');
    final title = result.headers.value('profile-title');
    return SubscriptionResponse(
      result.body,
      info == null ? null : SubscriptionDecoder.parseUserInfo(info),
      title == null ? null : SubscriptionDecoder.decodeProfileTitle(title),
    );
  }
}

class CertificatePin {
  /// SHA-256 of the server's leaf certificate (for `pinnedPeerCertSha256`).
  static Future<String> leafSha256(String host, int port, {String serverName = ''}) async {
    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 10));
    final secure = await SecureSocket.secure(
      socket,
      host: serverName.isEmpty ? host : serverName,
      onBadCertificate: (_) => true,
    ).timeout(const Duration(seconds: 10));
    try {
      final certificate = secure.peerCertificate;
      if (certificate == null) throw NxError('The server didn\'t send a certificate.');
      return sha256.convert(certificate.der).toString();
    } finally {
      secure.destroy();
    }
  }
}
