import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/util.dart';
import 'system.dart';

/// A newer NoXray on GitHub. [installer] and [sha256] are set when it has a Windows installer.
class AppRelease {
  AppRelease({required this.version, required this.page, this.installer, this.sha256});
  final String version;
  final Uri page;
  final Uri? installer;
  final String? sha256;
}

/// Finds and installs new releases. Installing needs the Windows installer's copy of NoXray;
/// a copy run from the zip only gets the release page.
class Updater {
  static const _latest = 'https://api.github.com/repos/ChownYourLife/NoXray/releases/latest';
  static const installerName = 'NoXray-windows-x64-setup.exe';

  /// Installed by the setup (its uninstaller sits next to noxray.exe), so it can update itself.
  static bool get canInstall =>
      Platform.isWindows && File(p.join(File(Platform.resolvedExecutable).parent.path, 'unins000.exe')).existsSync();

  /// The latest release if it's newer than [current], else null.
  static Future<AppRelease?> check(String current, {int? proxyPort}) async {
    final result = await httpGet(Uri.parse(_latest),
        proxyPort: proxyPort, headers: {'Accept': 'application/vnd.github+json'}, timeout: const Duration(seconds: 30));
    if (!result.ok) throw NxError('GitHub answered HTTP ${result.status}.');
    return parse(jsonDecode(utf8.decode(result.body)) as Map<String, dynamic>, current);
  }

  static AppRelease? parse(Map<String, dynamic> json, String current) {
    final tag = (json['tag_name'] as String? ?? '').replaceFirst(RegExp('^v'), '');
    if (!isNewer(tag, current)) return null;
    final assets = (json['assets'] as List? ?? const []).cast<Map<String, dynamic>>();
    final setup = assets.where((a) => a['name'] == installerName).firstOrNull;
    final digest = setup?['digest'] as String?;
    return AppRelease(
      version: tag,
      page: Uri.parse(json['html_url'] as String? ?? 'https://github.com/ChownYourLife/NoXray/releases/latest'),
      installer: setup == null ? null : Uri.parse(setup['browser_download_url'] as String),
      sha256: digest != null && digest.startsWith('sha256:') ? digest.substring(7).toLowerCase() : null,
    );
  }

  /// Compares dotted versions ("2.10.0" > "2.9.1"). A tag that isn't one is never newer.
  static bool isNewer(String candidate, String current) {
    final a = _parts(candidate), b = _parts(current);
    if (a == null || b == null) return false;
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }

  static List<int>? _parts(String version) {
    final match = RegExp(r'^(\d+)(?:\.(\d+))?(?:\.(\d+))?$').firstMatch(version.trim());
    if (match == null) return null;
    return [for (var i = 1; i <= 3; i++) int.parse(match.group(i) ?? '0')];
  }

  /// Downloads the installer and checks it against GitHub's SHA-256 before it's ever run.
  static Future<String> download(AppRelease release, {int? proxyPort}) async {
    final url = release.installer, expected = release.sha256;
    if (url == null || expected == null) throw NxError('This release has no verifiable Windows installer.');
    final result = await httpGet(url, proxyPort: proxyPort, timeout: const Duration(minutes: 5));
    if (!result.ok) throw NxError('Couldn\'t download the update (HTTP ${result.status}).');
    if (sha256.convert(result.body).toString() != expected) {
      throw NxError('The downloaded update doesn\'t match its checksum. Try again later.');
    }
    final path = p.join(Paths.runDir, installerName);
    await File(path).writeAsBytes(result.body, flush: true);
    return path;
  }

  /// Runs the installer silently. It replaces this copy, then opens the new one.
  static Future<void> runInstaller(String path) async {
    await Process.start(path, ['/SILENT', '/SUPPRESSMSGBOXES', '/NORESTART'], mode: ProcessStartMode.detached);
  }
}
