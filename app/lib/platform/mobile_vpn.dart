import 'package:flutter/services.dart';

/// Android and iOS run Xray inside the system VPN (VpnService / Network Extension), so the app
/// talks to native code over these channels.
///
/// Contract (the native side implements it):
/// * `prepare` {assets: geo-file folder} → bool. Android: asks for VPN permission and puts the geo
///   files shipped in the APK into `assets`. iOS: saves the tunnel configuration.
/// * `start` {config: Xray JSON, name: String, assets: geo-file folder, mtu: int, killSwitch: bool}.
///   Returns at once; an event then says 'connected' or 'failed'.
/// * `stop`, `status` → 'disconnected' | 'connecting' | 'connected' | 'disconnecting'.
/// * `startTest` {id, config: Xray JSON, assets} → String? (null, or why it failed): a delay-test
///   instance beside the VPN's. `stopTest` {id} ends it. Android only.
/// * events: {state: same values or 'failed', message: String?}.
class MobileVpn {
  static const _channel = MethodChannel('noxray/vpn');
  static const _events = EventChannel('noxray/vpn/events');

  static Stream<Map<Object?, Object?>>? _stream;

  static Stream<Map<Object?, Object?>> get events => _stream ??=
      _events.receiveBroadcastStream().map((event) => event is Map ? event : const <Object?, Object?>{});

  static Future<bool> prepare({required String assets}) async =>
      await _channel.invokeMethod<bool>('prepare', {'assets': assets}) ?? false;

  static Future<void> start({
    required String config,
    required String name,
    required String assets,
    int mtu = 1500,
    bool killSwitch = false,
  }) =>
      _channel.invokeMethod<void>('start', {
        'config': config,
        'name': name,
        'assets': assets,
        'mtu': mtu,
        'killSwitch': killSwitch,
      });

  static Future<void> stop() => _channel.invokeMethod<void>('stop');

  static Future<String?> startTest({required String id, required String config, required String assets}) =>
      _channel.invokeMethod<String>('startTest', {'id': id, 'config': config, 'assets': assets});

  static Future<void> stopTest(String id) => _channel.invokeMethod<void>('stopTest', {'id': id});

  static Future<String> status() async => await _channel.invokeMethod<String>('status') ?? 'disconnected';

  /// A readable message for a failed channel call.
  static String describe(Object error) {
    if (error is MissingPluginException) {
      return 'The VPN service for this platform isn\'t built in yet. It\'s the next step of the Flutter port.';
    }
    if (error is PlatformException) return error.message ?? error.code;
    return '$error';
  }
}
