// Bytes through the proxy per day and per server (or chain/group), kept for the last 90 days.

class TrafficHistory {
  /// 'yyyy-mm-dd' (local) → target id → [upload, download].
  final Map<String, Map<String, List<int>>> days = {};

  static const keepDays = 90;

  static String dayKey(DateTime t) =>
      '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  void add(String target, int up, int down, DateTime now) {
    if (up <= 0 && down <= 0) return;
    final key = dayKey(now);
    final counts = (days[key] ??= {})[target] ??= [0, 0];
    counts[0] += up < 0 ? 0 : up;
    counts[1] += down < 0 ? 0 : down;
    if (!days.containsKey(dayKey(now.subtract(const Duration(days: 1))))) _prune(now);
  }

  void _prune(DateTime now) {
    final oldest = dayKey(now.subtract(const Duration(days: keepDays)));
    days.removeWhere((day, _) => day.compareTo(oldest) < 0);
  }

  /// Total bytes for each of the last [count] days, oldest first (today last).
  List<({DateTime day, int bytes})> lastDays(int count, DateTime now) => [
        for (var i = count - 1; i >= 0; i--)
          () {
            final day = DateTime(now.year, now.month, now.day - i);
            final targets = days[dayKey(day)] ?? const {};
            return (day: day, bytes: targets.values.fold<int>(0, (sum, c) => sum + c[0] + c[1]));
          }(),
      ];

  /// Bytes per target over the last [count] days, largest first.
  List<({String target, int up, int down})> byTarget(int count, DateTime now) {
    final oldest = dayKey(DateTime(now.year, now.month, now.day - count + 1));
    final totals = <String, List<int>>{};
    days.forEach((day, targets) {
      if (day.compareTo(oldest) < 0) return;
      targets.forEach((target, c) {
        final t = totals[target] ??= [0, 0];
        t[0] += c[0];
        t[1] += c[1];
      });
    });
    return [for (final e in totals.entries) (target: e.key, up: e.value[0], down: e.value[1])]
      ..sort((a, b) => (b.up + b.down).compareTo(a.up + a.down));
  }

  Map<String, dynamic> toJson() => days;

  static TrafficHistory fromJson(Object? json) {
    final history = TrafficHistory();
    if (json is! Map) return history;
    json.forEach((day, targets) {
      if (targets is! Map) return;
      final parsed = <String, List<int>>{};
      targets.forEach((target, c) {
        if (c is List && c.length == 2 && c[0] is int && c[1] is int) parsed['$target'] = [c[0] as int, c[1] as int];
      });
      history.days['$day'] = parsed;
    });
    return history;
  }
}
