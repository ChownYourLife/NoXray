// Everything the interface shows and every action it takes. Desktop runs Xray as a child
// process (with the macOS helper for the kill switch and TUN); Android and iOS hand the config
// to the system VPN through MobileVpn.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/access_log.dart';
import '../core/app_link.dart';
import '../core/config_builder.dart';
import '../core/custom_config.dart';
import '../core/geo_index.dart';
import '../core/models.dart';
import '../core/share_link.dart';
import '../core/traffic_history.dart';
import '../core/subscription.dart';
import '../core/util.dart';
import '../l10n/l10n.dart';
import '../platform/core_manager.dart';
import '../platform/engine.dart';
import '../platform/launch_at_login.dart';
import '../platform/leak_test.dart';
import '../platform/mac_helper.dart';
import '../platform/mobile_vpn.dart';
import '../platform/qr.dart';
import '../platform/system.dart';
import '../platform/system_proxy.dart';
import '../platform/updater.dart';
import '../platform/xray_tun.dart';
import '../platform/app_links.dart';
import '../platform/app_picker.dart';
import 'log_store.dart';

const appVersion = '1.0.1';

enum ConnStatus { disconnected, connecting, connected, disconnecting, failed }

class NxBanner {
  NxBanner(this.message, this.isError) : id = _next++;
  static int _next = 0;
  final int id;
  final String message;
  final bool isError;
}

class AppState extends ChangeNotifier {
  AppStore store = AppStore();
  ConnStatus status = ConnStatus.disconnected;
  DateTime? connectedSince;
  String? failureMessage;
  bool killSwitchEngaged = false;
  HelperState helperState = HelperState.unknown;
  CoreInfo? core;
  final Map<String, LatencyResult> latencies = {};
  final Set<String> testing = {};
  final Set<String> refreshing = {};
  String? activity;

  /// A newer NoXray found on GitHub (Windows only), offered in Settings › About.
  AppRelease? update;
  bool systemProxyApplied = false;
  List<String> warnings = [];
  NxBanner? banner;

  /// TUN mode (macOS): the root frontend is up and the system DNS points at it.
  bool tunRunning = false;
  String? tunInterface;
  String? tunCoreVersion;
  bool launchAtLogin = false;

  /// TUN mode's protected copy of the core (macOS) is a different build than the app's own.
  bool tunCoreOutdated = false;

  /// The saved state has been loaded.
  bool ready = false;

  final LogStore logs = LogStore();
  final TrafficMonitor traffic = TrafficMonitor();
  final CoreProcess _core = CoreProcess();
  final SystemProxy? _proxy = SystemProxy.create();

  int? _metricsPort;
  String? _runningConfigText;
  Target? _runningTarget;
  bool _runningThroughHelper = false;
  String? _appliedProxySignature;
  int _restartAttempts = 0;
  Timer? _saveTimer;
  Timer? _applyTimer;
  Timer? _bannerTimer;
  Timer? _networkTimer;
  Timer? _autoUpdateTimer;
  Timer? _tunMonitor;
  GeoAssetIndex? _assetIndex;
  String _lastServices = '';
  DateTime _lastNetworkTick = DateTime.now();
  bool _networkCheckRunning = false;
  Future<void> _saving = Future.value();
  StreamSubscription<Map<Object?, Object?>>? _mobileEvents;

  // TUN mode
  int? _tunPort;
  String? _tunBindInterface;
  List<String> _tunBootstrapDNS = [];
  String? _tunPreferredName;
  String? _tunNetworkFingerprint;
  String? _tunSignature;
  int _tunRestartAttempts = 0;
  bool _tunChecking = false;

  AppState() {
    _core.onLine = (line) {
      final connection = ConnectionEntry.parse(line);
      if (connection != null) {
        _recordConnection(connection);
        // The access log is always on (desktop) to feed Connections; Logs shows it only when asked.
        if (!store.settings.inbound.accessLog) return;
      }
      logs.add(line);
    };
    _core.onExit = (code, requested) => _coreDidExit(code, requested);
    traffic.addListener(_recordTraffic);
  }

  // MARK: Traffic history

  var trafficHistory = TrafficHistory();
  int _seenUp = 0, _seenDown = 0;
  Timer? _historySaveTimer;

  /// Adds what went through the proxy since the last poll to today's count for the running target.
  void _recordTraffic() {
    final up = traffic.totalUpload, down = traffic.totalDownload;
    // Xray's counters start again at 0 with every core start.
    final dUp = up >= _seenUp ? up - _seenUp : up;
    final dDown = down >= _seenDown ? down - _seenDown : down;
    _seenUp = up;
    _seenDown = down;
    final target = _runningTarget;
    if (target == null || dUp + dDown == 0) return;
    trafficHistory.add(target.id, dUp, dDown, DateTime.now());
    _historySaveTimer ??= Timer(const Duration(minutes: 1), _saveTrafficHistory);
  }

  Future<void> _saveTrafficHistory() async {
    _historySaveTimer?.cancel();
    _historySaveTimer = null;
    try {
      await Paths.writePrivate(Paths.trafficFile, jsonEncode(trafficHistory.toJson()));
    } on Object catch (e) {
      logs.add('Couldn\'t save traffic history: $e', LogLevel.warning);
    }
  }

  void clearTrafficHistory() {
    trafficHistory = TrafficHistory();
    _saveTrafficHistory();
    notifyListeners();
  }

  // MARK: Derived data

  bool get isConnected => status == ConnStatus.connected;
  bool get isTransitioning => status == ConnStatus.connecting || status == ConnStatus.disconnecting;

  /// On, or on the way to being on.
  bool get isOn => status == ConnStatus.connected || status == ConnStatus.connecting;

  bool get supportsSystemProxy => isDesktop;
  bool get supportsTun => isDesktop;
  bool get supportsKillSwitch => Platform.isMacOS || Platform.isAndroid;
  bool get usesVpn => isMobile;

  /// Per-app mode: picked apps go through Xray by a TUN that starts on its own.
  bool get supportsPerApp => Platform.isMacOS || Platform.isWindows;

  /// Android's VPN takes all apps, only the picked ones, or all but the picked ones.
  bool get supportsVpnApps => Platform.isAndroid;

  /// The per-app VPN mode in effect: with no apps picked, every app goes through.
  VpnAppMode get vpnAppMode => store.settings.vpnApps.isEmpty ? VpnAppMode.all : store.settings.vpnAppMode;

  /// The picked apps that need the per-app TUN (none in full TUN mode, which already takes every app).
  List<String> get perApps =>
      supportsPerApp && !(supportsTun && store.settings.tun.enabled) ? store.settings.tun.apps : const [];

  /// Full TUN mode or per-app mode: either way the TUN side runs.
  bool get _tunWanted => (supportsTun && store.settings.tun.enabled) || perApps.isNotEmpty;

  /// "Telegram" for "/Applications/Telegram.app/" or "C:/Program Files/Telegram/Telegram.exe".
  static String appLabel(String app) {
    final name = app.endsWith('/') ? app.substring(0, app.length - 1).split('/').last : app.split('/').last;
    return name.replaceAll(RegExp(r'\.(app|exe)$', caseSensitive: false), '');
  }

  Target? get activeTarget => isOn ? (_runningTarget ?? store.selected) : store.selected;

  CaptureMode get captureMode {
    final mode = store.settings.captureMode;
    return mode == CaptureMode.tun && !supportsTun ? CaptureMode.systemProxy : mode;
  }

  List<CaptureMode> get availableCaptureModes =>
      [CaptureMode.systemProxy, if (supportsTun) CaptureMode.tun, CaptureMode.manual];

  List<Node> nodesIn(String? subscriptionId) => store.nodes.where((n) => n.subscriptionID == subscriptionId).toList();

  String nameOf(Target? target) {
    if (target == null) return tr('No server selected');
    if (target.isNode) return store.node(target.id)?.displayName ?? tr('Deleted server');
    final chain = store.chain(target.id);
    if (chain == null) return tr('Deleted chain');
    return '${chain.symbol} ${chain.title}';
  }

  String detailOf(Target? target) {
    if (target == null) return '';
    if (target.isNode) return store.node(target.id)?.summary ?? '';
    final chain = store.chain(target.id);
    if (chain == null) return '';
    final names = chain.hops.map((id) => store.node(id)?.displayName ?? '?');
    return chain.isGroup ? '${ProxyChain.strategyTitle(chain.strategy)} · ${names.join(', ')}' : names.join(' → ');
  }

  /// One line under the capture picker.
  String get captureSummary {
    final summary = _captureSummary;
    if (perApps.isEmpty) return summary;
    return '$summary ${tr('Also through Xray: {0}.', [perApps.map(appLabel).join(', ')])}';
  }

  String get _captureSummary {
    if (usesVpn) {
      return switch (vpnAppMode) {
        VpnAppMode.all => tr('Every app on this device goes through the VPN.'),
        VpnAppMode.only => tr('Only the apps you picked go through the VPN.'),
        VpnAppMode.bypass => tr('Every app goes through the VPN, except the ones you picked.'),
      };
    }
    final inbound = store.settings.inbound;
    switch (captureMode) {
      case CaptureMode.systemProxy:
        return tr('Apps that follow the system proxy go through NoXray. Use TUN for apps that ignore it.');
      case CaptureMode.tun:
        return tunRunning
            ? tr('All IPv4 traffic goes through {0}.', [tunInterface ?? tr('the TUN interface')])
            : tr('Captures every app, including ones that ignore the proxy settings.');
      case CaptureMode.manual:
        return tr('Only apps you point at 127.0.0.1:{0} (SOCKS) or :{1} (HTTP).', [inbound.socksPort, inbound.httpPort]);
    }
  }

  /// For the tray icon: on, off, busy or alert.
  String get trayState {
    switch (status) {
      case ConnStatus.connected:
        return 'on';
      case ConnStatus.connecting || ConnStatus.disconnecting:
        return 'busy';
      case ConnStatus.failed:
        return 'alert';
      case ConnStatus.disconnected:
        return killSwitchEngaged ? 'alert' : 'off';
    }
  }


  // MARK: Startup

  /// [onLink] gets each `noxray://` link once the saved state is loaded (see [openAppLink]).
  Future<void> start({bool launchedAtLogin = false, void Function(String link)? onLink}) async {
    await Paths.init();
    await _load();
    setLanguage(store.settings.language);
    logs.add('NoXray $appVersion started.', LogLevel.info);
    if (isDesktop) {
      await refreshCoreInfo();
      if (Platform.isMacOS) helperState = await MacHelper.status();
      await _cleanUpAfterCrash();
      launchAtLogin = await LaunchAtLogin.isEnabled();
    } else {
      _mobileEvents = MobileVpn.events.listen(_mobileEvent, onError: (Object _) {});
      if (Platform.isAndroid) {
        _saveAndroidOptions();
        // Kept on disk: the running VPN's Xray was started with it (see localProxyPassword).
        final file = p.join(Paths.runDir, 'proxy-password');
        final saved = File(file).existsSync() ? File(file).readAsStringSync().trim() : '';
        if (saved.isEmpty) {
          await Paths.writePrivate(file, localProxyPassword);
        } else {
          localProxyPassword = saved;
        }
      }
      // The VPN outlives the app's window: pick it up again.
      final vpn = await MobileVpn.status().catchError((Object _) => 'disconnected');
      killSwitchEngaged = vpn == 'blocking';
      if (vpn == 'connected') {
        _runningTarget = store.selected;
        _set(ConnStatus.connected);
      }
    }
    final first = store.nodes.where((n) => !SubscriptionDecoder.isNotice(n)).firstOrNull ?? store.nodes.firstOrNull;
    final selected = store.selected;
    // A provider notice (data used, days left) left selected by an older version: never a server to use.
    final selectedNode = selected != null && selected.isNode ? store.node(selected.id) : null;
    final onNotice = !isOn && selectedNode != null && SubscriptionDecoder.isNotice(selectedNode);
    if ((store.selected == null || onNotice) && first != null) store.selected = Target.node(first.id);
    ready = true;
    plainLook.value = plainLookForced || store.settings.plainLook;
    notifyListeners();
    if (onLink != null) unawaited(AppLinks.listen(onLink));
    if (store.settings.autoConnectOnLaunch && store.selected != null) await connect();
    _startAutoUpdateLoop();
    if (isDesktop) _startNetworkWatch();
    if (Platform.isWindows && !kDebugMode) unawaited(checkForUpdate(quiet: true));
  }

  Future<void> _cleanUpAfterCrash() async {
    await _killStrayCore();
    if (Platform.isMacOS) {
      if (await TunFrontend.isRunning() || TunFrontend.dnsTakenOver) {
        if (helperState.isUsable) {
          try {
            await TunFrontend.stop();
            logs.add('Stopped TUN mode left over from the last session and restored the system DNS.');
          } on Object catch (e) {
            logs.add('Couldn\'t stop the TUN mode left over from the last session: ${_message(e)}', LogLevel.error);
          }
        } else {
          logs.add('TUN mode from the last session is still active, but the helper can\'t be used. '
              'Reinstall it in Settings › Kill switch.', LogLevel.error);
        }
      }
    }
    if (File(Paths.proxyMarker).existsSync()) {
      logs.add('Restoring the system proxy settings left over from the last session.');
      try {
        await _proxy?.clear(helperAvailable: helperState.isUsable);
      } on Object {
        // Logged below if it matters.
      }
      _markProxy(false);
    }
    if (Platform.isMacOS && helperState.isUsable && await KillSwitch.isActive()) {
      final ks = store.settings.killSwitch;
      if (ks.enabled && ks.keepOnDisconnect) {
        killSwitchEngaged = true;
        logs.add('Kill switch is active (lockdown mode).', LogLevel.warning);
      } else {
        try {
          await KillSwitch.disable();
        } on Object {
          // ignore
        }
        logs.add('Removed kill switch rules left over from the last session.');
      }
    }
  }

  /// An Xray left running by a crash or force quit.
  Future<void> _killStrayCore() async {
    final pidFile = File(Paths.pidFile);
    if (pidFile.existsSync()) {
      final pid = int.tryParse(pidFile.readAsStringSync().trim());
      if (pid != null && pid > 1) {
        if (Platform.isWindows) {
          final image = WindowsProcesses.imagePath(pid)?.toLowerCase() ?? '';
          if (image.endsWith('xray.exe')) Process.killPid(pid);
        }
      }
      try {
        pidFile.deleteSync();
      } on FileSystemException {
        // ignore
      }
    }
    if (!Platform.isWindows) await runCommand('pkill', ['-f', Paths.mainConfig], timeout: const Duration(seconds: 5));
  }

  static String get missingCoreMessage {
    final app = Platform.isWindows
        ? r'tool\build_windows.ps1'
        : Platform.isLinux
            ? 'tool/build_linux.sh'
            : 'tool/build_macos.sh';
    final core = Platform.isWindows ? r'tool\build_core.ps1' : 'tool/build_core.sh';
    return tr('This copy of NoXray was built without NoDelay\'s Xray core, so it can\'t connect. Build the app with {0}, or run {1} once while developing.', [app, core]);
  }

  Future<void> refreshCoreInfo() async {
    if (!isDesktop) return;
    final path = CoreManager.locate();
    if (path != null) {
      core = await CoreManager.info(path);
      CoreManager.ensureAssets(path);
      logs.add('Core: ${core?.build ?? path}', LogLevel.info);
    } else {
      core = null;
      logs.add(missingCoreMessage, LogLevel.error);
    }
    await _checkTunCore();
    _assetIndex = null;
    notifyListeners();
  }

  /// Compares TUN mode's protected copy with the app's own core (macOS).
  Future<void> _checkTunCore() async {
    if (!Platform.isMacOS) return;
    final line = await TunFrontend.protectedCoreVersionLine();
    tunCoreVersion = line?.split(' ').elementAtOrNull(1);
    final build = core?.build;
    tunCoreOutdated = line != null && build != null && line != build;
  }

  GeoAssetIndex? _assets() {
    if (!CoreManager.assetsPresent) return null;
    return _assetIndex ??= GeoAssetIndex(Paths.assetsDir);
  }

  // MARK: Persistence

  Future<void> _load() async {
    try {
      final history = File(Paths.trafficFile);
      if (history.existsSync()) trafficHistory = TrafficHistory.fromJson(jsonDecode(await history.readAsString()));
    } on Object {
      // A broken history only costs the old numbers.
    }
    final file = File(Paths.stateFile);
    if (!file.existsSync()) return;
    try {
      final json = jsonDecode(await file.readAsString());
      if (json is Map) store = AppStore.fromJson(json.cast<String, dynamic>());
    } on Object {
      // Keep the unreadable file instead of silently overwriting it.
      final backup = p.join(Paths.base, 'state.unreadable-${DateTime.now().millisecondsSinceEpoch ~/ 1000}.json');
      try {
        file.copySync(backup);
      } on FileSystemException {
        // ignore
      }
      logs.add('Your saved settings couldn\'t be read; a copy was kept as ${p.basename(backup)}.', LogLevel.error);
    }
  }

  Future<void> saveNow() {
    _saveTimer?.cancel();
    if (Platform.isAndroid) _saveAndroidOptions();
    final text = prettyJson(store.toJson());
    _saving = _saving.then((_) async {
      try {
        await Paths.writePrivate(Paths.stateFile, text);
      } on Object catch (e) {
        logs.add('Couldn\'t save settings: $e', LogLevel.error);
      }
    });
    return _saving;
  }

  /// The settings Android reads without Flutter: the boot receiver, automation intents and VPN restarts.
  void _saveAndroidOptions() {
    final s = store.settings;
    unawaited(MobileVpn.options({
      'startOnBoot': s.startOnBoot,
      'allowAutomation': s.allowAutomation,
      'autoReconnect': s.autoReconnect,
    }).catchError((Object _) {}));
  }

  /// Changes the saved state; saves shortly after and applies it to a running core.
  /// Flips between English and Persian (right to left) and saves the choice.
  void switchLanguage() {
    final next = isPersian ? 'en' : 'fa';
    setLanguage(next);
    mutate((s) => s.settings.language = next);
  }

  void mutate(void Function(AppStore store) change) {
    change(store);
    _storeDidChange();
    notifyListeners();
  }

  void _storeDidChange() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), saveNow);
    if (isConnected) {
      _applyTimer?.cancel();
      _applyTimer = Timer(const Duration(milliseconds: 700), _applyChangesIfNeeded);
    } else if (status == ConnStatus.connecting) {
      // Applied once the connect or restart in flight finishes (see _set).
      _applyPending = true;
    }
  }

  bool _applyPending = false;

  // MARK: Connect / disconnect

  void toggleConnection() {
    if (isOn) {
      disconnect();
    } else {
      connect();
    }
  }

  void _set(ConnStatus value, {String? failure}) {
    status = value;
    failureMessage = failure;
    if (value != ConnStatus.connected) trafficProblem = null;
    connectedSince = value == ConnStatus.connected ? DateTime.now() : null;
    if (value != ConnStatus.connecting && _applyPending) {
      _applyPending = false;
      if (value == ConnStatus.connected) {
        _applyTimer?.cancel();
        _applyTimer = Timer(const Duration(milliseconds: 700), _applyChangesIfNeeded);
      }
    }
    notifyListeners();
  }

  Future<void> connect() async {
    if (isTransitioning || isConnected) return;
    final target = store.selected;
    if (target == null) {
      show(tr('Choose a server first.'), error: true);
      return;
    }
    await _tracked(() => _connectTo(target));
  }

  /// The connect or restart in flight. Disconnect and quit wait for it: tearing down before it
  /// finishes would skip the proxy and kill switch it is about to apply, leaving the user offline.
  Future<void>? _transition;

  Future<void> _tracked(Future<void> Function() body) {
    final cancel = _cancel = Completer<void>();
    final future = body();
    _transition = future;
    return future.whenComplete(() {
      if (identical(_transition, future)) _transition = null;
      if (identical(_cancel, cancel)) _cancel = null;
    });
  }

  /// Completed by [disconnect] to cancel the connect or restart in flight.
  Completer<void>? _cancel;

  bool get _cancelled => _cancel?.isCompleted ?? false;

  /// Ends [work]'s wait early when the user cancels. Only for waits whose work the teardown undoes.
  Future<T> _orCancel<T>(Future<T> work) {
    final cancel = _cancel;
    if (cancel == null) return work;
    return Future.any([work, cancel.future.then<T>((_) => throw const _Cancelled())]);
  }

  void _checkCancelled() {
    if (_cancelled) throw const _Cancelled();
  }

  Future<void> _connectTo(Target target) async {
    _set(ConnStatus.connecting);
    _restartAttempts = 0;
    _tunRestartAttempts = 0;
    try {
      if (usesVpn) {
        await _startVpn(target);
      } else {
        await _startCore(target);
        _checkCancelled();
        await _applyProtection();
      }
      _checkCancelled();
      _set(ConnStatus.connected);
      traffic.start(_metricsPort, socket: Platform.isAndroid ? Paths.metricsSocket : null);
      logs.add('Connected — ${nameOf(target)}.');
      unawaited(_checkTraffic(target));
    } on _Cancelled {
      logs.add('Connect cancelled.');
      // disconnect() tears down.
    } on Object catch (e) {
      final message = _message(e);
      logs.add('Connect failed: $message', LogLevel.error);
      await _teardown(keepKillSwitch: false);
      _set(ConnStatus.failed, failure: message);
      show(message, error: true);
    }
  }

  /// While connecting, this cancels: the connect stops at its next step, then everything it set up is torn down.
  Future<void> disconnect() async {
    final cancel = _cancel;
    final cancelling = status == ConnStatus.connecting && cancel != null && !cancel.isCompleted;
    if (cancelling) {
      cancel.complete();
      _set(ConnStatus.disconnecting);
    }
    await _transition;
    if (!cancelling && (status == ConnStatus.disconnected || status == ConnStatus.disconnecting)) return;
    _set(ConnStatus.disconnecting);
    final ks = store.settings.killSwitch;
    await _teardown(keepKillSwitch: ks.enabled && ks.keepOnDisconnect);
    _set(ConnStatus.disconnected);
    logs.add('Disconnected.');
  }

  String _message(Object error) {
    if (error is NxError) return error.message;
    if (error is MissingPluginException || error is PlatformException) return MobileVpn.describe(error);
    if (error is ProcessException) return error.message;
    if (error is SocketException) return error.message;
    return '$error';
  }

  Map<String, String> get _xrayEnvironment => {'XRAY_LOCATION_ASSET': Paths.assetsDir};

  String _buildConfig(Target target) {
    final builder = XrayConfigBuilder(store, assets: _assets());
    final config = builder.buildMain(target, metricsPort: _metricsPort, tun: _tunContext);
    (config['log'] as Map)['access'] = '';
    warnings = List.of(builder.warnings);
    for (final warning in builder.warnings) {
      logs.add('⚠️ $warning', LogLevel.warning);
    }
    return prettyJson(config);
  }

  Future<void> _startCore(Target target) async {
    final xray = CoreManager.locate();
    if (xray == null) throw NxError(missingCoreMessage);
    CoreManager.ensureAssets(xray);
    if (_tunWanted) {
      await _prepareTunEnvironment();
    } else {
      _tunBindInterface = null;
    }
    final ports = await Net.freePorts(2);
    _metricsPort = ports.where((port) => port != _tunPort).firstOrNull;
    final text = _buildConfig(target);
    await Paths.writePrivate(Paths.mainConfig, text);

    final check = await _orCancel(runCommand(CoreManager.runnable(xray), ['run', '-test', '-c', Paths.mainConfig],
        environment: _xrayEnvironment, timeout: const Duration(seconds: 30)));
    if (!check.ok) {
      final lines = check.output.split('\n').where((l) => l.trim().isNotEmpty).toList();
      final detail = lines.sublist(lines.length > 4 ? lines.length - 4 : 0).join('\n');
      throw NxError(tr('Xray rejected the configuration:\n{0}', [detail]));
    }

    final inbound = store.settings.inbound;
    for (final port in [inbound.socksPort, inbound.httpPort]) {
      if (await Net.isPortOpen(port)) {
        throw NxError(tr('Port {0} is already in use by another app. Change it in Settings › Local proxy.', [port]));
      }
    }

    final throughHelper = Platform.isMacOS && store.settings.killSwitch.enabled;
    if (throughHelper) {
      await ensureHelperReady();
      await _core.start('/usr/bin/sudo', ['-n', Paths.helperInstallPath, 'launch-core', xray, Paths.mainConfig, Paths.assetsDir],
          environment: {'PATH': '/usr/bin:/bin:/usr/sbin:/sbin'});
    } else {
      await _core.start(CoreManager.runnable(xray), ['run', '-c', Paths.mainConfig], environment: _xrayEnvironment);
    }
    _runningThroughHelper = throughHelper;
    _runningConfigText = text;
    _runningTarget = target;
    final pid = _core.pid;
    if (pid != null && !throughHelper) File(Paths.pidFile).writeAsStringSync('$pid');

    final ready = await _orCancel(Net.waitForPort(inbound.socksPort, const Duration(seconds: 8)));
    if (!ready || !_core.isRunning) {
      await _stopCore();
      throw NxError(tr('Xray didn\'t start. Open Logs for details.'));
    }
  }

  /// Xray always runs as the current user, so it's also stopped by its config path: when it was
  /// started through sudo, the root-owned sudo process may refuse our signals.
  Future<void> _stopCore() async {
    _core.prepareToStop();
    if (!Platform.isWindows && _core.isRunning) {
      await runCommand('pkill', ['-f', Paths.mainConfig], timeout: const Duration(seconds: 5));
    }
    await _core.stop();
    try {
      File(Paths.pidFile).deleteSync();
    } on FileSystemException {
      // ignore
    }
  }

  Future<void> _startVpn(Target target) async {
    // Before the build: on first use it puts the geo files in place, which the routing rules read.
    if (!await MobileVpn.prepare(assets: Paths.assetsDir)) throw NxError(tr('NoXray needs permission to set up a VPN.'));
    _metricsPort = Platform.isAndroid ? null : (await Net.freePorts(1)).firstOrNull;
    final builder = XrayConfigBuilder(store, assets: _assets());
    final config = builder.buildMain(target,
        metricsPort: _metricsPort, vpn: Platform.isAndroid, socketDir: Platform.isAndroid ? Paths.runDir : null);
    if (Platform.isAndroid) Paths.deleteSockets();
    warnings = List.of(builder.warnings);
    for (final warning in builder.warnings) {
      logs.add('⚠️ $warning', LogLevel.warning);
    }
    final settings = store.settings;
    final outcome = MobileVpn.events.firstWhere((e) => const {'connected', 'failed', 'blocking'}.contains(e['state']));
    await MobileVpn.start(
      config: jsonEncode(config),
      name: nameOf(target),
      assets: Paths.assetsDir,
      killSwitch: settings.killSwitch.enabled,
      appMode: vpnAppMode.name,
      apps: settings.vpnApps,
    );
    final event = await _orCancel(outcome.timeout(const Duration(seconds: 30),
        onTimeout: () => throw NxError(tr('Xray didn\'t start. Open Logs for details.'))));
    killSwitchEngaged = event['state'] == 'blocking';
    if (event['state'] != 'connected') throw NxError('${event['message'] ?? tr('The VPN stopped.')}');
    _runningTarget = target;
    _runningConfigText = _vpnSignature(config);
  }

  /// What a running VPN was started from: a change means a restart.
  String _vpnSignature(Json config) => jsonEncode([config, vpnAppMode.name, store.settings.vpnApps]);

  void _mobileEvent(Map<Object?, Object?> event) {
    final state = event['state'];
    // While connecting, _startVpn takes the outcome; a cancelled start may still report "connected".
    if (status == ConnStatus.connecting || state == 'connecting') return;
    if (status == ConnStatus.disconnecting && state == 'connected') return;
    final message = event['message'] is String ? event['message'] as String : null;
    killSwitchEngaged = state == 'blocking';
    if (state == 'connected') {
      // The always-on VPN, started by Android.
      _runningTarget ??= store.selected;
      if (status != ConnStatus.connected) _set(ConnStatus.connected);
    } else if (state == 'failed' || message != null) {
      _set(ConnStatus.failed, failure: message ?? tr('The VPN stopped.'));
      if (message != null) logs.add(message, LogLevel.error);
    } else if (status == ConnStatus.connected) {
      _set(ConnStatus.disconnected);
      logs.add('The VPN was turned off.');
    } else {
      notifyListeners();
    }
  }

  /// Kill switch, TUN mode and system proxy, according to the current settings.
  Future<void> _applyProtection() async {
    final tunMode = _tunWanted;
    if (tunMode && !Platform.isMacOS) {
      tunInterface = XrayTun.interfaceName;
    } else if (tunMode) {
      // Settle the interface name first: the kill switch has to let traffic into it.
      final preferred = store.settings.tun.interfaceName;
      if (!tunRunning || _tunPreferredName != preferred) {
        if (tunRunning) await _stopTun();
        tunInterface = await TunFrontend.freeInterfaceName(preferred);
        _tunPreferredName = preferred;
      }
    }

    final ks = store.settings.killSwitch;
    if (supportsKillSwitch && ks.enabled) {
      await KillSwitch.enable(allowLAN: ks.allowLAN, allowDNS: ks.allowDNS, tunInterface: tunMode ? tunInterface : null);
      if (!killSwitchEngaged) logs.add('Kill switch engaged.');
      killSwitchEngaged = true;
    } else if (killSwitchEngaged) {
      try {
        await KillSwitch.disable();
      } on Object {
        // ignore
      }
      killSwitchEngaged = false;
      logs.add('Kill switch released.');
    }

    if (tunMode) {
      // Per-app mode leaves the other apps on the chosen capture mode.
      if (systemProxyApplied && perApps.isEmpty) {
        await _clearProxyQuietly();
      }
      await _startTunIfNeeded();
      if (perApps.isEmpty) return;
    } else if (tunRunning || (Platform.isMacOS && TunFrontend.dnsTakenOver)) {
      await _stopTun();
    }

    final proxy = _proxy;
    if (proxy != null && captureMode == CaptureMode.systemProxy) {
      if (!systemProxyApplied || _proxySignature() != _appliedProxySignature) await _applySystemProxy();
    } else if (systemProxyApplied) {
      await _clearProxyQuietly();
    }
  }

  String _proxySignature() {
    final s = store.settings;
    return '${s.inbound.httpPort}|${s.inbound.socksPort}|${s.systemProxy.setSOCKS}|${s.systemProxy.bypass}';
  }

  Future<void> _applySystemProxy() async {
    final proxy = _proxy;
    if (proxy == null) return;
    final s = store.settings;
    // Marked first: if apply fails halfway, the services it already set still get cleared.
    _markProxy(true);
    await proxy.apply(
      httpPort: s.inbound.httpPort,
      socksPort: s.systemProxy.setSOCKS ? s.inbound.socksPort : null,
      bypass: s.systemProxy.bypass.splitList(',\n '),
      helperAvailable: helperState.isUsable,
    );
    _appliedProxySignature = _proxySignature();
    _lastServices = await proxy.networkSignature();
  }

  Future<void> _clearProxyQuietly() async {
    try {
      await _proxy?.clear(helperAvailable: helperState.isUsable);
    } on Object catch (e) {
      logs.add('Couldn\'t reset the system proxy: ${_message(e)}', LogLevel.error);
    }
    _markProxy(false);
  }

  void _markProxy(bool applied) {
    systemProxyApplied = applied;
    if (!applied) _appliedProxySignature = null;
    final marker = File(Paths.proxyMarker);
    try {
      if (applied) {
        marker.writeAsStringSync('1');
      } else if (marker.existsSync()) {
        marker.deleteSync();
      }
    } on FileSystemException {
      // ignore
    }
  }

  Future<void> _teardown({required bool keepKillSwitch}) async {
    traffic.stop();
    if (usesVpn) {
      try {
        await MobileVpn.stop(block: keepKillSwitch);
      } on Object {
        // Nothing to stop.
      }
      if (keepKillSwitch != killSwitchEngaged) logs.add(keepKillSwitch ? 'Kill switch engaged.' : 'Kill switch released.');
      killSwitchEngaged = keepKillSwitch;
      _runningTarget = null;
      _runningConfigText = null;
      notifyListeners();
      return;
    }
    if (systemProxyApplied) await _clearProxyQuietly();
    await _stopTun();
    await _stopCore();
    _runningConfigText = null;
    _runningTarget = null;
    _tunPort = null;
    _tunBindInterface = null;
    _tunNetworkFingerprint = null;
    if (killSwitchEngaged && !keepKillSwitch) {
      try {
        await KillSwitch.disable();
        killSwitchEngaged = false;
        logs.add('Kill switch released.');
      } on Object catch (e) {
        logs.add('Couldn\'t release the kill switch: ${_message(e)}', LogLevel.error);
      }
    }
    notifyListeners();
  }

  void _coreDidExit(int code, bool requested) {
    if (requested || !isConnected) return;
    logs.add('Xray stopped unexpectedly (exit code $code).', LogLevel.error);
    traffic.stop();
    if (store.settings.autoReconnect && _restartAttempts < 3) {
      _restartAttempts++;
      _set(ConnStatus.connecting);
      Timer(Duration(seconds: 2 * _restartAttempts), () => _tracked(_recoverFromCrash));
      return;
    }
    if (killSwitchEngaged) {
      _set(ConnStatus.failed,
          failure: tr('Xray stopped. The kill switch is blocking traffic until you reconnect or turn it off.'));
      // Nothing can pass a dead core anyway; give the system its DNS back.
      _stopTun();
    } else {
      _teardown(keepKillSwitch: false).then((_) => _set(ConnStatus.failed, failure: tr('Xray stopped unexpectedly.')));
    }
  }

  Future<void> _recoverFromCrash() async {
    final target = _runningTarget ?? store.selected;
    if (status != ConnStatus.connecting || target == null) return;
    try {
      await _startCore(target);
      _checkCancelled();
      await _applyProtection();
      _checkCancelled();
      _set(ConnStatus.connected);
      traffic.start(_metricsPort, socket: Platform.isAndroid ? Paths.metricsSocket : null);
      logs.add('Reconnected.');
    } on _Cancelled {
      // disconnect() tears down.
    } on Object catch (e) {
      logs.add('Reconnect failed: ${_message(e)}', LogLevel.error);
      if (killSwitchEngaged) {
        await _stopTun();
        _set(ConnStatus.failed, failure: tr('Reconnect failed. The kill switch is blocking traffic.'));
      } else {
        await _teardown(keepKillSwitch: false);
        _set(ConnStatus.failed, failure: _message(e));
      }
    }
  }

  // MARK: TUN mode (macOS)

  /// What the config builder needs in TUN mode (null when TUN is off or not prepared).
  TunContext? get _tunContext {
    final port = _tunPort;
    final interface = _tunBindInterface;
    if (!_tunWanted || port == null || (interface == null && Platform.isMacOS)) return null;
    return TunContext(inboundPort: port, bindInterface: interface, bootstrapDNS: _tunBootstrapDNS);
  }

  /// The network's DNS servers for looking up server addresses in TUN mode.
  Future<List<String>> _currentBootstrapDNS() async {
    final custom = store.settings.tun.bootstrapDNS.splitList(', \n').where((s) => s.isIpAddress).toList();
    if (custom.isNotEmpty) return custom;
    return (await NetworkInfo.dnsServers(excluded: {TunFrontend.dnsAddress})).take(2).toList();
  }

  /// Identifies the network TUN mode is configured for; null while offline.
  Future<String?> _currentNetworkFingerprint() async {
    final interface = await NetworkInfo.primaryInterface();
    if (interface == null || interface == tunInterface) return null;
    final customDNS = store.settings.tun.bootstrapDNS.trim().isNotEmpty;
    return '$interface|${customDNS ? '' : (await NetworkInfo.networkProvidedDNS()).join(',')}';
  }

  /// Reads the physical interface and DNS servers TUN mode builds on, and picks the local port
  /// the frontend forwards to (kept while the frontend runs).
  Future<void> _prepareTunEnvironment() async {
    if (!Platform.isMacOS) {
      // shortcut: Windows and Linux don't read the network's own DNS servers, so public ones look up the
      // server addresses unless Settings › TUN lists others; read them from the adapter if this bites.
      final custom = store.settings.tun.bootstrapDNS.splitList(', \n').where((s) => s.isIpAddress).toList();
      _tunBootstrapDNS = custom.isNotEmpty ? custom : const ['1.1.1.1', '8.8.8.8'];
      _tunBindInterface = null;
      _tunNetworkFingerprint = null;
    } else {
      await _prepareMacTunNetwork();
    }
    final inbound = store.settings.inbound;
    final port = _tunPort;
    if (port != null && port != inbound.socksPort && port != inbound.httpPort && !await Net.isPortOpen(port)) return;
    final free = (await Net.freePorts(3)).where((p) => p != inbound.socksPort && p != inbound.httpPort).firstOrNull;
    if (free == null) throw NxError(tr('No free local port for TUN mode.'));
    _tunPort = free;
  }

  Future<void> _prepareMacTunNetwork() async {
    final interface = await NetworkInfo.primaryInterface();
    if (interface == null || interface == tunInterface) {
      throw NxError(tr('TUN mode needs an active network connection (Wi-Fi or Ethernet).'));
    }
    _tunBindInterface = interface;
    final fingerprint = await _currentNetworkFingerprint();
    // While the TUN owns the system DNS, the network's servers can't be read from the global
    // settings any more: keep the ones found at the start unless the network changed.
    final sameNetwork = tunRunning && fingerprint == _tunNetworkFingerprint && _tunBootstrapDNS.isNotEmpty;
    final custom = store.settings.tun.bootstrapDNS.trim().isNotEmpty;
    if (custom || !sameNetwork) {
      final dns = await _currentBootstrapDNS();
      if (dns.isNotEmpty) {
        _tunBootstrapDNS = dns;
      } else if (_tunBootstrapDNS.isEmpty) {
        _tunBootstrapDNS = ['1.1.1.1'];
      }
    }
    _tunNetworkFingerprint = fingerprint;
  }

  Future<bool> _tunAlive() =>
      Platform.isMacOS ? TunFrontend.isRunning(interface: tunInterface) : XrayTun.isRunning();

  List<String> _tunLogTail(int count) => Platform.isMacOS ? TunFrontend.logTail(count) : XrayTun.logTail(count);

  /// Starts the TUN frontend, or restarts it when its settings changed.
  Future<void> _startTunIfNeeded() async {
    final port = _tunPort;
    final name = tunInterface;
    if (port == null || name == null) {
      throw NxError(tr('TUN mode isn\'t ready. Check your network connection and try again.'));
    }
    final tun = store.settings.tun;
    final level = store.settings.inbound.logLevel;
    final apps = perApps;
    final signature = '$name|$port|${tun.mtu}|$level|${apps.join('\n')}';
    if (tunRunning && signature == _tunSignature && await _tunAlive()) return;
    await ensureTunReady();
    logs.add('Starting TUN mode on $name…');
    try {
      if (!Platform.isMacOS) {
        final xray = CoreManager.locate();
        if (xray == null) throw NxError(missingCoreMessage);
        await XrayTun.start(xray: xray, socksPort: port, mtu: tun.mtu, logLevel: level, apps: apps);
      } else {
        await TunFrontend.start(socksPort: port, interface: name, mtu: tun.mtu, logLevel: level, apps: apps);
      }
    } on Object catch (e) {
      tunRunning = false;
      _tunSignature = null;
      throw NxError(tr('TUN mode couldn\'t start: {0}', [_message(e)]));
    }
    tunRunning = true;
    _tunSignature = signature;
    _lastServices = await _proxy?.networkSignature() ?? '';
    _startTunMonitor();
    logs.add(apps.isEmpty
        ? 'TUN mode on: IPv4 traffic goes through $name and the system DNS points at ${TunFrontend.dnsAddress}.'
        : 'Per-app mode on: ${apps.map(appLabel).join(', ')} go through $name; the system DNS points at ${TunFrontend.dnsAddress}.');
    notifyListeners();
  }

  /// Stops the TUN frontend and restores the system DNS (also after a crash of either side).
  Future<void> _stopTun() async {
    if (!isDesktop) return;
    _tunMonitor?.cancel();
    _tunMonitor = null;
    final needed = tunRunning ||
        (Platform.isMacOS ? TunFrontend.dnsTakenOver || await TunFrontend.isRunning() : await XrayTun.isRunning());
    final wasRunning = tunRunning;
    tunRunning = false;
    _tunSignature = null;
    tunInterface = null;
    _tunPreferredName = null;
    if (!needed) return;
    try {
      await (Platform.isMacOS ? TunFrontend.stop() : XrayTun.stop());
      if (wasRunning) logs.add('TUN mode off; system DNS restored.');
    } on Object catch (e) {
      logs.add('Couldn\'t stop TUN mode cleanly: ${_message(e)}', LogLevel.error);
    }
    notifyListeners();
  }

  /// The frontend runs as root, so it's watched by polling its pid and interface.
  void _startTunMonitor() {
    _tunMonitor?.cancel();
    _tunMonitor = Timer.periodic(const Duration(seconds: 3), (_) async {
      if (_tunChecking || !tunRunning) return;
      _tunChecking = true;
      try {
        if (tunRunning && !await _tunAlive()) await _tunDidExit();
      } finally {
        _tunChecking = false;
      }
    });
  }

  Future<void> _tunDidExit() async {
    if (!tunRunning) return;
    tunRunning = false;
    _tunSignature = null;
    _tunMonitor?.cancel();
    logs.add('The TUN interface stopped unexpectedly.', LogLevel.error);
    for (final line in _tunLogTail(6)) {
      logs.add('[tun] $line', LogLevel.error);
    }
    if (!isConnected) return;
    if (store.settings.autoReconnect && _tunRestartAttempts < 3) {
      _tunRestartAttempts++;
      try {
        await _startTunIfNeeded();
        logs.add('TUN mode restarted.');
        return;
      } on Object catch (e) {
        logs.add(_message(e), LogLevel.error);
      }
    }
    if (killSwitchEngaged) {
      traffic.stop();
      await _stopTun();
      _set(ConnStatus.failed,
          failure: tr('TUN mode stopped. The kill switch is blocking traffic until you reconnect or turn it off.'));
    } else {
      await _teardown(keepKillSwitch: false);
      _set(ConnStatus.failed, failure: tr('TUN mode stopped unexpectedly.'));
    }
  }

  /// Wi-Fi ↔ Ethernet, another Wi-Fi network, wake from sleep: new services get the TUN's DNS,
  /// and Xray is restarted when the physical interface or the network's DNS changed.
  Future<void> _tunNetworkChanged({required bool force}) async {
    if (!isConnected || !tunRunning || !Platform.isMacOS) return;
    final fingerprint = await _currentNetworkFingerprint();
    if (fingerprint == null) return; // offline for now
    final services = await _proxy?.networkSignature() ?? '';
    if (force || services != _lastServices) {
      _lastServices = services;
      try {
        await TunFrontend.reapplyDNS();
      } on Object catch (e) {
        logs.add('Couldn\'t point new network services at the TUN\'s DNS: ${_message(e)}', LogLevel.warning);
      }
    }
    final target = _runningTarget ?? store.selected;
    if (fingerprint == _tunNetworkFingerprint || target == null) return;
    logs.add('Network changed (now on ${fingerprint.split('|').first}); restarting Xray for it.');
    await _restart(target);
  }

  /// Restarts the core when something that affects the generated config changed.
  Future<void> _applyChangesIfNeeded() async {
    final target = store.selected ?? _runningTarget;
    if (!isConnected || target == null) return;
    if (usesVpn) {
      final String signature;
      try {
        signature = _vpnSignature(XrayConfigBuilder(store, assets: _assets())
            .buildMain(target, metricsPort: _metricsPort, vpn: Platform.isAndroid));
      } on Object catch (e) {
        show(_message(e), error: true);
        return;
      }
      if (signature != _runningConfigText || target != _runningTarget) await _restart(target);
      return;
    }
    String text;
    try {
      // TUN mode was just switched on: the config needs its interface, DNS and port.
      if (_tunWanted && _tunContext == null) await _prepareTunEnvironment();
      text = prettyJson(XrayConfigBuilder(store, assets: _assets())
          .buildMain(target, metricsPort: _metricsPort, tun: _tunContext));
    } on Object catch (e) {
      show(_message(e), error: true);
      return;
    }
    final modeChanged = Platform.isMacOS && _runningThroughHelper != store.settings.killSwitch.enabled;
    if (text == _runningConfigText && !modeChanged && target == _runningTarget) {
      // Nothing for Xray changed; maybe the protection settings did.
      try {
        await _applyProtection();
      } on Object catch (e) {
        show(_message(e), error: true);
      }
      notifyListeners();
      return;
    }
    await _restart(target);
  }

  Future<void> _restart(Target target) => _tracked(() => _restartTo(target));

  Future<void> _restartTo(Target target) async {
    _set(ConnStatus.connecting);
    traffic.stop();
    try {
      if (usesVpn) {
        // The service swaps Xray behind the same VPN interface, so nothing slips out meanwhile.
        await _startVpn(target);
      } else {
        await _stopCore();
        await _startCore(target);
        _checkCancelled();
        await _applyProtection();
      }
      _checkCancelled();
      _set(ConnStatus.connected);
      traffic.start(_metricsPort, socket: Platform.isAndroid ? Paths.metricsSocket : null);
      logs.add('Applied changes — ${nameOf(target)}.');
      unawaited(_checkTraffic(target));
    } on _Cancelled {
      // disconnect() tears down.
    } on Object catch (e) {
      final message = _message(e);
      logs.add('Restart failed: $message', LogLevel.error);
      if (usesVpn) {
        await _teardown(keepKillSwitch: store.settings.killSwitch.enabled);
      } else if (killSwitchEngaged) {
        await _stopTun();
      } else {
        await _teardown(keepKillSwitch: false);
      }
      _set(ConnStatus.failed, failure: message);
      show(message, error: true);
    }
  }

  // MARK: Connections (desktop, from Xray's access log)

  /// The latest connections, oldest first.
  final connections = <ConnectionEntry>[];

  /// Bumped (at most twice a second) when [connections] changes; the Connections page listens.
  final connectionsVersion = ValueNotifier<int>(0);
  Timer? _connectionsTimer;

  void _recordConnection(ConnectionEntry entry) {
    connections.add(entry);
    if (connections.length > 500) connections.removeRange(0, connections.length - 500);
    _connectionsTimer ??= Timer(const Duration(milliseconds: 500), () {
      _connectionsTimer = null;
      connectionsVersion.value++;
    });
  }

  void clearConnections() {
    connections.clear();
    connectionsVersion.value++;
  }

  /// What a connection's outbound tag means, in words: a group member's tag (proxy.m1) names the
  /// server the group picked.
  String routeOf(String tag) {
    if (tag == XrayConfigBuilder.directTag) return tr('Direct');
    if (tag == XrayConfigBuilder.blockTag) return tr('Blocked');
    final member = RegExp(r'^(.+)\.m(\d+)$').firstMatch(tag);
    if (member != null) {
      final running = member[1] == XrayConfigBuilder.proxyTag ? _runningTarget : null;
      final group = running == null ? null : store.chain(running.id);
      final index = int.parse(member[2]!);
      if (group != null && index < group.hops.length) {
        return store.node(group.hops[index])?.displayName ?? tr('Proxy');
      }
      return tr('Proxy');
    }
    return tag == XrayConfigBuilder.proxyTag ? tr('Proxy') : tr('Rule');
  }

  static const quickRuleIds = {
    RuleOutboundKind.direct: 'quick-direct',
    RuleOutboundKind.proxy: 'quick-proxy',
    RuleOutboundKind.block: 'quick-block',
  };

  /// Sends [host] (and its subdomains) direct, through the proxy or nowhere from now on: one rule
  /// per choice, kept at the top of Routing. A host sits in one quick rule at a time.
  void addQuickRule(String host, RuleOutbound outbound) {
    final id = quickRuleIds[outbound.kind]!;
    final isIp = InternetAddress.tryParse(host) != null;
    final matcher = isIp ? host : 'domain:$host';
    mutate((s) {
      for (final rule in s.routing.rules.where((r) => quickRuleIds.containsValue(r.id))) {
        rule.domains.remove(matcher);
        rule.ips.remove(matcher);
      }
      var rule = s.routing.rules.where((r) => r.id == id).firstOrNull;
      if (rule == null) {
        rule = RoutingRule()
          ..id = id
          ..name = switch (outbound.kind) {
            RuleOutboundKind.direct => tr('Quick: direct'),
            RuleOutboundKind.block => tr('Quick: block'),
            _ => tr('Quick: through the proxy'),
          }
          ..outbound = outbound;
        s.routing.rules.insert(0, rule);
      }
      rule.enabled = true;
      (isIp ? rule.ips : rule.domains).add(matcher);
      // An emptied quick rule would match everything it has left: nothing, so drop it.
      s.routing.rules.removeWhere(
          (r) => quickRuleIds.containsValue(r.id) && r.domains.isEmpty && r.ips.isEmpty);
    });
    show(
        switch (outbound.kind) {
          RuleOutboundKind.direct => tr('{0} now goes direct.', [host]),
          RuleOutboundKind.block => tr('{0} is now blocked.', [host]),
          _ => tr('{0} now goes through the proxy.', [host]),
        },
        error: false);
  }

  /// True while the plain look is on: from Settings, or forced by `--plain` / NOXRAY_PLAIN=1 at launch.
  final plainLook = ValueNotifier<bool>(false);
  bool plainLookForced = false;

  void setPlainLook(bool on) {
    mutate((s) => s.settings.plainLook = on);
    plainLook.value = plainLookForced || on;
  }

  /// Set when the check after connecting found that nothing loads through the server.
  String? trafficProblem;

  /// Some servers accept the connection and then pass nothing, so the app would say "connected"
  /// with no internet. One request through the running proxy tells the two apart.
  Future<void> _checkTraffic(Target target) async {
    trafficProblem = null;
    final url = Uri.tryParse(store.settings.latencyTestURL) ?? Uri.parse('https://www.gstatic.com/generate_204');
    final wait = Duration(seconds: store.settings.latencyTimeout < 4 ? 4 : store.settings.latencyTimeout);
    String? problem;
    final watch = Stopwatch()..start();
    // A group uses its first server until its first health check is done, a few seconds in; a dead
    // first server only means the group hasn't switched yet.
    final attempts = store.chain(target.id)?.isGroup ?? false ? 3 : 1;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      problem = null;
      try {
        final result = await httpGet(url, proxyPort: store.settings.inbound.httpPort, timeout: wait);
        if (result.status >= 400) problem = 'HTTP ${result.status}';
      } on TimeoutException {
        problem = tr('Timeout');
      } on Object catch (e) {
        problem = _message(e);
      }
      if (!isConnected || _runningTarget != target) return;
      if (problem == null || attempt == attempts) break;
      await Future<void>.delayed(const Duration(seconds: 5));
      if (!isConnected || _runningTarget != target) return;
    }
    if (problem == null) {
      logs.add('Traffic check passed (${watch.elapsedMilliseconds} ms).');
      return;
    }
    trafficProblem = tr('Connected, but nothing loads through {0}: {1}', [nameOf(target), problem]);
    logs.add(trafficProblem!, LogLevel.error);
    show(trafficProblem!, error: true);
    notifyListeners();
  }

  void restartIfConnected() {
    final target = store.selected ?? _runningTarget;
    if (isConnected && target != null) _restart(target);
  }

  // MARK: Network changes (desktop)

  void _startNetworkWatch() {
    _networkTimer?.cancel();
    _lastNetworkTick = DateTime.now();
    _networkTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      final now = DateTime.now();
      // A long gap between ticks means the computer slept.
      final woke = now.difference(_lastNetworkTick) > const Duration(seconds: 30);
      _lastNetworkTick = now;
      _networkChanged(force: woke);
    });
  }

  /// Re-applies the system proxy (or TUN mode's DNS and interface binding) when the network
  /// changes: new Wi-Fi, USB Ethernet, wake from sleep.
  Future<void> _networkChanged({bool force = false}) async {
    if (!isConnected || _networkCheckRunning || !Platform.isMacOS) return;
    _networkCheckRunning = true;
    try {
      if (tunRunning) {
        await _tunNetworkChanged(force: force);
        return;
      }
      final proxy = _proxy;
      if (!systemProxyApplied || proxy == null) return;
      final services = await proxy.networkSignature();
      if (!force && services == _lastServices) return;
      try {
        await _applySystemProxy();
        logs.add('Network changed — system proxy re-applied.');
      } on Object catch (e) {
        logs.add('Couldn\'t re-apply the system proxy: ${_message(e)}', LogLevel.warning);
      }
    } finally {
      _networkCheckRunning = false;
    }
  }

  // MARK: Selection & servers

  void select(Target target) {
    if (store.selected == target) return;
    mutate((s) => s.selected = target);
    if (!isOn) logs.add('Selected ${nameOf(target)}.');
  }

  void selectAndConnect(Target target) {
    select(target);
    if (!isOn) connect();
  }

  void addNodes(List<Node> nodes) {
    if (nodes.isEmpty) return;
    mutate((s) {
      s.nodes.addAll(nodes);
      s.selected ??= Target.node(nodes.first.id);
    });
    pickFastest(nodes);
  }

  /// After servers are added: a spam ping that ends within 3 seconds, then the fastest of them
  /// becomes the selected server. It never connects.
  /// Never switches a live connection or a choice made while the test ran, and stays quiet if
  /// nothing answered (the user didn't ask for this test).
  Future<void> pickFastest(List<Node> nodes) async {
    if (isOn || Platform.isIOS) return;
    final before = store.selected;
    final (best, ms) = await _testForFastest(nodes, 5, pickFastestTimeout);
    if (best == null || isOn || store.selected != before) return;
    select(Target.node(best.id));
    show(tr('Fastest: {0} ({1} ms).', [best.displayName, ms]), error: false);
  }

  /// 5 requests start within 0.8 s; starting and stopping the test core takes about 0.2 s more.
  static const pickFastestTimeout = Duration(milliseconds: 1700);


  void saveNode(Node node) {
    final index = store.nodes.indexWhere((n) => n.id == node.id);
    if (index < 0) {
      addNodes([node]);
    } else {
      mutate((s) => s.nodes[index] = node);
    }
  }

  void duplicate(Node node) {
    final copy = node.copy()
      ..id = newId()
      ..name = tr('{0} copy', [node.displayName])
      ..subscriptionID = null
      ..createdAt = DateTime.now();
    mutate((s) => s.nodes.add(copy));
  }

  void deleteNodes(Set<String> ids) {
    if (ids.isEmpty) return;
    mutate((s) {
      s.nodes.removeWhere((n) => ids.contains(n.id));
      for (final chain in s.chains) {
        chain.hops.removeWhere(ids.contains);
      }
      for (final rule in s.routing.rules) {
        if (rule.outbound.kind == RuleOutboundKind.node && ids.contains(rule.outbound.id)) {
          rule.outbound = RuleOutbound.proxy;
        }
      }
      final selected = s.selected;
      if (selected != null && selected.isNode && ids.contains(selected.id)) {
        final first = s.nodes.firstOrNull;
        s.selected = first == null ? null : Target.node(first.id);
      }
    });
    for (final id in ids) {
      latencies.remove(id);
    }
  }

  void sortByLatency(String? subscriptionId) {
    _setGroupOrder(
        subscriptionId,
        nodesIn(subscriptionId)
          ..sort((a, b) =>
              (latencies[a.id]?.milliseconds ?? 1 << 30).compareTo(latencies[b.id]?.milliseconds ?? 1 << 30)));
  }

  /// Drag to reorder: moves the server at [from] in a group to [to] (ReorderableList's indexes,
  /// where [to] counts the moved row as still in place).
  void moveNode(String? subscriptionId, int from, int to) {
    final group = nodesIn(subscriptionId);
    if (from < 0 || from >= group.length) return;
    final node = group.removeAt(from);
    group.insert((to > from ? to - 1 : to).clamp(0, group.length), node);
    _setGroupOrder(subscriptionId, group);
  }

  /// Puts [group] (every server of one subscription, or the manual ones) in that order, leaving
  /// the other servers where they are.
  void _setGroupOrder(String? subscriptionId, List<Node> group) {
    var next = 0;
    mutate((s) {
      for (var i = 0; i < s.nodes.length; i++) {
        if (s.nodes[i].subscriptionID == subscriptionId) s.nodes[i] = group[next++];
      }
    });
  }

  /// Imports whatever is on the clipboard: share links, base64, Xray JSON or a subscription URL.
  Future<String> importFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (text.isEmpty) {
      final message = tr('The clipboard is empty.');
      show(message, error: true);
      return message;
    }
    return _importAndShow(text);
  }

  /// Servers from a file: share links, base64, an Xray JSON config, or a picture of a QR code.
  String importFile(Uint8List bytes) {
    final text = utf8.decode(bytes, allowMalformed: true).trim();
    final looksLikeText = text.isNotEmpty && !text.contains('\uFFFD') && !text.contains('\u0000');
    if (looksLikeText) return _importAndShow(text);
    final scanned = QrReader.decodeImage(bytes);
    if (scanned == null) {
      final message = tr('No share links or QR code found in that file.');
      show(message, error: true);
      return message;
    }
    return _importAndShow(scanned);
  }

  /// [url] once, without keeping it as a subscription: its servers, or a QR code picture.
  Future<void> importFromUrl(String url) => _withActivity(tr('Downloading…'), () async {
        final uri = Uri.tryParse(url.trim());
        if (uri == null || !uri.isScheme('http') && !uri.isScheme('https') || uri.host.isEmpty) {
          show(tr('Enter an http(s) address.'), error: true);
          return;
        }
        try {
          final result = await httpGet(uri,
              proxyPort: isConnected ? store.settings.inbound.httpPort : null,
              headers: {'User-Agent': store.settings.subscriptionUserAgent},
              timeout: const Duration(seconds: 45));
          if (!result.ok) throw NxError('HTTP ${result.status}');
          importFile(result.body);
        } on Object catch (e) {
          show(tr('Couldn\'t download it: {0}', [_message(e)]), error: true);
        }
      });

  /// Looks for a QR code on every display (desktop).
  Future<void> importFromScreen() async {
    try {
      final text = await QrReader.scanScreen();
      if (text == null) {
        show(
            Platform.isMacOS
                ? tr('No QR code found on the screen. If NoXray isn\'t allowed to record the screen, allow it in System Settings › Privacy & Security › Screen Recording.')
                : tr('No QR code found on the screen.'),
            error: true);
        return;
      }
      _importAndShow(text);
    } on Object catch (e) {
      show(_message(e), error: true);
    }
  }

  /// Text a camera read from a QR code.
  String importScanned(String text) => _importAndShow(text);

  /// A `noxray://` link the OS opened the app with: adds the subscription or servers it carries.
  /// The same subscription link again refreshes it instead of adding a copy.
  void openAppLink(String link) {
    final payload = appLinkPayload(link);
    if (payload == null) return show(tr('That NoXray link has nothing to add.'), error: true);
    final existing = store.subscriptions.where((s) => s.url == payload).firstOrNull;
    if (existing == null) {
      _importAndShow(payload);
      return;
    }
    refreshSubscription(existing.id);
    show(tr('Updating subscription {0}.', [existing.name]));
  }

  String _importAndShow(String text) {
    final before = store.nodes.length + store.subscriptions.length;
    final message = importText(text);
    // Nothing added means the import failed.
    show(message, error: store.nodes.length + store.subscriptions.length == before);
    return message;
  }

  String importText(String raw) {
    final text = raw.trim();
    final lower = text.toLowerCase();
    if ((lower.startsWith('http://') || lower.startsWith('https://')) && !text.contains('\n')) {
      final uri = Uri.tryParse(text);
      if (uri != null && uri.host.isNotEmpty) {
        final subscription = newSubscription()
          ..url = text
          ..name = uri.host;
        mutate((s) => s.subscriptions.add(subscription));
        refreshSubscription(subscription.id).then((_) => pickFastest(nodesIn(subscription.id)));
        return tr('Added subscription {0}.', [subscription.name]);
      }
    }
    if (text.startsWith('{') || text.startsWith('[')) {
      final imported = CustomConfig.nodesFromJson(tryParseJson(text));
      if (imported.isEmpty) return tr('Couldn\'t find a proxy outbound in that JSON.');
      addNodes(imported);
      return imported.length == 1
          ? tr('Imported 1 custom config.')
          : tr('Imported {0} custom configs.', [imported.length]);
    }
    var linksText = text;
    if (!text.contains('://')) {
      final decoded = B64.decodeString(text);
      if (decoded != null && decoded.contains('://')) linksText = decoded;
    }
    final parsed = ProxyLink.parseMany(linksText);
    for (final failure in parsed.failures) {
      logs.add('Import skipped: $failure', LogLevel.warning);
    }
    if (parsed.nodes.isEmpty) {
      return parsed.failures.isEmpty ? tr('No share links found.') : tr('Couldn\'t import: {0}', [parsed.failures.first]);
    }
    addNodes(parsed.nodes);
    final count = parsed.nodes.length;
    final imported = count == 1 ? tr('Imported 1 server.') : tr('Imported {0} servers.', [count]);
    if (parsed.failures.isEmpty) return imported;
    return '$imported ${tr('Skipped {0} (see Logs).', [parsed.failures.length])}';
  }

  // MARK: Chains

  void saveChain(ProxyChain chain) {
    final index = store.chains.indexWhere((c) => c.id == chain.id);
    mutate((s) {
      if (index < 0) {
        s.chains.add(chain);
      } else {
        s.chains[index] = chain;
      }
    });
  }

  void deleteChain(String id) {
    mutate((s) {
      s.chains.removeWhere((c) => c.id == id);
      for (final rule in s.routing.rules) {
        if (rule.outbound.kind == RuleOutboundKind.chain && rule.outbound.id == id) rule.outbound = RuleOutbound.proxy;
      }
      final selected = s.selected;
      if (selected != null && selected.isChain && selected.id == id) {
        final first = s.nodes.firstOrNull;
        s.selected = first == null ? null : Target.node(first.id);
      }
    });
  }

  // MARK: Subscriptions

  /// A blank subscription with the user's default for updating through the proxy.
  ProxySubscription newSubscription() =>
      ProxySubscription()..updateViaProxy = store.settings.subscriptionsViaProxyByDefault;

  void saveSubscription(ProxySubscription subscription) {
    final index = store.subscriptions.indexWhere((s) => s.id == subscription.id);
    if (index < 0) {
      mutate((s) => s.subscriptions.add(subscription));
      refreshSubscription(subscription.id).then((_) => pickFastest(nodesIn(subscription.id)));
    } else {
      mutate((s) => s.subscriptions[index] = subscription);
    }
  }

  void deleteSubscription(String id) {
    final ids = store.nodes.where((n) => n.subscriptionID == id).map((n) => n.id).toSet();
    mutate((s) => s.subscriptions.removeWhere((sub) => sub.id == id));
    deleteNodes(ids);
  }

  Future<void> refreshAllSubscriptions() async {
    for (final subscription in List.of(store.subscriptions)) {
      if (subscription.enabled) await refreshSubscription(subscription.id);
    }
  }

  Future<void> refreshSubscription(String id) async {
    final sub = store.subscription(id);
    if (sub == null || refreshing.contains(id)) return;
    final url = Uri.tryParse(sub.url.trim());
    if (url == null || (url.scheme != 'http' && url.scheme != 'https')) {
      mutate((_) => sub.lastError = tr('Invalid URL'));
      return;
    }
    refreshing.add(id);
    notifyListeners();
    final userAgent = sub.userAgent.trim().isEmpty ? store.settings.subscriptionUserAgent : sub.userAgent;
    final proxyPort = isConnected && isDesktop && sub.updateViaProxy
        ? store.settings.inbound.httpPort
        : null;
    try {
      final response = await SubscriptionFetcher.fetch(url, userAgent: userAgent, proxyPort: proxyPort);
      final decoded = SubscriptionDecoder.decode(response.body);
      for (final failure in decoded.failures.take(20)) {
        logs.add('[${sub.name}] skipped: $failure', LogLevel.warning);
      }
      final latest = store.subscription(id);
      if (latest == null) return; // deleted meanwhile
      final filtered = SubscriptionDecoder.filter(decoded.nodes, latest.includeFilter, latest.excludeFilter);
      if (filtered.isEmpty) {
        throw NxError(decoded.failures.firstOrNull ?? tr('The subscription returned no servers.'));
      }
      String? replaced;
      var servers = <Node>[];
      mutate((s) {
        final old = s.nodes.where((n) => n.subscriptionID == id).toList();
        final merged = SubscriptionDecoder.reconcile(old, filtered, id);
        final insertAt = s.nodes.indexWhere((n) => n.subscriptionID == id);
        s.nodes.removeWhere((n) => n.subscriptionID == id);
        s.nodes.insertAll(insertAt < 0 || insertAt > s.nodes.length ? s.nodes.length : insertAt, merged);
        final remaining = s.nodes.map((n) => n.id).toSet();
        for (final chain in s.chains) {
          chain.hops.removeWhere((hop) => !remaining.contains(hop));
        }
        final selected = s.selected;
        servers = merged.where((n) => !SubscriptionDecoder.isNotice(n)).toList();
        if (selected != null && selected.isNode && !remaining.contains(selected.id)) {
          final gone = old.where((n) => n.id == selected.id).firstOrNull?.displayName;
          final first = servers.firstOrNull ?? merged.firstOrNull;
          s.selected = first == null ? null : Target.node(first.id);
          logs.add('The selected server disappeared from ${latest.name}; switched to '
              '${first?.displayName ?? 'another server'}.', LogLevel.warning);
          if (first != null && gone != null) {
            replaced = tr('“{0}” is no longer in {1}. Switched to {2}.', [gone, latest.name, first.displayName]);
          }
        }
        latest.lastUpdated = DateTime.now();
        latest.lastError = null;
        final usage = response.usage;
        if (usage != null) {
          latest.uploadBytes = usage.upload;
          latest.downloadBytes = usage.download;
          latest.totalBytes = usage.total;
          latest.expiresAt = usage.expire;
        }
        final title = response.title;
        if (title != null && (latest.name.isEmpty || latest.name == url.host)) latest.name = title;
        logs.add('Updated ${latest.name}: ${merged.length} servers (${decoded.format}).');
      });
      if (replaced != null) {
        show(replaced!);
        pickFastest(servers);
      }
    } on Object catch (e) {
      final message = _message(e);
      mutate((_) => store.subscription(id)?.lastError = message);
      logs.add('Updating ${sub.name} failed: $message', LogLevel.error);
    } finally {
      refreshing.remove(id);
      notifyListeners();
    }
  }

  void _startAutoUpdateLoop() {
    _autoUpdateTimer?.cancel();
    _autoUpdateTimer = Timer(const Duration(seconds: 8), () async {
      await _refreshDueSubscriptions();
      await _updateGeoFilesIfDue();
      _autoUpdateTimer = Timer.periodic(const Duration(minutes: 15), (_) async {
        await _refreshDueSubscriptions();
        await _updateGeoFilesIfDue();
      });
    });
  }

  Future<void> _refreshDueSubscriptions() async {
    final now = DateTime.now();
    for (final subscription in List.of(store.subscriptions)) {
      if (!subscription.enabled || subscription.autoUpdateHours <= 0) continue;
      final last = subscription.lastUpdated;
      final due = last == null || now.difference(last) >= Duration(hours: subscription.autoUpdateHours);
      if (due) await refreshSubscription(subscription.id);
    }
  }

  // MARK: Leak test

  LeakReport? leakReport;
  String? leakError;
  bool leakTesting = false;

  Future<void> runLeakTest() async {
    if (leakTesting) return;
    leakTesting = true;
    leakError = null;
    notifyListeners();
    try {
      // With TUN the app's own traffic is captured like everything else, so it goes direct. Android's
      // VPN leaves NoXray out (or Xray's own connections would loop), so there it takes the HTTP inbound.
      leakReport = await LeakReport.run(
        // Per-app TUN captures only the picked apps, not NoXray: then it takes the HTTP inbound too.
        proxyPort: isConnected && (!tunRunning || perApps.isNotEmpty) && (isDesktop || Platform.isAndroid) ? store.settings.inbound.httpPort : null,
        viaNoXray: isConnected,
      );
    } on Object catch (e) {
      leakError = tr('The leak test could not finish: {0}', [e]);
      logs.add('Leak test: $e', LogLevel.warning);
    } finally {
      leakTesting = false;
      notifyListeners();
    }
  }

  // MARK: Latency

  /// [rounds] > 1 is "spam ping": that many requests per target within a second, showing their median.
  /// [timeout] overrides the per-request timeout from the settings.
  Future<void> testLatency(List<Target> targets, {int rounds = 1, Duration? timeout}) async {
    final pending = targets.where((t) => !testing.contains(t.id)).toList();
    if (pending.isEmpty) return;
    if (Platform.isIOS) {
      show(tr("Delay tests on this platform need the VPN service, which isn't here yet."), error: true);
      return;
    }
    // Android runs the test core inside the app (MobileVpn.startTest).
    final xray = Platform.isAndroid ? '' : CoreManager.locate();
    if (xray == null) {
      show(missingCoreMessage, error: true);
      return;
    }
    testing.addAll(pending.map((t) => t.id));
    notifyListeners();
    try {
      final results = await LatencyTester.realDelay(
        store: store,
        targets: pending,
        xrayPath: xray,
        launchThroughHelper: Platform.isMacOS && killSwitchEngaged && helperState.isUsable,
        tun: tunRunning ? _tunContext : null,
        log: (message) => logs.add(message, LogLevel.warning),
        rounds: rounds,
        timeout: timeout,
      );
      latencies.addAll(results);
    } on Object catch (e) {
      show(_message(e), error: true);
    } finally {
      // Otherwise these rows would spin forever and never be tested again.
      testing.removeAll(pending.map((t) => t.id));
      notifyListeners();
    }
  }

  Future<void> testAll() => testLatency([
        ...store.nodes.where((n) => n.unsupportedReason == null).map((n) => Target.node(n.id)),
        ...store.chains.map((c) => Target.chain(c.id)),
      ]);

  Future<void> testGroup(String? subscriptionId) =>
      testLatency(nodesIn(subscriptionId).map((n) => Target.node(n.id)).toList());

  /// Tests a group and switches to its fastest server.
  Future<void> selectFastest(String? subscriptionId) => useFastest(nodesIn(subscriptionId));

  /// Tests [among] (every server by default) and switches to the fastest.
  Future<void> useFastest([List<Node>? among]) async {
    final group = (among ?? store.nodes).where((n) => n.unsupportedReason == null).toList();
    if (group.isEmpty) return;
    final (best, bestMs) = await _testForFastest(group, 1, null);
    if (best == null) {
      show(tr('None of these servers responded.'), error: true);
    } else {
      select(Target.node(best.id));
      show(tr('Fastest: {0} ({1} ms).', [best.displayName, bestMs]), error: false);
    }
  }

  Future<(Node?, int)> _testForFastest(List<Node> among, int rounds, Duration? timeout) async {
    final group = among.where((n) => n.unsupportedReason == null).toList();
    if (group.isEmpty) return (null, 0);
    await testLatency(group.map((n) => Target.node(n.id)).toList(), rounds: rounds, timeout: timeout);
    Node? best;
    var bestMs = 1 << 30;
    for (final node in group) {
      // Deleted while the test ran.
      if (store.node(node.id) == null) continue;
      final ms = latencies[node.id]?.milliseconds;
      if (ms != null && ms < bestMs) {
        best = node;
        bestMs = ms;
      }
    }
    return (best, bestMs);
  }

  Future<String> fetchCertificatePin(Node node) {
    final serverName = node.tls.sni.isEmpty ? node.transport.host : node.tls.sni;
    return CertificatePin.leafSha256(node.address, node.port, serverName: serverName);
  }

  // MARK: Settings actions

  Future<void> setKillSwitch(bool enabled) async {
    if (enabled && Platform.isMacOS) {
      try {
        await ensureHelperReady();
      } on Object catch (e) {
        show(_message(e), error: true);
        return;
      }
    } else if (enabled && !supportsKillSwitch) {
      show(usesVpn
          ? tr('On phones, use the system setting “Always-on VPN” with “Block connections without VPN”.')
          : tr("The kill switch isn't available on this platform yet."), error: true);
      return;
    }
    mutate((s) => s.settings.killSwitch.enabled = enabled);
    if (!isOn && !enabled && killSwitchEngaged && usesVpn) {
      await _teardown(keepKillSwitch: false);
    } else if (!isOn && !enabled && killSwitchEngaged) {
      try {
        await KillSwitch.disable();
      } on Object {
        // ignore
      }
      killSwitchEngaged = false;
      logs.add('Kill switch released.');
      notifyListeners();
    }
  }

  /// System proxy, TUN or manual. Choosing TUN installs what it needs first (admin prompt).
  /// While connected, the change is applied by [_applyChangesIfNeeded].
  Future<void> setCaptureMode(CaptureMode mode) async {
    if (mode == captureMode) return;
    if (mode == CaptureMode.tun) {
      if (!supportsTun) {
        show(tr("TUN mode isn't available on this platform yet."), error: true);
        return;
      }
      try {
        await ensureTunReady();
      } on Object catch (e) {
        show(_message(e), error: true);
        return;
      }
    }
    mutate((s) => s.settings.captureMode = mode);
  }

  /// Adds an app to per-app mode, picked with the system's dialog.
  Future<void> addPerApp() async {
    final app = await pickApp();
    if (app == null || store.settings.tun.apps.contains(app)) return;
    mutate((s) => s.settings.tun.apps = [...s.settings.tun.apps, app]);
  }

  void removePerApp(String app) => mutate((s) => s.settings.tun.apps = s.settings.tun.apps.where((a) => a != app).toList());

  void setMode(RoutingMode mode) => mutate((s) => s.routing.mode = mode);

  /// The core to copy into the protected location when the helper is (re)installed: only
  /// needed for TUN mode, or to refresh a copy that's already there.
  String? get _coreForHelperInstall {
    if (!_tunWanted && !TunFrontend.protectedCoreInstalled) return null;
    return CoreManager.locate();
  }

  Future<void> ensureHelperReady() async {
    var state = await MacHelper.status();
    if (state.isUsable) {
      helperState = state;
      return;
    }
    logs.add('Installing the privileged helper…');
    await MacHelper.install(core: _coreForHelperInstall);
    state = await MacHelper.status();
    helperState = state;
    notifyListeners();
    if (!state.isUsable) throw NxError(tr('The helper was installed but sudo doesn\'t accept it ({0}).', [state.title]));
    await _checkTunCore();
    logs.add('Helper installed.');
  }

  /// The helper plus the protected Xray copy TUN mode runs as root. One admin prompt at most.
  Future<void> ensureTunReady() async {
    if (!Platform.isMacOS) {
      final xray = CoreManager.locate();
      if (xray == null) throw NxError(missingCoreMessage);
      if (Platform.isWindows && !XrayTun.wintunPresent(xray)) {
        throw NxError(tr('wintun.dll is missing next to the Xray core. Reinstall NoXray.'));
      }
      return;
    }
    var state = await MacHelper.status();
    if (!state.isUsable) {
      final xray = CoreManager.locate();
      if (xray == null) throw NxError(missingCoreMessage);
      logs.add('Installing the privileged helper and the protected Xray copy for TUN mode…');
      await MacHelper.install(core: xray);
      state = await MacHelper.status();
      helperState = state;
      notifyListeners();
      if (!state.isUsable) throw NxError(tr('The helper was installed but sudo doesn\'t accept it ({0}).', [state.title]));
    } else {
      helperState = state;
    }
    final xray = CoreManager.locate();
    if (xray == null) throw NxError(missingCoreMessage);
    await _checkTunCore();
    if (!TunFrontend.protectedCoreInstalled || tunCoreOutdated) {
      // The TUN side has to run the same build as the app (after an update, for example).
      logs.add('Installing the protected copy of the core for TUN mode…');
      await MacHelper.installProtectedCore(xray);
      await _checkTunCore();
    }
    if (!TunFrontend.protectedCoreInstalled) {
      throw NxError(tr('The protected Xray copy for TUN mode is missing. Reinstall the helper.'));
    }
  }

  /// Copies the current Xray core to the protected location (admin prompt).
  Future<void> updateProtectedCore() async {
    final xray = CoreManager.locate();
    if (xray == null) {
      show(missingCoreMessage, error: true);
      return;
    }
    try {
      if ((await MacHelper.status()).isUsable) {
        await MacHelper.installProtectedCore(xray);
      } else {
        await MacHelper.install(core: xray);
        helperState = await MacHelper.status();
      }
      await _checkTunCore();
      if (tunRunning) {
        // Pick up the new copy right away.
        _tunSignature = null;
        await _startTunIfNeeded();
      }
      show(tr('TUN core updated ({0}).', [tunCoreVersion == null ? tr('unknown version') : 'v$tunCoreVersion']), error: false);
    } on Object catch (e) {
      show(_message(e), error: true);
    }
    notifyListeners();
  }

  Future<void> installHelper() async {
    try {
      await MacHelper.install(core: _coreForHelperInstall);
      helperState = await MacHelper.status();
      await _checkTunCore();
      show(tr('Helper installed.'), error: false);
    } on Object catch (e) {
      helperState = await MacHelper.status();
      show(_message(e), error: true);
    }
    notifyListeners();
  }

  Future<void> uninstallHelper() async {
    // Everything that depends on the helper has to be undone while it still exists.
    if (isOn && (store.settings.killSwitch.enabled || _tunWanted)) await disconnect();
    if (store.settings.killSwitch.enabled) await setKillSwitch(false);
    if (store.settings.tun.enabled) mutate((s) => s.settings.captureMode = CaptureMode.systemProxy);
    try {
      await MacHelper.uninstall();
      killSwitchEngaged = false;
      tunCoreVersion = null;
      tunCoreOutdated = false;
      show(tr('Helper removed.'), error: false);
    } on Object catch (e) {
      show(_message(e), error: true);
    }
    helperState = await MacHelper.status();
    notifyListeners();
  }

  Future<void> setLaunchAtLogin(bool enabled) async {
    try {
      await LaunchAtLogin.setEnabled(enabled);
    } on Object catch (e) {
      show(tr('Couldn\'t change the login item: {0}', [_message(e)]), error: true);
    }
    launchAtLogin = await LaunchAtLogin.isEnabled();
    notifyListeners();
  }

  Future<void> _withActivity(String title, Future<void> Function() work) async {
    if (activity != null) return;
    activity = title;
    notifyListeners();
    try {
      await work();
    } finally {
      activity = null;
      notifyListeners();
    }
  }

  /// Settings › Core › Update geo files: downloads them again once they're older than that.
  /// The new files apply at the next connect, so a running connection isn't cut.
  Future<void> _updateGeoFilesIfDue() async {
    final days = store.settings.geoUpdateDays;
    final age = CoreManager.geoFilesAge();
    if (days <= 0 || activity != null || (age != null && age < Duration(days: days))) return;
    try {
      await CoreManager.updateGeoFiles(store.settings, proxyPort: _downloadProxyPort, log: logs.add);
      _assetIndex = null;
      if (isConnected) logs.add('The new geo files apply at the next connect.');
    } on Object catch (e) {
      logs.add('Automatic geo update failed: ${_message(e)}', LogLevel.warning);
    }
  }

  Future<void> updateGeoFiles() => _withActivity(tr('Updating geo files…'), () async {
        final port = isConnected && isDesktop ? store.settings.inbound.httpPort : null;
        try {
          await CoreManager.updateGeoFiles(store.settings, proxyPort: port, log: logs.add);
          _assetIndex = null;
          show(tr('Geo files updated.'), error: false);
          restartIfConnected();
        } on Object catch (e) {
          logs.add('Geo update failed: ${_message(e)}', LogLevel.error);
          show(_message(e), error: true);
        }
      });

  int? get _downloadProxyPort => isConnected && isDesktop ? store.settings.inbound.httpPort : null;

  /// Asks GitHub for a newer release. [quiet] (at startup): says nothing unless there is one.
  Future<void> checkForUpdate({bool quiet = false}) async {
    try {
      update = await Updater.check(appVersion, proxyPort: _downloadProxyPort);
      notifyListeners();
      final found = update;
      if (found != null) {
        show(tr('NoXray {0} is available. Get it in Settings › About.', [found.version]));
      } else if (!quiet) {
        show(tr('NoXray is up to date.'));
      }
    } on Object catch (e) {
      logs.add('Update check failed: ${_message(e)}', LogLevel.warning);
      if (!quiet) show(tr('Couldn\'t check for updates: {0}', [_message(e)]), error: true);
    }
  }

  /// Downloads and verifies the update's installer. Null if that failed (the banner says why).
  Future<String?> downloadUpdate() async {
    final release = update;
    if (release == null) return null;
    String? path;
    await _withActivity(tr('Downloading NoXray {0}…', [release.version]), () async {
      try {
        path = await Updater.download(release, proxyPort: _downloadProxyPort);
      } on Object catch (e) {
        logs.add('Update download failed: ${_message(e)}', LogLevel.error);
        show(_message(e), error: true);
      }
    });
    return path;
  }

  /// The config Xray would get right now (for "Show generated config").
  Future<String> previewConfig() async {
    final target = store.selected;
    if (target == null) return '// ${tr('Select a server first.')}';
    var context = _tunContext;
    if (context == null && supportsTun && _tunWanted) {
      // Not connected: show what TUN mode would generate on the current network.
      final inbound = store.settings.inbound;
      context = TunContext(
        inboundPort: _tunPort ?? (inbound.socksPort > inbound.httpPort ? inbound.socksPort : inbound.httpPort) % 65535 + 1,
        bindInterface: Platform.isMacOS ? await NetworkInfo.primaryInterface() ?? 'en0' : null,
        bootstrapDNS: Platform.isMacOS ? await _currentBootstrapDNS() : const ['1.1.1.1', '8.8.8.8'],
      );
    }
    try {
      return prettyJson(XrayConfigBuilder(store, assets: _assets())
          .buildMain(target, metricsPort: _metricsPort ?? 0, tun: context));
    } on Object catch (e) {
      return '// ${_message(e)}';
    }
  }

  // MARK: Banners

  void show(String message, {bool error = false}) {
    banner = NxBanner(message, error);
    _bannerTimer?.cancel();
    _bannerTimer = Timer(const Duration(seconds: 5), () {
      banner = null;
      notifyListeners();
    });
    notifyListeners();
  }

  void dismissBanner() {
    banner = null;
    notifyListeners();
  }

  // MARK: Quit

  /// Quitting gives the network back: system proxy, TUN, kill switch (even in lockdown mode) and the core
  /// all go. Never throws and never hangs, so ⌘Q, the tray's Quit and log-out always exit.
  Future<void> prepareForQuit() async {
    try {
      // Bounded: quitting must never hang on a stuck connect.
      await _transition?.timeout(const Duration(seconds: 10));
    } on Object {
      // Tear down anyway.
    }
    try {
      await _teardown(keepKillSwitch: false).timeout(const Duration(seconds: 12));
    } on Object catch (e) {
      logs.add('Cleanup before quitting didn\'t finish: ${_message(e)}', LogLevel.error);
      try {
        await _stopCore().timeout(const Duration(seconds: 3));
      } on Object {
        // Exiting anyway; the next launch cleans up what's left (_cleanUpAfterCrash).
      }
    }
    status = ConnStatus.disconnected;
    try {
      await Future.wait([saveNow(), _saveTrafficHistory()]).timeout(const Duration(seconds: 3));
    } on Object {
      // The state was saved on every change; losing the last write is better than not quitting.
    }
  }

  @override
  void dispose() {
    for (final timer in [_saveTimer, _applyTimer, _bannerTimer, _networkTimer, _autoUpdateTimer, _tunMonitor, _historySaveTimer]) {
      timer?.cancel();
    }
    _mobileEvents?.cancel();
    traffic.dispose();
    logs.dispose();
    super.dispose();
  }
}

/// Thrown inside a connect or restart that [AppState.disconnect] cancelled.
class _Cancelled implements Exception {
  const _Cancelled();
}
