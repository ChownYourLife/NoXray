// Connections and DNS resolutions read from Xray's log, for the Connections page and its quick rules.

import 'dart:io';

/// One connection Xray accepted, e.g. from
/// `2026/12/09 20:55:36.690355 from 127.0.0.1:53422 accepted tcp:www.example.com:443 [http-in -> proxy]`.
class ConnectionEntry {
  ConnectionEntry({
    required this.time,
    required this.network,
    required this.host,
    required this.port,
    required this.inbound,
    required this.outbound,
    this.sourceHost,
    this.sourcePort,
    this.rawIp,
    this.app,
  });

  final DateTime time;
  final String network;
  final String host;
  final int port;
  final String inbound;

  /// The outbound tag Xray chose: proxy, direct, block, a rule's or a group member's (proxy.m1).
  final String outbound;

  /// Client address/port before entering Xray (e.g. 127.0.0.1:53422), used for app attribution.
  final String? sourceHost;
  final int? sourcePort;

  /// Original destination IP when [host] was filled in from Xray's DNS cache.
  final String? rawIp;

  /// Local application name resolved for [sourceHost]:[sourcePort], when known.
  String? app;

  ConnectionEntry withResolvedHost(String resolvedHost) => ConnectionEntry(
        time: time,
        network: network,
        host: resolvedHost,
        port: port,
        inbound: inbound,
        outbound: outbound,
        sourceHost: sourceHost,
        sourcePort: sourcePort,
        rawIp: rawIp ?? host,
        app: app,
      );

  static final _fromPrefix = RegExp(r'from\s+(\S+)\s+accepted\s+');
  static final _fromAddr = RegExp(r'^(\[[^\]]+\]|[^\s:]+):(\d+)$');
  static final _accepted = RegExp(
    // HTTP CONNECT uses `//host:port`, plain HTTP proxy may emit `http://host/path` with no port,
    // and dispatcher detours may use `->`, `>>`, or `==>`.
    r'accepted\s+(?:(tcp|udp):)?(https?://|//)?(\[[^\]]+\]|[^\s\[/:]+)(?::(\d+))?(?:/[^\s\[]*)?\s+\[([^\]]+?)\]',
  );
  static final _detour = RegExp(r'^((?:(?!->|>>|==>).)*?)\s*(?:->|>>|==>)\s*(?:.*\s*(?:->|>>|==>)\s*)?(\S+)\s*$');

  /// Null for non-connection lines and internal DNS queries (`from DNS accepted ...`).
  static ConnectionEntry? parse(String line, {DateTime? now}) {
    String? sourceHost;
    int? sourcePort;
    final fromMatch = _fromPrefix.firstMatch(line);
    if (fromMatch != null) {
      final fromToken = fromMatch[1]!;
      if (fromToken == 'DNS') return null;
      final addrMatch = _fromAddr.firstMatch(fromToken);
      if (addrMatch != null) {
        var src = addrMatch[1]!;
        if (src.startsWith('[') && src.endsWith(']')) {
          src = src.substring(1, src.length - 1);
        }
        sourceHost = src;
        sourcePort = int.tryParse(addrMatch[2]!);
      }
    }

    final m = _accepted.firstMatch(line);
    if (m == null) return null;

    final scheme = m[2];
    var host = m[3]!;
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }

    final portStr = m[4];
    final int port;
    if (portStr != null) {
      final parsed = int.tryParse(portStr);
      if (parsed == null) return null;
      port = parsed;
    } else if (scheme == 'http://') {
      port = 80;
    } else if (scheme == 'https://') {
      port = 443;
    } else {
      return null;
    }

    final detour = _detour.firstMatch(m[5]!);
    if (detour == null) return null;

    return ConnectionEntry(
      time: now ?? DateTime.now(),
      network: m[1] ?? 'tcp',
      host: host,
      port: port,
      inbound: detour[1]!.trim(),
      outbound: detour[2]!,
      sourceHost: sourceHost,
      sourcePort: sourcePort,
    );
  }
}

/// Returns a canonical RFC 5952 IP string, or null if [raw] is not a valid IP literal.
String? canonicalIp(String raw) {
  final parsed = InternetAddress.tryParse(raw);
  if (parsed == null) return null;
  return InternetAddress.fromRawAddress(parsed.rawAddress, type: parsed.type).address;
}

/// One DNS resolution emitted when `dnsLog: true`, e.g.
/// `Server got answer: claude.ai. -> [160.79.104.10] 18ms`.
class DnsLogEntry {
  const DnsLogEntry({required this.domain, required this.ips});

  final String domain;
  final List<String> ips;

  static final _line = RegExp(
    r'(?:got answer:|cache HIT:|cache OPTIMISTE:)\s+(\S+)\s+->\s+\[([^\]]*)\]',
  );

  static DnsLogEntry? parse(String line) {
    final m = _line.firstMatch(line);
    if (m == null) return null;

    var domain = m[1]!.trim().toLowerCase();
    while (domain.endsWith('.')) {
      domain = domain.substring(0, domain.length - 1);
    }
    if (domain.isEmpty || InternetAddress.tryParse(domain) != null) return null;

    final rawIps = m[2]!.trim();
    if (rawIps.isEmpty) return null;

    final ips = <String>[];
    for (final token in rawIps.split(RegExp(r'[\s,]+'))) {
      if (token.isEmpty) continue;
      final ip = canonicalIp(token);
      if (ip != null) ips.add(ip);
    }
    if (ips.isEmpty) return null;
    return DnsLogEntry(domain: domain, ips: ips);
  }
}

/// Bounded reverse-IP cache populated from Xray's DNS log so Connections shows domain names
/// even when clients dial the resolved IP directly (without TLS SNI or HTTP Host).
class DnsCache {
  DnsCache({this.maxDomains = 512, this.maxIps = 1024});

  final int maxDomains;
  final int maxIps;

  final _ipToDomain = <String, String>{};
  final _domainToIps = <String, Set<String>>{};

  int get ipCount => _ipToDomain.length;
  int get domainCount => _domainToIps.length;

  void record(String domain, Iterable<String> ips) {
    var d = domain.trim().toLowerCase();
    while (d.endsWith('.')) {
      d = d.substring(0, d.length - 1);
    }
    if (d.isEmpty) return;

    final domainIps = _domainToIps.remove(d) ?? <String>{};
    for (final rawIp in ips) {
      final ip = canonicalIp(rawIp);
      if (ip == null) continue;
      _ipToDomain.remove(ip);
      _ipToDomain[ip] = d;
      domainIps.add(ip);
    }
    if (domainIps.isEmpty) return;
    _domainToIps[d] = domainIps;

    while (_ipToDomain.length > maxIps) {
      final oldestIp = _ipToDomain.keys.first;
      final owner = _ipToDomain.remove(oldestIp);
      if (owner != null) {
        final set = _domainToIps[owner];
        set?.remove(oldestIp);
        if (set != null && set.isEmpty) _domainToIps.remove(owner);
      }
    }
    while (_domainToIps.length > maxDomains) {
      final oldestDomain = _domainToIps.keys.first;
      final ipsForDomain = _domainToIps.remove(oldestDomain);
      if (ipsForDomain != null) {
        for (final ip in ipsForDomain) {
          if (_ipToDomain[ip] == oldestDomain) _ipToDomain.remove(ip);
        }
      }
    }
  }

  /// Resolves [hostOrIp] to a domain if it is a known IP; otherwise returns null.
  String? lookup(String hostOrIp) {
    final ip = canonicalIp(hostOrIp);
    if (ip == null) return null;
    return _ipToDomain[ip];
  }

  /// Cached IPs associated with [domain], empty if none.
  Iterable<String> ipsFor(String domain) {
    var d = domain.trim().toLowerCase();
    while (d.endsWith('.')) {
      d = d.substring(0, d.length - 1);
    }
    return _domainToIps[d] ?? const [];
  }

  void clear() {
    _ipToDomain.clear();
    _domainToIps.clear();
  }
}
