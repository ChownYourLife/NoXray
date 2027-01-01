import 'dart:convert';
import 'dart:io' show InternetAddress;

import 'custom_config.dart';
import 'geo_index.dart';
import 'models.dart';
import 'share_link.dart';
import 'subscription.dart';
import 'tailscale.dart';
import 'util.dart';

class ConfigBuildError extends NxError {
  ConfigBuildError(super.message);
}

/// What the builder needs to know while desktop TUN mode is on.
///
/// The elevated Xray owns the adapter and forwards flows to [inboundPort].
/// The user's Xray routes them and answers the system resolver's DNS queries.
class TunContext {
  const TunContext({
    required this.inboundPort,
    required this.bindInterface,
    required this.bootstrapDNS,
    this.directPort,
    this.interfaceAddress = TunSettings.defaultInterfaceAddress,
    this.dnsAddress = TunSettings.defaultDNSAddress,
  });

  /// Local SOCKS port the TUN frontend forwards to.
  final int inboundPort;

  /// Local HTTP port for NoXray's own requests that must go around the TUN, which captures the app too.
  final int? directPort;

  /// Physical interface (e.g. "en0") Xray binds its connections to, so they bypass the TUN. Null on Windows and Linux,
  /// where the TUN side recognizes NoXray's Xray by its file and sends its connections out directly.
  final String? bindInterface;

  /// Plain DNS servers of the physical network, used to look up server addresses.
  final List<String> bootstrapDNS;

  /// IPv4 address and prefix assigned to the virtual interface.
  final String interfaceAddress;

  /// IPv4 address used by the system resolver inside the TUN.
  final String dnsAddress;

  static bool isValidIPv4Address(String value) => TunSettings.isValidIPv4Address(value);

  static bool isValidInterfaceAddress(String value) => TunSettings.isValidInterfaceAddress(value);

  // Xray treats IPv4-mapped IPv6 addresses as IPv4, including the tunnel's own DNS.
  static InternetAddress? _ip(String host) {
    final bytes = InternetAddress.tryParse(host.trimChars('[]'))?.rawAddress;
    if (bytes == null) return null;
    if (bytes.length == 16 && bytes[10] == 255 && bytes[11] == 255 && bytes.take(10).every((b) => b == 0)) {
      return InternetAddress.fromRawAddress(bytes.sublist(12));
    }
    return InternetAddress.fromRawAddress(bytes);
  }

  /// The TUN itself and local resolver stubs can forward straight back into Xray.
  static List<String> usableDNS(Iterable<String> values,
      {String? tunnelDNSAddress, String? tunnelInterfaceAddress}) => values
      .map((s) => s.trim())
      .where((s) => !s.contains('%'))
      .map(_ip)
      .whereType<InternetAddress>()
      .where((ip) => !ip.isLoopback && !(ip.isLinkLocal && ip.address.contains(':')) && !ip.isMulticast && ip.rawAddress.any((b) => b != 0))
      .map((ip) => ip.address)
      .where((s) => s != (tunnelDNSAddress ?? defaultDNSAddress) &&
          s != (tunnelInterfaceAddress ?? defaultInterfaceAddress).split('/').first)
      .toSet()
      .toList();

  static const defaultInterfaceAddress = TunSettings.defaultInterfaceAddress;
  static const defaultDNSAddress = TunSettings.defaultDNSAddress;
}

/// Generates Xray-core JSON configs from NoXray's model. Field names work with current cores
/// (v26.x) and stay readable by older ones.
class XrayConfigBuilder {
  XrayConfigBuilder(this.store, {this.assets, this.tailscaleDir}) {
    for (final node in store.nodes) {
      _nodes.putIfAbsent(node.id, () => node);
    }
    for (final chain in store.chains) {
      _chains.putIfAbsent(chain.id, () => chain);
    }
  }

  static const proxyTag = 'proxy';
  static const directTag = 'direct';
  static const blockTag = 'block';
  static const dnsTag = 'dns-out';
  static const dnsRemoteTag = 'dns-remote';
  static const dnsDirectTag = 'dns-direct';
  static const dnsTailnetTag = 'dns-tailnet';
  static const socksInboundTag = 'socks-in';
  static const httpInboundTag = 'http-in';
  static const tunInboundTag = 'tun-in';
  static const packetTunnelMtu = 1500;
  static const directInboundTag = 'direct-in';
  static const _fallbackTag = 'proxy~fallback';

  /// The address the system resolver is pointed at in TUN mode (inside the TUN's 198.18.0.0/30).
  static const tunDNSAddress = TunContext.defaultDNSAddress;

  final AppStore store;
  final GeoAssetIndex? assets;

  /// Where Tailscale servers keep their identities. Null when the config is only checked, not run.
  final String? tailscaleDir;

  /// Non-fatal problems found during the last build (shown in the log).
  final List<String> warnings = [];

  final Map<String, Node> _nodes = {};
  final Map<String, ProxyChain> _chains = {};

  /// Balancers for the groups built so far in this build, added to the routing by [_withBalancers].
  final List<({String tag, List<String> members, String strategy})> _balancers = [];
  TunContext? _tun;
  bool _vpn = false;

  /// The outbound that leads to the user's Tailscale devices, if there is one.
  String? _tailnetTag;

  /// Android: the folder for the Unix sockets that replace the local HTTP and metrics ports.
  String? _socketDir;

  static const metricsInboundTag = 'metrics-in';

  AppSettings get _settings => store.settings;
  RoutingSettings get _routing => store.routing;
  String get _tunDNSAddress => _tun?.dnsAddress ?? tunDNSAddress;

  // Desktop per-app TUN shares DNS with apps that never reach Xray to undo a fake IP.
  bool get _forwardDNS => _settings.dns.forwardToProxy && _routing.mode != RoutingMode.direct &&
      (_tun == null || _settings.tun.enabled || _settings.tun.apps.isEmpty);
  bool get _fakeDNS => _forwardDNS && (_tun != null || _vpn);

  void _warn(String message) {
    if (!warnings.contains(message)) warnings.add(message);
  }

  static bool _validPort(int port) => port >= 1 && port <= 65535;

  /// A fresh `Map<String, dynamic>` with the entries of [value]; callers store it back. (Copying
  /// avoids writing into maps whose inferred value type is narrower, e.g. `Map<String, String>`.)
  static Json _obj(Object? value) => value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};

  // MARK: Entry points

  /// The config used while connected. Pass [tun] for desktop TUN, [vpn] for Android's VPN or
  /// [packetTunnel] for iOS, where the extension receives packets without any local proxy.
  /// [socketDir] (with [vpn]): the local HTTP proxy and the metrics listen on Unix sockets there,
  /// private to NoXray, so other apps can't find them by scanning 127.0.0.1's ports.
  Json buildMain(
    Target target, {
    int? metricsPort,
    int? apiPort,
    String proxyOutboundTag = proxyTag,
    TunContext? tun,
    bool vpn = false,
    bool packetTunnel = false,
    String? socketDir,
  }) {
    warnings.clear();
    _balancers.clear();
    _tun = tun;
    _vpn = vpn || packetTunnel;
    _socketDir = vpn && !packetTunnel ? socketDir : null;
    try {
      final inbound = _settings.inbound;
      final enabledMixed = _vpn ? const <MixedPort>[] : inbound.mixedPorts.where((p) => p.enabled).toList();
      final seenPorts = <int>{inbound.socksPort};
      if (!packetTunnel && !seenPorts.add(inbound.httpPort)) {
        throw ConfigBuildError('The SOCKS and HTTP ports must be different.');
      }
      if (!packetTunnel && (!_validPort(inbound.socksPort) || !_validPort(inbound.httpPort))) {
        throw ConfigBuildError('Local ports must be between 1 and 65535.');
      }
      for (final mp in enabledMixed) {
        if (!_validPort(mp.port)) {
          throw ConfigBuildError('Local ports must be between 1 and 65535.');
        }
        if (!seenPorts.add(mp.port)) {
          throw ConfigBuildError('Port ${mp.port} is used more than once in Local proxy.');
        }
      }
      if (tun != null) {
        if (!TunContext.isValidInterfaceAddress(tun.interfaceAddress) ||
            !TunContext.isValidIPv4Address(tun.dnsAddress) ||
            tun.interfaceAddress.split('/').first == tun.dnsAddress) {
          throw ConfigBuildError('TUN interface and DNS addresses must be valid, different IPv4 addresses.');
        }
        if (!_validPort(tun.inboundPort) || seenPorts.contains(tun.inboundPort) || seenPorts.contains(tun.directPort)) {
          throw ConfigBuildError('The TUN forwarding port clashes with the local proxy ports.');
        }
        if (tun.bindInterface?.trim().isEmpty ?? false) {
          throw ConfigBuildError('TUN mode needs the name of the physical network interface.');
        }
        if (_routing.mode == RoutingMode.rule && _routing.rules.any((r) => r.enabled && r.processes.isNotEmpty)) {
          _warn('App (process) rules don\'t match traffic captured by TUN: it reaches Xray from the TUN '
              'interface, not from the app.');
        }
      }

      final mode = _routing.mode;
      _running.clear();
      final outbounds = <Json>[..._signedInOutbounds(target, proxyOutboundTag)];
      final retryByIP = !_forwardDNS && mode == RoutingMode.rule && _routing.domainStrategy == 'IPIfNonMatch';
      final needsFallback = retryByIP && (apiPort != null || outbounds.first['tag'] != proxyOutboundTag);
      if (needsFallback) {
        outbounds.insert(0, {
          'tag': _fallbackTag,
          'protocol': 'loopback',
          'settings': {'inboundTag': _fallbackTag},
        });
      }
      final targetTags = <Target, String>{target: proxyOutboundTag};

      // Outbounds for rules that send traffic through a specific server or chain.
      final ruleTags = <RuleOutbound, String>{};
      if (mode == RoutingMode.rule) {
        for (final rule in _routing.rules.where((r) => r.enabled)) {
          if (ruleTags.containsKey(rule.outbound)) continue;
          final Target ruleTarget;
          if (rule.outbound.kind == RuleOutboundKind.node) {
            ruleTarget = Target.node(rule.outbound.id!);
          } else if (rule.outbound.kind == RuleOutboundKind.chain) {
            ruleTarget = Target.chain(rule.outbound.id!);
          } else {
            continue;
          }
          final existing = targetTags[ruleTarget];
          if (existing != null) {
            ruleTags[rule.outbound] = existing;
            continue;
          }
          final tag = 'rule-${_shortId(ruleTarget.id)}';
          try {
            outbounds.addAll(_signedInOutbounds(ruleTarget, tag));
            targetTags[ruleTarget] = tag;
            ruleTags[rule.outbound] = tag;
          } on NxError catch (e) {
            _warn('Rule “${rule.name}”: ${e.message} The rule was skipped.');
          }
        }
      }

      // Outbounds for extra mixed ports pinned to specific servers, chains, or groups.
      final activeMixed = <(MixedPort, String, String)>[];
      for (final mp in enabledMixed) {
        if (mp.target.id.isEmpty) {
          _warn('Port ${mp.port}: No server selected. The port was skipped.');
          continue;
        }
        var outTag = targetTags[mp.target];
        if (outTag == null) {
          final tag = 'port-${_shortId(mp.target.id)}';
          try {
            outbounds.addAll(_signedInOutbounds(mp.target, tag));
            targetTags[mp.target] = tag;
            outTag = tag;
          } on NxError catch (e) {
            _warn('Port ${mp.port}: ${e.message} The port was skipped.');
            continue;
          }
        }
        activeMixed.add((mp, 'mixed-${mp.port}', outTag));
      }
      _preconnect(outbounds);

      // The user's Tailscale devices stay reachable whichever server is selected.
      _tailnetTag = null;
      if (!packetTunnel && mode != RoutingMode.direct && tailscaleDir != null) {
        final running = outbounds.where((o) => o['protocol'] == 'tailscale').firstOrNull;
        if (running != null) {
          _tailnetTag = '${running['tag']}';
        } else if (store.nodes.where(_isSignedIn).firstOrNull case final device?) {
          // A chain that ends in the device is how the user wants it reached, so never go around it.
          final chain = store.chains.where((c) => c.hops.length > 1 && store.tailscaleIn(Target.chain(c.id)) == device).firstOrNull;
          try {
            outbounds.addAll(_targetOutbounds(chain == null ? Target.node(device.id) : Target.chain(chain.id), 'tailnet'));
            _tailnetTag = 'tailnet';
          } on ConfigBuildError catch (e) {
            _warn('${e.message} Your Tailscale devices can\'t be reached.');
          }
        }
      }
      outbounds.add(_directOutbound());
      outbounds.add(_blockOutbound());
      if (tun != null || _vpn) outbounds.add({'tag': dnsTag, 'protocol': 'dns', 'settings': <String, dynamic>{}});
      final config = _applyTemplate(_withBalancers({
        'log': _logObject(),
        if (!packetTunnel) 'stats': <String, dynamic>{},
        if (!packetTunnel && apiPort != null)
          'api': {
            'tag': 'api',
            'listen': '127.0.0.1:$apiPort',
            'services': ['HandlerService', 'RoutingService'],
          },
        if (_socketDir != null)
          'metrics': {'tag': 'metrics'}
        else if (!packetTunnel && metricsPort != null)
          'metrics': {'tag': 'metrics', 'listen': '127.0.0.1:$metricsPort'},
        if (!packetTunnel)
          'policy': {
            'system': {
              'statsInboundUplink': true,
              'statsInboundDownlink': true,
              'statsOutboundUplink': true,
              'statsOutboundDownlink': true,
            },
          },
        'dns': _dnsObject(mode),
        'inbounds': _inbounds(activeMixed, packetTunnel: packetTunnel),
        'outbounds': outbounds,
        'routing': _routingObject(mode, ruleTags, activeMixed,
            proxyOutboundTag: proxyOutboundTag, retryByIP: retryByIP, needsFallback: needsFallback),
      }));
      // Apply forwarding after templates. Neither routing nor custom proxy outbounds
      // should resolve the destination before handing its name to the upstream.
      final all = (config['outbounds'] as List).whereType<Json>();
      if (packetTunnel) {
        if ((config['inbounds'] as List).length != 1 || config.containsKey('api') || config.containsKey('metrics')) {
          throw ConfigBuildError('The iOS packet tunnel does not support extra listeners.');
        }
        if (all.any((outbound) => outbound['protocol'] == 'tailscale')) {
          throw ConfigBuildError('Tailscale is unavailable on iOS.');
        }
      }
      if (_forwardDNS) {
        config['routing']['domainStrategy'] = 'AsIs';
        for (final outbound in all) {
          if (!CustomConfig.nonProxyProtocols.contains(outbound['protocol'])) outbound.remove('targetStrategy');
        }
      }
      if (_fakeDNS) {
        // The core's default pool overlaps the adapter and its DNS at 198.18.0.2.
        config['fakeDns'] = [
          {'ipPool': '198.19.0.0/16', 'poolSize': 32768},
          {'ipPool': 'fd00:198:19::/64', 'poolSize': 32768},
        ];
      }
      if (tun != null) {
        _prepareTunOutbounds(all, tun);
        _bootstrapTunDNS(config, all);
      }
      return config;
    } finally {
      _tun = null;
      _vpn = false;
      _tailnetTag = null;
      _socketDir = null;
    }
  }

  /// A throw-away config with one local HTTP inbound per target, for real-delay tests. Returns
  /// the config and, per input index, an error for targets that couldn't be built. While TUN
  /// mode is on, pass [tun] so the test connects around the TUN, not through it.
  ({Json config, Map<int, String> failures}) buildLatencyTest(List<(Target, int)> items, {TunContext? tun}) {
    warnings.clear();
    _balancers.clear();
    _tun = tun;
    try {
      final inbounds = <Json>[];
      final outbounds = <Json>[];
      final rules = <Json>[];
      final failures = <int, String>{};
      for (var index = 0; index < items.length; index++) {
        final (target, port) = items[index];
        final tag = 't$index';
        try {
          outbounds.addAll(_targetOutbounds(target, tag));
          inbounds.add({
            'tag': 'in$index',
            'listen': '127.0.0.1',
            'port': port,
            'protocol': 'http',
            'settings': <String, dynamic>{},
          });
          rules.add({
            'type': 'field',
            'inboundTag': ['in$index'],
            'outboundTag': tag,
          });
        } on NxError catch (e) {
          failures[index] = e.message;
        }
      }
      outbounds.add(_directOutbound());
      outbounds.add(_blockOutbound());
      final root = <String, dynamic>{
        'log': {'loglevel': 'error'}
      };
      if (tun != null) {
        // Server names are looked up with the network's own DNS, sent around the TUN.
        _prepareTunOutbounds(outbounds, tun);
        final bootstrap = _bootstrapDnsServers();
        root['dns'] = {'servers': bootstrap, 'queryStrategy': _settings.dns.queryStrategy};
        rules.insert(0, {'type': 'field', 'ip': bootstrap, 'port': '53', 'outboundTag': directTag});
      }
      root['inbounds'] = inbounds;
      root['outbounds'] = outbounds;
      root['routing'] = {'domainStrategy': 'AsIs', 'rules': rules};
      return (config: _withBalancers(root), failures: failures);
    } finally {
      _tun = null;
    }
  }

  /// Base config for a long-lived desktop latency-test core with [ports] HTTP inbounds and an API server.
  Json buildPersistentTestBase(List<int> ports, {required int apiPort, TunContext? tun}) {
    _balancers.clear();
    _tun = tun;
    try {
      final outbounds = <Json>[_directOutbound(), _blockOutbound()];
      if (tun != null) _prepareTunOutbounds(outbounds, tun);
      final rules = <Json>[];
      final root = <String, dynamic>{
        'log': {'loglevel': 'error'},
        'api': {
          'tag': 'api',
          'listen': '127.0.0.1:$apiPort',
          'services': ['HandlerService', 'RoutingService'],
        },
        'inbounds': [
          for (var i = 0; i < ports.length; i++)
            {
              'tag': 'in$i',
              'listen': '127.0.0.1',
              'port': ports[i],
              'protocol': 'http',
              'settings': <String, dynamic>{},
            },
        ],
        'outbounds': outbounds,
      };
      if (tun != null) {
        final bootstrap = _bootstrapDnsServers();
        root['dns'] = {'servers': bootstrap, 'queryStrategy': _settings.dns.queryStrategy};
        rules.add({'type': 'field', 'ip': bootstrap, 'port': '53', 'outboundTag': directTag});
      }
      root['routing'] = {'domainStrategy': 'AsIs', 'rules': rules};
      return root;
    } finally {
      _tun = null;
    }
  }

  /// Builds outbounds and routing rules to add to the persistent test core for [slotItems] (`(target, slotIndex)`).
  ({List<Json> outbounds, List<Json> rules, List<String> tags, Map<int, String> failures}) buildPersistentTestBatch(
    List<(Target, int)> slotItems, {
    required String prefix,
    TunContext? tun,
  }) {
    _balancers.clear();
    _tun = tun;
    try {
      final outbounds = <Json>[];
      final rules = <Json>[];
      final tags = <String>[];
      final failures = <int, String>{};
      if (tun != null) {
        final bootstrap = _bootstrapDnsServers();
        rules.add({'type': 'field', 'ip': bootstrap, 'port': '53', 'outboundTag': directTag});
      }
      for (var index = 0; index < slotItems.length; index++) {
        final (target, slot) = slotItems[index];
        final isBalancer = target.isAuto || (target.isChain && (_chains[target.id]?.isGroup ?? false));
        if (isBalancer) {
          failures[index] = 'Requires balancer';
          continue;
        }
        final tag = '${prefix}_$slot';
        try {
          final built = _targetOutbounds(target, tag);
          if (tun != null) _prepareTunOutbounds(built, tun);
          outbounds.addAll(built);
          for (final o in built) {
            final t = o['tag'];
            if (t is String && t.isNotEmpty) tags.add(t);
          }
          rules.add({'type': 'field', 'inboundTag': ['in$slot'], 'outboundTag': tag});
        } on NxError catch (e) {
          failures[index] = e.message;
        }
      }
      return (outbounds: outbounds, rules: rules, tags: tags, failures: failures);
    } finally {
      _tun = null;
    }
  }

  // MARK: Targets (servers and chains)

  /// Maximum number of servers included in the Auto (leastPing) balancer to bound probe load.
  static const autoCandidateLimit = 32;

  /// All servers eligible for Auto across all subscriptions and manual entries (uncapped).
  List<Node> eligibleAutoNodes() => store.nodes
      .where((n) => n.proto != ProxyProtocol.tailscale && !SubscriptionDecoder.isNotice(n) && n.unsupportedReason == null)
      .toList();

  /// Servers loaded into the Auto (leastPing) balancer, capped at [autoCandidateLimit] (32).
  List<Node> autoCandidates() => eligibleAutoNodes().take(autoCandidateLimit).toList();

  bool _isSignedIn(Node node) =>
      node.proto == ProxyProtocol.tailscale && TailscaleStatus.read(tailscaleDir!, node).signedIn;

  /// [_targetOutbounds] for a config that carries traffic: a Tailscale server has to be signed in
  /// first, as the browser couldn't load the sign-in page through it.
  List<Json> _signedInOutbounds(Target target, String tag) {
    final device = store.tailscaleIn(target);
    if (tailscaleDir != null && device != null) {
      if (!_isSignedIn(device)) throw ConfigBuildError('“${device.displayName}”: sign in to Tailscale first.');
      if (_running.contains(device.id)) {
        throw ConfigBuildError('“${device.displayName}” can\'t run twice, by itself and in a chain or in two chains.');
      }
    }
    final outbounds = _targetOutbounds(target, tag);
    if (device != null) _running.add(device.id);
    return outbounds;
  }

  /// The Tailscale devices in the config so far.
  final Set<String> _running = {};

  List<Json> _targetOutbounds(Target target, String tag) {
    if (target.isAuto) {
      final usable = autoCandidates();
      if (usable.isEmpty) throw ConfigBuildError('No usable servers available.');
      if (usable.length == 1) return _nodeOutbounds(usable.single, tag, null, true, true);
      final members = [for (var i = 0; i < usable.length; i++) '$tag.m$i'];
      _balancers.add((tag: tag, members: members, strategy: 'leastPing'));
      return [for (var i = 0; i < usable.length; i++) ..._nodeOutbounds(usable[i], members[i], null, true, true)];
    }
    if (target.isNode) {
      final node = _nodes[target.id];
      if (node == null) throw ConfigBuildError('The selected server no longer exists.');
      return _nodeOutbounds(node, tag, null, true, true);
    }
    final chain = _chains[target.id];
    if (chain == null) throw ConfigBuildError('The selected chain no longer exists.');
    if (chain.hops.isEmpty) throw ConfigBuildError('Chain “${chain.name}” has no servers.');
    final hops = chain.hops.map((id) => _nodes[id]).whereType<Node>().toList();
    if (hops.take(chain.isGroup ? hops.length : hops.length - 1).any((n) => n.proto == ProxyProtocol.tailscale)) {
      throw ConfigBuildError(chain.isGroup
          ? '“${chain.name}”: Tailscale can\'t be part of a group.'
          : '“${chain.name}”: Tailscale can only be the last server of a chain.');
    }
    if (chain.isGroup) {
      // Deleted members are left out; the group works while one remains.
      if (hops.isEmpty) throw ConfigBuildError('Group “${chain.name}” has no servers left.');
      final members = [for (var i = 0; i < hops.length; i++) '$tag.m$i'];
      _balancers.add((tag: tag, members: members, strategy: chain.strategy));
      return [for (var i = 0; i < hops.length; i++) ..._nodeOutbounds(hops[i], members[i], null, true, true)];
    }
    if (hops.length != chain.hops.length) {
      throw ConfigBuildError('Chain “${chain.name}” uses a server that was deleted.');
    }
    final result = <Json>[];
    String? previousTag;
    for (var index = 0; index < hops.length; index++) {
      final isExit = index == hops.length - 1;
      final hopTag = isExit ? tag : '$tag-hop${index + 1}';
      result.addAll(_nodeOutbounds(hops[index], hopTag, previousTag, index == 0, isExit));
      previousTag = hopTag;
    }
    return result;
  }

  /// Merges Settings › Core › Config template into [config]: its inbounds and outbounds come after
  /// NoXray's. Its rules precede user routing but follow TUN DNS handling, and
  /// everything else merges key by key with the template winning (lists are replaced).
  Json _applyTemplate(Json config) {
    final text = _settings.configTemplate.trim();
    if (text.isEmpty) return config;
    final Object? template;
    try {
      template = jsonDecode(text);
    } on FormatException catch (e) {
      throw ConfigBuildError('The config template isn\'t valid JSON: ${e.message}.');
    }
    if (template is! Map) throw ConfigBuildError('The config template must be a JSON object.');
    Json merge(Json base, Map<dynamic, dynamic> over) {
      final result = Json.of(base);
      over.forEach((key, value) {
        final k = '$key';
        final current = result[k];
        result[k] = current is Map && value is Map ? merge(_obj(current), value) : value;
      });
      return result;
    }

    final over = Map<String, dynamic>.from(template);
    if (_fakeDNS && over.containsKey('dns')) {
      final dns = over['dns'];
      if (dns is! Map || dns.containsKey('servers') || dns.containsKey('script') || dns['enableParallelQuery'] == true) {
        throw ConfigBuildError('Forward DNS to proxy requires NoXray to manage DNS servers. Remove the DNS override in the config template.');
      }
    }
    List<dynamic> list(Object? v) => v is List ? v : const [];
    final inbounds = [...list(config['inbounds']), ...list(over.remove('inbounds'))];
    final outbounds = [...list(config['outbounds']), ...list(over.remove('outbounds'))];
    final routingOver = _obj(over.remove('routing'));
    final routing = _obj(config['routing']);
    final rules = [...list(routing['rules'])];
    final first = _tun == null && !_vpn ? 0 : rules.takeWhile((r) => r['inboundTag'] != null).length;
    rules.insertAll(first, list(routingOver.remove('rules')));
    routing['rules'] = rules;
    if (routingOver['balancers'] is List) {
      routing['balancers'] = [...list(routing['balancers']), ...list(routingOver.remove('balancers'))];
    }
    final result = merge(config, over)
      ..['inbounds'] = inbounds
      ..['outbounds'] = outbounds
      ..['routing'] = merge(routing, routingOver);
    return result;
  }

  /// Points routes at the groups' balancers instead of outbounds, and adds the health checks
  /// that pick their servers: the burst observatory for leastLoad, the observatory for the rest.
  Json _withBalancers(Json root) {
    if (_balancers.isEmpty) return root;
    final tags = {for (final b in _balancers) b.tag};
    final routing = _obj(root['routing']);
    routing['rules'] = [
      for (final rule in (routing['rules'] as List).cast<Json>())
        tags.contains(rule['outboundTag'])
            ? ({...rule}
              ..remove('outboundTag')
              ..['balancerTag'] = rule['outboundTag'])
            : rule,
    ];
    routing['balancers'] = [
      for (final b in _balancers)
        {
          'tag': b.tag,
          'selector': b.members,
          'strategy': {'type': b.strategy},
          'fallbackTag': b.members.first,
        },
    ];
    root['routing'] = routing;
    final url = _settings.latencyTestURL;
    final burst = [for (final b in _balancers) if (b.strategy == 'leastLoad') ...b.members];
    final plain = [for (final b in _balancers) if (b.strategy != 'leastLoad') ...b.members];
    if (plain.isNotEmpty) {
      root['observatory'] = {'subjectSelector': plain, 'probeURL': url, 'probeInterval': '1m', 'enableConcurrency': true};
    }
    if (burst.isNotEmpty) {
      root['burstObservatory'] = {
        'subjectSelector': burst,
        'pingConfig': {'destination': url, 'interval': '1m', 'sampling': 3, 'timeout': '${_settings.latencyTimeout}s'},
      };
    }
    return root;
  }

  /// Keeps eight REALITY connections ready, so a request doesn't wait for the handshakes. Members of
  /// a group are left out: each server in it would hold eight idle connections.
  void _preconnect(List<Json> outbounds) {
    final members = {for (final b in _balancers) ...b.members};
    for (final outbound in outbounds) {
      final stream = _obj(outbound['streamSettings']);
      if ('${outbound['protocol']}'.toLowerCase() != 'vless' || members.contains(outbound['tag'])) continue;
      if ('${stream['security']}'.toLowerCase() != 'reality') continue;
      if (TransportSettings.normalize('${stream['network'] ?? 'tcp'}') != 'tcp') continue;
      outbound['settings'] = <String, dynamic>{'testpre': 8, ..._obj(outbound['settings'])};
    }
  }

  List<Json> _nodeOutbounds(Node node, String tag, String? dialerProxy, bool isEntry, bool isExit) {
    final reason = node.unsupportedReason;
    if (reason != null) throw ConfigBuildError('“${node.displayName}”: $reason');
    if (node.proto == ProxyProtocol.custom) {
      try {
        return CustomConfig.buildOutbounds(node.customJSON, tag, dialerProxy);
      } on NxError catch (e) {
        throw ConfigBuildError('“${node.displayName}”: ${e.message}');
      }
    }

    final outbound = _protocolOutbound(node, tag);
    final stream = _obj(outbound['streamSettings']);

    if (_settings.fragment.enabled && isEntry && _fragmentApplies(node)) {
      final finalmask = _obj(stream['finalmask']);
      final tcpMasks = finalmask['tcp'] is List ? List<dynamic>.of(finalmask['tcp'] as List) : <dynamic>[];
      tcpMasks.add(_fragmentMask());
      finalmask['tcp'] = tcpMasks;
      stream['finalmask'] = finalmask;
    }
    if (dialerProxy != null) {
      final sockopt = _obj(stream['sockopt']);
      sockopt['dialerProxy'] = dialerProxy;
      stream['sockopt'] = sockopt;
    }
    if (stream.isNotEmpty) outbound['streamSettings'] = stream;

    if (isExit && _settings.mux.enabled && _muxApplies(node)) {
      final mux = _settings.mux;
      // The core ignores an outbound's "mux" and reads only this. It refuses negatives and can't hold
      // more than 32767. Concurrency 0 keeps TCP off Mux; XUDP concurrency 0 sends UDP with the TCP Mux.
      outbound['settings'] = {
        ..._obj(outbound['settings']),
        'multiplex': {
          'concurrency': mux.concurrency.clamp(0, 1024),
          'xudpConcurrency': mux.xudpConcurrency.clamp(0, 1024),
          'xudpProxyUDP443': mux.xudpProxyUDP443,
        },
      };
    }
    return [outbound];
  }

  // MARK: Protocols

  Json _protocolOutbound(Node node, String tag) {
    final label = '“${node.displayName}”';
    final address = node.address.trim();
    if (node.proto == ProxyProtocol.tailscale) {
      final controlURL = node.controlURL.trim();
      if (controlURL.isNotEmpty && !RegExp(r'^https?://[^/]+').hasMatch(controlURL)) {
        throw ConfigBuildError('$label: the control server should look like https://headscale.example.com.');
      }
      return {
        'tag': tag,
        'protocol': 'tailscale',
        'settings': {
          'stateDir': TailscaleStatus.folder(tailscaleDir ?? 'tailscale', node.id),
          'hostname': 'noxray',
          if (node.password.trim().isNotEmpty) 'authKey': node.password.trim(),
          if (controlURL.isNotEmpty) 'controlUrl': controlURL,
          if (address.isNotEmpty) 'exitNode': address,
        },
      };
    }
    if (address.isEmpty) throw ConfigBuildError('$label: server address is empty.');
    if (!_validPort(node.port)) throw ConfigBuildError('$label: invalid port ${node.port}.');

    final outbound = <String, dynamic>{'tag': tag};
    // The core takes only the flat form, without "vnext" or "servers" lists (custom servers are
    // flattened in CustomConfig.buildOutbounds).
    switch (node.proto) {
      case ProxyProtocol.vless:
        if (node.uuid.trim().isEmpty) throw ConfigBuildError('$label: missing user ID.');
        outbound['protocol'] = 'vless';
        outbound['settings'] = {
          'address': address,
          'port': node.port,
          'id': node.uuid.trim(),
          'encryption': node.encryption.trim().isEmpty ? 'none' : node.encryption.trim(),
          if (node.flow.trim().isNotEmpty) 'flow': node.flow.trim(),
          'level': 0,
        };
        outbound['streamSettings'] = _streamSettings(node);

      case ProxyProtocol.vmess:
        if (node.uuid.trim().isEmpty) throw ConfigBuildError('$label: missing user ID.');
        outbound['protocol'] = 'vmess';
        outbound['settings'] = {
          'address': address,
          'port': node.port,
          'id': node.uuid.trim(),
          'security': node.method.trim().isEmpty ? 'auto' : node.method.trim(),
          'level': 0,
        };
        outbound['streamSettings'] = _streamSettings(node);

      case ProxyProtocol.trojan:
        if (node.password.isEmpty) throw ConfigBuildError('$label: missing password.');
        outbound['protocol'] = 'trojan';
        outbound['settings'] = {'address': address, 'port': node.port, 'password': node.password, 'level': 0};
        outbound['streamSettings'] = _streamSettings(node);

      case ProxyProtocol.shadowsocks:
        if (node.method.trim().isEmpty || node.password.isEmpty) {
          throw ConfigBuildError('$label: Shadowsocks needs a method and a password.');
        }
        outbound['protocol'] = 'shadowsocks';
        outbound['settings'] = {
          'address': address,
          'port': node.port,
          'method': node.method.trim(),
          'password': node.password,
          'level': 0,
        };

      case ProxyProtocol.socks || ProxyProtocol.http:
        outbound['protocol'] = node.proto == ProxyProtocol.socks ? 'socks' : 'http';
        outbound['settings'] = {
          'address': address,
          'port': node.port,
          if (node.username.isNotEmpty) ...{'user': node.username, 'pass': node.password},
        };
        if (node.tls.security == 'tls') {
          outbound['streamSettings'] = {'security': 'tls', 'tlsSettings': _tlsObject(node)};
        }

      case ProxyProtocol.wireguard:
        final w = node.wireguard;
        if (w.secretKey.trim().isEmpty || w.publicKey.trim().isEmpty) {
          throw ConfigBuildError('$label: WireGuard needs a private key and the peer public key.');
        }
        final host = address.contains(':') ? '[$address]' : address;
        final peer = <String, dynamic>{
          'publicKey': w.publicKey.trim(),
          'endpoint': '$host:${node.port}',
          if (w.preSharedKey.trim().isNotEmpty) 'preSharedKey': w.preSharedKey.trim(),
          if (w.keepAlive > 0) 'keepAlive': w.keepAlive,
        };
        var addresses = w.addresses.splitList();
        if (addresses.isEmpty) addresses = ['172.16.0.2/32'];
        final reserved = w.reserved.splitList().map(int.tryParse).whereType<int>().toList();
        outbound['protocol'] = 'wireguard';
        outbound['settings'] = {
          'secretKey': w.secretKey.trim(),
          'address': addresses,
          'peers': [peer],
          'mtu': w.mtu > 0 ? w.mtu : 1420,
          if (reserved.length == 3) 'reserved': reserved,
        };

      case ProxyProtocol.hysteria2:
        outbound['protocol'] = 'hysteria';
        outbound['settings'] = {'version': 2, 'address': address, 'port': node.port};
        final tls = _tlsObject(node, fingerprint: false);
        tls.putIfAbsent('alpn', () => ['h3']);
        final stream = <String, dynamic>{
          'network': 'hysteria',
          'hysteriaSettings': {'version': 2, 'auth': node.password},
          'security': 'tls',
          'tlsSettings': tls,
        };
        final custom = _finalmaskFromNode(node);
        if (custom != null) {
          stream['finalmask'] = custom;
        } else {
          final finalmask = <String, dynamic>{};
          final h = node.hysteria;
          final udp = <Json>[];
          if (h.hopPorts.trim().isNotEmpty) {
            // Port hopping. The udphop mask opens the sockets itself, so it has to come first.
            // Like Hysteria's own client: a new socket to a new server port every interval.
            udp.add({
              'type': 'udphop',
              'settings': {
                'mode': 'intervalLocal,intervalRemote',
                'interval': h.hopInterval >= 5 ? h.hopInterval : 30,
                'remotePorts': h.hopPorts.replaceAll(' ', ''),
              },
            });
          }
          if (h.obfsType == 'salamander' && h.obfsPassword.isNotEmpty) {
            udp.add({
              'type': 'salamander',
              'settings': {'password': h.obfsPassword},
            });
          }
          if (udp.isNotEmpty) finalmask['udp'] = udp;
          final quic = <String, dynamic>{};
          if (h.upMbps > 0) quic['brutalUp'] = '${h.upMbps} mbps';
          if (h.downMbps > 0) quic['brutalDown'] = '${h.downMbps} mbps';
          if (quic.isNotEmpty) finalmask['quicParams'] = quic;
          if (finalmask.isNotEmpty) stream['finalmask'] = finalmask;
        }
        outbound['streamSettings'] = stream;

      case ProxyProtocol.tailscale || ProxyProtocol.custom:
        throw ConfigBuildError('$label: custom configs are built separately.');
    }
    return outbound;
  }

  // MARK: Transport & security

  Json _streamSettings(Node node) {
    final label = '“${node.displayName}”';
    final t = node.transport;
    final stream = <String, dynamic>{};
    final network = TransportSettings.normalize(t.network);
    switch (network) {
      case 'tcp':
        stream['network'] = 'tcp';
        if (t.headerType.toLowerCase() == 'http') {
          final paths = t.path.splitList();
          final hosts = t.host.splitList();
          stream['tcpSettings'] = {
            'header': {
              'type': 'http',
              'request': {
                'path': paths.isEmpty ? ['/'] : paths,
                if (hosts.isNotEmpty) 'headers': {'Host': hosts},
              },
            }
          };
        }
      case 'ws':
        stream['network'] = 'ws';
        stream['wsSettings'] = {'path': t.path.isEmpty ? '/' : t.path, if (t.host.isNotEmpty) 'host': t.host};
      case 'httpupgrade':
        stream['network'] = 'httpupgrade';
        stream['httpupgradeSettings'] = {'path': t.path.isEmpty ? '/' : t.path, if (t.host.isNotEmpty) 'host': t.host};
      case 'grpc':
        stream['network'] = 'grpc';
        stream['grpcSettings'] = {
          'serviceName': t.serviceName,
          if (t.grpcMultiMode) 'multiMode': true,
          if (t.authority.isNotEmpty) 'authority': t.authority,
        };
      case 'xhttp':
        stream['network'] = 'xhttp';
        final xhttp = <String, dynamic>{'path': t.path.isEmpty ? '/' : t.path};
        if (t.host.isNotEmpty) xhttp['host'] = t.host;
        if (t.xhttpMode.trim().isNotEmpty) xhttp['mode'] = t.xhttpMode.trim();
        if (t.xhttpExtra.trim().isNotEmpty) {
          final extra = tryParseJson(t.xhttpExtra);
          if (extra is! Map) throw ConfigBuildError('$label: the XHTTP “extra” field isn\'t a valid JSON object.');
          xhttp['extra'] = extra;
        }
        stream['xhttpSettings'] = xhttp;
      case 'kcp':
        stream['network'] = 'kcp';
        stream['kcpSettings'] = {if (t.kcpMTU > 0) 'mtu': t.kcpMTU, if (t.kcpTTI > 0) 'tti': t.kcpTTI};
        // Old-style links (header/seed) talk to old servers: use FinalMask's mkcp-legacy.
        if (node.finalmaskJSON.trim().isEmpty) stream['finalmask'] = {'udp': _legacyKcpMasks(t)};
      default:
        throw ConfigBuildError('$label: unsupported transport “$network”.');
    }

    switch (node.tls.security.toLowerCase()) {
      case 'tls':
        stream['security'] = 'tls';
        stream['tlsSettings'] = _tlsObject(node);
      case 'reality':
        if (node.tls.realityPublicKey.trim().isEmpty) {
          throw ConfigBuildError('$label: REALITY public key (pbk) is missing.');
        }
        stream['security'] = 'reality';
        stream['realitySettings'] = _realityObject(node);
    }

    final custom = _finalmaskFromNode(node);
    if (custom != null) stream['finalmask'] = custom;
    return stream;
  }

  Json _tlsObject(Node node, {bool fingerprint = true}) {
    final s = node.tls;
    final tls = <String, dynamic>{};
    final sni = s.sni.trim().isEmpty ? _hostHeaderSni(node) : s.sni.trim();
    if (sni.isNotEmpty) tls['serverName'] = sni;
    if (fingerprint) tls['fingerprint'] = s.fingerprint.trim().isEmpty ? 'chrome' : s.fingerprint.trim();
    final alpn = s.alpn.splitList();
    if (alpn.isNotEmpty) tls['alpn'] = alpn;
    final pins = ProxyLink.normalizePin(s.pinnedPeerCertSha256);
    if (pins.isNotEmpty) tls['pinnedPeerCertSha256'] = pins;
    if (s.verifyPeerCertByName.trim().isNotEmpty) tls['verifyPeerCertByName'] = s.verifyPeerCertByName.trim();
    if (s.echConfigList.trim().isNotEmpty) tls['echConfigList'] = s.echConfigList.trim();
    // No `allowInsecure`: NoDelay's core rejects configs that use it. Links that ask for it need
    // a pinned certificate (pinnedPeerCertSha256) or verifyPeerCertByName instead.
    return tls;
  }

  Json _realityObject(Node node) {
    final s = node.tls;
    final sni = s.sni.trim().isEmpty ? _hostHeaderSni(node) : s.sni.trim();
    return {
      if (sni.isNotEmpty) 'serverName': sni,
      'fingerprint': s.fingerprint.trim().isEmpty ? 'chrome' : s.fingerprint.trim(),
      'publicKey': s.realityPublicKey.trim(),
      'shortId': s.realityShortId.trim(),
      if (s.realitySpiderX.isNotEmpty) 'spiderX': s.realitySpiderX,
      if (s.realityMldsa65Verify.trim().isNotEmpty) 'mldsa65Verify': s.realityMldsa65Verify.trim(),
    };
  }

  /// When no SNI is given, fall back to the Host header for HTTP-based transports.
  String _hostHeaderSni(Node node) {
    final network = TransportSettings.normalize(node.transport.network);
    if (!const ['ws', 'httpupgrade', 'xhttp'].contains(network)) return '';
    final hosts = node.transport.host.splitList();
    final host = hosts.isEmpty ? '' : hosts.first;
    return host.isIpAddress ? '' : host;
  }

  Json? _finalmaskFromNode(Node node) {
    final text = node.finalmaskJSON.trim();
    if (text.isEmpty) return null;
    final parsed = tryParseJson(text);
    if (parsed is! Map) {
      throw ConfigBuildError('“${node.displayName}”: the FinalMask (fm) value isn\'t a valid JSON object.');
    }
    return parsed.cast<String, dynamic>();
  }

  List<Json> _legacyKcpMasks(TransportSettings t) {
    final masks = <Json>[
      {
        'type': 'mkcp-legacy',
        'settings': {if (t.kcpSeed.isNotEmpty) 'value': t.kcpSeed}
      }
    ];
    final header = switch (t.headerType.toLowerCase()) {
      'wechat-video' || 'wechat' => 'wechat',
      final h when const ['srtp', 'utp', 'dtls', 'wireguard', 'dns'].contains(h) => h,
      _ => '',
    };
    if (header.isNotEmpty) {
      masks.add({
        'type': 'mkcp-legacy',
        'settings': {'header': header}
      });
    }
    return masks;
  }

  bool _fragmentApplies(Node node) {
    switch (node.proto) {
      case ProxyProtocol.vless || ProxyProtocol.vmess || ProxyProtocol.trojan:
        final network = TransportSettings.normalize(node.transport.network);
        final security = node.tls.security.toLowerCase();
        return const ['tcp', 'ws', 'grpc', 'httpupgrade', 'xhttp'].contains(network) && (security == 'tls' || security == 'reality');
      case ProxyProtocol.socks || ProxyProtocol.http:
        return node.tls.security == 'tls';
      default:
        return false;
    }
  }

  Json _fragmentMask() {
    final f = _settings.fragment;
    final lengths = f.lengths.splitList();
    final delays = f.delays.splitList();
    return {
      'type': 'fragment',
      'settings': {
        'packets': f.packets.trim().isEmpty ? 'tlshello' : f.packets.trim(),
        if (lengths.isNotEmpty) 'lengths': lengths,
        if (delays.isNotEmpty) 'delays': delays,
      },
    };
  }

  /// The core has Mux only for VLESS and VMess.
  bool _muxApplies(Node node) {
    switch (node.proto) {
      case ProxyProtocol.vmess:
        break;
      case ProxyProtocol.vless:
        if (node.flow.trim().isNotEmpty) return false;
      default:
        return false;
    }
    final network = TransportSettings.normalize(node.transport.network);
    return network != 'xhttp' && network != 'kcp';
  }

  // MARK: Fixed outbounds, inbounds, log

  bool get _strictKillSwitch => !_vpn && _settings.killSwitch.enabled && !_settings.killSwitch.allowDNS;

  Json _directOutbound() {
    final direct = <String, dynamic>{'tag': directTag, 'protocol': 'freedom', 'settings': <String, dynamic>{}};
    // With a strict kill switch (no system DNS), direct traffic must resolve through Xray's own DNS.
    // Android's kill switch keeps only apps in the VPN: Xray itself still has the system DNS.
    if (_strictKillSwitch && _tun == null) {
      direct['streamSettings'] = {
        'sockopt': {'domainStrategy': 'UseIP'}
      };
    }
    return direct;
  }

  // A freedom outbound with a block-everything firewall rule: what Xray says to use instead of the
  // deprecated blackhole. logLevel none keeps blackhole's silence about each blocked connection.
  Json _blockOutbound() => {
        'tag': blockTag,
        'protocol': 'freedom',
        'settings': {
          'firewall': [
            {'action': 'block', 'logLevel': 'none'},
          ],
        },
      };

  Json _logObject() {
    final inbound = _settings.inbound;
    return {'loglevel': inbound.logLevel, 'access': inbound.accessLog ? '' : 'none', 'dnsLog': false};
  }

  List<Json> _inbounds(List<(MixedPort, String, String)> activeMixed, {required bool packetTunnel}) {
    final inbound = _settings.inbound;
    final defaultListen = inbound.allowLAN ? '0.0.0.0' : '127.0.0.1';
    String listenAddress(MixedPort mixed) {
      final address = mixed.listenAddress.trim();
      if (address.isEmpty) return defaultListen;
      if (InternetAddress.tryParse(address) == null) {
        throw ConfigBuildError('Mixed proxy listen address must be a valid IP address.');
      }
      return address;
    }
    Json sniffing({bool captured = false}) => {
          'enabled': captured || inbound.sniffing || _fakeDNS,
          if (_fakeDNS && !captured && !inbound.sniffing) 'metadataOnly': true,
          'destOverride': [if (_fakeDNS) 'fakedns', 'http', 'tls', 'quic'],
          'routeOnly': true,
        };
    final result = <Json>[
      // Not on Android: SOCKS has no password here, and any app could use it (see localProxyPassword).
      if (!_vpn) {
        'tag': socksInboundTag,
        'listen': defaultListen,
        'port': inbound.socksPort,
        'protocol': 'mixed', // SOCKS5 and HTTP on the same port
        'settings': {'auth': 'noauth', 'udp': true},
        'sniffing': sniffing(),
      },
      if (!packetTunnel) {
        'tag': httpInboundTag,
        // Mode 0600 keeps the socket to NoXray's own user (its app sandbox on Android).
        'listen': _socketDir == null ? defaultListen : '$_socketDir/http.sock,0600',
        'port': _socketDir == null ? inbound.httpPort : 0,
        // Android keeps a password-protected HTTP proxy on a socket; desktop takes SOCKS5 here too.
        'protocol': _vpn ? 'http' : 'mixed',
        'settings': _vpn
            ? {
                'accounts': [{'user': 'noxray', 'pass': localProxyPassword}],
              }
            : {'auth': 'noauth', 'udp': true},
        'sniffing': sniffing(),
      },
      for (final (mp, inTag, _) in activeMixed)
        {
          'tag': inTag,
          'listen': listenAddress(mp),
          'port': mp.port,
          'protocol': 'mixed',
          'settings': {'auth': 'noauth', 'udp': true},
          'sniffing': sniffing(),
        },
    ];
    if (_socketDir != null) {
      // Xray serves its metrics to connections routed to the "metrics" tag (see _routingObject).
      result.add({
        'tag': metricsInboundTag,
        'listen': '$_socketDir/metrics.sock,0600',
        'port': 0,
        'protocol': 'dokodemo-door',
        'settings': {'address': '127.0.0.1'},
      });
    }
    if (_vpn) {
      // Xray takes the VPN's file descriptor from XRAY_TUN_FD (set by android/xray/bridge.go). The
      // packets carry only IP addresses, so sniffing is always on, as below. The name is unused on
      // Android, but without one Xray lists the interfaces to pick one, which Android 11+ forbids
      // ("netlinkrib: permission denied").
      result.add({
        'tag': tunInboundTag,
        'protocol': 'tun',
        'settings': {'name': 'xray0', if (packetTunnel) 'mtu': packetTunnelMtu},
        'sniffing': sniffing(captured: true),
      });
    }
    final tun = _tun;
    if (tun != null) {
      // Where the TUN frontend delivers captured traffic. TUN traffic carries only IP addresses,
      // so sniffing is always on here: domain rules (e.g. Iranian sites) depend on it.
      result.add({
        'tag': tunInboundTag,
        'listen': '127.0.0.1',
        'port': tun.inboundPort,
        'protocol': 'socks',
        'settings': {'auth': 'noauth', 'udp': true, 'ip': '127.0.0.1'},
        'sniffing': sniffing(captured: true),
      });
      if (tun.directPort case final port?) {
        // Password: without one, any app could leave the TUN through here.
        result.add({
          'tag': directInboundTag,
          'listen': '127.0.0.1',
          'port': port,
          'protocol': 'http',
          'settings': {
            'accounts': [{'user': 'noxray', 'pass': localProxyPassword}],
          },
        });
      }
    }
    return result;
  }

  // MARK: TUN

  /// Windows/Linux bypass the TUN by process, macOS by interface. On all three the system
  /// resolver points back into the TUN, so even a failed lookup must stay in Xray.
  void _prepareTunOutbounds(Iterable<Json> outbounds, TunContext tun) {
    for (final outbound in outbounds) {
      final proto = '${outbound['protocol'] ?? ''}'.toLowerCase();
      // Tailscale picks the physical interface itself.
      if (const ['blackhole', 'dns', 'loopback', 'tailscale'].contains(proto) || outbound['tag'] == blockTag) continue;
      if (outbound['proxySettings'] != null) continue;
      final stream = _obj(outbound['streamSettings']);
      final sockopt = _obj(stream['sockopt']);
      if (sockopt['dialerProxy'] != null) continue;
      if (tun.bindInterface case final interface?) sockopt.putIfAbsent('interface', () => interface);
      final strategy = (sockopt['domainStrategy'] ?? 'AsIs').toString().toLowerCase();
      if (strategy == 'asis' || strategy.isEmpty) {
        sockopt['domainStrategy'] = 'ForceIP';
      } else if (strategy.startsWith('useip')) {
        sockopt['domainStrategy'] = 'ForceIP${strategy.substring(5)}';
      }
      stream['sockopt'] = sockopt;
      outbound['streamSettings'] = stream;
    }
  }

  /// The proxy and its resolvers must be reachable before any proxied lookup can work.
  void _bootstrapTunDNS(Json config, Iterable<Json> outbounds) {
    final dns = config['dns'];
    final servers = dns is Map ? dns['servers'] : null;
    if (servers is! List || servers.isEmpty) throw ConfigBuildError('TUN mode needs a DNS server.');
    final hosts = _obj(dns['hosts']);
    final domains = <String>{};
    void add(Object? raw) {
      while (raw is String) {
        final host = raw.trim().toLowerCase().trimChars('[].');
        if (host.isEmpty || host.isIpAddress || host == 'localhost' || host.startsWith('#')) return;
        if (!domains.add('full:$host')) return;
        raw = hosts[host] ?? hosts['full:$host'];
      }
    }

    for (final outbound in outbounds) {
      final settings = outbound['settings'];
      if (settings is! Map) continue;
      add(settings['address']);
      if (outbound['protocol'] == 'tailscale') {
        // Its control server and relays.
        domains.add('domain:tailscale.com');
        add(Uri.tryParse('${settings['controlUrl'] ?? ''}')?.host);
      }
      final peers = settings['peers'];
      if (peers is List) {
        for (final peer in peers) {
          final endpoint = peer is Map ? peer['endpoint'] : null;
          if (endpoint is String) add(ProxyLink.splitHostPort(endpoint).host);
        }
      }
    }
    for (final (index, server) in servers.indexed) {
      final address = server is Map ? server['address'] : server;
      if (address is! String) throw ConfigBuildError('Invalid DNS server in the config template.');
      if (address == 'fakedns') continue;
      final ip = TunContext._ip(address);
      if (ip != null && ip.address != _tunDNSAddress && ip.address != '127.0.0.53') continue;
      final url = address.contains('://');
      final uri = Uri.tryParse(url ? address : 'udp://$address');
      if (uri == null || uri.host.isEmpty || uri.hasPort && !_validPort(uri.port)) {
        throw ConfigBuildError('Invalid DNS server. Enter an IP address or DNS URL.');
      }
      final host = TunContext._ip(uri.host)?.address ?? uri.host;
      if (address.toLowerCase() == 'localhost' || host == _tunDNSAddress ||
          (host == '127.0.0.53' && (!uri.hasPort || uri.port == 53))) {
        throw ConfigBuildError('This DNS server points back into the TUN. Choose an upstream DNS server.');
      }
      // Local-mode sockets bypass Xray routing. The core has no routed DoQ client and
      // silently treats unknown schemes such as quic:// as ordinary UDP hostnames.
      final scheme = uri.scheme.replaceFirst('+local', '');
      if (!const ['udp', 'tcp', 'https', 'h2c', 'https+one', 'h2c+one'].contains(scheme)) {
        throw ConfigBuildError('Xray cannot route ${uri.scheme} DNS in TUN mode. Use HTTPS, TCP or UDP DNS.');
      }
      if (scheme != uri.scheme || !url && uri.hasPort) {
        final routed = uri.replace(scheme: scheme).toString();
        servers[index] = server is Map ? {...server, 'address': routed} : routed;
      }
      add(uri.host);
    }
    if (domains.isEmpty) return;
    final bootstrap = _bootstrapDnsServers();
    // skipFallback keeps bootstrap servers private to these domains. finalQuery stops
    // failures from falling through to the proxy that needs this very lookup.
    final firstMatch = servers.takeWhile((s) => s is! Map || s['domains'] == null).length;
    servers.insertAll(firstMatch, <Json>[
      for (final address in bootstrap)
        {
          'address': address,
          'tag': dnsDirectTag,
          'domains': domains.toList(),
          'skipFallback': true,
          if (address == bootstrap.last) 'finalQuery': true,
        },
    ]);
  }

  /// Plain-IP DNS servers of the physical network (never empty).
  List<String> _bootstrapDnsServers() {
    final tun = _tun!;
    final servers = TunContext.usableDNS(tun.bootstrapDNS,
        tunnelDNSAddress: tun.dnsAddress, tunnelInterfaceAddress: tun.interfaceAddress);
    return servers.isEmpty ? ['1.1.1.1'] : servers.take(3).toList();
  }

  // MARK: DNS

  static const _defaultRemoteDNS = 'https://1.1.1.1/dns-query';

  List<String> _resolvers({required bool direct}) {
    if (!direct && _fakeDNS) return ['fakedns'];
    final configured = (direct ? _settings.dns.directServer : _settings.dns.remoteServer).trim();
    final server = configured.isEmpty ? (direct ? 'localhost' : _defaultRemoteDNS) : configured;
    final local = server.toLowerCase() == 'localhost';
    if (_tun == null && !_vpn) {
      if (direct && local && _strictKillSwitch) {
        _warn('The kill switch blocks system DNS, so direct DNS uses 1.1.1.1 instead of “localhost”.');
        return ['1.1.1.1'];
      }
      return [server];
    }
    final uri = Uri.tryParse(server.contains('://') ? server : 'udp://$server');
    final host = TunContext._ip(uri?.host ?? server)?.address;
    final stub = host == '127.0.0.53' && (uri == null || !uri.hasPort || uri.port == 53);
    if (host == _tunDNSAddress || (_tun != null && (local || stub))) {
      if (direct) return _tun == null ? ['localhost'] : _bootstrapDnsServers();
      _warn('Remote DNS points back into the TUN. Using $_defaultRemoteDNS through the proxy.');
      return [_defaultRemoteDNS];
    }
    return [server];
  }

  /// Domains to look up directly (true) or through the proxy (false), in routing order: the first
  /// match wins in Xray's DNS too, so a name resolves the same way its traffic goes.
  List<(bool, List<String>)> _dnsGroups(RoutingMode mode) {
    final groups = <(bool, List<String>)>[];
    if (mode == RoutingMode.direct) return groups;
    void add(bool direct, Iterable<String> domains) {
      if (domains.isEmpty) return;
      if (groups.isEmpty || groups.last.$1 != direct) groups.add((direct, []));
      groups.last.$2.addAll(domains);
    }

    if (mode == RoutingMode.rule) {
      for (final rule in _routing.rules) {
        if (!rule.enabled || rule.outbound.kind == RuleOutboundKind.block) continue;
        final direct = rule.outbound.kind == RuleOutboundKind.direct;
        // A captured DNS query cannot identify the app, protocol or port of the later connection.
        if (direct && (_tun != null || _vpn) &&
            (rule.ports.isNotEmpty || rule.network.isNotEmpty || rule.protocols.isNotEmpty || rule.processes.isNotEmpty)) {
          continue;
        }
        add(direct, rule.domains.map(normalizeDomainMatcher).whereType<String>());
      }
    }
    if (_routing.bypassLAN) add(true, _lanDomains);
    if (mode == RoutingMode.rule && _routing.bypassIran) add(true, _iranDomainMatchers());
    // Everything unmatched already goes to the remote server.
    if (groups.isNotEmpty && !groups.last.$1) groups.removeLast();
    return groups;
  }

  Json _dnsObject(RoutingMode mode) {
    final capture = _tun != null || _vpn;
    final servers = <Object>[];
    late final remote = _resolvers(direct: false);
    late final direct = _resolvers(direct: true);
    void add(List<String> addresses, String tag, [List<String>? domains]) {
      for (final address in addresses) {
        final local = address.toLowerCase() == 'localhost';
        servers.add(local && domains == null ? 'localhost' : {
          'address': address,
          if (!local) 'tag': tag,
          if (domains != null) ...{
            'domains': domains,
            'skipFallback': true,
            if ((capture || tag != dnsRemoteTag) && address == addresses.last) 'finalQuery': true,
          },
        });
      }
    }

    if (capture && mode == RoutingMode.direct) {
      add(direct, dnsDirectTag);
    } else {
      add(remote, dnsRemoteTag);
      // Xray skips FakeDNS for internal lookups, e.g. the direct HTTP inbound.
      // Captured queries use the first matching resolver, never a parallel lookup.
      if (_fakeDNS && _tun != null) add(direct, dnsDirectTag);
    }
    if (_tailnetTag != null) add([_magicDNS], dnsTailnetTag, _tailnetDomains);
    for (final (bypass, domains) in _dnsGroups(mode)) {
      add(bypass ? direct : remote, bypass ? dnsDirectTag : dnsRemoteTag, domains);
    }

    final hosts = _parseHosts(_settings.dns.hosts);
    if (_tun != null) hosts.putIfAbsent('localhost', () => ['127.0.0.1', '::1']);
    final strategy = _settings.dns.queryStrategy.trim();
    return {
      if (hosts.isNotEmpty) 'hosts': hosts,
      'servers': servers,
      'queryStrategy': strategy.isEmpty ? (capture ? 'UseIPv4' : 'UseIP') : strategy,
    };
  }

  Json _parseHosts(String text) {
    final hosts = <String, dynamic>{};
    for (final line in text.split(RegExp(r'\r\n|\r|\n'))) {
      final clean = line.split('#').first.trim();
      final fields = clean.split(RegExp(r'[ \t]+')).where((f) => f.isNotEmpty).toList();
      if (fields.length < 2) continue;
      final values = fields.sublist(1).expand((f) => f.splitList()).toList();
      hosts[fields[0]] = values.length == 1 ? values[0] : values;
    }
    return hosts;
  }


  // MARK: Routing

  static const privateCIDRs = [
    '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16', '127.0.0.0/8', '169.254.0.0/16', '100.64.0.0/10', //
    '224.0.0.0/4', '255.255.255.255/32', '::1/128', 'fc00::/7', 'fe80::/10', 'ff00::/8',
  ];

  /// Tailscale's own resolver and addresses, which the Tailscale outbound answers and carries.
  // shortcut: a Headscale server's own device domain isn't covered, add a field for it when asked for.
  static const _magicDNS = '100.100.100.100';
  static const _tailnetDomains = ['domain:ts.net'];
  static const _tailnetCIDRs = ['100.64.0.0/10', 'fd7a:115c:a1e0::/48'];

  static const _lanDomains = ['full:localhost', 'domain:local', 'domain:lan'];

  List<String> _iranDomainMatchers() {
    final domains = ['domain:ir'];
    final index = assets;
    if (index != null) {
      for (final tag in ['category-ir', 'ir']) {
        if (index.contains('geosite.dat', tag)) domains.add('geosite:$tag');
      }
    }
    return domains;
  }

  Json _routingObject(
    RoutingMode mode,
    Map<RuleOutbound, String> ruleTags,
    List<(MixedPort, String, String)> activeMixed, {
    required String proxyOutboundTag,
    required bool retryByIP,
    required bool needsFallback,
  }) {
    final rules = <Json>[];
    void add(Json rule) => rules.add({'type': 'field', ...rule});

    if (_socketDir != null) {
      add({
        'inboundTag': [metricsInboundTag],
        'outboundTag': 'metrics'
      });
    }
    if (_tun != null || _vpn) {
      // Every DNS query captured by the TUN (the system resolver points at 198.18.0.2, and apps
      // with their own resolvers use port 53 too) is answered by Xray's DNS.
      add({
        'inboundTag': [tunInboundTag],
        'port': '53',
        'outboundTag': dnsTag
      });
    }
    if (_tun?.directPort != null) {
      add({
        'inboundTag': [directInboundTag],
        'outboundTag': directTag
      });
    }
    for (final (_, inTag, outTag) in activeMixed) {
      add({
        'inboundTag': [inTag],
        'outboundTag': outTag,
      });
    }
    if (mode == RoutingMode.direct) {
      if (_tun != null || _vpn) add({'inboundTag': [dnsDirectTag], 'outboundTag': directTag});
      add({'network': 'tcp,udp', 'outboundTag': directTag});
    } else {
      if (needsFallback) {
        add({'inboundTag': [_fallbackTag], 'outboundTag': proxyOutboundTag});
      }
      add({
        'inboundTag': [dnsDirectTag],
        'outboundTag': directTag,
      });
      add({
        'inboundTag': [dnsRemoteTag],
        'outboundTag': proxyOutboundTag,
      });
      if (_tailnetTag case final tailnet?) {
        add({
          'inboundTag': [dnsTailnetTag],
          'outboundTag': tailnet,
        });
      }
      if (mode == RoutingMode.rule) {
        for (final rule in _routing.rules.where((r) => r.enabled)) {
          for (final xrayRule in _userRules(rule, ruleTags, proxyOutboundTag: proxyOutboundTag)) {
            add(xrayRule);
          }
        }
      }
      if (_tailnetTag case final tailnet?) {
        // Before Bypass local network, which would send 100.64.0.0/10 direct.
        add({'ip': _tailnetCIDRs, 'outboundTag': tailnet});
        add({'domain': _tailnetDomains, 'outboundTag': tailnet});
      }
      if (_routing.blockAds) {
        final index = assets;
        if (index != null && index.contains('geosite.dat', 'category-ads-all')) {
          add({
            'domain': ['geosite:category-ads-all'],
            'outboundTag': blockTag
          });
        } else {
          _warn('Ad blocking needs geosite:category-ads-all, which isn\'t in your geosite.dat.');
        }
      }
      if (_routing.blockQUIC) add({'network': 'udp', 'port': '443', 'outboundTag': blockTag});
      if (_routing.bypassLAN) {
        add({'ip': privateCIDRs, 'outboundTag': directTag});
        add({
          'domain': _lanDomains,
          'outboundTag': directTag
        });
      }
      if (mode == RoutingMode.rule && _routing.bypassIran) {
        add({'domain': _iranDomainMatchers(), 'outboundTag': directTag});
        final index = assets;
        if (index != null && index.contains('geoip.dat', 'ir')) {
          add({
            'ip': ['geoip:ir'],
            'outboundTag': directTag
          });
        } else {
          _warn('geoip:ir isn\'t available (update the geo files), so only .ir domains bypass the proxy.');
        }
      }
      if (retryByIP) {
        add({'ip': ['0.0.0.0/0', '::/0'], 'outboundTag': proxyOutboundTag});
      } else {
        add({'network': 'tcp,udp', 'outboundTag': proxyOutboundTag});
      }
    }

    return {'domainStrategy': mode == RoutingMode.rule ? _routing.domainStrategy : 'AsIs', 'rules': rules};
  }

  /// Converts one NoXray rule into Xray rules. Domains and IPs become separate rules so they
  /// match with OR semantics (Xray ANDs the fields of a single rule).
  List<Json> _userRules(RoutingRule rule, Map<RuleOutbound, String> ruleTags, {String proxyOutboundTag = proxyTag}) {
    final name = rule.name.trim().isEmpty ? 'Untitled rule' : rule.name.trim();
    final String outboundTag;
    switch (rule.outbound.kind) {
      case RuleOutboundKind.proxy:
        outboundTag = proxyOutboundTag;
      case RuleOutboundKind.direct:
        outboundTag = directTag;
      case RuleOutboundKind.block:
        outboundTag = blockTag;
      case RuleOutboundKind.node || RuleOutboundKind.chain:
        final tag = ruleTags[rule.outbound];
        if (tag == null) {
          _warn('Rule “$name” points to a server or chain that isn\'t available, so it was skipped.');
          return [];
        }
        outboundTag = tag;
    }

    final common = <String, dynamic>{};
    final ports = rule.ports.trim();
    if (ports.isNotEmpty) {
      if (!RegExp(r'^[0-9,\- ]+$').hasMatch(ports)) {
        throw ConfigBuildError('Rule “$name”: ports should look like 443 or 1000-2000,8443.');
      }
      common['port'] = ports.replaceAll(' ', '');
    }
    final network = rule.network.toLowerCase().replaceAll(' ', '');
    if (network.isNotEmpty) {
      if (!const ['tcp', 'udp', 'tcp,udp', 'udp,tcp'].contains(network)) {
        throw ConfigBuildError('Rule “$name”: network must be tcp, udp or tcp,udp.');
      }
      common['network'] = network;
    }
    if (rule.protocols.isNotEmpty) common['protocol'] = List<String>.of(rule.protocols);
    final processes = rule.processes.map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
    if (processes.isNotEmpty) common['process'] = processes;

    final domains = rule.domains.map(normalizeDomainMatcher).whereType<String>().toList();
    final ips = rule.ips.map((i) => i.trim()).where((i) => i.isNotEmpty).toList();
    for (final matcher in [...domains, ...ips]) {
      if (!GeoAssetIndex.isGeoMatcher(matcher)) continue;
      final index = assets;
      if (index == null) {
        throw ConfigBuildError('Rule “$name” uses $matcher, but the geo files are missing. Update them in Settings › Core.');
      }
      final problem = index.problem(matcher);
      if (problem != null) throw ConfigBuildError('Rule “$name”: $problem.');
    }

    final result = <Json>[];
    if (domains.isNotEmpty) result.add({...common, 'domain': domains, 'outboundTag': outboundTag});
    if (ips.isNotEmpty) result.add({...common, 'ip': ips, 'outboundTag': outboundTag});
    if (result.isEmpty && common.isNotEmpty) result.add({...common, 'outboundTag': outboundTag});
    return result;
  }

  /// Bare domains ("google.com", "*.google.com", "https://google.com/x") become `domain:google.com`.
  static String? normalizeDomainMatcher(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return null;
    final lower = value.toLowerCase();
    for (final prefix in ['domain:', 'full:', 'keyword:', 'regexp:', 'geosite:', 'ext:', 'dotless:']) {
      if (lower.startsWith(prefix)) return value;
    }
    var domain = value;
    final scheme = domain.indexOf('://');
    if (scheme >= 0) domain = domain.substring(scheme + 3);
    final slash = domain.indexOf('/');
    if (slash >= 0) domain = domain.substring(0, slash);
    if (domain.startsWith('*.')) domain = domain.substring(2);
    while (domain.startsWith('.')) {
      domain = domain.substring(1);
    }
    if (domain.isEmpty) return null;
    return 'domain:${domain.toLowerCase()}';
  }

  static String _shortId(String id) => id.toLowerCase().substring(0, id.length < 8 ? id.length : 8);
}
