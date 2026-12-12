// Persian coverage: every tr('…') in lib/ has a Persian entry with the same {n} placeholders.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/l10n/fa.dart';
import 'package:noxray/l10n/fa_routing.dart';
import 'package:noxray/l10n/fa_servers.dart';
import 'package:noxray/l10n/fa_settings.dart';
import 'package:noxray/l10n/fa_state.dart';
import 'package:noxray/l10n/l10n.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/state/log_store.dart';
import 'package:noxray/ui/shell.dart';

String _unescape(String s) => s.replaceAllMapped(RegExp(r'\\(.)'), (m) => switch (m[1]!) {
      'n' => '\n',
      't' => '\t',
      final c => c,
    });

Set<String> _placeholders(String s) => RegExp(r'\{\d+\}').allMatches(s).map((m) => m[0]!).toSet();

void main() {
  test('tr() fills placeholders and falls back to English', () {
    appLanguage.value = 'en';
    expect(tr('Connected to {0}', ['X']), 'Connected to X');
    appLanguage.value = 'fa';
    expect(tr('Not a key {0}', [1]), 'Not a key 1');
    expect(tr('Language'), faStrings['Language']);
    appLanguage.value = 'en';
  });

  test('every tr() string has a Persian translation', () {
    final call = RegExp(r"""\btr\(\s*(?:'((?:[^'\\\n]|\\.)*)'|"((?:[^"\\\n]|\\.)*)")""");
    final missing = <String>[];
    final mismatched = <String>[];
    for (final file in Directory('lib').listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      for (final m in call.allMatches(file.readAsStringSync())) {
        final key = _unescape(m[1] ?? m[2]!);
        final fa = faStrings[key];
        if (fa == null) {
          missing.add('${file.path}: $key');
        } else if (!_placeholders(key).containsAll(_placeholders(fa)) || !_placeholders(fa).containsAll(_placeholders(key))) {
          mismatched.add('${file.path}: $key → $fa');
        }
      }
    }
    expect(missing, isEmpty, reason: 'Add these to lib/l10n/fa_*.dart');
    expect(mismatched, isEmpty, reason: 'Placeholders differ');
  });

  test('fa_*.dart files have no duplicate keys', () {
    final seen = <String, String>{};
    final duplicates = <String>[];
    final maps = {
      'fa_settings.dart': faSettings,
      'fa_servers.dart': faServers,
      'fa_routing.dart': faRouting,
      'fa_state.dart': faState,
    };
    for (final entry in maps.entries) {
      for (final key in entry.value.keys) {
        final prev = seen[key];
        if (prev != null) duplicates.add('$key ($prev & ${entry.key})');
        seen[key] = entry.key;
      }
    }
    expect(duplicates, isEmpty);
  });

  test('dynamic enum and latency error keys have Persian translations', () {
    final dynamicKeys = <String>[
      for (final m in RoutingMode.values) m.title,
      for (final c in CaptureMode.values) c.title,
      for (final g in GeoSource.values) g.title,
      for (final m in VpnAppMode.values) m.title,
      for (final l in LogLevel.values) l.title,
      for (final s in ConnectStage.values) s.title,
      for (final s in Section.values) s.name[0].toUpperCase() + s.name.substring(1),
      'Timeout',
      'Failed',
      'No free local ports',
      'Test core failed to start',
      "Couldn't start Xray",
    ];
    final missing = [for (final k in dynamicKeys) if (!faStrings.containsKey(k)) k];
    expect(missing, isEmpty);
  });
}
