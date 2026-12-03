// DNS and IP leak test with an IP risk score, run only when the user asks.
// bash.ws reports which DNS servers resolved a set of unique names and which IP fetched them;
// proxycheck.io scores that IP (0 to 100, lower is cleaner).
import 'dart:convert';
import 'dart:io';

import 'system.dart';

class DnsServer {
  const DnsServer({required this.ip, required this.country, required this.countryCode, required this.asn});
  final String ip;
  final String country;
  final String countryCode;
  final String asn;
}

class LeakReport {
  LeakReport({
    required this.ip,
    required this.country,
    required this.countryCode,
    required this.provider,
    required this.dnsServers,
    required this.viaNoXray,
    this.risk,
    this.ipType,
    this.flaggedAsProxy = false,
  });

  final String ip;
  final String country;
  final String countryCode;
  final String provider;
  final List<DnsServer> dnsServers;
  final bool viaNoXray;
  final int? risk;
  final String? ipType;
  final bool flaggedAsProxy;

  /// An Iranian DNS server means names were resolved by the local ISP, outside the proxy.
  bool get dnsLeak => dnsServers.any((s) => s.countryCode == 'IR');
  bool get ipInIran => countryCode == 'IR';

  /// [bash] is bash.ws's `?json` answer; [check] is proxycheck.io's, or null when it failed.
  static LeakReport parse(List<dynamic> bash, Map<String, dynamic>? check, {required bool viaNoXray}) {
    final entries = bash.whereType<Map<String, dynamic>>().toList();
    String str(Map<String, dynamic> e, String key) => '${e[key] ?? ''}'.trim();
    final me = entries.firstWhere((e) => e['type'] == 'ip', orElse: () => const {});
    final ip = str(me, 'ip');
    final info = check?[ip];
    final scored = check?['status'] == 'ok' && info is Map<String, dynamic>;
    return LeakReport(
      ip: ip,
      country: scored ? '${info['country'] ?? str(me, 'country_name')}' : str(me, 'country_name'),
      countryCode: (scored ? '${info['isocode'] ?? str(me, 'country')}' : str(me, 'country')).toUpperCase(),
      provider: scored ? '${info['provider'] ?? str(me, 'asn')}' : str(me, 'asn'),
      dnsServers: [
        for (final e in {for (final e in entries.where((e) => e['type'] == 'dns')) str(e, 'ip'): e}.values)
          DnsServer(ip: str(e, 'ip'), country: str(e, 'country_name'), countryCode: str(e, 'country').toUpperCase(), asn: str(e, 'asn')),
      ],
      viaNoXray: viaNoXray,
      risk: scored ? int.tryParse('${info['risk']}') : null,
      ipType: scored ? info['type'] as String? : null,
      flaggedAsProxy: scored && info['proxy'] == 'yes',
    );
  }

  /// [proxyPort] is NoXray's HTTP inbound; null goes direct (through TUN when it's on), and then
  /// the names are also looked up with the system resolver.
  static Future<LeakReport> run({int? proxyPort, required bool viaNoXray}) async {
    Future<String> get(String url) async {
      final result = await httpGet(Uri.parse(url), proxyPort: proxyPort, timeout: const Duration(seconds: 20));
      if (!result.ok) throw HttpException('HTTP ${result.status}', uri: Uri.parse(url));
      return utf8.decode(result.body);
    }

    final id = (await get('https://bash.ws/id')).trim();
    if (!RegExp(r'^[0-9a-f]{8,64}$').hasMatch(id)) throw const FormatException('bash.ws gave no test id');
    final names = [for (var i = 1; i <= 8; i++) '$i.$id.bash.ws'];
    const wait = Duration(seconds: 6);
    // Only the lookups matter: bash.ws logs which DNS servers asked for these names.
    await Future.wait([
      for (final name in names)
        httpGet(Uri.parse('http://$name/'), proxyPort: proxyPort, timeout: wait).then<void>((_) {}, onError: (_) {}),
      if (proxyPort == null)
        for (final name in names) InternetAddress.lookup(name).timeout(wait).then<void>((_) {}, onError: (_) {}),
    ]);
    final bash = jsonDecode(await get('https://bash.ws/dnsleak/test/$id?json')) as List<dynamic>;
    final ip = bash.whereType<Map<String, dynamic>>().where((e) => e['type'] == 'ip').firstOrNull?['ip'];
    Map<String, dynamic>? check;
    if (ip is String && ip.isNotEmpty) {
      try {
        check = jsonDecode(await get('https://proxycheck.io/v2/$ip?vpn=1&risk=1&asn=1')) as Map<String, dynamic>;
      } on Object {
        // The score is extra; the leak result stands without it.
      }
    }
    return parse(bash, check, viaNoXray: viaNoXray);
  }
}
