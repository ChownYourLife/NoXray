import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/format.dart';

enum LogLevel {
  debug('Debug'),
  info('Info'),
  warning('Warning'),
  error('Error');

  const LogLevel(this.title);
  final String title;
}

class LogLine {
  LogLine(this.id, this.date, this.text, this.level);
  final int id;
  final DateTime date;
  final String text;
  final LogLevel level;
}

/// In-memory ring buffer of log lines (Xray output and NoXray events). Listeners hear about new
/// lines in small batches, so a chatty core doesn't rebuild the interface for every line.
class LogStore extends ChangeNotifier {
  static const capacity = 4000;

  final List<LogLine> lines = [];
  int _next = 0;
  Timer? _flush;

  void add(String text, [LogLevel? level]) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    lines.add(LogLine(_next++, DateTime.now(), trimmed, level ?? detect(trimmed)));
    if (lines.length > capacity) lines.removeRange(0, lines.length - capacity);
    _flush ??= Timer(const Duration(milliseconds: 150), () {
      _flush = null;
      notifyListeners();
    });
  }

  void clear() {
    lines.clear();
    notifyListeners();
  }

  String get plainText => lines.map((l) => '${Format.clock(l.date)}  ${l.text}').join('\n');

  /// Xray prefixes its lines with [Debug], [Info], [Warning] or [Error].
  static LogLevel detect(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('[error]') || lower.contains('failed to start')) return LogLevel.error;
    if (lower.contains('[warning]')) return LogLevel.warning;
    if (lower.contains('[debug]')) return LogLevel.debug;
    return LogLevel.info;
  }

  @override
  void dispose() {
    _flush?.cancel();
    super.dispose();
  }
}
