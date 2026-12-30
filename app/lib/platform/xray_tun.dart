// TUN on Windows and Linux, for full TUN mode and per-app mode: a second Xray, started with
// administrator rights (a UAC or polkit prompt per start), owns the TUN adapter and sends the
// traffic, and the system's DNS queries, to NoXray's own Xray over SOCKS. In per-app mode only the
// picked apps go there and everything else leaves directly.
//
// An app without administrator rights can't stop an elevated process, so the elevated side is a
// small watchdog (PowerShell, or sh on Linux): it stops Xray when NoXray asks (a stop file), when
// NoXray exits, or when Xray itself exits.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/util.dart';
import '../l10n/l10n.dart';
import 'core_manager.dart';
import 'system.dart';
import 'system_proxy.dart' show WindowsProcesses;

class XrayTun {
  static String get interfaceName => Platform.isLinux ? 'noxray0' : 'NoXray';
  static const _defaultGateway = TunSettings.defaultInterfaceAddress;
  static const _defaultDNSAddress = TunSettings.defaultDNSAddress;
  /// Android's VPN uses the same: a source address for IPv6 sent into the TUN.
  static const _gateway6 = 'fd00:198:18::1/126';

  /// Xray skips IPv6 on Windows when it's turned off there; on Linux a disabled IPv6 would fail the start.
  static bool _ipv6(bool windows) {
    if (windows) return true;
    try {
      return File('/proc/sys/net/ipv6/conf/default/disable_ipv6').readAsStringSync().trim() == '0';
    } on FileSystemException {
      return false;
    }
  }

  /// What the system resolver is pointed at; NoXray's Xray answers it (the gateway's neighbour).
  static const dnsAddress = _defaultDNSAddress;

  static String get _dir => Paths.runDir;
  static String get _config => p.join(_dir, 'tun.json');
  static String get _script => p.join(_dir, Platform.isWindows ? 'tun.ps1' : 'tun.sh');
  static String get _pidFile => p.join(_dir, 'tun.pid');
  static String get _readyFile => p.join(_dir, 'tun.ready');
  static String get _stopFile => p.join(_dir, 'tun.stop');
  static String get _log => p.join(_dir, 'tun.log');
  static String get _errorLog => p.join(_dir, 'tun.err.log');

  /// The adapter driver, which Xray loads from its own folder (Windows).
  static bool wintunPresent(String xray) => File(p.join(p.dirname(xray), 'wintun.dll')).existsSync();

  /// [apps] empty: full TUN, every app goes to NoXray. Otherwise only those apps do.
  /// [block] (Windows): what may not leave outside the TUN, 'dns' unless the kill switch is on (then 'all' or
  /// 'allexceptlan'). Xray always lets its own exe out, so NoXray's other Xray, run from the same file, passes too.
  static Json config({
    required int socksPort,
    required int mtu,
    required String logLevel,
    required List<String> apps,
    bool windows = true,
    String block = 'dns',
    String interfaceAddress = _defaultGateway,
    String dnsAddress = _defaultDNSAddress,
  }) =>
      {
        'log': {'loglevel': logLevel, 'access': 'none'},
        'inbounds': [
          {
            'tag': 'tun-in',
            'protocol': 'tun',
            'settings': {
              'name': windows ? 'NoXray' : 'noxray0',
              'mtu': mtu,
              // IPv6 too, or apps with their own DoH or IPv6 literals go around the TUN (as on macOS).
              'gateway': [interfaceAddress, if (_ipv6(windows)) _gateway6],
              'autoSystemRoutingTable': ['0.0.0.0/0', if (_ipv6(windows)) '::/0'],
              'autoOutboundsInterface': 'auto',
              if (windows) ...{
                'dns': [dnsAddress],
                // Windows also asks the other interfaces' DNS servers; this keeps every query in the TUN.
                'autoSystemWfpBlockLeak': [block],
              },
            },
            'sniffing': {
              'enabled': true,
              'destOverride': ['http', 'tls', 'quic'],
              'domainsExcluded': ['local', 'lan', 'localhost'],
              'ipsExcluded': [
                '10.0.0.0/8',
                '172.16.0.0/12',
                '192.168.0.0/16',
                '127.0.0.0/8',
                '169.254.0.0/16',
                '100.64.0.0/10',
                '198.18.0.0/15',
                'fc00::/7',
                'fe80::/10',
              ],
            },
          },
        ],
        'outbounds': [
          {
            'tag': 'noxray',
            'protocol': 'socks',
            'settings': {'address': '127.0.0.1', 'port': socksPort},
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
            if (apps.isNotEmpty) {'process': apps, 'outboundTag': 'noxray'},
            {'network': 'tcp,udp', 'outboundTag': apps.isEmpty ? 'noxray' : 'direct'},
          ],
        },
      };

  static String _ps(String value) => "'${value.replaceAll("'", "''")}'";
  static String _sh(String value) => "'${value.replaceAll("'", r"'\''")}'";

  static String _powershellWatchdog(String exe, {required String interfaceAddress, required String dnsAddress}) {
    final files = [_pidFile, _readyFile, _stopFile].map(_ps).join(',');
    return '''
\$env:XRAY_LOCATION_ASSET = ${_ps(Paths.assetsDir)}
Remove-Item -LiteralPath $files -ErrorAction SilentlyContinue
\$xray = Start-Process -FilePath ${_ps(exe)} -ArgumentList @('run', '-c', ${_ps('"$_config"')}) -NoNewWindow -PassThru -RedirectStandardOutput ${_ps(_log)} -RedirectStandardError ${_ps(_errorLog)}
Set-Content -LiteralPath ${_ps(_pidFile)} -Value \$xray.Id
try {
  \$deadline = (Get-Date).AddSeconds(20)
  while (-not \$xray.HasExited -and (Get-Date) -lt \$deadline) {
    if ((Get-NetIPAddress -InterfaceAlias ${_ps(interfaceName)} -IPAddress ${_ps(interfaceAddress.split('/').first)} -ErrorAction SilentlyContinue) -and
        ((Get-DnsClientServerAddress -InterfaceAlias ${_ps(interfaceName)} -AddressFamily IPv4 -ErrorAction SilentlyContinue).ServerAddresses -contains '$dnsAddress')) {
      Set-Content -LiteralPath ${_ps(_readyFile)} -Value ok
      break
    }
    Start-Sleep -Milliseconds 300
  }
  while ((Test-Path -LiteralPath ${_ps(_readyFile)}) -and -not \$xray.HasExited -and -not (Test-Path -LiteralPath ${_ps(_stopFile)}) -and (Get-Process -Id $pid -ErrorAction SilentlyContinue)) {
    Start-Sleep -Milliseconds 500
  }
} finally {
  # shortcut: a forced stop skips Xray's own cleanup; Wintun, the routes and the WFP filters go with the process anyway.
  if (-not \$xray.HasExited) { Stop-Process -Id \$xray.Id -Force -ErrorAction SilentlyContinue }
  Remove-Item -LiteralPath $files -ErrorAction SilentlyContinue
}
''';
  }

  /// Runs as root through pkexec. With systemd-resolved, the TUN link takes every DNS query (as
  /// wg-quick does); without it the system's resolver is left alone.
  static String _shWatchdog(String exe, {required String dnsAddress}) {
    final files = [_pidFile, _readyFile, _stopFile].map(_sh).join(' ');
    final link = _sh(interfaceName);
    return '''
export XRAY_LOCATION_ASSET=${_sh(Paths.assetsDir)}
rm -f $files
exec 2>${_sh(_errorLog)}
${_sh(exe)} run -c ${_sh(_config)} >${_sh(_log)} &
x=\$!
echo \$x >${_sh(_pidFile)}
i=0
resolved=false
while kill -0 \$x 2>/dev/null && [ \$i -lt 60 ]; do
  if [ -e /sys/class/net/$link ]; then
    sleep 1
    kill -0 \$x 2>/dev/null || break
    if [ -S /run/systemd/resolve/io.systemd.Resolve ] || resolvectl status >/dev/null 2>&1; then
      resolved=true
      resolvectl dns $link $dnsAddress && resolvectl domain $link '~.' && resolvectl default-route $link true || {
        echo 'Could not configure TUN DNS with resolvectl.' >&2
        break
      }
      echo ok >${_sh(_readyFile)}
    else
      echo system >${_sh(_readyFile)}
    fi
    break
  fi
  sleep 0.3
  i=\$((i+1))
done
while [ -e ${_sh(_readyFile)} ] && kill -0 \$x 2>/dev/null && [ ! -e ${_sh(_stopFile)} ] && kill -0 $pid 2>/dev/null; do
  sleep 0.5
done
if \$resolved && kill -0 \$x 2>/dev/null; then resolvectl revert $link; fi
# TERM first: Xray removes its routes itself.
kill \$x 2>/dev/null
for i in 1 2 3 4 5 6 7 8 9 10; do kill -0 \$x 2>/dev/null || break; sleep 0.2; done
kill -9 \$x 2>/dev/null
rm -f $files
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
    if (Platform.isWindows) {
      // FFI, not tasklist: polled every few seconds, and a console program flashes a window each time.
      // Checking the image also guards against the pid being reused.
      return WindowsProcesses.imagePath(pid)?.toLowerCase().endsWith('xray.exe') ?? false;
    }
    try {
      return File('/proc/$pid/cmdline').readAsStringSync().contains(_config);
    } on FileSystemException {
      return false;
    }
  }

  /// Writes the config and the watchdog, then starts them elevated and waits for the adapter.
  /// Each way it can fail has its own message: no rights, no pkexec, no adapter (with Xray's log).
  /// Returns whether the system resolver was pointed at the TUN.
  static Future<bool> start(
      {required String xray,
      required int socksPort,
      required int mtu,
      required String logLevel,
      required List<String> apps,
      String block = 'dns',
      String interfaceAddress = _defaultGateway,
      String dnsAddress = _defaultDNSAddress}) async {
    await stop();
    final ready = File(_readyFile);
    if (ready.existsSync()) await ready.delete();
    final exe = CoreManager.runnable(xray);
    await Paths.writePrivate(
        _config,
        jsonEncode(config(
            socksPort: socksPort,
            mtu: mtu,
            logLevel: logLevel,
            apps: apps,
            windows: Platform.isWindows,
            block: block,
            interfaceAddress: interfaceAddress,
            dnsAddress: dnsAddress)));
    int? launcherExit;
    if (Platform.isWindows) {
      // BOM: Windows PowerShell 5.1 reads BOM-less scripts in the ANSI code page, garbling non-ASCII paths.
      await Paths.writePrivate(
          _script, '﻿${_powershellWatchdog(exe, interfaceAddress: interfaceAddress, dnsAddress: dnsAddress)}');
      final launch = await runCommand('powershell', [
        '-NoProfile', '-NonInteractive', '-Command', //
        "Start-Process -FilePath powershell -Verb RunAs -WindowStyle Hidden -ArgumentList "
            "'-NoProfile','-ExecutionPolicy','Bypass','-File',${_ps('"$_script"')}",
      ], timeout: const Duration(minutes: 2));
      if (!launch.ok) throw NxError(tr("Windows didn't give NoXray administrator rights for TUN."));
    } else {
      await Paths.writePrivate(_script, _shWatchdog(exe, dnsAddress: dnsAddress));
      final Process launcher;
      try {
        // pkexec stays until the watchdog ends; its exit code tells a refused prompt apart.
        launcher = await Process.start('pkexec', ['/bin/sh', _script]);
      } on ProcessException {
        throw NxError(tr('TUN mode needs pkexec (polkit) to get administrator rights. Install polkit and try again.'));
      }
      unawaited(launcher.stdout.drain<void>());
      unawaited(launcher.stderr.drain<void>());
      unawaited(launcher.exitCode.then((code) => launcherExit = code));
    }

    final started = DateTime.now();
    // Linux: the password prompt counts against the time, so allow longer for it.
    final limit = Duration(seconds: Platform.isLinux ? 120 : 25);
    while (DateTime.now().difference(started) < limit) {
      if (ready.existsSync()) {
        final state = (await ready.readAsString()).trim();
        if (state == 'ok' || state == 'system') return state == 'ok';
      }
      await Future<void>.delayed(const Duration(milliseconds: 300));
      if (launcherExit case final code? when _pid() == null) {
        if (code == 126 || code == 127) {
          throw NxError(tr("Linux didn't give NoXray administrator rights for TUN (the password prompt was closed or no polkit agent is running)."));
        }
        break;
      }
      // The watchdog writes the pid file at once and removes it when Xray exits.
      if (Platform.isWindows && DateTime.now().difference(started) > const Duration(seconds: 5) && _pid() == null) break;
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
