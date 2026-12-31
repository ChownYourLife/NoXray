import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../core/util.dart';
import '../l10n/l10n.dart';
import 'qr.dart';

/// The photo picker works independently of camera access.
abstract final class MobileQr {
  static String? textOf(BarcodeCapture? capture) {
    for (final code in capture?.barcodes ?? const <Barcode>[]) {
      final text = code.rawValue?.trim();
      if (code.format == BarcodeFormat.qrCode && text != null && text.isNotEmpty) return text;
    }
    return null;
  }

  /// A null result means the user dismissed the picker.
  static Future<String?> pickPhoto() async {
    try {
      final photo = await ImagePicker().pickImage(source: ImageSource.gallery, requestFullMetadata: false);
      if (photo == null) return null;
      return await readPhoto(photo);
    } on NxError {
      rethrow;
    } on Exception {
      throw NxError(tr('Could not read the selected photo.'));
    }
  }

  static Future<String> readPhoto(XFile photo) async {
    String? text;
    try {
      final capture = await MobileScannerPlatform.instance.analyzeImage(
        photo.path,
        formats: const [BarcodeFormat.qrCode],
      );
      text = textOf(capture);
    } on UnsupportedError {
      // Native image analysis is unavailable on the iOS simulator.
      text = await compute(QrReader.decodeImage, await photo.readAsBytes());
    }
    if (text == null || text.trim().isEmpty) throw NxError(tr('No QR code found in this photo.'));
    return text.trim();
  }
}
