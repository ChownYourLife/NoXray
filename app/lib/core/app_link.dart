import '../l10n/l10n.dart';
import 'models.dart';
import 'share_link.dart';

/// What a `noxray://` link carries (a subscription URL or share links), or null when it carries nothing.
///
/// Accepts the forms other Xray clients use: `noxray://add/<url>`, `noxray://import/<url>`
/// and `noxray://<anything>?url=<url>`. The payload may be percent-encoded.
String? appLinkPayload(String link) {
  final text = link.trim();
  final match = RegExp(r'^noxray://(?:add|import)/(.+)$', caseSensitive: false, dotAll: true).firstMatch(text);
  String? payload;
  if (match != null) {
    payload = match[1]!;
  } else if (text.toLowerCase().startsWith('noxray://')) {
    payload = Uri.tryParse(text)?.queryParameters['url'];
  }
  payload = payload?.trim();
  if (payload == null || payload.isEmpty) return null;
  if (!payload.contains('://')) {
    try {
      payload = Uri.decodeComponent(payload);
    } on ArgumentError {
      return null;
    }
  }
  return payload.contains('://') ? payload : null;
}

class ClipboardOffer {
  const ClipboardOffer({required this.rawText, required this.isSubscription, required this.title});

  final String rawText;
  final bool isSubscription;
  final String title;
}

const _generalWebHosts = {
  'google.com',
  'www.google.com',
  'github.com',
  'www.github.com',
  'youtube.com',
  'www.youtube.com',
  'youtu.be',
  'wikipedia.org',
  'en.wikipedia.org',
  't.me',
  'telegram.me',
};

final _subUrlHint = RegExp(
  r'(^|/)(sub|subs|subscription|v2ray|xray|profile|link)(/|$|\?)|format=v2ray',
  caseSensitive: false,
);

final _longTokenSegment = RegExp(r'^[A-Za-z0-9_-]{16,}$');

final _shareScheme = RegExp(
  r'(?:^|\s)(?:vless|vmess|trojan|ss|hy2|hysteria2|wireguard|wg)://',
  caseSensitive: false,
);

/// Inspects clipboard text for an importable subscription URL or proxy share link(s) not yet in [store].
ClipboardOffer? detectImportableClipboard(String raw, AppStore store) {
  var text = raw.trim();
  if (text.isEmpty || text.length > 262144) return null;

  final unwrapped = appLinkPayload(text);
  if (unwrapped != null) text = unwrapped.trim();

  final lower = text.toLowerCase();
  if ((lower.startsWith('http://') || lower.startsWith('https://')) && !text.contains('\n')) {
    final uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (store.subscriptions.any((s) => s.url.trim() == text)) return null;

    final host = uri.host.toLowerCase();
    final isSubscriptionUrl = host.contains('nodelay') ||
        host.startsWith('sub.') ||
        _subUrlHint.hasMatch(uri.path + (uri.hasQuery ? '?${uri.query}' : '')) ||
        (store.nodes.isEmpty &&
            store.subscriptions.isEmpty &&
            !_generalWebHosts.contains(host) &&
            uri.pathSegments.any((seg) => _longTokenSegment.hasMatch(seg)));
    if (!isSubscriptionUrl) return null;
    return ClipboardOffer(rawText: text, isSubscription: true, title: uri.host);
  }

  if (!_shareScheme.hasMatch(text)) return null;
  final parsed = ProxyLink.parseMany(text);
  if (parsed.nodes.isEmpty) return null;

  final existingIdentity = store.nodes.map((n) => n.identityKey).toSet();
  final existingServer = store.nodes.map((n) => n.serverKey).toSet();
  final novel = parsed.nodes
      .where((n) => !existingIdentity.contains(n.identityKey) && !existingServer.contains(n.serverKey))
      .toList();
  if (novel.isEmpty) return null;

  final title = novel.length == 1 ? novel.first.displayName : tr('{0} servers', [novel.length]);
  return ClipboardOffer(rawText: text, isSubscription: false, title: title);
}
