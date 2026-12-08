import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Persian runs right to left, so the window buttons move to the right edge, as on a Mac set to an RTL language.
  private var buttonsTrailing = false
  private var buttonsLeadingX: [CGFloat] = []
  private var buttonsY: [CGFloat] = []
  /// Liquid Glass: the buttons sit inside the floating sidebar, this far in from AppKit's spot.
  private var buttonsOffset = CGSize.zero
  private var links: AppLinks?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    links = AppLinks(registrar: flutterViewController.registrar(forPlugin: "NoXrayLinks"))

    let channel = FlutterMethodChannel(name: "noxray/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      switch call.method {
      case "setButtonsTrailing":
        guard let trailing = call.arguments as? Bool else { return result(FlutterMethodNotImplemented) }
        self?.buttonsTrailing = trailing
      case "setButtonsOffset":
        guard let xy = call.arguments as? [Double], xy.count == 2 else { return result(FlutterMethodNotImplemented) }
        self?.buttonsOffset = CGSize(width: xy[0], height: xy[1])
      case "displayOptions":
        return result(MainFlutterWindow.displayOptions())
      default:
        return result(FlutterMethodNotImplemented)
      }
      self?.layoutWindowButtons()
      result(nil)
    }
    // Reduce Transparency and Increase Contrast change how the glass draws; tell Flutter when they flip.
    NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
    ) { _ in
      channel.invokeMethod("displayOptionsChanged", arguments: MainFlutterWindow.displayOptions())
    }
    // AppKit puts the buttons back on the left whenever it lays out the title bar.
    for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                 NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification] {
      NotificationCenter.default.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
        self?.layoutWindowButtons()
        DispatchQueue.main.async { self?.layoutWindowButtons() }
      }
    }

    super.awakeFromNib()
  }

  private static func displayOptions() -> [String: Bool] {
    let workspace = NSWorkspace.shared
    return [
      "reduceTransparency": workspace.accessibilityDisplayShouldReduceTransparency,
      "increaseContrast": workspace.accessibilityDisplayShouldIncreaseContrast,
    ]
  }

  private func layoutWindowButtons() {
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
    guard buttons.count == 3, let bar = buttons[0].superview else { return }
    if buttonsLeadingX.isEmpty {
      if !buttonsTrailing && buttons[0].frame.minX > bar.bounds.midX { return }
      buttonsLeadingX = buttons.map { $0.frame.minX }
      buttonsY = buttons.map { $0.frame.minY }
    }
    for ((button, x), y) in zip(zip(buttons, buttonsLeadingX), buttonsY) {
      let leadingX = x + buttonsOffset.width
      let newX = buttonsTrailing ? bar.bounds.width - leadingX - button.frame.width : leadingX
      // Down, but not past the title bar's bottom, where the buttons would stop taking clicks.
      let newY = max(0, y - buttonsOffset.height)
      if button.frame.origin != NSPoint(x: newX, y: newY) { button.setFrameOrigin(NSPoint(x: newX, y: newY)) }
    }
  }
}

/// The `noxray/link` channel (contract in lib/platform/app_links.dart).
final class AppLinks: NSObject, FlutterAppLifecycleDelegate {
  private let channel: FlutterMethodChannel
  /// Links that arrived before Dart asked for them; nil once Dart is listening.
  private var pending: [String]? = []

  init(registrar: FlutterPluginRegistrar) {
    channel = FlutterMethodChannel(name: "noxray/link", binaryMessenger: registrar.messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "initial", let self else { return result(FlutterMethodNotImplemented) }
      result(self.pending ?? [])
      self.pending = nil
    }
    registrar.addApplicationDelegate(self)
  }

  func handleOpen(_ urls: [URL]) -> Bool {
    let links = urls.filter { $0.scheme?.lowercased() == "noxray" }.map(\.absoluteString)
    if pending != nil {
      pending!.append(contentsOf: links)
    } else {
      links.forEach { channel.invokeMethod("open", arguments: $0) }
    }
    return !links.isEmpty
  }
}
