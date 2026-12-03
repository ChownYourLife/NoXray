import AppKit
import SwiftUI

@main
@MainActor
struct NoXrayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel(traffic: state.traffic)
                .environmentObject(state)
        } label: {
            MenuBarLabel(state: state)
        }
        .menuBarExtraStyle(.window)

        Window("NoXray", id: "main") {
            MainWindow()
                .environmentObject(state)
        }
        .defaultSize(width: 1000, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandMenu("Connection") {
                Button(state.status.isOn ? "Disconnect" : "Connect") { state.toggleConnection() }
                    .keyboardShortcut("k", modifiers: [.command])
                Button("Import from Clipboard") { state.importFromClipboard() }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
                Button("Update All Subscriptions") { Task { await state.refreshAllSubscriptions() } }
                    .keyboardShortcut("u", modifiers: [.command, .shift])
                Button("Test All Servers") { Task { await state.testAll() } }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
            }
        }
    }
}

struct MenuBarLabel: View {
    @ObservedObject var state: AppState

    var body: some View {
        Image(systemName: state.menuBarSymbol)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar app: no Dock icon until the main window is shown.
        NSApp.setActivationPolicy(.accessory)
        if UserDefaults.standard.bool(forKey: "hideWindowOnLaunch") {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 300_000_000)
                for window in NSApp.windows where window.title == "NoXray" { window.close() }
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let state = AppState.shared
        guard state.needsCleanupOnQuit else {
            state.saveNow()
            return .terminateNow
        }
        Task { @MainActor in
            await state.prepareForQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}
