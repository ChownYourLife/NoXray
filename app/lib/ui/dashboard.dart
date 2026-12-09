import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../l10n/l10n.dart';
import '../platform/engine.dart';
import '../platform/leak_test.dart';
import '../platform/mobile_vpn.dart';
import '../state/app_state.dart';
import 'fox.dart';
import 'shell.dart';
import 'import_menu.dart';
import 'theme.dart';
import 'widgets.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ValueListenableBuilder(
      valueListenable: dashboardDetails,
      builder: (context, details, _) => PageBody(children: [
      PageHeader(title: tr('Dashboard'), actions: [
        Builder(
          builder: (context) => OutlinedButton.icon(
            onPressed: () {
              final box = context.findRenderObject()! as RenderBox;
              showImportMenu(context, box.localToGlobal(Offset.zero) & box.size);
            },
            icon: const Icon(Icons.add_rounded, size: 16),
            label: Text(tr('Import')),
          ),
        ),
        OutlinedButton.icon(
          onPressed: state.store.nodes.isEmpty ? null : state.testAll,
          icon: const Icon(Icons.speed_rounded, size: 16),
          label: Text(tr('Test all')),
        ),
      ]),
      const _Hero(),
      const SizedBox(height: 12),
      _StatusStrip(open: details),
      if (details) ...[const SizedBox(height: 12), const _DetailsCard()],
      if (state.warnings.isNotEmpty) ...[const SizedBox(height: 18), const _WarningsCard()],
      const SizedBox(height: 18),
      _TrafficCard(traffic: state.traffic),
      const SizedBox(height: 18),
      const _HistoryCard(),
      if (details) ...[
        const SizedBox(height: 18),
        const _LeakTestCard(),
        if (state.supportsSystemProxy) ...[const SizedBox(height: 18), const _EndpointsCard()],
      ],
    ]),
    );
  }
}

/// Whether the dashboard shows its details (capture, routing, kill switch, leak test, local proxy).
/// Kept while NoXray runs.
final dashboardDetails = ValueNotifier(false);

/// One line of what the connection covers. Any part opens the details, where each one is changed.
class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.open});
  final bool open;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final routing = state.store.routing;
    void toggle() => dashboardDetails.value = !open;
    Widget part(IconData icon, String text, Color color) => OutlinedButton.icon(
          onPressed: toggle,
          icon: Icon(icon, size: 16, color: color),
          label: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color)),
        );
    final apps = switch (state.captureMode) {
      CaptureMode.systemProxy => tr('Apps that use the system proxy'),
      CaptureMode.tun => tr('All apps (TUN)'),
      CaptureMode.manual => tr('Only apps set up by hand'),
    };
    final route = [
      tr(routing.mode.title),
      if (routing.mode == RoutingMode.rule && routing.bypassIran) tr('Bypass Iran'),
      if (routing.mode == RoutingMode.rule && routing.blockAds) tr('Block ads'),
    ].join(' · ');
    final (guard, guardColor) = state.killSwitchEngaged
        ? (tr('Kill switch blocking'), NX.alert)
        : state.store.settings.killSwitch.enabled
            ? (tr('Kill switch on'), NX.blueText)
            : (tr('Kill switch off'), NX.secondaryText);
    return Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
      if (state.supportsSystemProxy)
        part(Icons.apps_rounded, apps, state.tunRunning ? NX.blueText : NX.secondaryText)
      else if (state.usesVpn)
        part(Icons.apps_rounded, tr(state.store.settings.vpnAppMode.title), NX.secondaryText),
      part(Icons.alt_route_rounded, route, NX.secondaryText),
      if (state.supportsKillSwitch) part(Icons.shield_outlined, guard, guardColor),
      TextButton.icon(
        onPressed: toggle,
        icon: Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded, size: 18),
        label: Text(open ? tr('Hide details') : tr('Details')),
      ),
    ]);
  }
}

/// The expert view: what the server is, which apps go through it, routing mode and kill switch.
class _DetailsCard extends StatelessWidget {
  const _DetailsCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final detail = state.detailOf(state.activeTarget);
    final blocks = [
      if (state.supportsSystemProxy)
        const _CaptureBlock()
      else if (state.usesVpn)
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SectionLabel(tr('Which apps go through NoXray')),
          const SizedBox(height: 6),
          Text(state.captureSummary, style: const TextStyle(fontSize: 12, color: NX.secondaryText, height: 1.35)),
        ]),
      const _RoutingBlock(),
      const _KillSwitchBlock(),
    ];
    final columns = MediaQuery.sizeOf(context).width >= 1280;
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (detail.isNotEmpty) ...[
          SelectableText(tr('Server: {0}', [detail]), style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
          const SizedBox(height: 18),
        ],
        if (columns)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < blocks.length; i++) ...[
              if (i > 0) const SizedBox(width: 28),
              Expanded(child: blocks[i]),
            ],
          ])
        else
          for (var i = 0; i < blocks.length; i++) ...[
            if (i > 0) const SizedBox(height: 22),
            blocks[i],
          ],
      ]),
    );
  }
}

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final width = MediaQuery.sizeOf(context).width;
    final button = FoxConnectButton(
      status: state.status,
      size: width < 720 ? 172 : 148,
      onPressed: state.toggleConnection,
    );
    if (width < 720) {
      return NxCard(
        padding: const EdgeInsets.fromLTRB(18, 26, 18, 22),
        child: Column(children: [
          button,
          const SizedBox(height: 18),
          const _StatusBlock(centered: true),
        ]),
      );
    }
    return NxCard(
      padding: const EdgeInsets.all(22),
      child: Row(children: [button, const SizedBox(width: 26), const Expanded(child: _StatusBlock())]),
    );
  }
}

class _StatusBlock extends StatelessWidget {
  const _StatusBlock({this.centered = false});
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final (title, color) = statusLook(state);
    final target = state.activeTarget;
    final align = centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    return Column(crossAxisAlignment: align, mainAxisSize: MainAxisSize.min, children: [
      Text(state.nameOf(target), textAlign: textAlign, maxLines: 2, overflow: TextOverflow.ellipsis, style: NX.display(24)),
      const SizedBox(height: 6),
      // The state reads as part of the sentence about the server, not as a label above it.
      Text.rich(
        TextSpan(children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(padding: const EdgeInsetsDirectional.only(end: 7), child: StatusDot(color)),
          ),
          TextSpan(text: title, style: TextStyle(fontWeight: FontWeight.w600, color: color)),
        ]),
        textAlign: textAlign,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 13, color: NX.secondaryText),
      ),
      if (state.status == ConnStatus.failed && state.failureMessage != null) ...[
        const SizedBox(height: 8),
        SelectableText(state.failureMessage!, textAlign: textAlign, maxLines: 4, style: const TextStyle(fontSize: 13, color: NX.alert)),
      ],
      if (state.isConnected && state.trafficProblem != null) ...[
        const SizedBox(height: 8),
        SelectableText(state.trafficProblem!, textAlign: textAlign, maxLines: 4, style: const TextStyle(fontSize: 13, color: NX.alert)),
      ],
      const SizedBox(height: 10),
      Wrap(
        alignment: centered ? WrapAlignment.center : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 6,
        children: [
          if (state.isConnected && state.connectedSince != null)
            _Elapsed(since: state.connectedSince!)
          else if (target == null)
            Text(tr('Add a server to get started'), style: const TextStyle(fontSize: 13, color: NX.secondaryText)),
          if (target != null) ...[
            if (state.latencies[target.id] != null || state.testing.contains(target.id))
              LatencyBadge(result: state.latencies[target.id], testing: state.testing.contains(target.id)),
            OutlinedButton.icon(
              onPressed: () => state.testLatency([target]),
              icon: const Icon(Icons.speed_rounded, size: 16),
              label: Text(tr('Test delay')),
            ),
          ],
        ],
      ),
    ]);
  }
}

class _Elapsed extends StatefulWidget {
  const _Elapsed({required this.since});
  final DateTime since;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

/// One timer for the widget's life: a stream made in build started over on every rebuild.
class _ElapsedState extends State<_Elapsed> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Text(
        tr('Connected for {0}', ['\u2066${Format.duration(DateTime.now().difference(widget.since))}\u2069']),
        style: const TextStyle(fontSize: 13, color: NX.secondaryText, fontFeatures: NX.tabular),
      );
}

class _CaptureBlock extends StatelessWidget {
  const _CaptureBlock();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SectionLabel(tr('Which apps go through NoXray')),
      const SizedBox(height: 8),
      CaptureModePicker(state: state),
      const SizedBox(height: 8),
      Text(state.captureSummary, style: TextStyle(fontSize: 12, color: state.tunRunning ? NX.blueText : NX.secondaryText, height: 1.35)),
    ]);
  }
}

class CaptureModePicker extends StatelessWidget {
  const CaptureModePicker({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => SegmentedChoice<CaptureMode>(
        value: state.captureMode,
        options: [for (final mode in state.availableCaptureModes) (mode, tr(mode.title))],
        onChanged: state.setCaptureMode,
      );
}

class _RoutingBlock extends StatelessWidget {
  const _RoutingBlock();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final routing = state.store.routing;
    final custom = routing.rules.where((r) => r.enabled).length;
    final description = switch (routing.mode) {
      RoutingMode.rule => tr("Traffic follows your rules. Anything they don't match goes through the proxy."),
      RoutingMode.global => tr('Everything goes through the proxy, except the local network when Bypass local network is on.'),
      RoutingMode.direct => tr('Nothing goes through the proxy. The local ports stay open for testing.'),
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SectionLabel(tr('Routing')),
        const SizedBox(height: 8),
        SegmentedChoice<RoutingMode>(
          value: routing.mode,
          options: [for (final mode in RoutingMode.values) (mode, tr(mode.title))],
          onChanged: state.setMode,
        ),
        const SizedBox(height: 10),
        Text(description, style: const TextStyle(fontSize: 12, color: NX.secondaryText, height: 1.35)),
        if (routing.mode == RoutingMode.rule) ...[
          const SizedBox(height: 10),
          Wrap(spacing: 6, runSpacing: 6, children: [
            if (routing.bypassIran) Tag(tr('Bypass Iran'), background: NX.orangeTint, foreground: NX.orangeText),
            if (routing.bypassLAN) Tag(tr('Bypass local network'), background: NX.orangeTint, foreground: NX.orangeText),
            if (routing.blockAds) Tag(tr('Block ads'), background: NX.redTint, foreground: NX.redTintText),
            if (custom > 0) Tag(custom == 1 ? tr('{0} custom rule', [1]) : tr('{0} custom rules', [custom])),
          ]),
        ],
      ]);
  }
}

class _KillSwitchBlock extends StatelessWidget {
  const _KillSwitchBlock();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final ks = state.store.settings.killSwitch;
    final String text;
    if (!state.supportsKillSwitch) {
      text = state.usesVpn
          ? tr('Phones block traffic outside the VPN with the system setting “Always-on VPN” plus “Block connections without VPN”.')
          : tr("The kill switch isn't available on this platform yet.");
    } else if (state.usesVpn) {
      text = state.killSwitchEngaged
          ? tr('Blocking: no app reaches the internet until you reconnect or turn the kill switch off.')
          : tr("Apps can't reach the internet outside the VPN while NoXray restarts it or after a reconnect fails.");
    } else if (state.killSwitchEngaged) {
      text = tr('On: only Xray can reach the internet, so nothing leaks past the proxy, even if Xray crashes.');
    } else {
      text = tr("Blocks all traffic that doesn't go through Xray, even if Xray crashes.");
    }
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: SectionLabel(tr('Kill switch'))),
          nxSwitch(value: ks.enabled, onChanged: state.supportsKillSwitch ? state.setKillSwitch : null),
        ]),
        const SizedBox(height: 6),
        Text(text, style: TextStyle(fontSize: 12, height: 1.35, color: state.killSwitchEngaged ? NX.blueText : NX.secondaryText)),
        if (Platform.isMacOS) ...[
          const SizedBox(height: 8),
          Text(tr('macOS packet filter · helper: {0}', [state.helperState.title]),
              style: const TextStyle(fontSize: 11, color: NX.tertiaryText)),
        ],
        if (state.usesVpn && state.supportsKillSwitch) ...[
          const SizedBox(height: 8),
          Text(tr('To stay protected while NoXray is closed, turn on “Always-on VPN” and “Block connections without VPN”.'),
              style: const TextStyle(fontSize: 11, color: NX.tertiaryText, height: 1.35)),
          const SizedBox(height: 8),
          OutlinedButton(onPressed: MobileVpn.openVpnSettings, child: Text(tr('VPN settings'))),
        ],
      ]);
  }
}

class _TrafficCard extends StatelessWidget {
  const _TrafficCard({required this.traffic});
  final TrafficMonitor traffic;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: traffic,
        builder: (context, _) {
          final t = traffic;
          final proxyTotal = t.totalUpload + t.totalDownload;
          final directTotal = t.totalDirect;
          final tiles = [
            StatTile(title: tr('Upload'), value: Format.speed(t.upload), marker: NX.proxyData),
            StatTile(title: tr('Download'), value: Format.speed(t.download), marker: NX.proxyData),
            StatTile(title: tr('Direct'), value: Format.speed(t.directUpload + t.directDownload), marker: NX.directData),
            StatTile(title: tr('Session'), value: Format.bytes(proxyTotal + directTotal)),
          ];
          final compact = isCompact(context);
          return NxCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 14, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Text(tr('Traffic'), style: NX.cardTitle()),
                _legend(NX.proxyData, tr('Through the proxy')),
                _legend(NX.directData, tr('Direct')),
              ]),
              const SizedBox(height: 16),
              if (compact)
                Column(children: [
                  Row(children: [Expanded(child: tiles[0]), Expanded(child: tiles[1])]),
                  const SizedBox(height: 14),
                  Row(children: [Expanded(child: tiles[2]), Expanded(child: tiles[3])]),
                ])
              else
                IntrinsicHeight(
                  child: Row(children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      if (i > 0)
                        VerticalDivider(width: 33, thickness: 1, color: NX.glass ? const Color(0x16FFFFFF) : NX.line),
                      Expanded(child: tiles[i]),
                    ],
                  ]),
                ),
              const SizedBox(height: 16),
              ShareBar(proxy: proxyTotal, direct: directTotal),
            ]),
          );
        },
      );

  Widget _legend(Color color, String title) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(title, style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
      ]);
}

/// Traffic through the proxy over the last two weeks, and which servers carried it this month.
class _HistoryCard extends StatelessWidget {
  const _HistoryCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return ListenableBuilder(
      listenable: state.traffic,
      builder: (context, _) {
        final now = DateTime.now();
        final days = state.trafficHistory.lastDays(14, now);
        final servers = state.trafficHistory.byTarget(30, now);
        final peak = days.fold<int>(1, (m, d) => d.bytes > m ? d.bytes : m);
        final month = servers.fold<int>(0, (sum, s) => sum + s.up + s.down);
        String name(String id) =>
            state.store.node(id)?.displayName ?? state.store.chain(id)?.title ?? tr('Removed server');
        return NxCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tr('History'), style: NX.cardTitle())),
              if (month > 0)
                Text(tr('{0} in 30 days', [Format.bytes(month)]),
                    style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
            ]),
            const SizedBox(height: 14),
            if (month == 0)
              Text(tr('Nothing yet. Each day you connect shows up here, with the servers you used most.'),
                  style: const TextStyle(fontSize: 13, color: NX.secondaryText, height: 1.35))
            else ...[
            SizedBox(
              height: 64,
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                for (final d in days)
                  Expanded(
                    child: Tooltip(
                      message: '${d.day.month}/${d.day.day} · ${Format.bytes(d.bytes)}',
                      child: Container(
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        height: d.bytes == 0 ? 2 : 4 + 60 * d.bytes / peak,
                        decoration: BoxDecoration(
                          color: d.bytes == 0 ? NX.line : NX.proxyData,
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                  ),
              ]),
            ),
            const SizedBox(height: 4),
            Text(tr('Last 14 days, through the proxy'), style: const TextStyle(fontSize: 11, color: NX.tertiaryText)),
            ],
            if (servers.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final s in servers.take(5))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(
                        child: Text(name(s.target),
                            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))),
                    Text('↑ ${Format.bytes(s.up)}   ↓ ${Format.bytes(s.down)}',
                        style: const TextStyle(fontSize: 12, color: NX.secondaryText, fontFeatures: NX.tabular)),
                  ]),
                ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(onPressed: state.clearTrafficHistory, child: Text(tr('Clear history'))),
              ),
            ],
          ]),
        );
      },
    );
  }
}

/// A number with a coloured marker for what it measures; the number itself stays in text colour.
/// Plain figures on the card, no box of their own.
class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.title, required this.value, this.marker});
  final String title;
  final String value;
  final Color? marker;

  @override
  Widget build(BuildContext context) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        Row(children: [
          if (marker != null) ...[
            Container(width: 8, height: 8, decoration: BoxDecoration(color: marker, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 6),
          ],
          Text(title, style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
        ]),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Text(
            value,
            textDirection: TextDirection.ltr,
            style: NX.display(20).copyWith(fontFeatures: NX.tabular),
          ),
        ),
      ]);
}

/// How this session's bytes split between the proxy and direct routes.
class ShareBar extends StatelessWidget {
  const ShareBar({super.key, required this.proxy, required this.direct});
  final int proxy;
  final int direct;

  @override
  Widget build(BuildContext context) {
    final total = proxy + direct;
    final percent = total > 0 ? (proxy / total * 100).round() : 0;
    return Semantics(
      label: total > 0 ? tr('{0} percent through the proxy', [percent]) : tr('No traffic yet this session'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(NX.glass ? 999 : 4),
          child: SizedBox(
            height: 10,
            child: total == 0
                ? Container(color: NX.glass ? const Color(0x1AFFFFFF) : NX.control)
                : Row(children: [
                    if (proxy > 0)
                      Expanded(
                        flex: proxy,
                        child: Container(
                          decoration: NX.glass
                              ? const BoxDecoration(
                                  gradient: LinearGradient(colors: [Color(0xFF2874FF), Color(0xFF5390FF)]),
                                )
                              : const BoxDecoration(color: NX.proxyData),
                        ),
                      ),
                    if (proxy > 0 && direct > 0) const SizedBox(width: 2),
                    if (direct > 0)
                      Expanded(
                        flex: direct,
                        child: Container(
                          decoration: NX.glass
                              ? const BoxDecoration(
                                  gradient: LinearGradient(colors: [Color(0xFFE87A00), Color(0xFFFF9B38)]),
                                )
                              : const BoxDecoration(color: NX.directData),
                        ),
                      ),
                  ]),
          ),
        ),
        const SizedBox(height: 6),
        Row(children: [
          Expanded(
            child: Text(total > 0 ? tr('{0}% through the proxy', [percent]) : tr('No traffic yet this session'),
                style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
          ),
          if (total > 0) Text(tr('{0}% direct', [100 - percent]), style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
        ]),
      ]),
    );
  }
}

/// Which IP and DNS servers websites see, and the IP's risk score.
class _LeakTestCard extends StatelessWidget {
  const _LeakTestCard();

  static String _flag(String code) => !RegExp(r'^[A-Z]{2}$').hasMatch(code) || Platform.isWindows
      ? code
      : String.fromCharCodes(code.codeUnits.map((c) => 0x1F1E6 + c - 0x41));

  static String _type(String type) => switch (type) {
        'Residential' => tr('Residential'),
        'Business' => tr('Business'),
        'Hosting' => tr('Hosting'),
        'Wireless' => tr('Mobile'),
        'VPN' => 'VPN',
        _ => type,
      };

  static String _factor(ScoreFactor factor, IpScore score, String located) => switch (factor) {
        ScoreFactor.vpn => tr('Flagged as a VPN'),
        ScoreFactor.proxy => tr('Flagged as a proxy'),
        ScoreFactor.fraudHigh => tr('High fraud risk'),
        ScoreFactor.fraudMedium => tr('Some fraud risk'),
        ScoreFactor.tor => tr('Tor exit'),
        ScoreFactor.attackList => tr('On an attack and botnet blocklist (DroneBL)'),
        ScoreFactor.emailList => tr('On an email blocklist: {0}', [score.blocklistHits.where((n) => n != 'DroneBL').join(', ')]),
        ScoreFactor.foreignRegistration => tr('Registered in {0} but located in {1}', [score.registeredCountry, located]),
        ScoreFactor.nativeRegistration => tr('Registered in the country it is located in'),
        ScoreFactor.rpkiValid => tr('Route is signed (RPKI valid)'),
        ScoreFactor.rpkiInvalid => tr('Route signature is invalid (RPKI)'),
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final r = state.leakReport;
    final score = r?.score.score;
    final scoreColor = score == null ? NX.secondaryText : (score >= 66 ? NX.blueText : (score >= 46 ? NX.orangeText : NX.alert));
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(tr('Leak test'), style: NX.cardTitle())),
          OutlinedButton.icon(
            onPressed: state.leakTesting ? null : state.runLeakTest,
            icon: state.leakTesting
                ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.travel_explore_rounded, size: 16),
            label: Text(r == null ? tr('Run test') : tr('Run again')),
          ),
        ]),
        const SizedBox(height: 8),
        if (state.leakError != null)
          Text(state.leakError!, style: const TextStyle(fontSize: 12, height: 1.35, color: NX.alert))
        else if (r == null)
          Text(tr('Shows the IP and DNS servers websites see, and how clean that IP looks to them.'),
              style: const TextStyle(fontSize: 12, height: 1.35, color: NX.secondaryText))
        else ...[
          _LeakRow(
            label: tr('IP'),
            value: [_flag(r.countryCode), r.ip, r.country, r.provider].where((s) => s.isNotEmpty).join(' · '),
            color: r.ipInIran ? NX.alert : null,
            ltr: true,
          ),
          if (r.ipInIran)
            _LeakRow(label: '', value: tr("This is an Iranian IP: your traffic isn't going through the proxy."), color: NX.alert),
          _LeakRow(
            label: tr('IP score'),
            value: score == null
                ? tr('Not enough data to score')
                : [
                    '\u2066$score/100 · ${r.score.grade}\u2069',
                    if (r.ipType != null && r.ipType!.isNotEmpty) _type(r.ipType!),
                    tr('{0} of {1} sources checked', [r.score.checked, IpScore.sourceCount]),
                  ].join(' · '),
            color: scoreColor,
            tabular: true,
          ),
          for (final (factor, points) in r.score.factors)
            _LeakRow(
              label: '',
              value: '\u2066${points > 0 ? '+' : ''}$points\u2069  ${_factor(factor, r.score, r.countryCode)}',
              color: points > 0 ? NX.blueText : NX.orangeText,
              small: true,
              tabular: true,
            ),
          _LeakRow(
            label: tr('DNS'),
            value: r.dnsServers.isEmpty
                ? tr('No DNS servers answered')
                : r.dnsLeak
                    ? tr('Leaking: an Iranian DNS server answered')
                    : r.dnsServers.length == 1
                        ? tr("No leak: your DNS server isn't in Iran")
                        : tr('No leak: none of the {0} DNS servers are in Iran', [r.dnsServers.length]),
            color: r.dnsServers.isEmpty ? NX.orangeText : (r.dnsLeak ? NX.alert : NX.blueText),
          ),
          for (final dns in r.dnsServers)
            _LeakRow(
              label: '',
              value: [_flag(dns.countryCode), dns.ip, dns.country, dns.asn].where((s) => s.isNotEmpty).join(' · '),
              small: true,
              ltr: true,
            ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Text(r.viaNoXray ? tr('Tested through NoXray') : tr('Tested without NoXray: not connected'),
                  style: const TextStyle(fontSize: 11, color: NX.tertiaryText)),
            ),
            if (r.ip.isNotEmpty)
              // cleanip.io combines many reputation sources; its web report is free.
              TextButton.icon(
                onPressed: () => launchUrl(Uri.https('cleanip.io', '/${r.ip}'), mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: Text(tr('Full report on cleanip.io'), style: const TextStyle(fontSize: 12)),
              ),
          ]),
        ],
      ]),
    );
  }
}

class _LeakRow extends StatelessWidget {
  const _LeakRow({required this.label, required this.value, this.color, this.small = false, this.ltr = false, this.tabular = false});
  final String label;
  final String value;
  final Color? color;
  final bool small;
  final bool ltr;
  final bool tabular;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(width: 80, child: Text(label, style: const TextStyle(fontSize: 12, color: NX.tertiaryText))),
          Expanded(
            child: SelectableText(value,
                textDirection: ltr ? TextDirection.ltr : null,
                style: TextStyle(
                  fontSize: small ? 11.5 : 12.5,
                  color: color ?? (small ? NX.tertiaryText : NX.text),
                  fontFeatures: tabular ? NX.tabular : null,
                )),
          ),
        ]),
      );
}

class _EndpointsCard extends StatelessWidget {
  const _EndpointsCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final inbound = state.store.settings.inbound;
    final host = inbound.allowLAN ? '0.0.0.0' : '127.0.0.1';
    final exports = 'export https_proxy=http://127.0.0.1:${inbound.httpPort} http_proxy=http://127.0.0.1:${inbound.httpPort} '
        'all_proxy=socks5://127.0.0.1:${inbound.socksPort}';
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Local proxy'), style: NX.cardTitle()),
        const SizedBox(height: 8),
        _EndpointRow(title: 'SOCKS5', value: '$host:${inbound.socksPort}'),
        _EndpointRow(title: 'HTTP', value: '$host:${inbound.httpPort}'),
        if (state.tunRunning && state.tunInterface != null)
          _EndpointRow(title: 'TUN', value: '${state.tunInterface} · DNS 198.18.0.2', copyable: false),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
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
      ]),
    );
  }
}

class _EndpointRow extends StatelessWidget {
  const _EndpointRow({required this.title, required this.value, this.copyable = true});
  final String title;
  final String value;
  final bool copyable;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 34,
        child: Row(children: [
          SizedBox(width: 72, child: Text(title, style: const TextStyle(fontSize: 12, color: NX.tertiaryText))),
          Expanded(child: SelectableText(value, textDirection: TextDirection.ltr, style: NX.mono.copyWith(fontSize: 13))),
          if (copyable)
            IconButton(
              tooltip: tr('Copy'),
              onPressed: () => copyText(context, value, tr('Copied {0}.', [value])),
              icon: const Icon(Icons.copy_rounded, size: 16),
            ),
        ]),
      );
}

class _WarningsCard extends StatelessWidget {
  const _WarningsCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.warning_amber_rounded, size: 18, color: NX.orangeText),
          const SizedBox(width: 8),
          Text(tr('Notes from the last start'), style: NX.cardTitle(color: NX.orangeText)),
        ]),
        const SizedBox(height: 8),
        for (final warning in state.warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('• $warning', style: const TextStyle(fontSize: 13, color: NX.secondaryText, height: 1.35)),
          ),
      ]),
    );
  }
}
