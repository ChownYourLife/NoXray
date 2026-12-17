import 'dart:convert';

import 'models.dart';
import 'util.dart';

class ProxyLinkError implements Exception {
  ProxyLinkError(this.message);
  ProxyLinkError.malformed(String reason) : message = 'Malformed link: $reason.';
  ProxyLinkError.unsupported(String scheme) : message = 'Unsupported link type “$scheme://”.';
  final String message;
  @override
  String toString() => message;
}

/// The pieces of a `scheme://userinfo@host:port/path?query#fragment` link. Hand-rolled because
/// real-world links are often not valid URLs (raw emoji/Persian names, unescaped base64, port ranges).
class LinkParts {
  String scheme = '';
  String? userinfo;
  String host = '';
  String portString = '';
  String path = '';

  /// Keys are lower-cased; values are percent-decoded.
  Map<String, String> query = {};
  String fragment = '';

  LinkParts();
  LinkParts.withQuery(this.query);

  int? get port => int.tryParse(portString.leadingDigits);

  /// First non-empty value among the given (case-insensitive) keys.
  String q(List<String> keys) {
    for (final key in keys) {
      final value = query[key.toLowerCase()];
      if (value != null && value.trim().isNotEmpty) return value.trim();
    }
    return '';
  }
}

class ProxyLink {
  static const supportedSchemes = {
    'vless', 'vmess', 'trojan', 'ss', 'socks', 'socks5', 'hysteria2', 'hy2', 'wireguard', 'wg', //
  };

  /// Parses one share link into a node.
  static Node parse(String raw) {
    final link = raw.trim();
    final separator = link.indexOf('://');
    if (separator < 0) throw ProxyLinkError.malformed('missing “://”');
    final scheme = link.substring(0, separator).toLowerCase();
    return switch (scheme) {
      'vless' => _parseVless(link),
      'vmess' => _parseVmess(link),
      'trojan' => _parseTrojan(link),
      'ss' => _parseShadowsocks(link),
      'socks' || 'socks5' => _parseSocks(link),
      'hysteria2' || 'hy2' => _parseHysteria2(link),
      'wireguard' || 'wg' => _parseWireGuard(link),
      _ => throw ProxyLinkError.unsupported(scheme),
    };
  }

  /// Parses every link found in a block of text (one or more per line).
  static ({List<Node> nodes, List<String> failures}) parseMany(String text) {
    final nodes = <Node>[];
    final failures = <String>[];
    for (final rawLine in text.split(RegExp(r'\r\n|\r|\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || !line.contains('://')) continue;
      final candidates = '://'.allMatches(line).length > 1
          ? line.split(RegExp(r'\s+')).where((s) => s.contains('://')).toList()
          : [line];
      for (final candidate in candidates) {
        try {
          nodes.add(parse(candidate));
        } catch (e) {
          failures.add('${candidate.preview()} — $e');
        }
      }
    }
    return (nodes: nodes, failures: failures);
  }

  // MARK: Splitting

  static LinkParts split(String raw) {
    final link = raw.trim();
    final separator = link.indexOf('://');
    if (separator < 0) throw ProxyLinkError.malformed('missing “://”');
    final parts = LinkParts()..scheme = link.substring(0, separator).toLowerCase();
    var rest = link.substring(separator + 3);
    final hash = rest.indexOf('#');
    if (hash >= 0) {
      parts.fragment = Pct.decode(rest.substring(hash + 1)).trim();
      rest = rest.substring(0, hash);
    }
    final question = rest.indexOf('?');
    if (question >= 0) {
      parts.query = parseQuery(rest.substring(question + 1));
      rest = rest.substring(0, question);
    }
    var hostPart = rest;
    final at = rest.lastIndexOf('@');
    if (at >= 0) {
      parts.userinfo = rest.substring(0, at);
      hostPart = rest.substring(at + 1);
    }
    final slash = hostPart.indexOf('/');
    if (slash >= 0) {
      parts.path = hostPart.substring(slash);
      hostPart = hostPart.substring(0, slash);
    }
    final hp = splitHostPort(hostPart);
    parts.host = Pct.decode(hp.host).trim();
    parts.portString = hp.port;
    return parts;
  }

  static ({String host, String port}) splitHostPort(String s) {
    final value = s.trim();
    if (value.startsWith('[')) {
      final close = value.indexOf(']');
      if (close > 0) {
        final host = value.substring(1, close);
        final after = value.substring(close + 1);
        return (host: host, port: after.startsWith(':') ? after.substring(1) : '');
      }
    }
    final colon = value.lastIndexOf(':');
    if (colon >= 0) return (host: value.substring(0, colon), port: value.substring(colon + 1));
    return (host: value, port: '');
  }

  static Map<String, String> parseQuery(String query) {
    final result = <String, String>{};
    for (final pair in query.split('&')) {
      if (pair.isEmpty) continue;
      final eq = pair.indexOf('=');
      final rawKey = eq >= 0 ? pair.substring(0, eq) : pair;
      final key = Pct.decode(rawKey).trim().toLowerCase();
      final value = eq >= 0 ? Pct.decode(pair.substring(eq + 1)) : '';
      if (key.isNotEmpty) result[key] = value;
    }
    return result;
  }

  static bool isTruthy(String value) => const ['1', 'true', 'yes', 'on'].contains(value.toLowerCase());

  /// Normalizes certificate fingerprints to plain lower-case hex, comma separated.
  static String normalizePin(String value) => value
      .splitList(',;')
      .map((p) => p.replaceAll(':', '').replaceAll(' ', '').toLowerCase())
      .where((p) => p.isNotEmpty)
      .join(',');

  static void _fillEndpoint(Node node, LinkParts parts) {
    node.address = parts.host;
    if (node.address.isEmpty) throw ProxyLinkError.malformed('missing server address');
    final port = parts.port;
    if (port == null || port < 1 || port > 65535) {
      throw ProxyLinkError.malformed('invalid port “${parts.portString}”');
    }
    node.port = port;
  }

  /// Reads transport (type/path/host/...) and security (TLS/REALITY) parameters.
  static void _applyStreamParameters(LinkParts p, Node node, String defaultSecurity) {
    final t = TransportSettings();
    final type = p.q(['type', 'net', 'network']);
    t.network = TransportSettings.normalize(type.isEmpty ? 'tcp' : type);
    final header = p.q(['headertype', 'header']);
    t.headerType = header.isEmpty ? 'none' : header;
    t.host = p.q(['host']);
    t.path = p.q(['path']);
    t.serviceName = p.q(['servicename']);
    t.authority = p.q(['authority']);
    final mode = p.q(['mode']);
    switch (t.network) {
      case 'grpc':
        t.grpcMultiMode = mode.toLowerCase() == 'multi';
        if (t.serviceName.isEmpty && t.path.isNotEmpty) {
          t.serviceName = t.path.startsWith('/') ? t.path.substring(1) : t.path;
          t.path = '';
        }
      case 'xhttp':
        t.xhttpMode = mode;
        t.xhttpExtra = p.q(['extra']);
      case 'kcp':
        t.kcpSeed = p.q(['seed']);
        t.kcpMTU = int.tryParse(p.q(['mtu'])) ?? 0;
        t.kcpTTI = int.tryParse(p.q(['tti'])) ?? 0;
    }
    node.transport = t;

    final s = TLSSettings();
    var security = p.q(['security']).toLowerCase();
    if (security == 'xtls') security = 'tls';
    s.security = security.isEmpty ? defaultSecurity : security;
    s.sni = p.q(['sni', 'peer', 'servername']);
    s.alpn = p.q(['alpn']);
    s.fingerprint = p.q(['fp', 'fingerprint']);
    s.allowInsecure = isTruthy(p.q(['allowinsecure', 'insecure', 'allow_insecure', 'skip-cert-verify']));
    s.pinnedPeerCertSha256 = normalizePin(p.q(['pcs', 'pinnedpeercertsha256', 'pinsha256']));
    s.verifyPeerCertByName = p.q(['vcn', 'verifypeercertbyname']);
    s.echConfigList = p.q(['ech']);
    s.realityPublicKey = p.q(['pbk', 'publickey']);
    s.realityShortId = p.q(['sid', 'shortid']);
    s.realitySpiderX = p.q(['spx', 'spiderx']);
    s.realityMldsa65Verify = p.q(['pqv', 'mldsa65verify']);
    node.tls = s;
    node.finalmaskJSON = p.q(['fm', 'finalmask']);
  }

  static Node _parseVless(String link) {
    final p = split(link);
    final node = Node()..proto = ProxyProtocol.vless;
    node.uuid = Pct.decode(p.userinfo ?? '').trim();
    if (node.uuid.isEmpty) throw ProxyLinkError.malformed('missing user id');
    _fillEndpoint(node, p);
    final encryption = p.q(['encryption']);
    node.encryption = encryption.isEmpty ? 'none' : encryption;
    node.flow = p.q(['flow']);
    _applyStreamParameters(p, node, 'none');
    node.name = p.fragment;
    return node;
  }

  static Node _parseTrojan(String link) {
    final p = split(link);
    final node = Node()..proto = ProxyProtocol.trojan;
    node.password = Pct.decode(p.userinfo ?? '');
    if (node.password.isEmpty) throw ProxyLinkError.malformed('missing password');
    _fillEndpoint(node, p);
    _applyStreamParameters(p, node, 'tls');
    node.name = p.fragment;
    return node;
  }

  static Node _parseVmess(String rawLink) {
    final link = rawLink.trim();
    final body = link.substring('vmess://'.length);
    var payload = body;
    var fragment = '';
    final hash = payload.indexOf('#');
    if (hash >= 0) {
      fragment = Pct.decode(payload.substring(hash + 1)).trim();
      payload = payload.substring(0, hash);
    }
    var queryString = '';
    final question = payload.indexOf('?');
    if (question >= 0) {
      queryString = payload.substring(question + 1);
      payload = payload.substring(0, question);
    }

    final bytes = B64.decode(Pct.decode(payload));
    final decoded = bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
    // 1) v2rayN style: base64(JSON)
    if (decoded != null && decoded.trim().startsWith('{')) {
      final json = tryParseJson(decoded.trim());
      if (json is Map) {
        final node = _vmessFromJson(json.cast<String, dynamic>());
        if (node.name.isEmpty) node.name = fragment;
        return node;
      }
    }

    // 2) Shadowrocket style: base64(security:uuid@host:port)?remarks=...&obfs=websocket&tls=1
    if (decoded != null && decoded.contains('@')) {
      final at = decoded.lastIndexOf('@');
      final credentials = decoded.substring(0, at);
      final hp = splitHostPort(decoded.substring(at + 1));
      final node = Node()..proto = ProxyProtocol.vmess;
      final colon = credentials.indexOf(':');
      if (colon >= 0) {
        node.method = credentials.substring(0, colon);
        node.uuid = credentials.substring(colon + 1);
      } else {
        node.uuid = credentials;
        node.method = 'auto';
      }
      node.address = hp.host;
      final port = int.tryParse(hp.port);
      if (port == null || port < 1 || port > 65535 || node.address.isEmpty) {
        throw ProxyLinkError.malformed('invalid VMess endpoint');
      }
      node.port = port;
      final q = LinkParts.withQuery(parseQuery(queryString));
      final remarks = q.q(['remarks', 'remark']);
      node.name = remarks.isEmpty ? fragment : remarks;
      final obfs = q.q(['obfs']).toLowerCase();
      if (obfs == 'websocket' || obfs == 'ws') {
        node.transport.network = 'ws';
        node.transport.host = q.q(['obfsparam', 'host']);
        node.transport.path = q.q(['path']);
      } else if (obfs == 'grpc') {
        node.transport.network = 'grpc';
        node.transport.serviceName = q.q(['path', 'servicename']);
      }
      if (isTruthy(q.q(['tls']))) {
        node.tls.security = 'tls';
        node.tls.sni = q.q(['peer', 'sni']);
        node.tls.allowInsecure = isTruthy(q.q(['allowinsecure', 'insecure']));
      }
      return node;
    }

    // 3) Standard URL form: vmess://uuid@host:port?type=ws&security=tls#name
    if (body.contains('@')) {
      final p = split(link);
      final node = Node()..proto = ProxyProtocol.vmess;
      node.uuid = Pct.decode(p.userinfo ?? '').trim();
      if (node.uuid.isEmpty) throw ProxyLinkError.malformed('missing user id');
      _fillEndpoint(node, p);
      final encryption = p.q(['encryption']);
      node.method = encryption.isEmpty ? 'auto' : encryption;
      _applyStreamParameters(p, node, 'none');
      node.name = p.fragment;
      return node;
    }
    throw ProxyLinkError.malformed('unrecognized VMess format');
  }

  static Node _vmessFromJson(Json o) {
    String str(String key) {
      final v = o[key];
      if (v is String) return v.trim();
      if (v is int) return '$v';
      if (v is double) return '${v.round()}';
      if (v is bool) return v ? 'true' : 'false';
      if (v is Map || v is List) return jsonEncode(v);
      return '';
    }

    final node = Node()..proto = ProxyProtocol.vmess;
    node.name = str('ps');
    node.address = str('add');
    node.port = int.tryParse(str('port')) ?? 0;
    node.uuid = str('id');
    final security = str('scy');
    node.method = security.isEmpty ? 'auto' : security;
    if (node.address.isEmpty || node.uuid.isEmpty || node.port < 1 || node.port > 65535) {
      throw ProxyLinkError.malformed('VMess JSON is missing address, port or id');
    }

    final t = TransportSettings();
    t.network = TransportSettings.normalize(str('net'));
    final type = str('type');
    t.host = str('host');
    t.path = str('path');
    switch (t.network) {
      case 'grpc':
        t.serviceName = t.path;
        t.path = '';
        t.grpcMultiMode = type.toLowerCase() == 'multi';
        // v2rayN (and NoXray's own export) put the gRPC authority in "host".
        t.authority = str('authority').isEmpty ? t.host : str('authority');
        t.host = '';
      case 'kcp':
        t.headerType = type.isEmpty ? 'none' : type;
        t.kcpSeed = t.path;
        t.path = '';
      case 'tcp':
        t.headerType = type.isEmpty ? 'none' : type;
      case 'xhttp':
        t.xhttpMode = type == 'none' ? '' : type;
        t.xhttpExtra = str('extra');
    }
    node.transport = t;

    final s = TLSSettings();
    final tls = str('tls').toLowerCase();
    s.security = (tls == 'tls' || tls == 'reality') ? tls : 'none';
    s.sni = str('sni');
    s.alpn = str('alpn');
    s.fingerprint = str('fp');
    s.allowInsecure = isTruthy(str('allowInsecure')) || isTruthy(str('insecure'));
    s.pinnedPeerCertSha256 = normalizePin(str('pcs'));
    s.echConfigList = str('ech');
    s.realityPublicKey = str('pbk');
    s.realityShortId = str('sid');
    s.realitySpiderX = str('spx');
    node.tls = s;
    return node;
  }

  static Node _parseShadowsocks(String link) {
    final node = Node()..proto = ProxyProtocol.shadowsocks;
    var main = link.trim().substring('ss://'.length);
    final hash = main.indexOf('#');
    if (hash >= 0) {
      node.name = Pct.decode(main.substring(hash + 1)).trim();
      main = main.substring(0, hash);
    }
    var queryString = '';
    final question = main.indexOf('?');
    if (question >= 0) {
      queryString = main.substring(question + 1);
      main = main.substring(0, question);
    }
    while (main.endsWith('/')) {
      main = main.substring(0, main.length - 1);
    }
    final plugin = parseQuery(queryString)['plugin'];
    if (plugin != null && plugin.trim().isNotEmpty) {
      throw ProxyLinkError.malformed('Shadowsocks plugin “${plugin.split(';').first}” isn\'t supported by Xray');
    }

    String credentials;
    String hostPort;
    final at = main.lastIndexOf('@');
    if (at >= 0) {
      final userinfo = Pct.decode(main.substring(0, at));
      hostPort = main.substring(at + 1);
      if (userinfo.contains(':')) {
        credentials = userinfo;
      } else {
        final decoded = B64.decodeString(userinfo);
        if (decoded == null) throw ProxyLinkError.malformed('can\'t decode Shadowsocks credentials');
        credentials = decoded;
      }
    } else {
      // Legacy: ss://base64(method:password@host:port)
      final decoded = B64.decodeString(Pct.decode(main));
      final at2 = decoded?.lastIndexOf('@') ?? -1;
      if (decoded == null || at2 < 0) throw ProxyLinkError.malformed('can\'t decode Shadowsocks link');
      credentials = decoded.substring(0, at2);
      hostPort = decoded.substring(at2 + 1);
    }
    final colon = credentials.indexOf(':');
    if (colon < 0) throw ProxyLinkError.malformed('Shadowsocks credentials must be method:password');
    node.method = credentials.substring(0, colon).trim().toLowerCase();
    node.password = credentials.substring(colon + 1);
    final hp = splitHostPort(hostPort);
    node.address = Pct.decode(hp.host).trim();
    final port = int.tryParse(hp.port.trim());
    if (node.address.isEmpty || port == null || port < 1 || port > 65535) {
      throw ProxyLinkError.malformed('invalid Shadowsocks endpoint');
    }
    node.port = port;
    if (node.method.isEmpty || node.password.isEmpty) {
      throw ProxyLinkError.malformed('missing Shadowsocks method or password');
    }
    return node;
  }

  static Node _parseSocks(String link) {
    final p = split(link);
    final node = Node()..proto = ProxyProtocol.socks;
    _fillEndpoint(node, p);
    final userinfo = p.userinfo;
    if (userinfo != null && userinfo.isNotEmpty) {
      var credentials = Pct.decode(userinfo);
      if (!credentials.contains(':')) credentials = B64.decodeString(credentials) ?? credentials;
      final colon = credentials.indexOf(':');
      if (colon >= 0) {
        node.username = credentials.substring(0, colon);
        node.password = credentials.substring(colon + 1);
      } else {
        node.username = credentials;
      }
    }
    node.name = p.fragment;
    return node;
  }

  static Node _parseHysteria2(String link) {
    final p = split(link);
    final node = Node()..proto = ProxyProtocol.hysteria2;
    node.password = Pct.decode(p.userinfo ?? '');
    node.address = p.host;
    if (node.address.isEmpty) throw ProxyLinkError.malformed('missing server address');
    final portSpec = p.portString.trim();
    if (portSpec.isEmpty) {
      node.port = 443;
    } else {
      final port = int.tryParse(portSpec.leadingDigits);
      if (port == null || port < 1 || port > 65535) throw ProxyLinkError.malformed('invalid port “$portSpec”');
      node.port = port;
      if (portSpec.contains(',') || portSpec.contains('-')) node.hysteria.hopPorts = portSpec;
    }
    final mport = p.q(['mport', 'ports']);
    if (mport.isNotEmpty) node.hysteria.hopPorts = mport;
    node.hysteria.hopInterval = int.tryParse(p.q(['hopinterval', 'hop-interval', 'hop_interval']).digitsOnly) ?? 0;
    node.hysteria.obfsType = p.q(['obfs']).toLowerCase();
    node.hysteria.obfsPassword = p.q(['obfs-password', 'obfspassword', 'obfs_password']);
    node.hysteria.upMbps = int.tryParse(p.q(['upmbps', 'up']).digitsOnly) ?? 0;
    node.hysteria.downMbps = int.tryParse(p.q(['downmbps', 'down']).digitsOnly) ?? 0;

    final s = TLSSettings()..security = 'tls';
    s.sni = p.q(['sni', 'peer']);
    s.alpn = p.q(['alpn']);
    s.allowInsecure = isTruthy(p.q(['insecure', 'allowinsecure']));
    s.pinnedPeerCertSha256 = normalizePin(p.q(['pinsha256', 'pcs']));
    s.verifyPeerCertByName = p.q(['vcn']);
    s.echConfigList = p.q(['ech']);
    node.tls = s;
    node.finalmaskJSON = p.q(['fm', 'finalmask']);
    node.name = p.fragment;
    return node;
  }

  static Node _parseWireGuard(String link) {
    final p = split(link);
    final node = Node()..proto = ProxyProtocol.wireguard;
    _fillEndpoint(node, p);
    final w = WireGuardSettings();
    w.secretKey = Pct.decode(p.userinfo ?? '').trim();
    if (w.secretKey.isEmpty) w.secretKey = p.q(['privatekey', 'secretkey']);
    w.publicKey = p.q(['publickey', 'peer_public_key', 'pbk']);
    w.preSharedKey = p.q(['presharedkey', 'psk']);
    w.addresses = p.q(['address', 'addresses', 'ip']);
    w.reserved = p.q(['reserved']);
    w.mtu = int.tryParse(p.q(['mtu'])) ?? 1420;
    w.keepAlive = int.tryParse(p.q(['keepalive'])) ?? 0;
    node.wireguard = w;
    if (w.secretKey.isEmpty || w.publicKey.isEmpty) {
      throw ProxyLinkError.malformed('WireGuard link needs a private key and the peer public key');
    }
    node.name = p.fragment;
    return node;
  }

  // MARK: Export

  /// Whether [export] gives a link for this node, without making it.
  static bool canExport(Node node) =>
      !const {ProxyProtocol.http, ProxyProtocol.tailscale, ProxyProtocol.custom}.contains(node.proto);

  /// Builds a share link for a node (null for protocols without a standard link format).
  static String? export(Node node) {
    final host = node.address.contains(':') ? '[${node.address}]' : node.address;
    final name = Pct.encode(node.name);
    switch (node.proto) {
      case ProxyProtocol.vless:
        final q = <(String, String)>[('encryption', node.encryption.isEmpty ? 'none' : node.encryption)];
        if (node.flow.isNotEmpty) q.add(('flow', node.flow));
        q.addAll(_streamQuery(node));
        return 'vless://${Pct.encode(node.uuid)}@$host:${node.port}?${_queryString(q)}#$name';
      case ProxyProtocol.trojan:
        return 'trojan://${Pct.encode(node.password)}@$host:${node.port}?${_queryString(_streamQuery(node))}#$name';
      case ProxyProtocol.vmess:
        return 'vmess://${B64.encode(jsonEncode(_vmessJson(node)))}';
      case ProxyProtocol.shadowsocks:
        return 'ss://${B64.encodeUrlSafe('${node.method}:${node.password}')}@$host:${node.port}#$name';
      case ProxyProtocol.socks:
        if (node.username.isEmpty) return 'socks://$host:${node.port}#$name';
        return 'socks://${B64.encodeUrlSafe('${node.username}:${node.password}')}@$host:${node.port}#$name';
      case ProxyProtocol.hysteria2:
        final q = <(String, String)>[];
        if (node.tls.sni.isNotEmpty) q.add(('sni', node.tls.sni));
        if (node.tls.alpn.isNotEmpty) q.add(('alpn', node.tls.alpn));
        if (node.hysteria.obfsType.isNotEmpty) {
          q.add(('obfs', node.hysteria.obfsType));
          q.add(('obfs-password', node.hysteria.obfsPassword));
        }
        if (node.tls.pinnedPeerCertSha256.isNotEmpty) q.add(('pinSHA256', node.tls.pinnedPeerCertSha256));
        if (node.tls.allowInsecure) q.add(('insecure', '1'));
        if (node.tls.verifyPeerCertByName.isNotEmpty) q.add(('vcn', node.tls.verifyPeerCertByName));
        if (node.hysteria.hopPorts.isNotEmpty) q.add(('mport', node.hysteria.hopPorts));
        if (node.hysteria.hopInterval > 0) q.add(('hopinterval', '${node.hysteria.hopInterval}'));
        if (node.hysteria.upMbps > 0) q.add(('upmbps', '${node.hysteria.upMbps}'));
        if (node.hysteria.downMbps > 0) q.add(('downmbps', '${node.hysteria.downMbps}'));
        if (node.tls.echConfigList.isNotEmpty) q.add(('ech', node.tls.echConfigList));
        if (node.finalmaskJSON.isNotEmpty) q.add(('fm', node.finalmaskJSON));
        final query = q.isEmpty ? '' : '?${_queryString(q)}';
        return 'hysteria2://${Pct.encode(node.password)}@$host:${node.port}/$query#$name';
      case ProxyProtocol.wireguard:
        final w = node.wireguard;
        final q = <(String, String)>[('publickey', w.publicKey)];
        if (w.addresses.isNotEmpty) q.add(('address', w.addresses.replaceAll(' ', '')));
        if (w.reserved.isNotEmpty) q.add(('reserved', w.reserved.replaceAll(' ', '')));
        if (w.preSharedKey.isNotEmpty) q.add(('presharedkey', w.preSharedKey));
        q.add(('mtu', '${w.mtu}'));
        if (w.keepAlive > 0) q.add(('keepalive', '${w.keepAlive}'));
        return 'wireguard://${Pct.encode(w.secretKey)}@$host:${node.port}?${_queryString(q)}#$name';
      case ProxyProtocol.http || ProxyProtocol.tailscale || ProxyProtocol.custom:
        return null;
    }
  }

  static String _queryString(List<(String, String)> pairs) =>
      pairs.map((p) => '${p.$1}=${Pct.encode(p.$2)}').join('&');

  /// type/security/... parameters shared by VLESS, Trojan and URL-style VMess.
  static List<(String, String)> _streamQuery(Node node) {
    final q = <(String, String)>[];
    final t = node.transport;
    final s = node.tls;
    q.add(('security', s.security.isEmpty ? 'none' : s.security));
    if (s.security == 'tls' || s.security == 'reality') {
      if (s.sni.isNotEmpty) q.add(('sni', s.sni));
      q.add(('fp', s.fingerprint.isEmpty ? 'chrome' : s.fingerprint));
      if (s.alpn.isNotEmpty) q.add(('alpn', s.alpn));
    }
    if (s.security == 'tls') {
      if (s.echConfigList.isNotEmpty) q.add(('ech', s.echConfigList));
      if (s.pinnedPeerCertSha256.isNotEmpty) q.add(('pcs', s.pinnedPeerCertSha256));
      if (s.verifyPeerCertByName.isNotEmpty) q.add(('vcn', s.verifyPeerCertByName));
      if (s.allowInsecure) q.add(('allowInsecure', '1'));
    }
    if (s.security == 'reality') {
      q.add(('pbk', s.realityPublicKey));
      if (s.realityShortId.isNotEmpty) q.add(('sid', s.realityShortId));
      if (s.realitySpiderX.isNotEmpty) q.add(('spx', s.realitySpiderX));
      if (s.realityMldsa65Verify.isNotEmpty) q.add(('pqv', s.realityMldsa65Verify));
    }
    final network = TransportSettings.normalize(t.network);
    q.add(('type', network));
    switch (network) {
      case 'tcp':
        if (t.headerType == 'http') {
          q.add(('headerType', 'http'));
          if (t.host.isNotEmpty) q.add(('host', t.host));
          if (t.path.isNotEmpty) q.add(('path', t.path));
        }
      case 'ws' || 'httpupgrade':
        if (t.host.isNotEmpty) q.add(('host', t.host));
        q.add(('path', t.path.isEmpty ? '/' : t.path));
      case 'xhttp':
        if (t.host.isNotEmpty) q.add(('host', t.host));
        q.add(('path', t.path.isEmpty ? '/' : t.path));
        if (t.xhttpMode.isNotEmpty) q.add(('mode', t.xhttpMode));
        if (t.xhttpExtra.isNotEmpty) q.add(('extra', t.xhttpExtra));
      case 'grpc':
        q.add(('serviceName', t.serviceName));
        q.add(('mode', t.grpcMultiMode ? 'multi' : 'gun'));
        if (t.authority.isNotEmpty) q.add(('authority', t.authority));
      case 'kcp':
        if (t.headerType != 'none' && t.headerType.isNotEmpty) q.add(('headerType', t.headerType));
        if (t.kcpSeed.isNotEmpty) q.add(('seed', t.kcpSeed));
        if (t.kcpMTU > 0) q.add(('mtu', '${t.kcpMTU}'));
        if (t.kcpTTI > 0) q.add(('tti', '${t.kcpTTI}'));
    }
    if (node.finalmaskJSON.isNotEmpty) q.add(('fm', node.finalmaskJSON));
    return q;
  }

  /// v2rayN-compatible VMess JSON.
  static Json _vmessJson(Node node) {
    final t = node.transport;
    final network = TransportSettings.normalize(t.network);
    final o = <String, dynamic>{
      'v': '2',
      'ps': node.name,
      'add': node.address,
      'port': '${node.port}',
      'id': node.uuid,
      'aid': '0',
      'scy': node.method.isEmpty ? 'auto' : node.method,
      'net': network,
    };
    switch (network) {
      case 'grpc':
        o['type'] = t.grpcMultiMode ? 'multi' : 'gun';
        o['path'] = t.serviceName;
        o['host'] = t.authority;
      case 'kcp':
        o['type'] = t.headerType.isEmpty ? 'none' : t.headerType;
        o['path'] = t.kcpSeed;
        o['host'] = '';
      case 'xhttp':
        o['type'] = t.xhttpMode.isEmpty ? 'auto' : t.xhttpMode;
        o['host'] = t.host;
        o['path'] = t.path;
        if (t.xhttpExtra.isNotEmpty) o['extra'] = t.xhttpExtra;
      default:
        o['type'] = t.headerType.isEmpty ? 'none' : t.headerType;
        o['host'] = t.host;
        o['path'] = t.path;
    }
    o['tls'] = node.tls.security == 'none' ? '' : node.tls.security;
    o['sni'] = node.tls.sni;
    o['alpn'] = node.tls.alpn;
    o['fp'] = node.tls.fingerprint;
    if (node.tls.pinnedPeerCertSha256.isNotEmpty) o['pcs'] = node.tls.pinnedPeerCertSha256;
    if (node.tls.allowInsecure) o['allowInsecure'] = '1';
    if (node.tls.echConfigList.isNotEmpty) o['ech'] = node.tls.echConfigList;
    if (node.tls.security == 'reality') {
      o['pbk'] = node.tls.realityPublicKey;
      o['sid'] = node.tls.realityShortId;
      o['spx'] = node.tls.realitySpiderX;
    }
    return o;
  }
}
