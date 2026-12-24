// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/access_log.dart';
import '../core/models.dart';
import '../l10n/l10n.dart';
import '../platform/system.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

/// Connections Xray made, newest first, with one-click rules for each site.
class ConnectionsPage extends StatefulWidget {
  const ConnectionsPage({super.key});

  @override
  State<ConnectionsPage> createState() => _ConnectionsPageState();
}

class _ConnectionsPageState extends State<ConnectionsPage> {
  String _query = '';
  int _cachedVersion = -1;
  String _cachedQuery = '';
  List<ConnectionEntry> _cachedRows = const [];

  static String _clock(DateTime t) =>
      [t.hour, t.minute, t.second].map((v) => v.toString().padLeft(2, '0')).join(':');

  Future<void> _rule(BuildContext context, ConnectionEntry entry, Rect anchor) async {
    final state = AppScope.read(context);
    final picked = await showNxMenu<RuleOutbound>(context: context, anchor: anchor, items: [
      NxMenuAction(value: RuleOutbound.direct, icon: Icons.call_made_rounded, label: tr('Always direct')),
      NxMenuAction(value: RuleOutbound.proxy, icon: Icons.shield_outlined, label: tr('Always through the proxy')),
      NxMenuAction(value: RuleOutbound.block, icon: Icons.block_rounded, label: tr('Always block'), destructive: true),
    ]);
    if (picked != null) state.addQuickRule(entry.host, picked);
  }

  List<ConnectionEntry> _rowsFor(AppState state, int version) {
    final q = _query.trim().toLowerCase();
    if (_cachedVersion == version && _cachedQuery == q) return _cachedRows;
    _cachedVersion = version;
    _cachedQuery = q;
    if (q.isEmpty) {
      _cachedRows = state.connections.reversed.toList(growable: false);
    } else {
      _cachedRows = [
        for (var i = state.connections.length - 1; i >= 0; i--)
          if (_matches(state, state.connections[i], q)) state.connections[i],
      ];
    }
    return _cachedRows;
  }

  bool _matches(AppState state, ConnectionEntry c, String q) =>
      c.host.toLowerCase().contains(q) ||
      (c.rawIp?.toLowerCase().contains(q) ?? false) ||
      (c.app?.toLowerCase().contains(q) ?? false) ||
      state.routeOf(c.outbound).toLowerCase().contains(q);

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.routing, AppAspect.status, AppAspect.servers});
    return ValueListenableBuilder<int>(
      valueListenable: state.connectionsVersion,
      builder: (context, version, _) {
        final rows = _rowsFor(state, version);
        final cardDecoration = NxCard.decoration(context);
        final divider = BoxDecoration(
          border: Border(top: BorderSide(color: NX.glass ? const Color(0x12FFFFFF) : NX.line)),
        );
        return PageBody(
          slivers: [
            if (!isDesktop)
              SliverToBoxAdapter(
                child: Text(
                  tr('The connection list is on the desktop app only.'),
                  style: const TextStyle(color: NX.tertiaryText),
                ),
              )
            else if (rows.isEmpty)
              SliverToBoxAdapter(
                child: Text(
                  state.isConnected ? tr('No connections yet.') : tr('Connect to see connections.'),
                  style: const TextStyle(color: NX.tertiaryText),
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 16),
                sliver: DecoratedSliver(
                  decoration: cardDecoration,
                  sliver: SliverClipRRect(
                    borderRadius: BorderRadius.circular(NX.cardRadius),
                    clipOverlap: ClipOverlapBehavior.none,
                    sliver: SliverPadding(
                      padding: cardDecoration.padding,
                      sliver: SliverList.builder(
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                          final entry = rows[i];
                          return DecoratedBox(
                            decoration: i == 0 ? const BoxDecoration() : divider,
                            child: ConnectionRow(
                              key: ObjectKey(entry),
                              entry: entry,
                              clockText: _clock(entry.time),
                              routeLabel: state.routeOf(entry.outbound),
                              onTap: (anchor) => _rule(context, entry, anchor),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ),
              ),
          ],
          children: [
            PageHeader(
              title: tr('Connections'),
              subtitle: tr('Sites opened through NoXray, newest first'),
              actions: [
                OutlinedButton(
                  onPressed: state.connections.isEmpty ? null : state.clearConnections,
                  child: Text(tr('Clear')),
                ),
              ],
            ),
            if (state.store.routing.mode != RoutingMode.rule)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(tr('Quick rules work in Rules mode (Routing).'),
                    style: const TextStyle(color: NX.orangeText, fontSize: 13)),
              ),
            TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(hintText: tr('Search'), prefixIcon: const Icon(Icons.search_rounded, size: 18)),
            ),
            const SizedBox(height: 12),
          ],
        );
      },
    );
  }
}

/// One row in the lazy Connections list.
class ConnectionRow extends StatelessWidget {
  const ConnectionRow({
    super.key,
    required this.entry,
    required this.clockText,
    required this.routeLabel,
    required this.onTap,
  });

  final ConnectionEntry entry;
  final String clockText;
  final String routeLabel;
  final ValueChanged<Rect> onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            final box = context.findRenderObject()! as RenderBox;
            onTap(box.localToGlobal(Offset.zero) & box.size);
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(children: [
              SizedBox(
                width: 64,
                child: Text(
                  clockText,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 12, color: NX.tertiaryText, fontFeatures: NX.tabular),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${entry.host}:${entry.port}${entry.network == 'udp' ? ' · UDP' : ''}',
                      textDirection: TextDirection.ltr,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13),
                    ),
                    if (entry.app != null || entry.rawIp != null)
                      Text(
                        [
                          if (entry.app != null) entry.app!,
                          if (entry.rawIp != null) entry.rawIp!,
                        ].join(' · '),
                        textDirection: TextDirection.ltr,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11, color: NX.tertiaryText),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Tag(
                routeLabel,
                background: entry.outbound == 'block' ? NX.raised : NX.blueTint,
                foreground: entry.outbound == 'block' ? NX.alert : NX.blueTintText,
              ),
              const SizedBox(width: 4),
              const Icon(Icons.more_horiz_rounded, size: 16, color: NX.tertiaryText),
            ]),
          ),
        ),
      );
}
