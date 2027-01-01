import 'dart:convert';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';
import '../platform/mac_helper.dart';
import '../platform/mobile_vpn.dart';
import '../platform/system.dart';
import '../platform/updater.dart';
import '../state/app_state.dart';
import 'dashboard.dart' show CaptureModePicker;
import 'desktop.dart';
import 'theme.dart';
import 'widgets.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.settings, AppAspect.status});
    return PageBody(maxWidth: 860, children: [
      PageHeader(title: tr('Settings')),
      _Section(title: tr('General'), children: [
        SettingSwitch(
          title: tr('Connect when NoXray starts'),
          value: state.store.settings.autoConnectOnLaunch,
          onChanged: (v) => state.mutate((s) => s.settings.autoConnectOnLaunch = v, aspects: const {AppAspect.settings}),
        ),
        if (!state.usesPacketTunnel)
          SettingSwitch(
            title: tr('Reconnect automatically'),
            subtitle: tr('Restarts Xray up to three times if it stops unexpectedly.'),
            value: state.store.settings.autoReconnect,
            onChanged: (v) => state.mutate((s) => s.settings.autoReconnect = v, aspects: const {AppAspect.settings}),
          ),
        if (isDesktop)
          SettingSwitch(
            title: tr('Switch servers and rules without disconnecting'),
            subtitle: tr('Updates the running Xray core live so active calls and downloads stay open. Only new connections use the change.'),
            value: state.store.settings.hotSwap,
            onChanged: (v) => state.mutate((s) => s.settings.hotSwap = v, aspects: const {AppAspect.settings}),
          ),
        if (NX.glass)
          ValueListenableBuilder<bool>(
            valueListenable: state.plainLook,
            builder: (context, _, __) {
              final plainActive = state.isPlainLookActive;
              final subtitle = state.plainLookForced
                  ? tr('Forced on by --plain or NOXRAY_PLAIN=1.')
                  : state.plainLookAutoActive
                      ? tr('Turned on automatically after slow frames. Turn it off to restore glass effects.')
                      : tr('No glass, blur or shaders. Use it if the window is blank, black or slow. If you can\'t reach this switch, start NoXray with --plain.');
              return SettingSwitch(
                title: tr('Plain look'),
                subtitle: subtitle,
                value: plainActive,
                onChanged: state.plainLookForced ? null : state.setPlainLook,
              );
            },
          ),
        if (Platform.isAndroid) ...[
          SettingSwitch(
            title: tr('Connect when the phone starts'),
            subtitle: tr('Uses the server and settings of your last connection.'),
            value: state.store.settings.startOnBoot,
            onChanged: (v) => state.mutate((s) => s.settings.startOnBoot = v),
          ),
          SettingSwitch(
            title: tr('Allow automation apps'),
            subtitle: tr('Lets apps like Tasker connect and disconnect NoXray.'),
            value: state.store.settings.allowAutomation,
            onChanged: (v) => state.mutate((s) => s.settings.allowAutomation = v),
          ),
        ],
        if (isDesktop)
          SettingSwitch(
            title: tr('Open at login'),
            subtitle: tr('Starts hidden in the {0}.', [Platform.isMacOS ? tr('menu bar') : tr('tray')]),
            value: state.launchAtLogin,
            onChanged: state.setLaunchAtLogin,
          ),
      ]),
      if (state.supportsSystemProxy) const _ProxySection(),
      if (state.supportsSystemProxy) const _ExtraPortsSection(),
      if (state.supportsPerApp) const _PerAppSection(),
      if (state.supportsTun) const _TunSection(),
      if (state.supportsKillSwitch) const _KillSwitchSection(),
      const _DnsSection(),
      const _TuningSection(),
      if (isDesktop) const _CoreSection(),
      _Section(title: tr('About'), children: [
        SettingRow(
          title: 'NoXray $appVersion',
          subtitle: tr('by NoDelay · Flutter build for {0}', [_platformName()]),
        ),
        if (Platform.isWindows) const _UpdateRow(),
        SettingRow(
          title: tr('Data folder'),
          subtitle: Paths.base,
          trailing: OutlinedButton(onPressed: () => copyText(context, Paths.base, tr('Path copied.')), child: Text(tr('Copy'))),
        ),
      ]),
    ]);
  }
}

class _UpdateRow extends StatelessWidget {
  const _UpdateRow();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final busy = state.activity != null;
    final release = state.update;
    if (release == null) {
      return SettingRow(
        title: tr('Updates'),
        subtitle: tr('NoXray checks GitHub for a new version when it starts.'),
        trailing: OutlinedButton(onPressed: busy ? null : state.checkForUpdate, child: Text(tr('Check now'))),
      );
    }
    final install = Updater.canInstall && release.installer != null;
    return SettingRow(
      title: tr('NoXray {0} is available', [release.version]),
      subtitle: install
          ? tr('Installs it and reopens NoXray. The connection drops for a moment.')
          : tr('This copy wasn\'t installed with the setup, so download the new version from GitHub.'),
      trailing: FilledButton(
        onPressed: busy
            ? null
            : () async {
                if (!install) {
                  await launchUrl(release.page, mode: LaunchMode.externalApplication);
                  return;
                }
                final path = await state.downloadUpdate();
                if (path != null) await DesktopIntegration.instance.quit(afterCleanup: () => Updater.runInstaller(path));
              },
        child: Text(install ? tr('Install') : tr('Download')),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, this.note});
  final String title;
  final String? note;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (!NX.glass) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: NxCard(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            if (note != null) ...[
              const SizedBox(height: 4),
              Text(note!, style: const TextStyle(fontSize: 12, color: NX.secondaryText, height: 1.35)),
            ],
            const SizedBox(height: 4),
            ...children,
          ]),
        ),
      );
    }
    // Liquid Glass: a grouped form. The heading sits above its box, the note under it.
    return Padding(
      padding: const EdgeInsets.only(bottom: 26),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 4, bottom: 8),
          child: Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
        ),
        NxCard(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsetsDirectional.only(start: 4, top: 8, end: 4),
            child: Text(note!, style: const TextStyle(fontSize: 12, color: NX.secondaryText, height: 1.35)),
          ),
      ]),
    );
  }
}

int? _port(String text) {
  final value = int.tryParse(text.trim());
  return value != null && value >= 1 && value <= 65535 ? value : null;
}

String _platformName() => switch (Platform.operatingSystem) {
      'macos' => 'macOS',
      'windows' => 'Windows',
      'linux' => 'Linux',
      'android' => 'Android',
      'ios' => 'iOS',
      final other => other,
    };

class _ProxySection extends StatelessWidget {
  const _ProxySection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.settings, AppAspect.status});
    final inbound = state.store.settings.inbound;
    final proxy = state.store.settings.systemProxy;
    final host = inbound.allowLAN ? '0.0.0.0' : '127.0.0.1';
    final exports = 'export https_proxy=http://127.0.0.1:${inbound.httpPort} http_proxy=http://127.0.0.1:${inbound.httpPort} '
        'all_proxy=socks5://127.0.0.1:${inbound.socksPort}';
    return _Section(title: tr('Local proxy'), children: [
      SettingRow(
        title: tr('Which apps go through NoXray'),
        subtitle: state.captureSummary,
        below: CaptureModePicker(state: state),
      ),
      SettingRow(
        title: tr('SOCKS5 port'),
        trailing: CommitField(
          width: 110,
          numeric: true,
          value: '${inbound.socksPort}',
          onCommit: (v) {
            final port = _port(v);
            if (port == null) return state.show(tr('Use a port from 1 to 65535.'), error: true);
            state.mutate((s) => s.settings.inbound.socksPort = port);
          },
        ),
      ),
      SettingRow(
        title: tr('HTTP port'),
        trailing: CommitField(
          width: 110,
          numeric: true,
          value: '${inbound.httpPort}',
          onCommit: (v) {
            final port = _port(v);
            if (port == null) return state.show(tr('Use a port from 1 to 65535.'), error: true);
            state.mutate((s) => s.settings.inbound.httpPort = port);
          },
        ),
      ),
      SettingSwitch(
        title: tr('Allow other devices on the network'),
        subtitle: tr('Listens on all interfaces so phones and TVs can use this computer as a proxy.'),
        value: inbound.allowLAN,
        onChanged: (v) => state.mutate((s) => s.settings.inbound.allowLAN = v),
      ),
      SettingSwitch(
        title: tr('Sniff domains'),
        subtitle: tr('Reads the site name from traffic so domain rules work for apps that connect by IP.'),
        value: inbound.sniffing,
        onChanged: (v) => state.mutate((s) => s.settings.inbound.sniffing = v),
      ),
      if (Platform.isMacOS || Platform.isLinux)
        SettingSwitch(
          title: tr('Set the SOCKS proxy too'),
          subtitle: tr('Adds SOCKS to the system proxy settings, next to HTTP and HTTPS.'),
          value: proxy.setSOCKS,
          onChanged: (v) => state.mutate((s) => s.settings.systemProxy.setSOCKS = v),
        ),
      SettingRow(
        title: tr('Bypass the system proxy for'),
        below: CommitField(
          value: proxy.bypass,
          maxLines: 3,
          monospace: true,
          onCommit: (v) => state.mutate((s) => s.settings.systemProxy.bypass = v),
        ),
      ),
      SettingRow(
        title: tr('Local addresses'),
        subtitle: [
          'SOCKS5 $host:${inbound.socksPort}',
          'HTTP $host:${inbound.httpPort}',
          if (state.tunRunning && state.tunInterface != null) 'TUN ${state.tunInterface}',
        ].join(' · '),
        below: Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton(
            onPressed: () => copyText(context, exports, tr('Copied. Paste it into a terminal to proxy command line tools.')),
            child: Text(tr('Copy terminal exports')),
          ),
          OutlinedButton(
            onPressed: () async {
              final text = await state.previewConfig();
              if (context.mounted) await showTextSheet(context, title: tr('Generated Xray config'), text: text);
            },
            child: Text(tr('Show generated config')),
          ),
        ]),
      ),
    ]);
  }
}

class _ExtraPortsSection extends StatelessWidget {
  const _ExtraPortsSection();

  void _addPort(AppState state) {
    final store = state.store;
    final inbound = store.settings.inbound;
    final target = store.selected ??
        (store.nodes.isNotEmpty
            ? Target.node(store.nodes.first.id)
            : store.chains.isNotEmpty
                ? Target.chain(store.chains.first.id)
                : null);
    if (target == null) return;

    final used = {inbound.socksPort, inbound.httpPort, for (final p in inbound.mixedPorts) p.port};
    var port = used.fold<int>(10809, (m, p) => p > m ? p : m) + 1;
    if (port > 65535) port = 10810;
    var checked = 0;
    while (used.contains(port) && checked < 65535) {
      port = (port % 65535) + 1;
      checked++;
    }
    state.mutate((s) => s.settings.inbound.mixedPorts.add(MixedPort()
      ..port = port
      ..target = target));
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.settings, AppAspect.servers});
    final inbound = state.store.settings.inbound;
    final host = inbound.allowLAN ? '0.0.0.0' : '127.0.0.1';
    final items = <(Target, String)>[
      for (final c in state.store.chains) (Target.chain(c.id), '${c.symbol} ${c.title}'),
      for (final n in state.store.nodes) (Target.node(n.id), n.displayName),
    ];

    return _Section(
      title: tr('Extra mixed ports'),
      note: tr('Each port speaks both SOCKS5 and HTTP and sends traffic straight to its assigned server. Set Listen IP to bind one port to a specific local address.'),
      children: [
        for (final mp in inbound.mixedPorts)
          Padding(
            key: ValueKey(mp.id),
            padding: EdgeInsets.symmetric(vertical: NX.glass ? 9 : 7),
            child: Row(children: [
              nxSwitch(
                value: mp.enabled,
                onChanged: (v) => state.mutate(
                  (s) => s.settings.inbound.mixedPorts.firstWhere((p) => p.id == mp.id).enabled = v,
                ),
              ),
              const SizedBox(width: 10),
              CommitField(
                width: 86,
                numeric: true,
                value: '${mp.port}',
                onCommit: (v) {
                  final port = _port(v);
                  if (port == null) return state.show(tr('Use a port from 1 to 65535.'), error: true);
                  final conflict = port == inbound.socksPort ||
                      port == inbound.httpPort ||
                      inbound.mixedPorts.any((other) => other.id != mp.id && other.port == port);
                  if (conflict) {
                    return state.show(tr('Port {0} is already used in Local proxy.', [port]), error: true);
                  }
                  state.mutate((s) => s.settings.inbound.mixedPorts.firstWhere((p) => p.id == mp.id).port = port);
                },
              ),
              const SizedBox(width: 10),
              CommitField(
                width: 132,
                label: tr('Listen IP'),
                value: mp.listenAddress,
                hint: host,
                onCommit: (v) {
                  final address = v.trim();
                  if (address.isNotEmpty && InternetAddress.tryParse(address) == null) {
                    return state.show(tr('Enter a valid IP address.'), error: true);
                  }
                  state.mutate((s) => s.settings.inbound.mixedPorts.firstWhere((p) => p.id == mp.id).listenAddress = address);
                },
              ),
              const SizedBox(width: 10),
              Expanded(
                child: NxDropdown<Target>(
                  value: mp.target,
                  items: items.any((i) => i.$1 == mp.target)
                      ? items
                      : [(mp.target, state.nameOf(mp.target)), ...items],
                  onChanged: (t) => state.mutate(
                    (s) => s.settings.inbound.mixedPorts.firstWhere((p) => p.id == mp.id).target = t,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: tr('Copy'),
                onPressed: () {
                  final address = mp.listenAddress.trim().isEmpty ? host : mp.listenAddress.trim();
                  final endpointHost = address.contains(':') ? '[$address]' : address;
                  final endpoint = '$endpointHost:${mp.port}';
                  copyText(context, endpoint, tr('Copied {0}.', [endpoint]));
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
              ),
              IconButton(
                tooltip: tr('Delete'),
                onPressed: () => state.mutate(
                  (s) => s.settings.inbound.mixedPorts.removeWhere((p) => p.id == mp.id),
                ),
                icon: const Icon(Icons.delete_outline_rounded, size: 18),
              ),
            ]),
          ),
        Padding(
          padding: EdgeInsets.symmetric(vertical: NX.glass ? 9 : 7),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: items.isEmpty ? null : () => _addPort(state),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: Text(tr('Add port')),
            ),
          ),
        ),
      ],
    );
  }
}

class _PerAppSection extends StatelessWidget {
  const _PerAppSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.settings);
    final apps = state.store.settings.tun.apps;
    final fullTun = state.supportsTun && state.store.settings.tun.enabled;
    return _Section(
      title: tr('Apps through Xray'),
      note: fullTun
          ? tr('TUN mode already sends every app through Xray. This list applies again when you switch to another capture mode.')
          : [
              tr('Picked apps go through Xray even if they ignore the proxy settings. Other apps keep the capture mode you chose, and NoXray starts TUN for the picked ones by itself.'),
              if (Platform.isWindows) tr('Windows asks for administrator rights each time NoXray connects.'),
            ].join(' '),
      children: [
        for (final app in apps)
          SettingRow(
            title: AppState.appLabel(app),
            subtitle: app,
            trailing: IconButton(
              tooltip: tr('Remove'),
              icon: const Icon(Icons.close),
              onPressed: () => state.removePerApp(app),
            ),
          ),
        SettingRow(
          title: apps.isEmpty ? tr('No apps picked yet.') : '',
          trailing: OutlinedButton(onPressed: state.addPerApp, child: Text(tr('Add app…'))),
        ),
      ],
    );
  }
}

class _TunSection extends StatelessWidget {
  const _TunSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.settings);
    final tun = state.store.settings.tun;
    return _Section(
      title: tr('TUN mode'),
      note: Platform.isMacOS
          ? tr("Captures every app's IPv4 traffic, including apps that ignore the proxy settings. A protected copy of Xray runs as root through the helper.")
          : Platform.isWindows
              ? tr("Captures every app's IPv4 traffic, including apps that ignore the proxy settings. Windows asks for administrator rights each time NoXray connects.")
              : tr("Captures every app's IPv4 traffic, including apps that ignore the proxy settings. Linux asks for your password (polkit) each time NoXray connects. With systemd-resolved, DNS goes through the TUN too."),
      children: [
        SettingRow(
          title: 'MTU',
          trailing: CommitField(
            width: 110,
            numeric: true,
            value: '${tun.mtu}',
            onCommit: (v) => state.mutate((s) => s.settings.tun.mtu = (int.tryParse(v) ?? 1500).clamp(1280, 9000).toInt()),
          ),
        ),
        if (Platform.isMacOS) SettingRow(
          title: tr('Interface'),
          subtitle: tr('If this one is taken, NoXray uses the next free utunN.'),
          trailing: CommitField(
            width: 130,
            value: tun.interfaceName,
            onCommit: (v) {
              if (!TunSettings.isValidInterfaceName(v.trim())) {
                return state.show(tr('Use utun followed by a number, like utun217.'), error: true);
              }
              state.mutate((s) => s.settings.tun.interfaceName = v.trim());
            },
          ),
        ),
        SettingRow(
          title: tr('TUN interface address'),
          subtitle: tr('Use an unused IPv4 subnet. Do not use the router address or overlap the physical LAN.'),
          trailing: CommitField(
            width: 150,
            value: tun.interfaceAddress,
            hint: TunSettings.defaultInterfaceAddress,
            onCommit: (v) {
              final address = v.trim();
              if (!TunSettings.isValidInterfaceAddress(address) ||
                  address.split('/').first == tun.dnsAddress) {
                return state.show(tr('Use a different IPv4 address with prefix, like 198.18.0.1/30.'), error: true);
              }
              state.mutate((s) => s.settings.tun.interfaceAddress = address);
            },
          ),
        ),
        SettingRow(
          title: tr('TUN DNS address'),
          subtitle: tr('IPv4 address that NoXray uses for DNS inside the virtual interface.'),
          trailing: CommitField(
            width: 150,
            value: tun.dnsAddress,
            hint: TunSettings.defaultDNSAddress,
            onCommit: (v) {
              final address = v.trim();
              if (!TunSettings.isValidIPv4Address(address) ||
                  address == tun.interfaceAddress.split('/').first) {
                return state.show(tr('Use a different valid IPv4 address.'), error: true);
              }
              state.mutate((s) => s.settings.tun.dnsAddress = address);
            },
          ),
        ),
        SettingRow(
          title: tr('DNS for server addresses'),
          subtitle: Platform.isMacOS
              ? tr("Plain DNS servers that look up your server addresses. Leave it empty to use the network's DNS.")
              : tr('Plain DNS servers that look up your server addresses. Leave it empty to use 1.1.1.1 and 8.8.8.8.'),
          below: CommitField(
            value: tun.bootstrapDNS,
            hint: tr('e.g. 1.1.1.1, 8.8.8.8'),
            onCommit: (v) => state.mutate((s) => s.settings.tun.bootstrapDNS = v),
          ),
        ),
        if (Platform.isMacOS) SettingRow(
          title: tr('Protected Xray copy'),
          subtitle: switch ((state.tunCoreVersion, state.tunCoreOutdated)) {
            (null, _) => tr('Installed the first time TUN mode starts.'),
            (final v, true) =>
              tr("Version {0}, a different build than the app's core. It's replaced the next time TUN mode starts.", [v]),
            (final v, false) => tr("Version {0}, the same build as the app's core.", [v]),
          },
          trailing: OutlinedButton(onPressed: state.updateProtectedCore, child: Text(tr('Reinstall'))),
        ),
      ],
    );
  }
}

class _KillSwitchSection extends StatelessWidget {
  const _KillSwitchSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.settings, AppAspect.status});
    final ks = state.store.settings.killSwitch;
    final helper = state.helperState;
    final keep = SettingSwitch(
      title: tr('Keep blocking after I disconnect'),
      subtitle: tr('Lockdown: nothing goes out until you reconnect or turn the kill switch off.'),
      value: ks.keepOnDisconnect,
      onChanged: state.setKeepOnDisconnect,
    );
    if (state.usesVpn) {
      return _Section(
        title: tr('Kill switch'),
        note: tr("Keeps the VPN closed while NoXray restarts it or after a reconnect fails, so apps can't reach the internet outside it."),
        children: [
          SettingSwitch(title: tr('Kill switch'), value: ks.enabled, onChanged: state.setKillSwitch),
          keep,
          SettingRow(
            title: tr('Always-on VPN'),
            subtitle: tr('To stay protected while NoXray is closed, turn on “Always-on VPN” and “Block connections without VPN”.'),
            trailing: OutlinedButton(onPressed: MobileVpn.openVpnSettings, child: Text(tr('VPN settings'))),
          ),
        ],
      );
    }
    final allowLAN = SettingSwitch(
      title: tr('Allow the local network'),
      subtitle: Platform.isWindows
          ? tr('Printers, shared folders, router admin pages.')
          : tr('Printers, AirDrop, router admin pages.'),
      value: ks.allowLAN,
      onChanged: (v) => state.mutate((s) => s.settings.killSwitch.allowLAN = v),
    );
    if (Platform.isWindows) {
      return _Section(
        title: tr('Kill switch'),
        note: tr('Works in TUN mode: apps can only reach the internet through the tunnel, even if Xray stops. If NoXray itself closes or crashes, the block ends.'),
        children: [
          SettingSwitch(title: tr('Kill switch'), value: state.killSwitchOn, onChanged: state.setKillSwitch),
          allowLAN,
          keep,
        ],
      );
    }
    return _Section(
      title: tr('Kill switch'),
      note: tr(
          'Uses the macOS packet filter so only Xray can reach the internet. Needs the NoXray helper (installed once with your password).'),
      children: [
        SettingSwitch(title: tr('Kill switch'), value: ks.enabled, onChanged: state.setKillSwitch),
        allowLAN,
        SettingSwitch(
          title: tr('Allow plain DNS'),
          subtitle: tr('Lets plain DNS queries out so server names can be looked up. Turning it off is stricter, and NoXray then looks names up through Xray.'),
          value: ks.allowDNS,
          onChanged: (v) => state.mutate((s) => s.settings.killSwitch.allowDNS = v),
        ),
        keep,
        SettingRow(
          title: tr('Helper'),
          subtitle: helper.title,
          trailing: Wrap(spacing: 8, children: [
            OutlinedButton(
              onPressed: state.installHelper,
              child: Text(helper.status == HelperStatus.notInstalled ? tr('Install') : tr('Reinstall')),
            ),
            if (helper.status != HelperStatus.notInstalled)
              TextButton(
                style: TextButton.styleFrom(foregroundColor: NX.alert),
                onPressed: state.uninstallHelper,
                child: Text(tr('Remove')),
              ),
          ]),
        ),
      ],
    );
  }
}

class _DnsSection extends StatelessWidget {
  const _DnsSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.settings);
    final dns = state.store.settings.dns;
    final perApp = state.perApps.isNotEmpty;
    return _Section(title: 'DNS', children: [
      SettingSwitch(
        title: tr('Forward DNS to proxy'),
        subtitle: perApp
            ? tr('Paused in per-app mode because all apps share system DNS.')
            : tr('The proxy resolves site names. Full TUN and mobile VPN also capture DNS. IP rules only apply to connections made by IP.'),
        value: dns.forwardToProxy,
        onChanged: (v) => state.mutate((s) => s.settings.dns.forwardToProxy = v),
      ),
      if (!dns.forwardToProxy || perApp)
        SettingRow(
          title: tr('Remote DNS'),
          subtitle: tr('For sites that go through the proxy.'),
          below: CommitField(
            value: dns.remoteServer,
            hint: 'https://1.1.1.1/dns-query',
            onCommit: (v) => state.mutate((s) => s.settings.dns.remoteServer = v.trim()),
          ),
        ),
      SettingRow(
        title: tr('Direct DNS'),
        subtitle: tr('For sites that go direct. “localhost” uses the system resolver.'),
        below: CommitField(
          value: dns.directServer,
          hint: 'localhost',
          onCommit: (v) => state.mutate((s) => s.settings.dns.directServer = v.trim()),
        ),
      ),
      SettingRow(
        title: tr('Query strategy'),
        trailing: NxDropdown<String>(
          width: 160,
          value: dns.queryStrategy,
          items: [('UseIP', tr('IPv4 and IPv6')), ('UseIPv4', tr('IPv4 only')), ('UseIPv6', tr('IPv6 only'))],
          onChanged: (v) => state.mutate((s) => s.settings.dns.queryStrategy = v),
        ),
      ),
      SettingRow(
        title: tr('Hosts'),
        subtitle: tr('One per line: domain and address.'),
        below: CommitField(
          value: dns.hosts,
          maxLines: 5,
          monospace: true,
          hint: 'example.com 1.2.3.4',
          onCommit: (v) => state.mutate((s) => s.settings.dns.hosts = v),
        ),
      ),
    ]);
  }
}

class _TuningSection extends StatelessWidget {
  const _TuningSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.settings);
    final s = state.store.settings;
    return _Section(title: tr('Connection tuning'), children: [
      SettingSwitch(
        title: tr('Fragment the TLS handshake'),
        subtitle: tr('Splits the first packet to get past filters that look for the server name.'),
        value: s.fragment.enabled,
        onChanged: (v) => state.mutate((x) => x.settings.fragment.enabled = v),
      ),
      if (s.fragment.enabled)
        Wrap(spacing: 10, runSpacing: 10, children: [
          CommitField(
              width: 150,
              label: tr('Packets'),
              value: s.fragment.packets,
              onCommit: (v) => state.mutate((x) => x.settings.fragment.packets = v.trim())),
          CommitField(
              width: 150,
              label: tr('Lengths'),
              value: s.fragment.lengths,
              onCommit: (v) => state.mutate((x) => x.settings.fragment.lengths = v.trim())),
          CommitField(
              width: 150,
              label: tr('Delays (ms)'),
              value: s.fragment.delays,
              onCommit: (v) => state.mutate((x) => x.settings.fragment.delays = v.trim())),
        ]),
      SettingSwitch(
        title: tr('Multiplex (Mux)'),
        subtitle: tr('Shares one connection between many requests (VLESS and VMess only; not used with Vision flow, XHTTP or mKCP).'),
        value: s.mux.enabled,
        onChanged: (v) => state.mutate((x) => x.settings.mux.enabled = v),
      ),
      if (s.mux.enabled)
        Wrap(spacing: 10, runSpacing: 10, crossAxisAlignment: WrapCrossAlignment.center, children: [
          CommitField(
              width: 150,
              label: tr('Concurrency'),
              numeric: true,
              value: '${s.mux.concurrency}',
              onCommit: (v) => state.mutate((x) => x.settings.mux.concurrency = int.tryParse(v) ?? 8)),
          CommitField(
              width: 150,
              label: tr('XUDP concurrency'),
              numeric: true,
              value: '${s.mux.xudpConcurrency}',
              onCommit: (v) => state.mutate((x) => x.settings.mux.xudpConcurrency = int.tryParse(v) ?? 16)),
          NxDropdown<String>(
            width: 150,
            value: s.mux.xudpProxyUDP443,
            items: [('reject', tr('UDP 443: reject')), ('allow', tr('UDP 443: allow')), ('skip', tr('UDP 443: skip'))],
            onChanged: (v) => state.mutate((x) => x.settings.mux.xudpProxyUDP443 = v),
          ),
        ]),
      if (state.supportsDelayTests) ...[
        SettingRow(
          title: tr('Delay test address'),
          below: CommitField(
            value: s.latencyTestURL,
            onCommit: (v) => state.mutate((x) => x.settings.latencyTestURL = v.trim()),
          ),
        ),
        SettingRow(
          title: tr('Delay test timeout (seconds)'),
          trailing: CommitField(
            width: 90,
            numeric: true,
            value: '${s.latencyTimeout}',
            onCommit: (v) => state.mutate((x) => x.settings.latencyTimeout = (int.tryParse(v) ?? 6).clamp(2, 60).toInt()),
          ),
        ),
      ],
      SettingRow(
        title: tr('Subscription User-Agent'),
        subtitle: tr('Some panels send each app a different format. As v2rayN, NoXray gets share links.'),
        below: CommitField(
          value: s.subscriptionUserAgent,
          onCommit: (v) => state.mutate((x) => x.settings.subscriptionUserAgent = v.trim()),
        ),
      ),
      if (supportsLocalProxy)
        SettingSwitch(
          title: tr('Update new subscriptions through the proxy'),
          subtitle: tr('Where new subscriptions start. Each one has its own switch on the Subscriptions page.'),
          value: s.subscriptionsViaProxyByDefault,
          onChanged: (v) => state.mutate((x) => x.settings.subscriptionsViaProxyByDefault = v),
        ),
    ]);
  }
}

class _CoreSection extends StatelessWidget {
  const _CoreSection();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.settings);
    final s = state.store.settings;
    final core = state.core;
    final busy = state.activity != null;
    return _Section(
      title: tr('Xray core'),
      children: [
        SettingRow(
          title: core == null ? tr('Missing from this build') : tr("NoDelay's custom-tuned Xray"),
          subtitle: core == null ? AppState.missingCoreMessage : tr('Included and updated with NoXray.'),
          trailing: core == null ? OutlinedButton(onPressed: state.refreshCoreInfo, child: Text(tr('Check again'))) : null,
        ),
        if (state.activity != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(children: [
              const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.6)),
              const SizedBox(width: 10),
              Text(state.activity!, style: const TextStyle(fontSize: 12.5, color: NX.secondaryText)),
            ]),
          ),
        SettingRow(
          title: tr('Geo files'),
          subtitle: tr('Country and category lists used by routing rules.'),
          trailing: OutlinedButton(onPressed: busy ? null : state.updateGeoFiles, child: Text(tr('Update'))),
          below: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            NxDropdown<GeoSource>(
              width: 320,
              value: s.geoSource,
              items: [for (final g in GeoSource.values) (g, tr(g.title))],
              onChanged: (v) => state.mutate((x) => x.settings.geoSource = v),
            ),
            if (s.geoSource == GeoSource.custom) ...[
              const SizedBox(height: 8),
              TextFormField(
                initialValue: s.geoipURL,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.url,
                onChanged: (v) => state.mutate((x) => x.settings.geoipURL = v.trim()),
                decoration: InputDecoration(
                  labelText: tr('geoip.dat address'),
                  hintText: 'https://…/geoip.dat',
                  hintTextDirection: TextDirection.ltr,
                ),
              ),
              const SizedBox(height: 8),
              TextFormField(
                initialValue: s.geositeURL,
                textDirection: TextDirection.ltr,
                keyboardType: TextInputType.url,
                onChanged: (v) => state.mutate((x) => x.settings.geositeURL = v.trim()),
                decoration: InputDecoration(
                  labelText: tr('geosite.dat address'),
                  hintText: 'https://…/geosite.dat',
                  hintTextDirection: TextDirection.ltr,
                ),
              ),
            ],
          ]),
        ),
        SettingRow(
          title: tr('Update geo files automatically'),
          subtitle: tr('New files apply at the next connect.'),
          trailing: NxDropdown<int>(
            width: 140,
            value: const [0, 1, 7, 30].contains(s.geoUpdateDays) ? s.geoUpdateDays : 7,
            items: [(0, tr('Never')), (1, tr('Daily')), (7, tr('Weekly')), (30, tr('Monthly'))],
            onChanged: (v) => state.mutate((x) => x.settings.geoUpdateDays = v),
          ),
        ),
        SettingRow(
          title: tr('Config template'),
          subtitle: s.configTemplate.trim().isEmpty
              ? tr('Your own JSON merged into every config: extra outbounds, rules, DNS or policy.')
              : tr('On. Your JSON is merged into every config.'),
          trailing: OutlinedButton(
            onPressed: () => showNxDialog<void>(context: context, builder: (_) => const _TemplateEditor()),
            child: Text(tr('Edit')),
          ),
        ),
        SettingRow(
          title: tr('Log level'),
          trailing: NxDropdown<String>(
            width: 140,
            value: s.inbound.logLevel,
            items: [
              ('debug', tr('Debug')),
              ('info', tr('Info')),
              ('warning', tr('Warning')),
              ('error', tr('Error')),
              ('none', tr('None')),
            ],
            onChanged: (v) => state.mutate((x) => x.settings.inbound.logLevel = v),
          ),
        ),
        SettingSwitch(
          title: tr('Access log'),
          subtitle: tr('Writes every connection to Logs. It gets noisy, but it helps when you debug rules.'),
          value: s.inbound.accessLog,
          onChanged: (v) => state.mutate((x) => x.settings.inbound.accessLog = v),
        ),
      ],
    );
  }
}

class _TemplateEditor extends StatefulWidget {
  const _TemplateEditor();

  @override
  State<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends State<_TemplateEditor> {
  late final _text = TextEditingController(text: AppScope.read(context).store.settings.configTemplate);
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final text = _text.text.trim();
    if (text.isNotEmpty) {
      try {
        if (jsonDecode(text) is! Map) throw const FormatException('not an object');
      } on FormatException catch (e) {
        setState(() => _error = tr('Not a JSON object: {0}', [e.message]));
        return;
      }
    }
    AppScope.read(context).mutate((s) => s.settings.configTemplate = text);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => NxGlassDialog(
        maxWidth: 680,
        title: Text(tr('Config template'), style: NX.display(19)),
        content: SizedBox(
          width: 640,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              tr('Its inbounds and outbounds are added after NoXray\'s, its routing rules go first, and every other key replaces or merges into the generated config. Leave it empty to turn it off.'),
              style: const TextStyle(fontSize: 12.5, color: NX.secondaryText, height: 1.4),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _text,
              minLines: 12,
              maxLines: 20,
              textDirection: TextDirection.ltr,
              style: NX.mono.copyWith(fontSize: 12.5),
              decoration: InputDecoration(
                hintText: '{\n  "outbounds": [{"tag": "tor", "protocol": "socks", "settings": {"address": "127.0.0.1", "port": 9050}}],\n  "routing": {"rules": [{"type": "field", "domain": ["domain:onion"], "outboundTag": "tor"}]}\n}',
                hintTextDirection: TextDirection.ltr,
                errorText: _error,
                errorMaxLines: 3,
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(onPressed: _save, child: Text(tr('Save'))),
        ],
      );
}
