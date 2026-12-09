import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:noxray/platform/system.dart';
import 'package:noxray/state/app_state.dart';

import 'qr_test.dart' show qrPicture;

void main() {
  const link = 'trojan://pw@imported.example:443?sni=imported.example#Imported';

  test('a web address with share links, and one with a QR picture, both import', () async {
    Paths.base = Directory.systemTemp.createTempSync('noxray-import').path;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      final body = request.uri.path == '/qr.png' ? img.encodePng(qrPicture(link)) : utf8.encode('$link\n');
      request.response
        ..add(body)
        ..close();
    });
    final state = AppState();
    await state.importFromUrl('http://127.0.0.1:${server.port}/links.txt');
    await state.importFromUrl('http://127.0.0.1:${server.port}/qr.png');
    expect(state.store.nodes.map((n) => n.name), ['Imported', 'Imported']);
    await server.close(force: true);
  });

  test('a file that is neither text nor a QR picture imports nothing', () {
    Paths.base = Directory.systemTemp.createTempSync('noxray-import').path;
    final state = AppState();
    state.importFile(img.encodePng(img.Image(width: 50, height: 50)));
    expect(state.store.nodes, isEmpty);
  });
}
