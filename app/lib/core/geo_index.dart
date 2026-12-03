import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Answers "does geosite.dat contain `category-ir`?" without loading the protobuf.
///
/// Xray refuses to start when a rule references a tag that isn't in the .dat file, and the
/// available tags differ between providers (Loyalsoldier, Chocolate4U, v2fly). Presets use this
/// to only include tags that exist; custom rules use it to give a clear error up front.
class GeoAssetIndex {
  GeoAssetIndex(this.directory);

  final String directory;
  final Map<String, Uint8List?> _data = {};
  final Map<String, bool> _answers = {};

  String _path(String file) => '$directory${Platform.pathSeparator}$file';

  bool fileExists(String file) => File(_path(file)).existsSync();

  Uint8List? _bytes(String file) => _data.putIfAbsent(file, () {
        try {
          return File(_path(file)).readAsBytesSync();
        } on FileSystemException {
          return null;
        }
      });

  /// True if [file] contains a list whose code is [tag] (case-insensitive, `@attr` suffix ignored).
  bool contains(String file, String tag) {
    var code = tag.trim();
    final atSign = code.indexOf('@');
    if (atSign >= 0) code = code.substring(0, atSign);
    if (code.startsWith('!')) code = code.substring(1);
    if (code.isEmpty) return false;
    return _answers.putIfAbsent('$file|${code.toLowerCase()}', () {
      final data = _bytes(file);
      if (data == null) return false;
      for (final variant in {code.toUpperCase(), code.toLowerCase(), code}) {
        final bytes = utf8.encode(variant);
        if (bytes.length >= 128) continue;
        // Protobuf: field 1 (country_code), wire type 2, one-byte length, then the bytes.
        if (_indexOf(data, [0x0A, bytes.length, ...bytes]) >= 0) return true;
      }
      return false;
    });
  }

  /// Checks a routing matcher such as `geosite:google`, `geoip:ir` or `ext:iran.dat:ads`.
  /// Returns a human-readable problem, or null when it's fine (or not a geo matcher).
  String? problem(String matcher) {
    final m = matcher.trim();
    final lower = m.toLowerCase();
    String file;
    String tag;
    if (lower.startsWith('geosite:')) {
      file = 'geosite.dat';
      tag = m.substring(8);
    } else if (lower.startsWith('geoip:')) {
      file = 'geoip.dat';
      tag = m.substring(6);
    } else if (lower.startsWith('ext:')) {
      final parts = m.split(':');
      if (parts.length < 3) return '“$m” should look like ext:file.dat:tag';
      file = parts[1];
      tag = parts.sublist(2).join(':');
    } else {
      return null;
    }
    if (!fileExists(file)) return '$file is missing. Update the geo files in Settings › Core.';
    if (!contains(file, tag)) return '“$tag” isn\'t in $file';
    return null;
  }

  static bool isGeoMatcher(String matcher) {
    final lower = matcher.trim().toLowerCase();
    return lower.startsWith('geosite:') || lower.startsWith('geoip:') || lower.startsWith('ext:');
  }

  static int _indexOf(Uint8List data, List<int> pattern) {
    final first = pattern[0];
    final last = data.length - pattern.length;
    outer:
    for (var i = 0; i <= last; i++) {
      if (data[i] != first) continue;
      for (var j = 1; j < pattern.length; j++) {
        if (data[i + j] != pattern[j]) continue outer;
      }
      return i;
    }
    return -1;
  }
}
