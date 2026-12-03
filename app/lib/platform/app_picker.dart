// Picks an app for per-app mode with the system's own dialog.
import 'dart:io';

import 'system.dart';

/// An Xray `process` matcher for the app the user picks, or null if they cancel.
/// macOS: the .app bundle as a folder ("/Applications/Telegram.app/"), so its helper processes
/// match too. Windows: the .exe's full path.
Future<String?> pickApp() async {
  if (Platform.isMacOS) {
    final result = await runCommand('/usr/bin/osascript', ['-e', 'POSIX path of (choose application as alias)'],
        timeout: const Duration(minutes: 10));
    final path = result.stdout.trim();
    if (!result.ok || path.isEmpty) return null;
    return path.endsWith('/') ? path : '$path/';
  }
  if (Platform.isWindows) {
    const script = r"Add-Type -AssemblyName System.Windows.Forms; $d = New-Object System.Windows.Forms.OpenFileDialog; "
        r"$d.Filter = 'Programs (*.exe)|*.exe'; if ($d.ShowDialog() -eq 'OK') { $d.FileName }";
    final result =
        await runCommand('powershell', ['-NoProfile', '-STA', '-Command', script], timeout: const Duration(minutes: 10));
    final path = result.stdout.trim();
    if (!result.ok || path.isEmpty) return null;
    return path.replaceAll(r'\', '/');
  }
  return null;
}
