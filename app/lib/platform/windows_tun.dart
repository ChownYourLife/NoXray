// TUN on Windows, used by per-app mode: a second Xray, started with administrator rights
// (one UAC prompt per start), owns a Wintun adapter and sends the chosen apps, and the system's
// DNS queries, to NoXray's own Xray over SOCKS. Everything else leaves directly.
//
// An app without administrator rights can't stop an elevated process, so the elevated side is a
// small PowerShell watchdog: it stops Xray when NoXray asks (a stop file), when NoXray exits, or
// when Xray itself exits.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/config_builder.dart';
import '../core/util.dart';
import '../l10n/l10n.dart';
import 'core_manager.dart';
import 'system.dart';
import 'system_proxy.dart' show WindowsProcesses;

class WindowsTun {
  static const interfaceName = 'NoXray';
  static const _gateway = '198.18.0.1/30';
  static const dnsAddress = XrayConfigBuilder.tunDNSAddress;

  static String get _dir => Paths.runDir;
  static String get _config => p.join(_dir, 'tun.json');
  static String get _script => p.join(_dir, 'tun.ps1');
  static String get _pidFile => p.join(_dir, 'tun.pid');
  static String get _readyFile => p.join(_dir, 'tun.ready');
  static String get _stopFile => p.join(_dir, 'tun.stop');
  static String get _log => p.join(_dir, 'tun.log');
  static String get _errorLog => p.join(_dir, 'tun.err.log');

  /// The adapter driver, which Xray loads from its own folder.
  static bool wintunPresent(String xray) => File(p.join(p.dirname(xray), 'wintun.dll')).existsSync();

  static Json config({required int socksPort, required int mtu, required String logLevel, required List<String> apps}) => {
        'log': {'loglevel': logLevel, 'access': 'none'},
        'inbounds': [
          {
            'tag': 'tun-in',
            'protocol': 'tun',
            'settings': {
              'name': interfaceName,
              'mtu': mtu,
              'gateway': [_gateway],
              'dns': [dnsAddress],
              'autoSystemRoutingTable': ['0.0.0.0/0'],
              'autoOutboundsInterface': 'auto',
              // Windows also asks the other interfaces' DNS servers; this keeps every query in the TUN.
              'autoSystemWfpBlockLeak': ['dns'],
            },
          },
        ],
        'outbounds': [
          {
            'tag': 'noxray',
            'protocol': 'socks',
            'settings': {
              'servers': [
                {'address': '127.0.0.1', 'port': socksPort},
              ],
            },
          },
          {'tag': 'direct', 'protocol': 'freedom'},
        ],
        'routing': {
          'rules': [
            // NoXray's own Xray runs from this same file: its connections to the servers must not loop back.
            {
              'process': ['xray/'],
              'outboundTag': 'direct',
            },
            {
              'ip': ['$dnsAddress/32'],
              'outboundTag': 'noxray',
            },
            {'process': apps, 'outboundTag': 'noxray'},
            {'network': 'tcp,udp', 'outboundTag': 'direct'},
          ],
        },
      };

  static String _ps(String value) => "'${value.replaceAll("'", "''")}'";

  static String _watchdog(String exe) {
    final files = [_pidFile, _readyFile, _stopFile].map(_ps).join(',');
    return '''
\$env:XRAY_LOCATION_ASSET = ${_ps(Paths.assetsDir)}
Remove-Item -LiteralPath $files -ErrorAction SilentlyContinue
\$xray = Start-Process -FilePath ${_ps(exe)} -ArgumentList @('run', '-c', ${_ps('"$_config"')}) -NoNewWindow -PassThru -RedirectStandardOutput ${_ps(_log)} -RedirectStandardError ${_ps(_errorLog)}
Set-Content -LiteralPath ${_ps(_pidFile)} -Value \$xray.Id
try {
  \$deadline = (Get-Date).AddSeconds(20)
  while (-not \$xray.HasExited -and (Get-Date) -lt \$deadline) {
    if (Get-NetIPAddress -InterfaceAlias ${_ps(interfaceName)} -IPAddress ${_ps(_gateway.split('/').first)} -ErrorAction SilentlyContinue) {
      Set-Content -LiteralPath ${_ps(_readyFile)} -Value ok
      break
    }
    Start-Sleep -Milliseconds 300
  }
  while (-not \$xray.HasExited -and -not (Test-Path -LiteralPath ${_ps(_stopFile)}) -and (Get-Process -Id $pid -ErrorAction SilentlyContinue)) {
    Start-Sleep -Milliseconds 500
  }
} finally {
  # shortcut: a forced stop skips Xray's own cleanup; Wintun, the routes and the WFP filters go with the process anyway.
  if (-not \$xray.HasExited) { Stop-Process -Id \$xray.Id -Force -ErrorAction SilentlyContinue }
  Remove-Item -LiteralPath $files -ErrorAction SilentlyContinue
}
''';
  }

  static int? _pid() {
    try {
      return int.tryParse(File(_pidFile).readAsStringSync().trim());
    } on FileSystemException {
      return null;
    }
  }

  static Future<bool> isRunning() async {
    final pid = _pid();
    if (pid == null) return false;
    // FFI, not tasklist: polled every few seconds, and a console program flashes a window each time.
    // Checking the image also guards against the pid being reused.
    return WindowsProcesses.imagePath(pid)?.toLowerCase().endsWith('xray.exe') ?? false;
  }

  /// Writes the config and the watchdog, then starts them elevated (UAC prompt) and waits for the adapter.
  static Future<void> start(
      {required String xray, required int socksPort, required int mtu, required String logLevel, required List<String> apps}) async {
    await stop();
    final exe = CoreManager.runnable(xray);
    await Paths.writePrivate(_config, jsonEncode(config(socksPort: socksPort, mtu: mtu, logLevel: logLevel, apps: apps)));
    // BOM: Windows PowerShell 5.1 reads BOM-less scripts in the ANSI code page, garbling non-ASCII paths.
    await Paths.writePrivate(_script, '\uFEFF${_watchdog(exe)}');
    final launch = await runCommand('powershell', [
      '-NoProfile', '-NonInteractive', '-Command', //
      "Start-Process -FilePath powershell -Verb RunAs -WindowStyle Hidden -ArgumentList "
          "'-NoProfile','-ExecutionPolicy','Bypass','-File',${_ps('"$_script"')}",
    ], timeout: const Duration(minutes: 2));
    if (!launch.ok) throw NxError(tr("Windows didn't give NoXray administrator rights for TUN."));

    final started = DateTime.now();
    while (DateTime.now().difference(started) < const Duration(seconds: 25)) {
      if (File(_readyFile).existsSync()) return;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      // The watchdog writes the pid file at once and removes it when Xray exits.
      if (DateTime.now().difference(started) > const Duration(seconds: 5) && _pid() == null) break;
    }
    await stop();
    final tail = logTail(6).join('\n');
    throw NxError(tr("Xray couldn't create the TUN adapter.") + (tail.isEmpty ? '' : '\n$tail'));
  }

  /// Asks the watchdog to stop Xray and waits for it.
  static Future<void> stop() async {
    if (_pid() == null) return;
    await File(_stopFile).writeAsString('stop');
    for (var i = 0; i < 20 && _pid() != null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  static List<String> logTail(int count) {
    final lines = <String>[];
    for (final path in [_log, _errorLog]) {
      try {
        lines.addAll(File(path).readAsLinesSync().where((l) => l.trim().isNotEmpty));
      } on FileSystemException {
        // not written yet
      }
    }
    return lines.sublist(lines.length > count ? lines.length - count : 0);
  }
}
