// Connections read from Xray's access log, for the Connections page and its quick rules.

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
  });

  final DateTime time;
  final String network;
  final String host;
  final int port;
  final String inbound;

  /// The outbound tag Xray chose: proxy, direct, block, a rule's or a group member's (proxy.m1).
  final String outbound;

  static final _line = RegExp(
      // HTTP CONNECT has no network part: `accepted //www.example.com:443 [http-in >> proxy]`.
      r'accepted (?:(tcp|udp):)?(?://)?(\[[^\]]+\]|[^\s\[/]+?):(\d+) \[([^\]]*?)\s*(?:->|>>)\s*([^\]\s]+)\s*\]');

  /// Null for every other kind of log line.
  static ConnectionEntry? parse(String line, {DateTime? now}) {
    final m = _line.firstMatch(line);
    if (m == null) return null;
    var host = m[2]!;
    if (host.startsWith('[')) host = host.substring(1, host.length - 1);
    return ConnectionEntry(
      time: now ?? DateTime.now(),
      network: m[1] ?? 'tcp',
      host: host,
      port: int.parse(m[3]!),
      inbound: m[4]!.trim(),
      outbound: m[5]!,
    );
  }
}
