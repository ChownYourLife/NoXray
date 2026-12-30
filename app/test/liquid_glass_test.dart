// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  testWidgets('toolbar glass overrides button fills', (tester) async {
    Color? secondaryFill;
    Color? primaryFill;
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(),
      home: Column(
        children: [
          GlassActions(children: [
            Builder(
              builder: (context) {
                secondaryFill = OutlinedButtonTheme.of(context)
                    .style
                    ?.backgroundColor
                    ?.resolve({});
                return OutlinedButton(
                    onPressed: () {}, child: const Text('Group'));
              },
            ),
          ]),
          GlassPrimary(
            child: Builder(
              builder: (context) {
                primaryFill = FilledButtonTheme.of(context)
                    .style
                    ?.backgroundColor
                    ?.resolve({});
                return FilledButton(
                    onPressed: () {}, child: const Text('Primary'));
              },
            ),
          ),
        ],
      ),
    ));
    expect(secondaryFill, Colors.transparent);
    expect(primaryFill, Colors.transparent);
  });

  final host = find.byType(GlassMorph);
  Finder piece(int i) => find.byKey(ValueKey(i));
  Widget group(
    bool expanded, {
    bool reduce = false,
    TextDirection direction = TextDirection.ltr,
    double width = 400,
    Axis orientation = Axis.horizontal,
    EdgeInsets padding = EdgeInsets.zero,
    List<double> sizes = const [50, 50, 50, 50],
    void Function(int)? tap,
  }) =>
      MaterialApp(
        home: Scaffold(
            body: GlassTheme(
          style: GlassStyle(liveBackdrop: false, reduceMotion: reduce),
          child: Directionality(
            textDirection: direction,
            child: Center(
                child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width),
              child: GlassMorph(
                orientation: orientation,
                padding: padding,
                expanded: expanded,
                children: [
                  for (int i = 0; i < sizes.length; ++i)
                    SizedBox.square(
                      dimension: sizes[i],
                      key: ValueKey(i),
                      child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => tap?.call(i),
                          child: Focus(child: Text('tool $i'))),
                    ),
                ],
              ),
            )),
          ),
        )),
      );

  testWidgets('matches the four button footprint and spring through reversal',
      (tester) async {
    await tester.pumpWidget(group(false));
    final initial = tester.getRect(host);
    expect(initial.size, const Size(248, 50));
    for (int i = 0; i < 4; i++) {
      expect(tester.getRect(piece(i)).center, initial.center);
      expect(tester.getRect(piece(i)).width, i == 0 ? 50 : 0);
    }
    await tester.pumpWidget(group(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    final moving = tester.getRect(piece(0)).center;
    // Reference spring, response 460ms, damping ratio 0.91.
    final p = SpringCurve(duration: .46, bounce: .09);
    final progress = p.transform(.1 / p.settlingSeconds);
    expect(moving.dx, closeTo(initial.center.dx - 99 * progress, .05));
    expect(tester.getRect(piece(1)).width,
        closeTo(50 * progress * (2 - progress), .05));
    await tester.pumpWidget(group(false));
    expect(tester.getRect(piece(0)).center, moving);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 8));
    expect(tester.getRect(piece(0)).center.dx, lessThan(moving.dx));
    await tester.pumpAndSettle();
    expect(tester.getRect(piece(0)).center, initial.center);
    await tester.pumpWidget(group(true));
    await tester.pumpAndSettle();
    expect(tester.getRect(host), initial);
    for (int i = 0; i < 4; ++i) {
      expect(tester.getRect(piece(i)).left, initial.left + 66 * i);
    }
  });

  testWidgets(
      'folds from actual layout centers on resize, wrapping, RTL and vertical layouts',
      (tester) async {
    for (final direction in TextDirection.values) {
      for (final axis in Axis.values) {
        for (final width in [400.0, 145.0]) {
          await tester.pumpWidget(group(false,
              direction: direction,
              width: width,
              orientation: axis,
              sizes: const [42, 62, 44],
              padding: const EdgeInsets.fromLTRB(1, 4, 9, 6)));
          final center = tester.getCenter(host);
          for (var i = 0; i < 3; i++) {
            expect(tester.getRect(piece(i)).center, center);
          }
        }
      }
    }
  });

  testWidgets(
      'only the visible lead is focusable, announced and hit when collapsed',
      (tester) async {
    final taps = <int>[];
    await tester.pumpWidget(group(true, tap: taps.add));
    final firstSlot = tester.getCenter(piece(0));
    await tester.pumpWidget(group(false, tap: taps.add));
    expect(
        Focus.of(tester.element(find.text('tool 1'))).canRequestFocus, isFalse);
    expect(find.semantics.byLabel('tool 1'), findsNothing);
    await tester.pumpAndSettle();
    await tester.tapAt(firstSlot);
    await tester.tapAt(tester.getCenter(host));
    expect(taps, [0]);
    await tester.pumpWidget(group(true, tap: taps.add, reduce: true));
    expect(tester.getRect(piece(0)).center, firstSlot);
    expect(
        Focus.of(tester.element(find.text('tool 1'))).canRequestFocus, isTrue);
    await tester.tap(piece(1));
    expect(taps, [0, 1]);
    await tester.pumpWidget(group(false, reduce: true));
    expect(tester.getRect(piece(0)).center, tester.getCenter(host));
  });

  testWidgets('vertical tab rail selects by tap and drag', (tester) async {
    var selected = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: GlassTheme(
          style: const GlassStyle(liveBackdrop: false),
          child: Center(
            child: SizedBox(
              width: 220,
              child: GlassTabRail(
                items: [
                  for (final label in ['Dashboard', 'Servers', 'Settings'])
                    GlassTabRailItem(
                        icon: const Icon(Icons.circle), label: label),
                ],
                selectedIndex: selected,
                onSelected: (index) => selected = index,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Servers'));
    expect(selected, 1);
    await tester.pumpWidget(
      MaterialApp(
        home: GlassTheme(
          style: const GlassStyle(liveBackdrop: false),
          child: Center(
            child: SizedBox(
              width: 220,
              child: GlassTabRail(
                items: [
                  for (final label in ['Dashboard', 'Servers', 'Settings'])
                    GlassTabRailItem(
                        icon: const Icon(Icons.circle), label: label),
                ],
                selectedIndex: selected,
                onSelected: (index) => selected = index,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.drag(find.text('Servers'), const Offset(0, 90));
    expect(selected, 2);
  });
}
