import 'models.dart';
import 'util.dart';

/// "Custom" nodes: raw Xray outbounds or full Xray JSON configs (common in Iranian
/// subscriptions, often with fragment/dialerProxy chains inside).
class CustomConfig {
  static const nonProxyProtocols = {
    'freedom', 'blackhole', 'dns', 'loopback', 'direct', 'block', 'tunnel', 'dokodemo-door', //
  };

  /// Nodes from pasted/downloaded JSON: a full config, an array of configs, a single outbound
  /// or an array of outbounds.
  static List<Node> nodesFromJson(Object? json) {
    if (json is List) {
      final result = <Node>[];
      for (var i = 0; i < json.length; i++) {
        final element = json[i];
        if (element is! Map) continue;
        final object = element.cast<String, dynamic>();
        if (object['outbounds'] != null) {
          final made = _nodeFromConfig(object, 'Config ${i + 1}');
          if (made != null) result.add(made);
        } else if (object['protocol'] != null) {
          final made = _nodeFromOutbound(object, 'Outbound ${i + 1}');
          if (made != null) result.add(made);
        }
      }
      return result;
    }
    if (json is Map) {
      final object = json.cast<String, dynamic>();
      if (object['outbounds'] != null) {
        final made = _nodeFromConfig(object, 'Custom config');
        return made == null ? [] : [made];
      }
      if (object['protocol'] != null) {
        final made = _nodeFromOutbound(object, 'Custom outbound');
        return made == null ? [] : [made];
      }
    }
    return [];
  }

  static Node? _nodeFromConfig(Json config, String fallbackName) {
    final list = _objects(config['outbounds']);
    final mainIndex = mainOutboundIndex(list);
    if (mainIndex == null) return null;
    final remark = [config['remarks'], config['ps'], config['name']].whereType<String>().firstOrNull ?? '';
    final info = describe(list[mainIndex]);
    return Node()
      ..proto = ProxyProtocol.custom
      ..name = remark.trim().isEmpty ? fallbackName : remark.trim()
      ..customJSON = prettyJson(config)
      ..address = info.address
      ..port = info.port;
  }

  static Node? _nodeFromOutbound(Json outbound, String fallbackName) {
    final proto = '${outbound['protocol'] ?? ''}'.toLowerCase();
    if (nonProxyProtocols.contains(proto)) return null;
    final tag = outbound['tag'] is String ? outbound['tag'] as String : '';
    final info = describe(outbound);
    return Node()
      ..proto = ProxyProtocol.custom
      ..name = (tag.isEmpty || tag == 'proxy') ? fallbackName : tag
      ..customJSON = prettyJson(outbound)
      ..address = info.address
      ..port = info.port;
  }

  static List<Json> _objects(Object? value) =>
      value is List ? value.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList() : <Json>[];

  /// The outbounds contained in a custom node's JSON.
  static List<Json> outboundsFrom(String text) {
    final json = tryParseJson(text);
    if (json == null) throw NxError('The custom config isn\'t valid JSON.');
    if (json is List) return _objects(json);
    if (json is Map) {
      final object = json.cast<String, dynamic>();
      if (object['outbounds'] is List) return _objects(object['outbounds']);
      if (object['protocol'] != null) return [object];
      throw NxError('The JSON has no “outbounds” array and isn\'t an outbound object.');
    }
    throw NxError('Expected a JSON object or array.');
  }

  /// Index of the outbound that carries proxied traffic: tag "proxy", else the first non-direct one.
  static int? mainOutboundIndex(List<Json> list) {
    // Without a protocol (e.g. sing-box's "type") Xray would refuse the outbound.
    bool proxies(Json o) {
      final protocol = o['protocol'];
      return protocol is String && protocol.isNotEmpty && !nonProxyProtocols.contains(protocol.toLowerCase());
    }
    final tagged = list.indexWhere((o) => o['tag'] == 'proxy' && proxies(o));
    if (tagged >= 0) return tagged;
    final first = list.indexWhere(proxies);
    return first >= 0 ? first : null;
  }

  /// Protocol / address / port of an outbound, for display.
  static ({String proto, String address, int port}) describe(Json outbound) {
    final proto = outbound['protocol'] is String ? outbound['protocol'] as String : '?';
    final settings = outbound['settings'];
    if (settings is! Map) return (proto: proto, address: '', port: 0);
    int port(Object? v) => v is int ? v : (v is String ? int.tryParse(v) ?? 0 : 0);
    for (final key in ['vnext', 'servers']) {
      final first = at(settings, [key, 0]);
      if (first is Map) {
        return (proto: proto, address: '${first['address'] ?? ''}', port: port(first['port']));
      }
    }
    if (settings['address'] is String) {
      return (proto: proto, address: settings['address'] as String, port: port(settings['port']));
    }
    final endpoint = at(settings, ['peers', 0, 'endpoint']);
    if (endpoint is String) {
      final colon = endpoint.lastIndexOf(':');
      if (colon > 0) {
        return (
          proto: proto,
          address: endpoint.substring(0, colon).trimChars('[]'),
          port: int.tryParse(endpoint.substring(colon + 1)) ?? 0,
        );
      }
    }
    return (proto: proto, address: '', port: 0);
  }

  static List<String> _references(Json outbound) {
    final refs = <String>[];
    final dialer = at(outbound, ['streamSettings', 'sockopt', 'dialerProxy']);
    if (dialer is String && dialer.isNotEmpty) refs.add(dialer);
    final proxy = at(outbound, ['proxySettings', 'tag']);
    if (proxy is String && proxy.isNotEmpty) refs.add(proxy);
    return refs;
  }

  static void _rewriteReferences(Json o, Map<String, String> map) {
    final sockopt = at(o, ['streamSettings', 'sockopt']);
    if (sockopt is Map && sockopt['dialerProxy'] is String && map.containsKey(sockopt['dialerProxy'])) {
      sockopt['dialerProxy'] = map[sockopt['dialerProxy']];
    }
    final proxySettings = o['proxySettings'];
    if (proxySettings is Map && proxySettings['tag'] is String && map.containsKey(proxySettings['tag'])) {
      proxySettings['tag'] = map[proxySettings['tag']];
    }
  }

  static void _setDialerProxy(Json o, String dialer) {
    final stream = (o['streamSettings'] is Map) ? o['streamSettings'] as Map : <String, dynamic>{};
    final sockopt = (stream['sockopt'] is Map) ? stream['sockopt'] as Map : <String, dynamic>{};
    sockopt['dialerProxy'] = dialer;
    stream['sockopt'] = sockopt;
    o['streamSettings'] = stream;
  }

  /// Moves an outbound's legacy "vnext" / "servers" entry (and its "users" entry) up into
  /// "settings", the flat form. NoDelay's core reads only that form now; older cores read both,
  /// and used just the one entry they allowed. Subscriptions still send the legacy form.
  static void _flatten(Json outbound) {
    const lists = {
      'vless': 'vnext', 'vmess': 'vnext', //
      'trojan': 'servers', 'shadowsocks': 'servers', 'socks': 'servers', 'http': 'servers',
    };
    final key = lists['${outbound['protocol']}'.toLowerCase()];
    final settings = outbound['settings'];
    if (key == null || settings is! Map || settings['address'] != null) return;
    final server = at(settings, [key, 0]);
    if (server is! Map) return;
    final user = at(server, ['users', 0]);
    settings.remove(key);
    ({...server, if (user is Map) ...user}..remove('users')).forEach((k, v) => settings[k] = v);
  }

  /// Outbounds for a custom node: the main one is tagged [tag], the outbounds it depends on
  /// (through dialerProxy / proxySettings) are renamed `tag~original` and kept.
  /// With [dialerProxy], it's attached to the innermost outbound of that dependency chain.
  static List<Json> buildOutbounds(String text, String tag, String? dialerProxy) {
    // A fresh copy: the outbounds are modified below.
    final list = outboundsFrom(text).map((o) => deepCopy<Json>(o)).toList();
    final mainIndex = mainOutboundIndex(list);
    if (mainIndex == null) throw NxError('This custom config has no proxy outbound.');
    final indexByTag = <String, int>{};
    for (var i = 0; i < list.length; i++) {
      final t = list[i]['tag'];
      if (t is String && t.isNotEmpty) indexByTag.putIfAbsent(t, () => i);
    }

    // The main outbound and everything it (transitively) dials through.
    final included = <int>[];
    final queue = [mainIndex];
    final seen = <int>{};
    while (queue.isNotEmpty) {
      final index = queue.removeAt(0);
      if (!seen.add(index)) continue;
      included.add(index);
      for (final ref in _references(list[index])) {
        final next = indexByTag[ref];
        if (next != null && !seen.contains(next)) queue.add(next);
      }
    }

    final tagMap = <String, String>{};
    for (final index in included) {
      final original = list[index]['tag'];
      if (original is! String || original.isEmpty) continue;
      tagMap[original] = index == mainIndex ? tag : '$tag~$original';
    }

    final result = <Json>[];
    for (final index in included) {
      final outbound = list[index];
      final original = outbound['tag'] is String ? outbound['tag'] as String : '';
      _rewriteReferences(outbound, tagMap);
      _flatten(outbound);
      outbound['tag'] = index == mainIndex ? tag : (tagMap[original] ?? '$tag~$index');
      result.add(outbound);
    }

    if (dialerProxy != null && result.isNotEmpty) {
      var current = 0;
      for (var steps = 0; steps < 16; steps++) {
        int? next;
        for (final ref in _references(result[current])) {
          final found = result.indexWhere((o) => o['tag'] == ref);
          if (found >= 0) {
            next = found;
            break;
          }
        }
        if (next == null || next == current) break;
        current = next;
      }
      _setDialerProxy(result[current], dialerProxy);
    }
    return result;
  }
}
