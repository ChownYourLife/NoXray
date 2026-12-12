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

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.routing, AppAspect.status, AppAspect.servers});
    return ValueListenableBuilder<int>(
      valueListenable: state.connectionsVersion,
      builder: (context, _, __) {
        final q = _query.trim().toLowerCase();
        final rows = state.connections.reversed.where((c) {
          if (q.isEmpty) return true;
          return c.host.toLowerCase().contains(q) ||
              (c.rawIp?.toLowerCase().contains(q) ?? false) ||
              (c.app?.toLowerCase().contains(q) ?? false) ||
              state.routeOf(c.outbound).toLowerCase().contains(q);
        }).toList();
        return PageBody(children: [
          PageHeader(
            title: tr('Connections'),
            subtitle: tr('Sites opened through NoXray, newest first'),
            actions: [
              OutlinedButton(
                  onPressed: state.connections.isEmpty ? null : state.clearConnections, child: Text(tr('Clear'))),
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
          if (!isDesktop)
            Text(tr('The connection list is on the desktop app only.'), style: const TextStyle(color: NX.tertiaryText))
          else if (rows.isEmpty)
            Text(state.isConnected ? tr('No connections yet.') : tr('Connect to see connections.'),
                style: const TextStyle(color: NX.tertiaryText))
          else
            NxCard(
              padding: EdgeInsets.zero,
              child: Column(children: [
                for (final entry in rows.take(300))
                  Builder(
                    builder: (context) => InkWell(
                      onTap: () {
                        final box = context.findRenderObject()! as RenderBox;
                        _rule(context, entry, box.localToGlobal(Offset.zero) & box.size);
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                        child: Row(children: [
                          SizedBox(
                            width: 64,
                            child: Text(_clock(entry.time),
                                style: const TextStyle(fontSize: 12, color: NX.tertiaryText, fontFeatures: NX.tabular)),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${entry.host}:${entry.port}${entry.network == 'udp' ? ' · UDP' : ''}',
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
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 11, color: NX.tertiaryText),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Tag(
                            state.routeOf(entry.outbound),
                            background: entry.outbound == 'block' ? NX.raised : NX.blueTint,
                            foreground: entry.outbound == 'block' ? NX.alert : NX.blueTintText,
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.more_horiz_rounded, size: 16, color: NX.tertiaryText),
                        ]),
                      ),
                    ),
                  ),
              ]),
            ),
        ]);
      },
    );
  }
}
