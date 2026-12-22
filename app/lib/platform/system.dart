// Files, processes and sockets: the small pieces every platform service builds on.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/util.dart' show localProxyPassword;

bool get isDesktop => Platform.isMacOS || Platform.isWindows || Platform.isLinux;
bool get isMobile => Platform.isAndroid || Platform.isIOS;

/// Where [httpGet] can go through NoXray's own HTTP inbound.
bool get supportsLocalProxy => isDesktop || Platform.isAndroid;

/// Where NoXray keeps its files.
class Paths {
  static late String base;

  static Future<void> init() async {
    if (Platform.isMacOS) {
      // The same folder as the Swift build, so servers, settings, core and geo files carry over.
      base = p.join(Platform.environment['HOME'] ?? '', 'Library', 'Application Support', 'NoXray');
    } else {
      base = (await getApplicationSupportDirectory()).path;
    }
    Directory(base).createSync(recursive: true);
  }

  static String get stateFile => p.join(base, 'state.json');
  static String get trafficFile => p.join(base, 'traffic.json');
  static String get assetsDir => _ensure(p.join(base, 'assets'));

  /// Generated configs contain credentials, so this folder is private (0700).
  static String get runDir => _ensure(p.join(base, 'run'), private: true);

  /// One folder per Tailscale server, with the device's private keys.
  static String get tailscaleDir => _ensure(p.join(base, 'tailscale'), private: true);

  /// Android: Xray's local HTTP proxy and metrics (see XrayConfigBuilder.buildMain's socketDir).
  static String get httpSocket => p.join(runDir, 'http.sock');
  static String get metricsSocket => p.join(runDir, 'metrics.sock');

  /// Xray won't listen where a crashed run left a socket file.
  static void deleteSockets() {
    for (final path in [httpSocket, metricsSocket]) {
      try {
        File(path).deleteSync();
      } on FileSystemException {
        // Not there.
      }
    }
  }

  /// An HttpClient whose connections all go to the Unix socket at [path] (the proxy or server
  /// address it is given is ignored).
  static HttpClient unixClient(String path) => HttpClient()
    ..connectionFactory = (uri, proxyHost, proxyPort) =>
        Socket.startConnect(InternetAddress(path, type: InternetAddressType.unix), 0);
  static String get mainConfig => p.join(runDir, 'config.json');
  static String get pidFile => p.join(runDir, 'xray.pid');

  /// Exists while NoXray has changed the system proxy (cleaned up after a crash).
  static String get proxyMarker => p.join(runDir, 'system-proxy-applied');

  static const helperInstallPath = '/Library/PrivilegedHelperTools/io.github.chownyourlife.noxray.helper';

  static String get xrayName => Platform.isWindows ? 'xray.exe' : 'xray';

  /// NoXray.app/Contents/Resources on macOS, the executable's folder elsewhere.
  static String get resourcesDir {
    final exeDir = File(Platform.resolvedExecutable).parent;
    return Platform.isMacOS ? p.join(exeDir.parent.path, 'Resources') : exeDir.path;
  }

  /// NoXrayHelper inside the app bundle (or $NOXRAY_HELPER while developing).
  static String? get bundledHelper {
    if (!Platform.isMacOS) return null;
    for (final candidate in [p.join(resourcesDir, 'NoXrayHelper'), Platform.environment['NOXRAY_HELPER']]) {
      if (candidate != null && File(candidate).existsSync()) return candidate;
    }
    return null;
  }

  static String get bundledCoreDir => p.join(resourcesDir, 'core');

  static String _ensure(String path, {bool private = false}) {
    final dir = Directory(path);
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
      if (private && (Platform.isMacOS || Platform.isLinux)) Process.runSync('chmod', ['700', path]);
    }
    return path;
  }

  /// Writes a file readable only by the current user, atomically.
  static Future<void> writePrivate(String path, String text) async {
    final temporary = File('$path.tmp');
    await temporary.writeAsString(text, flush: true);
    if (Platform.isMacOS || Platform.isLinux) await Process.run('chmod', ['600', temporary.path]);
    await temporary.rename(path);
  }
}

class RunResult {
  const RunResult(this.code, this.stdout, this.stderr);
  final int code;
  final String stdout;
  final String stderr;
  bool get ok => code == 0;
  String get output => '$stdout\n$stderr'.trim();
}

/// Runs a program and collects its output. Never throws: a missing program gives code -1,
/// a timeout -2.
Future<RunResult> runCommand(
  String executable,
  List<String> arguments, {
  Map<String, String>? environment,
  Duration timeout = const Duration(seconds: 30),
  String? input,
}) async {
  final Process process;
  try {
    process = await Process.start(executable, arguments, environment: environment);
  } on ProcessException catch (e) {
    return RunResult(-1, '', e.message);
  }
  if (input != null) process.stdin.write(input);
  unawaited(process.stdin.close().catchError((_) {}));
  final out = process.stdout.transform(const Utf8Decoder(allowMalformed: true)).join();
  final err = process.stderr.transform(const Utf8Decoder(allowMalformed: true)).join();
  int code;
  try {
    code = await process.exitCode.timeout(timeout);
  } on TimeoutException {
    process.kill(ProcessSignal.sigkill);
    code = -2;
  }
  return RunResult(code, await out, await err);
}

/// Single-quotes a value for /bin/sh.
String shellQuote(String value) => "'${value.replaceAll("'", "'\\''")}'";

class Net {
  /// Distinct ports that are free right now (all bound at once, so they can't collide).
  static Future<List<int>> freePorts(int count, {bool udp = false}) async {
    final sockets = <ServerSocket>[];
    try {
      for (var i = 0; sockets.length < count && i < count + 10; i++) {
        final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        if (udp && !await udpPortAvailable(socket.port)) {
          await socket.close();
          continue;
        }
        sockets.add(socket);
      }
    } on SocketException {
      // Return what we got.
    }
    final ports = sockets.map((s) => s.port).toList();
    for (final socket in sockets) {
      await socket.close();
    }
    return ports;
  }

  /// SOCKS needs both protocols on the same port to forward DNS.
  static Future<bool> udpPortAvailable(int port) async {
    try {
      (await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, port, reuseAddress: false)).close();
      return true;
    } on SocketException {
      return false;
    }
  }

  /// True if something accepts TCP connections on 127.0.0.1:[port].
  static Future<bool> isPortOpen(int port) async {
    if (port < 1 || port > 65535) return false;
    try {
      final socket = await Socket.connect(InternetAddress.loopbackIPv4, port,
          timeout: const Duration(milliseconds: 400));
      socket.destroy();
      return true;
    } on Object {
      return false;
    }
  }

  static Future<bool> waitForPort(int port, Duration timeout) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (await isPortOpen(port)) return true;
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
    return isPortOpen(port);
  }
}

class HttpResult {
  HttpResult(this.status, this.body, this.headers);
  final int status;
  final Uint8List body;
  final HttpHeaders headers;
  bool get ok => status >= 200 && status < 300;
}

/// GET with an optional local HTTP proxy (NoXray's own inbound). Never uses the system proxy.
Future<HttpResult> httpGet(
  Uri url, {
  int? proxyPort,
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 60),
}) async {
  // Android's local proxy is a Unix socket (see Paths.httpSocket).
  final client = (Platform.isAndroid && proxyPort != null ? Paths.unixClient(Paths.httpSocket) : HttpClient())
    ..connectionTimeout = const Duration(seconds: 20)
    ..userAgent = 'NoXray'
    ..findProxy = (_) => proxyPort == null
        ? 'DIRECT'
        : 'PROXY noxray:$localProxyPassword@127.0.0.1:$proxyPort'; // inbounds without a password ignore it
  try {
    final request = await client.getUrl(url).timeout(timeout);
    headers.forEach(request.headers.set);
    final response = await request.close().timeout(timeout);
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(timeout)) {
      builder.add(chunk);
    }
    return HttpResult(response.statusCode, builder.takeBytes(), response.headers);
  } finally {
    client.close(force: true);
  }
}
