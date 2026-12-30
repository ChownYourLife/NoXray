// NoXray's data model. The JSON form matches the Swift app's state.json (Codable), so the
// Flutter app reads and writes the same file.
import '../l10n/l10n.dart';
import 'util.dart';

enum ProxyProtocol {
  vless('VLESS'),
  vmess('VMess'),
  trojan('Trojan'),
  shadowsocks('Shadowsocks'),
  socks('SOCKS5'),
  http('HTTP'),
  hysteria2('Hysteria2'),
  wireguard('WireGuard'),
  tailscale('Tailscale'),
  custom('Custom');

  const ProxyProtocol(this.displayName);
  final String displayName;

  static ProxyProtocol parse(Object? value) =>
      values.firstWhere((p) => p.name == value, orElse: () => ProxyProtocol.vless);
}

/// Transport layer ("type" in share links).
class TransportSettings {
  /// tcp (RAW), ws, grpc, httpupgrade, xhttp, kcp. Legacy h2/quic are kept so they can be reported.
  String network = 'tcp';

  /// RAW: none/http. mKCP (legacy links): none/srtp/utp/wechat-video/dtls/wireguard/dns.
  String headerType = 'none';
  String host = '';
  String path = '';
  String serviceName = '';
  bool grpcMultiMode = false;
  String authority = '';
  String xhttpMode = '';

  /// XHTTP `extra` as raw JSON text.
  String xhttpExtra = '';
  String kcpSeed = '';
  int kcpMTU = 0;
  int kcpTTI = 0;

  TransportSettings();

  static const supportedNetworks = ['tcp', 'ws', 'grpc', 'httpupgrade', 'xhttp', 'kcp'];

  static String normalize(String network) => switch (network.trim().toLowerCase()) {
        '' || 'tcp' || 'raw' => 'tcp',
        'ws' || 'websocket' => 'ws',
        'grpc' || 'gun' => 'grpc',
        'httpupgrade' => 'httpupgrade',
        'xhttp' || 'splithttp' => 'xhttp',
        'kcp' || 'mkcp' => 'kcp',
        final other => other,
      };

  factory TransportSettings.fromJson(Json j) => TransportSettings()
    ..network = jStr(j, 'network', 'tcp')
    ..headerType = jStr(j, 'headerType', 'none')
    ..host = jStr(j, 'host')
    ..path = jStr(j, 'path')
    ..serviceName = jStr(j, 'serviceName')
    ..grpcMultiMode = jBool(j, 'grpcMultiMode', false)
    ..authority = jStr(j, 'authority')
    ..xhttpMode = jStr(j, 'xhttpMode')
    ..xhttpExtra = jStr(j, 'xhttpExtra')
    ..kcpSeed = jStr(j, 'kcpSeed')
    ..kcpMTU = jInt(j, 'kcpMTU', 0)
    ..kcpTTI = jInt(j, 'kcpTTI', 0);

  Json toJson() => {
        'network': network,
        'headerType': headerType,
        'host': host,
        'path': path,
        'serviceName': serviceName,
        'grpcMultiMode': grpcMultiMode,
        'authority': authority,
        'xhttpMode': xhttpMode,
        'xhttpExtra': xhttpExtra,
        'kcpSeed': kcpSeed,
        'kcpMTU': kcpMTU,
        'kcpTTI': kcpTTI,
      };
}

/// Transport security (TLS / REALITY).
class TLSSettings {
  /// none, tls, reality
  String security = 'none';
  String sni = '';

  /// Comma separated ALPN list.
  String alpn = '';
  String fingerprint = '';

  /// From legacy links (`allowInsecure=1`). Current Xray-core removed it; see [pinnedPeerCertSha256].
  bool allowInsecure = false;

  /// Hex SHA-256 of the leaf or CA certificate, comma separated (`pcs` in share links).
  String pinnedPeerCertSha256 = '';
  String verifyPeerCertByName = '';
  String echConfigList = '';
  String realityPublicKey = '';
  String realityShortId = '';
  String realitySpiderX = '';
  String realityMldsa65Verify = '';

  TLSSettings();

  factory TLSSettings.fromJson(Json j) => TLSSettings()
    ..security = jStr(j, 'security', 'none')
    ..sni = jStr(j, 'sni')
    ..alpn = jStr(j, 'alpn')
    ..fingerprint = jStr(j, 'fingerprint')
    ..allowInsecure = jBool(j, 'allowInsecure', false)
    ..pinnedPeerCertSha256 = jStr(j, 'pinnedPeerCertSha256')
    ..verifyPeerCertByName = jStr(j, 'verifyPeerCertByName')
    ..echConfigList = jStr(j, 'echConfigList')
    ..realityPublicKey = jStr(j, 'realityPublicKey')
    ..realityShortId = jStr(j, 'realityShortId')
    ..realitySpiderX = jStr(j, 'realitySpiderX')
    ..realityMldsa65Verify = jStr(j, 'realityMldsa65Verify');

  Json toJson() => {
        'security': security,
        'sni': sni,
        'alpn': alpn,
        'fingerprint': fingerprint,
        'allowInsecure': allowInsecure,
        'pinnedPeerCertSha256': pinnedPeerCertSha256,
        'verifyPeerCertByName': verifyPeerCertByName,
        'echConfigList': echConfigList,
        'realityPublicKey': realityPublicKey,
        'realityShortId': realityShortId,
        'realitySpiderX': realitySpiderX,
        'realityMldsa65Verify': realityMldsa65Verify,
      };
}

class HysteriaSettings {
  /// Port hopping range, e.g. "20000-50000" or "443,8443,20000-30000".
  String hopPorts = '';

  /// Hop interval in seconds (0 = core default).
  int hopInterval = 0;

  /// "salamander" or empty.
  String obfsType = '';
  String obfsPassword = '';

  /// Brutal bandwidth hints in Mbps (0 = let the core use BBR).
  int upMbps = 0;
  int downMbps = 0;

  HysteriaSettings();

  factory HysteriaSettings.fromJson(Json j) => HysteriaSettings()
    ..hopPorts = jStr(j, 'hopPorts')
    ..hopInterval = jInt(j, 'hopInterval', 0)
    ..obfsType = jStr(j, 'obfsType')
    ..obfsPassword = jStr(j, 'obfsPassword')
    ..upMbps = jInt(j, 'upMbps', 0)
    ..downMbps = jInt(j, 'downMbps', 0);

  Json toJson() => {
        'hopPorts': hopPorts,
        'hopInterval': hopInterval,
        'obfsType': obfsType,
        'obfsPassword': obfsPassword,
        'upMbps': upMbps,
        'downMbps': downMbps,
      };
}

class WireGuardSettings {
  String secretKey = '';
  String publicKey = '';
  String preSharedKey = '';

  /// Local interface addresses, comma separated (e.g. "172.16.0.2/32, fd01::2/128").
  String addresses = '';

  /// Reserved bytes, e.g. "12,34,56".
  String reserved = '';
  int mtu = 1420;
  int keepAlive = 0;

  WireGuardSettings();

  factory WireGuardSettings.fromJson(Json j) => WireGuardSettings()
    ..secretKey = jStr(j, 'secretKey')
    ..publicKey = jStr(j, 'publicKey')
    ..preSharedKey = jStr(j, 'preSharedKey')
    ..addresses = jStr(j, 'addresses')
    ..reserved = jStr(j, 'reserved')
    ..mtu = jInt(j, 'mtu', 1420)
    ..keepAlive = jInt(j, 'keepAlive', 0);

  Json toJson() => {
        'secretKey': secretKey,
        'publicKey': publicKey,
        'preSharedKey': preSharedKey,
        'addresses': addresses,
        'reserved': reserved,
        'mtu': mtu,
        'keepAlive': keepAlive,
      };
}

/// A single server ("config" / "node").
class Node {
  String id = newId();
  String name = '';
  ProxyProtocol proto = ProxyProtocol.vless;

  /// Tailscale: the exit node's name or Tailscale IP (empty: the first one that is online).
  String address = '';
  int port = 443;

  /// VLESS / VMess user id.
  String uuid = '';

  /// Trojan / Shadowsocks / SOCKS / HTTP password, Hysteria2 auth, Tailscale auth key (empty: browser sign-in).
  String password = '';

  /// SOCKS / HTTP user name.
  String username = '';

  /// Shadowsocks cipher, or VMess security ("auto", "aes-128-gcm", ...).
  String method = '';

  /// VLESS flow (e.g. xtls-rprx-vision).
  String flow = '';

  /// VLESS encryption ("none" or a VLESS Encryption string).
  String encryption = 'none';
  TransportSettings transport = TransportSettings();
  TLSSettings tls = TLSSettings();

  /// FinalMask JSON (`fm` share link parameter).
  String finalmaskJSON = '';
  HysteriaSettings hysteria = HysteriaSettings();
  WireGuardSettings wireguard = WireGuardSettings();

  /// For [ProxyProtocol.custom]: an outbound object, an array of outbounds, or a full Xray config.
  String customJSON = '';

  /// Tailscale: a Headscale server's address, empty for Tailscale's own.
  String controlURL = '';

  /// Owning subscription, null for servers added by hand.
  String? subscriptionID;
  DateTime createdAt = DateTime.now();

  Node();

  factory Node.fromJson(Json j) => Node()
    ..id = jStr(j, 'id', newId())
    ..name = jStr(j, 'name')
    ..proto = ProxyProtocol.parse(j['proto'])
    ..address = jStr(j, 'address')
    ..port = jInt(j, 'port', 443)
    ..uuid = jStr(j, 'uuid')
    ..password = jStr(j, 'password')
    ..username = jStr(j, 'username')
    ..method = jStr(j, 'method')
    ..flow = jStr(j, 'flow')
    ..encryption = jStr(j, 'encryption', 'none')
    ..transport = TransportSettings.fromJson(jObj(j, 'transport'))
    ..tls = TLSSettings.fromJson(jObj(j, 'tls'))
    ..finalmaskJSON = jStr(j, 'finalmaskJSON')
    ..hysteria = HysteriaSettings.fromJson(jObj(j, 'hysteria'))
    ..wireguard = WireGuardSettings.fromJson(jObj(j, 'wireguard'))
    ..customJSON = jStr(j, 'customJSON')
    ..controlURL = jStr(j, 'controlURL')
    ..subscriptionID = jStrOpt(j, 'subscriptionID')
    ..createdAt = jDate(j, 'createdAt') ?? DateTime.now();

  Json toJson() => {
        'id': id,
        'name': name,
        'proto': proto.name,
        'address': address,
        'port': port,
        'uuid': uuid,
        'password': password,
        'username': username,
        'method': method,
        'flow': flow,
        'encryption': encryption,
        'transport': transport.toJson(),
        'tls': tls.toJson(),
        'finalmaskJSON': finalmaskJSON,
        'hysteria': hysteria.toJson(),
        'wireguard': wireguard.toJson(),
        'customJSON': customJSON,
        'controlURL': controlURL,
        if (subscriptionID != null) 'subscriptionID': subscriptionID,
        'createdAt': isoDate(createdAt),
      };

  Node copy() => Node.fromJson(toJson());

  String get displayName {
    final n = name.trim();
    return n.isEmpty ? endpoint : n;
  }

  String get endpoint {
    if (proto == ProxyProtocol.tailscale) return address.isEmpty ? proto.displayName : address;
    if (address.isEmpty) return proto == ProxyProtocol.custom ? 'custom config' : '—';
    final host = address.contains(':') ? '[$address]' : address;
    return '$host:$port';
  }

  /// Short description like "VLESS · REALITY · Vision" or "Trojan · WebSocket · TLS".
  String get summary {
    final parts = [proto.displayName];
    switch (proto) {
      case ProxyProtocol.vless || ProxyProtocol.vmess || ProxyProtocol.trojan:
        final network = TransportSettings.normalize(transport.network);
        final networkName = switch (network) {
          'tcp' => '',
          'ws' => 'WebSocket',
          'grpc' => 'gRPC',
          'httpupgrade' => 'HTTPUpgrade',
          'xhttp' => 'XHTTP',
          'kcp' => 'mKCP',
          final other => other.toUpperCase(),
        };
        if (networkName.isNotEmpty) parts.add(networkName);
        if (tls.security == 'reality') {
          parts.add('REALITY');
        } else if (tls.security == 'tls') {
          parts.add('TLS');
        }
        if (flow.startsWith('xtls-rprx-vision')) parts.add('Vision');
      case ProxyProtocol.hysteria2:
        if (hysteria.obfsType.isNotEmpty) {
          parts.add(hysteria.obfsType[0].toUpperCase() + hysteria.obfsType.substring(1));
        }
        if (hysteria.hopPorts.isNotEmpty) parts.add('port hopping');
      case ProxyProtocol.shadowsocks:
        if (method.isNotEmpty) parts.add(method);
      default:
        break;
    }
    return parts.join(' · ');
  }

  /// Why this node can't be used with current Xray-core, if anything.
  String? get unsupportedReason {
    if (proto == ProxyProtocol.vless || proto == ProxyProtocol.vmess || proto == ProxyProtocol.trojan) {
      final net = TransportSettings.normalize(transport.network);
      if (const ['h2', 'http', 'h3', 'quic'].contains(net)) {
        return tr('The {0} transport was removed from Xray-core (use XHTTP instead).', [net.toUpperCase()]);
      }
      if (!TransportSettings.supportedNetworks.contains(net)) return tr('Unknown transport “{0}”.', [net]);
    }
    return null;
  }

  /// Identity used to keep node IDs stable across subscription refreshes.
  String get identityKey => [proto.name, address.toLowerCase(), '$port', uuid, password, name].join('|');

  /// Identity ignoring the display name, used as a second-chance match.
  String get serverKey => [
        proto.name,
        address.toLowerCase(),
        '$port',
        uuid,
        password,
        TransportSettings.normalize(transport.network),
        transport.path,
        transport.serviceName,
      ].join('|');
}

class ProxySubscription {
  String id = newId();
  String name = '';
  String url = '';
  bool enabled = true;

  /// Automatic refresh interval in hours (0 = manual only).
  int autoUpdateHours = 12;

  /// Optional per-subscription User-Agent (empty = global default).
  String userAgent = '';

  /// Optional regular expressions applied to node names.
  String includeFilter = '';
  String excludeFilter = '';

  /// Fetch through the running proxy (desktop, while connected) instead of directly.
  bool updateViaProxy = false;
  DateTime? lastUpdated;
  String? lastError;
  int? uploadBytes;
  int? downloadBytes;
  int? totalBytes;
  DateTime? expiresAt;

  ProxySubscription();

  int? get usedBytes =>
      (uploadBytes == null && downloadBytes == null) ? null : (uploadBytes ?? 0) + (downloadBytes ?? 0);

  factory ProxySubscription.fromJson(Json j) => ProxySubscription()
    ..id = jStr(j, 'id', newId())
    ..name = jStr(j, 'name')
    ..url = jStr(j, 'url')
    ..enabled = jBool(j, 'enabled', true)
    ..autoUpdateHours = jInt(j, 'autoUpdateHours', 12)
    ..userAgent = jStr(j, 'userAgent')
    ..includeFilter = jStr(j, 'includeFilter')
    ..excludeFilter = jStr(j, 'excludeFilter')
    ..updateViaProxy = jBool(j, 'updateViaProxy', false)
    ..lastUpdated = jDate(j, 'lastUpdated')
    ..lastError = jStrOpt(j, 'lastError')
    ..uploadBytes = jIntOpt(j, 'uploadBytes')
    ..downloadBytes = jIntOpt(j, 'downloadBytes')
    ..totalBytes = jIntOpt(j, 'totalBytes')
    ..expiresAt = jDate(j, 'expiresAt');

  Json toJson() => {
        'id': id,
        'name': name,
        'url': url,
        'enabled': enabled,
        'autoUpdateHours': autoUpdateHours,
        'userAgent': userAgent,
        'includeFilter': includeFilter,
        'excludeFilter': excludeFilter,
        'updateViaProxy': updateViaProxy,
        if (lastUpdated != null) 'lastUpdated': isoDate(lastUpdated!),
        if (lastError != null) 'lastError': lastError,
        if (uploadBytes != null) 'uploadBytes': uploadBytes,
        if (downloadBytes != null) 'downloadBytes': downloadBytes,
        if (totalBytes != null) 'totalBytes': totalBytes,
        if (expiresAt != null) 'expiresAt': isoDate(expiresAt!),
      };

  ProxySubscription copy() => ProxySubscription.fromJson(toJson());
}

/// An ordered proxy chain: traffic enters `hops.first` and leaves for the internet from `hops.last`.
/// With a [strategy] it's a group instead: Xray's balancer sends traffic through one of `hops`
/// and moves to another when its health checks fail.
class ProxyChain {
  String id = newId();
  String name = '';
  List<String> hops = [];

  /// Xray balancer strategy for a group, one of [strategies]; empty for a chain.
  String strategy = '';

  static const strategies = ['leastPing', 'leastLoad', 'roundRobin', 'random'];

  bool get isGroup => strategy.isNotEmpty;

  /// How a group picks its server, in words.
  static String strategyTitle(String strategy) => switch (strategy) {
        'leastPing' => tr('Lowest delay'),
        'leastLoad' => tr('Most stable'),
        'roundRobin' => tr('Take turns'),
        'random' => tr('Random'),
        _ => strategy,
      };

  String get title => name.isNotEmpty ? name : (isGroup ? tr('Group') : tr('Chain'));

  /// `⇄` for a group, `⛓` for a chain.
  String get symbol => isGroup ? '⇄' : '⛓';

  /// Hop IDs referenced by this chain/group that no longer exist in [store].
  List<String> missingHopIds(AppStore store) => [
        for (final id in hops)
          if (store.node(id) == null) id,
      ];

  /// True when a sequential chain is missing one or more hops (or has none left) and needs replacement.
  bool isIncompleteIn(AppStore store) => !isGroup && (hops.isEmpty || hops.any((id) => store.node(id) == null));

  ProxyChain();

  factory ProxyChain.fromJson(Json j) => ProxyChain()
    ..id = jStr(j, 'id', newId())
    ..name = jStr(j, 'name')
    ..hops = jStrList(j, 'hops')
    ..strategy = jStr(j, 'strategy');

  Json toJson() => {'id': id, 'name': name, 'hops': hops, if (isGroup) 'strategy': strategy};

  ProxyChain copy() => ProxyChain.fromJson(toJson());
}

enum TargetKind { node, chain, auto }

/// What the "proxy" outbound points at: a server, a chain/group, or Auto (fastest).
class Target {
  const Target.node(this.id) : kind = TargetKind.node;
  const Target.chain(this.id) : kind = TargetKind.chain;
  const Target.auto([this.id = '']) : kind = TargetKind.auto;

  final TargetKind kind;
  final String id;

  bool get isNode => kind == TargetKind.node;
  bool get isChain => kind == TargetKind.chain;
  bool get isAuto => kind == TargetKind.auto;

  @override
  bool operator ==(Object other) => other is Target && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  /// Swift's Codable form: `{"node": {"_0": "<id>"}}`.
  Json toJson() => {
        kind.name: {'_0': id}
      };

  static Target? fromJson(Object? value) {
    if (value is! Map) return null;
    for (final kind in TargetKind.values) {
      final inner = value[kind.name];
      if (inner is Map && inner['_0'] is String) {
        final id = inner['_0'] as String;
        return switch (kind) {
          TargetKind.node => Target.node(id),
          TargetKind.chain => Target.chain(id),
          TargetKind.auto => Target.auto(id),
        };
      }
    }
    return null;
  }
}

enum RoutingMode {
  rule('Rules'),
  global('Global'),
  direct('Direct');

  const RoutingMode(this.title);
  final String title;

  static RoutingMode parse(Object? value) =>
      values.firstWhere((m) => m.name == value, orElse: () => RoutingMode.rule);
}

enum RuleOutboundKind { proxy, direct, block, node, chain }

/// Where a routing rule sends matching traffic.
class RuleOutbound {
  const RuleOutbound._(this.kind) : id = null;
  const RuleOutbound.node(String this.id) : kind = RuleOutboundKind.node;
  const RuleOutbound.chain(String this.id) : kind = RuleOutboundKind.chain;

  static const proxy = RuleOutbound._(RuleOutboundKind.proxy);
  static const direct = RuleOutbound._(RuleOutboundKind.direct);
  static const block = RuleOutbound._(RuleOutboundKind.block);

  final RuleOutboundKind kind;
  final String? id;

  @override
  bool operator ==(Object other) => other is RuleOutbound && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);

  Json toJson() => {
        kind.name: id == null ? <String, dynamic>{} : {'_0': id}
      };

  static RuleOutbound fromJson(Object? value) {
    if (value is Map) {
      for (final kind in RuleOutboundKind.values) {
        final inner = value[kind.name];
        if (inner is! Map) continue;
        switch (kind) {
          case RuleOutboundKind.proxy:
            return proxy;
          case RuleOutboundKind.direct:
            return direct;
          case RuleOutboundKind.block:
            return block;
          case RuleOutboundKind.node:
            if (inner['_0'] is String) return RuleOutbound.node(inner['_0'] as String);
          case RuleOutboundKind.chain:
            if (inner['_0'] is String) return RuleOutbound.chain(inner['_0'] as String);
        }
      }
    }
    return direct;
  }
}

class RoutingRule {
  String id = newId();
  String name = '';
  bool enabled = true;

  /// Domain matchers: domain:, full:, keyword:, regexp:, geosite:, ext:. Bare domains mean `domain:`.
  List<String> domains = [];

  /// IP matchers: CIDR, geoip:, ext:.
  List<String> ips = [];

  /// e.g. "443", "1000-2000", "53,443"
  String ports = '';

  /// "", "tcp", "udp" or "tcp,udp"
  String network = '';

  /// Sniffed protocols: http, tls, quic, bittorrent.
  List<String> protocols = [];

  /// Process names / absolute paths (Xray `process` matcher).
  List<String> processes = [];
  RuleOutbound outbound = RuleOutbound.direct;

  RoutingRule();

  bool get isEmpty =>
      domains.isEmpty &&
      ips.isEmpty &&
      ports.trim().isEmpty &&
      network.trim().isEmpty &&
      protocols.isEmpty &&
      processes.isEmpty;

  factory RoutingRule.fromJson(Json j) => RoutingRule()
    ..id = jStr(j, 'id', newId())
    ..name = jStr(j, 'name')
    ..enabled = jBool(j, 'enabled', true)
    ..domains = jStrList(j, 'domains')
    ..ips = jStrList(j, 'ips')
    ..ports = jStr(j, 'ports')
    ..network = jStr(j, 'network')
    ..protocols = jStrList(j, 'protocols')
    ..processes = jStrList(j, 'processes')
    ..outbound = RuleOutbound.fromJson(j['outbound']);

  Json toJson() => {
        'id': id,
        'name': name,
        'enabled': enabled,
        'domains': domains,
        'ips': ips,
        'ports': ports,
        'network': network,
        'protocols': protocols,
        'processes': processes,
        'outbound': outbound.toJson(),
      };

  RoutingRule copy() => RoutingRule.fromJson(toJson());
}

class RoutingSettings {
  RoutingMode mode = RoutingMode.rule;

  /// AsIs, IPIfNonMatch, IPOnDemand
  String domainStrategy = 'IPIfNonMatch';
  bool bypassLAN = true;
  bool bypassIran = true;
  bool blockAds = false;

  /// Blocks UDP/443 so browsers fall back from QUIC to TCP (often faster over a proxy).
  bool blockQUIC = false;
  List<RoutingRule> rules = [];

  RoutingSettings();

  factory RoutingSettings.fromJson(Json j) => RoutingSettings()
    ..mode = RoutingMode.parse(j['mode'])
    ..domainStrategy = jStr(j, 'domainStrategy', 'IPIfNonMatch')
    ..bypassLAN = jBool(j, 'bypassLAN', true)
    ..bypassIran = jBool(j, 'bypassIran', true)
    ..blockAds = jBool(j, 'blockAds', false)
    ..blockQUIC = jBool(j, 'blockQUIC', false)
    ..rules = jObjList(j, 'rules').map(RoutingRule.fromJson).toList();

  Json toJson() => {
        'mode': mode.name,
        'domainStrategy': domainStrategy,
        'bypassLAN': bypassLAN,
        'bypassIran': bypassIran,
        'blockAds': blockAds,
        'blockQUIC': blockQUIC,
        'rules': rules.map((r) => r.toJson()).toList(),
      };
}

class DNSSettings {
  bool forwardToProxy = false;

  /// Used for everything that goes through the proxy.
  String remoteServer = 'https://1.1.1.1/dns-query';

  /// Used for domains that are routed direct (e.g. Iranian sites). "localhost" = system resolver.
  String directServer = 'localhost';

  /// UseIP, UseIPv4, UseIPv6
  String queryStrategy = 'UseIPv4';

  /// Lines of "domain address".
  String hosts = '';

  DNSSettings();

  factory DNSSettings.fromJson(Json j) => DNSSettings()
    ..forwardToProxy = jBool(j, 'forwardToProxy', false)
    ..remoteServer = jStr(j, 'remoteServer', 'https://1.1.1.1/dns-query')
    ..directServer = jStr(j, 'directServer', 'localhost')
    ..queryStrategy = jStr(j, 'queryStrategy', 'UseIPv4')
    ..hosts = jStr(j, 'hosts');

  Json toJson() => {
        'forwardToProxy': forwardToProxy,
        'remoteServer': remoteServer,
        'directServer': directServer,
        'queryStrategy': queryStrategy,
        'hosts': hosts,
      };
}

/// TLS ClientHello fragmentation (Xray FinalMask "fragment").
class FragmentSettings {
  bool enabled = false;

  /// "tlshello" or a write range like "1-3".
  String packets = 'tlshello';

  /// Comma separated ranges (bytes).
  String lengths = '100-200';

  /// Comma separated ranges (milliseconds).
  String delays = '10-20';

  FragmentSettings();

  factory FragmentSettings.fromJson(Json j) => FragmentSettings()
    ..enabled = jBool(j, 'enabled', false)
    ..packets = jStr(j, 'packets', 'tlshello')
    ..lengths = jStr(j, 'lengths', '100-200')
    ..delays = jStr(j, 'delays', '10-20');

  Json toJson() => {'enabled': enabled, 'packets': packets, 'lengths': lengths, 'delays': delays};
}

class MuxSettings {
  bool enabled = false;
  int concurrency = 8;
  int xudpConcurrency = 16;

  /// reject, allow, skip
  String xudpProxyUDP443 = 'reject';

  MuxSettings();

  factory MuxSettings.fromJson(Json j) => MuxSettings()
    ..enabled = jBool(j, 'enabled', false)
    ..concurrency = jInt(j, 'concurrency', 8)
    ..xudpConcurrency = jInt(j, 'xudpConcurrency', 16)
    ..xudpProxyUDP443 = jStr(j, 'xudpProxyUDP443', 'reject');

  Json toJson() => {
        'enabled': enabled,
        'concurrency': concurrency,
        'xudpConcurrency': xudpConcurrency,
        'xudpProxyUDP443': xudpProxyUDP443,
      };
}

/// One extra mixed (SOCKS5 + HTTP) port pinned to a specific server, chain, or group.
class MixedPort {
  String id = newId();
  int port = 10810;
  String listenAddress = '';
  Target target = const Target.node('');
  bool enabled = true;

  MixedPort();

  factory MixedPort.fromJson(Json j) => MixedPort()
    ..id = jStr(j, 'id', newId())
    ..port = jInt(j, 'port', 10810)
    ..listenAddress = jStr(j, 'listenAddress')
    ..target = Target.fromJson(j['target']) ?? const Target.node('')
    ..enabled = jBool(j, 'enabled', true);

  Json toJson() => {
        'id': id,
        'port': port,
        if (listenAddress.trim().isNotEmpty) 'listenAddress': listenAddress.trim(),
        'target': target.toJson(),
        'enabled': enabled,
      };
}

/// Local inbounds.
class InboundSettings {
  int socksPort = 10808;
  int httpPort = 10809;

  /// Listen on 0.0.0.0 so other devices on the LAN can use this computer as a proxy.
  bool allowLAN = false;
  bool sniffing = true;

  /// debug, info, warning, error, none
  String logLevel = 'warning';
  bool accessLog = false;
  List<MixedPort> mixedPorts = [];

  List<int> get listeningPorts => [
        socksPort,
        httpPort,
        for (final p in mixedPorts)
          if (p.enabled) p.port,
      ];

  InboundSettings();

  factory InboundSettings.fromJson(Json j) => InboundSettings()
    ..socksPort = jInt(j, 'socksPort', 10808)
    ..httpPort = jInt(j, 'httpPort', 10809)
    ..allowLAN = jBool(j, 'allowLAN', false)
    ..sniffing = jBool(j, 'sniffing', true)
    ..logLevel = jStr(j, 'logLevel', 'warning')
    ..accessLog = jBool(j, 'accessLog', false)
    ..mixedPorts = jObjList(j, 'mixedPorts').map(MixedPort.fromJson).toList();

  Json toJson() => {
        'socksPort': socksPort,
        'httpPort': httpPort,
        'allowLAN': allowLAN,
        'sniffing': sniffing,
        'logLevel': logLevel,
        'accessLog': accessLog,
        if (mixedPorts.isNotEmpty) 'mixedPorts': mixedPorts.map((p) => p.toJson()).toList(),
      };
}

class SystemProxySettings {
  bool enabled = true;
  bool setSOCKS = true;

  /// Hosts that bypass the system proxy.
  String bypass =
      '127.0.0.1, localhost, *.local, 169.254/16, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, ::1, fe80::/10';

  SystemProxySettings();

  factory SystemProxySettings.fromJson(Json j) {
    final defaults = SystemProxySettings();
    return defaults
      ..enabled = jBool(j, 'enabled', true)
      ..setSOCKS = jBool(j, 'setSOCKS', true)
      ..bypass = jStr(j, 'bypass', defaults.bypass);
  }

  Json toJson() => {'enabled': enabled, 'setSOCKS': setSOCKS, 'bypass': bypass};
}

class KillSwitchSettings {
  bool enabled = false;

  /// Allow traffic to private networks (printers, AirDrop, router admin, local DNS).
  bool allowLAN = true;

  /// Allow plain DNS (port 53) so server host names can still be resolved.
  bool allowDNS = true;

  /// Keep blocking after you disconnect, until the kill switch is turned off ("lockdown").
  bool keepOnDisconnect = false;

  KillSwitchSettings();

  factory KillSwitchSettings.fromJson(Json j) => KillSwitchSettings()
    ..enabled = jBool(j, 'enabled', false)
    ..allowLAN = jBool(j, 'allowLAN', true)
    ..allowDNS = jBool(j, 'allowDNS', true)
    ..keepOnDisconnect = jBool(j, 'keepOnDisconnect', false);

  Json toJson() => {
        'enabled': enabled,
        'allowLAN': allowLAN,
        'allowDNS': allowDNS,
        'keepOnDisconnect': keepOnDisconnect,
      };
}

/// TUN mode: a virtual network interface captures every app's IPv4 traffic, including apps that
/// ignore the system proxy (games, CLI tools, updaters).
class TunSettings {
  static const defaultInterfaceAddress = '198.18.0.1/30';
  static const defaultDNSAddress = '198.18.0.2';

  bool enabled = false;
  int mtu = 1500;

  /// Preferred utun interface; the next free utunN is used if it's taken.
  String interfaceName = 'utun217';

  /// IPv4 address and prefix assigned to the virtual interface.
  String interfaceAddress = defaultInterfaceAddress;

  /// IPv4 address used by the system resolver inside the TUN.
  String dnsAddress = defaultDNSAddress;

  /// Plain DNS servers used to look up server addresses. Empty = the network's own DNS.
  String bootstrapDNS = '';

  /// Per-app mode: apps sent through Xray by a TUN that starts on its own, while other apps
  /// keep the chosen capture mode. Xray `process` matchers: an absolute path, or a folder
  /// (ending in "/", a macOS .app bundle) whose every process matches.
  List<String> apps = [];

  TunSettings();

  /// "utun" followed by 1-4 digits.
  static bool isValidInterfaceName(String name) => RegExp(r'^utun\d{1,4}$').hasMatch(name);

  static bool isValidIPv4Address(String value) {
    final parts = value.trim().split('.');
    return parts.length == 4 && parts.every((part) {
      final number = int.tryParse(part);
      return number != null && number >= 0 && number <= 255;
    });
  }

  static bool isValidInterfaceAddress(String value) {
    final parts = value.trim().split('/');
    final prefix = parts.length == 2 ? int.tryParse(parts[1]) : null;
    return parts.length == 2 && isValidIPv4Address(parts[0]) && prefix != null && prefix >= 1 && prefix <= 31;
  }

  factory TunSettings.fromJson(Json j) => TunSettings()
    ..enabled = jBool(j, 'enabled', false)
    ..mtu = jInt(j, 'mtu', 1500)
    ..interfaceName = jStr(j, 'interfaceName', 'utun217')
    ..interfaceAddress = jStr(j, 'interfaceAddress', defaultInterfaceAddress)
    ..dnsAddress = jStr(j, 'dnsAddress', defaultDNSAddress)
    ..bootstrapDNS = jStr(j, 'bootstrapDNS')
    ..apps = jStrList(j, 'apps');

  Json toJson() =>
      {
        'enabled': enabled,
        'mtu': mtu,
        'interfaceName': interfaceName,
        'interfaceAddress': interfaceAddress,
        'dnsAddress': dnsAddress,
        'bootstrapDNS': bootstrapDNS,
        'apps': apps
      };
}

/// How traffic reaches Xray while connected (desktop).
enum CaptureMode {
  /// Apps that follow the system proxy settings.
  systemProxy('System Proxy'),

  /// Everything (TUN interface).
  tun('TUN'),

  /// Only apps pointed at the local ports by hand.
  manual('Manual');

  const CaptureMode(this.title);
  final String title;
}

/// Android: which apps the VPN takes. NoXray itself always stays outside.
enum VpnAppMode {
  all('All apps'),
  only('Only picked'),
  bypass('Bypass picked');

  const VpnAppMode(this.title);
  final String title;

  static VpnAppMode parse(Object? value) => values.firstWhere((m) => m.name == value, orElse: () => VpnAppMode.all);
}

enum GeoSource {
  loyalsoldier('Loyalsoldier (global, enhanced)'),
  chocolate4u('Chocolate4U (optimized for Iran)'),
  v2fly('v2fly (official)'),
  custom('Custom URLs');

  const GeoSource(this.title);
  final String title;

  static GeoSource parse(Object? value) =>
      values.firstWhere((s) => s.name == value, orElse: () => GeoSource.loyalsoldier);
}

class AppSettings {
  InboundSettings inbound = InboundSettings();
  SystemProxySettings systemProxy = SystemProxySettings();
  KillSwitchSettings killSwitch = KillSwitchSettings();
  TunSettings tun = TunSettings();
  DNSSettings dns = DNSSettings();
  FragmentSettings fragment = FragmentSettings();
  MuxSettings mux = MuxSettings();
  String latencyTestURL = 'https://www.gstatic.com/generate_204';
  int latencyTimeout = 6;
  String subscriptionUserAgent = 'v2rayN/7.0';
  /// Where a newly added subscription's own [ProxySubscription.updateViaProxy] switch starts.
  bool subscriptionsViaProxyByDefault = false;

  /// No longer used: each subscription has its own switch now (see [xrayPath] on why it's kept).
  bool updateSubscriptionsViaProxy = true;
  bool autoConnectOnLaunch = false;

  /// No glass, blur or shaders, for GPUs and drivers that draw a blank or black window.
  bool plainLook = false;

  /// Opt-in live hot-swap via Xray API so server/rule changes keep active connections open.
  bool hotSwap = false;

  /// Geo files for [GeoSource.custom].
  String geoipURL = '';
  String geositeURL = '';

  /// Download the geo files again once they are this many days old; 0 = only by hand.
  int geoUpdateDays = 7;

  /// JSON merged into the generated config (see XrayConfigBuilder.applyTemplate); empty = none.
  String configTemplate = '';
  bool autoReconnect = true;

  /// Android: connect with the last settings when the phone starts.
  bool startOnBoot = false;

  /// Android: automation apps (Tasker) may connect and disconnect through NoXray's intents.
  bool allowAutomation = false;

  /// Interface language: 'en' or 'fa' (Persian, right-to-left).
  String language = 'en';

  /// Android per-app VPN: the mode and the package names it applies to.
  VpnAppMode vpnAppMode = VpnAppMode.all;
  List<String> vpnApps = [];

  /// No longer used: NoXray only runs the core it ships with. Kept so state.json written by
  /// earlier builds still reads and round-trips unchanged.
  String xrayPath = '';
  GeoSource geoSource = GeoSource.loyalsoldier;

  /// No longer used (see [xrayPath]).
  bool includePrereleaseCores = false;

  /// No longer used: NoDelay's core rejects `allowInsecure` (see [xrayPath] on why it's kept).
  bool legacyAllowInsecure = false;

  AppSettings();

  /// TUN wins over the system proxy; the two are never applied together.
  CaptureMode get captureMode {
    if (tun.enabled) return CaptureMode.tun;
    return systemProxy.enabled ? CaptureMode.systemProxy : CaptureMode.manual;
  }

  set captureMode(CaptureMode mode) {
    tun.enabled = mode == CaptureMode.tun;
    systemProxy.enabled = mode == CaptureMode.systemProxy;
  }

  factory AppSettings.fromJson(Json j) => AppSettings()
    ..inbound = InboundSettings.fromJson(jObj(j, 'inbound'))
    ..systemProxy = SystemProxySettings.fromJson(jObj(j, 'systemProxy'))
    ..killSwitch = KillSwitchSettings.fromJson(jObj(j, 'killSwitch'))
    ..tun = TunSettings.fromJson(jObj(j, 'tun'))
    ..dns = DNSSettings.fromJson(jObj(j, 'dns'))
    ..fragment = FragmentSettings.fromJson(jObj(j, 'fragment'))
    ..mux = MuxSettings.fromJson(jObj(j, 'mux'))
    ..latencyTestURL = jStr(j, 'latencyTestURL', 'https://www.gstatic.com/generate_204')
    ..latencyTimeout = jInt(j, 'latencyTimeout', 6)
    ..subscriptionUserAgent = jStr(j, 'subscriptionUserAgent', 'v2rayN/7.0')
    ..subscriptionsViaProxyByDefault = jBool(j, 'subscriptionsViaProxyByDefault', false)
    ..updateSubscriptionsViaProxy = jBool(j, 'updateSubscriptionsViaProxy', true)
    ..autoConnectOnLaunch = jBool(j, 'autoConnectOnLaunch', false)
    ..plainLook = jBool(j, 'plainLook', false)
    ..hotSwap = jBool(j, 'hotSwap', false)
    ..autoReconnect = jBool(j, 'autoReconnect', true)
    ..startOnBoot = jBool(j, 'startOnBoot', false)
    ..allowAutomation = jBool(j, 'allowAutomation', false)
    ..language = jStr(j, 'language', 'en') == 'fa' ? 'fa' : 'en'
    ..vpnAppMode = VpnAppMode.parse(j['vpnAppMode'])
    ..vpnApps = jStrList(j, 'vpnApps')
    ..xrayPath = jStr(j, 'xrayPath')
    ..geoSource = GeoSource.parse(j['geoSource'])
    ..geoipURL = jStr(j, 'geoipURL')
    ..geositeURL = jStr(j, 'geositeURL')
    ..geoUpdateDays = jInt(j, 'geoUpdateDays', 7)
    ..configTemplate = jStr(j, 'configTemplate')
    ..includePrereleaseCores = jBool(j, 'includePrereleaseCores', false)
    ..legacyAllowInsecure = jBool(j, 'legacyAllowInsecure', false);

  Json toJson() => {
        'inbound': inbound.toJson(),
        'systemProxy': systemProxy.toJson(),
        'killSwitch': killSwitch.toJson(),
        'tun': tun.toJson(),
        'dns': dns.toJson(),
        'fragment': fragment.toJson(),
        'mux': mux.toJson(),
        'latencyTestURL': latencyTestURL,
        'latencyTimeout': latencyTimeout,
        'subscriptionUserAgent': subscriptionUserAgent,
        'subscriptionsViaProxyByDefault': subscriptionsViaProxyByDefault,
        'updateSubscriptionsViaProxy': updateSubscriptionsViaProxy,
        'autoConnectOnLaunch': autoConnectOnLaunch,
        'plainLook': plainLook,
        'hotSwap': hotSwap,
        'autoReconnect': autoReconnect,
        'startOnBoot': startOnBoot,
        'allowAutomation': allowAutomation,
        'language': language,
        'vpnAppMode': vpnAppMode.name,
        'vpnApps': vpnApps,
        'xrayPath': xrayPath,
        'geoSource': geoSource.name,
        'geoipURL': geoipURL,
        'geositeURL': geositeURL,
        'geoUpdateDays': geoUpdateDays,
        'configTemplate': configTemplate,
        'includePrereleaseCores': includePrereleaseCores,
        'legacyAllowInsecure': legacyAllowInsecure,
      };
}

/// Everything NoXray persists (state.json).
class AppStore {
  int version = 1;
  List<Node> nodes = [];
  List<ProxySubscription> subscriptions = [];
  List<ProxyChain> chains = [];
  RoutingSettings routing = RoutingSettings();
  AppSettings settings = AppSettings();
  Target? selected;

  AppStore();

  factory AppStore.fromJson(Json j) => AppStore()
    ..version = jInt(j, 'version', 1)
    ..nodes = jObjList(j, 'nodes').map(Node.fromJson).toList()
    ..subscriptions = jObjList(j, 'subscriptions').map(ProxySubscription.fromJson).toList()
    ..chains = jObjList(j, 'chains').map(ProxyChain.fromJson).toList()
    ..routing = RoutingSettings.fromJson(jObj(j, 'routing'))
    ..settings = AppSettings.fromJson(jObj(j, 'settings'))
    ..selected = Target.fromJson(j['selected']);

  Json toJson() => {
        'version': version,
        'nodes': nodes.map((n) => n.toJson()).toList(),
        'subscriptions': subscriptions.map((s) => s.toJson()).toList(),
        'chains': chains.map((c) => c.toJson()).toList(),
        'routing': routing.toJson(),
        'settings': settings.toJson(),
        if (selected != null) 'selected': selected!.toJson(),
      };

  AppStore copy() => AppStore.fromJson(deepCopy(toJson()));

  Node? node(String id) {
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  /// The Tailscale server that [target] is or, as a chain, ends in.
  Node? tailscaleIn(Target target) {
    final hops = target.isChain ? chain(target.id) : null;
    final last = target.isNode ? node(target.id) : (hops == null || hops.isGroup ? null : node(hops.hops.lastOrNull ?? ''));
    return last?.proto == ProxyProtocol.tailscale ? last : null;
  }

  ProxyChain? chain(String id) {
    for (final c in chains) {
      if (c.id == id) return c;
    }
    return null;
  }

  ProxySubscription? subscription(String id) {
    for (final s in subscriptions) {
      if (s.id == id) return s;
    }
    return null;
  }
}
