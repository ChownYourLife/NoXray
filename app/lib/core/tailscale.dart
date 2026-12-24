import 'dart:convert';
import 'dart:io';

import 'models.dart';
import 'util.dart';

/// Where a Tailscale server's sign-in stands, written by NoXray's Tailscale outbound
/// (core/proxy/tailscale) into the server's folder.
class TailscaleStatus {
  const TailscaleStatus(this.state, {this.url = '', this.message = ''});

  /// 'sign-in', 'signed-in', 'error', or '' before the first try.
  final String state;
  final String url;
  final String message;

  bool get signedIn => state == 'signed-in';

  /// Each server is a device of its own, with its identity in its own folder.
  /// The id can come from an imported file, so it mustn't lead out of [base]: the folder gets deleted.
  static String folder(String base, String id) => '$base/device-${id.replaceAll(RegExp('[^A-Za-z0-9-]'), '_')}';

  static File file(String base, Node node) => File('${folder(base, node.id)}/status.json');

  static TailscaleStatus read(String base, Node node) {
    try {
      final Json j = jsonDecode(file(base, node).readAsStringSync());
      final url = jStr(j, 'url');
      // The control server picks the link, and the system opens it.
      final isWeb = const {'http', 'https'}.contains(Uri.tryParse(url)?.scheme);
      return TailscaleStatus(jStr(j, 'state'), url: isWeb ? url : '', message: jStr(j, 'message'));
    } on Object {
      return const TailscaleStatus('');
    }
  }
}
