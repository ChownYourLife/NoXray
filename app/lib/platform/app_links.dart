import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'system_proxy.dart' show WindowsRegistry;

/// `noxray://` links the OS opens the app with. The `noxray/link` channel is the same in every
/// runner (Android MainActivity.kt, iOS AppDelegate.swift, macOS MainFlutterWindow.swift,
/// Windows flutter_window.cpp, Linux my_application.cc): `initial` returns the links that arrived
/// before Dart was listening, then the native side sends each new one with `open`.
class AppLinks {
  static const _channel = MethodChannel('noxray/link');

  static Future<void> listen(void Function(String link) onLink) async {
    try {
      await _register();
    } on Object {
      // Links just won't open the app; nothing else depends on it.
    }
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'open' && call.arguments is String) onLink(call.arguments as String);
    });
    try {
      for (final link in await _channel.invokeListMethod<String>('initial') ?? const <String>[]) {
        onLink(link);
      }
    } on MissingPluginException {
      // Older runner without the channel.
    }
  }

  /// Windows and Linux have no installer to claim the scheme, so each launch points it at this
  /// copy of NoXray (the Info.plist and AndroidManifest.xml do it elsewhere).
  static Future<void> _register() async {
    final exe = Platform.resolvedExecutable;
    if (Platform.isWindows) {
      const key = r'Software\Classes\noxray';
      WindowsRegistry.setString(key, '', 'URL:NoXray');
      WindowsRegistry.setString(key, 'URL Protocol', '');
      WindowsRegistry.setString('$key\\shell\\open\\command', '', '"$exe" "%1"');
    } else if (Platform.isLinux) {
      final home = Platform.environment['HOME'] ?? '';
      final data = Platform.environment['XDG_DATA_HOME'] ?? p.join(home, '.local', 'share');
      final file = File(p.join(data, 'applications', 'noxray.desktop'));
      final entry = '[Desktop Entry]\nType=Application\nName=NoXray\nExec="$exe" %u\n'
          'Terminal=false\nNoDisplay=true\nMimeType=x-scheme-handler/noxray;\n';
      if (file.existsSync() && file.readAsStringSync() == entry) return;
      // Written last, so a missing xdg-mime is tried again next launch.
      await Process.run('xdg-mime', ['default', 'noxray.desktop', 'x-scheme-handler/noxray']);
      file.parent.createSync(recursive: true);
      file.writeAsStringSync(entry);
    }
  }
}
