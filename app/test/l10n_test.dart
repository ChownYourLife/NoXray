// Persian coverage: every tr('…') in lib/ has a Persian entry with the same {n} placeholders.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/l10n/fa.dart';
import 'package:noxray/l10n/l10n.dart';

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
}
