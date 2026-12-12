// The menu bar / tray icon and the window's behaviour on desktop: closing the window keeps
// NoXray running in the menu bar (macOS) or tray (Windows, Linux).
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:tray_manager/tray_manager.dart';
import 'package:window_manager/window_manager.dart';

import '../core/country.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'shell.dart' show statusLook;
import 'theme.dart';

/// macOS Reduce Transparency and Increase Contrast, which the glass follows (see main.dart).
final displayOptions = ValueNotifier<({bool reduceTransparency, bool increaseContrast})>(
    (reduceTransparency: false, increaseContrast: false));

/// Builds the state snapshot sent to the macOS menu bar popover.
Map<String, Object?> buildPopoverPayload(AppState state) {
  final (title, _) = statusLook(state);
  final active = state.activeTarget;
  final selected = state.store.selected;
  final selectedKey = selected == null
      ? ''
      : (selected.isAuto ? 'auto' : (selected.isNode ? 'node:${selected.id}' : 'chain:${selected.id}'));
  final autoActiveName = active != null && active.isAuto && state.isConnected ? state.detailOf(active) : '';
  final alerts = state.accountAlerts;
  final top = state.topFastestNodes(limit: 3);
  return <String, Object?>{
    'status': state.status.name,
    'connectStage': state.connectStage?.index ?? -1,
    'failedStage': state.failedStage?.index ?? -1,
    'statusTitle': title,
    'targetName': state.nameOf(active),
    'autoActiveName': autoActiveName,
    'isOn': state.isOn,
    'isBusy': state.isTransitioning,
    'uploadText': Format.speed(state.traffic.upload),
    'downloadText': Format.speed(state.traffic.download),
    'alertMessage': alerts.isEmpty ? '' : alerts.first.message,
    'isPersian': isPersian,
    'selectedKey': selectedKey,
    'topServers': [
      for (final node in top)
        <String, Object?>{
          'key': 'node:${node.id}',
          'flag': detectCountry(node.name)?.emoji ?? '',
          'name': stripFlagEmoji(node.displayName),
          'msText': state.latencies[node.id]?.milliseconds != null ? '${state.latencies[node.id]!.milliseconds} ms' : '',
          'selected': selected == Target.node(node.id),
        },
    ],
    'labels': <String, String>{
      'connect': tr('Connect'),
      'disconnect': tr('Disconnect'),
      'cancel': tr('Cancel'),
      'autoTitle': tr('Auto (fastest)'),
      'fastestTitle': tr('Fastest servers'),
      'testSpeeds': tr('Test speeds'),
      'openApp': tr('Open NoXray'),
      'quit': tr('Quit NoXray'),
      'renew': tr('Renew'),
    },
  };
}

class DesktopIntegration with TrayListener, WindowListener {
  DesktopIntegration._();
  static final instance = DesktopIntegration._();

  late AppState _state;
  bool _quitting = false;
  bool _popoverOpen = false;
  Timer? _trayTimer;
  String? _iconKey;
  final Map<String, Uint8List> _iconBytesCache = {};

  Future<void> init(AppState state, {required bool startHidden}) async {
    _state = state;
    await windowManager.ensureInitialized();
    final options = WindowOptions(
      size: const Size(1180, 780),
      minimumSize: const Size(880, 600),
      center: true,
      title: 'NoXray',
      backgroundColor: NX.background,
      titleBarStyle: Platform.isMacOS ? TitleBarStyle.hidden : TitleBarStyle.normal,
    );
    unawaited(windowManager.waitUntilReadyToShow(options, () async {
      if (startHidden) {
        await windowManager.hide();
        await _setDockIcon(false);
      } else {
        await windowManager.show();
        await windowManager.focus();
      }
    }));
    await windowManager.setPreventClose(true);
    if (Platform.isMacOS) {
      appLanguage.addListener(_syncWindowButtons);
      appLanguage.addListener(_scheduleTrayUpdate);
      _syncWindowButtons();
      _menubar.setMethodCallHandler(_handleMenuBarCall);
      // Liquid Glass: inside the inset sidebar's corner rather than on its edge.
      if (NX.glass) {
        unawaited(_window.invokeMethod<void>('setButtonsOffset', [12.0, 7.0]).catchError((Object _) {}));
        _window.setMethodCallHandler((call) async {
          if (call.method == 'displayOptionsChanged') _setDisplayOptions(call.arguments);
        });
        try {
          _setDisplayOptions(await _window.invokeMethod<Object?>('displayOptions'));
        } on Object {
          // Older runner without the method: keep the defaults.
        }
      }
    } else {
      trayManager.addListener(this);
    }
    windowManager.addListener(this);
    state.addListener(_scheduleTrayUpdate);
    state.traffic.addListener(_onTrafficTick);
    // Fire and forget so window creation never waits on menu serialization.
    unawaited(_updateTray());
  }

  static const _window = MethodChannel('noxray/window');
  static const _menubar = MethodChannel('noxray/menubar');

  Future<void> _handleMenuBarCall(MethodCall call) async {
    final s = _state;
    switch (call.method) {
      case 'popoverVisibilityChanged':
        _popoverOpen = call.arguments == true;
        if (_popoverOpen) unawaited(_pushMacPopoverState());
      case 'toggleConnection':
        s.toggleConnection();
      case 'selectTarget':
        final key = call.arguments is String ? call.arguments as String : '';
        _selectKey(key);
      case 'testAll':
        if (s.store.nodes.isNotEmpty) unawaited(s.testAll());
      case 'openWindow':
        unawaited(showWindow());
      case 'openRenewBot':
        s.openRenewBot();
      case 'quit':
        unawaited(quit());
    }
  }

  void _selectKey(String key) {
    final s = _state;
    final value = key.contains(':') ? key.substring(key.indexOf(':') + 1) : '';
    if (key == 'auto') {
      s.select(const Target.auto());
    } else if (key.startsWith('node:')) {
      s.select(Target.node(value));
    } else if (key.startsWith('chain:')) {
      s.select(Target.chain(value));
    }
  }

  static void _setDisplayOptions(Object? options) {
    if (options is! Map) return;
    displayOptions.value = (
      reduceTransparency: options['reduceTransparency'] == true,
      increaseContrast: options['increaseContrast'] == true,
    );
  }

  /// macOS: the window buttons sit on the right in Persian (MainFlutterWindow.swift).
  void _syncWindowButtons() =>
      unawaited(_window.invokeMethod<void>('setButtonsTrailing', isPersian).catchError((Object _) {}));

  /// macOS: the Dock icon shows only while the window is open, like a menu bar app.
  Future<void> _setDockIcon(bool visible) async {
    if (!Platform.isMacOS) return;
    try {
      await windowManager.setSkipTaskbar(!visible);
    } on Object {
      // Older window_manager builds: keep the Dock icon.
    }
  }

  Future<void> showWindow() async {
    await _setDockIcon(true);
    await windowManager.show();
    await windowManager.focus();
  }

  /// Cleans up (system proxy, kill switch, TUN) and exits. [afterCleanup] runs once the network is
  /// given back (the updater starts its installer there); if it throws, NoXray stays open.
  Future<void> quit({Future<void> Function()? afterCleanup}) async {
    if (_quitting) return;
    _quitting = true;
    await _state.prepareForQuit();
    if (afterCleanup != null) {
      try {
        await afterCleanup();
      } on Object catch (e) {
        _quitting = false;
        _state.show(e.toString(), error: true);
        return;
      }
    }
    try {
      if (Platform.isMacOS) {
        await _menubar.invokeMethod<void>('destroy');
      } else {
        await trayManager.destroy();
      }
    } on Object {
      // ignore
    }
    exit(0);
  }

  void _onTrafficTick() {
    if (!_popoverOpen || !Platform.isMacOS) return;
    unawaited(_pushMacPopoverState());
  }

  void _scheduleTrayUpdate() {
    _trayTimer?.cancel();
    _trayTimer = Timer(const Duration(milliseconds: 250), _updateTray);
  }

  String _iconPath(String key) {
    if (Platform.isMacOS) return 'assets/tray/mac_$key.png';
    if (Platform.isWindows) return 'assets/tray/win_$key.ico';
    return 'assets/tray/linux_$key.png';
  }

  Future<void> _pushMacPopoverState() async {
    try {
      await _menubar.invokeMethod<void>('updateState', buildPopoverPayload(_state));
    } on Object {
      // ignore in headless tests
    }
  }

  Future<void> _updateTray() async {
    final s = _state;
    final key = s.trayState;
    if (Platform.isMacOS) {
      try {
        if (key != _iconKey) {
          _iconKey = key;
          var bytes = _iconBytesCache[key];
          if (bytes == null) {
            final data = await rootBundle.load(_iconPath(key));
            bytes = data.buffer.asUint8List();
            _iconBytesCache[key] = bytes;
          }
          final (title, _) = statusLook(s);
          await _menubar.invokeMethod<void>('setIcon', {'bytes': bytes, 'tooltip': 'NoXray · $title'});
        }
        await _pushMacPopoverState();
      } on Object {
        // ignore in headless tests
      }
      return;
    }
    try {
      if (key != _iconKey) {
        _iconKey = key;
        await trayManager.setIcon(_iconPath(key));
      }
      if (!Platform.isLinux) {
        final (title, _) = statusLook(s);
        await trayManager.setToolTip('NoXray · $title');
      }
      await trayManager.setContextMenu(_menu());
    } on Object {
      // The tray isn't available (e.g. no appindicator on this Linux desktop).
    }
  }

  Menu _menu() {
    final s = _state;
    final (title, _) = statusLook(s);
    final selected = s.store.selected;
    MenuItem nodeItem(Node node) => MenuItem.checkbox(
          key: 'node:${node.id}',
          label: node.displayName,
          checked: selected == Target.node(node.id),
        );
    final groups = <(String, List<Node>)>[
      (tr('Added by you'), s.nodesIn(null)),
      for (final sub in s.store.subscriptions) (sub.name.isEmpty ? tr('Subscription') : sub.name, s.nodesIn(sub.id)),
    ].where((g) => g.$2.isNotEmpty).toList();
    final serverItems = <MenuItem>[
      if (groups.length == 1)
        for (final node in groups.first.$2.take(40)) nodeItem(node)
      else
        for (final (name, nodes) in groups)
          MenuItem.submenu(
            key: 'group:$name',
            label: name,
            submenu: Menu(items: [for (final node in nodes.take(40)) nodeItem(node)]),
          ),
      if (s.store.chains.isNotEmpty) ...[
        MenuItem.separator(),
        for (final chain in s.store.chains)
          MenuItem.checkbox(
            key: 'chain:${chain.id}',
            label: '⛓ ${chain.name}',
            checked: selected == Target.chain(chain.id),
          ),
      ],
    ];
    final top = s.topFastestNodes(limit: 3);
    return Menu(items: [
      MenuItem(key: 'status', label: '$title · ${s.nameOf(s.activeTarget)}', disabled: true),
      if (s.isConnected)
        MenuItem(
          key: 'speed',
          label: '↑ ${Format.speed(s.traffic.upload)}  ↓ ${Format.speed(s.traffic.download)}',
          disabled: true,
        ),
      MenuItem(
          key: 'toggle',
          label: s.status == ConnStatus.connecting ? tr('Cancel') : (s.isOn ? tr('Disconnect') : tr('Connect')),
          disabled: s.status == ConnStatus.disconnecting),
      MenuItem.separator(),
      if (s.store.nodes.isNotEmpty)
        MenuItem.checkbox(
          key: 'auto',
          label: tr('Auto (fastest)'),
          checked: selected?.isAuto == true,
        ),
      for (final node in top)
        MenuItem.checkbox(
          key: 'node:${node.id}',
          label: [
            node.displayName,
            if (s.latencies[node.id]?.milliseconds case final ms?) '($ms ms)',
          ].join(' '),
          checked: selected == Target.node(node.id),
        ),
      if (serverItems.isNotEmpty) MenuItem.submenu(key: 'servers', label: tr('All servers'), submenu: Menu(items: serverItems)),
      MenuItem.submenu(
        key: 'routing',
        label: tr('Routing'),
        submenu: Menu(items: [
          for (final mode in RoutingMode.values)
            MenuItem.checkbox(key: 'mode:${mode.name}', label: tr(mode.title), checked: s.store.routing.mode == mode),
        ]),
      ),
      if (s.supportsSystemProxy)
        MenuItem.submenu(
          key: 'capture',
          label: tr('Capture'),
          submenu: Menu(items: [
            for (final mode in s.availableCaptureModes)
              MenuItem.checkbox(key: 'capture:${mode.name}', label: tr(mode.title), checked: s.captureMode == mode),
          ]),
        ),
      if (s.supportsKillSwitch)
        MenuItem.checkbox(key: 'killswitch', label: tr('Kill switch'), checked: s.store.settings.killSwitch.enabled),
      MenuItem.separator(),
      MenuItem(key: 'import', label: tr('Import from clipboard')),
      MenuItem(key: 'open', label: tr('Open NoXray')),
      MenuItem.separator(),
      MenuItem(key: 'quit', label: tr('Quit NoXray')),
    ]);
  }

  // MARK: TrayListener

  @override
  void onTrayIconMouseDown() {
    if (Platform.isWindows) {
      showWindow();
    } else {
      trayManager.popUpContextMenu();
    }
  }

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();

  @override
  void onTrayMenuItemClick(MenuItem menuItem) {
    final s = _state;
    final key = menuItem.key ?? '';
    final value = key.contains(':') ? key.substring(key.indexOf(':') + 1) : '';
    if (key == 'toggle') {
      s.toggleConnection();
    } else if (key == 'open') {
      showWindow();
    } else if (key == 'quit') {
      quit();
    } else if (key == 'import') {
      s.importFromClipboard();
    } else if (key == 'killswitch') {
      s.setKillSwitch(!s.store.settings.killSwitch.enabled);
    } else if (key == 'auto') {
      s.select(const Target.auto());
    } else if (key.startsWith('node:')) {
      s.select(Target.node(value));
    } else if (key.startsWith('chain:')) {
      s.select(Target.chain(value));
    } else if (key.startsWith('mode:')) {
      s.setMode(RoutingMode.parse(value));
    } else if (key.startsWith('capture:')) {
      for (final mode in CaptureMode.values) {
        if (mode.name == value) s.setCaptureMode(mode);
      }
    }
  }

  // MARK: WindowListener

  @override
  void onWindowFocus() {
    unawaited(_state.checkClipboard());
  }

  @override
  void onWindowClose() async {
    if (_quitting) return;
    await windowManager.hide();
    await _setDockIcon(false);
  }
}
