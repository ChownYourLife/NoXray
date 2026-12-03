import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  /// Persian runs right to left, so the window buttons move to the right edge, as on a Mac set to an RTL language.
  private var buttonsTrailing = false
  private var buttonsLeadingX: [CGFloat] = []

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    let channel = FlutterMethodChannel(name: "noxray/window", binaryMessenger: flutterViewController.engine.binaryMessenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard call.method == "setButtonsTrailing", let trailing = call.arguments as? Bool else {
        result(FlutterMethodNotImplemented)
        return
      }
      self?.buttonsTrailing = trailing
      self?.layoutWindowButtons()
      result(nil)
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

  private func layoutWindowButtons() {
    let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { standardWindowButton($0) }
    guard buttons.count == 3, let bar = buttons[0].superview else { return }
    if buttonsLeadingX.isEmpty {
      if !buttonsTrailing && buttons[0].frame.minX > bar.bounds.midX { return }
      buttonsLeadingX = buttons.map { $0.frame.minX }
    }
    for (button, x) in zip(buttons, buttonsLeadingX) {
      let newX = buttonsTrailing ? bar.bounds.width - x - button.frame.width : x
      if button.frame.minX != newX { button.setFrameOrigin(NSPoint(x: newX, y: button.frame.minY)) }
    }
  }
}
