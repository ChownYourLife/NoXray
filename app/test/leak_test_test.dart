import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/platform/leak_test.dart';

void main() {
  final bash = [
    {'ip': '5.6.7.8', 'country': 'nl', 'country_name': 'Netherlands', 'asn': 'AS1 Host', 'type': 'ip'},
    {'ip': '1.1.1.1', 'country': 'NL', 'country_name': 'Netherlands', 'asn': 'AS13335 Cloudflare', 'type': 'dns'},
    {'ip': '1.1.1.1', 'country': 'NL', 'country_name': 'Netherlands', 'asn': 'AS13335 Cloudflare', 'type': 'dns'},
    {'ip': '', 'country': '', 'country_name': '', 'asn': '', 'type': 'conclusion'},
  ];
  Map<String, dynamic> check(String type, {String proxy = 'no', int risk = 0}) => {
        'status': 'ok',
        '5.6.7.8': {'provider': 'Hetzner', 'type': type, 'proxy': proxy, 'risk': risk, 'isocode': 'NL', 'country': 'Netherlands'},
      };
  const clean = {
    'dnsbl.dronebl.org': false,
    'b.barracudacentral.org': false,
    'bl.spamcop.net': false,
    'dnsbl-1.uceprotect.net': false,
    'all.s5h.net': false,
  };

  test('parses bash.ws and proxycheck.io', () {
    final r = LeakReport.parse(bash, IpEvidence(check: check('Hosting')), viaNoXray: true);
    expect(r.ip, '5.6.7.8');
    expect(r.countryCode, 'NL');
    expect(r.provider, 'Hetzner');
    expect(r.ipType, 'Hosting');
    expect(r.dnsServers.single.ip, '1.1.1.1', reason: 'repeated DNS servers are dropped');
    expect(r.dnsLeak, isFalse);
    expect(r.checks.map((c) => c.id), ['proxy-exit', 'os-dns', 'ipv6', 'webrtc']);
  });

  test('an Iranian DNS server is a leak; without proxycheck.io there is no score', () {
    final r = LeakReport.parse([
      ...bash,
      {'ip': '2.2.2.2', 'country': 'IR', 'country_name': 'Iran', 'asn': 'AS58224 TCI', 'type': 'dns'},
    ], const IpEvidence(check: {'status': 'denied'}), viaNoXray: true);
    expect(r.dnsLeak, isTrue);
    expect(r.proxyDnsLeak, isTrue);
    expect(r.proxyExitCheck.status, LeakCheckStatus.leak);
    expect(r.score.score, isNull);
    expect(r.provider, 'AS1 Host');
  });

  test('detects non-Iran DNS leaks when a foreign ISP resolver answers outside the proxy exit country', () {
    // Exit is NL, but DNS resolved via a German ISP (Deutsche Telekom, not a global public DoH provider).
    final r = LeakReport.parse([
      {'ip': '5.6.7.8', 'country': 'nl', 'country_name': 'Netherlands', 'asn': 'AS1 Host', 'type': 'ip'},
      {'ip': '217.0.43.1', 'country': 'DE', 'country_name': 'Germany', 'asn': 'AS3320 Deutsche Telekom AG', 'type': 'dns'},
    ], IpEvidence(check: check('Hosting')), viaNoXray: true);
    expect(r.proxyDnsLeak, isTrue);
    expect(r.dnsLeak, isTrue);
    expect(r.proxyExitCheck.status, LeakCheckStatus.leak);

    // Known global public DoH resolver (Cloudflare/Google) in an adjacent country is NOT a false positive.
    final ok = LeakReport.parse([
      {'ip': '5.6.7.8', 'country': 'nl', 'country_name': 'Netherlands', 'asn': 'AS1 Host', 'type': 'ip'},
      {'ip': '172.68.10.1', 'country': 'DE', 'country_name': 'Germany', 'asn': 'AS13335 Cloudflare, Inc.', 'type': 'dns'},
    ], IpEvidence(check: check('Hosting')), viaNoXray: true);
    expect(ok.proxyDnsLeak, isFalse);
    expect(ok.dnsLeak, isFalse);
    expect(ok.proxyExitCheck.status, LeakCheckStatus.safe);
  });

  test('labels OS-DNS, IPv6, and WebRTC checks separately and flags OS DNS / direct IPv6 leaks in proxy mode', () {
    final osBash = [
      {'ip': '9.9.9.10', 'country': 'TR', 'country_name': 'Turkey', 'asn': 'AS9121 Turk Telekom', 'type': 'dns'},
    ];
    final r = LeakReport.parse(
      bash,
      IpEvidence(check: check('Hosting')),
      viaNoXray: true,
      osBash: osBash,
      ipv6: null,
      directIpv6: '2001:db8::cafe',
      tunMode: false,
    );
    expect(r.proxyDnsLeak, isFalse);
    expect(r.osDnsLeak, isTrue);
    expect(r.dnsLeak, isTrue);
    expect(r.osDnsServers.single.ip, '9.9.9.10');
    expect(r.osDnsCheck.id, 'os-dns');
    expect(r.osDnsCheck.status, LeakCheckStatus.warning);
    expect(r.ipv6Check.id, 'ipv6');
    expect(r.ipv6Check.status, LeakCheckStatus.leak);
    expect(r.ipv6Check.details.join(' '), contains('2001:db8::cafe'));
    expect(r.webrtcCheck.id, 'webrtc');
    expect(r.webrtcCheck.status, LeakCheckStatus.unavailable);
  });

  test('LeakReport.run probes OS DNS even in proxy mode, routes DNSBL via DoH over proxyPort, and captures IPv6', () async {
    final requests = <(Uri url, int? proxyPort, Map<String, String> headers)>[];
    final osLookups = <String>[];
    var idCount = 0;

    final fakeClient = LeakProbeClient(
      httpGetFn: (url, {int? proxyPort, Map<String, String> headers = const {}, Duration timeout = const Duration(seconds: 20)}) async {
        requests.add((url, proxyPort, headers));
        final s = url.toString();
        if (s == 'https://bash.ws/id') {
          idCount++;
          return (ok: true, status: 200, body: idCount == 1 ? 'aaaa1111bbbb2222' : 'cccc3333dddd4444');
        }
        if (s.contains('aaaa1111bbbb2222?json')) {
          return (ok: true, status: 200, body: jsonEncode(bash));
        }
        if (s.contains('cccc3333dddd4444?json')) {
          return (
            ok: true,
            status: 200,
            body: jsonEncode([
              {'ip': '85.15.1.1', 'country': 'DE', 'country_name': 'Germany', 'asn': 'AS3320 Deutsche Telekom', 'type': 'dns'},
            ])
          );
        }
        if (s == 'https://api6.ipify.org') {
          return (ok: true, status: 200, body: proxyPort != null ? '2a01:4f8::1' : '2001:db8:dead::9');
        }
        if (s.startsWith('https://1.1.1.1/dns-query')) {
          // DroneBL listed (127.0.0.2), all others NXDOMAIN (Status: 3).
          final name = url.queryParameters['name'] ?? '';
          if (name.endsWith('dnsbl.dronebl.org')) {
            return (
              ok: true,
              status: 200,
              body: jsonEncode({
                'Status': 0,
                'Answer': [
                  {'name': name, 'type': 1, 'data': '127.0.0.2'}
                ]
              })
            );
          }
          return (ok: true, status: 200, body: jsonEncode({'Status': 3}));
        }
        if (s.contains('proxycheck.io')) {
          return (ok: true, status: 200, body: jsonEncode(check('Hosting')));
        }
        if (s.contains('torbulkexitlist')) {
          return (ok: true, status: 200, body: '9.9.9.9\n');
        }
        if (s.contains('stat.ripe.net')) {
          return (ok: true, status: 200, body: jsonEncode({'data': {}}));
        }
        return (ok: true, status: 200, body: '');
      },
      osLookupFn: (host, timeout) async {
        osLookups.add(host);
      },
    );

    final report = await LeakReport.run(proxyPort: 10809, viaNoXray: true, tunMode: false, client: fakeClient);

    // OS DNS probe MUST still execute in proxy mode using its own bash.ws ID (never DNSBL zones).
    expect(osLookups, isNotEmpty);
    expect(osLookups.every((h) => h.endsWith('.cccc3333dddd4444.bash.ws')), isTrue);
    expect(osLookups.any((h) => h.contains('dronebl') || h.contains('spamcop')), isFalse);

    // Every DNSBL lookup went through DoH over proxyPort 10809 with application/dns-json.
    final dohCalls = requests.where((r) => r.$1.host == '1.1.1.1' && r.$1.path == '/dns-query').toList();
    expect(dohCalls.length, IpScore.blocklists.length);
    expect(dohCalls.every((r) => r.$2 == 10809), isTrue);
    expect(dohCalls.every((r) => r.$3['Accept'] == 'application/dns-json'), isTrue);

    // DroneBL hit via DoH affected score; IPv6 and OS DNS sections are populated.
    expect(report.score.blocklistHits, ['DroneBL']);
    expect(report.ipv6, '2a01:4f8::1');
    expect(report.directIpv6, '2001:db8:dead::9');
    expect(report.ipv6Check.status, LeakCheckStatus.leak);
    expect(report.osDnsServers.single.ip, '85.15.1.1');
    expect(report.osDnsLeak, isTrue);
    expect(report.proxyDnsLeak, isFalse);
  });

  test('a clean, fully checked home IP gets both bonuses', () {
    final s = LeakReport.parse(bash,
            IpEvidence(check: check('Residential'), registeredCountry: 'NL', rpki: 'valid', torExit: false, blocklists: clean),
            viaNoXray: true)
        .score;
    expect(s.score, 90);
    expect(s.grade, 'A');
    expect(s.checked, IpScore.sourceCount);
  });

  test('a VPN flag and an email blocklist cost points and block the bonuses', () {
    final s = LeakReport.parse(
            bash,
            IpEvidence(
              check: check('VPN', proxy: 'yes', risk: 40),
              registeredCountry: 'NL',
              rpki: 'valid',
              torExit: false,
              blocklists: {...clean, 'bl.spamcop.net': true, 'all.s5h.net': true},
            ),
            viaNoXray: true)
        .score;
    // 60 for a VPN network, -25 for the flag (heavier than the fraud risk), -5 once for email lists.
    expect(s.score, 30);
    expect(s.grade, 'D');
    expect(s.blocklistHits, ['SpamCop', 's5h']);
  });

  test('foreign registration, an invalid route and Tor', () {
    final s = LeakReport.parse(
            bash, IpEvidence(check: check('Business'), registeredCountry: 'US', rpki: 'invalid_asn', torExit: true), viaNoXray: true)
        .score;
    expect(s.score, 20);
    expect(s.factors.map((f) => f.$1), [ScoreFactor.foreignRegistration, ScoreFactor.rpkiInvalid, ScoreFactor.tor]);
  });

  test('missing sources only give part of the bonus', () {
    final s = LeakReport.parse(bash, IpEvidence(check: check('Hosting'), registeredCountry: 'NL'), viaNoXray: true).score;
    expect(s.score, 62);
    expect(s.checked, 2);
  });
}
