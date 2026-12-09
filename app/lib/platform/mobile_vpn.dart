import 'package:flutter/services.dart';

/// Android and iOS run Xray inside the system VPN (VpnService / Network Extension), so the app
/// talks to native code over these channels.
///
/// Contract (the native side implements it):
/// * `prepare` {assets: geo-file folder} → bool. Android: asks for VPN permission and puts the geo
///   files shipped in the APK into `assets`. iOS: saves the tunnel configuration.
/// * `start` {config: Xray JSON, name: String, assets: geo-file folder, mtu: int, killSwitch: bool,
///   appMode: [VpnAppMode] name, apps: package names}. Returns at once; an event then says
///   'connected', or 'failed' (or 'blocking' when the kill switch keeps the VPN closed). Started while
///   on, it swaps Xray behind the same VPN interface.
/// * `stop` {block: bool}: with block the VPN stays up with nothing behind it ('blocking').
/// * `status` → 'disconnected' | 'connecting' | 'connected' | 'blocking'.
/// * `startTest` {id, config: Xray JSON, assets} → String? (null, or why it failed): a delay-test
///   instance beside the VPN's. `stopTest` {id} ends it. Android only.
/// * `options` {startOnBoot, allowAutomation, autoReconnect: bool}: settings the native side reads
///   without Flutter (start on boot, automation intents, reconnect). Android only.
/// * `apps` → [{package, label, system: bool}], `appIcon` {package} → PNG bytes or null,
///   `openVpnSettings`. Android only.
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
    String appMode = 'all',
    List<String> apps = const [],
  }) =>
      _channel.invokeMethod<void>('start', {
        'config': config,
        'name': name,
        'assets': assets,
        'mtu': mtu,
        'killSwitch': killSwitch,
        'appMode': appMode,
        'apps': apps,
      });

  static Future<void> stop({bool block = false}) => _channel.invokeMethod<void>('stop', {'block': block});

  static Future<List<({String package, String label, bool system})>> apps() async => [
        for (final app in await _channel.invokeListMethod<Map<Object?, Object?>>('apps') ?? const [])
          (package: '${app['package']}', label: '${app['label']}', system: app['system'] == true),
      ];

  static Future<Uint8List?> appIcon(String package) =>
      _channel.invokeMethod<Uint8List>('appIcon', {'package': package});

  static Future<void> options(Map<String, bool> options) => _channel.invokeMethod<void>('options', options);

  static Future<void> openVpnSettings() => _channel.invokeMethod<void>('openVpnSettings');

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
