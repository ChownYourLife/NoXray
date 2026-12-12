import 'dart:io';

import '../l10n/l10n.dart';

class CountryInfo {
  const CountryInfo({required this.code, required this.en, required this.fa, required this.emoji});

  final String code;
  final String en;
  final String fa;
  final String emoji;

  String get label => isPersian ? fa : en;
  String get badge => Platform.isWindows ? code : emoji;
}

const otherCountry = CountryInfo(code: 'OTHER', en: 'Other', fa: 'سایر', emoji: '🌐');

const _countries = <String, (String en, String fa)>{
  'AE': ('UAE', 'امارات'),
  'AT': ('Austria', 'اتریش'),
  'AU': ('Australia', 'استرالیا'),
  'BE': ('Belgium', 'بلژیک'),
  'BG': ('Bulgaria', 'بلغارستان'),
  'BR': ('Brazil', 'برزیل'),
  'CA': ('Canada', 'کانادا'),
  'CH': ('Switzerland', 'سوئیس'),
  'CZ': ('Czechia', 'چک'),
  'DE': ('Germany', 'آلمان'),
  'DK': ('Denmark', 'دانمارک'),
  'ES': ('Spain', 'اسپانیا'),
  'FI': ('Finland', 'فنلاند'),
  'FR': ('France', 'فرانسه'),
  'GB': ('United Kingdom', 'بریتانیا'),
  'HK': ('Hong Kong', 'هنگ‌کنگ'),
  'IE': ('Ireland', 'ایرلند'),
  'IN': ('India', 'هند'),
  'IR': ('Iran', 'ایران'),
  'IT': ('Italy', 'ایتالیا'),
  'JP': ('Japan', 'ژاپن'),
  'KR': ('South Korea', 'کره جنوبی'),
  'NL': ('Netherlands', 'هلند'),
  'NO': ('Norway', 'نروژ'),
  'PL': ('Poland', 'لهستان'),
  'RO': ('Romania', 'رومانی'),
  'RU': ('Russia', 'روسیه'),
  'SE': ('Sweden', 'سوئد'),
  'SG': ('Singapore', 'سنگاپور'),
  'TR': ('Turkey', 'ترکیه'),
  'UA': ('Ukraine', 'اوکراین'),
  'US': ('United States', 'آمریکا'),
};

final _keywordRules = <(RegExp, String)>[
  (RegExp(r'\b(germany|deutschland|frankfurt|falkenstein|nuremberg|berlin|munich|de)\b', caseSensitive: false), 'DE'),
  (RegExp(r'\b(netherlands|holland|amsterdam|rotterdam|nl)\b', caseSensitive: false), 'NL'),
  (RegExp(r'\b(france|paris|marseille|strasbourg|fr)\b', caseSensitive: false), 'FR'),
  (RegExp(r'\b(united states|usa|america|new york|los angeles|dallas|chicago|miami|seattle|ashburn|us)\b', caseSensitive: false), 'US'),
  (RegExp(r'\b(united kingdom|britain|england|london|manchester|uk|gb)\b', caseSensitive: false), 'GB'),
  (RegExp(r'\b(turkey|turkiye|istanbul|ankara|izmir|tr)\b', caseSensitive: false), 'TR'),
  (RegExp(r'\b(finland|helsinki|espoo|fi)\b', caseSensitive: false), 'FI'),
  (RegExp(r'\b(sweden|stockholm|gothenburg|se)\b', caseSensitive: false), 'SE'),
  (RegExp(r'\b(switzerland|zurich|geneva|ch)\b', caseSensitive: false), 'CH'),
  (RegExp(r'\b(singapore|sg)\b', caseSensitive: false), 'SG'),
  (RegExp(r'\b(japan|tokyo|osaka|jp)\b', caseSensitive: false), 'JP'),
  (RegExp(r'\b(canada|toronto|montreal|vancouver|ca)\b', caseSensitive: false), 'CA'),
  (RegExp(r'\b(uae|emirates|dubai|abu dhabi|ae)\b', caseSensitive: false), 'AE'),
  (RegExp(r'\b(poland|warsaw|krakow|pl)\b', caseSensitive: false), 'PL'),
  (RegExp(r'\b(italy|milan|rome|it)\b', caseSensitive: false), 'IT'),
  (RegExp(r'\b(spain|madrid|barcelona|es)\b', caseSensitive: false), 'ES'),
  (RegExp(r'\b(austria|vienna|at)\b', caseSensitive: false), 'AT'),
  (RegExp(r'\b(russia|moscow|petersburg|ru)\b', caseSensitive: false), 'RU'),
  (RegExp(r'\b(hong kong|hongkong|hk)\b', caseSensitive: false), 'HK'),
  (RegExp(r'\b(india|mumbai|delhi|bangalore|in)\b', caseSensitive: false), 'IN'),
  (RegExp(r'\b(australia|sydney|melbourne|au)\b', caseSensitive: false), 'AU'),
  (RegExp(r'\b(korea|seoul|kr)\b', caseSensitive: false), 'KR'),
  (RegExp(r'\b(iran|tehran|ir)\b', caseSensitive: false), 'IR'),
  (RegExp(r'\b(norway|oslo|no)\b', caseSensitive: false), 'NO'),
  (RegExp(r'\b(denmark|copenhagen|dk)\b', caseSensitive: false), 'DK'),
  (RegExp(r'\b(czech|czechia|prague|cz)\b', caseSensitive: false), 'CZ'),
  (RegExp(r'\b(romania|bucharest|ro)\b', caseSensitive: false), 'RO'),
  (RegExp(r'\b(bulgaria|sofia|bg)\b', caseSensitive: false), 'BG'),
  (RegExp(r'\b(ukraine|kyiv|kiev|ua)\b', caseSensitive: false), 'UA'),
  (RegExp(r'\b(brazil|sao paulo|br)\b', caseSensitive: false), 'BR'),
  (RegExp(r'\b(ireland|dublin|ie)\b', caseSensitive: false), 'IE'),
  (RegExp(r'\b(belgium|brussels|be)\b', caseSensitive: false), 'BE'),
];

String _emojiFromCode(String code) =>
    String.fromCharCodes(code.codeUnits.map((c) => 0x1F1E6 + c - 0x41));

CountryInfo? detectCountry(String name) {
  final runes = name.runes.toList();
  for (var i = 0; i + 1 < runes.length; i++) {
    final a = runes[i] - 0x1F1E6;
    final b = runes[i + 1] - 0x1F1E6;
    if (a >= 0 && a < 26 && b >= 0 && b < 26) {
      final code = String.fromCharCodes([0x41 + a, 0x41 + b]);
      final entry = _countries[code];
      return CountryInfo(
        code: code,
        en: entry?.$1 ?? code,
        fa: entry?.$2 ?? code,
        emoji: String.fromCharCodes([runes[i], runes[i + 1]]),
      );
    }
  }
  for (final (pattern, code) in _keywordRules) {
    if (pattern.hasMatch(name)) {
      final entry = _countries[code]!;
      return CountryInfo(code: code, en: entry.$1, fa: entry.$2, emoji: _emojiFromCode(code));
    }
  }
  return null;
}

/// The name without flag emoji (used when the flag is shown in a group header or column).
String stripFlagEmoji(String name) {
  final runes = name.runes.where((r) => r < 0x1F1E6 || r > 0x1F1FF);
  final text = String.fromCharCodes(runes).trim();
  return text.isEmpty ? name : text;
}
