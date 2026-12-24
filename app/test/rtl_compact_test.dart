// Compact-width layout safety, Persian RTL directionality, lazy Connections, and incremental Logs tests.
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/access_log.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/l10n/l10n.dart';
import 'package:noxray/platform/engine.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/state/log_store.dart';
import 'package:noxray/ui/chains.dart';
import 'package:noxray/ui/connections.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/logs.dart';
import 'package:noxray/ui/node_editor.dart';
import 'package:noxray/ui/servers.dart';
import 'package:noxray/ui/settings.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  tearDown(() => appLanguage.value = 'en');

  for (final width in [320.0, 360.0]) {
    testWidgets('ServersPage renders without RenderFlex overflow at ${width.toInt()}px width', (tester) async {
      tester.view.physicalSize = Size(width, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final store = AppStore();
      final sub = ProxySubscription()
        ..name = 'Very Long Subscription Provider Name'
        ..url = 'https://sub.example.com/very/long/path'
        ..totalBytes = 100 * 1024 * 1024 * 1024
        ..downloadBytes = 64 * 1024 * 1024 * 1024;
      store.subscriptions.add(sub);
      final node = Node()
        ..name = '🇩🇪 Frankfurt Ultra-Fast Premium Node 01 | VLESS Reality Vision'
        ..address = 'frankfurt-01.example.com'
        ..port = 443
        ..proto = ProxyProtocol.vless
        ..tls.security = 'tls'
        ..tls.allowInsecure = true
        ..subscriptionID = sub.id;
      store.nodes.add(node);
      store.selected = Target.node(node.id);

      final state = AppState()
        ..store = store
        ..ready = true;
      state.latencies[node.id] = LatencyResult.success(142);
      addTearDown(state.dispose);

      await tester.pumpWidget(
        AppScope(
          state: state,
          child: MaterialApp(
            theme: buildTheme(),
            home: const Scaffold(body: ServersPage()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(NodeRow), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Also switch to "By source" mode (with Subscription usage header) at the same narrow width.
      await tester.tap(find.text('By source'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(NodeRow),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.byType(NodeRow), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('GlassSwitch moves thumb in reading direction for LTR and RTL (Persian)', (tester) async {
    Future<double> thumbCenterX(TextDirection dir, bool value) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildTheme(),
          home: Directionality(
            textDirection: dir,
            child: Scaffold(
              body: Center(
                child: GlassSwitch(value: value, onChanged: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final thumb = find.descendant(
        of: find.byType(GlassSwitch),
        matching: find.byType(AnimatedPositionedDirectional),
      );
      return tester.getCenter(thumb).dx;
    }

    final ltrOff = await thumbCenterX(TextDirection.ltr, false);
    final ltrOn = await thumbCenterX(TextDirection.ltr, true);
    expect(ltrOn, greaterThan(ltrOff));

    final rtlOff = await thumbCenterX(TextDirection.rtl, false);
    final rtlOn = await thumbCenterX(TextDirection.rtl, true);
    // In RTL, OFF sits at start (right) and ON moves toward end (left).
    expect(rtlOn, lessThan(rtlOff));
  });

  testWidgets('ChainsPage flips hop arrows in Persian RTL and highlights incomplete chains', (tester) async {
    tester.view.physicalSize = const Size(900, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    appLanguage.value = 'fa';
    final nodeA = Node()
      ..id = 'n-a'
      ..name = 'Entry';
    final chain = ProxyChain()
      ..name = 'Two-hop'
      ..hops = ['n-a', 'missing-hop'];
    final state = AppState()..ready = true;
    state.store
      ..nodes = [nodeA]
      ..chains = [chain];
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: ChainsPage()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // RTL sequential chain renders arrow_back_rounded instead of arrow_forward_rounded.
    expect(find.byIcon(Icons.arrow_back_rounded), findsNWidgets(3));
    expect(find.byIcon(Icons.arrow_forward_rounded), findsNothing);
    // Incomplete chain badge and replacement CTA are visible.
    expect(find.text(tr('Incomplete')), findsOneWidget);
    expect(find.text(tr('Choose replacement')), findsOneWidget);
  });

  testWidgets('Settings custom Geo URL fields and NodeEditor address/port fields stay LTR in Persian RTL',
      (tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appLanguage.value = 'fa';

    Paths.base = Directory.systemTemp.createTempSync('noxray-rtl-fields').path;
    final state = AppState()..ready = true;
    state.store.settings.geoSource = GeoSource.custom;
    state.store.settings.geoipURL = 'https://example.com/geoip.dat';
    state.store.settings.geositeURL = 'https://example.com/geosite.dat';
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: SettingsPage()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text(tr('geoip.dat address')),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final geoipField = tester.widget<TextField>(
      find.descendant(
        of: find.ancestor(of: find.text(tr('geoip.dat address')), matching: find.byType(TextFormField)),
        matching: find.byType(TextField),
      ),
    );
    final geositeField = tester.widget<TextField>(
      find.descendant(
        of: find.ancestor(of: find.text(tr('geosite.dat address')), matching: find.byType(TextFormField)),
        matching: find.byType(TextField),
      ),
    );
    expect(geoipField.textDirection, TextDirection.ltr);
    expect(geositeField.textDirection, TextDirection.ltr);

    // NodeEditor technical fields stay LTR in RTL.
    final node = Node()
      ..name = 'سرور'
      ..address = 'node.example.com'
      ..port = 443;
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(body: NodeEditor(node: node)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final addrField = tester.widget<TextField>(
      find.descendant(
        of: find.ancestor(of: find.text(tr('Address')), matching: find.byType(TextFormField)),
        matching: find.byType(TextField),
      ),
    );
    final portField = tester.widget<TextField>(
      find.descendant(
        of: find.ancestor(of: find.text(tr('Port')), matching: find.byType(TextFormField)),
        matching: find.byType(TextField),
      ),
    );
    expect(addrField.textDirection, TextDirection.ltr);
    expect(portField.textDirection, TextDirection.ltr);
  });

  testWidgets('ConnectionsPage lazily builds only visible rows from 400 connections', (tester) async {
    if (!isDesktop) return;
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = AppState()
      ..ready = true
      ..status = ConnStatus.connected;
    final now = DateTime.now();
    for (var i = 0; i < 400; i++) {
      state.connections.add(ConnectionEntry(
        time: now.add(Duration(seconds: i)),
        network: 'tcp',
        host: 'site$i.example.com',
        port: 443,
        inbound: 'http-in',
        outbound: 'proxy',
        sourceHost: '127.0.0.1',
        sourcePort: 40000 + i,
      ));
    }
    state.connectionsVersion.value++;
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: ConnectionsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Only rows near the viewport should be built (far fewer than 400).
    final built = find.byType(ConnectionRow).evaluate().length;
    expect(built, inInclusiveRange(1, 40));
    expect(find.text('site399.example.com:443'), findsOneWidget);
    expect(find.text('site0.example.com:443'), findsNothing);
  });

  testWidgets('LogsPage supports Pause/Resume and incremental live filtering', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = AppState()..ready = true;
    state.logs.add('initial boot ok', LogLevel.info);
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: LogsPage()),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();

    expect(find.textContaining('initial boot ok'), findsOneWidget);
    expect(find.text('Pause'), findsOneWidget);
    expect(find.text('Following'), findsOneWidget);

    // Pause live updates.
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(find.text('Resume'), findsOneWidget);

    // Add a new log line while paused -> should NOT appear until resumed, but Resume count updates.
    state.logs.add('arrived while paused', LogLevel.info);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('arrived while paused'), findsNothing);
    expect(find.text('Resume (1)'), findsOneWidget);

    // Resume -> queued line appears immediately.
    await tester.tap(find.text('Resume (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('arrived while paused'), findsOneWidget);

    // Live incremental append while unpaused.
    state.logs.add('incremental live line', LogLevel.warning);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.textContaining('incremental live line'), findsOneWidget);
  });
}
