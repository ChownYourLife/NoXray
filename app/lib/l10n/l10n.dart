import 'package:flutter/widgets.dart';

import 'fa.dart';

/// The interface language: 'en' or 'fa'. Persian also turns the layout right-to-left
/// (MaterialApp's locale follows this).
final appLanguage = ValueNotifier<String>('en');

bool get isPersian => appLanguage.value == 'fa';

/// English text in, the current language out; `{0}`, `{1}`… are filled from [args].
/// Text without a Persian entry stays English.
String tr(String en, [List<Object?> args = const []]) {
  var s = isPersian ? (faStrings[en] ?? en) : en;
  for (var i = 0; i < args.length; i++) {
    s = s.replaceAll('{$i}', '${args[i]}');
  }
  return s;
}

void setLanguage(String language) {
  if (appLanguage.value == language) return;
  appLanguage.value = language;
  // Most widgets are const and don't depend on the locale, so rebuild them all to run every tr() again.
  void rebuild(Element element) {
    element.markNeedsBuild();
    element.visitChildren(rebuild);
  }

  WidgetsBinding.instance.rootElement?.visitChildren(rebuild);
}
