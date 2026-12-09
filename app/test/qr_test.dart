import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noxray/platform/qr.dart';
import 'package:qr/qr.dart';

/// [text] drawn as a black-on-white QR code, [scale] pixels a module, inside a bigger picture.
img.Image qrPicture(String text, {int scale = 6, int margin = 40}) {
  final code = QrImage(QrCode.fromData(data: text, errorCorrectLevel: QrErrorCorrectLevel.M));
  final size = code.moduleCount * scale + margin * 2;
  final picture = img.Image(width: size + 300, height: size + 120)..clear(img.ColorRgb8(255, 255, 255));
  for (var y = 0; y < code.moduleCount; y++) {
    for (var x = 0; x < code.moduleCount; x++) {
      if (!code.isDark(y, x)) continue;
      img.fillRect(picture,
          x1: margin + x * scale,
          y1: margin + y * scale,
          x2: margin + (x + 1) * scale - 1,
          y2: margin + (y + 1) * scale - 1,
          color: img.ColorRgb8(0, 0, 0));
    }
  }
  return picture;
}

void main() {
  const link = 'vless://00000000-0000-4000-8000-000000000001@a.example:443?security=tls&sni=a.example#Test%20server';

  test('reads a share link from a PNG', () {
    expect(QrReader.decodeImage(img.encodePng(qrPicture(link))), link);
  });

  test('reads it from a JPEG of a large screenshot', () {
    final big = img.Image(width: 3000, height: 1900)..clear(img.ColorRgb8(230, 230, 235));
    img.compositeImage(big, qrPicture(link, scale: 8), dstX: 1700, dstY: 900);
    expect(QrReader.decodeImage(img.encodeJpg(big, quality: 85)), link);
  });

  test('null for a picture without a code, and for bytes that are no picture', () {
    expect(QrReader.decodeImage(img.encodePng(img.Image(width: 200, height: 200)..clear(img.ColorRgb8(255, 255, 255)))), isNull);
    expect(QrReader.decodeImage(Uint8List.fromList([1, 2, 3])), isNull);
  });
}
