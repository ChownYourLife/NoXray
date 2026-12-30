# NoXray Product Audit

**Audit date:** 2026-12-24  
**Scope:** Flutter app, native platform integrations, macOS helper, custom Xray/Tailscale core, OpenWrt daemon/UI, CI/CD, release process, documentation, UX, and tests.  
**Revision:** Astra High source recheck, commit `ddbbcf1`. The test counts below come from the original run. The second pass did not run new tests or change the repository. The pre-existing untracked [HANDOFF.md](file:///Users/hosi/NoXray/HANDOFF.md) was left alone.

## Executive summary

NoXray has a solid feature base and a meaningful automated test suite, but it is not ready for a broad security-sensitive release without addressing the privileged networking paths and OpenWrt administration surface. The most urgent risks are:

1. A macOS helper design that lets local processes invoke privileged operations and launch an arbitrary executable as `_noxray`.
2. Windows/Linux TUN elevation that executes scripts and binaries from user-writable locations.
3. An unauthenticated OpenWrt API on `:9090` that exposes credentials and controls the firewall, plus XSS in the companion web UI.
4. Configuration changes that can silently change a route, keep an outdated server active, or discard imported settings.
5. Android VPN foreground-service compatibility and app-selection behavior that need device testing.
6. A release pipeline that builds and executes externally fetched core code in a write-capable job, uses mutable action tags, and can publish unsigned or incompletely verified artifacts.

## Release decisions

The platform recommendations below come from source review. They are not reports of successful attacks or reproduced device failures. Treat the privileged networking and router administration changes as priorities before wider distribution. The compatibility checks below are release criteria for the affected platforms, not confirmed outages.

### 1. Replace the macOS privileged helper boundary

Evidence: [`main.swift`](file:///Users/hosi/NoXray/Sources/NoXrayHelper/main.swift#L314-L369), [`main.swift`](file:///Users/hosi/NoXray/Sources/NoXrayHelper/main.swift#L585-L628), [`main.swift`](file:///Users/hosi/NoXray/Sources/NoXrayHelper/main.swift#L832-L973), [`mac_helper.dart`](file:///Users/hosi/NoXray/app/lib/platform/mac_helper.dart#L46-L54).

The sudoers entry accepts arbitrary arguments. `launch-core` accepts any executable path and runs it under `_noxray`; several kill-switch, TUN, proxy, and uninstall operations only require passwordless sudo. This enables a local process to bypass the kill switch, redirect traffic/DNS, or remove the installation.

**Do first:** move privileged operations behind a signed `SMAppService` LaunchDaemon/XPC boundary; validate the caller audit token and Team ID; allow only the bundled, root-owned, signed core; remove arbitrary CLI dispatch. As an interim measure, restrict `launch-core` to the protected bundled path, require an administrator prompt for uninstall and all state-changing operations, and disable the environment-variable helper override in release builds.

### 2. Remove user-writable code from elevated Windows/Linux TUN execution

Evidence: [`xray_tun.dart`](file:///Users/hosi/NoXray/app/lib/platform/xray_tun.dart#L41-L47), [`xray_tun.dart`](file:///Users/hosi/NoXray/app/lib/platform/xray_tun.dart#L130-L198), [`xray_tun.dart`](file:///Users/hosi/NoXray/app/lib/platform/xray_tun.dart#L239-L262), [`installer.iss`](file:///Users/hosi/NoXray/app/windows/installer.iss#L1-L42).

TUN scripts, configs, binaries, DLLs, logs, and PID files are placed in a user-owned run directory and then elevated with RunAs/pkexec. A local process can replace them before approval and gain Administrator/root execution.

**Do first:** install a SYSTEM/root-owned service and binaries under protected locations (`Program Files` or `/usr/local/lib/noxray`); generate TUN configuration inside the service; use authenticated IPC; never execute scripts or write privileged logs/PIDs in a user-writable directory.

### 3. Authenticate and constrain the OpenWrt web API

Evidence: [`noxray.init`](file:///Users/hosi/NoXray/openwrt/files/noxray.init#L1-L30), [`main.go`](file:///Users/hosi/NoXray/openwrt/src/main.go#L20-L101), [`web.go`](file:///Users/hosi/NoXray/openwrt/src/web.go#L40-L904).

The default listener is `:9090` with no authentication. State and backup endpoints return UUIDs, passwords, WireGuard keys, Tailscale auth keys, and subscription URLs. Mutating endpoints can change configuration, disconnect the router, restore state, and trigger server-side fetches. The CSRF guard is not an authentication mechanism and does not prevent DNS rebinding or framed requests.

**Do first:** bind to a LAN interface by default, require LuCI/ubus session authentication or a strong bearer token, validate the `Host` header, add CSRF tokens, send CSP/frame-ancestors headers, redact secrets from normal state responses, and require an explicit authenticated export for backups.

### 4. Preserve imported settings in the OpenWrt editor

Renaming a WireGuard node can discard its preshared key and keepalive and reset its MTU to 1420. The [save handler](file:///Users/hosi/NoXray/openwrt/src/ui/app.js#L1438-L1479) builds a new nested configuration. The [backend](file:///Users/hosi/NoXray/openwrt/src/web.go#L204-L210) restores only subscription ID and latency before replacing the record. Patch edited fields only. Add a rename-only test that checks all other fields against the imported record.

**Correction to the first audit:** I withdraw the claim that an ordinary OpenWrt firewall reload clears NoXray’s rules. Upstream [fw4 reload](https://github.com/openwrt/firewall4/blob/master/root/sbin/fw4#L167-L180) applies a [ruleset scoped to `inet fw4`](https://github.com/openwrt/firewall4/blob/master/root/usr/share/firewall4/templates/ruleset.uc#L8-L9). NoXray [owns a separate table](file:///Users/hosi/NoXray/openwrt/src/tproxy_rules.go#L50-L68). An [explicit full flush](https://github.com/openwrt/firewall4/blob/master/root/sbin/fw4#L81-L91) is different. Test status accuracy after a full reset and rollback after a [partial apply failure](file:///Users/hosi/NoXray/openwrt/src/tproxy_linux.go#L22-L72). No physical router test was run.

### 5. Make Android VPN service lifecycle compliant

Evidence: [`AndroidManifest.xml`](file:///Users/hosi/NoXray/app/android/app/src/main/AndroidManifest.xml#L1-L103), [`NoXrayVpnService.kt`](file:///Users/hosi/NoXray/app/android/app/src/main/kotlin/io/github/chownyourlife/noxray/NoXrayVpnService.kt#L25-L98), [`Controls.kt`](file:///Users/hosi/NoXray/app/android/app/src/main/kotlin/io/github/chownyourlife/noxray/Controls.kt#L58-L148).

The app calls `startService` without promoting the VPN to the foreground. This raises a compatibility question on Android 8 and later. We did not reproduce a crash or background termination. `START_NOT_STICKY` affects restart behavior. The service already implements [network handoff and conditional retries](file:///Users/hosi/NoXray/app/android/app/src/main/kotlin/io/github/chownyourlife/noxray/NoXrayVpnService.kt#L80-L135).

**Before shipping:** verify foreground-service requirements for the target Android versions. Exercise boot, tile, Doze, app dismissal and handover on devices. Explain how the in-app blocking state differs from Android's always-on lockdown: [teardown releases the tunnel](file:///Users/hosi/NoXray/app/android/app/src/main/kotlin/io/github/chownyourlife/noxray/NoXrayVpnService.kt#L163-L194). If all selected apps have been uninstalled, [only-selected mode can route every app except NoXray](file:///Users/hosi/NoXray/app/android/app/src/main/kotlin/io/github/chownyourlife/noxray/NoXrayVpnService.kt#L149-L159). Pause for reselection rather than silently broadening coverage.

### 6. Close local API and import attack surfaces

Evidence: [`config_builder.dart`](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L270-L279), [`config_builder.dart`](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L386-L391), [`config_builder.dart`](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L1058-L1097), [`app_link.dart`](file:///Users/hosi/NoXray/app/lib/core/app_link.dart#L9-L29), [`app_links.dart`](file:///Users/hosi/NoXray/app/lib/platform/app_links.dart#L14-L31), [`custom_config.dart`](file:///Users/hosi/NoXray/app/lib/core/custom_config.dart#L194-L226).

The local Xray API/proxy configuration needs a strict loopback/auth review, especially where `allowLAN` can expose ports. `noxray://` imports can trigger subscription fetching and connection work without confirmation. Custom config input can select a Tailscale state directory, creating arbitrary writes when attacker-supplied configs are run.

**Do first:** bind management APIs to loopback, require a random per-run token, add an import confirmation and preview, validate URL schemes/hosts and size limits, reject private/link-local metadata targets unless explicitly approved, and allowlist custom-config fields and writable state directories.

## Flutter routing and state

| What a user can see | Change and acceptance check |
|---|---|
| With optional desktop hot swap, a secondary server can keep using its old endpoint after an edit. [Tags use IDs](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L213-L235) and [the swap skips loaded tags](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L1435-L1473). | Compare definitions, not just IDs. Fall back to a restart when a loaded definition changes. Extend the [hot-swap test](file:///Users/hosi/NoXray/app/test/hot_swap_test.dart#L43-L61) to edit a secondary endpoint without changing its ID. |
| A [subscription edit](file:///Users/hosi/NoXray/app/lib/ui/subscriptions.dart#L217-L271) can race an [older refresh](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L2158-L2254). The new URL remains saved, but old nodes and usage can be applied under it. This is a source finding, not a reproduced race. | Track a revision per subscription. Start fetch A, save URL B, complete A last and assert that A cannot replace B’s results. |
| A [subscription refresh removes missing hops](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L2229-L2232) from both failover groups and sequential chains. A two-hop route can silently become one hop. | Allow groups to lose candidates, but mark a sequential chain incomplete and ask for a replacement. Verify the [builder’s missing-hop check](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L514-L524) still runs. |
| [Auto and Groups already support failover](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L492-L618). [Auto takes the first 32 eligible servers across all subscriptions and local entries](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L462-L468). | Show the eligible count, current choice and reason for switching. The [current test](file:///Users/hosi/NoXray/app/test/core_config_test.dart#L328-L350) checks config acceptance. Simulate an outage and include a 33rd eligible server. |
| A switch during a [traffic check](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L1708-L1724) can leave a stale error or “Checking traffic” after a [successful swap](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L1470-L1478). | Clear the previous result and start a new check for the new target. Ignore late results from the old one. |

## High-priority security and reliability fixes (P1)

- **Kill-switch defaults and recovery:** `allowDNS`/`allowLAN` defaults and pf rules can permit DNS/LAN bypass; crash, sleep/wake, interface changes, and un-awaited teardown can leave protection inconsistent. Review [`models.dart`](file:///Users/hosi/NoXray/app/lib/core/models.dart#L864-L867), [`main.swift`](file:///Users/hosi/NoXray/Sources/NoXrayHelper/main.swift#L820-L905), [`app_state.dart`](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L984-L1121), and [`config_builder.dart`](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L1069-L1131). Use fail-closed defaults, flush existing pf state, verify post-enable state, and centralize crash/sleep/network recovery.
- **Leak test correctness:** [`leak_test.dart`](file:///Users/hosi/NoXray/app/lib/platform/leak_test.dart#L171-L300) can report “no leak” for non-Iran DNS leaks, skips OS DNS checks in proxy modes, sends DNSBL lookups through the system resolver, and hides IPv6. Route probes through DoH over the intended path and label proxy-exit, OS-DNS, IPv6, and WebRTC checks separately.
- **Updater and asset verification:** [`updater.dart`](file:///Users/hosi/NoXray/app/lib/platform/updater.dart#L31-L84), [`build_core.sh`](file:///Users/hosi/NoXray/app/tool/build_core.sh#L149-L160), [`build_core.ps1`](file:///Users/hosi/NoXray/app/tool/build_core.ps1#L145-L165), and [`openwrt/build.sh`](file:///Users/hosi/NoXray/openwrt/build.sh#L64-L66) need fail-closed signatures/checksums. The Windows updater verifies a GitHub digest, but that does not protect against a compromised release/account and there is no Authenticode trust chain.
- **OpenWrt daemon supervision:** [`engine.go`](file:///Users/hosi/NoXray/openwrt/src/engine.go#L337-L436) can leave the engine disconnected after a failed reload and lacks a robust dead-instance watchdog. Add transactional restart, exponential backoff, health probes, and an explicit degraded state.
- **Tailscale concurrency and resource handling:** [`chain.go`](file:///Users/hosi/NoXray/app/core/proxy/tailscale/chain.go#L42-L125) and [`tailscale.go`](file:///Users/hosi/NoXray/app/core/proxy/tailscale/tailscale.go#L180-L458) have global proxy state, missing request timeouts, half-close/goroutine leak risks, readiness failure paths, and race-prone mutable state. Scope proxy state per instance, propagate request contexts, add deadlines, and run the race detector in CI.
- **Secrets and backup policy:** [`AndroidManifest.xml`](file:///Users/hosi/NoXray/app/android/app/src/main/AndroidManifest.xml#L11-L14) leaves auto-backup enabled for app files containing state and keys. Disable backup for secrets or explicitly exclude those paths; tighten file permissions atomically.

## Product, UX, and performance improvements

### Flutter client

- Fix the automatic plain-look fallback state mismatch and unregister the frame callback: [`gpu_guard.dart`](file:///Users/hosi/NoXray/app/lib/ui/gpu_guard.dart#L49-L59), [`app_state.dart`](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L1667-L1682), [`settings.dart`](file:///Users/hosi/NoXray/app/lib/ui/settings.dart#L47-L52).
- Stop the unbounded `_RenderGlassBackdrop` post-frame loop. It repeatedly walks the render tree for stationary glass controls: [`liquid_glass.dart`](file:///Users/hosi/NoXray/app/lib/ui/liquid_glass.dart#L803-L820).
- Add keyboard focus, activation and visible focus rings to [Import menu rows](file:///Users/hosi/NoXray/app/lib/ui/widgets.dart#L643-L686) and [default glass switches](file:///Users/hosi/NoXray/app/lib/ui/liquid_glass.dart#L1194-L1207). [Global shortcuts](file:///Users/hosi/NoXray/app/lib/ui/shell.dart#L85-L108) and [some glass controls](file:///Users/hosi/NoXray/app/lib/ui/liquid_glass.dart#L1008-L1016) already support keyboard use. Test whether a keyboard-only user can complete a first import without clipboard shortcuts.
- Replace the 300-row `Column` in Connections with a lazy list and throttle/filter logs incrementally: [`connections.dart`](file:///Users/hosi/NoXray/app/lib/ui/connections.dart#L38-L131), [`logs.dart`](file:///Users/hosi/NoXray/app/lib/ui/logs.dart#L78-L115).
- Keep the [existing Import button](file:///Users/hosi/NoXray/app/lib/ui/dashboard.dart#L29-L41). When the user has no servers, make the [large fox button](file:///Users/hosi/NoXray/app/lib/ui/dashboard.dart#L123-L129) open the same menu instead of showing [“Choose a server first”](file:///Users/hosi/NoXray/app/lib/state/app_state.dart#L702-L704). Add recovery actions to failure messages and follow/pause controls to live logs.
- Fix compact-width server-row overflow and Persian RTL directionality in switches, chain arrows, URL/port fields, and technical editors: [`servers.dart`](file:///Users/hosi/NoXray/app/lib/ui/servers.dart#L990-L1046), [`chains.dart`](file:///Users/hosi/NoXray/app/lib/ui/chains.dart#L87-L92), [`settings.dart`](file:///Users/hosi/NoXray/app/lib/ui/settings.dart#L783-L795).
- Add frame-bench scenarios for live logs and Connections updates, not only static pages.

### OpenWrt UI and router product

- Mobile navigation currently omits Subscriptions and Logs; add a More sheet or secondary navigation.
- Replace dynamic inline `onclick` JavaScript with `data-*` attributes and delegated listeners to eliminate DOM XSS: [`app.js`](file:///Users/hosi/NoXray/openwrt/src/ui/app.js#L42-L860).
- Add router health indicators: memory pressure, nft table presence, flow-offloading conflicts, DNS rebind status, and Tailscale key expiry.
- Package as an OpenWrt `.ipk`/`.apk` with `fw4` integration and conffile handling rather than relying only on a manual tarball/install script.
- Expose Tailscale peers, exit-node candidates, MagicDNS suffix, DERP/direct status, and logout/reset controls. Headscale custom MagicDNS domains must not be hardcoded to `ts.net`.

## Architecture, CI/CD, and distribution

1. Pin every GitHub Action to a full commit SHA. The current mutable tags and write-capable workflow are documented in [`core-update.yml`](file:///Users/hosi/NoXray/.github/workflows/core-update.yml#L12-L64) and [`release.yml`](file:///Users/hosi/NoXray/.github/workflows/release.yml#L17-L136).
2. Split core build/test from PR creation. The unprivileged job should never execute externally fetched code while holding `contents: write` or `pull-requests: write`.
3. Add a required pull-request gate for analysis and full Flutter, Swift and Go suites. [OpenWrt tests already run on matching pushes](file:///Users/hosi/NoXray/.github/workflows/openwrt.yml#L8-L33) and [core updates run config tests](file:///Users/hosi/NoXray/.github/workflows/core-update.yml#L55-L70). Neither covers a typical PR end to end.
4. Make release signing fail closed. Require macOS notarization/signing and Windows Authenticode before claiming trusted installers; never silently skip GPG signatures or clobber published assets.
5. Align the [macOS 12 support claim](file:///Users/hosi/NoXray/README.md#L56) with the [Swift helper’s macOS 13 target](file:///Users/hosi/NoXray/Package.swift#L7). The [build script](file:///Users/hosi/NoXray/app/tool/build_macos.sh#L24-L40) copies a host-built helper. The local binary was arm64 with minimum OS 13. Verify both architectures and deployment targets in the actual release archive before promising Intel or Monterey support. No published binary was tested.
6. Pin Go/Flutter versions and dependency hashes. Avoid floating `go get`, mutable external branches, and unpinned tool installers.
7. Decide whether the legacy Swift app is maintained or archived. The Flutter product and root Swift product create duplicate models/config/link/subscription logic; document the boundary and remove dead product code after a migration window.
8. Publish OpenWrt artifacts in the official release and add third-party notices for geo data, fonts, Wintun, and bundled components.
9. Add `SECURITY.md`, `CHANGELOG.md`, `CONTRIBUTING.md`, and bilingual troubleshooting docs. Update README claims about privacy/network probes, signing requirements, supported platforms, OpenWrt, and current failover behavior.

## Baseline and confidence

- Flutter 3.50.1: `flutter analyze` exits non-zero with **26 info-level issues**, 0 warnings, 0 errors. Main cleanup: deprecated Material APIs, one missing brace, and two doc-comment HTML warnings.
- Flutter tests: **125 passed, 0 failed, 1 skipped**. The skipped cancellation test requires `NOXRAY_CORE`.
- OpenWrt tests: **36 top-level tests plus 11 subtests passed**.
- Go vet: **0 issues** for the production overlay. The Tailscale integration test cannot set up because a transitive `go.sum` entry is missing, and the overlay script excludes `*_test.go`.
- Swift package tests: **18 passed, 0 failed**.
- The Astra pass reviewed source paths, including Flutter core and state. No end-to-end device tests, release installation, live traffic measurements or GPU benchmarks were run. The source checks identify behaviors to test, not incident rates.

## Recommended sequence

### First 48 hours

1. Disable/restrict the macOS helper and elevated TUN paths while replacing their IPC boundary.
2. Put OpenWrt API authentication and LAN-only binding behind a feature flag/default-safe release; fix XSS.
3. Stop the OpenWrt editor from discarding imported fields on rename. Test rollback after a partial firewall update separately.
4. Fix Android foreground-service startup and add a persistent disconnect notification.
5. Freeze release automation until actions are SHA-pinned and core-update is split into unprivileged build and privileged PR creation.

### Next 1–2 weeks

1. Correct leak-test semantics, DNS/LAN kill-switch defaults, updater/geo fail-closed checks, and secret backup exclusions.
2. Add CI quality gates, race tests, generated-config smoke tests, and protocol round-trip tests.
3. Fix the Flutter refresh race, stale hot-swap endpoints and silent chain shortening. Test router reconnect and Tailscale timeouts.
4. Fix Flutter keyboard access, glass render-loop cost, live-list performance, onboarding, and compact/RTL layouts.

### Next release cycle

1. Deliver signed/notarized multi-architecture installers and official OpenWrt release artifacts.
2. Show users which servers Auto considers and when it last switched. Document recurring [health probes](file:///Users/hosi/NoXray/app/lib/core/config_builder.dart#L612-L617) in the [privacy section](file:///Users/hosi/NoXray/README.md#L116-L129).
3. Resolve the legacy Swift/Flutter ownership decision and publish security, privacy, troubleshooting, changelog, and third-party-license documentation.
4. Build a cross-platform parity matrix and mark every platform feature as implemented, partial, or planned.
