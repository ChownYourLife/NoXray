import 'dart:convert';

import '../l10n/l10n.dart';
import 'custom_config.dart';
import 'models.dart';
import 'share_link.dart';
import 'util.dart';

final renewBotUrl = Uri.parse('https://t.me/NodelayVpNBot');

class AccountAlert {
  const AccountAlert({
    required this.subscriptionId,
    required this.subscriptionName,
    required this.key,
    required this.message,
    required this.urgent,
  });

  final String subscriptionId;
  final String subscriptionName;
  final String key;
  final String message;
  final bool urgent;
}

/// Alerts for subscriptions that are at >= 80% quota, within 3 days of expiry, exhausted, or expired.
List<AccountAlert> computeAccountAlerts(List<ProxySubscription> subscriptions, [DateTime? now]) {
  final current = now ?? DateTime.now();
  final alerts = <AccountAlert>[];
  for (final sub in subscriptions) {
    if (!sub.enabled) continue;
    final name = sub.name.isEmpty ? (Uri.tryParse(sub.url)?.host ?? tr('Subscription')) : sub.name;
    final expiresAt = sub.expiresAt;
    final expired = expiresAt != null && !expiresAt.isAfter(current);
    final remaining = expiresAt?.difference(current);
    final lowDays = expiresAt != null && !expired && remaining! <= const Duration(days: 3);
    final daysLeft = remaining == null ? 0 : (remaining.inHours / 24).ceil().clamp(0, 3);

    final used = sub.usedBytes;
    final total = sub.totalBytes;
    final hasQuota = used != null && total != null && total > 0;
    final exhausted = hasQuota && used >= total;
    final pct = hasQuota ? ((used / total) * 100).floor().clamp(0, 100) : 0;
    final highUsage = hasQuota && !exhausted && (used / total) >= 0.80;

    if (!expired && !exhausted && !lowDays && !highUsage) continue;

    final pctBucket = exhausted ? 100 : (pct >= 90 ? 90 : (pct >= 80 ? 80 : 0));
    final expiryTag = expired ? 'expired' : (lowDays ? 'd$daysLeft' : 'ok');
    final key = '${sub.id}|q$pctBucket|$expiryTag';

    final String message;
    if (expired && exhausted) {
      message = tr('{0} has expired and used all its data.', [name]);
    } else if (expired) {
      message = tr('{0} has expired.', [name]);
    } else if (exhausted) {
      message = tr('{0} has used all its data.', [name]);
    } else if (highUsage && lowDays) {
      final dayText = daysLeft <= 1 ? tr('1 day left') : tr('{0} days left', [daysLeft]);
      message = tr('{0}: {1}% data used · {2}.', [name, pct, dayText]);
    } else if (highUsage) {
      message = tr('{0}: {1}% of data used.', [name, pct]);
    } else {
      final dayText = daysLeft <= 1 ? tr('1 day left') : tr('{0} days left', [daysLeft]);
      message = tr('{0}: {1}.', [name, dayText]);
    }

    alerts.add(AccountAlert(
      subscriptionId: sub.id,
      subscriptionName: name,
      key: key,
      message: message,
      urgent: expired || exhausted,
    ));
  }
  return alerts;
}

class SubscriptionResult {
  List<Node> nodes = [];
  List<String> failures = [];
  String format = '';
}

/// Traffic/expiry information from the `subscription-userinfo` response header.
class SubscriptionUsage {
  int? upload;
  int? download;
  int? total;
  DateTime? expire;
}

class SubscriptionDecoder {
  /// Decodes a subscription body: base64 or plain share links, or Xray JSON configs.
  static SubscriptionResult decode(List<int> data) {
    var text = utf8.decode(data, allowMalformed: true).trim();
    if (text.startsWith('﻿')) text = text.substring(1);
    final result = SubscriptionResult();
    if (text.isEmpty) {
      result.failures.add('The subscription is empty.');
      return result;
    }

    if (text.startsWith('[') || text.startsWith('{')) {
      final json = tryParseJson(text);
      if (json != null) {
        result.format = 'Xray JSON';
        result.nodes = CustomConfig.nodesFromJson(json);
        if (result.nodes.isEmpty) result.failures.add('The JSON doesn\'t contain any proxy outbound.');
        return result;
      }
    }

    if (_isClashYaml(text)) {
      result.format = 'Clash YAML';
      result.failures.add('Clash/Mihomo YAML isn\'t supported. Use the v2ray/base64 version of this '
          'subscription (many panels serve it when the URL ends in ?format=v2ray or for a v2rayN User-Agent).');
      return result;
    }

    var linksText = text;
    if (text.contains('://')) {
      result.format = 'Share links';
    } else {
      // Lenient UTF-8: one cut-off emoji in a remark shouldn't reject every server.
      final bytes = B64.decode(text);
      final decoded = bytes == null ? null : utf8.decode(bytes, allowMalformed: true).trim();
      if (decoded == null) {
        result.failures.add('Unrecognized subscription format.');
        return result;
      }
      if (decoded.startsWith('[') || decoded.startsWith('{')) {
        final json = tryParseJson(decoded);
        if (json != null) {
          result.format = 'Xray JSON (base64)';
          result.nodes = CustomConfig.nodesFromJson(json);
          return result;
        }
      }
      result.format = 'Base64 share links';
      linksText = decoded;
    }

    final parsed = ProxyLink.parseMany(linksText);
    result.nodes = parsed.nodes;
    result.failures = parsed.failures;
    if (parsed.nodes.isEmpty && parsed.failures.isEmpty) {
      result.failures.add('No share links found in the subscription.');
    }
    return result;
  }

  static bool _isClashYaml(String text) =>
      text.contains('proxies:') && (text.contains('- name:') || text.contains('proxy-groups:'));

  /// Parses `upload=123; download=456; total=789; expire=1700000000`.
  static SubscriptionUsage parseUserInfo(String header) {
    final usage = SubscriptionUsage();
    for (final part in header.split(';')) {
      final eq = part.indexOf('=');
      if (eq < 0) continue;
      final key = part.substring(0, eq).trim().toLowerCase();
      final number = int.tryParse(part.substring(eq + 1).trim().split('.').first);
      switch (key) {
        case 'upload':
          usage.upload = number;
        case 'download':
          usage.download = number;
        case 'total':
          usage.total = number;
        case 'expire':
          if (number != null && number > 0) {
            // Some panels send milliseconds; anything still past year 275760 would throw a RangeError.
            final ms = number > 100000000000 ? number : number * 1000;
            if (ms <= 8640000000000000) usage.expire = DateTime.fromMillisecondsSinceEpoch(ms, isUtc: true);
          }
      }
    }
    return usage;
  }

  /// Decodes the `profile-title` header (plain or `base64:...`).
  static String? decodeProfileTitle(String header) {
    final value = header.trim();
    if (value.isEmpty) return null;
    if (value.toLowerCase().startsWith('base64:')) return B64.decodeString(value.substring(7))?.trim();
    return value;
  }

  /// Applies include/exclude regular expressions to node names (invalid patterns are ignored).
  static List<Node> filter(List<Node> nodes, String include, String exclude) {
    RegExp? compile(String pattern) {
      if (pattern.trim().isEmpty) return null;
      try {
        return RegExp(pattern, caseSensitive: false);
      } on FormatException {
        return null;
      }
    }

    final includeRegex = compile(include);
    final excludeRegex = compile(exclude);
    return nodes.where((node) {
      if (includeRegex != null && !includeRegex.hasMatch(node.name)) return false;
      if (excludeRegex != null && excludeRegex.hasMatch(node.name)) return false;
      return true;
    }).toList();
  }

  /// Entries some panels add to show data used, days left or a support contact. They carry a
  /// placeholder server, so NoXray never switches to one on its own.
  static bool isNotice(Node node) => _notice.hasMatch(node.name);

  static final _notice = RegExp(r'حجم|مصرف|باقی\s*مانده|انقضا|منقضی|@\w*bot\b|channel:|remaining|expire|traffic left|days? left',
      caseSensitive: false);

  /// Keeps node IDs stable across refreshes so selections, chains and rules keep working.
  static List<Node> reconcile(List<Node> old, List<Node> incoming, String subscriptionID) {
    final byIdentity = <String, Node>{};
    final byServer = <String, Node>{};
    for (final node in old) {
      byIdentity.putIfAbsent(node.identityKey, () => node);
      byServer.putIfAbsent(node.serverKey, () => node);
    }
    final used = <String>{};
    return incoming.map((node) {
      node.subscriptionID = subscriptionID;
      final match = byIdentity[node.identityKey];
      final second = byServer[node.serverKey];
      if (match != null && !used.contains(match.id)) {
        node.id = match.id;
        node.createdAt = match.createdAt;
      } else if (second != null && !used.contains(second.id)) {
        node.id = second.id;
        node.createdAt = second.createdAt;
      }
      used.add(node.id);
      return node;
    }).toList();
  }
}
