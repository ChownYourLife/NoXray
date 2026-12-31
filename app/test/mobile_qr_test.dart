import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:noxray/core/util.dart';
import 'package:noxray/platform/mobile_qr.dart';

import 'qr_test.dart' show qrPicture;

class _PhotoScanner extends MobileScannerPlatform {
  BarcodeCapture? result;
  bool unsupported = false;

  @override
  Future<BarcodeCapture?> analyzeImage(String path, {List<BarcodeFormat> formats = const []}) async {
    expect(formats, [BarcodeFormat.qrCode]);
    if (unsupported) throw UnsupportedError('No native image analysis');
    return result;
  }
}

void main() {
  const link = 'trojan://pw@photo.example:443#Photo';
  late _PhotoScanner scanner;

  setUp(() {
    final original = MobileScannerPlatform.instance;
    addTearDown(() => MobileScannerPlatform.instance = original);
    MobileScannerPlatform.instance = scanner = _PhotoScanner();
  });

  test('photo scans ignore non-QR and empty results without starting the camera', () async {
    scanner.result = const BarcodeCapture(barcodes: [
      Barcode(format: BarcodeFormat.code128, rawValue: '123'),
      Barcode(format: BarcodeFormat.qrCode, rawValue: ' '),
      Barcode(format: BarcodeFormat.qrCode, rawValue: ' $link '),
    ]);
    expect(await MobileQr.readPhoto(XFile('screenshot.png')), link);
  });

  test('an image without a code gets a readable error', () async {
    await expectLater(MobileQr.readPhoto(XFile('blank.png')),
        throwsA(isA<NxError>().having((e) => e.message, 'message', contains('No QR code'))));
  });

  test('a real screenshot decodes when native analysis is unavailable', () async {
    scanner.unsupported = true;
    final photo = XFile.fromData(img.encodePng(qrPicture(link)), mimeType: 'image/png');
    expect(await MobileQr.readPhoto(photo), link);
  });
}
