import 'dart:io';

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../core/share_link.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'chains.dart';
import 'node_editor.dart';
import 'import_menu.dart';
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

class ServersPage extends StatefulWidget {
  const ServersPage({super.key});

  @override
  State<ServersPage> createState() => _ServersPageState();
}

class _ServersPageState extends State<ServersPage> {
  String _query = '';
  _Filter _filter = const _All();

  bool _matches(Node n) {
    final q = _query.trim().toLowerCase();
    return q.isEmpty || n.displayName.toLowerCase().contains(q) || n.address.toLowerCase().contains(q);
  }

  bool _shows(_Filter group) => switch (_filter) {
        _All() => true,
        _Manual() => group is _Manual,
        _Chains() => group is _Chains,
        _Sub(:final id) => group is _Sub && group.id == id,
      };

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final compact = isCompact(context);
    final store = state.store;
    final manual = state.nodesIn(null);
    final busy = state.testing.isNotEmpty;
    final shortcut = Platform.isMacOS ? '⇧⌘V' : (Platform.isWindows || Platform.isLinux ? 'Ctrl+Shift+V' : null);

    // The filter points at a subscription that was deleted.
    final filter = _filter;
    if (filter is _Sub && store.subscription(filter.id) == null) _filter = const _All();

    final chips = <(_Filter, String)>[
      (const _All(), tr('All {0}', [store.nodes.length])),
      for (final sub in store.subscriptions) (_Sub(sub.id), '${_subName(sub)} ${state.nodesIn(sub.id).length}'),
      if (manual.isNotEmpty) (const _Manual(), tr('Manual {0}', [manual.length])),
      if (store.chains.isNotEmpty) (const _Chains(), tr('Chains {0}', [store.chains.length])),
    ];

    final groups = <Widget>[
      for (final sub in store.subscriptions)
        if (_shows(_Sub(sub.id)))
          _SubscriptionGroup(subscription: sub, nodes: state.nodesIn(sub.id).where(_matches).toList()),
      if (_shows(const _Manual())) _ManualGroup(nodes: manual.where(_matches).toList()),
      if (store.chains.isNotEmpty && _shows(const _Chains())) _ChainGroup(query: _query),
    ];

    final search = SizedBox(
      height: 38,
      child: TextField(
        focusNode: serverSearchFocus,
        onChanged: (v) => setState(() => _query = v),
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: tr('Search servers'),
          prefixIcon: const Icon(Icons.search_rounded, size: 17, color: NX.tertiaryText),
          prefixIconConstraints: const BoxConstraints(minWidth: 38),
          fillColor: NX.glass ? const Color(0x5A10171A) : NX.sidebar,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(NX.glass ? 20 : 9),
              borderSide: BorderSide(color: NX.glass ? const Color(0x1EFFFFFF) : NX.control)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(NX.glass ? 20 : 9),
              borderSide: BorderSide(color: NX.glass ? NX.blueText.withValues(alpha: 0.75) : NX.accent)),
        ),
      ),
    );

    return PageBody(slivers: groups, children: [
      PageHeader(
        title: tr('Servers'),
        subtitle: [
          store.nodes.length == 1 ? tr('1 server') : tr('{0} servers', [store.nodes.length]),
          store.subscriptions.length == 1
              ? tr('1 subscription')
              : tr('{0} subscriptions', [store.subscriptions.length]),
          store.chains.length == 1 ? tr('1 chain') : tr('{0} chains', [store.chains.length]),
        ].join(' · '),
        actions: [
          Builder(
            builder: (context) => _HeaderButton(
              onPressed: () => showImportMenu(context, _rectOf(context)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(tr('Import')),
                if (shortcut != null) ...[
                  const SizedBox(width: 6),
                  Text(shortcut, textDirection: TextDirection.ltr, style: const TextStyle(color: NX.tertiaryText)),
                ],
              ]),
            ),
          ),
          _HeaderButton(onPressed: store.nodes.isEmpty || busy ? null : state.testAll, child: Text(tr('Test all'))),
        ],
        primary: NX.glass
            ? FilledButton(
                onPressed: store.nodes.isEmpty || busy ? null : () => state.useFastest(),
                child: Text(tr('Use fastest')),
              )
            : SizedBox(
                height: 38,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                  ),
                  onPressed: store.nodes.isEmpty || busy ? null : () => state.useFastest(),
                  child: Text(tr('Use fastest')),
                ),
              ),
      ),
      if (compact) ...[
        search,
        const SizedBox(height: 10),
        _Chips(chips: chips, selected: _filter, onSelect: (f) => setState(() => _filter = f)),
      ] else
        Row(children: [
          Expanded(child: _Chips(chips: chips, selected: _filter, onSelect: (f) => setState(() => _filter = f))),
          const SizedBox(width: 12),
          SizedBox(width: 280, child: search),
        ]),
      const SizedBox(height: 20),
    ]);
  }
}

String _subName(ProxySubscription sub) =>
    sub.name.isEmpty ? (Uri.tryParse(sub.url)?.host ?? tr('Subscription')) : sub.name;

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
            shape: NX.glass ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
          onPressed: onPressed,
          child: child,
        ),
      );
}

class _Chips extends StatelessWidget {
  const _Chips({required this.chips, required this.selected, required this.onSelect});
  final List<(_Filter, String)> chips;
  final _Filter selected;
  final ValueChanged<_Filter> onSelect;

  bool _same(_Filter a, _Filter b) => switch ((a, b)) {
        (_Sub(id: final x), _Sub(id: final y)) => x == y,
        _ => a.runtimeType == b.runtimeType,
      };

  @override
  Widget build(BuildContext context) => Wrap(spacing: 6, runSpacing: 6, children: [
        for (final (filter, label) in chips)
          Builder(builder: (context) {
            final on = _same(filter, selected);
            return SizedBox(
              height: 34,
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: on
                      ? (NX.glass ? const Color(0x3835B3D6) : NX.selectedFill)
                      : (NX.glass ? NX.chromeFill : Colors.transparent),
                  foregroundColor: on ? NX.selectedText : NX.secondaryText,
                  side: BorderSide(
                    color: on
                        ? (NX.glass ? const Color(0x557EDEF8) : const Color(0xFF496976))
                        : (NX.glass ? const Color(0x1AFFFFFF) : NX.control),
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  shape: const StadiumBorder(),
                  textStyle: TextStyle(
                      fontFamily: NX.font, fontFamilyFallback: NX.fontFallback, fontSize: 13, fontWeight: FontWeight.w600),
                ),
                onPressed: () => onSelect(filter),
                child: Text(label),
              ),
            );
          }),
      ]);
}

/// A rounded card: a header, then rows separated by hairlines. A sliver: only the rows on screen are
/// built, so a 1000-server subscription costs no more to show or update than a short one.
class _GroupCard extends StatelessWidget {
  const _GroupCard({required this.header, required this.count, required this.row, this.empty, this.onReorder});
  final Widget header;
  final int count;
  final IndexedWidgetBuilder row;
  final String? empty;

  /// Rows can be dragged into a new order (press and hold, then drag) when set.
  final ReorderCallback? onReorder;

  @override
  Widget build(BuildContext context) {
    final empty = this.empty;
    final divider = BoxDecoration(border: Border(top: BorderSide(color: NX.glass ? const Color(0x12FFFFFF) : NX.line)));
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
                  onReorder: onReorder,
                  proxyDecorator: (child, _, __) => Material(color: Colors.transparent, child: child),
                  itemBuilder: (context, i) => ReorderableDelayedDragStartListener(
                    key: ValueKey(i),
                    index: i,
                    child: DecoratedBox(decoration: divider, child: row(context, i)),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: count,
                  itemBuilder: (context, i) => DecoratedBox(decoration: divider, child: row(context, i)),
                ),
              if (count == 0 && empty != null)
                SliverToBoxAdapter(
                  child: Container(
                    decoration: divider,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                    child: Text(empty, style: const TextStyle(fontSize: 13, color: NX.tertiaryText)),
                  ),
                ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Group header: title and details on the left; the group's buttons on the right.
class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, required this.meta, required this.buttons, this.metaColor, this.usage});
  final String title;
  final String meta;
  final Color? metaColor;
  final Widget? usage;
  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 12, 14),
        child: Row(children: [
          Expanded(
            child: Wrap(spacing: 20, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(meta, style: TextStyle(fontSize: 12, color: metaColor ?? NX.secondaryText)),
              ]),
              if (usage != null) SizedBox(width: 240, child: usage),
            ]),
          ),
          const SizedBox(width: 12),
          ...buttons,
        ]),
      );
}

/// The server search field, so ⌘F (Ctrl+F) can focus it from anywhere.
final serverSearchFocus = FocusNode();

/// Test delay · test delay 5 times · use fastest · sort by delay (icon buttons) for a list of servers.
List<Widget> _speedButtons(AppState state, List<Node> nodes, {required VoidCallback onSort}) {
  final busy = nodes.any((n) => state.testing.contains(n.id));
  final enabled = nodes.isNotEmpty && !busy;
  return [
    IconButton(
      tooltip: tr('Test delay'),
      onPressed: enabled ? () => state.testLatency(nodes.map((n) => Target.node(n.id)).toList()) : null,
      icon: const Icon(Icons.speed_rounded, size: 18),
    ),
    IconButton(
      tooltip: tr('Test delay 5 times'),
      onPressed: enabled ? () => state.testLatency(nodes.map((n) => Target.node(n.id)).toList(), rounds: 5) : null,
      icon: const Icon(Icons.repeat_rounded, size: 18),
    ),
    IconButton(
      tooltip: tr('Use fastest'),
      onPressed: enabled ? () => state.useFastest(nodes) : null,
      icon: const Icon(Icons.bolt_rounded, size: 18),
    ),
    IconButton(
      tooltip: tr('Sort by delay'),
      onPressed: enabled ? onSort : null,
      icon: const Icon(Icons.sort_rounded, size: 18),
    ),
    const SizedBox(width: 6),
  ];
}

Widget _groupAction(String label, VoidCallback? onPressed, {bool busy = false}) => SizedBox(
      height: 32,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          shape: NX.glass ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          textStyle: TextStyle(fontFamily: NX.font, fontFamilyFallback: NX.fontFallback, fontSize: 13),
        ),
        onPressed: busy ? null : onPressed,
        child: busy
            ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.6))
            : Text(label),
      ),
    );

class _SubscriptionGroup extends StatelessWidget {
  const _SubscriptionGroup({required this.subscription, required this.nodes});
  final ProxySubscription subscription;
  final List<Node> nodes;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final sub = subscription;
    final refreshing = state.refreshing.contains(sub.id);
    final failed = sub.lastError != null;
    final meta = [
      tr('Subscription'),
      if (failed)
        tr('update failed')
      else if (sub.lastUpdated != null)
        tr('updated {0}', [Format.relative(sub.lastUpdated!)])
      else
        tr('not updated yet'),
      if (sub.autoUpdateHours > 0) tr('every {0} h', [sub.autoUpdateHours]),
    ].join(' · ');
    final used = sub.usedBytes;
    final total = sub.totalBytes;
    Widget? usage;
    if (used != null && total != null && total > 0) {
      final fraction = (used / total).clamp(0.0, 1.0).toDouble();
      final left = sub.expiresAt == null ? '' : ' · ${_daysLeft(sub.expiresAt!)}';
      usage = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(NX.glass ? 999 : 3),
          child: LinearProgressIndicator(
            value: fraction,
            minHeight: 6,
            backgroundColor: NX.glass ? const Color(0x1AFFFFFF) : NX.control,
            color: fraction > 0.9 ? NX.directData : NX.accent,
          ),
        ),
        const SizedBox(height: 6),
        Text('${tr('{0} of {1} GB', [_gb(used), _gb(total)])}$left',
            style:
                const TextStyle(fontSize: 12, color: NX.secondaryText, fontFeatures: [FontFeature.tabularFigures()])),
      ]);
    } else if (sub.expiresAt != null) {
      usage = Text(_daysLeft(sub.expiresAt!), style: const TextStyle(fontSize: 12, color: NX.secondaryText));
    }
    return _GroupCard(
      header: _GroupHeader(
        title: _subName(sub),
        meta: meta,
        metaColor: failed ? NX.alert : null,
        usage: usage,
        buttons: [
          ..._speedButtons(state, nodes, onSort: () => state.sortByLatency(sub.id)),
          _groupAction(tr('Update'), () => state.refreshSubscription(sub.id), busy: refreshing),
        ],
      ),
      count: nodes.length,
      row: (context, i) => NodeRow(node: nodes[i]),
      // Not while a search hides some of them.
      onReorder: nodes.length == state.nodesIn(sub.id).length ? (a, b) => state.moveNode(sub.id, a, b) : null,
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
    final state = AppScope.of(context);
    final count = state.nodesIn(null).length;
    return _GroupCard(
      header: _GroupHeader(
        title: tr('Manual'),
        meta: count == 1 ? tr('Added by hand · 1 server') : tr('Added by hand · {0} servers', [count]),
        buttons: [
          if (count > 0) ..._speedButtons(state, nodes, onSort: () => state.sortByLatency(null)),
          _groupAction(tr('Add server'), () => showNodeEditor(context, Node())),
        ],
      ),
      count: nodes.length,
      row: (context, i) => NodeRow(node: nodes[i]),
      onReorder: nodes.length == count ? (a, b) => state.moveNode(null, a, b) : null,
      empty: tr('Servers you add by hand or import from a link appear here.'),
    );
  }
}

class _ChainGroup extends StatelessWidget {
  const _ChainGroup({required this.query});
  final String query;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final q = query.trim().toLowerCase();
    final chains = state.store.chains.where((c) => q.isEmpty || c.name.toLowerCase().contains(q)).toList();
    final busy = chains.any((c) => state.testing.contains(c.id));
    return _GroupCard(
      header: _GroupHeader(
        title: tr('Chains'),
        meta: tr('Chains and groups · {0}', [state.store.chains.length]),
        buttons: [
          IconButton(
            tooltip: tr('Test delay'),
            onPressed:
                chains.isEmpty || busy ? null : () => state.testLatency(chains.map((c) => Target.chain(c.id)).toList()),
            icon: const Icon(Icons.speed_rounded, size: 18),
          ),
          const SizedBox(width: 6),
          _groupAction(
              tr('New group'),
              state.store.nodes.length < 2
                  ? null
                  : () => showChainEditor(context, ProxyChain()..strategy = ProxyChain.strategies.first)),
          const SizedBox(width: 6),
          _groupAction(
              tr('New chain'), state.store.nodes.length < 2 ? null : () => showChainEditor(context, ProxyChain())),
        ],
      ),
      count: chains.length,
      row: (context, i) => ChainRow(chain: chains[i]),
    );
  }
}

/// The flag emoji in the name (two regional indicator letters), or null. Windows' emoji font has
/// no flags, so there it's the country code ("DE") instead.
String? _flag(String name) {
  final runes = name.runes.toList();
  for (var i = 0; i + 1 < runes.length; i++) {
    final a = runes[i] - 0x1F1E6;
    final b = runes[i + 1] - 0x1F1E6;
    if (a >= 0 && a < 26 && b >= 0 && b < 26) {
      return Platform.isWindows
          ? String.fromCharCodes([0x41 + a, 0x41 + b])
          : String.fromCharCodes([runes[i], runes[i + 1]]);
    }
  }
  return null;
}

/// The name without flag emoji (the flag has its own column).
String _plainName(String name) {
  final runes = name.runes.where((r) => r < 0x1F1E6 || r > 0x1F1FF);
  final text = String.fromCharCodes(runes).trim();
  return text.isEmpty ? name : text;
}

class NodeRow extends StatelessWidget {
  const NodeRow({super.key, required this.node});
  final Node node;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final target = Target.node(node.id);
    final selected = state.store.selected == target;
    // Made when it's used, not on every rebuild of every row.
    final shareable = ProxyLink.canExport(node);
    final unsupported = node.unsupportedReason;
    return _Row(
      selected: selected,
      onSelect: () => state.select(target),
      onConnect: () => state.selectAndConnect(target),
      menu: (context) => _nodeMenu(context, state, node, ProxyLink.export(node)),
      leading: SizedBox(
        width: 28,
        child: Text(_flag(node.name) ?? '',
            style: Platform.isWindows
                ? const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: NX.secondaryText)
                : const TextStyle(fontSize: 18)),
      ),
      title: _plainName(node.displayName),
      detail: unsupported ?? node.summary,
      detailColor: unsupported == null ? null : NX.alert,
      tags: [
        if (selected) const _InUse(),
        if (node.tls.allowInsecure && node.tls.pinnedPeerCertSha256.isEmpty)
          Tag(tr('Needs cert pin'), background: NX.orangeTint, foreground: NX.orangeText),
      ],
      latency: LatencyBadge(result: state.latencies[node.id], testing: state.testing.contains(node.id)),
      qr: shareable ? () => _showQr(context, node.displayName, ProxyLink.export(node)!) : null,
    );
  }

  static List<NxMenuEntry<VoidCallback>> _nodeMenu(BuildContext context, AppState state, Node node, String? link) => [
        NxMenuAction(
            value: () => state.selectAndConnect(Target.node(node.id)),
            icon: Icons.power_settings_new_rounded,
            label: tr('Connect')),
        NxMenuAction(
            value: () => state.testLatency([Target.node(node.id)]), icon: Icons.speed_rounded, label: tr('Test delay')),
        NxMenuAction(
            value: () => state.testLatency([Target.node(node.id)], rounds: 5),
            icon: Icons.repeat_rounded,
            label: tr('Test delay 5 times')),
        const NxMenuDivider(),
        NxMenuAction(
            value: () => showNodeEditor(context, node.copy()), icon: Icons.edit_outlined, label: tr('Edit…')),
        NxMenuAction(value: () => state.duplicate(node), icon: Icons.copy_all_outlined, label: tr('Duplicate')),
        if (link != null)
          NxMenuAction(
              value: () => copyText(context, link, tr('Share link copied.')),
              icon: Icons.link_rounded,
              label: tr('Copy share link')),
        const NxMenuDivider(),
        NxMenuAction(
          value: () async {
            if (await confirm(context,
                title: tr('Delete “{0}”?', [node.displayName]), message: tr("This can't be undone."))) {
              state.deleteNodes({node.id});
            }
          },
          icon: Icons.delete_outline_rounded,
          label: tr('Delete'),
          destructive: true,
        ),
      ];
}

class ChainRow extends StatelessWidget {
  const ChainRow({super.key, required this.chain});
  final ProxyChain chain;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final target = Target.chain(chain.id);
    final selected = state.store.selected == target;
    return _Row(
      selected: selected,
      onSelect: () => state.select(target),
      onConnect: () => state.selectAndConnect(target),
      menu: (context) => [
        NxMenuAction(
            value: () => state.selectAndConnect(target), icon: Icons.power_settings_new_rounded, label: tr('Connect')),
        NxMenuAction(value: () => state.testLatency([target]), icon: Icons.speed_rounded, label: tr('Test delay')),
        const NxMenuDivider(),
        NxMenuAction(
            value: () => showChainEditor(context, chain.copy()), icon: Icons.edit_outlined, label: tr('Edit…')),
      ],
      leading: SizedBox(
          width: 28,
          child: Icon(chain.isGroup ? Icons.alt_route_rounded : Icons.link_rounded, size: 16, color: NX.secondaryText)),
      title: chain.title,
      detail: state.detailOf(target),
      tags: [if (selected) const _InUse()],
      latency: LatencyBadge(result: state.latencies[chain.id], testing: state.testing.contains(chain.id)),
    );
  }
}

class _InUse extends StatelessWidget {
  const _InUse();

  @override
  Widget build(BuildContext context) => Text(
        tr('In use'),
        style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: NX.blueText),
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
              border: Border.all(color: selected ? NX.radio : const Color(0xFF516066), width: 2),
            ),
            child: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? NX.radio : Colors.transparent,
                boxShadow: NX.glass && selected ? [BoxShadow(color: NX.radio.withValues(alpha: 0.45), blurRadius: 8)] : null,
              ),
            ),
          ),
        ),
      );
}

/// A server or chain row: radio, country, name and details, tags, delay, QR and more.
class _Row extends StatelessWidget {
  const _Row({
    required this.selected,
    required this.onSelect,
    required this.onConnect,
    required this.menu,
    required this.leading,
    required this.title,
    required this.detail,
    required this.latency,
    this.detailColor,
    this.tags = const [],
    this.qr,
  });

  final bool selected;
  final VoidCallback onSelect;
  final VoidCallback onConnect;
  final List<NxMenuEntry<VoidCallback>> Function(BuildContext) menu;
  final Widget leading;
  final String title;
  final String detail;
  final Color? detailColor;
  final List<Widget> tags;
  final Widget latency;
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
  Widget build(BuildContext context) => Material(
        color: selected ? (NX.glass ? NX.accent.withValues(alpha: 0.14) : NX.selectedRow) : Colors.transparent,
        child: InkWell(
          onTap: onSelect,
          onDoubleTap: onConnect,
          onLongPress: () {
            final box = context.findRenderObject() as RenderBox;
            _openMenu(context, box.localToGlobal(box.size.center(Offset.zero)));
          },
          onSecondaryTapUp: (details) => _openMenu(context, details.globalPosition),
          child: Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 10, 10),
            child: Row(children: [
              _Radio(selected: selected, onTap: onSelect),
              const SizedBox(width: 14),
              leading,
              const SizedBox(width: 6),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textDirection: detailColor == null ? TextDirection.ltr : null,
                      style: TextStyle(fontSize: 12, color: detailColor ?? NX.tertiaryText)),
                ]),
              ),
              for (final tag in tags) Padding(padding: const EdgeInsetsDirectional.only(start: 14), child: tag),
              const SizedBox(width: 14),
              latency,
              const SizedBox(width: 6),
              if (qr != null)
                IconButton(
                    tooltip: tr('Share as QR code'), onPressed: qr, icon: const Icon(Icons.qr_code_2_rounded, size: 17))
              else
                const SizedBox(width: 40),
              Builder(
                builder: (context) => IconButton(
                  tooltip: tr('More'),
                  icon: const Icon(Icons.more_horiz_rounded, size: 18),
                  onPressed: () {
                    final box = context.findRenderObject() as RenderBox;
                    _openMenu(context, box.localToGlobal(box.size.bottomCenter(Offset.zero)));
                  },
                ),
              ),
            ]),
          ),
        ),
      );
}

Future<void> _showQr(BuildContext context, String name, String link) => showNxDialog<void>(
      context: context,
      builder: (context) => NxGlassDialog(
        maxWidth: 360,
        title: Text(name, style: NX.display(18), maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 300,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
              child: QrImageView(data: link, size: 260, backgroundColor: Colors.white),
            ),
            const SizedBox(height: 12),
            Text(tr('Scan it with NoXray or any v2ray app on another device.'),
                textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, color: NX.secondaryText)),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => copyText(context, link, tr('Share link copied.')), child: Text(tr('Copy link'))),
          FilledButton(onPressed: () => Navigator.pop(context), child: Text(tr('Done'))),
        ],
      ),
    );

Rect _rectOf(BuildContext context) {
  final box = context.findRenderObject()! as RenderBox;
  return box.localToGlobal(Offset.zero) & box.size;
}
