import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/core/models.dart';
import 'package:noxray/core/subscription.dart';

void main() {
  bool notice(String name) => SubscriptionDecoder.isNotice(Node()..name = name);

  test('provider notices are recognised, real servers are not', () {
    // Names as one panel sends them.
    expect(notice('6.79 GB / 300.0 GB :حجم مصرف شده  📥'), isTrue);
    expect(notice('147 :روز باقی مانده  📆'), isTrue);
    expect(notice('🤖Bot: @NodelayVPNBot | 📣Channel: @NodelayVPN'), isTrue);
    expect(notice('Expire: 2027-01-01'), isTrue);
    expect(notice('🇩🇪 Nodelay 3'), isFalse);
    expect(notice('🇺🇸 Nodelay  -   آیپی ثابت'), isFalse);
    expect(notice('NY1🇺🇸 -1315364855_9517|📊10.00GB|⏳29D'), isFalse);
    expect(notice('Spoof Tunnel2🇩🇪-kkkkk|📊200.00MB|'), isFalse);
  });
}
