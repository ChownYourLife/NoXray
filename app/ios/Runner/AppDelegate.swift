import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var links: AppLinks?
  private var vpn: VPNManager?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "NoXrayLinks") {
      links = AppLinks(registrar: registrar)
    }
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "NoXrayVPN") {
      vpn = VPNManager(registrar: registrar)
    }
  }
}

/// The `noxray/link` channel (contract in lib/platform/app_links.dart).
final class AppLinks: NSObject, FlutterSceneLifeCycleDelegate {
  private let channel: FlutterMethodChannel
  /// Links that arrived before Dart asked for them; nil once Dart is listening.
  private var pending: [String]? = []

  init(registrar: FlutterPluginRegistrar) {
    channel = FlutterMethodChannel(name: "noxray/link", binaryMessenger: registrar.messenger())
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "initial", let self else { return result(FlutterMethodNotImplemented) }
      result(self.pending ?? [])
      self.pending = nil
    }
    registrar.addSceneDelegate(self)
  }

  func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions?) -> Bool {
    take(connectionOptions?.urlContexts ?? [])
    return false
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    take(URLContexts)
    return true
  }

  private func take(_ contexts: Set<UIOpenURLContext>) {
    for url in contexts.map(\.url) where url.scheme?.lowercased() == "noxray" {
      if pending != nil {
        pending!.append(url.absoluteString)
      } else {
        channel.invokeMethod("open", arguments: url.absoluteString)
      }
    }
  }
}
