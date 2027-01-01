import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../core/subscription.dart';
import '../l10n/l10n.dart';
import '../platform/engine.dart';
import '../platform/leak_test.dart';
import '../state/app_state.dart';
import 'chains.dart';
import 'fox.dart';
import 'import_menu.dart';
import 'liquid_glass.dart';
import 'shell.dart';
import 'theme.dart';
import 'widgets.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(
        context, const {AppAspect.servers, AppAspect.status, AppAspect.banner});
    return ValueListenableBuilder(
      valueListenable: dashboardDetails,
      builder: (context, details, _) => PageBody(children: [
        if (NX.glass)
          PageHeader(
            title: tr('Dashboard'),
            tools: _DashboardTools(
                showTest: state.supportsDelayTests,
                onTest: state.store.nodes.isEmpty ? null : state.testAll),
          )
        else
          PageHeader(title: tr('Dashboard'), actions: [
            Builder(
              builder: (context) => OutlinedButton.icon(
                onPressed: () {
                  final box = context.findRenderObject()! as RenderBox;
                  showImportMenu(
                      context, box.localToGlobal(Offset.zero) & box.size);
                },
                icon: const Icon(Icons.add_rounded, size: 16),
                label: Text(tr('Import')),
              ),
            ),
            if (state.supportsDelayTests)
              OutlinedButton.icon(
                onPressed: state.store.nodes.isEmpty ? null : state.testAll,
                icon: const Icon(Icons.speed_rounded, size: 16),
                label: Text(tr('Test all')),
              ),
          ]),
        const _Hero(),
        const SizedBox(height: 12),
        _StatusStrip(open: details),
        if (state.accountAlerts.isNotEmpty) ...[
          const SizedBox(height: 16),
          const _AccountAlertsCard()
        ],
        if (state.warnings.isNotEmpty) ...[
          const SizedBox(height: 16),
          const _WarningsCard()
        ],
        if (state.supportsTrafficStats) ...[
          const SizedBox(height: 18),
          _TrafficCard(traffic: state.traffic),
        ],
        if (details) ...[
          const SizedBox(height: 18),
          const _LeakTestCard(),
          if (state.supportsTrafficStats) ...[
            const SizedBox(height: 18),
            const _HistoryCard(),
          ],
        ],
      ]),
    );
  }
}

class _DashboardTools extends StatefulWidget {
  const _DashboardTools({required this.showTest, required this.onTest});
  final bool showTest;
  final VoidCallback? onTest;

  @override
  State<_DashboardTools> createState() => _DashboardToolsState();
}

class _DashboardToolsState extends State<_DashboardTools> {
  bool _expanded = true;

  @override
  Widget build(BuildContext context) {
    final go = ShellNav.maybeOf(context);
    final reduce = GlassEnvironment.of(context).reduceMotion;
    Widget tool(String label, Widget icon, VoidCallback? action) =>
        IgnorePointer(
          ignoring: action == null,
          child: IconButton(
            tooltip: label,
            icon: icon,
            onPressed: action,
            style: IconButton.styleFrom(
              foregroundColor: NX.frost,
              disabledForegroundColor: NX.tertiaryText,
              backgroundColor: Colors.transparent,
              highlightColor: Colors.transparent,
              padding: EdgeInsets.zero,
              shape: const CircleBorder(),
              iconSize: 24,
            ),
          ),
        );
    final morph = GlassMorph(
      expanded: _expanded,
      diameter: 50,
      tone: GlassTone.dark,
      children: [
        Semantics(
          expanded: _expanded,
          child: tool(
            _expanded ? tr('Collapse tools') : tr('Expand tools'),
            AnimatedRotation(
              turns: _expanded ? .125 : 0,
              duration:
                  reduce ? Duration.zero : const Duration(milliseconds: 240),
              curve: Curves.easeOut,
              child: const Icon(Icons.add_rounded, size: 24),
            ),
            () => setState(() => _expanded = !_expanded),
          ),
        ),
        Builder(
            builder: (buttonContext) =>
                tool(tr('Import'), const Icon(Icons.content_paste_rounded), () {
                  final box = buttonContext.findRenderObject()! as RenderBox;
                  showImportMenu(
                      buttonContext, box.localToGlobal(Offset.zero) & box.size);
                })),
        if (widget.showTest) tool(tr('Test all'), const Icon(Icons.speed_rounded), widget.onTest),
        tool(tr('Servers'), Icon(Section.servers.icon),
            go == null ? null : () => go(Section.servers)),
      ],
    );
    // macOS backdrop shaders can split a cached filter input at each morph piece.
    return Platform.isMacOS
        ? GlassStillBackdrop(painter: null, child: morph)
        : morph;
  }
}

/// Whether the dashboard shows secondary diagnostics (leak test & 14-day history).
/// Kept while NoXray runs.
final dashboardDetails = ValueNotifier(false);

/// One line of active protection summary. Each pill jumps to its owning page; the trailing button
/// opens leak test and traffic history inline.
class _StatusStrip extends StatelessWidget {
  const _StatusStrip({required this.open});
  final bool open;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context,
        const {AppAspect.status, AppAspect.routing, AppAspect.settings});
    final routing = state.store.routing;
    final go = ShellNav.maybeOf(context);
    void toggle() => dashboardDetails.value = !open;
    Widget part(IconData icon, String text, Color color, Section dest) =>
        OutlinedButton.icon(
          onPressed: go == null ? toggle : () => go(dest),
          icon: Icon(icon, size: 16, color: color),
          label: Text(text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color)),
        );
    final apps = switch (state.captureMode) {
      CaptureMode.systemProxy => tr('Apps that use the system proxy'),
      CaptureMode.tun => tr('All apps (TUN)'),
      CaptureMode.manual => tr('Only apps set up by hand'),
    };
    final route = [
      tr(routing.mode.title),
      if (routing.mode == RoutingMode.rule && routing.bypassIran)
        tr('Bypass Iran'),
      if (routing.mode == RoutingMode.rule && routing.blockAds) tr('Block ads'),
    ].join(' · ');
    final (guard, guardColor) = state.killSwitchEngaged
        ? (tr('Kill switch blocking'), NX.alert)
        : state.killSwitchOn
            ? (tr('Kill switch on'), NX.blueText)
            : (tr('Kill switch off'), NX.secondaryText);
    final items = <Widget>[
      if (state.supportsSystemProxy)
        part(Icons.apps_rounded, apps,
            state.tunRunning ? NX.blueText : NX.secondaryText, Section.settings)
      else if (state.usesVpn)
        part(Icons.apps_rounded, tr(state.vpnAppMode.title),
            NX.secondaryText, Section.routing),
      part(Icons.alt_route_rounded, route, NX.secondaryText, Section.routing),
      if (state.supportsKillSwitch)
        part(Icons.shield_outlined, guard, guardColor, Section.settings),
      TextButton.icon(
        onPressed: toggle,
        icon: Icon(open ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            size: 18),
        label: Text(state.supportsTrafficStats
            ? (open ? tr('Hide leak test & history') : tr('Leak test & history'))
            : (open ? tr('Hide leak test') : tr('Leak test'))),
      ),
    ];
    if (NX.glass) {
      final theme = Theme.of(context);
      final flat = OutlinedButton.styleFrom(
        side: BorderSide.none,
        backgroundColor: Colors.transparent,
        foregroundColor: NX.text,
        minimumSize: const Size(0, 36),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      );
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: Theme(
          data: theme.copyWith(
            outlinedButtonTheme: OutlinedButtonThemeData(
                style: flat.merge(theme.outlinedButtonTheme.style)),
            textButtonTheme: TextButtonThemeData(
              style: TextButton.styleFrom(
                      minimumSize: const Size(0, 36),
                      padding: const EdgeInsets.symmetric(horizontal: 12))
                  .merge(theme.textButtonTheme.style),
            ),
          ),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final item in items)
                GlassInteractive(
                  builder: (context, glow, center) => GlassSurface(
                    variant: GlassVariant.clear,
                    glow: glow,
                    glowCenter: center,
                    child: item,
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: items);
  }
}

class _Hero extends StatelessWidget {
  const _Hero();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context,
        const {AppAspect.status, AppAspect.selection, AppAspect.servers});
    final width = MediaQuery.sizeOf(context).width;
    final canConnect = state.isOn ||
        state.store.nodes.isNotEmpty || state.store.chains.isNotEmpty;
    final button = Builder(
      builder: (buttonContext) => FoxConnectButton(
        status: state.status,
        stage: state.connectStage,
        failedStage: state.failedStage,
        size: width < 720 ? 172 : 148,
        idleLabel: canConnect ? null : tr('Import'),
        onPressed: canConnect
            ? state.toggleConnection
            : () {
                final box = buttonContext.findRenderObject() as RenderBox?;
                if (box == null || !box.hasSize) return;
                showImportMenu(
                    buttonContext, box.localToGlobal(Offset.zero) & box.size);
              },
      ),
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
      child: Row(children: [
        button,
        const SizedBox(width: 26),
        const Expanded(child: _StatusBlock())
      ]),
    );
  }
}

class _StatusBlock extends StatelessWidget {
  const _StatusBlock({this.centered = false});
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context,
        const {AppAspect.status, AppAspect.selection, AppAspect.servers});
    final (statusTitle, color) = statusLook(state);
    final stage = state.connectStage;
    final subtitle = state.status == ConnStatus.connecting && stage != null
        ? tr(stage.title)
        : statusTitle;
    final target = state.activeTarget;
    final align =
        centered ? CrossAxisAlignment.center : CrossAxisAlignment.start;
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    final failedStage = state.failedStage;
    final go = ShellNav.maybeOf(context);
    final selectedChain =
        target != null && target.isChain ? state.store.chain(target.id) : null;
    final incompleteChain =
        state.activeTargetIncomplete && selectedChain != null;
    final hasFailure =
        (state.status == ConnStatus.failed && state.failureMessage != null) ||
            (state.isConnected && state.trafficProblem != null);

    // Failover summary for Auto or failover groups wired directly to AppState failover tracking.
    final isFailoverTarget =
        target != null && (target.isAuto || (selectedChain?.isGroup ?? false));
    final consideredCount = isFailoverTarget
        ? (target.isAuto
            ? state.autoConsideredCount
            : state.balancerEligibleCount(target))
        : null;
    final totalEligibleCount = isFailoverTarget
        ? (target.isAuto
            ? state.autoEligibleCount
            : state.balancerTotalEligibleCount(target))
        : null;
    final currentChoice =
        isFailoverTarget ? state.activeBalancerNode?.displayName : null;
    final switchReason = isFailoverTarget ? state.balancerSwitchReason : null;
    final switchedAt = isFailoverTarget ? state.balancerSwitchedAt : null;

    return Column(
        crossAxisAlignment: align,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(state.nameOf(target),
              textAlign: textAlign,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: NX.display(24)),
          if (isFailoverTarget) ...[
            const SizedBox(height: 4),
            FailoverStatusSummary(
              centered: centered,
              consideredCount: consideredCount ?? 0,
              totalEligibleCount: totalEligibleCount ?? 0,
              capLimit: target.isAuto ? state.autoCapLimit : null,
              currentChoice: currentChoice,
              switchReason: switchReason,
              switchedAt: switchedAt,
            ),
          ],
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(children: [
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                    padding: const EdgeInsetsDirectional.only(end: 7),
                    child: StatusDot(color)),
              ),
              TextSpan(
                  text: subtitle,
                  style: TextStyle(fontWeight: FontWeight.w600, color: color)),
              if (state.isConnected && stage == ConnectStage.checkingTraffic)
                TextSpan(
                    text: ' · ${tr(stage!.title)}',
                    style: const TextStyle(color: NX.secondaryText)),
            ]),
            textAlign: textAlign,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 13, color: NX.secondaryText),
          ),
          if (incompleteChain) ...[
            const SizedBox(height: 8),
            IncompleteChainNotice(
              chain: selectedChain,
              missingCount: state.missingHopsOf(selectedChain).length,
              centered: centered,
              onChooseReplacement: () =>
                  showChainEditor(context, selectedChain.copy()),
            ),
          ],
          if (state.status == ConnStatus.failed &&
              state.failureMessage != null) ...[
            const SizedBox(height: 8),
            SelectableText(
              failedStage == null
                  ? state.failureMessage!
                  : '${tr(failedStage.title)} ${state.failureMessage!}',
              textAlign: textAlign,
              maxLines: 4,
              style: const TextStyle(fontSize: 13, color: NX.alert),
            ),
          ],
          if (state.isConnected && state.trafficProblem != null) ...[
            const SizedBox(height: 8),
            SelectableText(state.trafficProblem!,
                textAlign: textAlign,
                maxLines: 4,
                style: const TextStyle(fontSize: 13, color: NX.alert)),
          ],
          if (hasFailure) ...[
            const SizedBox(height: 10),
            FailureRecoveryActions(
              centered: centered,
              onRetry: state.isTransitioning
                  ? null
                  : () {
                      if (state.isConnected) {
                        state.restartIfConnected();
                      } else {
                        state.connect();
                      }
                    },
              onSwitchServer: go == null ? null : () => go(Section.servers),
              onOpenLogs: go == null ? null : () => go(Section.logs),
              onChooseReplacement: incompleteChain
                  ? () => showChainEditor(context, selectedChain.copy())
                  : null,
            ),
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
                Text(tr('Add a server to get started'),
                    style:
                        const TextStyle(fontSize: 13, color: NX.secondaryText)),
              if (state.supportsDelayTests && target != null) _HeroLatency(target: target),
            ],
          ),
        ]);
  }
}

/// Recovery buttons displayed beneath connection or traffic-check failures.
class FailureRecoveryActions extends StatelessWidget {
  const FailureRecoveryActions({
    super.key,
    this.centered = false,
    this.onRetry,
    this.onSwitchServer,
    this.onOpenLogs,
    this.onChooseReplacement,
  });

  final bool centered;
  final VoidCallback? onRetry;
  final VoidCallback? onSwitchServer;
  final VoidCallback? onOpenLogs;
  final VoidCallback? onChooseReplacement;

  @override
  Widget build(BuildContext context) => Wrap(
        alignment: centered ? WrapAlignment.center : WrapAlignment.start,
        spacing: 8,
        runSpacing: 8,
        children: [
          if (onChooseReplacement != null)
            FilledButton.icon(
              onPressed: onChooseReplacement,
              icon: const Icon(Icons.build_outlined, size: 15),
              label: Text(tr('Choose replacement')),
            ),
          if (onRetry != null)
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 15),
              label: Text(tr('Retry')),
            ),
          if (onSwitchServer != null)
            OutlinedButton.icon(
              onPressed: onSwitchServer,
              icon: const Icon(Icons.swap_horiz_rounded, size: 15),
              label: Text(tr('Switch server')),
            ),
          if (onOpenLogs != null)
            OutlinedButton.icon(
              onPressed: onOpenLogs,
              icon: const Icon(Icons.receipt_long_outlined, size: 15),
              label: Text(tr('Open logs')),
            ),
        ],
      );
}

/// Compact summary of Auto/Group failover pool eligibility, active member, and switch reason.
class FailoverStatusSummary extends StatelessWidget {
  const FailoverStatusSummary({
    super.key,
    required this.consideredCount,
    required this.totalEligibleCount,
    this.capLimit,
    this.currentChoice,
    this.switchReason,
    this.switchedAt,
    this.centered = false,
  });

  final int consideredCount;
  final int totalEligibleCount;
  final int? capLimit;
  final String? currentChoice;
  final String? switchReason;
  final DateTime? switchedAt;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    final capped = capLimit != null && totalEligibleCount > capLimit!;
    final parts = <String>[
      if (currentChoice != null && currentChoice!.isNotEmpty)
        tr('Using {0}', [currentChoice!]),
      if (capped)
        tr('{0} of {1} eligible servers (cap {2})',
            [consideredCount, totalEligibleCount, capLimit!])
      else if (totalEligibleCount == 1)
        tr('1 eligible server')
      else
        tr('{0} eligible servers', [totalEligibleCount]),
      if (switchReason != null && switchReason!.isNotEmpty)
        switchedAt != null
            ? tr('{0} · {1}', [switchReason!, Format.relative(switchedAt!)])
            : switchReason!,
    ];
    if (parts.isEmpty) return const SizedBox.shrink();
    return Text(
      parts.join(' · '),
      textAlign: textAlign,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
          fontSize: 12.5, color: NX.secondaryText, height: 1.35),
    );
  }
}

/// Alert and action shown when a sequential chain has missing hops.
class IncompleteChainNotice extends StatelessWidget {
  const IncompleteChainNotice({
    super.key,
    required this.chain,
    required this.onChooseReplacement,
    this.missingCount = 1,
    this.centered = false,
  });

  final ProxyChain chain;
  final VoidCallback onChooseReplacement;
  final int missingCount;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final message = missingCount <= 1
        ? tr(
            'A server in this chain is missing. Choose a replacement before connecting.')
        : tr('Incomplete chain · {0} missing servers — choose a replacement',
            [missingCount]);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: NX.orangeTint,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: NX.orangeText.withValues(alpha: 0.35)),
      ),
      child: Wrap(
        alignment: centered ? WrapAlignment.center : WrapAlignment.start,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 10,
        runSpacing: 6,
        children: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.warning_amber_rounded,
                size: 16, color: NX.orangeText),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                message,
                style: const TextStyle(fontSize: 12.5, color: NX.orangeText),
              ),
            ),
          ]),
          TextButton(
            onPressed: onChooseReplacement,
            child: Text(tr('Choose replacement')),
          ),
        ],
      ),
    );
  }
}

class _HeroLatency extends StatelessWidget {
  const _HeroLatency({required this.target});
  final Target target;

  @override
  Widget build(BuildContext context) {
    final state =
        AppScope.watch(context, const {AppAspect.latencies, AppAspect.status});
    final activeNodeId = state.activeBalancerNodeId ?? state.autoActiveNodeId;
    final delayTarget = (target.isAuto ||
                (target.isChain &&
                    (state.store.chain(target.id)?.isGroup ?? false))) &&
            activeNodeId != null
        ? Target.node(activeNodeId)
        : target;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      if (state.latencies[delayTarget.id] != null ||
          state.testing.contains(delayTarget.id)) ...[
        LatencyBadge(
            result: state.latencies[delayTarget.id],
            testing: state.testing.contains(delayTarget.id)),
        const SizedBox(width: 10),
      ],
      OutlinedButton.icon(
        onPressed: () => state.testLatency([delayTarget]),
        icon: const Icon(Icons.speed_rounded, size: 16),
        label: Text(tr('Test delay')),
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
        tr('Connected for {0}', [
          '\u2066${Format.duration(DateTime.now().difference(widget.since))}\u2069'
        ]),
        style: const TextStyle(
            fontSize: 13, color: NX.secondaryText, fontFeatures: NX.tabular),
      );
}

class CaptureModePicker extends StatelessWidget {
  const CaptureModePicker({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) => SegmentedChoice<CaptureMode>(
        value: state.captureMode,
        options: [
          for (final mode in state.availableCaptureModes) (mode, tr(mode.title))
        ],
        onChanged: state.setCaptureMode,
      );
}

class _AccountAlertsCard extends StatelessWidget {
  const _AccountAlertsCard();

  @override
  Widget build(BuildContext context) {
    final state =
        AppScope.watch(context, const {AppAspect.servers, AppAspect.banner});
    final alerts = state.accountAlerts;
    if (alerts.isEmpty) return const SizedBox.shrink();
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        for (var i = 0; i < alerts.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _AccountAlertRow(alert: alerts[i]),
        ],
      ]),
    );
  }
}

class _AccountAlertRow extends StatelessWidget {
  const _AccountAlertRow({required this.alert});
  final AccountAlert alert;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final color = alert.urgent ? NX.alert : NX.orangeText;
    return Row(children: [
      Icon(
          alert.urgent
              ? Icons.error_outline_rounded
              : Icons.warning_amber_rounded,
          size: 18,
          color: color),
      const SizedBox(width: 10),
      Expanded(
        child: Text(alert.message,
            style: TextStyle(
                fontSize: 13, color: color, fontWeight: FontWeight.w500)),
      ),
      const SizedBox(width: 10),
      FilledButton.icon(
        style: FilledButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        onPressed: state.openRenewBot,
        icon: const Icon(Icons.telegram, size: 15),
        label: Text(tr('Renew')),
      ),
      const SizedBox(width: 4),
      IconButton(
        tooltip: tr('Dismiss'),
        onPressed: () => state.dismissAccountAlert(alert),
        icon: const Icon(Icons.close_rounded, size: 16),
      ),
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
            StatTile(
                title: tr('Upload'),
                value: Format.speed(t.upload),
                marker: NX.proxyData),
            StatTile(
                title: tr('Download'),
                value: Format.speed(t.download),
                marker: NX.proxyData),
            StatTile(
                title: tr('Direct'),
                value: Format.speed(t.directUpload + t.directDownload),
                marker: NX.directData),
            StatTile(
                title: tr('Session'),
                value: Format.bytes(proxyTotal + directTotal)),
          ];
          final compact = isCompact(context);
          return NxCard(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(tr('Traffic'), style: NX.cardTitle()),
                    _legend(NX.proxyData, tr('Through the proxy')),
                    _legend(NX.directData, tr('Direct')),
                  ]),
              const SizedBox(height: 16),
              if (compact)
                Column(children: [
                  Row(children: [
                    Expanded(child: tiles[0]),
                    Expanded(child: tiles[1])
                  ]),
                  const SizedBox(height: 14),
                  Row(children: [
                    Expanded(child: tiles[2]),
                    Expanded(child: tiles[3])
                  ]),
                ])
              else
                IntrinsicHeight(
                  child: Row(children: [
                    for (var i = 0; i < tiles.length; i++) ...[
                      if (i > 0)
                        VerticalDivider(
                            width: 33,
                            thickness: 1,
                            color:
                                NX.glass ? const Color(0x16FFFFFF) : NX.line),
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

  Widget _legend(Color color, String title) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
                color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(title,
            style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
      ]);
}

/// Traffic through the proxy over the last two weeks, and which servers carried it this month.
class _HistoryCard extends StatelessWidget {
  const _HistoryCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    return ListenableBuilder(
      listenable: state.traffic,
      builder: (context, _) {
        final now = DateTime.now();
        final days = state.trafficHistory.lastDays(14, now);
        final servers = state.trafficHistory.byTarget(30, now);
        final peak = days.fold<int>(1, (m, d) => d.bytes > m ? d.bytes : m);
        final month = servers.fold<int>(0, (sum, s) => sum + s.up + s.down);
        String name(String id) =>
            state.store.node(id)?.displayName ??
            state.store.chain(id)?.title ??
            tr('Removed server');
        return NxCard(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(tr('History'), style: NX.cardTitle())),
              if (month > 0)
                Text(tr('{0} in 30 days', [Format.bytes(month)]),
                    style:
                        const TextStyle(fontSize: 12, color: NX.secondaryText)),
            ]),
            const SizedBox(height: 14),
            if (month == 0)
              Text(tr('Nothing yet. Each day you connect shows up here, with the servers you used most.'),
                  style: const TextStyle(
                      fontSize: 13, color: NX.secondaryText, height: 1.35))
            else ...[
              SizedBox(
                height: 64,
                child:
                    Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  for (final d in days)
                    Expanded(
                      child: Tooltip(
                        message:
                            '${d.day.month}/${d.day.day} · ${Format.bytes(d.bytes)}',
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
              Text(tr('Last 14 days, through the proxy'),
                  style: const TextStyle(fontSize: 11, color: NX.tertiaryText)),
            ],
            if (servers.isNotEmpty) ...[
              const SizedBox(height: 14),
              for (final s in servers.take(5))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(children: [
                    Expanded(
                        child: Text(name(s.target),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13))),
                    Text('↑ ${Format.bytes(s.up)}   ↓ ${Format.bytes(s.down)}',
                        style: const TextStyle(
                            fontSize: 12,
                            color: NX.secondaryText,
                            fontFeatures: NX.tabular)),
                  ]),
                ),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                    onPressed: state.clearTrafficHistory,
                    child: Text(tr('Clear history'))),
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
  const StatTile(
      {super.key, required this.title, required this.value, this.marker});
  final String title;
  final String value;
  final Color? marker;

  @override
  Widget build(BuildContext context) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(children: [
              if (marker != null) ...[
                Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                        color: marker, borderRadius: BorderRadius.circular(2))),
                const SizedBox(width: 6),
              ],
              Flexible(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 12, color: NX.secondaryText))),
            ]),
            const SizedBox(height: 4),
            // One size always: scaling to fit made the figures grow and shrink as the values changed.
            Text(
              value,
              textDirection: TextDirection.ltr,
              style: NX.display(20).copyWith(fontFeatures: NX.tabular),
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
      label: total > 0
          ? tr('{0} percent through the proxy', [percent])
          : tr('No traffic yet this session'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(NX.glass ? 999 : 4),
          child: SizedBox(
            height: 10,
            child: total == 0
                ? Container(
                    color: NX.glass ? const Color(0x1AFFFFFF) : NX.control)
                : Row(children: [
                    if (proxy > 0)
                      Expanded(
                        flex: proxy,
                        child: Container(
                          decoration: NX.glass
                              ? const BoxDecoration(
                                  gradient: LinearGradient(colors: [
                                    Color(0xFF2874FF),
                                    Color(0xFF5390FF)
                                  ]),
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
                                  gradient: LinearGradient(colors: [
                                    Color(0xFFE87A00),
                                    Color(0xFFFF9B38)
                                  ]),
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
            child: Text(
                total > 0
                    ? tr('{0}% through the proxy', [percent])
                    : tr('No traffic yet this session'),
                style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
          ),
          if (total > 0)
            Text(tr('{0}% direct', [100 - percent]),
                style: const TextStyle(fontSize: 12, color: NX.secondaryText)),
        ]),
      ]),
    );
  }
}

/// Which IP and DNS servers websites see, and the IP's risk score.
class _LeakTestCard extends StatelessWidget {
  const _LeakTestCard();

  static String _flag(String code) =>
      !RegExp(r'^[A-Z]{2}$').hasMatch(code) || Platform.isWindows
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

  static String _factor(ScoreFactor factor, IpScore score, String located) =>
      switch (factor) {
        ScoreFactor.vpn => tr('Flagged as a VPN'),
        ScoreFactor.proxy => tr('Flagged as a proxy'),
        ScoreFactor.fraudHigh => tr('High fraud risk'),
        ScoreFactor.fraudMedium => tr('Some fraud risk'),
        ScoreFactor.tor => tr('Tor exit'),
        ScoreFactor.attackList =>
          tr('On an attack and botnet blocklist (DroneBL)'),
        ScoreFactor.emailList => tr('On an email blocklist: {0}',
            [score.blocklistHits.where((n) => n != 'DroneBL').join(', ')]),
        ScoreFactor.foreignRegistration => tr(
            'Registered in {0} but located in {1}',
            [score.registeredCountry, located]),
        ScoreFactor.nativeRegistration =>
          tr('Registered in the country it is located in'),
        ScoreFactor.rpkiValid => tr('Route is signed (RPKI valid)'),
        ScoreFactor.rpkiInvalid => tr('Route signature is invalid (RPKI)'),
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.leakTest);
    final r = state.leakReport;
    final score = r?.score.score;
    final scoreColor = score == null
        ? NX.secondaryText
        : (score >= 66
            ? NX.blueText
            : (score >= 46 ? NX.orangeText : NX.alert));
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(tr('Leak test'), style: NX.cardTitle())),
          OutlinedButton.icon(
            onPressed: state.leakTesting ? null : state.runLeakTest,
            icon: state.leakTesting
                ? const SizedBox.square(
                    dimension: 14,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.travel_explore_rounded, size: 16),
            label: Text(r == null ? tr('Run test') : tr('Run again')),
          ),
        ]),
        const SizedBox(height: 8),
        if (state.leakError != null)
          Text(state.leakError!,
              style:
                  const TextStyle(fontSize: 12, height: 1.35, color: NX.alert))
        else if (r == null)
          Text(tr('Shows the IP and DNS servers websites see, and how clean that IP looks to them.'),
              style: const TextStyle(
                  fontSize: 12, height: 1.35, color: NX.secondaryText))
        else ...[
          _LeakRow(
            label: tr('IP'),
            value: [_flag(r.countryCode), r.ip, r.country, r.provider]
                .where((s) => s.isNotEmpty)
                .join(' · '),
            color: r.ipInIran ? NX.alert : null,
            ltr: true,
          ),
          if (r.ipInIran)
            _LeakRow(
                label: '',
                value: tr(
                    "This is an Iranian IP: your traffic isn't going through the proxy."),
                color: NX.alert),
          _LeakRow(
            label: tr('IP score'),
            value: score == null
                ? tr('Not enough data to score')
                : [
                    '\u2066$score/100 · ${r.score.grade}\u2069',
                    if (r.ipType != null && r.ipType!.isNotEmpty)
                      _type(r.ipType!),
                    tr('{0} of {1} sources checked',
                        [r.score.checked, IpScore.sourceCount]),
                  ].join(' · '),
            color: scoreColor,
            tabular: true,
          ),
          for (final (factor, points) in r.score.factors)
            _LeakRow(
              label: '',
              value:
                  '\u2066${points > 0 ? '+' : ''}$points\u2069  ${_factor(factor, r.score, r.countryCode)}',
              color: points > 0 ? NX.blueText : NX.orangeText,
              small: true,
              tabular: true,
            ),
          const SizedBox(height: 6),
          LeakCheckSectionsView(sections: r.checks),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Text(
                  r.viaNoXray
                      ? tr('Tested through NoXray')
                      : tr('Tested without NoXray: not connected'),
                  style: const TextStyle(fontSize: 11, color: NX.tertiaryText)),
            ),
            if (r.ip.isNotEmpty)
              // cleanip.io combines many reputation sources; its web report is free.
              TextButton.icon(
                onPressed: () => launchUrl(Uri.https('cleanip.io', '/${r.ip}'),
                    mode: LaunchMode.externalApplication),
                icon: const Icon(Icons.open_in_new_rounded, size: 14),
                label: Text(tr('Full report on cleanip.io'),
                    style: const TextStyle(fontSize: 12)),
              ),
          ]),
        ],
      ]),
    );
  }
}

/// Renders labeled leak-test check sections (proxy-exit, OS-DNS, IPv6, WebRTC).
class LeakCheckSectionsView extends StatelessWidget {
  const LeakCheckSectionsView({super.key, required this.sections});
  final List<LeakCheckSection> sections;

  static Color _statusColor(LeakCheckStatus status) => switch (status) {
        LeakCheckStatus.safe => NX.blueText,
        LeakCheckStatus.warning => NX.orangeText,
        LeakCheckStatus.leak => NX.alert,
        LeakCheckStatus.unavailable => NX.tertiaryText,
      };

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final section in sections) ...[
            _LeakRow(
              label: section.label,
              value: section.summary,
              color: _statusColor(section.status),
            ),
            for (final detail in section.details)
              _LeakRow(
                label: '',
                value: detail,
                small: true,
                ltr: true,
              ),
          ],
        ],
      );
}

class _LeakRow extends StatelessWidget {
  const _LeakRow(
      {required this.label,
      required this.value,
      this.color,
      this.small = false,
      this.ltr = false,
      this.tabular = false});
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
          SizedBox(
              width: 80,
              child: Text(label,
                  style:
                      const TextStyle(fontSize: 12, color: NX.tertiaryText))),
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

class _WarningsCard extends StatelessWidget {
  const _WarningsCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.status);
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.warning_amber_rounded,
              size: 18, color: NX.orangeText),
          const SizedBox(width: 8),
          Expanded(
            child: Text(tr('Notes from the last start'),
                style: NX.cardTitle(color: NX.orangeText)),
          ),
        ]),
        const SizedBox(height: 8),
        for (final warning in state.warnings)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('• $warning',
                style: const TextStyle(
                    fontSize: 13, color: NX.secondaryText, height: 1.35)),
          ),
      ]),
    );
  }
}
