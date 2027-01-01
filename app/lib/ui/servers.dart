import 'dart:async';
import 'dart:io';

import 'package:flutter/gestures.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/country.dart';
import '../core/format.dart';
import '../core/models.dart';
import '../core/share_link.dart';
import '../l10n/l10n.dart';
import '../platform/engine.dart';
import '../platform/system.dart' show isDesktop;
import '../state/app_state.dart';
import 'chains.dart';
import 'dashboard.dart' show FailoverStatusSummary;
import 'import_menu.dart';
import 'node_editor.dart';
import 'theme.dart';
import 'widgets.dart';

/// Which groups the list shows.
sealed class _Filter {
  const _Filter();
}

class _All extends _Filter {
  const _All();
}

class _Manual extends _Filter {
  const _Manual();
}

class _Chains extends _Filter {
  const _Chains();
}

class _Sub extends _Filter {
  const _Sub(this.id);
  final String id;
}

enum _GroupBy { country, source }

class ServersPage extends StatefulWidget {
  const ServersPage({super.key});

  @override
  State<ServersPage> createState() => _ServersPageState();
}

class _ServersPageState extends State<ServersPage> {
  String _query = '';
  _Filter _filter = const _All();
  _GroupBy _groupBy = _GroupBy.country;

  bool _matches(Node n) {
    final q = _query.trim().toLowerCase();
    return q.isEmpty ||
        n.displayName.toLowerCase().contains(q) ||
        n.address.toLowerCase().contains(q);
  }

  bool _shows(_Filter group) => switch (_filter) {
        _All() => true,
        _Manual() => group is _Manual,
        _Chains() => group is _Chains,
        _Sub(:final id) => group is _Sub && group.id == id,
      };

  List<Node> _filteredNodes(AppState state) {
    final base = switch (_filter) {
      _All() => state.store.nodes,
      _Manual() => state.nodesIn(null),
      _Chains() => const <Node>[],
      _Sub(:final id) => state.nodesIn(id),
    };
    return base.where(_matches).toList();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final compact = isCompact(context);
    final store = state.store;
    final manual = state.nodesIn(null);
    final shortcut = Platform.isMacOS
        ? '⇧⌘V'
        : (Platform.isWindows || Platform.isLinux ? 'Ctrl+Shift+V' : null);

    // The filter points at a subscription that was deleted.
    final filter = _filter;
    if (filter is _Sub && store.subscription(filter.id) == null) {
      _filter = const _All();
    }

    final chips = <(_Filter, String)>[
      (const _All(), tr('All {0}', [store.nodes.length])),
      for (final sub in store.subscriptions)
        (_Sub(sub.id), '${_subName(sub)} ${state.nodesIn(sub.id).length}'),
      if (manual.isNotEmpty)
        (const _Manual(), tr('Manual {0}', [manual.length])),
      if (store.chains.isNotEmpty)
        (const _Chains(), tr('Chains {0}', [store.chains.length])),
    ];

    final filters = _Chips(
        chips: chips,
        selected: _filter,
        onSelect: (f) => setState(() => _filter = f));
    final showAuto = store.nodes.isNotEmpty &&
        _filter is _All &&
        (_query.trim().isEmpty ||
            tr('Auto (fastest)')
                .toLowerCase()
                .contains(_query.trim().toLowerCase()));

    final groups = <Widget>[
      if (showAuto) const _AutoCard(),
      if (_filter is _Sub && _groupBy == _GroupBy.country)
        if (store.subscription((_filter as _Sub).id) case final sub?)
          _SubscriptionBanner(subscription: sub),
      if (_groupBy == _GroupBy.country) ...[
        if (_filter is! _Chains) ..._countrySlivers(_filteredNodes(state)),
        if (store.chains.isNotEmpty && _shows(const _Chains()))
          _ChainGroup(query: _query),
      ] else ...[
        for (final sub in store.subscriptions)
          if (_shows(_Sub(sub.id)))
            _SubscriptionGroup(
                subscription: sub,
                nodes: state.nodesIn(sub.id).where(_matches).toList()),
        if (_shows(const _Manual()))
          _ManualGroup(nodes: manual.where(_matches).toList()),
        if (store.chains.isNotEmpty && _shows(const _Chains()))
          _ChainGroup(query: _query),
      ],
    ];

    final search = SizedBox(
      height: 38,
      child: TextField(
        focusNode: serverSearchFocus,
        onChanged: (v) => setState(() => _query = v),
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: tr('Search servers'),
          prefixIcon: const Icon(Icons.search_rounded,
              size: 17, color: NX.tertiaryText),
          prefixIconConstraints: const BoxConstraints(minWidth: 38),
          fillColor: NX.glass ? const Color(0x5A0A1020) : NX.sidebar,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(NX.glass ? 20 : 9),
              borderSide: BorderSide(
                  color: NX.glass ? const Color(0x1EFFFFFF) : NX.control)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(NX.glass ? 20 : 9),
              borderSide: BorderSide(
                  color: NX.glass
                      ? NX.blueText.withValues(alpha: 0.75)
                      : NX.accent)),
        ),
      ),
    );

    final viewToggle = SizedBox(
      width: 210,
      child: SegmentedChoice<_GroupBy>(
        height: 36,
        value: _groupBy,
        options: [
          (_GroupBy.country, tr('By country')),
          (_GroupBy.source, tr('By source')),
        ],
        onChanged: (v) => setState(() => _groupBy = v),
      ),
    );

    return PageBody(slivers: groups, children: [
      PageHeader(
        title: tr('Servers'),
        subtitle: [
          store.nodes.length == 1
              ? tr('1 server')
              : tr('{0} servers', [store.nodes.length]),
          store.subscriptions.length == 1
              ? tr('1 subscription')
              : tr('{0} subscriptions', [store.subscriptions.length]),
          store.chains.length == 1
              ? tr('1 chain')
              : tr('{0} chains', [store.chains.length]),
        ].join(' · '),
        actions: [
          Builder(
            builder: (context) => _HeaderButton(
              onPressed: () => showImportMenu(context, _rectOf(context)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(tr('Import')),
                if (shortcut != null) ...[
                  const SizedBox(width: 6),
                  Text(shortcut,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(color: NX.tertiaryText)),
                ],
              ]),
            ),
          ),
          if (state.supportsDelayTests) const _HeaderTestAllButton(),
        ],
        primary: state.supportsDelayTests ? const _HeaderUseFastestButton() : null,
      ),
      if (compact) ...[
        search,
        const SizedBox(height: 10),
        viewToggle,
        const SizedBox(height: 10),
        filters,
      ] else
        LayoutBuilder(builder: (context, constraints) {
          // Search and grouping consume 470px. Leave room for the filters
          // instead of forcing one clipped subscription onto each line.
          if (constraints.maxWidth < 740) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    viewToggle,
                    const SizedBox(width: 10),
                    Expanded(child: search)
                  ]),
                  const SizedBox(height: 10),
                  filters,
                ]);
          }
          return Row(children: [
            Expanded(child: filters),
            const SizedBox(width: 10),
            viewToggle,
            const SizedBox(width: 10),
            SizedBox(width: 240, child: search),
          ]);
        }),
      const SizedBox(height: 20),
    ]);
  }

  List<Widget> _countrySlivers(List<Node> nodes) {
    if (nodes.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: NxCard(
            child: Text(
              _query.trim().isEmpty
                  ? tr(
                      'No servers yet. Press Import to add a subscription or link.')
                  : tr('No servers match your search.'),
              style: const TextStyle(color: NX.secondaryText, fontSize: 13),
            ),
          ),
        ),
      ];
    }
    final byCode = <String, (CountryInfo, List<Node>)>{};
    for (final node in nodes) {
      final country = detectCountry(node.name) ?? otherCountry;
      byCode.putIfAbsent(country.code, () => (country, <Node>[])).$2.add(node);
    }
    final entries = byCode.values.toList()
      ..sort((a, b) {
        if (a.$1.code == otherCountry.code) return 1;
        if (b.$1.code == otherCountry.code) return -1;
        return a.$1.label.compareTo(b.$1.label);
      });
    return [
      for (final (country, groupNodes) in entries)
        _CountryGroup(country: country, nodes: groupNodes),
    ];
  }
}

class _HeaderTestAllButton extends StatelessWidget {
  const _HeaderTestAllButton();

  @override
  Widget build(BuildContext context) {
    final state =
        AppScope.watch(context, const {AppAspect.servers, AppAspect.latencies});
    final busy = state.testing.isNotEmpty;
    return _HeaderButton(
      onPressed: state.store.nodes.isEmpty || busy ? null : state.testAll,
      child: Text(tr('Test all')),
    );
  }
}

class _HeaderUseFastestButton extends StatelessWidget {
  const _HeaderUseFastestButton();

  @override
  Widget build(BuildContext context) {
    final state =
        AppScope.watch(context, const {AppAspect.servers, AppAspect.latencies});
    final busy = state.testing.isNotEmpty;
    final onPressed =
        state.store.nodes.isEmpty || busy ? null : () => state.useFastest();
    return NX.glass
        ? FilledButton(onPressed: onPressed, child: Text(tr('Use fastest')))
        : SizedBox(
            height: 38,
            child: FilledButton(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9)),
              ),
              onPressed: onPressed,
              child: Text(tr('Use fastest')),
            ),
          );
  }
}

class _AutoCard extends StatelessWidget {
  const _AutoCard();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context,
        const {AppAspect.selection, AppAspect.status, AppAspect.servers});
    const target = Target.auto();
    final selected = state.store.selected == target;
    final decoration = NxCard.decoration(context);
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 16),
      sliver: SliverToBoxAdapter(
        child: Container(
          decoration: decoration,
          clipBehavior: Clip.antiAlias,
          child: Material(
            color: selected
                ? (NX.glass
                    ? NX.accent.withValues(alpha: 0.14)
                    : NX.selectedRow)
                : Colors.transparent,
            child: _TargetButton(
              onTap: () => state.select(target),
              onDoubleTap: () => state.selectAndConnect(target),
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(16, 12, 14, 12),
                child: Row(children: [
                  _Radio(selected: selected, onTap: () => state.select(target)),
                  const SizedBox(width: 14),
                  const SizedBox(
                      width: 28,
                      child: Icon(Icons.bolt_rounded,
                          size: 20, color: NX.blueText)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(tr('Auto (fastest)'),
                              style: const TextStyle(
                                  fontSize: 14, fontWeight: FontWeight.w600)),
                          const SizedBox(height: 2),
                          if (state.autoEligibleCount > 0)
                            FailoverStatusSummary(
                              consideredCount: state.autoConsideredCount,
                              totalEligibleCount: state.autoEligibleCount,
                              capLimit: state.autoCapLimit,
                              currentChoice: state.isConnected &&
                                      state.activeTarget == target
                                  ? state.activeBalancerNode?.displayName
                                  : null,
                              switchReason: state.isConnected &&
                                      state.activeTarget == target
                                  ? state.balancerSwitchReason
                                  : null,
                              switchedAt: state.isConnected &&
                                      state.activeTarget == target
                                  ? state.balancerSwitchedAt
                                  : null,
                            )
                          else
                            Text(
                              tr('Picks the fastest working server and switches automatically'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, color: NX.secondaryText),
                            ),
                        ]),
                  ),
                  if (selected)
                    const Padding(
                        padding: EdgeInsetsDirectional.only(start: 12),
                        child: _InUse()),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SubscriptionBanner extends StatelessWidget {
  const _SubscriptionBanner({required this.subscription});
  final ProxySubscription subscription;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final sub = subscription;
    final refreshing = state.refreshing.contains(sub.id);
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 14),
      sliver: SliverToBoxAdapter(
        child: NxCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(children: [
            Expanded(
              child: Text(
                '${_subName(sub)} · ${_subscriptionMeta(sub)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12.5,
                    color: sub.lastError != null ? NX.alert : NX.secondaryText),
              ),
            ),
            const SizedBox(width: 12),
            _groupAction(tr('Update'), () => state.refreshSubscription(sub.id),
                busy: refreshing),
          ]),
        ),
      ),
    );
  }
}

String _subName(ProxySubscription sub) => sub.name.isEmpty
    ? (Uri.tryParse(sub.url)?.host ?? tr('Subscription'))
    : sub.name;

String _subscriptionMeta(ProxySubscription sub) {
  final failed = sub.lastError != null;
  return [
    tr('Subscription'),
    if (failed)
      tr('update failed')
    else if (sub.lastUpdated != null)
      tr('updated {0}', [Format.relative(sub.lastUpdated!)])
    else
      tr('not updated yet'),
    if (sub.autoUpdateHours > 0) tr('every {0} h', [sub.autoUpdateHours]),
  ].join(' · ');
}

class _HeaderButton extends StatelessWidget {
  const _HeaderButton({required this.onPressed, required this.child});
  final VoidCallback? onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 38,
        child: OutlinedButton(
          style: OutlinedButton.styleFrom(
            // Liquid Glass: flat inside the toolbar's glass capsule.
            backgroundColor: NX.glass ? Colors.transparent : NX.card,
            side: NX.glass ? BorderSide.none : null,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            shape: NX.glass
                ? const StadiumBorder()
                : RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(9)),
          ),
          onPressed: onPressed,
          child: child,
        ),
      );
}

class _Chips extends StatelessWidget {
  const _Chips(
      {required this.chips, required this.selected, required this.onSelect});
  final List<(_Filter, String)> chips;
  final _Filter selected;
  final ValueChanged<_Filter> onSelect;

  bool _same(_Filter a, _Filter b) => switch ((a, b)) {
        (_Sub(id: final x), _Sub(id: final y)) => x == y,
        _ => a.runtimeType == b.runtimeType,
      };

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (filter, label) in chips)
          Builder(builder: (context) {
            final on = _same(filter, selected);
            return SizedBox(
              height: 34,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: on
                      ? (NX.glass ? const Color(0x383567D6) : NX.selectedFill)
                      : (NX.glass ? NX.chromeFill : Colors.transparent),
                  foregroundColor: on ? NX.selectedText : NX.secondaryText,
                  side: BorderSide(
                    color: on
                        ? (NX.glass
                            ? const Color(0x557EA6F8)
                            : const Color(0xFF3A5285))
                        : (NX.glass ? const Color(0x1AFFFFFF) : NX.control),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: const StadiumBorder(),
                  textStyle: TextStyle(
                      fontFamily: NX.font,
                      fontFamilyFallback: NX.fontFallback,
                      fontSize: 13,
                      fontWeight: FontWeight.w600),
                ),
                onPressed: () => onSelect(filter),
                child:
                    Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
              ),
            );
          }),
      ]);
}

/// A rounded card: a header, then rows separated by hairlines. A sliver: only the rows on screen are
/// built, so a 1000-server subscription costs no more to show or update than a short one.
class _GroupCard extends StatelessWidget {
  const _GroupCard(
      {required this.header,
      required this.count,
      required this.row,
      this.empty,
      this.onReorder});
  final Widget header;
  final int count;
  final IndexedWidgetBuilder row;
  final String? empty;

  /// Rows can be dragged into a new order (press and hold, then drag) when set.
  final ReorderCallback? onReorder;

  @override
  Widget build(BuildContext context) {
    final empty = this.empty;
    final divider = BoxDecoration(
        border: Border(
            top: BorderSide(
                color: NX.glass ? const Color(0x12FFFFFF) : NX.line)));
    final decoration = NxCard.decoration(context);
    return SliverPadding(
      padding: const EdgeInsets.only(bottom: 16),
      sliver: DecoratedSliver(
        decoration: decoration,
        sliver: SliverClipRRect(
          borderRadius: BorderRadius.circular(NX.cardRadius),
          // Rows still show under the pinned glass header.
          clipOverlap: ClipOverlapBehavior.none,
          // Inside the card's border, if it has one, as NxCard's Container keeps them.
          sliver: SliverPadding(
            padding: decoration.padding,
            sliver: SliverMainAxisGroup(slivers: [
              SliverToBoxAdapter(child: header),
              if (onReorder case final onReorder?)
                SliverReorderableList(
                  itemCount: count,
                  onReorderItem: (from, to) =>
                      onReorder(from, to > from ? to + 1 : to),
                  proxyDecorator: (child, _, __) =>
                      Material(color: Colors.transparent, child: child),
                  itemBuilder: (context, i) =>
                      ReorderableDelayedDragStartListener(
                    key: ValueKey(i),
                    index: i,
                    child: DecoratedBox(
                        decoration: divider, child: row(context, i)),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: count,
                  itemBuilder: (context, i) =>
                      DecoratedBox(decoration: divider, child: row(context, i)),
                ),
              if (count == 0 && empty != null)
                SliverToBoxAdapter(
                  child: Container(
                    decoration: divider,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 14),
                    child: Text(empty,
                        style: const TextStyle(
                            fontSize: 13, color: NX.tertiaryText)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Group header: optional leading badge, title and details on the left; buttons on the right.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({
    this.leading,
    required this.title,
    required this.meta,
    required this.buttons,
    this.metaColor,
    this.usage,
  });
  final Widget? leading;
  final String title;
  final String meta;
  final Color? metaColor;
  final Widget? usage;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) {
    final compact = isCompact(context);
    final info = Expanded(
      child: Wrap(
          spacing: 20,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(meta,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 12, color: metaColor ?? NX.secondaryText)),
                ]),
            if (usage != null)
              ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 240),
                  child: usage),
          ]),
    );
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 12, 14),
      child: compact
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                if (leading != null) ...[leading!, const SizedBox(width: 10)],
                info,
              ]),
              if (buttons.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 4,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: buttons,
                ),
              ],
            ])
          : Row(children: [
              if (leading != null) ...[leading!, const SizedBox(width: 10)],
              info,
              const SizedBox(width: 12),
              ...buttons,
            ]),
    );
  }
}

/// The server search field, so ⌘F (Ctrl+F) can focus it from anywhere.
final serverSearchFocus = FocusNode();

class _SpeedButtons extends StatelessWidget {
  const _SpeedButtons({required this.nodes, this.onSort});
  final List<Node> nodes;
  final VoidCallback? onSort;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.latencies);
    if (!state.supportsDelayTests) return const SizedBox.shrink();
    final busy = nodes.any((n) => state.testing.contains(n.id));
    final enabled = nodes.isNotEmpty && !busy;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      IconButton(
        tooltip: tr('Test delay'),
        onPressed: enabled
            ? () =>
                state.testLatency(nodes.map((n) => Target.node(n.id)).toList())
            : null,
        icon: const Icon(Icons.speed_rounded, size: 18),
      ),
      IconButton(
        tooltip: tr('Test delay 5 times'),
        onPressed: enabled
            ? () => state.testLatency(
                nodes.map((n) => Target.node(n.id)).toList(),
                rounds: 5)
            : null,
        icon: const Icon(Icons.repeat_rounded, size: 18),
      ),
      IconButton(
        tooltip: tr('Use fastest'),
        onPressed: enabled ? () => state.useFastest(nodes) : null,
        icon: const Icon(Icons.bolt_rounded, size: 18),
      ),
      if (onSort != null)
        IconButton(
          tooltip: tr('Sort by delay'),
          onPressed: enabled ? onSort : null,
          icon: const Icon(Icons.sort_rounded, size: 18),
        ),
      const SizedBox(width: 6),
    ]);
  }
}

Widget _groupAction(String label, VoidCallback? onPressed,
        {bool busy = false}) =>
    SizedBox(
      height: 32,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: NX.glass
              ? const StadiumBorder()
              : RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: TextStyle(
              fontFamily: NX.font,
              fontFamilyFallback: NX.fontFallback,
              fontSize: 13),
        ),
        onPressed: busy ? null : onPressed,
        child: busy
            ? const SizedBox.square(
                dimension: 14,
                child: CircularProgressIndicator(strokeWidth: 1.6))
            : Text(label),
      ),
    );

class _CountryGroup extends StatelessWidget {
  const _CountryGroup({required this.country, required this.nodes});
  final CountryInfo country;
  final List<Node> nodes;

  @override
  Widget build(BuildContext context) {
    final badge = Text(
      country.badge,
      style: Platform.isWindows
          ? const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: NX.secondaryText)
          : const TextStyle(fontSize: 22),
    );
    return _GroupCard(
      header: _GroupHeader(
        leading: badge,
        title: country.label,
        meta: nodes.length == 1
            ? tr('1 server')
            : tr('{0} servers', [nodes.length]),
        buttons: [
          _CountryFastestChip(nodes: nodes),
          _SpeedButtons(nodes: nodes),
        ],
      ),
      count: nodes.length,
      row: (context, i) => NodeRow(node: nodes[i], showFlag: false),
    );
  }
}

class _CountryFastestChip extends StatelessWidget {
  const _CountryFastestChip({required this.nodes});
  final List<Node> nodes;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.latencies);
    int? best;
    for (final n in nodes) {
      final ms = state.latencies[n.id]?.milliseconds;
      if (ms != null && (best == null || ms < best)) best = ms;
    }
    if (best == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsetsDirectional.only(end: 6),
      child: LatencyBadge(result: LatencyResult.success(best)),
    );
  }
}

class _SubscriptionGroup extends StatelessWidget {
  const _SubscriptionGroup({required this.subscription, required this.nodes});
  final ProxySubscription subscription;
  final List<Node> nodes;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final sub = subscription;
    final refreshing = state.refreshing.contains(sub.id);
    final failed = sub.lastError != null;
    final meta = _subscriptionMeta(sub);
    final used = sub.usedBytes;
    final total = sub.totalBytes;
    Widget? usage;
    if (used != null && total != null && total > 0) {
      final fraction = (used / total).clamp(0.0, 1.0).toDouble();
      final left =
          sub.expiresAt == null ? '' : ' · ${_daysLeft(sub.expiresAt!)}';
      usage = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(NX.glass ? 999 : 3),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 6,
                backgroundColor:
                    NX.glass ? const Color(0x1AFFFFFF) : NX.control,
                color: fraction >= 0.8 ? NX.directData : NX.accent,
              ),
            ),
            const SizedBox(height: 6),
            Text('${tr('{0} of {1} GB', [_gb(used), _gb(total)])}$left',
                style: const TextStyle(
                    fontSize: 12,
                    color: NX.secondaryText,
                    fontFeatures: [FontFeature.tabularFigures()])),
          ]);
    } else if (sub.expiresAt != null) {
      usage = Text(_daysLeft(sub.expiresAt!),
          style: const TextStyle(fontSize: 12, color: NX.secondaryText));
    }
    return _GroupCard(
      header: _GroupHeader(
        title: _subName(sub),
        meta: meta,
        metaColor: failed ? NX.alert : null,
        usage: usage,
        buttons: [
          _SpeedButtons(
              nodes: nodes, onSort: () => state.sortByLatency(sub.id)),
          _groupAction(tr('Update'), () => state.refreshSubscription(sub.id),
              busy: refreshing),
        ],
      ),
      count: nodes.length,
      row: (context, i) => NodeRow(node: nodes[i]),
      // Not while a search hides some of them.
      onReorder: nodes.length == state.nodesIn(sub.id).length
          ? (a, b) => state.moveNode(sub.id, a, b)
          : null,
      empty: failed ? sub.lastError : tr('No servers yet. Press Update.'),
    );
  }

  static String _gb(int bytes) {
    final gb = bytes / (1024 * 1024 * 1024);
    return gb >= 100 ? gb.round().toString() : gb.toStringAsFixed(1);
  }

  static String _daysLeft(DateTime expires) {
    final days = expires.difference(DateTime.now()).inDays;
    if (expires.isBefore(DateTime.now())) return tr('expired');
    return days == 1 ? tr('1 day left') : tr('{0} days left', [days]);
  }
}

class _ManualGroup extends StatelessWidget {
  const _ManualGroup({required this.nodes});
  final List<Node> nodes;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final count = state.nodesIn(null).length;
    return _GroupCard(
      header: _GroupHeader(
        title: tr('Manual'),
        meta: count == 1
            ? tr('Added by hand · 1 server')
            : tr('Added by hand · {0} servers', [count]),
        buttons: [
          if (count > 0)
            _SpeedButtons(
                nodes: nodes, onSort: () => state.sortByLatency(null)),
          _groupAction(tr('Add server'), () => showNodeEditor(context, Node())),
        ],
      ),
      count: nodes.length,
      row: (context, i) => NodeRow(node: nodes[i]),
      onReorder:
          nodes.length == count ? (a, b) => state.moveNode(null, a, b) : null,
      empty: tr('Servers you add by hand or import from a link appear here.'),
    );
  }
}

class _ChainGroup extends StatelessWidget {
  const _ChainGroup({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final q = query.trim().toLowerCase();
    final chains = state.store.chains
        .where((c) => q.isEmpty || c.name.toLowerCase().contains(q))
        .toList();
    return _GroupCard(
      header: _GroupHeader(
        title: tr('Chains'),
        meta: tr('Chains and groups · {0}', [state.store.chains.length]),
        buttons: [
          if (state.supportsDelayTests) ...[
            _ChainTestButton(chains: chains),
            const SizedBox(width: 6),
          ],
          _groupAction(
              tr('New group'),
              state.store.nodes.length < 2
                  ? null
                  : () => showChainEditor(context,
                      ProxyChain()..strategy = ProxyChain.strategies.first)),
          const SizedBox(width: 6),
          _groupAction(
              tr('New chain'),
              state.store.nodes.length < 2
                  ? null
                  : () => showChainEditor(context, ProxyChain())),
        ],
      ),
      count: chains.length,
      row: (context, i) => ChainRow(chain: chains[i]),
    );
  }
}

class _ChainTestButton extends StatelessWidget {
  const _ChainTestButton({required this.chains});
  final List<ProxyChain> chains;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.latencies);
    final busy = chains.any((c) => state.testing.contains(c.id));
    return IconButton(
      tooltip: tr('Test delay'),
      onPressed: chains.isEmpty || busy
          ? null
          : () =>
              state.testLatency(chains.map((c) => Target.chain(c.id)).toList()),
      icon: const Icon(Icons.speed_rounded, size: 18),
    );
  }
}

class NodeRow extends StatelessWidget {
  const NodeRow({super.key, required this.node, this.showFlag = true});
  final Node node;
  final bool showFlag;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.selection);
    final target = Target.node(node.id);
    final selected = state.store.selected == target;
    // Made when it's used, not on every rebuild of every row.
    final shareable = ProxyLink.canExport(node);
    final unsupported = node.unsupportedReason;
    final country = showFlag ? detectCountry(node.name) : null;
    return _Row(
      key: ValueKey(target),
      selected: selected,
      onSelect: () => state.select(target),
      onConnect: () => state.selectAndConnect(target),
      menu: (context) =>
          _nodeMenu(context, state, node, ProxyLink.export(node)),
      leading: showFlag
          ? SizedBox(
              width: 28,
              child: Text(country?.badge ?? '',
                  style: Platform.isWindows
                      ? const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: NX.secondaryText)
                      : const TextStyle(fontSize: 18)),
            )
          : null,
      title: stripFlagEmoji(node.displayName),
      detail: unsupported,
      detailColor: unsupported == null ? null : NX.alert,
      tags: [
        if (selected) const _InUse(),
        if (node.tls.allowInsecure && node.tls.pinnedPeerCertSha256.isEmpty)
          Tag(tr('Needs cert pin'),
              background: NX.orangeTint, foreground: NX.orangeText),
      ],
      latency: _NodeLatencyCell(id: node.id),
      details: () => _showNodeDetails(context, node),
      qr: shareable
          ? () => _showQr(context, node.displayName, ProxyLink.export(node)!)
          : null,
    );
  }

  static List<NxMenuEntry<VoidCallback>> _nodeMenu(
          BuildContext context, AppState state, Node node, String? link) =>
      [
        NxMenuAction(
            value: () => state.selectAndConnect(Target.node(node.id)),
            icon: Icons.power_settings_new_rounded,
            label: tr('Connect')),
        if (state.supportsDelayTests) ...[
          NxMenuAction(
              value: () => state.testLatency([Target.node(node.id)]),
              icon: Icons.speed_rounded,
              label: tr('Test delay')),
          NxMenuAction(
              value: () => state.testLatency([Target.node(node.id)], rounds: 5),
              icon: Icons.repeat_rounded,
              label: tr('Test delay 5 times')),
        ],
        NxMenuAction(
            value: () => _showNodeDetails(context, node),
            icon: Icons.info_outline_rounded,
            label: tr('Details…')),
        const NxMenuDivider(),
        NxMenuAction(
            value: () => showNodeEditor(context, node.copy()),
            icon: Icons.edit_outlined,
            label: tr('Edit…')),
        NxMenuAction(
            value: () => state.duplicate(node),
            icon: Icons.copy_all_outlined,
            label: tr('Duplicate')),
        if (link != null) ...[
          NxMenuAction(
              value: () => _showQr(context, node.displayName, link),
              icon: Icons.qr_code_2_rounded,
              label: tr('Share as QR code')),
          NxMenuAction(
              value: () => copyText(context, link, tr('Share link copied.')),
              icon: Icons.link_rounded,
              label: tr('Copy share link')),
        ],
        const NxMenuDivider(),
        NxMenuAction(
          value: () async {
            if (await confirm(context,
                title: tr('Delete “{0}”?', [node.displayName]),
                message: tr("This can't be undone."))) {
              state.deleteNodes({node.id});
            }
          },
          icon: Icons.delete_outline_rounded,
          label: tr('Delete'),
          destructive: true,
        ),
      ];
}

class _NodeLatencyCell extends StatelessWidget {
  const _NodeLatencyCell({required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.latencies);
    if (!state.supportsDelayTests) return const SizedBox.shrink();
    return LatencyBadge(
      result: state.latencies[id],
      testing: state.testing.contains(id),
    );
  }
}

class ChainRow extends StatelessWidget {
  const ChainRow({super.key, required this.chain});
  final ProxyChain chain;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context,
        const {AppAspect.selection, AppAspect.servers, AppAspect.status});
    final target = Target.chain(chain.id);
    final selected = state.store.selected == target;
    final incomplete = state.isChainIncomplete(chain);
    return _Row(
      key: ValueKey(target),
      selected: selected,
      onSelect: () => state.select(target),
      onConnect: () => incomplete
          ? showChainEditor(context, chain.copy())
          : state.selectAndConnect(target),
      menu: (context) => [
        if (!incomplete)
          NxMenuAction(
              value: () => state.selectAndConnect(target),
              icon: Icons.power_settings_new_rounded,
              label: tr('Connect'))
        else
          NxMenuAction(
              value: () => showChainEditor(context, chain.copy()),
              icon: Icons.build_outlined,
              label: tr('Choose replacement')),
        if (state.supportsDelayTests)
          NxMenuAction(
              value: () => state.testLatency([target]),
              icon: Icons.speed_rounded,
              label: tr('Test delay')),
        const NxMenuDivider(),
        NxMenuAction(
            value: () => showChainEditor(context, chain.copy()),
            icon: Icons.edit_outlined,
            label: tr('Edit…')),
      ],
      leading: SizedBox(
          width: 28,
          child: Icon(
              chain.isGroup ? Icons.alt_route_rounded : Icons.link_rounded,
              size: 16,
              color: NX.secondaryText)),
      title: chain.title,
      detail: state.detailOf(target),
      detailColor: incomplete ? NX.orangeText : null,
      tags: [
        if (incomplete)
          Tag(tr('Incomplete'),
              background: NX.orangeTint, foreground: NX.orangeText),
        if (selected) const _InUse(),
      ],
      latency: _NodeLatencyCell(id: chain.id),
    );
  }
}

class _InUse extends StatelessWidget {
  const _InUse();

  @override
  Widget build(BuildContext context) => Text(
        tr('In use'),
        style: const TextStyle(
            fontSize: 12, fontWeight: FontWeight.w600, color: NX.blueText),
      );
}

class _Radio extends StatelessWidget {
  const _Radio({required this.selected, required this.onTap});
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        selected: selected,
        child: GestureDetector(
          onTap: onTap,
          child: Container(
            width: 22,
            height: 22,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                  color: selected ? NX.radio : const Color(0xFF4A556D),
                  width: 2),
            ),
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? NX.radio : Colors.transparent,
                boxShadow: NX.glass && selected
                    ? [
                        BoxShadow(
                            color: NX.radio.withValues(alpha: 0.45),
                            blurRadius: 8)
                      ]
                    : null,
              ),
            ),
          ),
        ),
      );
}

// Desktop selection must not wait for the double-click timeout.
class _TargetButton extends StatefulWidget {
  const _TargetButton({
    required this.onTap,
    required this.onDoubleTap,
    this.onLongPress,
    this.onSecondaryTapUp,
    required this.child,
  });

  final VoidCallback onTap;
  final VoidCallback onDoubleTap;
  final VoidCallback? onLongPress;
  final GestureTapUpCallback? onSecondaryTapUp;
  final Widget child;

  @override
  State<_TargetButton> createState() => _TargetButtonState();
}

class _TargetButtonState extends State<_TargetButton> {
  Timer? _timeout;
  Offset? _lastClick;
  bool _doubleClick = false;

  // Use accepted taps only. Row actions, right-clicks and drags must never connect.
  void _up(TapUpDetails tap) {
    final last = _lastClick;
    _timeout?.cancel();
    _doubleClick = last != null &&
        (last - tap.globalPosition).distance <= kDoubleTapTouchSlop;
    _lastClick = _doubleClick ? null : tap.globalPosition;
    if (!_doubleClick) {
      _timeout = Timer(kDoubleTapTimeout, () => _lastClick = null);
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => InkWell(
        onTapUp: isDesktop ? _up : null,
        onTap: () {
          final action = _doubleClick ? widget.onDoubleTap : widget.onTap;
          _doubleClick = false;
          action();
        },
        onDoubleTap: isDesktop ? null : widget.onDoubleTap,
        onLongPress: widget.onLongPress,
        onSecondaryTapUp: widget.onSecondaryTapUp,
        child: widget.child,
      );
}

/// A server or chain row: radio, optional country badge, name, optional detail/tags, latency badge,
/// details, QR and menu.
class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.selected,
    required this.onSelect,
    required this.onConnect,
    required this.menu,
    required this.title,
    required this.latency,
    this.leading,
    this.detail,
    this.detailColor,
    this.tags = const [],
    this.details,
    this.qr,
  });

  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onConnect;
  final List<NxMenuEntry<VoidCallback>> Function(BuildContext) menu;
  final Widget? leading;
  final String title;
  final String? detail;
  final Color? detailColor;
  final List<Widget> tags;
  final Widget latency;
  final VoidCallback? details;
  final VoidCallback? qr;

  Future<void> _openMenu(BuildContext context, Offset position) async {
    final action = await showNxMenu<VoidCallback>(
      context: context,
      anchor: position & const Size(1, 1),
      items: menu(context),
      minWidth: 196,
    );
    action?.call();
  }

  @override
  Widget build(BuildContext context) {
    final compact = isCompact(context);
    return Material(
      color: selected
          ? (NX.glass ? NX.accent.withValues(alpha: 0.14) : NX.selectedRow)
          : Colors.transparent,
      child: _TargetButton(
        onTap: onSelect,
        onDoubleTap: onConnect,
        onLongPress: () {
          final box = context.findRenderObject() as RenderBox;
          _openMenu(context, box.localToGlobal(box.size.center(Offset.zero)));
        },
        onSecondaryTapUp: (details) =>
            _openMenu(context, details.globalPosition),
        child: Padding(
          padding: EdgeInsetsDirectional.fromSTEB(
              compact ? 12 : 16, 10, compact ? 4 : 10, 10),
          child: Row(children: [
            _Radio(selected: selected, onTap: onSelect),
            SizedBox(width: compact ? 10 : 14),
            if (leading != null) ...[leading!, const SizedBox(width: 6)],
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                    if (detail != null && detail!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(detail!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textDirection:
                              detailColor == null ? TextDirection.ltr : null,
                          style: TextStyle(
                              fontSize: 12,
                              color: detailColor ?? NX.tertiaryText)),
                    ],
                    if (compact && tags.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Wrap(spacing: 6, runSpacing: 4, children: tags),
                    ],
                  ]),
            ),
            if (!compact)
              for (final tag in tags)
                Padding(
                    padding: const EdgeInsetsDirectional.only(start: 14),
                    child: tag),
            SizedBox(width: compact ? 8 : 14),
            latency,
            if (!compact) ...[
              const SizedBox(width: 6),
              if (details != null)
                IconButton(
                    tooltip: tr('Details'),
                    onPressed: details,
                    icon: const Icon(Icons.info_outline_rounded, size: 17)),
              if (qr != null)
                IconButton(
                    tooltip: tr('Share as QR code'),
                    onPressed: qr,
                    icon: const Icon(Icons.qr_code_2_rounded, size: 17))
              else
                const SizedBox(width: 40),
            ],
            Builder(
              builder: (context) => IconButton(
                tooltip: tr('More'),
                visualDensity: compact ? VisualDensity.compact : null,
                icon: const Icon(Icons.more_horiz_rounded, size: 18),
                onPressed: () {
                  final box = context.findRenderObject() as RenderBox;
                  _openMenu(context,
                      box.localToGlobal(box.size.bottomCenter(Offset.zero)));
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

Future<void> _showNodeDetails(BuildContext context, Node node) {
  final state = AppScope.read(context);
  final sub = node.subscriptionID == null
      ? null
      : state.store.subscription(node.subscriptionID!);
  final res = state.latencies[node.id];
  final history = state.latencyHistory[node.id] ?? const <int?>[];
  final shareLink = ProxyLink.export(node);
  Widget row(String label, String value, {bool ltr = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
              width: 110,
              child: Text(label,
                  style:
                      const TextStyle(fontSize: 12, color: NX.tertiaryText))),
          Expanded(
            child: SelectableText(value,
                textDirection: ltr ? TextDirection.ltr : null,
                style: const TextStyle(fontSize: 13, color: NX.text)),
          ),
        ]),
      );
  return showNxDialog<void>(
    context: context,
    builder: (context) => NxGlassDialog(
      maxWidth: 460,
      title: Text(node.displayName,
          style: NX.display(18), maxLines: 2, overflow: TextOverflow.ellipsis),
      content: SingleChildScrollView(
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              row(tr('Protocol'), node.summary, ltr: true),
              row(tr('Address'), node.endpoint, ltr: true),
              if (node.tls.sni.isNotEmpty) row('SNI', node.tls.sni, ltr: true),
              if (node.tls.fingerprint.isNotEmpty)
                row(tr('Fingerprint'), node.tls.fingerprint, ltr: true),
              if (node.flow.isNotEmpty) row('Flow', node.flow, ltr: true),
              if (sub != null) row(tr('Subscription'), _subName(sub)),
              if (res != null)
                row(
                  tr('Delay'),
                  res.milliseconds != null
                      ? '${res.milliseconds} ms'
                      : tr(res.error ?? 'Failed'),
                  ltr: res.milliseconds != null,
                ),
              if (history.length > 1)
                row(tr('History'),
                    history.map((v) => v == null ? '×' : '$v ms').join(' · '),
                    ltr: true),
            ]),
      ),
      actions: [
        if (state.supportsDelayTests) ...[
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              state.testLatency([Target.node(node.id)]);
            },
            child: Text(tr('Test delay')),
          ),
        ],
        TextButton(
          onPressed: () {
            Navigator.pop(context);
            showNodeEditor(context, node.copy());
          },
          child: Text(tr('Edit…')),
        ),
        if (shareLink != null)
          TextButton(
            onPressed: () =>
                copyText(context, shareLink, tr('Share link copied.')),
            child: Text(tr('Copy link')),
          ),
        FilledButton(
            onPressed: () => Navigator.pop(context), child: Text(tr('Close'))),
      ],
    ),
  );
}

Future<void> _showQr(BuildContext context, String name, String link) =>
    showNxDialog<void>(
      context: context,
      builder: (context) => NxGlassDialog(
        maxWidth: 360,
        title: Text(name,
            style: NX.display(18),
            maxLines: 2,
            overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 300,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: QrImageView(
                  data: link, size: 260, backgroundColor: Colors.white),
            ),
            const SizedBox(height: 12),
            Text(tr('Scan it with NoXray or any v2ray app on another device.'),
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 12.5, color: NX.secondaryText)),
          ]),
        ),
        actions: [
          TextButton(
              onPressed: () =>
                  copyText(context, link, tr('Share link copied.')),
              child: Text(tr('Copy link'))),
          FilledButton(
              onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
        ],
      ),
    );

Rect _rectOf(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}
