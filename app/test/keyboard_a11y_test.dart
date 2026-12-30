// Keyboard accessibility, onboarding, recovery actions, and plain-look fallback tests.
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/platform/leak_test.dart';
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';
import 'package:noxray/ui/dashboard.dart';
import 'package:noxray/ui/fox.dart';
import 'package:noxray/ui/gpu_guard.dart';
import 'package:noxray/ui/liquid_glass.dart';
import 'package:noxray/ui/settings.dart';
import 'package:noxray/ui/shell.dart';
import 'package:noxray/ui/theme.dart';
import 'package:noxray/ui/widgets.dart';

void main() {
  testWidgets('dashboard tools merge, reverse and remain usable on a phone', (tester) async {
    tester.view.physicalSize = const Size(320, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Paths.base = Directory.systemTemp.createTempSync('noxray-morph').path;
    final state = AppState()..ready = true;
    addTearDown(state.dispose);
    await tester.pumpWidget(AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: DashboardPage()),
        )));
    await tester.pumpAndSettle();
    final tools = find.byType(GlassMorph);
    final rect = tester.getRect(tools);
    expect(rect.size, const Size(248, 50));
    expect(tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.speed_rounded).first).onPressed, isNull);
    await tester.tap(find.byTooltip('Collapse tools'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 125));
    final surfaces = find.descendant(of: tools, matching: find.byType(GlassSurface));
    expect(tester.widgetList<GlassSurface>(surfaces).where((s) => s.materialize > 0), hasLength(1));
    await tester.tap(find.byTooltip('Expand tools'));
    await tester.pumpAndSettle();
    expect(tester.getRect(tools), rect);
    await tester.tap(find.byTooltip('Collapse tools'));
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byTooltip('Expand tools')), rect.center);
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: tools, matching: find.byTooltip('Import')));
    await tester.pumpAndSettle();
    expect(find.text('From a file…'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !NX.glass);

  testWidgets('keyboard-only user can open Import menu, navigate with arrows, and activate an action', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Paths.base = Directory.systemTemp.createTempSync('noxray-kb-import').path;
    final state = AppState()..ready = true;
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: DashboardPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Move keyboard focus directly onto the Import button (no mouse or clipboard shortcut).
    final importButtonFinder = NX.glass
        ? find.widgetWithIcon(IconButton, Icons.content_paste_rounded)
        : find.ancestor(of: find.text('Import').first, matching: find.byWidgetPredicate((w) => w is OutlinedButton));
    expect(importButtonFinder, findsOneWidget);
    final label = NX.glass ? find.byIcon(Icons.content_paste_rounded) : find.text('Import').first;
    final focusNode = Focus.of(tester.element(label), createDependency: false);
    focusNode.requestFocus();
    await tester.pump();

    // Activate Import button with Space -> opens Import menu and autofocuses first row.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.text('Paste from clipboard'), findsOneWidget);
    expect(find.text('From a file…'), findsOneWidget);
    expect(find.text('From a web address…'), findsOneWidget);

    // Move down twice with ArrowDown to "From a web address…" and press Enter.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // The URL import dialog opens with an autofocused URL field; user completes import without clipboard shortcuts.
    expect(find.text('Import from a web address'), findsOneWidget);
    final urlField = tester.widget<TextField>(find.byType(TextField));
    expect(urlField.textDirection, TextDirection.ltr);

    // Cancel cleanly via Escape.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Import from a web address'), findsNothing);
  });

  testWidgets('keyboard-only user can navigate Import menu to Tailscale and complete first import flow',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Paths.base = Directory.systemTemp.createTempSync('noxray-kb-first-import').path;
    final state = AppState()..ready = true;
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: DashboardPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Focus the Fox button (which opens the Import menu when no servers exist) and activate with Space.
    final foxFocusFinder = find.descendant(
      of: find.byType(FoxConnectButton),
      matching: find.byType(Focus),
    );
    expect(foxFocusFinder, findsAtLeastNWidgets(1));
    final foxNode =
        tester.widget<Focus>(foxFocusFinder.first).focusNode ?? Focus.of(tester.element(find.byType(FoxMark)));
    foxNode.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();

    expect(find.text('Sign in to Tailscale…'), findsOneWidget);

    // ArrowDown 4 times to reach "Sign in to Tailscale…", then Enter to open the server editor.
    for (var i = 0; i < 4; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // Fill a VLESS share link into the editor's link box and press Enter, then activate Add via keyboard.
    expect(find.text('Add server'), findsOneWidget);
    await tester.enterText(
      find.byType(TextField).first,
      'trojan://secret@kb.example.com:443#KeyboardServer',
    );
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    final addButtonFinder = find.ancestor(
      of: find.text('Add'),
      matching: find.byWidgetPredicate((w) => w is FilledButton),
    );
    final addFocus = find.descendant(of: addButtonFinder, matching: find.byType(Focus)).first;
    (tester.widget<Focus>(addFocus).focusNode ?? Focus.of(tester.element(find.text('Add')))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(state.store.nodes.length, 1);
    expect(state.store.nodes.single.displayName, 'KeyboardServer');
  });

  testWidgets('default GlassSwitch supports keyboard focus, Space/Enter toggle, and visible focus ring',
      (tester) async {
    var value = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: Scaffold(
          body: Center(
            child: StatefulBuilder(
              builder: (context, setState) => GlassSwitch(
                value: value,
                semanticLabel: 'Plain look',
                onChanged: (v) => setState(() => value = v),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Tab moves keyboard focus onto the GlassSwitch.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();

    // Focus ring renders as an outer Positioned(-3) StadiumBorder around the switch.
    final ringFinder = find.descendant(
      of: find.byType(GlassSwitch),
      matching: find.byWidgetPredicate(
        (w) => w is Positioned && w.left == -3 && w.right == -3 && w.top == -3 && w.bottom == -3,
      ),
    );
    expect(ringFinder, findsOneWidget);

    // Space toggles off -> on.
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(value, isTrue);

    // Enter toggles on -> off.
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(value, isFalse);
  });

  testWidgets('empty Dashboard Fox button opens Import menu instead of showing Choose a server first', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = AppState()..ready = true;
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: DashboardPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Both the header Import button and the Fox button exist.
    expect(find.byType(FoxConnectButton), findsOneWidget);
    await tester.tap(find.byType(FoxConnectButton));
    await tester.pumpAndSettle();

    // Opens the same Import menu and never sets the "Choose a server first." error banner.
    expect(find.text('Paste from clipboard'), findsOneWidget);
    expect(find.text('From a web address…'), findsOneWidget);
    expect(state.banner, isNull);
  });

  testWidgets('Dashboard failure state shows Retry, Switch server, and Open logs recovery actions', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final node = Node()
      ..name = 'DE1'
      ..address = 'de.example.com';
    final state = AppState()
      ..ready = true
      ..status = ConnStatus.failed
      ..failureMessage = 'Port 10808 is already in use.'
      ..failedStage = ConnectStage.startingCore;
    state.store
      ..nodes = [node]
      ..selected = Target.node(node.id);
    addTearDown(state.dispose);

    Section? navigatedTo;
    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: ShellNav(
            go: (s) => navigatedTo = s,
            child: const Scaffold(body: DashboardPage()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Switch server'), findsOneWidget);
    expect(find.text('Open logs'), findsOneWidget);

    await tester.tap(find.text('Open logs'));
    await tester.pump();
    expect(navigatedTo, Section.logs);

    await tester.tap(find.text('Switch server'));
    await tester.pump();
    expect(navigatedTo, Section.servers);
  });

  testWidgets('GpuFrameGuard unregisters its callback when plain look activates and Settings stays in sync',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    Paths.base = Directory.systemTemp.createTempSync('noxray-gpu-guard').path;
    final state = AppState()..ready = true;
    addTearDown(state.dispose);

    final guard = GpuFrameGuard(warmupFrames: 1, windowSize: 2, slowThresholdMs: 30, slowTriggerCount: 2);
    guard.attach(state);
    expect(guard.isAttached, isTrue);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: SettingsPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Initially off.
    GlassSwitch plainSwitch() =>
        tester.widgetList<GlassSwitch>(find.byType(GlassSwitch)).firstWhere((s) => s.semanticLabel == 'Plain look');
    expect(plainSwitch().value, isFalse);

    // Auto fallback activates plain look -> guard detaches and Settings switch reflects ON.
    state.activateAutoPlainLook(48.0);
    await tester.pumpAndSettle();

    expect(guard.isAttached, isFalse);
    expect(state.isPlainLookActive, isTrue);
    expect(state.plainLookAutoActive, isTrue);
    expect(plainSwitch().value, isTrue);
    expect(find.textContaining('Turned on automatically after slow frames'), findsOneWidget);

    // Turning it off in Settings clears plainLook and sets plainLookAutoDismissed.
    state.setPlainLook(false);
    await tester.pumpAndSettle();
    expect(state.isPlainLookActive, isFalse);
    expect(state.plainLookAutoActive, isFalse);
    expect(state.plainLookAutoDismissed, isTrue);
    expect(plainSwitch().value, isFalse);

    // Re-attaching after dismissal stays detached.
    guard.attach(state);
    expect(guard.isAttached, isFalse);
  });

  testWidgets('Dashboard shows Auto failover cap, active choice, and switch reason from AppState', (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final state = AppState()
      ..ready = true
      ..status = ConnStatus.connected;
    for (var i = 0; i < 34; i++) {
      state.store.nodes.add(Node()
        ..id = 'node-$i'
        ..name = 'Node $i'
        ..address = 'n$i.example.com'
        ..port = 443
        ..proto = ProxyProtocol.trojan
        ..password = 'pw');
    }
    state.store.selected = const Target.auto();
    addTearDown(state.dispose);

    // Simulate initial balancer choice and then failover to a faster server.
    state.observeAccessLineForTest(
      '2026/12/24 12:00:00 from 127.0.0.1:50000 accepted tcp:example.com:443 [http-in -> proxy.m0]',
      runningTarget: const Target.auto(),
    );
    state.observeAccessLineForTest(
      '2026/12/24 12:00:05 from 127.0.0.1:50001 accepted tcp:example.com:443 [http-in -> proxy.m2]',
      runningTarget: const Target.auto(),
    );

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: DashboardPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('Using Node 2'), findsOneWidget);
    expect(find.textContaining('32 of 34 eligible servers (cap 32)'), findsOneWidget);
    expect(find.textContaining('Failover / faster server'), findsOneWidget);
  });

  testWidgets('Dashboard surfaces incomplete sequential chain replacement prompt and opens chain editor',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final hopA = Node()
      ..id = 'hop-a'
      ..name = 'Entry A'
      ..address = 'a.example.com';
    final replacement = Node()
      ..id = 'hop-b'
      ..name = 'Exit B'
      ..address = 'b.example.com';
    final chain = ProxyChain()
      ..id = 'chain-1'
      ..name = 'Two-hop'
      ..hops = ['hop-a', 'deleted-hop'];
    final state = AppState()..ready = true;
    state.store
      ..nodes = [hopA, replacement]
      ..chains = [chain]
      ..selected = Target.chain(chain.id);
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: DashboardPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(state.activeTargetIncomplete, isTrue);
    expect(find.byType(IncompleteChainNotice), findsOneWidget);
    expect(find.text('Choose replacement'), findsOneWidget);

    await tester.tap(find.text('Choose replacement'));
    await tester.pumpAndSettle();

    expect(find.text('Edit chain'), findsOneWidget);
    expect(find.text('Missing server'), findsOneWidget);
    expect(find.text('Replace'), findsOneWidget);
  });

  testWidgets('Dashboard leak test card renders labeled Proxy exit, OS DNS, IPv6, and WebRTC sections', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    dashboardDetails.value = true;
    addTearDown(() => dashboardDetails.value = false);

    final state = AppState()..ready = true;
    state.leakReport = LeakReport(
      ip: '198.51.100.20',
      country: 'Germany',
      countryCode: 'DE',
      provider: 'ExampleNet',
      dnsServers: const [
        DnsServer(ip: '1.1.1.1', country: 'United States', countryCode: 'US', asn: 'AS13335 Cloudflare')
      ],
      osDnsServers: const [
        DnsServer(ip: '203.0.113.53', country: 'France', countryCode: 'FR', asn: 'AS64500 Local ISP')
      ],
      viaNoXray: true,
      tunMode: false,
      osDnsLeak: true,
      ipv6: '2001:db8::20',
      score: IpScore(score: 85, factors: const [], checked: 4),
    );
    addTearDown(state.dispose);

    await tester.pumpWidget(
      AppScope(
        state: state,
        child: MaterialApp(
          theme: buildTheme(),
          home: const Scaffold(body: DashboardPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('WebRTC'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    expect(find.byType(LeakCheckSectionsView), findsOneWidget);
    expect(find.text('Proxy exit'), findsOneWidget);
    expect(find.text('OS DNS'), findsOneWidget);
    expect(find.text('IPv6'), findsOneWidget);
    expect(find.text('WebRTC'), findsOneWidget);
    expect(find.textContaining('IPv6 routed via exit: 2001:db8::20'), findsOneWidget);
    expect(find.textContaining('203.0.113.53'), findsOneWidget);
  });
}
