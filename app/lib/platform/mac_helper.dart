// macOS privileged features through NoXrayHelper (Sources/NoXrayHelper in the repo): the pf kill
// switch, TUN mode's root-owned frontend, and system DNS. The helper is installed once with the
// administrator prompt; after that the app calls it through `sudo -n`, which a sudoers rule
// allows for this user and this exact binary only.
import 'dart:io';

import '../core/config_builder.dart';
import '../core/util.dart';
import '../l10n/l10n.dart';
import 'system.dart';

enum HelperStatus { unknown, notInstalled, installed, outdated, unauthorized }

class HelperState {
  const HelperState(this.status, [this.version]);
  static const unknown = HelperState(HelperStatus.unknown);

  final HelperStatus status;
  final String? version;

  bool get isUsable => status == HelperStatus.installed;

  String get title => switch (status) {
        HelperStatus.unknown => tr('Checking…'),
        HelperStatus.notInstalled => tr('Not installed'),
        HelperStatus.installed => tr('Installed (v{0})', [version]),
        HelperStatus.outdated => tr('Update needed (installed v{0})', [version]),
        HelperStatus.unauthorized => tr('Installed, but not authorized'),
      };
}

class MacHelper {
  /// Must match `helperVersion` in the helper.
  static const bundledVersion = '1.2';
  static String get path => Paths.helperInstallPath;

  static Future<HelperState> status() async {
    if (!Platform.isMacOS) return const HelperState(HelperStatus.notInstalled);
    if (!File(path).existsSync()) return const HelperState(HelperStatus.notInstalled);
    final result = await runCommand('/usr/bin/sudo', ['-n', path, 'version'], timeout: const Duration(seconds: 10));
    if (!result.ok) return const HelperState(HelperStatus.unauthorized);
    final version = result.stdout.trim();
    return HelperState(version == bundledVersion ? HelperStatus.installed : HelperStatus.outdated, version);
  }

  /// Runs a helper command through `sudo -n` (no password; allowed by /etc/sudoers.d/noxray).
  static Future<String> run(List<String> arguments, {Duration timeout = const Duration(seconds: 30)}) async {
    final result = await runCommand('/usr/bin/sudo', ['-n', path, ...arguments], timeout: timeout);
    if (!result.ok) {
      final message = result.output;
      if (message.contains('password is required')) {
        throw NxError(tr("The NoXray helper isn't authorized. Reinstall it in Settings › Kill switch."));
      }
      throw NxError(message.isEmpty ? tr('The NoXray helper failed (code {0}).', [result.code]) : message);
    }
    return result.stdout;
  }

  /// Installs or updates the helper (administrator prompt). With [core], the protected Xray copy
  /// for TUN mode is installed in the same step.
  static Future<void> install({String? core}) async {
    final bundled = Paths.bundledHelper;
    if (bundled == null) {
      throw NxError('This build doesn\'t contain NoXrayHelper. Build the app with tool/build_macos.sh.');
    }
    var user = Platform.environment['USER'] ?? '';
    if (user.isEmpty) user = (await runCommand('/usr/bin/id', ['-un'])).stdout.trim();
    if (user.isEmpty) throw NxError('Couldn\'t tell which user is logged in.');
    var command = '${shellQuote(bundled)} install --user ${shellQuote(user)}';
    if (core != null) command += ' --core ${shellQuote(core)}';
    await _runAsAdministrator(
      command,
      core == null
          ? 'NoXray wants to install its helper for the kill switch.'
          : 'NoXray wants to install its helper and a protected copy of Xray for TUN mode.',
    );
  }

  /// Copies [core] to the root-owned location the TUN frontend runs from.
  static Future<void> installProtectedCore(String core) => _runAsAdministrator(
      '${shellQuote(path)} install-core ${shellQuote(core)}',
      'NoXray wants to install a protected copy of Xray for TUN mode.');

  static Future<void> uninstall() async {
    if (!File(path).existsSync()) return;
    await _runAsAdministrator('${shellQuote(path)} uninstall', 'NoXray wants to remove its helper.');
  }

  static Future<void> _runAsAdministrator(String command, String prompt) async {
    String escaped(String v) => v.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    final script = 'do shell script "${escaped(command)}" with prompt "${escaped(prompt)}" with administrator privileges';
    final result = await runCommand('/usr/bin/osascript', ['-e', script], timeout: const Duration(minutes: 10));
    if (!result.ok) {
      if (result.output.contains('-128')) throw NxError('Cancelled.');
      throw NxError(result.output.isEmpty ? 'The administrator command failed.' : result.output);
    }
  }
}

/// The pf-based kill switch.
class KillSwitch {
  /// [tunInterface]: traffic into NoXray's TUN interface is allowed (TUN mode).
  static Future<void> enable({required bool allowLAN, required bool allowDNS, String? tunInterface}) =>
      MacHelper.run([
        'ks-enable',
        if (allowLAN) '--allow-lan',
        if (allowDNS) '--allow-dns',
        if (tunInterface != null) ...['--allow-interface', tunInterface],
      ]);

  static Future<void> disable() => MacHelper.run(['ks-disable']);

  static Future<bool> isActive() async {
    try {
      return (await MacHelper.run(['ks-status'])).trim() == 'active';
    } on NxError {
      return false;
    }
  }
}

/// TUN mode's root side: a protected copy of Xray, started by the helper with a config the
/// helper generates, that owns a utun interface and forwards every flow to the user's Xray.
class TunFrontend {
  static const dnsAddress = XrayConfigBuilder.tunDNSAddress;
  static const protectedDirectory = '/Library/Application Support/NoXrayHelper';
  static const protectedCorePath = '$protectedDirectory/xray';
  static const dnsBackupFile = '$protectedDirectory/dns-backup.json';
  static const runDirectory = '/private/var/run/noxray';
  static const pidFile = '$runDirectory/tun.pid';
  static const logFile = '$runDirectory/tun.log';

  static bool get protectedCoreInstalled => File(protectedCorePath).existsSync();

  /// True while the system DNS points at the TUN (a backup of the real settings exists).
  static bool get dnsTakenOver => File(dnsBackupFile).existsSync();

  /// The first line of the protected copy's `xray version` (compared with the app's own core,
  /// so TUN mode always runs the same build).
  static Future<String?> protectedCoreVersionLine() async {
    if (!protectedCoreInstalled) return null;
    final result = await runCommand(protectedCorePath, ['version'], timeout: const Duration(seconds: 10));
    final line = result.stdout.split('\n').first.trim();
    return line.startsWith('Xray') ? line : null;
  }

  static int? _pid() {
    try {
      final value = int.tryParse(File(pidFile).readAsStringSync().trim());
      return value != null && value > 1 ? value : null;
    } on FileSystemException {
      return null;
    }
  }

  /// Whether the frontend process is alive and, if given, its interface still exists.
  static Future<bool> isRunning({String? interface}) async {
    final pid = _pid();
    if (pid == null) return false;
    if (!(await runCommand('/bin/ps', ['-p', '$pid'], timeout: const Duration(seconds: 5))).ok) return false;
    if (interface != null) return (await runCommand('/sbin/ifconfig', [interface], timeout: const Duration(seconds: 5))).ok;
    return true;
  }

  /// [preferred] if no interface has that name, otherwise the next free utunN.
  static Future<String> freeInterfaceName(String preferred) async {
    final name = RegExp(r'^utun\d{1,4}$').hasMatch(preferred) ? preferred : 'utun217';
    final list = await runCommand('/sbin/ifconfig', ['-l'], timeout: const Duration(seconds: 5));
    final taken = list.stdout.split(RegExp(r'\s+')).toSet();
    if (!taken.contains(name)) return name;
    for (var number = 217; number < 300; number++) {
      if (!taken.contains('utun$number')) return 'utun$number';
    }
    return name;
  }

  /// Starts the frontend and points the system DNS at it. With [apps], only those apps go to NoXray.
  static Future<void> start(
      {required int socksPort, required String interface, required int mtu, required String logLevel, List<String> apps = const []}) {
    final level = const ['debug', 'info', 'warning', 'error', 'none'].contains(logLevel) ? logLevel : 'warning';
    return MacHelper.run([
      'tun-start', '--socks-port', '$socksPort', '--name', interface, //
      '--mtu', '${mtu.clamp(1280, 9000)}', '--log-level', level, '--set-dns',
      for (final app in apps) ...['--app', app],
    ], timeout: const Duration(seconds: 60));
  }

  /// Restores the system DNS and stops the frontend.
  static Future<void> stop() => MacHelper.run(['tun-stop'], timeout: const Duration(seconds: 60));

  /// Points network services that appeared since the start at the TUN's DNS as well.
  static Future<void> reapplyDNS() => MacHelper.run(['dns-set'], timeout: const Duration(seconds: 60));

  static List<String> logTail(int count) {
    try {
      final lines = File(logFile).readAsLinesSync();
      return lines.sublist(lines.length > count ? lines.length - count : 0);
    } on FileSystemException {
      return const [];
    }
  }
}

/// The current network on macOS, read from configd through scutil.
class NetworkInfo {
  static Future<String> _show(String key) async =>
      (await runCommand('/usr/sbin/scutil', const [], input: 'show $key\n', timeout: const Duration(seconds: 5))).stdout;

  static String? _value(String text, String name) =>
      RegExp('^\\s*$name : (\\S+)\\s*\$', multiLine: true).firstMatch(text)?.group(1);

  static List<String> _array(String text, String name) {
    final start = text.indexOf('$name : <array> {');
    if (start < 0) return const [];
    final result = <String>[];
    for (final line in text.substring(start).split('\n').skip(1)) {
      final trimmed = line.trim();
      if (trimmed == '}') break;
      final match = RegExp(r'^\d+ : (\S+)$').firstMatch(trimmed);
      if (match != null) result.add(match.group(1)!);
    }
    return result;
  }

  /// BSD name of the interface that carries the default route, e.g. "en0".
  static Future<String?> primaryInterface() async => _value(await _show('State:/Network/Global/IPv4'), 'PrimaryInterface');

  static Future<String?> _primaryService() async => _value(await _show('State:/Network/Global/IPv4'), 'PrimaryService');

  /// The network's DNS servers (IPv4 first), ignoring [excluded]. While NoXray's TUN owns the
  /// system DNS, the global list only holds the TUN address; then the primary service's own
  /// (DHCP) servers are used.
  static Future<List<String>> dnsServers({Set<String> excluded = const {}}) async {
    final global = _clean(_array(await _show('State:/Network/Global/DNS'), 'ServerAddresses'), excluded);
    if (global.isNotEmpty) return global;
    return networkProvidedDNS(excluded: excluded);
  }

  /// DNS servers the primary service got from the network itself (DHCP/RA). Unlike the global
  /// list, they don't change when NoXray (or the user) sets DNS servers by hand, so they tell
  /// whether the Mac joined a different network.
  static Future<List<String>> networkProvidedDNS({Set<String> excluded = const {}}) async {
    final service = await _primaryService();
    if (service == null) return const [];
    return _clean(_array(await _show('State:/Network/Service/$service/DNS'), 'ServerAddresses'), excluded);
  }

  static List<String> _clean(List<String> list, Set<String> excluded) {
    final usable = list.where((address) {
      final lower = address.toLowerCase();
      return address.isIpAddress &&
          !excluded.contains(address) &&
          !address.contains('%') &&
          !lower.startsWith('fe80:') &&
          !address.startsWith('127.') &&
          address != '::1';
    }).toList();
    return [...usable.where((a) => !a.contains(':')), ...usable.where((a) => a.contains(':'))];
  }
}
