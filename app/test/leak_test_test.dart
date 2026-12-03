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
  });

  test('an Iranian DNS server is a leak; without proxycheck.io there is no score', () {
    final r = LeakReport.parse([
      ...bash,
      {'ip': '2.2.2.2', 'country': 'IR', 'country_name': 'Iran', 'asn': 'AS58224 TCI', 'type': 'dns'},
    ], const IpEvidence(check: {'status': 'denied'}), viaNoXray: true);
    expect(r.dnsLeak, isTrue);
    expect(r.score.score, isNull);
    expect(r.provider, 'AS1 Host');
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
