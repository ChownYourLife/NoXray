// DNS and IP leak test with an IP cleanliness score, run only when the user asks.
// bash.ws reports which DNS servers resolved a set of unique names and which IP fetched them.
// The score follows cleanip.io's published rules (cleanip.io/scoring), using free sources:
// proxycheck.io (network type, VPN/proxy flag, fraud risk), RIPEstat (registration country,
// RPKI), the Tor exit list and DNS blocklists.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'system.dart';

class DnsServer {
  const DnsServer({required this.ip, required this.country, required this.countryCode, required this.asn});
  final String ip;
  final String country;
  final String countryCode;
  final String asn;
}

/// What the score is built from; null fields are sources that didn't answer.
class IpEvidence {
  const IpEvidence({this.check, this.registeredCountry, this.rpki, this.torExit, this.blocklists = const {}});

  /// proxycheck.io's answer.
  final Map<String, dynamic>? check;

  /// The country the address block is registered in (RIPEstat).
  final String? registeredCountry;

  /// RIPEstat's RPKI status for the announced prefix: valid, invalid…, unknown.
  final String? rpki;
  final bool? torExit;

  /// Blocklist zone → listed.
  final Map<String, bool?> blocklists;
}

enum ScoreFactor {
  vpn,
  proxy,
  fraudHigh,
  fraudMedium,
  tor,
  attackList,
  emailList,
  foreignRegistration,
  nativeRegistration,
  rpkiValid,
  rpkiInvalid,
}

/// 0 to 100, higher is cleaner, graded like cleanip.io. It is not a chance of being blocked.
class IpScore {
  IpScore({
    required this.score,
    required this.factors,
    required this.checked,
    this.registeredCountry,
    this.blocklistHits = const [],
  });

  /// Null when proxycheck.io didn't answer: without the network type and anonymity checks there
  /// is too little to judge.
  final int? score;
  final List<(ScoreFactor, int)> factors;

  /// How many of [sourceCount] sources answered.
  final int checked;
  static const sourceCount = 4;
  final String? registeredCountry;
  final List<String> blocklistHits;

  String get grade {
    final s = score;
    if (s == null) return '';
    if (s >= 91) return 'A+';
    if (s >= 81) return 'A';
    if (s >= 66) return 'B';
    if (s >= 46) return 'C';
    if (s >= 21) return 'D';
    return 'F';
  }

  /// Zone → display name. DroneBL lists attacks, bots and open proxies; the rest are about email.
  /// Spamhaus is left out: it refuses queries from public and ISP resolvers.
  static const blocklists = {
    'dnsbl.dronebl.org': 'DroneBL',
    'b.barracudacentral.org': 'Barracuda',
    'bl.spamcop.net': 'SpamCop',
    'dnsbl-1.uceprotect.net': 'UCEPROTECT',
    'all.s5h.net': 's5h',
  };
  static const _attackList = 'dnsbl.dronebl.org';

  static IpScore compute({required String? type, required bool flagged, required int? risk, required String locatedCountry, required IpEvidence evidence}) {
    final ev = evidence;
    final checked = [
      type != null,
      ev.registeredCountry != null || ev.rpki != null,
      ev.torExit != null,
      ev.blocklists.values.any((v) => v != null),
    ].where((answered) => answered).length;
    final hits = [for (final e in ev.blocklists.entries) if (e.value == true) e.key];
    final emailHits = [for (final zone in hits) if (zone != _attackList) blocklists[zone] ?? zone];
    if (type == null) {
      return IpScore(score: null, factors: const [], checked: checked, registeredCountry: ev.registeredCountry, blocklistHits: [
        for (final zone in hits) blocklists[zone] ?? zone,
      ]);
    }

    var score = switch (type) { 'Residential' || 'Wireless' => 80, 'Business' => 70, _ => 60 };
    final factors = <(ScoreFactor, int)>[];
    // Anonymity and the fraud summary may rest on the same evidence, so only the heavier counts.
    final anonymity = flagged ? (type == 'VPN' ? (ScoreFactor.vpn, -25) : (ScoreFactor.proxy, -25)) : null;
    final fraud = risk == null ? null : (risk >= 67 ? (ScoreFactor.fraudHigh, -25) : (risk >= 34 ? (ScoreFactor.fraudMedium, -10) : null));
    final heavier = [anonymity, fraud].nonNulls.fold<(ScoreFactor, int)?>(null, (a, b) => a == null || b.$2 < a.$2 ? b : a);
    if (heavier != null) factors.add(heavier);
    if (hits.contains(_attackList)) factors.add((ScoreFactor.attackList, -20));
    // Email-only lists cost 5 points once, however many list the IP.
    if (emailHits.isNotEmpty) factors.add((ScoreFactor.emailList, -5));
    final registered = ev.registeredCountry;
    final native = registered != null && locatedCountry.isNotEmpty && registered == locatedCountry;
    if (registered != null && locatedCountry.isNotEmpty && !native) factors.add((ScoreFactor.foreignRegistration, -10));
    if (ev.rpki?.startsWith('invalid') ?? false) factors.add((ScoreFactor.rpkiInvalid, -10));
    // Bonuses need evidence and a clean record; with sources missing only part of them counts.
    if (factors.isEmpty && ev.torExit != true) {
      final bonus = checked == sourceCount ? 5 : 2;
      if (native) factors.add((ScoreFactor.nativeRegistration, bonus));
      if (ev.rpki == 'valid') factors.add((ScoreFactor.rpkiValid, bonus));
    }
    score += factors.fold(0, (sum, f) => sum + f.$2);
    score = score.clamp(0, 100);
    // A Tor exit holds the score down whatever else is true.
    if (ev.torExit == true) {
      factors.add((ScoreFactor.tor, min(0, 20 - score)));
      score = min(score, 20);
    }
    return IpScore(
      score: score,
      factors: factors,
      checked: checked,
      registeredCountry: registered,
      blocklistHits: [for (final zone in hits) blocklists[zone] ?? zone],
    );
  }
}

class LeakReport {
  LeakReport({
    required this.ip,
    required this.country,
    required this.countryCode,
    required this.provider,
    required this.dnsServers,
    required this.viaNoXray,
    required this.score,
    this.ipType,
  });

  final String ip;
  final String country;
  final String countryCode;
  final String provider;
  final List<DnsServer> dnsServers;
  final bool viaNoXray;
  final IpScore score;
  final String? ipType;

  /// An Iranian DNS server means names were resolved by the local ISP, outside the proxy.
  bool get dnsLeak => dnsServers.any((s) => s.countryCode == 'IR');
  bool get ipInIran => countryCode == 'IR';

  /// [bash] is bash.ws's `?json` answer.
  static LeakReport parse(List<dynamic> bash, IpEvidence evidence, {required bool viaNoXray}) {
    final entries = bash.whereType<Map<String, dynamic>>().toList();
    String str(Map<String, dynamic> e, String key) => '${e[key] ?? ''}'.trim();
    final me = entries.firstWhere((e) => e['type'] == 'ip', orElse: () => const {});
    final ip = str(me, 'ip');
    final check = evidence.check;
    final info = check?[ip];
    final scored = check?['status'] == 'ok' && info is Map<String, dynamic>;
    final countryCode = (scored ? '${info['isocode'] ?? str(me, 'country')}' : str(me, 'country')).toUpperCase();
    final type = scored ? '${info['type'] ?? ''}' : null;
    return LeakReport(
      ip: ip,
      country: scored ? '${info['country'] ?? str(me, 'country_name')}' : str(me, 'country_name'),
      countryCode: countryCode,
      provider: scored ? '${info['provider'] ?? str(me, 'asn')}' : str(me, 'asn'),
      dnsServers: [
        for (final e in {for (final e in entries.where((e) => e['type'] == 'dns')) str(e, 'ip'): e}.values)
          DnsServer(ip: str(e, 'ip'), country: str(e, 'country_name'), countryCode: str(e, 'country').toUpperCase(), asn: str(e, 'asn')),
      ],
      viaNoXray: viaNoXray,
      ipType: type,
      score: IpScore.compute(
        type: type,
        flagged: scored && info['proxy'] == 'yes',
        risk: scored ? int.tryParse('${info['risk']}') : null,
        locatedCountry: countryCode,
        evidence: evidence,
      ),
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
    final evidence = ip is String && ip.isNotEmpty ? await _gather(ip, get) : const IpEvidence();
    return parse(bash, evidence, viaNoXray: viaNoXray);
  }

  /// Every source is optional: one that fails only lowers the coverage.
  static Future<IpEvidence> _gather(String ip, Future<String> Function(String url) get) async {
    Future<Map<String, dynamic>?> json(String url) async {
      try {
        return jsonDecode(await get(url)) as Map<String, dynamic>;
      } on Object {
        return null;
      }
    }

    const ripe = 'https://stat.ripe.net/data';
    Future<String?> rpki() async {
      final net = (await json('$ripe/network-info/data.json?resource=$ip&sourceapp=noxray'))?['data'];
      final asns = net is Map ? net['asns'] : null;
      final prefix = net is Map ? net['prefix'] : null;
      if (asns is! List || asns.isEmpty || prefix is! String) return null;
      final status = (await json('$ripe/rpki-validation/data.json?resource=AS${asns.first}&prefix=$prefix&sourceapp=noxray'))?['data'];
      return status is Map ? '${status['status']}' : null;
    }

    Future<String?> registered() async {
      final data = (await json('$ripe/rir-stats-country/data.json?resource=$ip&sourceapp=noxray'))?['data'];
      final located = data is Map ? data['located_resources'] : null;
      if (located is! List || located.isEmpty || located.first is! Map) return null;
      final code = '${(located.first as Map)['location'] ?? ''}'.toUpperCase();
      return code.length == 2 ? code : null;
    }

    Future<bool?> tor() async {
      try {
        return const LineSplitter().convert(await get('https://check.torproject.org/torbulkexitlist')).contains(ip);
      } on Object {
        return null;
      }
    }

    final (check, rpkiStatus, registeredIn, torExit, listed) = await (
      json('https://proxycheck.io/v2/$ip?vpn=1&risk=1&asn=1'),
      rpki(),
      registered(),
      tor(),
      Future.wait([for (final zone in IpScore.blocklists.keys) _listed(ip, zone)]),
    ).wait;
    return IpEvidence(
      check: check,
      registeredCountry: registeredIn,
      rpki: rpkiStatus,
      torExit: torExit,
      blocklists: Map.fromIterables(IpScore.blocklists.keys, listed),
    );
  }

  /// Blocklists answer DNS queries for the reversed IPv4 address. They go through the system
  /// resolver: they only reveal the exit IP being checked. IPv6 isn't checked.
  static Future<bool?> _listed(String ip, String zone) async {
    final parts = ip.split('.');
    if (parts.length != 4) return null;
    try {
      final found = await InternetAddress.lookup('${parts.reversed.join('.')}.$zone', type: InternetAddressType.IPv4)
          .timeout(const Duration(seconds: 5));
      // 127.255.255.x means the list refused the query, which says nothing about the IP.
      if (found.any((a) => a.address.startsWith('127.255.'))) return null;
      return found.any((a) => a.address.startsWith('127.'));
    } on SocketException {
      return false; // not listed (NXDOMAIN)
    } on TimeoutException {
      return null;
    }
  }
}
