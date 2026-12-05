# Plan: kill switch for chosen apps (macOS)

The goal: the user picks apps (Telegram, a browser, a torrent client), and those apps can't reach the internet unless NoXray is protecting them. Other apps keep working normally. The current kill switch stays as the "block everything" option.

## Why it needs a Network Extension

The current kill switch is a pf (packet filter) rule set loaded by the helper. pf can match addresses, ports and interfaces, but it never knows which process sent a packet, so it can't block one app and not another.

The macOS API that does know the app is a content filter: a Network Extension system extension (`NEFilterDataProvider`). macOS hands it every new network flow along with the sending process's audit token, and the extension answers allow or drop. From the audit token it can read the code-signing identifier (for example `org.telegram.desktop`) and team ID.

## What it costs before any code

- A paid Apple Developer Program membership ($99 a year). Free accounts can't use Network Extension or System Extension entitlements.
- A Developer ID Application certificate.
- Two App IDs, one for NoXray and one for the extension (`io.github.chownyourlife.noxray.filter`), with the Network Extension (content filter) and System Extension capabilities.
- Developer ID provisioning profiles for both, since these entitlements need a profile embedded in each bundle even outside the App Store.
- Notarization (an app-specific password or API key for `notarytool`). Users would otherwise see Gatekeeper warnings, and macOS won't activate an extension from an unnotarized app.

The current builds are signed ad hoc (`codesign --sign -`), and none of this works with ad hoc signing. Ad hoc builds will keep working; they just won't offer the per-app option.

## How it works

1. **The extension.** A small Swift program built from this repo's `Package.swift` (like `NoXrayHelper`) and wrapped into `io.github.chownyourlife.noxray.filter.systemextension` inside `NoXray.app/Contents/Library/SystemExtensions/`. It's sandboxed, as Apple's SimpleFirewall sample is. Building it with SwiftPM rather than as an Xcode target matters because `Runner.xcodeproj` isn't in git; `tool/bootstrap.sh` generates it with `flutter create`.
2. **Its rule.** For a flow from a chosen app, allow it when NoXray is protecting and the flow is either going to NoXray's local proxy ports on 127.0.0.1 (system proxy mode) or NoXray is in TUN mode. Drop it otherwise. Flows from every other app are allowed without inspection. Matching uses the signing identifier as a prefix plus the team ID, so `com.google.Chrome` also covers `com.google.Chrome.helper`.
3. **Connections that are already open.** A content filter decides on new flows. For chosen apps the extension asks to keep watching their data, so when protection drops it can cut connections that were opened while it was up.
4. **Talking to the app.** The app and the extension talk over XPC (a Mach service named in the extension's Info.plist, the pattern Apple's sample uses). The app sends the app list and the protection state each time either changes. If the app quits or crashes, the XPC connection drops and the extension treats that as unprotected, so chosen apps are blocked rather than leaking. Xray crashes are already detected by `AppState`, which updates the state.
5. **Activation.** The first time the user turns it on, the app sends an `OSSystemExtensionRequest`. macOS then asks the user to allow it in System Settings › General › Login Items & Extensions, and shows its "would like to filter network content" prompt. After that the app enables the filter with `NEFilterManager`. The app has to run from /Applications for activation to work, which the installer already does.

## Work, in order

1. **Spike (about a day).** A throwaway extension that drops every flow from one hard-coded bundle ID, signed and notarized, installed on a test Mac. It answers the questions that decide everything else: activation works from this app layout, the audit token gives the right identifier for Telegram, Chrome and its helpers, and open connections can be cut.
2. **Extension.** The SwiftPM target, the bundle assembly, entitlements and sandbox, the rule from step 2 above and the XPC listener.
3. **macOS side of the app.** Swift in `macos/Runner/`: activation, enabling and disabling the filter, the XPC client, and a `noxray/app_filter` method channel for Dart.
4. **Dart.** `KillSwitchSettings` gains a mode (all traffic or chosen apps) and a list of apps. A picker in Settings › Kill switch, choosing `.app` bundles from /Applications and reading each one's bundle ID and team ID. `AppState` sends the protection state on every connect, disconnect, TUN change and Xray crash. Persian strings for all of it.
5. **Build.** `tool/build_macos.sh` signs with Developer ID when `NOXRAY_SIGN_ID` and the profile paths are set, embeds the profiles, notarizes and staples. Without them it builds as today, ad hoc and without the extension, and the app hides the per-app option.
6. **Testing.** Proxy and TUN modes; connect, disconnect, Xray killed, NoXray force-quit, Mac asleep and woken, network change; chosen apps blocked or allowed in each case, and unchosen apps never touched. Also turning the feature off and uninstalling, which must deactivate the extension.

## Risks and open questions

- Apps that hand networking to another process (some Electron apps, apps using system services such as `nsurlsessiond` for downloads) won't be matched by their own bundle ID. The spike should check the apps users care about most.
- Content filters see TCP and UDP flows. Traffic in raw sockets is out of scope.
- Running the pf kill switch and the per-app filter together adds nothing, so the setting is one or the other.
- The same extension type family can later route chosen apps through Xray (`NETransparentProxyProvider`, a per-app VPN) instead of only blocking them. That's a separate project, but it reuses all the signing work.

## Decision needed

Everything depends on the Apple Developer Program membership and a Developer ID certificate. With those, the spike is the first step.
