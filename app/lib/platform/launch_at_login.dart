import 'dart:io';

import 'package:path/path.dart' as p;

import 'system_proxy.dart' show WindowsRegistry;

/// Starts NoXray when the user logs in (desktop), hidden in the menu bar / tray.
class LaunchAtLogin {
  static const _label = 'io.github.chownyourlife.NoXray';
  static const _runKey = r'Software\Microsoft\Windows\CurrentVersion\Run';

  /// Set in the environment (macOS) or passed as an argument (Windows, Linux) by the login item.
  static const hiddenFlag = '--hidden';
  static const hiddenVariable = 'NOXRAY_LAUNCHED_AT_LOGIN';

  static String get _home => Platform.environment['HOME'] ?? '';
  static String get _macAgent => p.join(_home, 'Library', 'LaunchAgents', '$_label.plist');
  static String get _linuxEntry =>
      p.join(Platform.environment['XDG_CONFIG_HOME'] ?? p.join(_home, '.config'), 'autostart', 'noxray.desktop');

  static Future<bool> isEnabled() async {
    if (Platform.isMacOS) return File(_macAgent).existsSync();
    if (Platform.isLinux) return File(_linuxEntry).existsSync();
    if (Platform.isWindows) return WindowsRegistry.exists(_runKey, 'NoXray');
    return false;
  }

  static Future<void> setEnabled(bool enabled) async {
    final exe = Platform.resolvedExecutable;
    if (Platform.isMacOS) {
      final file = File(_macAgent);
      if (!enabled) {
        if (file.existsSync()) file.deleteSync();
        return;
      }
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$_label</string>
  <key>ProgramArguments</key>
  <array>
    <string>${_xml(exe)}</string>
  </array>
  <key>EnvironmentVariables</key>
  <dict>
    <key>$hiddenVariable</key>
    <string>1</string>
  </dict>
  <key>RunAtLoad</key>
  <true/>
  <key>ProcessType</key>
  <string>Interactive</string>
  <key>LimitLoadToSessionType</key>
  <string>Aqua</string>
</dict>
</plist>
''');
      return;
    }
    if (Platform.isLinux) {
      final file = File(_linuxEntry);
      if (!enabled) {
        if (file.existsSync()) file.deleteSync();
        return;
      }
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('[Desktop Entry]\nType=Application\nName=NoXray\n'
          'Exec="$exe" $hiddenFlag\nX-GNOME-Autostart-enabled=true\n');
      return;
    }
    if (Platform.isWindows) {
      if (enabled) {
        WindowsRegistry.setString(_runKey, 'NoXray', '"$exe" $hiddenFlag');
      } else {
        WindowsRegistry.delete(_runKey, 'NoXray');
      }
    }
  }

  /// True when this launch came from the login item.
  static bool launchedAtLogin(List<String> arguments) =>
      arguments.contains(hiddenFlag) || Platform.environment[hiddenVariable] == '1';

  static String _xml(String value) =>
      value.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');
}
