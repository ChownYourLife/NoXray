// Visual routing (ported from the OpenWrt web UI): flow tiles count and filter rules, on phone and desktop, LTR and RTL.
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/l10n/l10n.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/routing.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  for (final (size, lang) in [(const Size(390, 844), 'en'), (const Size(1280, 860), 'en'), (const Size(390, 844), 'fa')]) {
    testWidgets('flow tiles filter the rule list (${size.width.toInt()} wide, $lang)', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      appLanguage.value = lang;
      addTearDown(() => appLanguage.value = 'en');
      RoutingRule rule(String name, RuleOutbound out, {bool enabled = true}) => RoutingRule()
        ..name = name
        ..enabled = enabled
        ..domains = ['geosite:$name', 'example.$name']
        ..outbound = out;
      final state = AppState()..ready = true;
      state.store.routing.rules = [
        rule('youtube', RuleOutbound.proxy),
        rule('iran', RuleOutbound.direct),
        rule('ads', RuleOutbound.block),
        rule('old', RuleOutbound.block, enabled: false),
      ];
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Directionality(
            textDirection: lang == 'fa' ? TextDirection.rtl : TextDirection.ltr,
            child: const Scaffold(body: RoutingPage()),
          ),
        ),
      ));
      String rows() =>
          tester.widgetList<Text>(find.textContaining(RegExp(r'^(youtube|iran|ads|old)$'))).map((t) => t.data).join(',');
      await tester.scrollUntilVisible(find.text('old'), 300, scrollable: find.byType(Scrollable).first); // the page builds lazily
      expect(rows(), 'youtube,iran,ads,old');
      expect(find.text('geosite:youtube +1'), findsOneWidget);

      await tester.ensureVisible(find.byIcon(Icons.arrow_outward_rounded));
      await tester.tap(find.byIcon(Icons.arrow_outward_rounded)); // the Direct tile
      await tester.pump();
      expect(rows(), 'iran');

      await tester.ensureVisible(find.text(tr('{0} disabled', [1])));
      await tester.tap(find.text(tr('{0} disabled', [1])));
      await tester.pump();
      expect(rows(), 'old');
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    });
  }

  for (final (size, lang) in [(const Size(390, 844), 'fa'), (const Size(1280, 860), 'en')]) {
    testWidgets('a preset opens in the editor and is added (${size.width.toInt()} wide, $lang)', (tester) async {
      Paths.base = Directory.systemTemp.createTempSync('noxray-presets').path; // adding a rule schedules a save
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      appLanguage.value = lang;
      addTearDown(() => appLanguage.value = 'en');
      final state = AppState()..ready = true;
      await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          builder: (context, child) =>
              Directionality(textDirection: lang == 'fa' ? TextDirection.rtl : TextDirection.ltr, child: child!),
          home: const Scaffold(body: RoutingPage()),
        ),
      ));
      Future<void> open() async {
        await tester.tap(find.text(tr('Add rule')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(tr('Presets: games, AI, streaming…')));
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.byType(ActionChip), findsNWidgets(43));
      await tester.tap(find.text(tr('Cancel')));
      await tester.pumpAndSettle();
      expect(find.text(tr('New rule')), findsNothing);

      await open();
      await tester.ensureVisible(find.text('Meta AI / Muse'));
      await tester.tap(find.text('Meta AI / Muse'));
      await tester.pumpAndSettle();
      expect(find.text(tr('New rule')), findsOneWidget);
      expect(state.store.routing.rules, isEmpty); // nothing is saved until Add
      await tester.tap(find.text(tr('Add')));
      await tester.pump();
      final rule = state.store.routing.rules.single;
      expect((rule.name, rule.outbound), ('Meta AI / Muse', RuleOutbound.proxy));
      expect(rule.domains, containsAll(['domain:meta.ai', 'domain:muse.ai', 'domain:museai.com', 'domain:metaaiusercontent.com']));
      await tester.pumpWidget(const SizedBox.shrink());
      state.dispose();
    });
  }
}
