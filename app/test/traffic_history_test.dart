import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/traffic_history.dart';

void main() {
  test('adds per day and server, sums, survives JSON, drops old days', () {
    final h = TrafficHistory();
    final now = DateTime(2026, 12, 9, 15);
    h.add('a', 100, 900, now);
    h.add('a', 0, 1000, now);
    h.add('b', 50, 50, now.subtract(const Duration(days: 1)));
    h.add('a', -5, 0, now); // a counter reset never subtracts
    h.add('old', 1, 1, now.subtract(const Duration(days: 200)));

    final week = h.lastDays(7, now);
    expect(week.length, 7);
    expect(week.last.bytes, 2000);
    expect(week[5].bytes, 100);
    expect(h.byTarget(30, now).map((t) => (t.target, t.up, t.down)), [('a', 100, 1900), ('b', 50, 50)]);

    final back = TrafficHistory.fromJson(jsonDecode(jsonEncode(h.toJson())));
    expect(back.byTarget(1, now).single.down, 1900);

    // Adding the first bytes of a new day prunes days older than 90.
    h.add('a', 1, 1, DateTime(2026, 12, 11));
    expect(h.days.keys, isNot(contains(TrafficHistory.dayKey(now.subtract(const Duration(days: 200))))));
  });
}
