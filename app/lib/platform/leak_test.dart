// DNS, IPv6 and IP leak test with an IP cleanliness score, run only when the user asks.
// bash.ws reports which DNS servers resolved a set of unique names and which IP fetched them.
// Probes are split across the proxy/tunnel exit path and the OS resolver, DNSBL checks use DoH
// over the intended path rather than leaking through the system resolver, IPv6 reachability is
// probed explicitly, and WebRTC is labeled separately because a native client cannot observe
// browser ICE candidates directly.
// The score follows cleanip.io's published rules (cleanip.io/scoring), using free sources:
// proxycheck.io (network type, VPN/proxy flag, fraud risk), RIPEstat (registration country,
// RPKI), the Tor exit list and DNS blocklists.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../l10n/l10n.dart';
import 'system.dart';

class DnsServer {
  const DnsServer({required this.ip, required this.country, required this.countryCode, required this.asn});
  final String ip;
  final String country;
  final String countryCode;
  final String asn;
}

enum LeakCheckStatus { safe, warning, leak, unavailable }

/// One labeled diagnostic section in [LeakReport] (proxy-exit, OS-DNS, IPv6, WebRTC).
class LeakCheckSection {
  const LeakCheckSection({
    required this.id,
    required this.label,
    required this.status,
    required this.summary,
    this.details = const [],
  });

  final String id;
  final String label;
  final LeakCheckStatus status;
  final String summary;
  final List<String> details;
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

/// Optional I/O hooks for deterministic unit testing of [LeakReport.run] and DoH probes.
class LeakProbeClient {
  const LeakProbeClient({
    required this.httpGetFn,
    required this.osLookupFn,
  });

  final Future<({bool ok, int status, String body})> Function(
    Uri url, {
    int? proxyPort,
    Map<String, String> headers,
    Duration timeout,
  }) httpGetFn;

  final Future<void> Function(String host, Duration timeout) osLookupFn;

  static final live = LeakProbeClient(
    httpGetFn: (url, {int? proxyPort, Map<String, String> headers = const {}, Duration timeout = const Duration(seconds: 20)}) async {
      final res = await httpGet(url, proxyPort: proxyPort, headers: headers, timeout: timeout);
      return (ok: res.ok, status: res.status, body: utf8.decode(res.body, allowMalformed: true));
    },
    osLookupFn: (host, timeout) => InternetAddress.lookup(host).timeout(timeout).then<void>((_) {}),
  );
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
    this.ipv6,
    this.directIpv6,
    this.osDnsServers = const [],
    this.proxyDnsLeak = false,
    this.osDnsLeak = false,
    this.tunMode = false,
    LeakCheckSection? proxyExitCheck,
    LeakCheckSection? osDnsCheck,
    LeakCheckSection? ipv6Check,
    LeakCheckSection? webrtcCheck,
  })  : proxyExitCheck = proxyExitCheck ??
            _buildProxyExitSection(
              ip: ip,
              country: country,
              countryCode: countryCode,
              provider: provider,
              dnsServers: dnsServers,
              viaNoXray: viaNoXray,
              proxyDnsLeak: proxyDnsLeak,
            ),
        osDnsCheck = osDnsCheck ??
            _buildOsDnsSection(
              osDnsServers: osDnsServers,
              proxyDnsServers: dnsServers,
              exitCountryCode: countryCode,
              viaNoXray: viaNoXray,
              tunMode: tunMode,
              osDnsLeak: osDnsLeak,
            ),
        ipv6Check = ipv6Check ??
            _buildIpv6Section(
              ipv6: ipv6,
              directIpv6: directIpv6,
              viaNoXray: viaNoXray,
              tunMode: tunMode,
            ),
        webrtcCheck = webrtcCheck ?? _buildWebRtcSection(viaNoXray: viaNoXray, tunMode: tunMode);

  final String ip;
  final String country;
  final String countryCode;
  final String provider;

  /// DNS resolvers observed on the proxy/tunnel exit path (plus any combined resolvers in legacy single-probe parse).
  final List<DnsServer> dnsServers;

  /// DNS resolvers observed via the OS/system resolver probe (tested even in proxy modes).
  final List<DnsServer> osDnsServers;

  final bool viaNoXray;
  final bool tunMode;
  final IpScore score;
  final String? ipType;

  /// Exit IPv6 address seen through the intended path, if IPv6 is reachable.
  final String? ipv6;

  /// Direct (non-proxied) IPv6 address seen outside the proxy when testing in proxy mode, if any.
  final String? directIpv6;

  /// True when the proxy/tunnel exit DNS probe shows a leak (Iranian resolver, or resolver outside
  /// expected public/exit infrastructure / matching a direct ISP resolver).
  final bool proxyDnsLeak;

  /// True when the OS/system resolver answered outside the proxy/tunnel path.
  final bool osDnsLeak;

  final LeakCheckSection proxyExitCheck;
  final LeakCheckSection osDnsCheck;
  final LeakCheckSection ipv6Check;
  final LeakCheckSection webrtcCheck;

  /// Ordered diagnostic sections for UI rendering.
  List<LeakCheckSection> get checks => [proxyExitCheck, osDnsCheck, ipv6Check, webrtcCheck];

  /// True when any DNS leak is detected — Iranian OR non-Iranian (local/ISP OS DNS bypassing
  /// the proxy, or proxy-path DNS unexpectedly leaving via a non-exit ISP resolver).
  bool get dnsLeak => proxyDnsLeak || osDnsLeak || dnsServers.any((s) => s.countryCode == 'IR');

  bool get ipInIran => countryCode == 'IR';

  /// Well-known global public DNS / anycast providers (Cloudflare, Google, Quad9, NextDNS, OpenDNS,
  /// AdGuard, ControlD, Mullvad, CleanBrowsing, Level3/CenturyLink) that commonly resolve proxied DoH/DNS
  /// queries from a different country than the exit node.
  static final _knownPublicDnsAsn = RegExp(
    r'\b(AS13335|AS15169|AS19281|AS36692|AS34939|AS62041|AS398705|AS398722|AS42|AS3856|AS3356|AS20940|AS16509|AS8075|AS20473|AS24940|AS14061)\b|'
    r'\b(cloudflare|google|quad9|opendns|cisco|nextdns|adguard|controld|mullvad|cleanbrowsing|woodynet|akamai|fastly)\b',
    caseSensitive: false,
  );

  static bool isKnownPublicResolver(DnsServer server) => _knownPublicDnsAsn.hasMatch(server.asn);

  static bool _sameDnsSet(List<DnsServer> a, List<DnsServer> b) {
    if (a.isEmpty || b.isEmpty) return false;
    final ipsA = a.map((s) => s.ip).toSet();
    final ipsB = b.map((s) => s.ip).toSet();
    return ipsA.intersection(ipsB).isNotEmpty && ipsA.difference(ipsB).isEmpty && ipsB.difference(ipsA).isEmpty;
  }

  static List<DnsServer> _extractDns(List<dynamic> bash) {
    final entries = bash.whereType<Map<String, dynamic>>().toList();
    String str(Map<String, dynamic> e, String key) => '${e[key] ?? ''}'.trim();
    return [
      for (final e in {for (final e in entries.where((e) => e['type'] == 'dns')) str(e, 'ip'): e}.values)
        DnsServer(
          ip: str(e, 'ip'),
          country: str(e, 'country_name'),
          countryCode: str(e, 'country').toUpperCase(),
          asn: str(e, 'asn'),
        ),
    ];
  }

  /// Evaluates whether [servers] seen on the proxy/tunnel exit path indicate a DNS leak (including
  /// non-Iran leaks where a foreign/ISP resolver answers outside the proxy exit country and is not
  /// a known public/anycast DoH resolver, or matches a distinct local OS resolver).
  static bool detectProxyDnsLeak({
    required List<DnsServer> proxyDns,
    required String exitCountryCode,
    required bool viaNoXray,
    List<DnsServer> osDns = const [],
    String? directCountryCode,
  }) {
    if (proxyDns.any((s) => s.countryCode == 'IR')) return true;
    if (!viaNoXray || proxyDns.isEmpty) return false;
    final exitCc = exitCountryCode.toUpperCase();
    final directCc = directCountryCode?.toUpperCase() ?? '';
    for (final s in proxyDns) {
      if (s.countryCode.isEmpty || s.countryCode == exitCc) continue;
      // Known global/anycast public resolvers (e.g. 1.1.1.1 / 8.8.8.8 / 9.9.9.9) often resolve
      // via an adjacent PoP in another country even when routed cleanly through the proxy.
      if (isKnownPublicResolver(s)) continue;
      // Non-public resolver in a different country than the proxy exit (especially if it matches
      // the user's direct/local ISP country or OS resolver) indicates a non-Iran DNS leak.
      if (directCc.isNotEmpty && s.countryCode == directCc) return true;
      return true;
    }
    return false;
  }

  /// Evaluates whether [osDns] answered outside the proxy/tunnel path.
  static bool detectOsDnsLeak({
    required List<DnsServer> osDns,
    required List<DnsServer> proxyDns,
    required String exitCountryCode,
    required bool viaNoXray,
    required bool tunMode,
  }) {
    if (osDns.any((s) => s.countryCode == 'IR')) return true;
    if (!viaNoXray || osDns.isEmpty) return false;
    // If OS DNS uses the exact same resolvers as the proxy exit path (e.g. TUN capturing system DNS),
    // it only leaks if the proxy DNS itself leaked.
    if (proxyDns.isNotEmpty && _sameDnsSet(osDns, proxyDns)) {
      return detectProxyDnsLeak(proxyDns: osDns, exitCountryCode: exitCountryCode, viaNoXray: viaNoXray);
    }
    final exitCc = exitCountryCode.toUpperCase();
    // In proxy (non-TUN) mode, system DNS calls bypass the HTTP/SOCKS proxy unless captured.
    // If OS DNS resolved through a resolver different from the proxy exit (and not matching the
    // exit country), apps that resolve names via the OS resolver leak DNS queries outside NoXray.
    if (!tunMode) {
      return osDns.any((s) => s.countryCode != exitCc || !proxyDns.any((p) => p.ip == s.ip));
    }
    return osDns.any((s) => s.countryCode.isNotEmpty && s.countryCode != exitCc && !isKnownPublicResolver(s));
  }

  static String _formatDns(DnsServer s) =>
      [s.countryCode, s.ip, s.country, s.asn].where((part) => part.isNotEmpty).join(' · ');

  static LeakCheckSection _buildProxyExitSection({
    required String ip,
    required String country,
    required String countryCode,
    required String provider,
    required List<DnsServer> dnsServers,
    required bool viaNoXray,
    required bool proxyDnsLeak,
  }) {
    final details = <String>[
      if (ip.isNotEmpty) [countryCode, ip, country, provider].where((s) => s.isNotEmpty).join(' · '),
      for (final d in dnsServers) 'DNS: ${_formatDns(d)}',
    ];
    if (ip.isEmpty) {
      return LeakCheckSection(
        id: 'proxy-exit',
        label: tr('Proxy exit'),
        status: LeakCheckStatus.unavailable,
        summary: tr('Could not determine exit IP'),
        details: details,
      );
    }
    if (countryCode == 'IR') {
      return LeakCheckSection(
        id: 'proxy-exit',
        label: tr('Proxy exit'),
        status: LeakCheckStatus.leak,
        summary: tr("This is an Iranian IP: your traffic isn't going through the proxy."),
        details: details,
      );
    }
    if (proxyDnsLeak) {
      final hasIr = dnsServers.any((s) => s.countryCode == 'IR');
      return LeakCheckSection(
        id: 'proxy-exit',
        label: tr('Proxy exit'),
        status: LeakCheckStatus.leak,
        summary: hasIr
            ? tr('Leaking: an Iranian DNS server answered')
            : tr('Leaking: proxy DNS resolved outside the exit network'),
        details: details,
      );
    }
    if (dnsServers.isEmpty) {
      return LeakCheckSection(
        id: 'proxy-exit',
        label: tr('Proxy exit'),
        status: LeakCheckStatus.warning,
        summary: tr('Exit IP {0}, but no proxy DNS servers answered', [ip]),
        details: details,
      );
    }
    return LeakCheckSection(
      id: 'proxy-exit',
      label: tr('Proxy exit'),
      status: viaNoXray ? LeakCheckStatus.safe : LeakCheckStatus.warning,
      summary: viaNoXray
          ? tr('Proxy exit {0} ({1}); DNS stayed on the proxy path', [ip, countryCode])
          : tr('Direct exit {0} ({1}); NoXray is disconnected', [ip, countryCode]),
      details: details,
    );
  }

  static LeakCheckSection _buildOsDnsSection({
    required List<DnsServer> osDnsServers,
    required List<DnsServer> proxyDnsServers,
    required String exitCountryCode,
    required bool viaNoXray,
    required bool tunMode,
    required bool osDnsLeak,
  }) {
    final details = [for (final d in osDnsServers) _formatDns(d)];
    if (osDnsServers.isEmpty) {
      return LeakCheckSection(
        id: 'os-dns',
        label: tr('OS DNS'),
        status: LeakCheckStatus.unavailable,
        summary: tr('No OS DNS servers answered'),
        details: details,
      );
    }
    if (!viaNoXray) {
      return LeakCheckSection(
        id: 'os-dns',
        label: tr('OS DNS'),
        status: LeakCheckStatus.warning,
        summary: tr('OS resolver answered directly (not connected)'),
        details: details,
      );
    }
    if (osDnsLeak) {
      return LeakCheckSection(
        id: 'os-dns',
        label: tr('OS DNS'),
        status: tunMode ? LeakCheckStatus.leak : LeakCheckStatus.warning,
        summary: tunMode
            ? tr('Leaking: OS DNS bypassed the tunnel')
            : tr('OS DNS uses the system resolver in proxy mode (use TUN to capture OS DNS)'),
        details: details,
      );
    }
    return LeakCheckSection(
      id: 'os-dns',
      label: tr('OS DNS'),
      status: LeakCheckStatus.safe,
      summary: tr('OS DNS stayed inside NoXray'),
      details: details,
    );
  }

  static LeakCheckSection _buildIpv6Section({
    required String? ipv6,
    required String? directIpv6,
    required bool viaNoXray,
    required bool tunMode,
  }) {
    final details = <String>[
      if (ipv6 != null && ipv6.isNotEmpty) tr('Exit IPv6: {0}', [ipv6]),
      if (directIpv6 != null && directIpv6.isNotEmpty) tr('Direct IPv6: {0}', [directIpv6]),
    ];
    final hasExitV6 = ipv6 != null && ipv6.isNotEmpty;
    final hasDirectV6 = directIpv6 != null && directIpv6.isNotEmpty;
    if (viaNoXray && !tunMode && hasDirectV6 && directIpv6 != ipv6) {
      return LeakCheckSection(
        id: 'ipv6',
        label: tr('IPv6'),
        status: LeakCheckStatus.leak,
        summary: tr('Direct IPv6 is reachable outside the proxy ({0})', [directIpv6]),
        details: details,
      );
    }
    if (hasExitV6) {
      return LeakCheckSection(
        id: 'ipv6',
        label: tr('IPv6'),
        status: viaNoXray ? LeakCheckStatus.safe : LeakCheckStatus.warning,
        summary: viaNoXray ? tr('IPv6 routed via exit: {0}', [ipv6]) : tr('Direct IPv6: {0}', [ipv6]),
        details: details,
      );
    }
    return LeakCheckSection(
      id: 'ipv6',
      label: tr('IPv6'),
      status: LeakCheckStatus.safe,
      summary: tr('No public IPv6 address detected'),
      details: details,
    );
  }

  static LeakCheckSection _buildWebRtcSection({required bool viaNoXray, required bool tunMode}) {
    return LeakCheckSection(
      id: 'webrtc',
      label: tr('WebRTC'),
      status: LeakCheckStatus.unavailable,
      summary: viaNoXray
          ? (tunMode
              ? tr('Browser-only check: TUN captures UDP, verify WebRTC in your browser')
              : tr('Browser-only check: HTTP/SOCKS proxy does not block browser WebRTC UDP'))
          : tr('Browser-only check: not testable outside a web browser'),
      details: [
        tr('WebRTC STUN/ICE leaks depend on browser settings and cannot be measured by a native client.'),
      ],
    );
  }

  /// [bash] is bash.ws's `?json` answer for the primary (proxy/exit) probe.
  /// [osBash] is an optional separate bash.ws `?json` answer for the OS/system resolver probe.
  static LeakReport parse(
    List<dynamic> bash,
    IpEvidence evidence, {
    required bool viaNoXray,
    List<dynamic>? osBash,
    String? ipv6,
    String? directIpv6,
    bool tunMode = false,
  }) {
    final entries = bash.whereType<Map<String, dynamic>>().toList();
    String str(Map<String, dynamic> e, String key) => '${e[key] ?? ''}'.trim();
    final me = entries.firstWhere((e) => e['type'] == 'ip', orElse: () => const {});
    final ip = str(me, 'ip');
    final check = evidence.check;
    final info = check?[ip];
    final scored = check?['status'] == 'ok' && info is Map<String, dynamic>;
    final countryCode = (scored ? '${info['isocode'] ?? str(me, 'country')}' : str(me, 'country')).toUpperCase();
    final type = scored ? '${info['type'] ?? ''}' : null;

    final proxyDns = _extractDns(bash);
    final osDns = osBash == null ? const <DnsServer>[] : _extractDns(osBash);
    final osExitEntry = osBash?.whereType<Map<String, dynamic>>().firstWhere(
          (e) => e['type'] == 'ip',
          orElse: () => const {},
        );
    final directCountryCode = osExitEntry == null ? null : str(osExitEntry, 'country').toUpperCase();

    final proxyLeak = detectProxyDnsLeak(
      proxyDns: proxyDns,
      exitCountryCode: countryCode,
      viaNoXray: viaNoXray,
      osDns: osDns,
      directCountryCode: directCountryCode,
    );
    final osLeak = osBash == null
        ? false
        : detectOsDnsLeak(
            osDns: osDns,
            proxyDns: proxyDns,
            exitCountryCode: countryCode,
            viaNoXray: viaNoXray,
            tunMode: tunMode,
          );

    return LeakReport(
      ip: ip,
      country: scored ? '${info['country'] ?? str(me, 'country_name')}' : str(me, 'country_name'),
      countryCode: countryCode,
      provider: scored ? '${info['provider'] ?? str(me, 'asn')}' : str(me, 'asn'),
      dnsServers: proxyDns,
      osDnsServers: osDns,
      viaNoXray: viaNoXray,
      tunMode: tunMode,
      ipType: type,
      ipv6: ipv6,
      directIpv6: directIpv6,
      proxyDnsLeak: proxyLeak,
      osDnsLeak: osLeak,
      score: IpScore.compute(
        type: type,
        flagged: scored && info['proxy'] == 'yes',
        risk: scored ? int.tryParse('${info['risk']}') : null,
        locatedCountry: countryCode,
        evidence: evidence,
      ),
    );
  }

  /// Resolves [name] (type A) over DNS-over-HTTPS (JSON API) through [get] so lookups stay on
  /// the intended proxy/tunnel path and never leak through the OS system resolver.
  static Future<List<String>?> dohLookupA(
    String name,
    Future<String> Function(String url, {Map<String, String> headers}) get,
  ) async {
    final encoded = Uri.encodeQueryComponent(name);
    for (final endpoint in [
      'https://1.1.1.1/dns-query?name=$encoded&type=A',
      'https://dns.google/resolve?name=$encoded&type=A',
    ]) {
      try {
        final raw = await get(endpoint, headers: const {'Accept': 'application/dns-json'});
        final parsed = jsonDecode(raw);
        if (parsed is! Map<String, dynamic>) continue;
        final status = parsed['Status'];
        if (status == 3) return const []; // NXDOMAIN
        if (status != 0) continue;
        final answers = parsed['Answer'];
        if (answers is! List) return const [];
        final ips = <String>[];
        for (final a in answers) {
          if (a is Map && a['type'] == 1 && a['data'] is String) {
            ips.add('${a['data']}'.trim());
          }
        }
        return ips;
      } on Object {
        continue;
      }
    }
    return null;
  }

  /// Queries a single DNSBL zone for IPv4 [ip] via DoH over the intended path ([get]).
  static Future<bool?> checkBlocklistViaDoh(
    String ip,
    String zone,
    Future<String> Function(String url, {Map<String, String> headers}) get,
  ) async {
    final parts = ip.split('.');
    if (parts.length != 4) return null;
    final answers = await dohLookupA('${parts.reversed.join('.')}.$zone', get);
    if (answers == null) return null;
    if (answers.isEmpty) return false; // NXDOMAIN / no A record = not listed
    // 127.255.255.x means the list refused the query, which says nothing about the IP.
    if (answers.any((a) => a.startsWith('127.255.'))) return null;
    return answers.any((a) => a.startsWith('127.'));
  }

  static Future<String?> _probeIpv6(
    Future<String> Function(String url, {Map<String, String> headers}) get,
  ) async {
    for (final url in const ['https://api6.ipify.org', 'https://v6.ident.me']) {
      try {
        final text = (await get(url)).trim();
        final addr = InternetAddress.tryParse(text);
        if (addr != null && addr.type == InternetAddressType.IPv6) return addr.address;
      } on Object {
        continue;
      }
    }
    return null;
  }

  /// [proxyPort] is NoXray's HTTP inbound; null goes direct (through TUN when it's on).
  /// Runs separate probes for:
  /// 1. Proxy/tunnel exit IP + DNS (via [proxyPort] when set, or TUN/direct when null)
  /// 2. OS DNS (always probed via [InternetAddress.lookup], even in proxy mode, under its own ID)
  /// 3. IPv6 (probed through the intended path, and directly when in proxy mode to catch IPv6 bypass)
  /// 4. DNSBL reputation via DoH over the intended path (never via the OS resolver)
  static Future<LeakReport> run({
    int? proxyPort,
    required bool viaNoXray,
    bool tunMode = false,
    LeakProbeClient? client,
  }) async {
    final io = client ?? LeakProbeClient.live;

    Future<String> getOnPath(
      String url, {
      Map<String, String> headers = const {},
      int? overrideProxyPort = -1,
      Duration timeout = const Duration(seconds: 20),
    }) async {
      final port = overrideProxyPort == -1 ? proxyPort : overrideProxyPort;
      final result = await io.httpGetFn(Uri.parse(url), proxyPort: port, headers: headers, timeout: timeout);
      if (!result.ok) throw HttpException('HTTP ${result.status}', uri: Uri.parse(url));
      return result.body;
    }

    Future<String> getDirect(String url, {Map<String, String> headers = const {}}) =>
        getOnPath(url, headers: headers, overrideProxyPort: null, timeout: const Duration(seconds: 8));

    final proxyId = (await getOnPath('https://bash.ws/id')).trim();
    if (!RegExp(r'^[0-9a-f]{8,64}$').hasMatch(proxyId)) throw const FormatException('bash.ws gave no test id');

    // Separate bash.ws ID for the OS/system resolver probe so OS DNS results are never conflated
    // with proxy-exit DNS results (and still tested in proxy modes).
    String? osId;
    try {
      final rawOsId = (await getOnPath('https://bash.ws/id')).trim();
      if (RegExp(r'^[0-9a-f]{8,64}$').hasMatch(rawOsId)) osId = rawOsId;
    } on Object {
      osId = null;
    }

    final proxyNames = [for (var i = 1; i <= 8; i++) '$i.$proxyId.bash.ws'];
    final osNames = osId == null ? const <String>[] : [for (var i = 1; i <= 6; i++) '$i.$osId.bash.ws'];
    const wait = Duration(seconds: 6);

    // Run exit-path DNS probe, OS-DNS probe, and IPv6 probes concurrently.
    final (_, _, exitIpv6, directIpv6) = await (
      Future.wait([
        for (final name in proxyNames)
          io
              .httpGetFn(Uri.parse('http://$name/'), proxyPort: proxyPort, headers: const {}, timeout: wait)
              .then<void>((_) {}, onError: (_) {}),
      ]),
      Future.wait([
        for (final name in osNames) io.osLookupFn(name, wait).then<void>((_) {}, onError: (_) {}),
      ]),
      _probeIpv6(getOnPath),
      proxyPort != null ? _probeIpv6(getDirect) : Future<String?>.value(null),
    ).wait;

    final bash = jsonDecode(await getOnPath('https://bash.ws/dnsleak/test/$proxyId?json')) as List<dynamic>;
    List<dynamic>? osBash;
    if (osId != null) {
      try {
        osBash = jsonDecode(await getOnPath('https://bash.ws/dnsleak/test/$osId?json')) as List<dynamic>;
      } on Object {
        osBash = null;
      }
    }

    final ip = bash.whereType<Map<String, dynamic>>().where((e) => e['type'] == 'ip').firstOrNull?['ip'];
    final evidence = ip is String && ip.isNotEmpty ? await _gather(ip, getOnPath) : const IpEvidence();
    return parse(
      bash,
      evidence,
      viaNoXray: viaNoXray,
      osBash: osBash,
      ipv6: exitIpv6,
      directIpv6: directIpv6,
      tunMode: tunMode,
    );
  }

  /// Every source is optional: one that fails only lowers the coverage.
  static Future<IpEvidence> _gather(
    String ip,
    Future<String> Function(String url, {Map<String, String> headers}) get,
  ) async {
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
      // Route DNSBL lookups through DoH over the intended path rather than the system resolver.
      Future.wait([for (final zone in IpScore.blocklists.keys) checkBlocklistViaDoh(ip, zone, get)]),
    ).wait;
    return IpEvidence(
      check: check,
      registeredCountry: registeredIn,
      rpki: rpkiStatus,
      torExit: torExit,
      blocklists: Map.fromIterables(IpScore.blocklists.keys, listed),
    );
  }
}
