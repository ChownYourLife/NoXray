// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/l10n/l10n.dart';
import 'package:noxray/platform/engine.dart';
import 'package:noxray/ui/dashboard.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  tearDown(() => appLanguage.value = 'en');

  test(
      'NX.display sets Vazirmatn fallback in English and tall line-height in Persian',
      () {
    appLanguage.value = 'en';
    final en = NX.display(24);
    expect(en.fontFamily, isNull);
    expect(en.fontFamilyFallback, contains('Vazirmatn'));
    expect(en.height, 1.15);

    appLanguage.value = 'fa';
    final fa = NX.display(24);
    expect(fa.fontFamily, 'Vazirmatn');
    expect(fa.fontFamilyFallback, contains('Vazirmatn'));
    expect(fa.height, greaterThan(1.25));
    expect(fa.letterSpacing, 0);
  });

  testWidgets('StatTile keeps speed units LTR inside an RTL Persian tree',
      (tester) async {
    appLanguage.value = 'fa';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: const Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(body: StatTile(title: 'آپلود', value: '0 B/s')),
        ),
      ),
    );

    final valueText = tester.widget<Text>(find.text('0 B/s'));
    expect(valueText.textDirection, TextDirection.ltr);
  });

  testWidgets(
      'LatencyBadge keeps ms values LTR and translates error labels in Persian',
      (tester) async {
    appLanguage.value = 'fa';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Scaffold(
            body: Column(children: [
              LatencyBadge(result: LatencyResult.success(42)),
              LatencyBadge(result: LatencyResult.failure('Timeout')),
            ]),
          ),
        ),
      ),
    );

    final msText = tester.widget<Text>(find.text('42 ms'));
    expect(msText.textDirection, TextDirection.ltr);
    expect(find.text('اتمام مهلت'), findsOneWidget);
  });

  testWidgets(
      'LatencyBadge uses stronger green below 500 ms and green below 1000 ms',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Column(children: [
            for (final ms in [499, 500, 999, 1000])
              LatencyBadge(result: LatencyResult.success(ms)),
          ]),
        ),
      ),
    );

    final badges = find.byType(LatencyBadge);
    final colors = <Color?>[];
    for (var i = 0; i < badges.evaluate().length; i++) {
      final container = tester.widget<Container>(
          find.descendant(of: badges.at(i), matching: find.byType(Container)));
      colors.add((container.decoration! as BoxDecoration).color);
    }
    expect(
        colors, [NX.greenFastTint, NX.greenTint, NX.greenTint, NX.orangeTint]);
  });

  for (final (lang, dir) in [
    ('en', TextDirection.ltr),
    ('fa', TextDirection.rtl)
  ]) {
    testWidgets(
        'NxDropdown opens popover with checkmark and selects item ($lang)',
        (tester) async {
      appLanguage.value = lang;
      String selected = 'a';
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Directionality(
            textDirection: dir,
            child: Scaffold(
              body: Center(
                child: StatefulBuilder(
                  builder: (context, setState) => NxDropdown<String>(
                    value: selected,
                    items: const [
                      ('a', 'Alpha'),
                      ('b', 'Beta'),
                      ('c', 'Gamma')
                    ],
                    onChanged: (v) => setState(() => selected = v),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Alpha'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      final glass = find.byType(GlassSurface);
      expect(glass, findsOneWidget);
      expect(find.ancestor(of: glass, matching: find.byType(FadeTransition)),
          findsNothing);
      expect(find.ancestor(of: glass, matching: find.byType(Opacity)),
          findsNothing);

      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      expect(find.text('Beta'), findsOneWidget);

      await tester.tap(find.text('Beta'));
      await tester.pumpAndSettle();

      expect(selected, 'b');
      expect(find.byIcon(Icons.check_rounded), findsNothing);
    });
  }

  testWidgets(
      'showNxMenu renders actions and dividers and returns tapped value',
      (tester) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: FilledButton(
                onPressed: () async {
                  result = await showNxMenu<String>(
                    context: context,
                    anchor: const Rect.fromLTWH(100, 100, 140, 36),
                    items: const [
                      NxMenuAction(
                          value: 'edit',
                          icon: Icons.edit_outlined,
                          label: 'Edit'),
                      NxMenuDivider(),
                      NxMenuAction(
                          value: 'delete',
                          icon: Icons.delete_outline_rounded,
                          label: 'Delete',
                          destructive: true),
                    ],
                  );
                },
                child: const Text('Open menu'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open menu'));
    await tester.pumpAndSettle();

    expect(find.text('Edit'), findsOneWidget);
    expect(find.text('Delete'), findsOneWidget);
    expect(find.byType(Divider), findsOneWidget);

    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();

    expect(result, 'delete');
  });

  for (final direction in TextDirection.values) {
    testWidgets(
        'GlassTabBar bubble sits under the selected tab (${direction.name})',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(),
        home: Directionality(
          textDirection: direction,
          child: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: SizedBox(
                width: 300,
                child: GlassTabBar(
                  items: const [
                    GlassTabItem(icon: Icon(Icons.home), label: 'A'),
                    GlassTabItem(icon: Icon(Icons.list), label: 'B'),
                    GlassTabItem(icon: Icon(Icons.more_horiz), label: 'C'),
                  ],
                  selectedIndex: 0,
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final bubble = find.byWidgetPredicate((w) => w is PositionedDirectional);
      expect(tester.getCenter(bubble).dx,
          closeTo(tester.getCenter(find.text('A')).dx, 1));
    });
  }
}
