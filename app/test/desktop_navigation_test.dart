import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/main.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/dashboard.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/servers.dart';
import 'package:noxray/ui/shell.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  final mac = TargetPlatformVariant.only(TargetPlatform.macOS);

  Future<_NavigationState> openWindow(WidgetTester tester,
      {Size size = const Size(1180, 780)}) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    addTearDown(tester.view.reset);
    final base = Directory.systemTemp.createTempSync('noxray-navigation');
    Paths.base = base.path;
    final state = _NavigationState()..ready = true;
    for (var i = 0; i < 4; i++) {
      final sub = ProxySubscription()..name = 'Provider $i';
      state.store.subscriptions.add(sub);
      for (var j = 0; j < 10; j++) {
        state.store.nodes.add(Node()
          ..name = 'Demo $i-$j'
          ..address = 'node-$i-$j.example'
          ..subscriptionID = sub.id);
      }
    }
    addTearDown(() {
      dashboardDetails.value = false;
      state.dispose();
      base.deleteSync(recursive: true);
    });
    await tester.pumpWidget(NoXrayApp(state: state));
    await tester.pumpAndSettle();
    return state;
  }

  Future<void> sidebar(WidgetTester tester, Section section) async {
    await tester.tap(find.text(section.title).last,
        kind: PointerDeviceKind.mouse);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 65));
  }

  testWidgets(
      'rapid sidebar clicks leave just the new page visible and interactive',
      (tester) async {
    await openWindow(tester);
        expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    for (final section in [
      Section.servers,
      Section.settings,
      ...Section.values
    ]) {
      await sidebar(tester, section);
      expect(
          tester
              .widgetList<PageHeader>(find.byType(PageHeader))
              .map((h) => h.title),
          [section.title]);
      expect(tester.takeException(), isNull);
    }
    await tester.pumpAndSettle();
  }, variant: mac, skip: !NX.glass);

  testWidgets(
      'an interrupted trip back to Servers keeps one working search field',
      (tester) async {
    await openWindow(tester);
    await sidebar(tester, Section.servers);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField), kind: PointerDeviceKind.mouse);
    await tester.pump();
    await sidebar(tester, Section.settings);
    await sidebar(tester, Section.servers);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Demo 1-1');
    await tester.pumpAndSettle();
    expect(find.byType(NodeRow), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(NodeRow), matching: find.text('Demo 1-1')),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: mac);

  testWidgets(
      'a server click selects immediately and a second click connects once',
      (tester) async {
    final state = await openWindow(tester);
    await sidebar(tester, Section.servers);
    await tester.pumpAndSettle();
    final row = find.byType(NodeRow).first;
    final target = Target.node(tester.widget<NodeRow>(row).node.id);
    final point = tester.getCenter(row);
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pump(const Duration(milliseconds: 16));
    expect(state.store.selected, target);
    expect(state.connectionsRequested, isEmpty);
    await tester.pump(const Duration(milliseconds: 90));
    await tester.tapAt(point, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(state.connectionsRequested, [target]);
    await tester.tap(find.byTooltip('More').first,
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Edit…'), findsOneWidget);
    expect(state.connectionsRequested, [target]);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
  }, variant: mac);

  testWidgets('changing section commits the active Settings field',
      (tester) async {
    final state = await openWindow(tester);
    await sidebar(tester, Section.settings);
    await tester.pumpAndSettle();
    final field = find.descendant(
        of: find.byType(CommitField).first, matching: find.byType(TextField));
    await tester.ensureVisible(field);
    await tester.enterText(field, '23456');
    await tester.pump();
    await sidebar(tester, Section.logs);
    await tester.pumpAndSettle();
    expect(state.store.settings.inbound.socksPort, 23456);
  }, variant: mac);

  testWidgets(
      'desktop content scrolls below the header without filtering other rows',
      (tester) async {
    await openWindow(tester);
    await sidebar(tester, Section.settings);
    await tester.pumpAndSettle();
    final header = tester.getRect(find.byType(PageHeader));
    final body = find.byType(CustomScrollView);
    await tester.drag(body, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(PageHeader)), header);
    expect(tester.getTopLeft(body).dy, greaterThanOrEqualTo(header.bottom));
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(tester.takeException(), isNull);
  }, variant: mac, skip: !NX.glass);

  testWidgets(
      'mouse navigation, tools and menus at the minimum Mac window size',
      (tester) async {
    await openWindow(tester, size: const Size(880, 600));
    for (final section in [...Section.values.skip(1), Section.dashboard]) {
      await sidebar(tester, section);
      await tester.pumpAndSettle();
      expect(tester.widget<PageHeader>(find.byType(PageHeader)).title,
          section.title);
    }
    final tools = find.byType(GlassMorph);
    await tester.tap(
        find.descendant(of: tools, matching: find.byTooltip('Import')),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.tap(find.text('From a web address…'),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Import from a web address'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(
        find.descendant(of: tools, matching: find.byTooltip('Servers')),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.byType(ServersPage), findsOneWidget);
    final list = tester.allStates.whereType<ScrollableState>().firstWhere(
        (state) => state.position.maxScrollExtent > 0);
    list.position.jumpTo(list.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(find.byType(NodeRow), findsWidgets);
    await tester.pumpAndSettle();
    await tester.longPress(find.byType(NodeRow).first,
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    expect(find.text('Edit…'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: mac, skip: !NX.glass);
}

class _NavigationState extends AppState {
  final connectionsRequested = <Target>[];

  @override
  void selectAndConnect(Target target) => connectionsRequested.add(target);
}
