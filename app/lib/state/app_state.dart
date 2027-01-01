// Everything the interface shows and every action it takes. Desktop runs Xray as a child
// process (with the macOS helper for the kill switch and TUN). Android and iOS hand the config
// to the system VPN through MobileVpn.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../core/access_log.dart';
import '../core/app_link.dart';
import '../core/config_builder.dart';
import '../core/custom_config.dart';
import '../core/geo_index.dart';
import '../core/models.dart';
import '../core/share_link.dart';
import '../core/traffic_history.dart';
import '../core/subscription.dart';
import '../core/tailscale.dart';
import '../core/util.dart';
import '../l10n/l10n.dart';
import '../platform/core_manager.dart';
import '../platform/engine.dart';
import '../platform/launch_at_login.dart';
import '../platform/leak_test.dart';
import '../platform/mac_helper.dart';
import '../platform/process_lookup.dart';
import '../platform/mobile_vpn.dart';
import '../platform/qr.dart';
import '../platform/system.dart';
import '../platform/system_proxy.dart';
import '../platform/updater.dart';
import '../platform/xray_api.dart';
import '../platform/xray_tun.dart';
import '../platform/app_links.dart';
import '../platform/app_picker.dart';
import 'log_store.dart';

const appVersion = '1.1.3';

enum ConnStatus { disconnected, connecting, connected, disconnecting, failed }

enum AppAspect { status, selection, servers, latencies, routing, settings, leakTest, banner }

enum ConnectStage {
  startingCore('Starting core…'),
  settingProxy('Setting up proxy…'),
  checkingTraffic('Checking traffic…');

  const ConnectStage(this.title);
  final String title;
}

class NxBanner {
  NxBanner(this.message, this.isError, {this.actionLabel, this.onAction}) : id = _next++;
  static int _next = 0;
  final int id;
  final String message;
  final bool isError;
  final String? actionLabel;
  final VoidCallback? onAction;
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
  final Map<String, List<int?>> latencyHistory = {};
  final Set<String> testing = {};
  final Set<String> refreshing = {};
  String? activity;

  ConnectStage? connectStage;
  ConnectStage? failedStage;
  String? autoActiveNodeId;
  String? _activeBalancerNodeId;
  String? _balancerSwitchReason;
  DateTime? _balancerSwitchedAt;
  ClipboardOffer? clipboardOffer;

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

  final List<int> _revisions = List<int>.filled(AppAspect.values.length, 0);
  int revisionOf(AppAspect aspect) => _revisions[aspect.index];

  void _notify(Set<AppAspect> aspects) {
    for (final a in aspects) {
      _revisions[a.index]++;
    }
    super.notifyListeners();
  }

  @override
  void notifyListeners() {
    for (var i = 0; i < _revisions.length; i++) {
      _revisions[i]++;
    }
    super.notifyListeners();
  }

  final LogStore logs = LogStore();
  final TrafficMonitor traffic = TrafficMonitor();
  final CoreProcess _core = CoreProcess();
  final SystemProxy? _proxy = SystemProxy.create();
  final DnsCache _dnsCache = DnsCache();
  final ProcessLookup _processLookup = ProcessLookup();

  int? _metricsPort;
  int? _apiPort;
  int _hotSwapGen = 0;
  int _trafficCheckGen = 0;
  String _runningProxyTag = XrayConfigBuilder.proxyTag;
  Json? _runningConfigMap;
  final Map<String, String> _loadedOutboundDefs = {};
  String? _runningConfigText;
  Target? _runningTarget;
  List<String> _autoMemberIds = const [];
  List<String> _balancerMemberIds = const [];
  final Map<String, int> _subscriptionRevisions = {};
  bool _runningThroughHelper = false;

  /// Optional test seam for overriding the traffic-check HTTP probe.
  @visibleForTesting
  Future<HttpResult> Function(Uri url, {int? proxyPort, required Duration timeout})? trafficProbeOverride;

  /// Optional test seam for overriding subscription HTTP fetches.
  @visibleForTesting
  Future<SubscriptionResponse> Function(Uri url, {required String userAgent, int? proxyPort})?
      subscriptionFetchOverride;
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
  Completer<void>? _desktopReady;
  StreamSubscription<Map<Object?, Object?>>? _mobileEvents;
  Completer<Map<Object?, Object?>>? _vpnStart;
  final Set<String> _ignoredClipboard = {};
  final Set<String> _dismissedAlertKeys = {};
  final Set<String> _notifiedAlertKeys = {};

  // TUN mode
  int? _tunPort;
  int? _tunDirectPort;
  String? _tunBindInterface;
  List<String> _tunBootstrapDNS = [];
  String? _tunBootstrapSetting;
  String? _tunPreferredName;
  String? _tunNetworkFingerprint;
  String? _tunSignature;
  bool _tunNeedsCleanup = false;
  int _tunRestartAttempts = 0;
  bool _tunChecking = false;

  AppState() {
    _core.onLine = (line) {
      final dns = DnsLogEntry.parse(line);
      if (dns != null) {
        _dnsCache.record(dns.domain, dns.ips);
        return;
      }
      if (line.contains(' from DNS accepted ')) {
        if (store.settings.inbound.accessLog) logs.add(line);
        return;
      }
      var connection = ConnectionEntry.parse(line);
      if (connection != null) {
        if (connection.outbound == XrayConfigBuilder.dnsTag ||
            connection.inbound == XrayConfigBuilder.dnsDirectTag ||
            connection.inbound == XrayConfigBuilder.dnsRemoteTag ||
            connection.inbound == XrayConfigBuilder.dnsTailnetTag) {
          if (store.settings.inbound.accessLog) logs.add(line);
          return;
        }
        final cached = _dnsCache.lookup(connection.host);
        if (cached != null) connection = connection.withResolvedHost(cached);
        final app = _processLookup.lookup(connection, dnsIps: _dnsCache.ipsFor(connection.host));
        if (app != null) {
          connection.app = app;
        } else if (_processLookup.isSupported) {
          _refreshConnectionApps();
        }
        _recordConnection(connection);
        _observeBalancerConnection(connection);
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
    if (supportsTailscale) _checkTailscale();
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
  bool get supportsKillSwitch => Platform.isMacOS || Platform.isAndroid || Platform.isWindows;

  /// Windows has it only as part of TUN mode: without TUN it protects nothing, so it shows as off.
  bool get killSwitchOn =>
      supportsKillSwitch && store.settings.killSwitch.enabled && (!Platform.isWindows || _tunWanted || killSwitchEngaged);
  bool get usesPacketTunnel => Platform.isIOS;
  bool get usesVpn => Platform.isAndroid || usesPacketTunnel;

  // The iOS extension runs only the connected tunnel, without a second core or a metrics socket.
  bool get supportsTailscale => !usesPacketTunnel;
  bool get supportsDelayTests => !usesPacketTunnel;
  bool get supportsTrafficStats => !usesPacketTunnel;

  /// Per-app mode: picked apps go through Xray by a TUN that starts on its own.
  bool get supportsPerApp => Platform.isMacOS || Platform.isWindows;

  /// Android's VPN takes all apps, only the picked ones, or all but the picked ones.
  bool get supportsVpnApps => Platform.isAndroid;

  /// The per-app VPN mode in effect: with no apps picked, every app goes through.
  VpnAppMode get vpnAppMode => !supportsVpnApps || store.settings.vpnApps.isEmpty ? VpnAppMode.all : store.settings.vpnAppMode;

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
    if (target.isAuto) return tr('Auto (fastest)');
    if (target.isNode) return store.node(target.id)?.displayName ?? tr('Deleted server');
    final chain = store.chain(target.id);
    if (chain == null) return tr('Deleted chain');
    return '${chain.symbol} ${chain.title}';
  }

  /// Total servers eligible for Auto across all subscriptions and manual entries (uncapped).
  int get autoEligibleCount => XrayConfigBuilder(store).eligibleAutoNodes().length;

  /// Number of servers actually loaded into Auto (capped at [autoCapLimit]).
  int get autoConsideredCount => XrayConfigBuilder(store).autoCandidates().length;

  /// Maximum servers loaded into the Auto balancer.
  int get autoCapLimit => XrayConfigBuilder.autoCandidateLimit;

  /// True when more eligible servers exist than [autoCapLimit].
  bool get autoIsCapped => autoEligibleCount > autoCapLimit;

  /// Currently chosen member node ID for Auto or an active failover group.
  String? get activeBalancerNodeId => _activeBalancerNodeId;

  /// Currently chosen member [Node] for Auto or an active failover group.
  Node? get activeBalancerNode => _activeBalancerNodeId == null ? null : store.node(_activeBalancerNodeId!);

  /// Reason for the last balancer choice/failover switch, if any.
  String? get balancerSwitchReason => _balancerSwitchReason;

  /// Timestamp of the last balancer choice/failover switch, if any.
  DateTime? get balancerSwitchedAt => _balancerSwitchedAt;

  /// Uncapped eligible server count for Auto or a failover group.
  int balancerTotalEligibleCount(Target target) {
    if (target.isAuto) return autoEligibleCount;
    if (target.isChain) {
      final chain = store.chain(target.id);
      if (chain != null && chain.isGroup) {
        return chain.hops.where((id) => store.node(id) != null).length;
      }
    }
    return 0;
  }

  /// Active/considered server count for Auto (capped at 32) or a failover group.
  int balancerEligibleCount(Target target) {
    if (target.isAuto) return autoConsideredCount;
    return balancerTotalEligibleCount(target);
  }

  /// True when [chain] is a sequential chain with one or more missing hops.
  bool isChainIncomplete(ProxyChain chain) => chain.isIncompleteIn(store);

  /// Hop IDs referenced by [chain] that are missing from [store].
  List<String> missingHopsOf(ProxyChain chain) => chain.missingHopIds(store);

  /// True when the active target is an incomplete sequential chain.
  bool get activeTargetIncomplete {
    final t = activeTarget;
    if (t == null || !t.isChain) return false;
    final chain = store.chain(t.id);
    return chain != null && chain.isIncompleteIn(store);
  }

  /// All sequential chains currently missing one or more hops.
  List<ProxyChain> get incompleteChains => [
        for (final chain in store.chains)
          if (chain.isIncompleteIn(store)) chain,
      ];

  List<String> _memberIdsForTarget(Target target) {
    if (target.isAuto) return XrayConfigBuilder(store).autoCandidates().map((n) => n.id).toList();
    if (target.isChain) {
      final chain = store.chain(target.id);
      if (chain != null && chain.isGroup) {
        return [
          for (final id in chain.hops)
            if (store.node(id) != null) id,
        ];
      }
    }
    return const [];
  }

  void _resetBalancerTracking(Target? target) {
    _autoMemberIds = target?.isAuto == true ? _memberIdsForTarget(target!) : const [];
    _balancerMemberIds = target == null ? const [] : _memberIdsForTarget(target);
    autoActiveNodeId = null;
    _activeBalancerNodeId = null;
    _balancerSwitchReason = null;
    _balancerSwitchedAt = null;
  }

  void _observeBalancerConnection(ConnectionEntry connection) {
    final target = _runningTarget;
    if (target == null || _balancerMemberIds.isEmpty) return;
    final isGroup = target.isChain && (store.chain(target.id)?.isGroup ?? false);
    if (!target.isAuto && !isGroup) return;
    final match = RegExp(r'^proxy(?:-g\d+)?\.m(\d+)$').firstMatch(connection.outbound);
    final idx = match == null ? null : int.tryParse(match[1]!);
    if (idx == null || idx >= _balancerMemberIds.length) return;
    final nextId = _balancerMemberIds[idx];
    if (nextId == _activeBalancerNodeId) return;
    final previousId = _activeBalancerNodeId;
    _activeBalancerNodeId = nextId;
    if (target.isAuto) autoActiveNodeId = nextId;
    _balancerSwitchedAt = connection.time;
    _balancerSwitchReason = previousId == null ? tr('Initial selection') : tr('Failover / faster server');
    _notify({AppAspect.status});
  }

  /// Exposes connection-line balancer tracking for tests.
  @visibleForTesting
  void observeAccessLineForTest(String line, {Target? runningTarget}) {
    if (runningTarget != null && _runningTarget != runningTarget) {
      _runningTarget = runningTarget;
      _resetBalancerTracking(runningTarget);
    }
    final connection = ConnectionEntry.parse(line);
    if (connection != null) _observeBalancerConnection(connection);
  }

  String detailOf(Target? target) {
    if (target == null) return '';
    if (target.isAuto) {
      if (isConnected && autoActiveNodeId != null) {
        final active = store.node(autoActiveNodeId!)?.displayName;
        if (active != null) return tr('Using {0}', [active]);
      }
      final eligible = autoEligibleCount;
      final considered = autoConsideredCount;
      if (eligible > autoCapLimit) {
        return tr('Automatic failover · {0} of {1} servers (limit {2})', [considered, eligible, autoCapLimit]);
      }
      return tr('Automatic failover · {0} servers', [considered]);
    }
    if (target.isNode) return store.node(target.id)?.summary ?? '';
    final chain = store.chain(target.id);
    if (chain == null) return '';
    if (chain.isGroup) {
      if (isConnected && _runningTarget == target && activeBalancerNode != null) {
        return '${ProxyChain.strategyTitle(chain.strategy)} · ${tr('Using {0}', [activeBalancerNode!.displayName])} · ${tr('{0} servers', [balancerEligibleCount(target)])}';
      }
      final names = chain.hops.map((id) => store.node(id)?.displayName ?? '?');
      return '${ProxyChain.strategyTitle(chain.strategy)} · ${names.join(', ')}';
    }
    if (chain.isIncompleteIn(store)) {
      final missing = chain.missingHopIds(store).length;
      return missing == 1
          ? tr('Incomplete chain · 1 missing server — choose a replacement')
          : tr('Incomplete chain · {0} missing servers — choose a replacement', [missing]);
    }
    final names = chain.hops.map((id) => store.node(id)?.displayName ?? '?');
    return names.join(' → ');
  }

  /// Usable non-notice servers sorted by lowest measured latency first.
  List<Node> topFastestNodes({int limit = 3}) {
    final nodes = store.nodes.where((n) => !SubscriptionDecoder.isNotice(n) && n.unsupportedReason == null).toList();
    int rank(Node n) {
      final r = latencies[n.id];
      if (r == null) return 1 << 29;
      return r.milliseconds ?? (1 << 30);
    }

    nodes.sort((a, b) => rank(a).compareTo(rank(b)));
    return nodes.take(limit).toList();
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

    final usable = XrayConfigBuilder(store).autoCandidates();
    final selected = store.selected;
    // A provider notice (data used, days left) left selected by an older version: never a server to use.
    final selectedNode = selected != null && selected.isNode ? store.node(selected.id) : null;
    final onNotice = !isOn && selectedNode != null && SubscriptionDecoder.isNotice(selectedNode);
    if ((store.selected == null || onNotice) && usable.isNotEmpty) {
      store.selected = const Target.auto();
    } else if ((store.selected == null || onNotice) && store.nodes.isNotEmpty) {
      store.selected = Target.node(store.nodes.first.id);
    }

    ready = true;
    plainLook.value = plainLookForced || store.settings.plainLook;
    notifyListeners();

    if (isDesktop) {
      final desktopReady = _desktopReady = Completer<void>();
      unawaited(() async {
        try {
          await Future.wait([
            refreshCoreInfo(notify: false),
            if (Platform.isMacOS) MacHelper.status().then((s) => helperState = s),
            LaunchAtLogin.isEnabled().then((v) => launchAtLogin = v),
            _killStrayCore(),
          ]);
          await _cleanUpAfterCrash(killStray: false);
          _notify({AppAspect.settings, AppAspect.status});
        } finally {
          if (!desktopReady.isCompleted) desktopReady.complete();
        }
      }());
    } else if (usesVpn) {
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
      await restoreVpn();
    }

    _notifyAccountAlertsIfNew();
    if (!Platform.isIOS) unawaited(checkClipboard());
    if (onLink != null) unawaited(AppLinks.listen(onLink));
    if (store.settings.autoConnectOnLaunch && store.selected != null) {
      if (_desktopReady != null && !_desktopReady!.isCompleted) await _desktopReady!.future;
      await connect();
    }
    _startAutoUpdateLoop();
    if (isDesktop) _startNetworkWatch();
    if (Platform.isWindows && !kDebugMode) unawaited(checkForUpdate(quiet: true));
  }

  Future<void> _cleanUpAfterCrash({bool killStray = true}) async {
    if (killStray) await _killStrayCore();
    if (Platform.isMacOS) {
      if (await TunFrontend.isRunning() || TunFrontend.dnsTakenOver) {
        if (helperState.isUsable || helperState.status == HelperStatus.outdated) {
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
    if (Platform.isMacOS && (helperState.isUsable || helperState.status == HelperStatus.outdated) && await KillSwitch.isActive()) {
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
    if (!Platform.isWindows) {
      await Future.wait([
        runCommand('pkill', ['-f', Paths.mainConfig], timeout: const Duration(seconds: 5)),
        runCommand('pkill', ['-f', p.join(Paths.runDir, 'test-persistent.json')], timeout: const Duration(seconds: 5)),
      ]);
    }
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

  Future<void> refreshCoreInfo({bool notify = true}) async {
    if (!isDesktop) return;
    final path = CoreManager.locate();
    if (path != null) {
      CoreManager.ensureAssets(path);
      final (info, tunVer) = await (
        CoreManager.info(path),
        Platform.isMacOS ? TunFrontend.protectedCoreVersionLine() : Future<String?>.value(null),
      ).wait;
      core = info;
      logs.add('Core: ${core?.build ?? path}', LogLevel.info);
      if (Platform.isMacOS) {
        tunCoreVersion = tunVer?.split(' ').elementAtOrNull(1);
        final build = core?.build;
        tunCoreOutdated = tunVer != null && build != null && tunVer != build;
      }
    } else {
      core = null;
      logs.add(missingCoreMessage, LogLevel.error);
      await _checkTunCore();
    }
    _assetIndex = null;
    if (notify) _notify({AppAspect.settings});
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
    final historyFile = File(Paths.trafficFile);
    final stateFile = File(Paths.stateFile);
    final (historyRaw, stateRaw) = await (
      historyFile.existsSync() ? historyFile.readAsString().catchError((Object _) => '') : Future.value(''),
      stateFile.existsSync() ? stateFile.readAsString().catchError((Object _) => '') : Future.value(''),
    ).wait;
    if (historyRaw.isNotEmpty) {
      try {
        trafficHistory = TrafficHistory.fromJson(jsonDecode(historyRaw));
      } on Object {
        // A broken history only costs the old numbers.
      }
    }
    if (stateRaw.isEmpty) return;
    try {
      final json = jsonDecode(stateRaw);
      if (json is Map) store = AppStore.fromJson(json.cast<String, dynamic>());
    } on Object {
      // Keep the unreadable file instead of silently overwriting it.
      final backup = p.join(Paths.base, 'state.unreadable-${DateTime.now().millisecondsSinceEpoch ~/ 1000}.json');
      try {
        stateFile.copySync(backup);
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
      'killSwitch': s.killSwitch.enabled,
      'keepOnDisconnect': s.killSwitch.keepOnDisconnect,
    }).catchError((Object _) {}));
  }

  /// Changes the saved state; saves shortly after and applies it to a running core.
  /// Flips between English and Persian (right to left) and saves the choice.
  void switchLanguage() {
    final next = isPersian ? 'en' : 'fa';
    setLanguage(next);
    mutate((s) => s.settings.language = next, aspects: {AppAspect.settings});
  }

  void mutate(void Function(AppStore store) change, {Set<AppAspect>? aspects}) {
    change(store);
    _storeDidChange();
    _notify(aspects ?? {AppAspect.servers, AppAspect.routing, AppAspect.settings, AppAspect.selection});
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
    if (value != ConnStatus.connected) {
      _trafficCheckGen++;
      trafficProblem = null;
      _resetBalancerTracking(null);
    }
    connectedSince = value == ConnStatus.connected ? DateTime.now() : null;
    if (value != ConnStatus.connecting && _applyPending) {
      _applyPending = false;
      if (value == ConnStatus.connected) {
        _applyTimer?.cancel();
        _applyTimer = Timer(const Duration(milliseconds: 700), _applyChangesIfNeeded);
      }
    }
    _notify({AppAspect.status});
  }

  void _setStage(ConnectStage? stage) {
    connectStage = stage;
    _notify({AppAspect.status});
  }

  Future<void> connect() async {
    if (isTransitioning || isConnected) return;
    if (_desktopReady != null && !_desktopReady!.isCompleted) {
      await _desktopReady!.future;
    }
    final target = store.selected;
    if (target == null) {
      show(tr('Choose a server first.'), error: true);
      return;
    }
    if (target.isChain) {
      final chain = store.chain(target.id);
      if (chain != null && chain.isIncompleteIn(store)) {
        final message = tr('Chain “{0}” is missing a server. Edit it to choose a replacement.', [chain.title]);
        failedStage = ConnectStage.startingCore;
        _set(ConnStatus.failed, failure: message);
        show(message, error: true);
        return;
      }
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
    failedStage = null;
    connectStage = ConnectStage.startingCore;
    _set(ConnStatus.connecting);
    _restartAttempts = 0;
    _tunRestartAttempts = 0;
    final wasBlocking = killSwitchEngaged;
    try {
      final device = store.tailscaleIn(target);
      if (device != null && _needsSignIn(device)) {
        await _orCancel(signInToTailscale(device, through: target));
      }
      if (usesVpn) {
        await _startVpn(target);
      } else {
        await _startCore(target);
        _checkCancelled();
        _setStage(ConnectStage.settingProxy);
        await _applyProtection();
      }
      _checkCancelled();
      _set(ConnStatus.connected);
      traffic.start(_metricsPort, socket: Platform.isAndroid ? Paths.metricsSocket : null);
      logs.add('Connected — ${nameOf(target)}.');
      _beginTrafficCheck(target);
    } on _Cancelled {
      connectStage = null;
      logs.add('Connect cancelled.');
      // disconnect() tears down.
    } on Object catch (e) {
      final message = _message(e);
      failedStage = connectStage ?? ConnectStage.startingCore;
      connectStage = null;
      logs.add('Connect failed: $message', LogLevel.error);
      // A failed reconnect isn't a reconnect: lockdown, or the block after a crash, stays.
      await _teardown(keepKillSwitch: wasBlocking && store.settings.killSwitch.enabled);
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
      connectStage = null;
      _set(ConnStatus.disconnecting);
    }
    await _transition;
    if (!cancelling && (status == ConnStatus.disconnected || status == ConnStatus.disconnecting)) return;
    connectStage = null;
    failedStage = null;
    _set(ConnStatus.disconnecting);
    final ks = store.settings.killSwitch;
    await _teardown(keepKillSwitch: ks.enabled && ks.keepOnDisconnect);
    _set(ConnStatus.disconnected);
    logs.add('Disconnected.');
  }

  String _message(Object error) {
    if (error is ConfigBuildError) return tr(error.message);
    if (error is NxError) return error.message;
    if (error is MissingPluginException || error is PlatformException) return MobileVpn.describe(error);
    if (error is ProcessException) return error.message;
    if (error is SocketException) return error.message;
    return '$error';
  }

  Map<String, String> get _xrayEnvironment => {'XRAY_LOCATION_ASSET': Paths.assetsDir};

  Json _desktopConfigMap(Target target, {bool emitWarnings = false, String proxyOutboundTag = XrayConfigBuilder.proxyTag}) {
    final builder = XrayConfigBuilder(store, assets: _assets(), tailscaleDir: Paths.tailscaleDir);
    final config = builder.buildMain(
      target,
      metricsPort: _metricsPort,
      apiPort: _apiPort,
      proxyOutboundTag: proxyOutboundTag,
      tun: _tunContext,
    );
    final log = config['log'] as Map;
    log['access'] = '';
    log['dnsLog'] = true;
    if (emitWarnings) {
      warnings = List.of(builder.warnings);
      for (final warning in builder.warnings) {
        logs.add('⚠️ $warning', LogLevel.warning);
      }
    }
    return config;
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
    final wantApi = store.settings.hotSwap;
    final ports = await Net.freePorts(wantApi ? 4 : 3);
    final available = ports.where((port) => port != _tunPort && port != _tunDirectPort).toList();
    _metricsPort = available.firstOrNull;
    _apiPort = wantApi && available.length > 1 ? available[1] : null;
    _hotSwapGen = 0;
    _runningProxyTag = XrayConfigBuilder.proxyTag;
    final configMap = _desktopConfigMap(target, emitWarnings: true, proxyOutboundTag: _runningProxyTag);
    final text = prettyJson(configMap);
    await Paths.writePrivate(Paths.mainConfig, text);

    final check = await _orCancel(runCommand(CoreManager.runnable(xray), ['run', '-test', '-c', Paths.mainConfig],
        environment: _xrayEnvironment, timeout: const Duration(seconds: 30)));
    if (!check.ok) {
      final lines = check.output.split('\n').where((l) => l.trim().isNotEmpty).toList();
      final detail = lines.sublist(lines.length > 4 ? lines.length - 4 : 0).join('\n');
      throw NxError(tr('Xray rejected the configuration:\n{0}', [detail]));
    }

    final inbound = store.settings.inbound;
    for (final port in inbound.listeningPorts) {
      if (await Net.isPortOpen(port) || !await Net.udpPortAvailable(port)) {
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
    _runningConfigMap = configMap;
    _loadedOutboundDefs
      ..clear()
      ..addAll(_outboundDefinitions(configMap));
    _runningTarget = target;
    _resetBalancerTracking(target);
    final pid = _core.pid;
    if (pid != null && !throughHelper) File(Paths.pidFile).writeAsStringSync('$pid');

    final ready = await _orCancel(Net.waitForPort(_tunContext?.inboundPort ?? inbound.socksPort, const Duration(seconds: 8)));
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

  /// The system VPN can outlive the app or be changed from the system settings.
  Future<void> restoreVpn() async {
    _mobileEvents ??= MobileVpn.events.listen(_mobileEvent, onError: (Object e) {
      _mobileEvent({'state': 'failed', 'message': _message(e)});
    });
    final vpn = await MobileVpn.status().catchError((Object _) => 'disconnected');
    if (!isTransitioning) _mobileEvent({'state': vpn});
  }

  Json _vpnConfig(Target target, {bool emitWarnings = false}) {
    final builder = XrayConfigBuilder(store, assets: _assets(), tailscaleDir: supportsTailscale ? Paths.tailscaleDir : null);
    final config = builder.buildMain(target,
        vpn: Platform.isAndroid, socketDir: Platform.isAndroid ? Paths.runDir : null, packetTunnel: usesPacketTunnel);
    if (emitWarnings) {
      warnings = List.of(builder.warnings);
      for (final warning in warnings) {
        logs.add('⚠️ $warning', LogLevel.warning);
      }
    }
    return config;
  }

  Future<void> _startVpn(Target target) async {
    // Before the build: on first use it puts the geo files in place, which the routing rules read.
    final allowed = await _orCancel(MobileVpn.prepare(assets: Paths.assetsDir));
    _checkCancelled();
    if (!allowed) throw NxError(tr('NoXray needs permission to set up a VPN.'));
    final config = _vpnConfig(target, emitWarnings: true);
    final signature = _vpnSignature(config);
    if (Platform.isAndroid) Paths.deleteSockets();
    final outcome = _vpnStart = Completer<Map<Object?, Object?>>();
    try {
      await _orCancel(MobileVpn.start(
        config: jsonEncode(config),
        name: nameOf(target),
        assets: Paths.assetsDir,
        mtu: XrayConfigBuilder.packetTunnelMtu,
        killSwitch: killSwitchOn,
        appMode: vpnAppMode.name,
        apps: supportsVpnApps ? store.settings.vpnApps : const [],
      ));
      final event = await _orCancel(outcome.future.timeout(const Duration(seconds: 30),
          onTimeout: () => throw NxError(tr("Xray didn't start. Open Logs for details."))));
      killSwitchEngaged = supportsKillSwitch && event['state'] == 'blocking';
      if (event['state'] != 'connected') throw NxError('${event['message'] ?? tr('The VPN stopped.')}');
      _runningTarget = target;
      _runningConfigText = signature;
      if (usesPacketTunnel) _rememberPacketTunnel(target, signature);
    } finally {
      _vpnStart = null;
      if (!outcome.isCompleted) outcome.complete(const {});
    }
  }

  /// What a running VPN was started from: a change means a restart.
  String _vpnSignature(Json config) {
    if (usesPacketTunnel) return sha256.convert(utf8.encode(jsonEncode(config))).toString();
    return jsonEncode([config, if (supportsVpnApps) ...[vpnAppMode.name, store.settings.vpnApps]]);
  }

  // iOS can keep the extension running after Runner exits. Remember only the
  // confirmed target and a digest, never another copy of the server credentials.
  void _rememberPacketTunnel(Target target, String signature) {
    try {
      final path = p.join(Paths.runDir, 'packet-tunnel.json');
      final temporary = File('$path.tmp');
      temporary.writeAsStringSync(jsonEncode({'target': target.toJson(), 'signature': signature}));
      temporary.renameSync(path);
    } on FileSystemException {
      // A failed cache write must not tear down a healthy connection.
      logs.add('Could not remember the active VPN profile.', LogLevel.warning);
    }
  }

  void _restorePacketTunnel() {
    try {
      final file = File(p.join(Paths.runDir, 'packet-tunnel.json'));
      if (!file.existsSync()) return;
      final saved = jsonDecode(file.readAsStringSync());
      if (saved is! Map || saved['signature'] is! String) return;
      final target = Target.fromJson(saved['target']);
      if (target == null) return;
      _runningTarget = target;
      _runningConfigText = saved['signature'] as String;
    } on FileSystemException {
      // The system connection remains authoritative if the cache is unavailable.
    } on FormatException {
      // Ignore a malformed cache. Never assume the selected profile is applied.
    }
  }

  void _mobileEvent(Map<Object?, Object?> event) {
    final state = event['state'];
    // A restart can briefly disconnect the old tunnel. Only the final outcome belongs to the start.
    final start = _vpnStart;
    if (start != null && !start.isCompleted && const {'connected', 'failed', 'blocking'}.contains(state)) {
      start.complete(event);
    }
    if (status == ConnStatus.disconnecting || (status == ConnStatus.connecting && _cancel != null)) return;
    final message = event['message'] is String ? event['message'] as String : null;
    killSwitchEngaged = supportsKillSwitch && state == 'blocking';
    if (state == 'connecting') {
      if (!isTransitioning) _set(ConnStatus.connecting);
    } else if (state == 'connected') {
      if (usesPacketTunnel && _runningConfigText == null) _restorePacketTunnel();
      _runningTarget ??= store.selected;
      if (!isConnected) _set(ConnStatus.connected);
    } else if (state == 'failed' || message != null || state == 'disconnected' || state == 'blocking') {
      traffic.stop();
      _runningTarget = null;
      _runningConfigText = null;
      connectStage = null;
      if (state == 'failed' || message != null) {
        _set(ConnStatus.failed, failure: message ?? tr('The VPN stopped.'));
        if (message != null) logs.add(message, LogLevel.error);
      } else if (isOn) {
        _set(ConnStatus.disconnected);
        logs.add('The VPN was turned off.');
      } else {
        notifyListeners();
      }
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

    // On Windows the TUN carries it: see _startTunIfNeeded and _stopTun.
    final ks = store.settings.killSwitch;
    if (Platform.isMacOS && ks.enabled) {
      await KillSwitch.enable(allowLAN: ks.allowLAN, allowDNS: ks.allowDNS, tunInterface: tunMode ? tunInterface : null);
      if (!killSwitchEngaged) logs.add('Kill switch engaged.');
      killSwitchEngaged = true;
    } else if (Platform.isMacOS && killSwitchEngaged) {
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
    } else if (_tunNeedsCleanup) {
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
    _appRefreshTimer?.cancel();
    _appRefreshTimer = null;
    if (usesVpn) {
      keepKillSwitch = supportsKillSwitch && keepKillSwitch;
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
    // Windows blocks by leaving the TUN up with no core behind it.
    final holdTun = Platform.isWindows && keepKillSwitch && killSwitchEngaged;
    if (!holdTun) await _stopTun();
    await _stopCore();
    _dnsCache.clear();
    _runningConfigText = null;
    _runningConfigMap = null;
    _loadedOutboundDefs.clear();
    _apiPort = null;
    _runningTarget = null;
    _resetBalancerTracking(null);
    if (!holdTun) _tunPort = null;
    _tunDirectPort = null;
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
    _notify({AppAspect.status});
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
      // Nothing can pass a dead core anyway; give the system its DNS back. (On Windows the TUN is the block.)
      if (!Platform.isWindows) _stopTun();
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
        if (!Platform.isWindows) await _stopTun();
        _set(ConnStatus.failed, failure: tr('Reconnect failed. The kill switch is blocking traffic.'));
      } else {
        await _teardown(keepKillSwitch: false);
        _set(ConnStatus.failed, failure: _message(e));
      }
    }
  }

  // MARK: TUN mode

  /// What the config builder needs in TUN mode (null when TUN is off or not prepared).
  TunContext? get _tunContext {
    final port = _tunPort;
    final interface = _tunBindInterface;
    if (!_tunWanted || port == null || (interface == null && Platform.isMacOS)) return null;
    return TunContext(
        inboundPort: port,
        bindInterface: interface,
        bootstrapDNS: _tunBootstrapDNS,
        directPort: _tunDirectPort,
        interfaceAddress: store.settings.tun.interfaceAddress,
        dnsAddress: store.settings.tun.dnsAddress);
  }

  List<String> get _customBootstrapDNS => TunContext.usableDNS(
      store.settings.tun.bootstrapDNS.splitList(', \t\r\n'),
      tunnelDNSAddress: store.settings.tun.dnsAddress,
      tunnelInterfaceAddress: store.settings.tun.interfaceAddress);

  Future<List<String>> _currentBootstrapDNS() async {
    final custom = _customBootstrapDNS;
    if (custom.isNotEmpty) return custom;
    if (!Platform.isMacOS) return const ['1.1.1.1', '8.8.8.8'];
    final dns = await NetworkInfo.dnsServers(excluded: {store.settings.tun.dnsAddress});
    return dns.isEmpty ? const ['1.1.1.1'] : dns.take(2).toList();
  }

  /// Identifies the network TUN mode is configured for; null while offline.
  Future<String?> _currentNetworkFingerprint() async {
    final interface = await NetworkInfo.primaryInterface();
    if (interface == null || interface == tunInterface) return null;
    return '$interface|${_customBootstrapDNS.isNotEmpty ? '' : (await NetworkInfo.networkProvidedDNS()).join(',')}';
  }

  /// Reads the physical interface and DNS servers TUN mode builds on, and picks the local ports: the
  /// one the frontend forwards to (kept while the frontend runs) and the one that goes around the TUN.
  Future<void> _prepareTunEnvironment() async {
    final setting = store.settings.tun.bootstrapDNS.trim();
    final fingerprint = Platform.isMacOS ? await _currentNetworkFingerprint() : null;
    if (Platform.isMacOS && fingerprint == null) {
      throw NxError(tr('TUN mode needs an active network connection (Wi-Fi or Ethernet).'));
    }
    // While the TUN owns macOS DNS, keep the pre-connect servers only on the same network.
    if (!tunRunning || setting != _tunBootstrapSetting || fingerprint != _tunNetworkFingerprint) {
      _tunBootstrapDNS = await _currentBootstrapDNS();
    }
    _tunBootstrapSetting = setting;
    _tunBindInterface = fingerprint?.split('|').first;
    _tunNetworkFingerprint = fingerprint;
    final used = store.settings.inbound.listeningPorts.toSet();
    final port = _tunPort;
    final free = (await Net.freePorts(used.length + 3, udp: true)).where((p) => p != port && !used.contains(p)).toList();
    if (free.length < 2) throw NxError(tr('No free local port for TUN mode.'));
    _tunDirectPort = free[1];
    if (port != null && !used.contains(port) && !await Net.isPortOpen(port) && await Net.udpPortAvailable(port)) return;
    _tunPort = free[0];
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
    final ks = store.settings.killSwitch;
    final blockAll = Platform.isWindows && ks.enabled;
    final block = !blockAll ? 'dns' : (ks.allowLAN ? 'allexceptlan' : 'all');
    final signature = '$name|$port|${tun.mtu}|${tun.interfaceAddress}|${tun.dnsAddress}|$level|$block|${apps.join('\n')}';
    if (tunRunning && signature == _tunSignature && await _tunAlive()) return;
    await ensureTunReady();
    logs.add('Starting TUN mode on $name…');
    _tunNeedsCleanup = true;
    var dnsApplied = true;
    try {
      if (!Platform.isMacOS) {
        final xray = CoreManager.locate();
        if (xray == null) throw NxError(missingCoreMessage);
        dnsApplied = await XrayTun.start(
            xray: xray,
            socksPort: port,
            mtu: tun.mtu,
            logLevel: level,
            apps: apps,
            block: block,
            interfaceAddress: tun.interfaceAddress,
            dnsAddress: tun.dnsAddress);
      } else {
        await TunFrontend.start(
            socksPort: port,
            interface: name,
            mtu: tun.mtu,
            logLevel: level,
            apps: apps,
            interfaceAddress: tun.interfaceAddress,
            dnsAddress: tun.dnsAddress);
      }
    } on Object catch (e) {
      tunRunning = false;
      _tunSignature = null;
      if (Platform.isWindows) killSwitchEngaged = false;
      throw NxError(tr('TUN mode couldn\'t start: {0}', [_message(e)]));
    }
    tunRunning = true;
    _tunSignature = signature;
    if (Platform.isWindows) {
      if (blockAll != killSwitchEngaged) logs.add(blockAll ? 'Kill switch engaged.' : 'Kill switch released.');
      killSwitchEngaged = blockAll;
    }
    _lastServices = await _proxy?.networkSignature() ?? '';
    _startTunMonitor();
    logs.add(apps.isEmpty ? 'TUN mode on ($name).' : 'Per-app mode on: ${apps.map(appLabel).join(', ')} go through $name.');
    if (dnsApplied) {
      logs.add('System DNS points at ${TunFrontend.dnsAddress}.');
    } else {
      logs.add('systemd-resolved is unavailable. Linux kept its existing DNS settings.', LogLevel.warning);
    }
    notifyListeners();
  }

  /// Stops the TUN frontend and restores the system DNS (also after a crash of either side).
  Future<void> _stopTun() async {
    // A cancelled manual/proxy connection must never tear down another instance's TUN.
    // Startup handles stale processes separately in _cleanUpAfterCrash.
    if (!_tunNeedsCleanup) return;
    _tunMonitor?.cancel();
    _tunMonitor = null;
    final wasRunning = tunRunning;
    tunRunning = false;
    _tunSignature = null;
    tunInterface = null;
    _tunPreferredName = null;
    if (Platform.isWindows && killSwitchEngaged) {
      killSwitchEngaged = false;
      logs.add('Kill switch released.');
    }
    try {
      await (Platform.isMacOS ? TunFrontend.stop() : XrayTun.stop());
      _tunNeedsCleanup = false;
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
    // Windows drops the firewall rules with the process that made them: say so instead of claiming to block.
    final unblocked = Platform.isWindows && killSwitchEngaged;
    if (unblocked) killSwitchEngaged = false;
    final unblockedMessage = tr('TUN mode stopped, so the kill switch no longer blocks traffic. Reconnect to be protected again.');
    if (!isConnected) {
      if (Platform.isMacOS && TunFrontend.dnsTakenOver) await _stopTun();
      if (unblocked && !isTransitioning) _set(ConnStatus.failed, failure: unblockedMessage);
      return;
    }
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
      await _teardown(keepKillSwitch: true);
      _set(ConnStatus.failed,
          failure: tr('TUN mode stopped. The kill switch is blocking traffic until you reconnect or turn it off.'));
    } else {
      await _teardown(keepKillSwitch: false);
      _set(ConnStatus.failed, failure: unblocked ? unblockedMessage : tr('TUN mode stopped unexpectedly.'));
    }
  }

  /// Wi-Fi ↔ Ethernet, another Wi-Fi network, wake from sleep: new services get the TUN's DNS,
  /// and Xray is restarted when the physical interface or the network's DNS changed.
  Future<void> _tunNetworkChanged({required bool force}) async {
    if (!isConnected || !tunRunning || !Platform.isMacOS) return;
    final fingerprint = await _currentNetworkFingerprint();
    if (fingerprint == null) return; // offline for now
    final services = await _proxy?.networkSignature() ?? '';
    if (!isConnected || !tunRunning) return;
    if (force || services != _lastServices || fingerprint != _tunNetworkFingerprint) {
      try {
        await TunFrontend.reapplyDNS();
        _lastServices = services;
      } on Object catch (e) {
        _lastServices = '';
        logs.add('Couldn\'t point new network services at the TUN\'s DNS: ${_message(e)}', LogLevel.warning);
      }
    }
    final target = _runningTarget ?? store.selected;
    if (!isConnected || !tunRunning || fingerprint == _tunNetworkFingerprint || target == null) return;
    logs.add('Network changed (now on ${fingerprint.split('|').first}); restarting Xray for it.');
    await _restart(target);
  }

  /// Restarts the core (or hot-swaps via Xray API when opted in) when config changed.
  Future<void> _applyChangesIfNeeded() async {
    final target = store.selected ?? _runningTarget;
    if (!isConnected || target == null) return;
    if (usesVpn) {
      final String signature;
      try {
        signature = _vpnSignature(_vpnConfig(target));
      } on Object catch (e) {
        show(_message(e), error: true);
        return;
      }
      if (signature != _runningConfigText || target != _runningTarget) await _restart(target);
      return;
    }
    Json currentTagMap;
    String text;
    try {
      if (_tunWanted && tunRunning && _tunBootstrapSetting != store.settings.tun.bootstrapDNS.trim()) {
        await _restart(target);
        return;
      }
      // TUN mode was just switched on: the config needs its interface, DNS and port.
      if (_tunWanted && _tunContext == null) await _prepareTunEnvironment();
      currentTagMap = _desktopConfigMap(target, proxyOutboundTag: _runningProxyTag);
      text = prettyJson(currentTagMap);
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
      _notify({AppAspect.status});
      return;
    }
    if (!modeChanged && store.settings.hotSwap && _apiPort != null && _runningConfigMap != null) {
      if (await _tryHotSwap(target, currentTagMap)) return;
    }
    await _restart(target);
  }

  static bool _jsonEqual(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);

  /// Maps every tagged outbound in [config] to its canonical JSON definition string.
  static Map<String, String> _outboundDefinitions(Json config) {
    final defs = <String, String>{};
    for (final o in (config['outbounds'] as List? ?? const [])) {
      if (o is Map && o['tag'] is String) {
        defs[o['tag'] as String] = jsonEncode(o);
      }
    }
    return defs;
  }

  /// Plans a desktop hot-swap between [running] (with [loadedOutboundDefs] already loaded in Xray)
  /// and [next]. Returns `null` when a full restart is required (including when any already-loaded
  /// outbound tag changed its definition — e.g. an edited secondary rule/port endpoint with the same ID).
  @visibleForTesting
  static List<Json>? planHotSwapOutbounds({
    required Json running,
    required Json next,
    required Map<String, String> loadedOutboundDefs,
  }) {
    if (!_canHotSwapConfigs(running, next) || !_jsonEqual(_tailscaleIn(running), _tailscaleIn(next))) {
      return null;
    }
    final nextOutbounds = (next['outbounds'] as List? ?? const []).cast<Json>();
    final toAdd = <Json>[];
    for (final o in nextOutbounds) {
      final tag = o['tag'];
      if (tag is! String) return null;
      final encoded = jsonEncode(o);
      final loadedDef = loadedOutboundDefs[tag];
      if (loadedDef != null) {
        // Already loaded in the running core: if its definition changed, Xray's loaded tag would
        // stay stale (and adding a duplicate tag fails), so fall back to a full core restart.
        if (loadedDef != encoded) return null;
      } else {
        toAdd.add(o);
      }
    }
    return toAdd;
  }

  static bool _canHotSwapConfigs(Json running, Json next) {
    if (at(running, ['routing', 'domainStrategy']) != at(next, ['routing', 'domainStrategy'])) return false;
    for (final key in const ['log', 'dns', 'inbounds', 'policy', 'stats', 'metrics', 'api']) {
      if (!_jsonEqual(running[key], next[key])) return false;
    }
    if (next.containsKey('observatory') && !_jsonEqual(running['observatory'], next['observatory'])) return false;
    if (next.containsKey('burstObservatory') && !_jsonEqual(running['burstObservatory'], next['burstObservatory'])) {
      return false;
    }
    return true;
  }

  /// One Tailscale device can't run twice, and the old outbound stays in the core after a swap, as
  /// do the servers in front of it.
  static Object _tailscaleIn(Json config) => [
        for (final o in config['outbounds'] as List? ?? const [])
          if (o is Map && (o['protocol'] == 'tailscale' || '${o['tag']}'.startsWith('tailnet-hop'))) o
      ];

  Future<bool> _tryHotSwap(Target target, Json sameTagMap) async {
    final xray = CoreManager.locate();
    final apiPort = _apiPort;
    final running = _runningConfigMap;
    if (xray == null || apiPort == null || running == null) return false;

    // If outbounds didn't change (e.g. a routing rule or mode edit), keep _runningProxyTag so balancers/observatory match.
    final sameOutbounds = target == _runningTarget && _jsonEqual(running['outbounds'], sameTagMap['outbounds']);
    final nextTag = sameOutbounds ? _runningProxyTag : 'proxy-g${++_hotSwapGen}';
    final nextMap = sameOutbounds
        ? sameTagMap
        : _desktopConfigMap(target, emitWarnings: true, proxyOutboundTag: nextTag);
    final newOutbounds = planHotSwapOutbounds(
      running: running,
      next: nextMap,
      loadedOutboundDefs: _loadedOutboundDefs,
    );
    if (newOutbounds == null) return false;

    try {
      final api = XrayApi(xray, apiPort);
      if (newOutbounds.isNotEmpty) await api.addOutbounds(newOutbounds);
      await api.replaceRules(nextMap['routing'] as Json);
      await _applyProtection();
    } on Object catch (e) {
      logs.add('Hot-swap failed (${_message(e)}); restarting core.', LogLevel.warning);
      return false;
    }

    for (final o in newOutbounds) {
      final tag = o['tag'];
      if (tag is String) _loadedOutboundDefs[tag] = jsonEncode(o);
    }
    // Keep existing observatory/burstObservatory reference in _runningConfigMap if it stays alive in the core.
    if (!nextMap.containsKey('observatory') && running.containsKey('observatory')) {
      nextMap['observatory'] = running['observatory'];
    }
    if (!nextMap.containsKey('burstObservatory') && running.containsKey('burstObservatory')) {
      nextMap['burstObservatory'] = running['burstObservatory'];
    }
    final targetChanged = target != _runningTarget || !sameOutbounds;
    _runningProxyTag = nextTag;
    _runningConfigMap = nextMap;
    _runningConfigText = prettyJson(nextMap);
    _runningTarget = target;
    _resetBalancerTracking(target);
    logs.add('Hot-swapped — ${nameOf(target)} (active connections kept).');
    if (targetChanged) {
      _beginTrafficCheck(target);
    } else {
      _notify({AppAspect.status, AppAspect.selection});
    }
    return true;
  }

  Future<void> _restart(Target target) => _tracked(() => _restartTo(target));

  Future<void> _restartTo(Target target) async {
    failedStage = null;
    connectStage = ConnectStage.startingCore;
    _set(ConnStatus.connecting);
    traffic.stop();
    try {
      if (usesVpn) {
        // Android swaps the core in place. iOS restarts the packet tunnel.
        await _startVpn(target);
      } else {
        await _stopCore();
        await _startCore(target);
        _checkCancelled();
        _setStage(ConnectStage.settingProxy);
        await _applyProtection();
      }
      _checkCancelled();
      _set(ConnStatus.connected);
      traffic.start(_metricsPort, socket: Platform.isAndroid ? Paths.metricsSocket : null);
      logs.add('Applied changes — ${nameOf(target)}.');
      _beginTrafficCheck(target);
    } on _Cancelled {
      connectStage = null;
      // disconnect() tears down.
    } on Object catch (e) {
      final message = _message(e);
      failedStage = connectStage ?? ConnectStage.startingCore;
      connectStage = null;
      logs.add('Restart failed: $message', LogLevel.error);
      await _teardown(keepKillSwitch: store.settings.killSwitch.enabled);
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
  Timer? _appRefreshTimer;

  void _scheduleConnectionsNotify() {
    _connectionsTimer ??= Timer(const Duration(milliseconds: 500), () {
      _connectionsTimer = null;
      connectionsVersion.value++;
    });
  }

  void _refreshConnectionApps() {
    unawaited(_processLookup.refreshIfStale().then((refreshed) {
      if (!refreshed) {
        if (_processLookup.isSupported) {
          _appRefreshTimer ??= Timer(const Duration(milliseconds: 260), () {
            _appRefreshTimer = null;
            _refreshConnectionApps();
          });
        }
        return;
      }
      if (connections.isEmpty) return;
      final cutoff = DateTime.now().subtract(const Duration(seconds: 3));
      var changed = false;
      for (var i = connections.length - 1; i >= 0; i--) {
        final entry = connections[i];
        if (entry.time.isBefore(cutoff)) break;
        if (entry.app != null) continue;
        final app = _processLookup.lookup(entry, dnsIps: _dnsCache.ipsFor(entry.host));
        if (app != null) {
          entry.app = app;
          changed = true;
        }
      }
      if (changed) _scheduleConnectionsNotify();
    }));
  }

  void _recordConnection(ConnectionEntry entry) {
    connections.add(entry);
    if (connections.length > 500) connections.removeRange(0, connections.length - 500);
    _scheduleConnectionsNotify();
  }

  void clearConnections() {
    _appRefreshTimer?.cancel();
    _appRefreshTimer = null;
    _dnsCache.clear();
    connections.clear();
    connectionsVersion.value++;
  }

  /// What a connection's outbound tag means, in words: a group member's tag (`proxy.m1`) names the
  /// server the group picked, and a rule/port tag (`rule-<id>` / `port-<id>`) names its target.
  String routeOf(String tag) {
    if (tag == XrayConfigBuilder.directTag) return tr('Direct');
    if (tag == XrayConfigBuilder.blockTag) return tr('Blocked');
    final member = RegExp(r'^(.+)\.m(\d+)$').firstMatch(tag);
    final baseTag = member?[1] ?? tag;
    final memberIndex = member == null ? null : int.tryParse(member[2]!);

    if (baseTag == XrayConfigBuilder.proxyTag || RegExp(r'^proxy-g\d+$').hasMatch(baseTag)) {
      if (memberIndex != null) {
        final running = _runningTarget;
        if (running != null && running.isAuto && memberIndex < _autoMemberIds.length) {
          return store.node(_autoMemberIds[memberIndex])?.displayName ?? tr('Proxy');
        }
        final group = running == null ? null : store.chain(running.id);
        if (group != null && memberIndex < group.hops.length) {
          return store.node(group.hops[memberIndex])?.displayName ?? tr('Proxy');
        }
      }
      return tr('Proxy');
    }

    if (baseTag.startsWith('rule-') || baseTag.startsWith('port-')) {
      final prefix = baseTag.substring(5).toLowerCase();
      if (prefix.isNotEmpty) {
        for (final chain in store.chains) {
          if (chain.id.toLowerCase().startsWith(prefix)) {
            if (memberIndex != null && memberIndex < chain.hops.length) {
              return store.node(chain.hops[memberIndex])?.displayName ?? chain.title;
            }
            return chain.title;
          }
        }
        for (final node in store.nodes) {
          if (node.id.toLowerCase().startsWith(prefix)) {
            return node.displayName;
          }
        }
      }
    }
    return tr('Rule');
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
    }, aspects: {AppAspect.routing});
    show(
        switch (outbound.kind) {
          RuleOutboundKind.direct => tr('{0} now goes direct.', [host]),
          RuleOutboundKind.block => tr('{0} is now blocked.', [host]),
          _ => tr('{0} now goes through the proxy.', [host]),
        },
        error: false);
  }

  /// True while the plain look is on: from Settings, forced by `--plain` / NOXRAY_PLAIN=1, or auto-fallback.
  final plainLook = ValueNotifier<bool>(false);
  bool plainLookForced = false;
  bool plainLookAutoDismissed = false;
  bool _plainLookAutoActive = false;

  /// Whether Plain look is currently active (forced, enabled in Settings, or auto-activated by GPU guard).
  bool get isPlainLookActive => plainLook.value;

  /// True when Plain look is active solely due to automatic GPU fallback (not manually saved or CLI-forced).
  bool get plainLookAutoActive => _plainLookAutoActive && !plainLookForced && !store.settings.plainLook;

  void setPlainLook(bool on) {
    _plainLookAutoActive = false;
    if (!on) plainLookAutoDismissed = true;
    mutate((s) => s.settings.plainLook = on, aspects: {AppAspect.settings});
    plainLook.value = plainLookForced || on;
  }

  void activateAutoPlainLook(double p90Ms) {
    if (plainLook.value || plainLookAutoDismissed) return;
    _plainLookAutoActive = true;
    plainLook.value = true;
    logs.add('Switched to Plain look automatically (p90 frame raster ${p90Ms.round()} ms).', LogLevel.warning);
    show(tr('Switched to Plain look for smoother frames.'), error: false);
    _notify({AppAspect.settings, AppAspect.status});
  }

  /// Set when the check after connecting found that nothing loads through the server.
  String? trafficProblem;

  /// Clears any prior traffic-check error/stage, advances the generation token so in-flight checks
  /// from an earlier target are ignored, and launches a fresh traffic check for [target].
  Future<void> _beginTrafficCheck(Target target) {
    final generation = ++_trafficCheckGen;
    trafficProblem = null;
    if (failedStage == ConnectStage.checkingTraffic) failedStage = null;
    connectStage = ConnectStage.checkingTraffic;
    _notify({AppAspect.status, AppAspect.selection});
    final future = _checkTraffic(target, generation);
    unawaited(future);
    return future;
  }

  /// Exposes traffic-check lifecycle for tests verifying target-switch / hot-swap race safety.
  @visibleForTesting
  Future<void> runTrafficCheckForTest(Target target) {
    status = ConnStatus.connected;
    _runningTarget = target;
    return _beginTrafficCheck(target);
  }

  /// Some servers accept the connection and then pass nothing, so the app would say "connected"
  /// with no internet. One request through the running proxy tells the two apart.
  Future<void> _checkTraffic(Target target, int generation) async {
    final url = Uri.tryParse(store.settings.latencyTestURL) ?? Uri.parse('https://www.gstatic.com/generate_204');
    final wait = Duration(seconds: store.settings.latencyTimeout < 4 ? 4 : store.settings.latencyTimeout);
    final probe = trafficProbeOverride ??
        (Uri u, {int? proxyPort, required Duration timeout}) => httpGet(u, proxyPort: proxyPort, timeout: timeout);
    String? problem;
    final watch = Stopwatch()..start();
    // A group or Auto uses its first server until its first health check is done, a few seconds in;
    // a dead first server only means the balancer hasn't switched yet.
    final attempts = (target.isAuto || (store.chain(target.id)?.isGroup ?? false)) ? 3 : 1;
    bool stale() => generation != _trafficCheckGen || !isConnected || _runningTarget != target;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      problem = null;
      try {
        // iOS captures the app through the system tunnel and has no HTTP inbound.
        final result = await probe(url, proxyPort: usesPacketTunnel ? null : store.settings.inbound.httpPort, timeout: wait);
        if (result.status >= 400) problem = 'HTTP ${result.status}';
      } on TimeoutException {
        problem = tr('Timeout');
      } on Object catch (e) {
        problem = _message(e);
      }
      if (stale()) return;
      if (problem == null || attempt == attempts) break;
      await Future<void>.delayed(const Duration(seconds: 5));
      if (stale()) return;
    }
    if (stale()) return;
    if (problem == null) {
      if (connectStage == ConnectStage.checkingTraffic) connectStage = null;
      trafficProblem = null;
      logs.add('Traffic check passed (${watch.elapsedMilliseconds} ms).');
      _notify({AppAspect.status});
      return;
    }
    if (connectStage == ConnectStage.checkingTraffic) {
      connectStage = null;
      failedStage = ConnectStage.checkingTraffic;
    }
    trafficProblem = tr('Connected, but nothing loads through {0}: {1}', [nameOf(target), problem]);
    logs.add(trafficProblem!, LogLevel.error);
    show(trafficProblem!, error: true);
    _notify({AppAspect.status});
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
    final node = target.isNode ? store.node(target.id) : null;
    if (isOn && node != null && _needsSignIn(node)) {
      // The running server stays until then: the browser needs it.
      unawaited(_signInThen(node, () => select(target)));
      return;
    }
    mutate((s) => s.selected = target, aspects: {AppAspect.selection});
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
      if (s.selected == null) {
        final hasUsable = XrayConfigBuilder(s).autoCandidates().isNotEmpty;
        s.selected = hasUsable ? const Target.auto() : Target.node(nodes.first.id);
      }
    }, aspects: {AppAspect.servers, AppAspect.selection});
    pickFastest(nodes);
  }

  /// After servers are added: a spam ping that ends within 3 seconds so rows show delays right away.
  /// If Auto is selected (or the user picked something while testing), leaves that choice intact.
  Future<void> pickFastest(List<Node> nodes) async {
    if (isOn || !supportsDelayTests) return;
    final before = store.selected;
    final (best, ms) = await _testForFastest(nodes, 5, pickFastestTimeout);
    if (best == null || isOn || store.selected != before) return;
    if (store.selected?.isAuto == true) {
      show(tr('Fastest: {0} ({1} ms).', [best.displayName, ms]), error: false);
      return;
    }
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
      if (store.nodes[index].controlURL != node.controlURL) _forgetTailscale(node.id);
      mutate((s) => s.nodes[index] = node);
    }
    // Once signed in, a running config takes in the user's devices.
    if (_needsSignIn(node)) unawaited(_signInThen(node, _storeDidChange));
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
    final tailscale = [
      for (final n in store.nodes) if (n.proto == ProxyProtocol.tailscale && ids.contains(n.id)) n.id,
    ];
    mutate((s) {
      s.nodes.removeWhere((n) => ids.contains(n.id));
      for (final chain in s.chains) {
        // Failover groups drop deleted candidates; sequential chains keep their slot so they stay
        // marked incomplete rather than silently shortening a multi-hop route.
        if (chain.isGroup) chain.hops.removeWhere(ids.contains);
      }
      for (final rule in s.routing.rules) {
        if (rule.outbound.kind == RuleOutboundKind.node && ids.contains(rule.outbound.id)) {
          rule.outbound = RuleOutbound.proxy;
        }
      }
      s.settings.inbound.mixedPorts.removeWhere((mp) => mp.target.isNode && ids.contains(mp.target.id));
      final selected = s.selected;
      if (selected != null && selected.isNode && ids.contains(selected.id)) {
        final hasUsable = XrayConfigBuilder(s).autoCandidates().isNotEmpty;
        final first = s.nodes.firstOrNull;
        s.selected = hasUsable ? const Target.auto() : (first == null ? null : Target.node(first.id));
      } else if (selected != null && selected.isAuto && XrayConfigBuilder(s).autoCandidates().isEmpty) {
        final first = s.nodes.firstOrNull;
        s.selected = first == null ? null : Target.node(first.id);
      }
    }, aspects: {AppAspect.servers, AppAspect.selection, AppAspect.latencies});
    for (final id in ids) {
      latencies.remove(id);
      latencyHistory.remove(id);
    }
    tailscale.forEach(_forgetTailscale);
  }

  // MARK: Tailscale

  bool _needsSignIn(Node node) =>
      supportsTailscale && node.proto == ProxyProtocol.tailscale && !TailscaleStatus.read(Paths.tailscaleDir, node).signedIn;

  /// Deletes a Tailscale server's identity. The device stays in the user's Tailscale account.
  void _forgetTailscale(String id) {
    try {
      Directory(TailscaleStatus.folder(Paths.tailscaleDir, id)).deleteSync(recursive: true);
    } on FileSystemException {
      // Not a Tailscale server, or never signed in.
    }
  }

  String? _expiredLink;

  /// Devices have to sign in again now and then (after 180 days by default), also while running.
  void _checkTailscale() {
    for (final node in store.nodes) {
      if (node.proto != ProxyProtocol.tailscale || _signIns.containsKey(node.id)) continue;
      final status = TailscaleStatus.read(Paths.tailscaleDir, node);
      if (status.state != 'sign-in' || status.url.isEmpty || status.url == _expiredLink) continue;
      _expiredLink = status.url;
      if (_runningTarget case final running? when store.tailscaleIn(running) == node) {
        show(tr('Tailscale needs you to sign in again. Disconnect, then connect.'), error: true);
      } else {
        show(tr('Sign in to Tailscale in your browser.'));
        unawaited(launchUrl(Uri.parse(status.url), mode: LaunchMode.externalApplication));
      }
    }
  }

  final _signIns = <String, Future<void>>{};

  Future<void> _signInThen(Node node, void Function() then) async {
    try {
      await signInToTailscale(node);
      show(tr('Signed in to Tailscale.'));
      then();
    } on Object catch (e) {
      show(_message(e), error: true);
    }
  }

  /// Signs [node] in with a core of its own, before any traffic depends on it: the browser couldn't
  /// load the sign-in page through a server that isn't connected yet.
  /// With a chain that ends in it as [through], the sign-in takes that chain too.
  Future<void> signInToTailscale(Node node, {Target? through}) => _signIns[node.id] ??=
      _signInToTailscale(node, through ?? Target.node(node.id)).whenComplete(() => unawaited(_signIns.remove(node.id)));

  Future<void> _signInToTailscale(Node node, Target target) async {
    if (!supportsTailscale) throw NxError(tr('Tailscale is unavailable on iOS.'));
    final xray = Platform.isAndroid ? '' : CoreManager.locate();
    if (xray == null) throw NxError(missingCoreMessage);
    final port = (await Net.freePorts(1)).firstOrNull;
    if (port == null) throw NxError('No free local ports');
    final nodes = target.isNode ? [node] : store.nodes;
    final built = XrayConfigBuilder(AppStore()..nodes = nodes..chains = store.chains, tailscaleDir: Paths.tailscaleDir)
        .buildLatencyTest([(target, port)], tun: tunRunning ? _tunContext : null);
    if (built.failures[0] case final failure?) throw NxError(failure);
    final status = TailscaleStatus.file(Paths.tailscaleDir, node);
    if (status.existsSync()) status.deleteSync();
    await LatencyTester.withTestCore(
      config: built.config,
      port: port,
      xrayPath: xray,
      launchThroughHelper: Platform.isMacOS && killSwitchEngaged && helperState.isUsable,
      body: () async {
        // The outbound starts Tailscale with its first connection.
        unawaited(LatencyTester.measure(Uri.http('100.100.100.100'), port, const Duration(seconds: 5)));
        final deadline = DateTime.now().add(const Duration(minutes: 5));
        String? opened;
        while (DateTime.now().isBefore(deadline)) {
          if (store.node(node.id) == null) throw NxError('The selected server no longer exists.');
          final now = TailscaleStatus.read(Paths.tailscaleDir, node);
          if (now.signedIn) return;
          if (now.state == 'error') throw NxError(tr("Tailscale didn't sign in: {0}", [now.message]));
          if (now.state == 'sign-in' && now.url.isNotEmpty && now.url != opened) {
            opened = now.url;
            show(tr('Sign in to Tailscale in your browser.'));
            await launchUrl(Uri.parse(now.url), mode: LaunchMode.externalApplication);
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        throw NxError(tr("Tailscale sign-in didn't finish. If your network needs an admin to approve devices, approve this one and try again."));
      },
    );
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
              proxyPort: isConnected && supportsLocalProxy ? store.settings.inbound.httpPort : null,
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
      s.settings.inbound.mixedPorts.removeWhere((mp) => mp.target.isChain && mp.target.id == id);
      final selected = s.selected;
      if (selected != null && selected.isChain && selected.id == id) {
        final hasUsable = XrayConfigBuilder(s).autoCandidates().isNotEmpty;
        final first = s.nodes.firstOrNull;
        s.selected = hasUsable ? const Target.auto() : (first == null ? null : Target.node(first.id));
      }
    }, aspects: {AppAspect.servers, AppAspect.selection});
  }

  // MARK: Subscriptions

  /// Monotonic revision counter per subscription ID; bumped on edit or delete so older in-flight
  /// refreshes cannot overwrite newer edits or resurrect usage/nodes from a previous URL.
  int _bumpSubscriptionRevision(String id) => _subscriptionRevisions[id] = (_subscriptionRevisions[id] ?? 0) + 1;

  int _subscriptionRevision(String id) => _subscriptionRevisions[id] ?? 0;

  final Map<String, int> _activeRefreshCounts = {};

  /// A blank subscription with the user's default for updating through the proxy.
  ProxySubscription newSubscription() =>
      ProxySubscription()..updateViaProxy = store.settings.subscriptionsViaProxyByDefault;

  void saveSubscription(ProxySubscription subscription) {
    final index = store.subscriptions.indexWhere((s) => s.id == subscription.id);
    if (index < 0) {
      _bumpSubscriptionRevision(subscription.id);
      mutate((s) => s.subscriptions.add(subscription));
      refreshSubscription(subscription.id).then((_) => pickFastest(nodesIn(subscription.id)));
    } else {
      final previous = store.subscriptions[index];
      final urlChanged = previous.url.trim() != subscription.url.trim();
      final filtersChanged = previous.includeFilter != subscription.includeFilter ||
          previous.excludeFilter != subscription.excludeFilter ||
          previous.userAgent != subscription.userAgent;
      if (urlChanged || filtersChanged) {
        _bumpSubscriptionRevision(subscription.id);
        if (urlChanged) {
          // Clear stale usage/error metadata tied to the previous URL; a fresh refresh will populate it.
          subscription.lastError = null;
          subscription.uploadBytes = null;
          subscription.downloadBytes = null;
          subscription.totalBytes = null;
          subscription.expiresAt = null;
          subscription.lastUpdated = null;
        }
      }
      mutate((s) => s.subscriptions[index] = subscription, aspects: {AppAspect.servers, AppAspect.banner});
      if (urlChanged) {
        unawaited(refreshSubscription(subscription.id));
      }
    }
  }

  void deleteSubscription(String id) {
    _bumpSubscriptionRevision(id);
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
    if (sub == null) return;
    final startRev = _subscriptionRevision(id);
    // Avoid overlapping duplicate refreshes for the exact same revision.
    if (refreshing.contains(id) && _inFlightSubRevisions[id] == startRev) return;
    final url = Uri.tryParse(sub.url.trim());
    if (url == null || (url.scheme != 'http' && url.scheme != 'https')) {
      mutate((_) => sub.lastError = tr('Invalid URL'));
      return;
    }
    _inFlightSubRevisions[id] = startRev;
    _activeRefreshCounts[id] = (_activeRefreshCounts[id] ?? 0) + 1;
    refreshing.add(id);
    notifyListeners();
    final userAgent = sub.userAgent.trim().isEmpty ? store.settings.subscriptionUserAgent : sub.userAgent;
    // TUN captures NoXray's own requests too, so there a direct update needs the inbound that goes around it.
    final proxyPort = !isConnected
        ? null
        : sub.updateViaProxy && supportsLocalProxy
            ? store.settings.inbound.httpPort
            : (tunRunning ? _tunDirectPort : null);
    bool isStale() => _subscriptionRevision(id) != startRev || store.subscription(id) == null;
    try {
      final fetch = subscriptionFetchOverride ?? SubscriptionFetcher.fetch;
      final response = await fetch(url, userAgent: userAgent, proxyPort: proxyPort);
      if (isStale()) return; // edited or deleted while this fetch was in flight
      final decoded = SubscriptionDecoder.decode(response.body);
      for (final failure in decoded.failures.take(20)) {
        logs.add('[${sub.name}] skipped: $failure', LogLevel.warning);
      }
      final latest = store.subscription(id);
      if (latest == null || isStale()) return;
      final filtered = SubscriptionDecoder.filter(decoded.nodes, latest.includeFilter, latest.excludeFilter);
      final usage = response.usage;
      if (usage != null) {
        mutate((_) {
          if (isStale()) return;
          latest.uploadBytes = usage.upload;
          latest.downloadBytes = usage.download;
          latest.totalBytes = usage.total;
          latest.expiresAt = usage.expire;
        }, aspects: {AppAspect.servers, AppAspect.banner});
      }
      if (isStale()) return;
      // An expired subscription that returns only notices must not wipe the servers that groups and rules use.
      if (filtered.every(SubscriptionDecoder.isNotice) &&
          (filtered.isEmpty || store.nodes.any((n) => n.subscriptionID == id && !SubscriptionDecoder.isNotice(n)))) {
        _notifyAccountAlertsIfNew(subscriptionId: id);
        throw NxError(decoded.failures.firstOrNull ?? tr('The subscription returned no servers.'));
      }
      String? replaced;
      var servers = <Node>[];
      final brokenChains = <String>[];
      mutate((s) {
        if (isStale()) return;
        final old = s.nodes.where((n) => n.subscriptionID == id).toList();
        final merged = SubscriptionDecoder.reconcile(old, filtered, id);
        final insertAt = s.nodes.indexWhere((n) => n.subscriptionID == id);
        s.nodes.removeWhere((n) => n.subscriptionID == id);
        s.nodes.insertAll(insertAt < 0 || insertAt > s.nodes.length ? s.nodes.length : insertAt, merged);
        final remaining = s.nodes.map((n) => n.id).toSet();
        for (final chain in s.chains) {
          if (chain.isGroup) {
            // Failover groups can safely drop disappeared candidates while others remain.
            chain.hops.removeWhere((hop) => !remaining.contains(hop));
          } else if (chain.hops.any((hop) => !remaining.contains(hop))) {
            // Sequential chains must NOT silently lose a hop (which would shorten a multi-hop route).
            // Keep the missing hop ID so the chain stays marked incomplete and asks for a replacement.
            brokenChains.add(chain.title);
          }
        }
        final selected = s.selected;
        servers = merged.where((n) => !SubscriptionDecoder.isNotice(n)).toList();
        if (selected != null && selected.isNode && !remaining.contains(selected.id)) {
          final gone = old.where((n) => n.id == selected.id).firstOrNull?.displayName;
          final fallback = servers.firstOrNull ?? merged.firstOrNull;
          s.selected = servers.isNotEmpty
              ? const Target.auto()
              : (fallback == null ? null : Target.node(fallback.id));
          logs.add('The selected server disappeared from ${latest.name}; switched to '
              '${nameOf(s.selected)}.', LogLevel.warning);
          if (fallback != null && gone != null) {
            replaced = tr('“{0}” is no longer in {1}. Switched to {2}.', [gone, latest.name, nameOf(s.selected)]);
          }
        } else if (s.selected == null && servers.isNotEmpty) {
          s.selected = const Target.auto();
        }
        latest.lastUpdated = DateTime.now();
        latest.lastError = null;
        final title = response.title;
        if (title != null && (latest.name.isEmpty || latest.name == url.host)) latest.name = title;
        logs.add('Updated ${latest.name}: ${merged.length} servers (${decoded.format}).');
      }, aspects: {AppAspect.servers, AppAspect.selection, AppAspect.banner});
      if (isStale()) return;
      _notifyAccountAlertsIfNew(subscriptionId: id);
      if (brokenChains.isNotEmpty) {
        final msg = tr('Chain “{0}” is missing a server. Edit it to choose a replacement.', [brokenChains.first]);
        logs.add(msg, LogLevel.warning);
        show(msg, error: true);
      } else if (replaced != null) {
        show(replaced!);
        pickFastest(servers);
      }
    } on Object catch (e) {
      if (isStale()) return;
      final message = _message(e);
      mutate((_) => store.subscription(id)?.lastError = message, aspects: {AppAspect.servers});
      logs.add('Updating ${sub.name} failed: $message', LogLevel.error);
    } finally {
      final left = (_activeRefreshCounts[id] ?? 1) - 1;
      if (left <= 0) {
        _activeRefreshCounts.remove(id);
        _inFlightSubRevisions.remove(id);
        refreshing.remove(id);
      } else {
        _activeRefreshCounts[id] = left;
      }
      _notify({AppAspect.servers});
    }
  }

  final Map<String, int> _inFlightSubRevisions = {};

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

  // MARK: Clipboard offer & account alerts

  Future<void> checkClipboard() async {
    if (Platform.isIOS || !ready) return;
    final String text;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      text = data?.text?.trim() ?? '';
    } on Object {
      return;
    }
    if (text.isEmpty || _ignoredClipboard.contains(text)) {
      if (clipboardOffer != null && text.isEmpty) {
        clipboardOffer = null;
        _notify({AppAspect.banner});
      }
      return;
    }
    final offer = detectImportableClipboard(text, store);
    if (offer == null) {
      if (clipboardOffer != null) {
        clipboardOffer = null;
        _notify({AppAspect.banner});
      }
      return;
    }
    if (clipboardOffer?.rawText == offer.rawText) return;
    clipboardOffer = offer;
    _notify({AppAspect.banner});
  }

  void dismissClipboardOffer() {
    final offer = clipboardOffer;
    if (offer == null) return;
    _ignoredClipboard.add(offer.rawText);
    clipboardOffer = null;
    _notify({AppAspect.banner});
  }

  Future<void> acceptClipboardOffer({bool autoConnect = true}) async {
    final offer = clipboardOffer;
    if (offer == null) return;
    dismissClipboardOffer();
    if (offer.isSubscription) {
      final sub = newSubscription()
        ..url = offer.rawText
        ..name = offer.title;
      mutate((s) => s.subscriptions.add(sub), aspects: {AppAspect.servers});
      await refreshSubscription(sub.id);
      if (store.selected == null && XrayConfigBuilder(store).autoCandidates().isNotEmpty) {
        select(const Target.auto());
      }
    } else {
      _importAndShow(offer.rawText);
    }
    if (autoConnect && !isOn && store.selected != null) await connect();
  }

  List<AccountAlert> get accountAlerts =>
      computeAccountAlerts(store.subscriptions).where((a) => !_dismissedAlertKeys.contains(a.key)).toList();

  void dismissAccountAlert(AccountAlert alert) {
    _dismissedAlertKeys.add(alert.key);
    _notify({AppAspect.banner});
  }

  void _notifyAccountAlertsIfNew({String? subscriptionId}) {
    final alerts = accountAlerts.where((a) => subscriptionId == null || a.subscriptionId == subscriptionId);
    for (final alert in alerts) {
      if (_notifiedAlertKeys.contains(alert.key)) continue;
      _notifiedAlertKeys.add(alert.key);
      show(alert.message, error: alert.urgent, actionLabel: tr('Renew'), onAction: openRenewBot);
      break;
    }
  }

  void openRenewBot() => launchUrl(renewBotUrl, mode: LaunchMode.externalApplication);

  // MARK: Leak test

  LeakReport? leakReport;
  String? leakError;
  bool leakTesting = false;

  Future<void> runLeakTest() async {
    if (leakTesting) return;
    leakTesting = true;
    leakError = null;
    _notify({AppAspect.leakTest});
    try {
      // With TUN the app's own traffic is captured like everything else, so it goes direct. Android's
      // VPN leaves NoXray out (or Xray's own connections would loop), so there it takes the HTTP inbound.
      final tunActive = tunRunning && perApps.isEmpty;
      final useProxyPort = isConnected && !tunActive && supportsLocalProxy;
      leakReport = await LeakReport.run(
        proxyPort: useProxyPort ? store.settings.inbound.httpPort : null,
        viaNoXray: isConnected,
        tunMode: isConnected && (tunActive || usesVpn),
      );
    } on Object catch (e) {
      leakError = tr('The leak test could not finish: {0}', [e]);
      logs.add('Leak test: $e', LogLevel.warning);
    } finally {
      leakTesting = false;
      _notify({AppAspect.leakTest});
    }
  }

  // MARK: Latency

  /// [rounds] > 1 is "spam ping": that many requests per target within a second, showing their median.
  /// [timeout] overrides the per-request timeout from the settings.
  Future<void> testLatency(List<Target> targets, {int rounds = 1, Duration? timeout}) async {
    if (!supportsDelayTests) {
      show(tr('Delay tests are unavailable on iOS.'), error: true);
      return;
    }
    // A Tailscale device can't run in a test core while the main one may be running it.
    final pending = targets
        .where((t) => !testing.contains(t.id) && store.tailscaleIn(t) == null)
        .toList();
    if (targets.length == 1 && store.tailscaleIn(targets.single) != null) {
      show(tr("Tailscale servers don't have a delay test."));
    }
    if (pending.isEmpty) return;
    // Android runs the test core inside the app (MobileVpn.startTest).
    final xray = Platform.isAndroid ? '' : CoreManager.locate();
    if (xray == null) {
      show(missingCoreMessage, error: true);
      return;
    }
    testing.addAll(pending.map((t) => t.id));
    _notify({AppAspect.latencies});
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
      results.forEach((id, res) {
        final hist = latencyHistory.putIfAbsent(id, () => []);
        hist.add(res.milliseconds);
        if (hist.length > 8) hist.removeRange(0, hist.length - 8);
      });
    } on Object catch (e) {
      show(_message(e), error: true);
    } finally {
      // Otherwise these rows would spin forever and never be tested again.
      testing.removeAll(pending.map((t) => t.id));
      _notify({AppAspect.latencies});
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
    if (!supportsDelayTests) return;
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
      show(tr("The kill switch isn't available on this platform yet."), error: true);
      return;
    } else if (enabled && Platform.isWindows && !_tunWanted) {
      show(tr('On Windows the kill switch works in TUN mode. Switch to TUN mode first.'), error: true);
      return;
    }
    mutate((s) => s.settings.killSwitch.enabled = enabled, aspects: {AppAspect.settings, AppAspect.status});
    if (!isOn && !enabled && killSwitchEngaged) {
      // After a crash the system proxy still points at the dead core: give everything back, not just pf.
      await _teardown(keepKillSwitch: false);
      if (status == ConnStatus.failed && !killSwitchEngaged) _set(ConnStatus.disconnected);
    }
  }

  /// Lockdown is what keeps a disconnected kill switch blocking, so turning it off then releases it.
  Future<void> setKeepOnDisconnect(bool keep) async {
    mutate((s) => s.settings.killSwitch.keepOnDisconnect = keep, aspects: {AppAspect.settings, AppAspect.status});
    if (!keep && status == ConnStatus.disconnected && killSwitchEngaged) await _teardown(keepKillSwitch: false);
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
    mutate((s) => s.settings.captureMode = mode, aspects: {AppAspect.settings, AppAspect.status});
  }

  /// Adds an app to per-app mode, picked with the system's dialog.
  Future<void> addPerApp() async {
    final app = await pickApp();
    if (app == null || store.settings.tun.apps.contains(app)) return;
    mutate((s) => s.settings.tun.apps = [...s.settings.tun.apps, app], aspects: {AppAspect.settings});
  }

  void removePerApp(String app) =>
      mutate((s) => s.settings.tun.apps = s.settings.tun.apps.where((a) => a != app).toList(), aspects: {AppAspect.settings});

  void setMode(RoutingMode mode) => mutate((s) => s.routing.mode = mode, aspects: {AppAspect.routing});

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
      final used = store.settings.inbound.listeningPorts.toSet();
      var fallbackPort = _tunPort ?? (used.reduce((a, b) => a > b ? a : b) % 65535) + 1;
      if (_tunPort == null) {
        while (used.contains(fallbackPort)) {
          fallbackPort = (fallbackPort % 65535) + 1;
        }
      }
      context = TunContext(
        inboundPort: fallbackPort,
        bindInterface: Platform.isMacOS ? await NetworkInfo.primaryInterface() ?? 'en0' : null,
        bootstrapDNS: await _currentBootstrapDNS(),
        interfaceAddress: store.settings.tun.interfaceAddress,
        dnsAddress: store.settings.tun.dnsAddress,
      );
    }
    try {
      if (usesVpn) return prettyJson(_vpnConfig(target));
      return prettyJson(XrayConfigBuilder(store, assets: _assets(), tailscaleDir: Paths.tailscaleDir)
          .buildMain(target, metricsPort: _metricsPort ?? 0, tun: context));
    } on Object catch (e) {
      return '// ${_message(e)}';
    }
  }

  // MARK: Banners

  void show(String message, {bool error = false, String? actionLabel, VoidCallback? onAction}) {
    banner = NxBanner(message, error, actionLabel: actionLabel, onAction: onAction);
    _bannerTimer?.cancel();
    _bannerTimer = Timer(Duration(seconds: actionLabel != null ? 8 : 5), () {
      banner = null;
      _notify({AppAspect.banner});
    });
    _notify({AppAspect.banner});
  }

  void dismissBanner() {
    banner = null;
    _notify({AppAspect.banner});
  }

  // MARK: Quit

  /// Quitting gives the network back: system proxy, TUN, kill switch (even in lockdown mode) and the core
  /// all go. Never throws and never hangs, so ⌘Q, the tray's Quit and log-out always exit.
  Future<void> prepareForQuit() async {
    try {
      await LatencyTester.shutdown().timeout(const Duration(seconds: 2));
    } on Object {
      // ignore
    }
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
    unawaited(LatencyTester.shutdown());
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
