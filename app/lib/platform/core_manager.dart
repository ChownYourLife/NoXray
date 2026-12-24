import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:path/path.dart' as p;

import '../core/models.dart';
import '../core/util.dart';
import '../l10n/l10n.dart';
import 'system.dart';

class CoreInfo {
  const CoreInfo(this.path, this.version, this.build);
  final String path;

  /// "26.9.9"
  final String? version;

  /// The first line of `xray version`, including the build (source commit).
  final String? build;
}

/// NoXray runs one core: NoDelay's Xray build (github.com/T3ST3ST3R0N/Xray-core), compiled from
/// source by tool/build_core.sh and shipped inside the app. There's no download of other cores.
class CoreManager {
  /// Build output folder name for this computer (matches tool/build_core.sh).
  static String get platformFolder {
    final abi = Abi.current();
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return abi == Abi.windowsArm64 ? 'windows-arm64' : 'windows-x64';
    return abi == Abi.linuxArm64 ? 'linux-arm64' : 'linux-x64';
  }

  /// Where the core is looked for. A release build only uses its own copy
  /// (NoXray.app/Contents/Resources/core, or core/ next to the executable). Debug builds
  /// (`flutter run`) first take `$NOXRAY_CORE`, then their own copy, then `build/core/<platform>/`
  /// of the project they were run from.
  static List<String> candidates() {
    final bundled = p.join(Paths.bundledCoreDir, Paths.xrayName);
    if (_releaseBuild) return [bundled];
    final list = <String>[];
    final override = Platform.environment['NOXRAY_CORE'];
    if (override != null && override.isNotEmpty) list.add(override);
    list.add(bundled);
    var dir = File(Platform.resolvedExecutable).parent;
    for (var depth = 0; depth < 10; depth++) {
      list.add(p.join(dir.path, 'build', 'core', platformFolder, Paths.xrayName));
      if (dir.parent.path == dir.path) break;
      dir = dir.parent;
    }
    return list;
  }

  /// Flutter's kReleaseMode, without importing Flutter here.
  static const _releaseBuild = bool.fromEnvironment('dart.vm.product');

  static String? locate() {
    if (!isDesktop) return null;
    for (final path in candidates()) {
      if (_isExecutable(path)) return path;
    }
    return null;
  }

  static bool _isExecutable(String path) {
    final file = File(path);
    if (!file.existsSync()) return false;
    if (Platform.isWindows) return true;
    return file.statSync().mode & 0x49 != 0; // any of the 0o111 bits
  }

  /// On Windows, `wxray.exe` (same program, no console window) when it sits next to xray.exe.
  static String runnable(String xray) {
    if (!Platform.isWindows) return xray;
    final windowless = p.join(p.dirname(xray), 'wxray.exe');
    return File(windowless).existsSync() ? windowless : xray;
  }

  /// The first line of `xray version`, e.g. "Xray 26.9.9 (Xray, Penetrates Everything.) 7e50e60 (go1.27.3 darwin/arm64)".
  static Future<String?> versionLine(String path) async {
    final result = await runCommand(runnable(path), ['version'], timeout: const Duration(seconds: 10));
    final line = result.stdout.split('\n').first.trim();
    return line.startsWith('Xray') ? line : null;
  }

  static Future<CoreInfo> info(String path) async {
    final line = await versionLine(path);
    final words = line?.split(' ') ?? const <String>[];
    return CoreInfo(path, words.length >= 2 ? words[1] : null, line);
  }

  /// Copies geoip.dat / geosite.dat shipped next to the core into the assets folder if missing.
  static void ensureAssets(String? corePath) {
    for (final file in ['geoip.dat', 'geosite.dat']) {
      final destination = File(p.join(Paths.assetsDir, file));
      if (destination.existsSync()) continue;
      final sources = [
        if (corePath != null) p.join(p.dirname(corePath), file),
        p.join(Paths.bundledCoreDir, file),
      ];
      for (final source in sources) {
        final f = File(source);
        if (!f.existsSync()) continue;
        try {
          f.copySync(destination.path);
          break;
        } on FileSystemException {
          continue;
        }
      }
    }
  }

  static bool get assetsPresent =>
      File(p.join(Paths.assetsDir, 'geoip.dat')).existsSync() && File(p.join(Paths.assetsDir, 'geosite.dat')).existsSync();

  static List<(String, String)> geoUrls(AppSettings settings) => switch (settings.geoSource) {
        GeoSource.loyalsoldier => [
            ('geoip.dat', 'https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat'),
            ('geosite.dat', 'https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat'),
          ],
        GeoSource.chocolate4u => [
            ('geoip.dat', 'https://github.com/Chocolate4U/Iran-v2ray-rules/releases/latest/download/geoip.dat'),
            ('geosite.dat', 'https://github.com/Chocolate4U/Iran-v2ray-rules/releases/latest/download/geosite.dat'),
          ],
        GeoSource.v2fly => [
            ('geoip.dat', 'https://github.com/v2fly/geoip/releases/latest/download/geoip.dat'),
            ('geosite.dat', 'https://github.com/v2fly/domain-list-community/releases/latest/download/dlc.dat'),
          ],
        GeoSource.custom => [
            ('geoip.dat', settings.geoipURL.trim()),
            ('geosite.dat', settings.geositeURL.trim()),
          ],
      };

  /// Age of the geo files on disk, or null when they're missing.
  static Duration? geoFilesAge() {
    final file = File(p.join(Paths.assetsDir, 'geosite.dat'));
    return file.existsSync() ? DateTime.now().difference(file.lastModifiedSync()) : null;
  }

  static Future<void> updateGeoFiles(AppSettings settings, {int? proxyPort, required void Function(String) log}) async {
    for (final (file, url) in geoUrls(settings)) {
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.isScheme('http') && !uri.isScheme('https') || uri.host.isEmpty) {
        throw NxError(tr('Enter an http(s) address for {0} in Settings › Core.', [file]));
      }
      log('Downloading $file from ${uri.host}…');
      final result = await httpGet(uri, proxyPort: proxyPort, timeout: const Duration(minutes: 3));
      if (!result.ok) throw NxError('Couldn\'t download $file (HTTP ${result.status}).');
      if (result.body.length < 50000) throw NxError('$file looks incomplete (${result.body.length} bytes).');
      final target = p.join(Paths.assetsDir, file);
      final staging = File('$target.new');
      await staging.writeAsBytes(result.body, flush: true);
      try {
        await staging.rename(target);
      } on FileSystemException {
        throw NxError('Couldn\'t replace $file. Disconnect first, then try again.');
      }
    }
    log('Geo files updated.');
  }
}
