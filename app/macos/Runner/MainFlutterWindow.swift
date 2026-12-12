import Cocoa
import FlutterMacOS
import SwiftUI

class MainFlutterWindow: NSWindow {
  /// Persian runs right to left, so the window buttons move to the right edge, as on a Mac set to an RTL language.
  private var buttonsTrailing = false
  private var buttonsLeadingX: [CGFloat] = []
  private var buttonsY: [CGFloat] = []
  /// Liquid Glass: the buttons sit inside the floating sidebar, this far in from AppKit's spot.
  private var buttonsOffset = CGSize.zero
  private var links: AppLinks?
  private var menuBar: MenuBarPopoverController?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    links = AppLinks(registrar: flutterViewController.registrar(forPlugin: "NoXrayLinks"))
    menuBar = MenuBarPopoverController(messenger: flutterViewController.engine.binaryMessenger)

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

// MARK: - Menu Bar Popover

private struct PopoverServerItem: Identifiable {
  let key: String
  let flag: String
  let name: String
  let msText: String
  let selected: Bool
  var id: String { key }
}

private final class MenuBarViewModel: ObservableObject {
  @Published var status: String = "disconnected"
  @Published var connectStage: Int = -1
  @Published var failedStage: Int = -1
  @Published var statusTitle: String = "Not connected"
  @Published var targetName: String = "No server selected"
  @Published var autoActiveName: String = ""
  @Published var isOn: Bool = false
  @Published var isBusy: Bool = false
  @Published var uploadText: String = "0 B/s"
  @Published var downloadText: String = "0 B/s"
  @Published var alertMessage: String = ""
  @Published var isPersian: Bool = false
  @Published var selectedKey: String = ""
  @Published var topServers: [PopoverServerItem] = []

  // Localized labels
  @Published var labelConnect: String = "Connect"
  @Published var labelDisconnect: String = "Disconnect"
  @Published var labelCancel: String = "Cancel"
  @Published var labelAuto: String = "Auto (fastest)"
  @Published var labelFastestHeader: String = "Fastest servers"
  @Published var labelTestSpeeds: String = "Test speeds"
  @Published var labelOpen: String = "Open NoXray"
  @Published var labelQuit: String = "Quit NoXray"
  @Published var labelRenew: String = "Renew"

  func update(from map: [String: Any]) {
    if let v = map["status"] as? String { status = v }
    if let v = map["connectStage"] as? Int { connectStage = v }
    if let v = map["failedStage"] as? Int { failedStage = v }
    if let v = map["statusTitle"] as? String { statusTitle = v }
    if let v = map["targetName"] as? String { targetName = v }
    if let v = map["autoActiveName"] as? String { autoActiveName = v }
    if let v = map["isOn"] as? Bool { isOn = v }
    if let v = map["isBusy"] as? Bool { isBusy = v }
    if let v = map["uploadText"] as? String { uploadText = v }
    if let v = map["downloadText"] as? String { downloadText = v }
    if let v = map["alertMessage"] as? String { alertMessage = v }
    if let v = map["isPersian"] as? Bool { isPersian = v }
    if let v = map["selectedKey"] as? String { selectedKey = v }
    if let list = map["topServers"] as? [[String: Any]] {
      topServers = list.compactMap { item in
        guard let key = item["key"] as? String, let name = item["name"] as? String else { return nil }
        return PopoverServerItem(
          key: key,
          flag: item["flag"] as? String ?? "",
          name: name,
          msText: item["msText"] as? String ?? "",
          selected: item["selected"] as? Bool ?? false
        )
      }
    }
    if let labels = map["labels"] as? [String: String] {
      if let v = labels["connect"] { labelConnect = v }
      if let v = labels["disconnect"] { labelDisconnect = v }
      if let v = labels["cancel"] { labelCancel = v }
      if let v = labels["autoTitle"] { labelAuto = v }
      if let v = labels["fastestTitle"] { labelFastestHeader = v }
      if let v = labels["testSpeeds"] { labelTestSpeeds = v }
      if let v = labels["openApp"] { labelOpen = v }
      if let v = labels["quit"] { labelQuit = v }
      if let v = labels["renew"] { labelRenew = v }
    }
  }
}

private final class MenuBarPopoverController: NSObject, NSPopoverDelegate {
  private let channel: FlutterMethodChannel
  private let viewModel = MenuBarViewModel()
  private var statusItem: NSStatusItem?
  private let popover = NSPopover()
  private var contextMenu: NSMenu?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "noxray/menubar", binaryMessenger: messenger)
    super.init()
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    if let button = item.button {
      button.target = self
      button.action = #selector(onStatusItemClick(_:))
      button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }
    statusItem = item

    popover.behavior = .transient
    popover.animates = true
    popover.delegate = self
    popover.appearance = NSAppearance(named: .darkAqua)
    let rootView = MenuBarPopoverView(
      model: viewModel,
      onToggle: { [weak self] in self?.channel.invokeMethod("toggleConnection", arguments: nil) },
      onSelect: { [weak self] key in self?.channel.invokeMethod("selectTarget", arguments: key) },
      onTestAll: { [weak self] in self?.channel.invokeMethod("testAll", arguments: nil) },
      onOpenApp: { [weak self] in
        self?.popover.performClose(nil)
        self?.channel.invokeMethod("openWindow", arguments: nil)
      },
      onRenew: { [weak self] in
        self?.popover.performClose(nil)
        self?.channel.invokeMethod("openRenewBot", arguments: nil)
      },
      onQuit: { [weak self] in
        self?.popover.performClose(nil)
        self?.channel.invokeMethod("quit", arguments: nil)
      }
    )
    let host = NSHostingController(rootView: rootView)
    host.view.frame = NSRect(x: 0, y: 0, width: 312, height: 390)
    popover.contentViewController = host

    let menu = NSMenu()
    let openItem = NSMenuItem(title: "Open NoXray", action: #selector(onOpenMenu), keyEquivalent: "")
    openItem.target = self
    let quitItem = NSMenuItem(title: "Quit NoXray", action: #selector(onQuitMenu), keyEquivalent: "q")
    quitItem.target = self
    menu.addItem(openItem)
    menu.addItem(NSMenuItem.separator())
    menu.addItem(quitItem)
    contextMenu = menu

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { return result(nil) }
      switch call.method {
      case "setIcon":
        if let args = call.arguments as? [String: Any] {
          if let data = args["bytes"] as? FlutterStandardTypedData, let img = NSImage(data: data.data) {
            img.isTemplate = true
            img.size = NSSize(width: 18, height: 18)
            self.statusItem?.button?.image = img
          }
          if let tip = args["tooltip"] as? String {
            self.statusItem?.button?.toolTip = tip
          }
        }
        result(nil)
      case "updateState":
        if let map = call.arguments as? [String: Any] {
          self.viewModel.update(from: map)
          if let openMenu = self.contextMenu?.items.first {
            openMenu.title = self.viewModel.labelOpen
          }
          if let quitMenu = self.contextMenu?.items.last {
            quitMenu.title = self.viewModel.labelQuit
          }
        }
        result(nil)
      case "destroy":
        self.popover.performClose(nil)
        if let item = self.statusItem {
          NSStatusBar.system.removeStatusItem(item)
          self.statusItem = nil
        }
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  @objc private func onStatusItemClick(_ sender: NSStatusBarButton) {
    if NSApp.currentEvent?.type == .rightMouseUp, let menu = contextMenu {
      popover.performClose(nil)
      statusItem?.menu = menu
      sender.performClick(nil)
      DispatchQueue.main.async { [weak self] in self?.statusItem?.menu = nil }
      return
    }
    if popover.isShown {
      popover.performClose(sender)
    } else {
      popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
      popover.contentViewController?.view.window?.makeKey()
    }
  }

  @objc private func onOpenMenu() {
    channel.invokeMethod("openWindow", arguments: nil)
  }

  @objc private func onQuitMenu() {
    channel.invokeMethod("quit", arguments: nil)
  }

  func popoverDidShow(_ notification: Notification) {
    channel.invokeMethod("popoverVisibilityChanged", arguments: true)
  }

  func popoverDidClose(_ notification: Notification) {
    channel.invokeMethod("popoverVisibilityChanged", arguments: false)
  }
}

private struct FoxMarkShape: View {
  private static let leftHead: [CGFloat] = [0.124, 0.0, 0.1374, 0.369, 0.0, 0.6003, 0.263, 0.716, 0.5008, 1.0, 0.5042, 0.7143, 0.397, 0.7126, 0.4523, 0.2874, 0.3903, 0.2653]
  private static let leftEye: [CGFloat] = [0.2312, 0.4643, 0.2395, 0.4643, 0.407, 0.534, 0.3266, 0.5697]
  private static let leftEar: [CGFloat] = [0.1826, 0.1122, 0.1776, 0.3435, 0.3434, 0.2687]
  private static let leftChin: [CGFloat] = [0.0017, 0.602, 0.2663, 0.7177, 0.4992, 1.0, 0.5025, 0.7143, 0.3987, 0.7143, 0.397, 0.6956, 0.1742, 0.585]
  private static let rightHead: [CGFloat] = [0.876, 0.0, 0.6114, 0.2653, 0.5896, 0.2721, 0.5494, 0.5646, 0.6449, 0.5646, 0.6466, 0.5697, 0.526, 0.9694, 0.737, 0.716, 1.0, 0.6003, 0.8626, 0.3673]
  private static let rightEye: [CGFloat] = [0.7688, 0.4643, 0.6734, 0.5697, 0.593, 0.534, 0.7655, 0.4626]
  private static let rightEar: [CGFloat] = [0.8191, 0.1122, 0.6583, 0.2687, 0.8224, 0.3435]
  private static let rightChin: [CGFloat] = [0.9983, 0.602, 0.8258, 0.585, 0.6114, 0.6922, 0.6047, 0.7058, 0.526, 0.9694, 0.737, 0.716]

  private func polygon(_ values: [CGFloat], in rect: CGRect, into existing: Path? = nil) -> Path {
    var path = existing ?? Path()
    var i = 0
    while i + 1 < values.count {
      let pt = CGPoint(x: rect.minX + values[i] * rect.width, y: rect.minY + values[i + 1] * rect.height)
      if i == 0 {
        path.move(to: pt)
      } else {
        path.addLine(to: pt)
      }
      i += 2
    }
    path.closeSubpath()
    return path
  }

  var body: some View {
    GeometryReader { geo in
      let w = min(geo.size.width, geo.size.height * 1.0153)
      let h = w / 1.0153
      let frame = CGRect(x: (geo.size.width - w) / 2, y: (geo.size.height - h) / 2, width: w, height: h)
      ZStack {
        polygon(Self.leftEye, in: frame, into: polygon(Self.leftHead, in: frame))
          .fill(Color(red: 0.118, green: 0.420, blue: 1.0), style: FillStyle(eoFill: true))
        polygon(Self.rightEye, in: frame, into: polygon(Self.rightHead, in: frame))
          .fill(Color(red: 1.0, green: 0.541, blue: 0.0), style: FillStyle(eoFill: true))
        ForEach(0..<4, id: \.self) { idx in
          let pts = [Self.leftEar, Self.rightEar, Self.leftChin, Self.rightChin][idx]
          polygon(pts, in: frame)
            .fill(Color(red: 0.957, green: 0.969, blue: 1.0))
        }
      }
    }
  }
}

private struct MenuBarPopoverView: View {
  @ObservedObject var model: MenuBarViewModel
  let onToggle: () -> Void
  let onSelect: (String) -> Void
  let onTestAll: () -> Void
  let onOpenApp: () -> Void
  let onRenew: () -> Void
  let onQuit: () -> Void

  private let signalBlue = Color(red: 0.118, green: 0.420, blue: 1.0)
  private let blazeOrange = Color(red: 1.0, green: 0.541, blue: 0.0)
  private let blueText = Color(red: 0.561, green: 0.690, blue: 0.961)
  private let alertRed = Color(red: 0.941, green: 0.518, blue: 0.561)
  private let orangeText = Color(red: 0.941, green: 0.643, blue: 0.345)

  private var statusColor: Color {
    switch model.status {
    case "connected": return blueText
    case "connecting", "disconnecting": return orangeText
    case "failed": return alertRed
    default: return Color(white: 0.65)
    }
  }

  private var actionLabel: String {
    if model.status == "connecting" { return model.labelCancel }
    return model.isOn ? model.labelDisconnect : model.labelConnect
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      // Header: Fox power ring + status + target
      HStack(spacing: 14) {
        Button(action: onToggle) {
          ZStack {
            ringView
            FoxMarkShape()
              .frame(width: 34, height: 34)
              .opacity(model.isOn || model.isBusy ? 1.0 : 0.9)
          }
          .frame(width: 64, height: 64)
        }
        .buttonStyle(.plain)
        .disabled(model.status == "disconnecting")
        .help(actionLabel)

        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 6) {
            Circle().fill(statusColor).frame(width: 7, height: 7)
            Text(model.statusTitle)
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundColor(statusColor)
          }
          Text(model.targetName)
            .font(.system(size: 14.5, weight: .semibold))
            .foregroundColor(.white)
            .lineLimit(1)
          if !model.autoActiveName.isEmpty {
            Text(model.autoActiveName)
              .font(.system(size: 11.5))
              .foregroundColor(Color(white: 0.68))
              .lineLimit(1)
          }
        }
        Spacer(minLength: 0)
        Button(action: onToggle) {
          Text(actionLabel)
            .font(.system(size: 11.5, weight: .semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(model.isOn ? Color.white.opacity(0.12) : signalBlue.opacity(0.85))
            .foregroundColor(.white)
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(model.status == "disconnecting")
      }

      // Live throughput when connected
      if model.status == "connected" {
        HStack {
          HStack(spacing: 5) {
            Text("↑").foregroundColor(blueText)
            Text(model.uploadText).monospacedDigit().foregroundColor(.white)
          }
          Spacer()
          HStack(spacing: 5) {
            Text("↓").foregroundColor(blueText)
            Text(model.downloadText).monospacedDigit().foregroundColor(.white)
          }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.06))
        .cornerRadius(10)
      }

      // Optional expiry/quota alert
      if !model.alertMessage.isEmpty {
        HStack(spacing: 8) {
          Image(systemName: "exclamationmark.triangle.fill")
            .foregroundColor(orangeText)
            .font(.system(size: 12))
          Text(model.alertMessage)
            .font(.system(size: 11.5))
            .foregroundColor(orangeText)
            .lineLimit(2)
          Spacer(minLength: 4)
          Button(model.labelRenew, action: onRenew)
            .font(.system(size: 11, weight: .semibold))
            .buttonStyle(.plain)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(orangeText.opacity(0.22))
            .foregroundColor(orangeText)
            .clipShape(Capsule())
        }
        .padding(9)
        .background(orangeText.opacity(0.10))
        .cornerRadius(10)
      }

      Divider().background(Color.white.opacity(0.10))

      // Quick pick: Auto + top 3 fastest
      VStack(alignment: .leading, spacing: 4) {
        Text(model.labelFastestHeader)
          .font(.system(size: 11, weight: .semibold))
          .foregroundColor(Color(white: 0.58))
          .padding(.horizontal, 4)

        serverButton(
          key: "auto",
          icon: "⚡",
          name: model.labelAuto,
          msText: "",
          selected: model.selectedKey == "auto"
        )

        ForEach(model.topServers) { server in
          serverButton(
            key: server.key,
            icon: server.flag.isEmpty ? "•" : server.flag,
            name: server.name,
            msText: server.msText,
            selected: server.selected
          )
        }
      }

      Divider().background(Color.white.opacity(0.10))

      // Footer actions
      HStack(spacing: 8) {
        Button(action: onTestAll) {
          Label(model.labelTestSpeeds, systemImage: "speedometer")
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(Color(white: 0.85))
        }
        .buttonStyle(.plain)
        Spacer()
        Button(action: onOpenApp) {
          Text(model.labelOpen)
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundColor(blueText)
        }
        .buttonStyle(.plain)
        Text("·").foregroundColor(Color(white: 0.45))
        Button(action: onQuit) {
          Text(model.labelQuit)
            .font(.system(size: 11.5))
            .foregroundColor(Color(white: 0.62))
        }
        .buttonStyle(.plain)
      }
    }
    .padding(14)
    .frame(width: 312)
    .background(Color(red: 0.055, green: 0.082, blue: 0.157))
    .environment(\.layoutDirection, model.isPersian ? .rightToLeft : .leftToRight)
  }

  @ViewBuilder
  private var ringView: some View {
    if model.status == "connected" && model.connectStage < 0 && model.failedStage < 0 {
      Circle()
        .strokeBorder(
          AngularGradient(
            gradient: Gradient(stops: [
              .init(color: blazeOrange, location: 0.0),
              .init(color: blazeOrange, location: 0.5),
              .init(color: signalBlue, location: 0.5),
              .init(color: signalBlue, location: 1.0),
            ]),
            center: .center,
            startAngle: .degrees(-90),
            endAngle: .degrees(270)
          ),
          lineWidth: 3
        )
    } else if model.status == "connecting" || model.connectStage >= 0 {
      let active = max(0, model.connectStage)
      ZStack {
        ForEach(0..<3, id: \.self) { i in
          Circle()
            .trim(from: CGFloat(i) / 3.0 + 0.02, to: CGFloat(i + 1) / 3.0 - 0.02)
            .stroke(i <= active ? signalBlue : Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            .rotationEffect(.degrees(-90))
        }
      }
    } else if model.status == "failed" || model.failedStage >= 0 {
      if model.failedStage >= 0 {
        ZStack {
          ForEach(0..<3, id: \.self) { i in
            let c: Color = i < model.failedStage ? signalBlue.opacity(0.45) : (i == model.failedStage ? alertRed : Color.white.opacity(0.14))
            Circle()
              .trim(from: CGFloat(i) / 3.0 + 0.02, to: CGFloat(i + 1) / 3.0 - 0.02)
              .stroke(c, style: StrokeStyle(lineWidth: 3, lineCap: .round))
              .rotationEffect(.degrees(-90))
          }
        }
      } else {
        Circle().strokeBorder(alertRed.opacity(0.8), lineWidth: 3)
      }
    } else {
      Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 3)
    }
  }

  private func serverButton(key: String, icon: String, name: String, msText: String, selected: Bool) -> some View {
    Button(action: { onSelect(key) }) {
      HStack(spacing: 8) {
        Text(icon).font(.system(size: 13)).frame(width: 18)
        Text(name)
          .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
          .foregroundColor(selected ? .white : Color(white: 0.86))
          .lineLimit(1)
        Spacer(minLength: 4)
        if !msText.isEmpty {
          Text(msText)
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundColor(blueText)
        }
        if selected {
          Image(systemName: "checkmark")
            .font(.system(size: 10.5, weight: .bold))
            .foregroundColor(blueText)
        }
      }
      .padding(.horizontal, 8)
      .padding(.vertical, 6)
      .background(selected ? signalBlue.opacity(0.24) : Color.clear)
      .cornerRadius(8)
    }
    .buttonStyle(.plain)
  }
}
