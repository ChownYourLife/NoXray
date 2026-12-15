import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// A decoded JSON object.
typedef Json = Map<String, dynamic>;

extension NxStrings on String {
  /// Splits a comma/newline separated list, trimming blanks.
  List<String> splitList([String separators = ',\n']) {
    final result = <String>[];
    final buffer = StringBuffer();
    void flush() {
      final value = buffer.toString().trim();
      if (value.isNotEmpty) result.add(value);
      buffer.clear();
    }

    for (final rune in runes) {
      final char = String.fromCharCode(rune);
      if (separators.contains(char)) {
        flush();
      } else {
        buffer.write(char);
      }
    }
    flush();
    return result;
  }

  /// Removes any of [chars] from both ends (like Swift's trimmingCharacters(in:)).
  String trimChars(String chars) {
    var start = 0;
    var end = length;
    while (start < end && chars.contains(this[start])) {
      start++;
    }
    while (end > start && chars.contains(this[end - 1])) {
      end--;
    }
    return substring(start, end);
  }

  /// True for IPv4 / IPv6 literals (brackets allowed).
  bool get isIpAddress {
    final s = trimChars('[]');
    if (s.contains(':')) {
      return RegExp(r'^[0-9a-fA-F:.%]+$').hasMatch(s) && ':'.allMatches(s).length >= 2;
    }
    final parts = s.split('.');
    if (parts.length != 4) return false;
    for (final part in parts) {
      if (!RegExp(r'^\d{1,3}$').hasMatch(part)) return false;
      if (int.parse(part) > 255) return false;
    }
    return true;
  }

  /// Leading ASCII digits ("443-500" → "443").
  String get leadingDigits => RegExp(r'^\d+').firstMatch(this)?.group(0) ?? '';

  /// Only the ASCII digits.
  String get digitsOnly => replaceAll(RegExp(r'[^0-9]'), '');

  String preview([int max = 48]) => length > max ? '${substring(0, max)}…' : this;
}

/// Android's VPN shares loopback with every app on the phone, so there Xray's HTTP inbound needs this
/// password (user "noxray"); otherwise apps left out of the per-app VPN could use it anyway.
/// AppState replaces it with one saved on disk, so a VPN that outlives the app keeps working with it.
/// On desktop only the TUN's direct inbound (TunContext.directPort) asks for it.
String localProxyPassword = newId();

/// A random UUID in the upper-case form Swift's UUID uses (state.json stays compatible).
String newId() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// Tolerant Base64 (subscriptions use every variant imaginable).
class B64 {
  /// Accepts standard and URL-safe alphabets, missing padding and embedded whitespace.
  static Uint8List? decode(String input) {
    var s = input.replaceAll(RegExp(r'\s'), '').replaceAll('-', '+').replaceAll('_', '/');
    while (s.endsWith('=')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isEmpty) return null;
    final remainder = s.length % 4;
    if (remainder == 1) return null;
    if (remainder > 0) s += '=' * (4 - remainder);
    try {
      return base64.decode(s);
    } on FormatException {
      return null;
    }
  }

  static String? decodeString(String input) {
    final data = decode(input);
    if (data == null) return null;
    try {
      return utf8.decode(data);
    } on FormatException {
      return null;
    }
  }

  static String encode(String s) => base64.encode(utf8.encode(s));

  static String encodeUrlSafe(String s) =>
      encode(s).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
}

/// Percent-encoding helpers that never fail (invalid sequences are kept verbatim).
class Pct {
  static String decode(String s) {
    if (!s.contains('%')) return s;
    final input = utf8.encode(s);
    final output = <int>[];
    var i = 0;
    while (i < input.length) {
      if (input[i] == 0x25 && i + 2 < input.length) {
        final high = _hex(input[i + 1]);
        final low = _hex(input[i + 2]);
        if (high != null && low != null) {
          output.add((high << 4) | low);
          i += 3;
          continue;
        }
      }
      output.add(input[i]);
      i++;
    }
    return utf8.decode(output, allowMalformed: true);
  }

  /// Encodes everything except RFC 3986 unreserved characters.
  static String encode(String s) {
    final buffer = StringBuffer();
    for (final byte in utf8.encode(s)) {
      final unreserved = (byte >= 0x41 && byte <= 0x5a) ||
          (byte >= 0x61 && byte <= 0x7a) ||
          (byte >= 0x30 && byte <= 0x39) ||
          byte == 0x2d ||
          byte == 0x2e ||
          byte == 0x5f ||
          byte == 0x7e;
      if (unreserved) {
        buffer.writeCharCode(byte);
      } else {
        buffer.write('%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}');
      }
    }
    return buffer.toString();
  }

  static int? _hex(int c) {
    if (c >= 0x30 && c <= 0x39) return c - 0x30;
    if (c >= 0x41 && c <= 0x46) return c - 0x41 + 10;
    if (c >= 0x61 && c <= 0x66) return c - 0x61 + 10;
    return null;
  }
}

/// ISO 8601 without fractional seconds, the form Swift's `.iso8601` strategy reads.
String isoDate(DateTime date) {
  final d = date.toUtc();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year.toString().padLeft(4, '0')}-${two(d.month)}-${two(d.day)}'
      'T${two(d.hour)}:${two(d.minute)}:${two(d.second)}Z';
}

// Tolerant readers: a missing or mistyped value falls back to the default, so saved state
// survives schema changes between versions.

String jStr(Json j, String key, [String fallback = '']) {
  final v = j[key];
  return v is String ? v : fallback;
}

String? jStrOpt(Json j, String key) {
  final v = j[key];
  return v is String ? v : null;
}

int jInt(Json j, String key, int fallback) {
  final v = j[key];
  if (v is int) return v;
  if (v is double) return v.round();
  return fallback;
}

int? jIntOpt(Json j, String key) {
  final v = j[key];
  if (v is int) return v;
  if (v is double) return v.round();
  return null;
}

bool jBool(Json j, String key, bool fallback) {
  final v = j[key];
  return v is bool ? v : fallback;
}

Json jObj(Json j, String key) {
  final v = j[key];
  return v is Map ? v.cast<String, dynamic>() : <String, dynamic>{};
}

List<String> jStrList(Json j, String key) {
  final v = j[key];
  return v is List ? v.whereType<String>().toList() : <String>[];
}

List<Json> jObjList(Json j, String key) {
  final v = j[key];
  return v is List ? v.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList() : <Json>[];
}

DateTime? jDate(Json j, String key) {
  final v = j[key];
  if (v is String) return DateTime.tryParse(v);
  if (v is num) {
    // Swift's default (deferred-to-Date) strategy: seconds since 2001-01-01.
    return DateTime.utc(2001).add(Duration(milliseconds: (v * 1000).round()));
  }
  return null;
}

/// Deep copy of decoded JSON (maps and lists are mutable references in Dart).
T deepCopy<T>(T value) => jsonDecode(jsonEncode(value)) as T;

/// Parses JSON text, returning null instead of throwing.
Object? tryParseJson(String text) {
  try {
    return jsonDecode(text);
  } on FormatException {
    return null;
  }
}

String prettyJson(Object? value) => const JsonEncoder.withIndent('  ').convert(value);

/// A field of a decoded JSON value: `at(o, ['settings', 'vnext', 0, 'address'])`.
Object? at(Object? value, List<Object> path) {
  var current = value;
  for (final key in path) {
    if (key is String && current is Map) {
      current = current[key];
    } else if (key is int && current is List && key >= 0 && key < current.length) {
      current = current[key];
    } else {
      return null;
    }
  }
  return current;
}

/// An error with a message meant for people.
class NxError implements Exception {
  NxError(this.message);
  final String message;
  @override
  String toString() => message;
}
