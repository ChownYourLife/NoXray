import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noxray/platform/updater.dart';
import 'package:noxray/state/app_state.dart';

void main() {
  test('appVersion matches pubspec.yaml', () {
    final version = RegExp(r'^version: (\S+?)(\+\d+)?$', multiLine: true).firstMatch(File('pubspec.yaml').readAsStringSync())!;
    expect(appVersion, version[1]);
  });

  test('versions compare by number', () {
    expect(Updater.isNewer('2.10.0', '2.9.1'), isTrue);
    expect(Updater.isNewer('3', '2.9.9'), isTrue);
    expect(Updater.isNewer('2.2.0', '2.2.0'), isFalse);
    expect(Updater.isNewer('2.1.9', '2.2.0'), isFalse);
    expect(Updater.isNewer('nightly', '2.2.0'), isFalse);
  });

  test('a newer release picks the installer and its digest', () {
    final json = {
      'tag_name': 'v2.3.0',
      'html_url': 'https://github.com/ChownYourLife/NoXray/releases/tag/v2.3.0',
      'assets': [
        {'name': 'NoXray-macos.zip', 'browser_download_url': 'https://x/mac', 'digest': 'sha256:00'},
        {'name': Updater.installerName, 'browser_download_url': 'https://x/setup.exe', 'digest': 'sha256:ABCD'},
      ],
    };
    final release = Updater.parse(json, '2.2.0')!;
    expect(release.version, '2.3.0');
    expect(release.installer.toString(), 'https://x/setup.exe');
    expect(release.sha256, 'abcd');
    expect(Updater.parse(json, '2.3.0'), isNull);
    // The old "v2" tag (2.1.0) is never offered over 2.2.0.
    expect(Updater.parse({'tag_name': 'v2', 'assets': []}, '2.2.0'), isNull);
  });
}
