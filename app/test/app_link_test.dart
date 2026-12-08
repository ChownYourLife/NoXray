import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/app_link.dart';

void main() {
  test('noxray:// links give the subscription or share link they carry', () {
    const sub = 'https://panel.example.com/sub/abc?flag=1';
    expect(appLinkPayload('noxray://add/$sub'), sub);
    expect(appLinkPayload('NOXRAY://Import/$sub'), sub);
    expect(appLinkPayload('noxray://add/${Uri.encodeComponent(sub)}'), sub);
    expect(appLinkPayload('noxray://install-sub?url=${Uri.encodeComponent(sub)}'), sub);
    expect(appLinkPayload('noxray://add/vless://id@host:443?type=tcp#Name'), 'vless://id@host:443?type=tcp#Name');
  });

  test('links without a payload give null', () {
    expect(appLinkPayload('noxray://'), isNull);
    expect(appLinkPayload('noxray://add/'), isNull);
    expect(appLinkPayload('noxray://add/not-a-link'), isNull);
    expect(appLinkPayload('noxray://add/%E0%A4%A'), isNull);
    expect(appLinkPayload('happ://add/https://example.com/sub'), isNull);
  });
}
