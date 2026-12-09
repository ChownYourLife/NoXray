// Reading share links from QR codes: in image files and on the screen (desktop). Phones use
// the camera instead (ui/qr_scan_page.dart).
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:zxing2/qrcode.dart';
import 'package:zxing2/zxing2.dart';

import '../core/util.dart';
import '../l10n/l10n.dart';
import 'system.dart';

abstract final class QrReader {
  /// The text of a QR code in an encoded image (PNG, JPEG, GIF, BMP, WebP), or null.
  static String? decodeImage(Uint8List bytes) {
    final image = img.decodeImage(bytes);
    return image == null ? null : decode(image);
  }

  static String? decode(img.Image image) {
    // Big screenshots decode faster, and often better, a little smaller.
    final candidates = [image, if (image.width > 1800) img.copyResize(image, width: 1800)];
    for (final candidate in candidates) {
      final rgba = candidate.convert(numChannels: 4);
      // BGRA bytes read as little-endian 32-bit words are 0xAARRGGBB, the form zxing wants.
      final pixels = rgba.getBytes(order: img.ChannelOrder.bgra).buffer.asInt32List();
      final bitmap = BinaryBitmap(HybridBinarizer(RGBLuminanceSource(rgba.width, rgba.height, pixels)));
      try {
        return QRCodeReader().decode(bitmap, hints: DecodeHints()..put(DecodeHintType.tryHarder)).text;
      } on ReaderException {
        // Try the next size.
      }
    }
    return null;
  }

  /// Captures every display and returns the first QR code found. Throws [NxError] when the
  /// screen can't be captured.
  static Future<String?> scanScreen() async {
    final dir = Directory(Paths.runDir).createTempSync('screen');
    try {
      final files = await _capture(dir.path);
      for (final file in files) {
        final text = decodeImage(await file.readAsBytes());
        if (text != null) return text;
      }
      return null;
    } finally {
      dir.deleteSync(recursive: true);
    }
  }

  static Future<List<File>> _capture(String dir) async {
    List<File> made() => Directory(dir).listSync().whereType<File>().where((f) => f.lengthSync() > 0).toList();
    if (Platform.isMacOS) {
      // One file per display; macOS asks for Screen Recording permission the first time.
      await runCommand('/usr/sbin/screencapture',
          ['-x', for (var i = 1; i <= 4; i++) p.join(dir, 'display$i.png')]);
    } else if (Platform.isWindows) {
      final out = p.join(dir, 'screen.png').replaceAll("'", "''");
      await runCommand('powershell', [
        '-NoProfile',
        '-Command',
        'Add-Type -AssemblyName System.Windows.Forms,System.Drawing; '
            r'$b=[System.Windows.Forms.SystemInformation]::VirtualScreen; '
            r'$bmp=New-Object System.Drawing.Bitmap $b.Width,$b.Height; '
            r'$g=[System.Drawing.Graphics]::FromImage($bmp); '
            r'$g.CopyFromScreen($b.Left,$b.Top,0,0,$bmp.Size); '
            "\$bmp.Save('$out')",
      ]);
    } else if (Platform.isLinux) {
      final out = p.join(dir, 'screen.png');
      // Wayland first, then the common desktop tools, then X11.
      for (final (tool, args) in [
        ('grim', [out]),
        ('gnome-screenshot', ['-f', out]),
        ('spectacle', ['-b', '-n', '-o', out]),
        ('import', ['-window', 'root', out]),
        ('scrot', ['-o', out]),
      ]) {
        final result = await runCommand(tool, args, timeout: const Duration(seconds: 15));
        if (result.ok && made().isNotEmpty) break;
      }
    }
    final files = made();
    if (files.isEmpty) {
      throw NxError(Platform.isLinux
          ? tr('Couldn\'t capture the screen. Install grim (Wayland) or scrot (X11), or import the QR code as an image file.')
          : tr('Couldn\'t capture the screen.'));
    }
    return files;
  }
}
