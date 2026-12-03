import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/platform/leak_test.dart';

void main() {
  final bash = [
    {'ip': '5.6.7.8', 'country': 'nl', 'country_name': 'Netherlands', 'asn': 'AS1 Host', 'type': 'ip'},
    {'ip': '1.1.1.1', 'country': 'NL', 'country_name': 'Netherlands', 'asn': 'AS13335 Cloudflare', 'type': 'dns'},
    {'ip': '', 'country': '', 'country_name': '', 'asn': '', 'type': 'conclusion'},
  ];

  test('parses bash.ws and proxycheck.io', () {
    final r = LeakReport.parse(bash, {
      'status': 'ok',
      '5.6.7.8': {'provider': 'Hetzner', 'type': 'Hosting', 'proxy': 'yes', 'risk': 66, 'isocode': 'NL', 'country': 'Netherlands'},
    }, viaNoXray: true);
    expect(r.ip, '5.6.7.8');
    expect(r.countryCode, 'NL');
    expect(r.provider, 'Hetzner');
    expect(r.risk, 66);
    expect(r.flaggedAsProxy, isTrue);
    expect(r.dnsServers.single.ip, '1.1.1.1');
    expect(r.dnsLeak, isFalse);
  });

  test('an Iranian DNS server is a leak; a failed score leaves risk empty', () {
    final r = LeakReport.parse([
      ...bash,
      {'ip': '2.2.2.2', 'country': 'IR', 'country_name': 'Iran', 'asn': 'AS58224 TCI', 'type': 'dns'},
    ], {'status': 'denied'}, viaNoXray: true);
    expect(r.dnsLeak, isTrue);
    expect(r.risk, isNull);
    expect(r.countryCode, 'NL');
    expect(r.provider, 'AS1 Host');
  });
}
