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
