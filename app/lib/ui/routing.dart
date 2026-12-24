import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'vpn_apps.dart';
import 'widgets.dart';

class RoutingPage extends StatefulWidget {
  const RoutingPage({super.key});

  @override
  State<RoutingPage> createState() => _RoutingPageState();
}

/// Which flow tile filters the rule list: all, proxy, direct, block or off (disabled).
String _bucket(RoutingRule rule) => !rule.enabled
    ? 'off'
    : switch (rule.outbound.kind) {
        RuleOutboundKind.direct => 'direct',
        RuleOutboundKind.block => 'block',
        _ => 'proxy',
      };

class _RoutingPageState extends State<RoutingPage> {
  String _filter = 'all';
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.routing, AppAspect.servers, AppAspect.latencies});
    final compact = isCompact(context);
    final routing = state.store.routing;
    final rules = routing.rules;
    final counts = <String, int>{'proxy': 0, 'direct': 0, 'block': 0, 'off': 0};
    for (final r in rules) {
      counts.update(_bucket(r), (n) => n + 1);
    }
    if (_filter == 'off' && counts['off'] == 0) _filter = 'all';
    final query = _query.trim().toLowerCase();
    final filtered = _filter != 'all' || query.isNotEmpty;
    final shown = [
      for (final (index, rule) in rules.indexed)
        if ((_filter == 'all' || _bucket(rule) == _filter) &&
            (query.isEmpty ||
                [
                  rule.name,
                  outboundLook(state, rule.outbound).$1,
                  rule.ports,
                  rule.network,
                  ...rule.domains,
                  ...rule.ips,
                  ...rule.protocols,
                  ...rule.processes
                ].join(' ').toLowerCase().contains(query)))
          (index, rule),
    ];
    void setFilter(String f) => setState(() => _filter = _filter == f ? 'all' : f);
    final search = SizedBox(
      height: 38,
      width: compact ? double.infinity : 260,
      child: TextField(
        onChanged: (v) => setState(() => _query = v),
        style: const TextStyle(fontSize: 14),
        decoration: InputDecoration(
          hintText: tr('Search rules, domains, IPs…'),
          prefixIcon: const Icon(Icons.search_rounded, size: 17, color: NX.tertiaryText),
          prefixIconConstraints: const BoxConstraints(minWidth: 38),
          fillColor: NX.glass ? const Color(0x5A0A1020) : NX.sidebar,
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
    final heading = Row(children: [
      Flexible(child: SectionLabel(tr('Your rules (first match wins)'))),
      const SizedBox(width: 8),
      Text('${shown.length} / ${rules.length}',
          style: const TextStyle(fontSize: 11, color: NX.tertiaryText, fontFeatures: NX.tabular)),
      if (counts['off']! > 0)
        TextButton(
          onPressed: () => setFilter('off'),
          child: Text(tr('{0} disabled', [counts['off']!]), style: const TextStyle(fontSize: 11.5)),
        ),
    ]);
    return PageBody(children: [
      PageHeader(
        title: tr('Routing'),
        subtitle: tr('What goes through the proxy, what goes direct'),
        primary: Builder(
          builder: (buttonContext) => FilledButton.icon(
            onPressed: () async {
              final box = buttonContext.findRenderObject() as RenderBox?;
              if (box == null || !box.hasSize) return;
              final make = await showNxMenu<_MakeRule>(
                context: buttonContext,
                anchor: box.localToGlobal(Offset.zero) & box.size,
                items: _templates(context, state),
                minWidth: 250,
              );
              final rule = await make?.call();
              if (rule != null && context.mounted) showRuleEditor(context, rule);
            },
            icon: const Icon(Icons.add_rounded, size: 16),
            label: Text(tr('Add rule')),
          ),
        ),
      ),
      NxCard(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(tr('Mode'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          SegmentedChoice<RoutingMode>(
            value: routing.mode,
            options: [for (final m in RoutingMode.values) (m, tr(m.title))],
            onChanged: state.setMode,
          ),
          const SizedBox(height: 6),
          SettingSwitch(
            title: tr('Bypass local network'),
            subtitle: tr('Your router, printers and other devices at home connect directly.'),
            value: routing.bypassLAN,
            onChanged: (v) => state.mutate((s) => s.routing.bypassLAN = v),
          ),
          SettingSwitch(
            title: tr('Bypass Iran'),
            subtitle: tr('Iranian sites and addresses go direct (Rules mode).'),
            value: routing.bypassIran,
            onChanged: (v) => state.mutate((s) => s.routing.bypassIran = v),
          ),
          SettingSwitch(
            title: tr('Block ads'),
            subtitle: tr('Uses geosite:category-ads-all from the geo files.'),
            value: routing.blockAds,
            onChanged: (v) => state.mutate((s) => s.routing.blockAds = v),
          ),
          SettingSwitch(
            title: tr('Block QUIC'),
            subtitle: tr('Browsers fall back from HTTP/3 to TCP, which is often faster through a proxy.'),
            value: routing.blockQUIC,
            onChanged: (v) => state.mutate((s) => s.routing.blockQUIC = v),
          ),
          SettingRow(
            title: tr('Domain strategy'),
            subtitle: tr('With IPIfNonMatch, a domain that matches no domain rule is checked against the IP rules too.'),
            trailing: NxDropdown<String>(
              width: 170,
              value: routing.domainStrategy,
              items: const [('AsIs', 'AsIs'), ('IPIfNonMatch', 'IPIfNonMatch'), ('IPOnDemand', 'IPOnDemand')],
              onChanged: (v) => state.mutate((s) => s.routing.domainStrategy = v),
            ),
          ),
        ]),
      ),
      if (state.supportsVpnApps) ...[const SizedBox(height: 18), const VpnAppsCard()],
      const SizedBox(height: 18),
      NxCard(child: _FlowMap(total: rules.length, counts: counts, selected: _filter, onSelect: setFilter)),
      const SizedBox(height: 18),
      if (compact) ...[heading, const SizedBox(height: 6), search] else
        Row(children: [Expanded(child: heading), search]),
      if (routing.mode != RoutingMode.rule) ...[
        const SizedBox(height: 6),
        Text(tr('Custom rules are paused in this mode.'), style: const TextStyle(fontSize: 12, color: NX.orangeText)),
      ],
      const SizedBox(height: 8),
      if (rules.isEmpty)
        NxCard(
          child: Text(tr('No rules yet. Add one to send sites through a specific server, keep them direct, or block them.'),
              style: const TextStyle(color: NX.secondaryText, fontSize: 13)),
        )
      else if (shown.isEmpty)
        NxCard(
          child: Row(children: [
            Expanded(
                child: Text(tr('No matching rules'), style: const TextStyle(color: NX.secondaryText, fontSize: 13))),
            TextButton(onPressed: () => setState(() => _filter = 'all'), child: Text(tr('Clear filter'))),
          ]),
        ),
      Opacity(
        opacity: routing.mode == RoutingMode.rule ? 1 : 0.55,
        child: Column(children: [
          for (final (index, rule) in shown) _RuleRow(rule: rule, index: index, count: rules.length, locked: filtered),
        ]),
      ),
    ]);
  }

  static List<NxMenuEntry<_MakeRule>> _templates(BuildContext context, AppState state) {
    NxMenuEntry<_MakeRule> item(String title, IconData icon, _MakeRule make) =>
        NxMenuAction(value: make, icon: icon, label: title);
    final firstNode = state.store.nodes.firstOrNull;
    return [
      item(tr('Empty rule'), Icons.add_circle_outline_rounded, () => _template(tr('New rule'), RuleOutbound.direct)),
      item(tr('Presets: games, AI, streaming…'), Icons.apps_rounded,
          () => showNxDialog<RoutingRule>(context: context, builder: (_) => const _PresetPicker())),
      const NxMenuDivider(),
      item(tr('Send domains through the proxy'), Icons.shield_outlined,
          () => _template(tr('Always proxy'), RuleOutbound.proxy, domains: ['example.com'])),
      item(tr('Send domains directly'), Icons.arrow_outward_rounded,
          () => _template(tr('Always direct'), RuleOutbound.direct, domains: ['example.com'])),
      item(tr('Block domains'), Icons.block_rounded,
          () => _template(tr('Block'), RuleOutbound.block, domains: ['example.com'])),
      const NxMenuDivider(),
      item(tr('Telegram through the proxy'), Icons.telegram,
          () => _template('Telegram', RuleOutbound.proxy, domains: ['geosite:telegram'], ips: ['geoip:telegram'])),
      item(tr('BitTorrent directly'), Icons.download_rounded,
          () => _template('BitTorrent', RuleOutbound.direct)..protocols = ['bittorrent']),
      if (firstNode != null)
        item(tr('Route sites through a specific server…'), Icons.dns_outlined,
            () => _template(tr('Via server'), RuleOutbound.node(firstNode.id), domains: ['example.com'])),
    ];
  }
}

/// Builds the rule an "Add rule" menu entry opens in the editor; null when the preset picker is cancelled.
typedef _MakeRule = FutureOr<RoutingRule?> Function();

RoutingRule _template(String name, RuleOutbound outbound,
        {List<String> domains = const [], List<String> ips = const []}) =>
    RoutingRule()
      ..name = name
      ..outbound = outbound
      ..domains = List.of(domains)
      ..ips = List.of(ips);

// Explicit domains instead of geosite:meta-ai: older/alternate geosite.dat builds lack the tag and omit auth/Muse hosts.
const _metaAiDomains = [
  'domain:meta.ai',
  'domain:ai.meta.com',
  'domain:aidemos.meta.com',
  'domain:llama.com',
  'domain:llama.meta.com',
  'domain:imagine.meta.com',
  'domain:auth.meta.com',
  'domain:accountscenter.meta.com',
  'domain:muse.ai',
  'domain:museai.com',
  'domain:metaaiusercontent.com',
  'domain:ecto1.ai',
  'domain:ecto1usercontent.com',
  'domain:hatch.club',
  'domain:metaaivm.com',
  'domain:meta-agents-apps.workers.dev',
  'domain:vibes.ai',
];

/// The same presets as the OpenWrt web UI (routeTemplates in openwrt/src/ui/routing.js), by heading.
List<(String, List<RoutingRule>)> _presets() {
  List<RoutingRule> sites(Map<String, String> names) => [
        for (final MapEntry(key: tag, value: name) in names.entries)
          _template(name, RuleOutbound.proxy,
              domains: ['geosite:$tag'], ips: [if (tag == 'telegram') 'geoip:telegram']), // the app dials bare IPs
      ];
  return [
    (
      tr('Common'),
      [
        _template(tr('Iranian sites and IPs'), RuleOutbound.direct,
            domains: ['domain:ir', 'domain:xn--mgba3a4f16a', 'geosite:category-ir'], ips: ['geoip:ir']),
        _template(tr('Ad networks'), RuleOutbound.block, domains: ['geosite:category-ads-all']),
        _template('QUIC (UDP 443)', RuleOutbound.block)
          ..network = 'udp'
          ..ports = '443',
        _template(tr('Game services'), RuleOutbound.proxy, domains: ['geosite:category-games']),
      ]
    ),
    (
      tr('Work & AI'),
      [
        ...sites(const {'openai': 'ChatGPT / OpenAI', 'anthropic': 'Claude', 'google-gemini': 'Gemini'}),
        _template('Meta AI / Muse', RuleOutbound.proxy, domains: _metaAiDomains),
        ...sites(const {
          'github': 'GitHub',
          'gitlab': 'GitLab',
          'docker': 'Docker',
          'notion': 'Notion',
          'slack': 'Slack',
          'zoom': 'Zoom',
        }),
      ]
    ),
    (
      tr('Gaming'),
      sites(const {'steam': 'Steam', 'epicgames': 'Epic Games', 'xbox': 'Xbox', 'playstation': 'PlayStation'})
    ),
    (
      tr('Streaming'),
      sites(const {
        'youtube': 'YouTube',
        'netflix': 'Netflix',
        'spotify': 'Spotify',
        'twitch': 'Twitch',
        'disney': 'Disney Plus',
        'hbo': 'HBO',
      })
    ),
    (
      tr('Social & chat'),
      sites(const {
        'telegram': 'Telegram',
        'whatsapp': 'WhatsApp',
        'instagram': 'Instagram',
        'discord': 'Discord',
        'twitter': 'X / Twitter',
        'signal': 'Signal',
        'reddit': 'Reddit',
        'tiktok': 'TikTok',
        'facebook': 'Facebook',
        'linkedin': 'LinkedIn',
      })
    ),
    (
      tr('Services'),
      sites(const {
        'google': 'Google',
        'google-play': 'Google Play',
        'apple': 'Apple',
        'microsoft': 'Microsoft',
        'amazon': 'Amazon',
        'cloudflare': 'Cloudflare',
        'dropbox': 'Dropbox',
        'adobe': 'Adobe',
        'speedtest': 'Speedtest',
      })
    ),
  ];
}

class _PresetPicker extends StatelessWidget {
  const _PresetPicker();

  @override
  Widget build(BuildContext context) => NxGlassDialog(
        maxWidth: 600,
        title: Text(tr('Presets'), style: NX.display(19)),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Pick one, then choose where its traffic goes.'),
                  style: const TextStyle(fontSize: 13, color: NX.secondaryText)),
              for (final (heading, rules) in _presets()) ...[
                const SizedBox(height: 14),
                SectionLabel(heading),
                const SizedBox(height: 6),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final rule in rules)
                    ActionChip(label: Text(rule.name), onPressed: () => Navigator.pop(context, rule)),
                ]),
              ],
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel')))],
      );
}

/// "All rules" tile wired to the Proxy, Direct and Block tiles, as in the OpenWrt web UI. Tapping a tile filters the list.
class _FlowMap extends StatelessWidget {
  const _FlowMap({required this.total, required this.counts, required this.selected, required this.onSelect});
  final int total;
  final Map<String, int> counts;
  final String selected;
  final ValueChanged<String> onSelect;

  static final _tiles = [
    ('proxy', Icons.shield_outlined, 'Proxy', NX.blueTintText, NX.blueTint),
    ('direct', Icons.arrow_outward_rounded, 'Direct', NX.orangeText, NX.orangeTint),
    ('block', Icons.block_rounded, 'Block', NX.redTintText, NX.redTint),
  ];

  Widget _tile(String key, IconData icon, String label, int count, Color color, Color tint) {
    final on = selected == key;
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? tint : Colors.transparent,
        borderRadius: BorderRadius.circular(NX.glass ? 14 : 9),
        child: InkWell(
          borderRadius: BorderRadius.circular(NX.glass ? 14 : 9),
          onTap: () => onSelect(key),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(NX.glass ? 14 : 9),
              border: Border.all(color: color.withValues(alpha: on ? 0.6 : 0.25)),
            ),
            child: Row(children: [
              Icon(icon, size: 17, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(label,
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: color)),
              ),
              Text('$count',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: color, fontFeatures: NX.tabular)),
            ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => IntrinsicHeight(
        child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            flex: 2,
            child: _tile('all', Icons.alt_route_rounded, tr('All rules'), total, NX.neutralTintText, NX.raised),
          ),
          SizedBox(
            width: 44,
            child: CustomPaint(
              painter: _WiresPainter(
                [for (final t in _tiles) t.$4],
                rtl: Directionality.of(context) == TextDirection.rtl,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Column(children: [
              for (final (i, (key, icon, label, color, tint)) in _tiles.indexed) ...[
                if (i > 0) const SizedBox(height: 6),
                _tile(key, icon, tr(label), counts[key]!, color, tint),
              ],
            ]),
          ),
        ]),
      );
}

/// One curve from the middle of the start edge to the middle of each of the three stacked tiles.
class _WiresPainter extends CustomPainter {
  const _WiresPainter(this.colors, {required this.rtl});
  final List<Color> colors;
  final bool rtl;

  @override
  void paint(Canvas canvas, Size size) {
    if (rtl) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
    final w = size.width, mid = size.height / 2;
    for (final (i, color) in colors.indexed) {
      final y = size.height * (2 * i + 1) / (2 * colors.length);
      canvas.drawPath(
        Path()
          ..moveTo(0, mid)
          ..cubicTo(w * 0.55, mid, w * 0.45, y, w, y),
        Paint()
          ..color = color.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
    }
  }

  @override
  bool shouldRepaint(_WiresPainter old) => old.rtl != rtl;
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.rule, required this.index, required this.count, this.locked = false});
  final RoutingRule rule;
  final int index;
  final int count;

  /// A filter hides some rules, so moving one would jump over rules the user can't see.
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.routing, AppAspect.servers, AppAspect.latencies});
    final (label, color, tint) = outboundLook(state, rule.outbound);
    final ms = rule.outbound.id == null ? null : state.latencies[rule.outbound.id]?.milliseconds;
    String first(List<String> list) => list.length > 1 ? '${list.first} +${list.length - 1}' : list.first;
    final conditions = <(IconData, String)>[
      if (rule.domains.isNotEmpty) (Icons.public_rounded, first(rule.domains)),
      if (rule.ips.isNotEmpty) (Icons.tag_rounded, first(rule.ips)),
      if (rule.ports.trim().isNotEmpty || rule.network.trim().isNotEmpty)
        (
          Icons.settings_ethernet_rounded,
          [rule.network.trim().toUpperCase(), rule.ports.trim()].where((s) => s.isNotEmpty).join(' ')
        ),
      if (rule.protocols.isNotEmpty) (Icons.list_rounded, rule.protocols.join(', ')),
      if (rule.processes.isNotEmpty) (Icons.apps_rounded, first(rule.processes)),
    ];
    Widget chip(IconData icon, String text) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(color: NX.raised, borderRadius: BorderRadius.circular(NX.glass ? 20 : 5)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 12, color: NX.tertiaryText),
            const SizedBox(width: 4),
            Flexible(
              child: Text(text,
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: NX.secondaryText)),
            ),
          ]),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: NX.glass ? const Color(0x9E161F33) : NX.card,
        borderRadius: BorderRadius.circular(NX.glass ? 14 : 10),
        child: InkWell(
          borderRadius: BorderRadius.circular(NX.glass ? 14 : 10),
          onTap: () => showRuleEditor(context, rule.copy()),
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 7, 6, 7),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(NX.glass ? 14 : 10),
              border: Border.all(color: NX.glass ? const Color(0x18FFFFFF) : NX.line),
            ),
            child: Row(children: [
              Text((index + 1).toString().padLeft(2, '0'),
                  style: const TextStyle(fontSize: 11, color: NX.tertiaryText, fontFeatures: NX.tabular)),
              Transform.scale(
                scale: 0.88,
                child: nxSwitch(
                  value: rule.enabled,
                  onChanged: (v) => state.mutate((_) => rule.enabled = v),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(rule.name.isEmpty ? tr('Untitled rule') : rule.name,
                      style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w500,
                          color: rule.enabled ? NX.text : NX.tertiaryText)),
                  const SizedBox(height: 4),
                  Wrap(spacing: 5, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
                    if (conditions.isEmpty)
                      Text(tr('matches nothing yet'), style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText)),
                    for (final (icon, text) in conditions) chip(icon, text),
                    Icon(
                        Directionality.of(context) == TextDirection.rtl
                            ? Icons.arrow_back_rounded
                            : Icons.arrow_forward_rounded,
                        size: 14,
                        color: color),
                    Tag(ms == null ? label : '$label · $ms ms', background: tint, foreground: color),
                  ]),
                ]),
              ),
              IconButton(
                tooltip: tr('Move up'),
                onPressed: index == 0 || locked
                    ? null
                    : () => state.mutate((s) => s.routing.rules.insert(index - 1, s.routing.rules.removeAt(index))),
                icon: const Icon(Icons.arrow_upward_rounded, size: 16),
              ),
              IconButton(
                tooltip: tr('Move down'),
                onPressed: index == count - 1 || locked
                    ? null
                    : () => state.mutate((s) => s.routing.rules.insert(index + 1, s.routing.rules.removeAt(index))),
                icon: const Icon(Icons.arrow_downward_rounded, size: 16),
              ),
              IconButton(
                tooltip: tr('Delete'),
                onPressed: () async {
                  final name = rule.name.isEmpty ? tr('Untitled rule') : rule.name;
                  if (await confirm(context, title: tr('Delete “{0}”?', [name]), message: tr("This can't be undone."))) {
                    state.mutate((s) => s.routing.rules.removeWhere((r) => r.id == rule.id));
                  }
                },
                icon: const Icon(Icons.delete_outline_rounded, size: 17),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Label and colours for a rule's destination: blue through the proxy, orange direct, red block.
(String, Color, Color) outboundLook(AppState state, RuleOutbound outbound) => switch (outbound.kind) {
      RuleOutboundKind.proxy => (tr('Proxy'), NX.blueTintText, NX.blueTint),
      RuleOutboundKind.direct => (tr('Direct'), NX.orangeText, NX.orangeTint),
      RuleOutboundKind.block => (tr('Block'), NX.redTintText, NX.redTint),
      RuleOutboundKind.node => (state.nameOf(Target.node(outbound.id!)), NX.blueTintText, NX.blueTint),
      RuleOutboundKind.chain => (state.nameOf(Target.chain(outbound.id!)), NX.blueTintText, NX.blueTint),
    };

Future<void> showRuleEditor(BuildContext context, RoutingRule rule) =>
    showNxDialog<void>(context: context, builder: (context) => _RuleEditor(rule: rule));

class _RuleEditor extends StatefulWidget {
  const _RuleEditor({required this.rule});
  final RoutingRule rule;

  @override
  State<_RuleEditor> createState() => _RuleEditorState();
}

class _RuleEditorState extends State<_RuleEditor> {
  late final RoutingRule rule = widget.rule;

  List<String> _lines(String text) => text.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final isNew = !state.store.routing.rules.any((r) => r.id == rule.id);
    final destinations = <(RuleOutbound, String)>[
      (RuleOutbound.proxy, tr('Proxy (selected server)')),
      (RuleOutbound.direct, tr('Direct')),
      (RuleOutbound.block, tr('Block')),
      for (final c in state.store.chains) (RuleOutbound.chain(c.id), '${c.symbol} ${c.title}'),
      for (final n in state.store.nodes) (RuleOutbound.node(n.id), n.displayName),
    ];
    Widget area(String label, List<String> value, ValueChanged<List<String>> onChanged, String hint) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            initialValue: value.join('\n'),
            onChanged: (v) => onChanged(_lines(v)),
            minLines: 2,
            maxLines: 6,
            style: NX.mono.copyWith(fontSize: 12.5),
            textDirection: TextDirection.ltr,
            decoration: InputDecoration(labelText: label, hintText: hint, hintTextDirection: TextDirection.ltr, alignLabelWithHint: true),
          ),
        );
    const protocols = ['http', 'tls', 'quic', 'bittorrent'];
    return NxGlassDialog(
      maxWidth: 600,
      title: Text(isNew ? tr('New rule') : tr('Edit rule'), style: NX.display(19)),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextFormField(
              initialValue: rule.name,
              onChanged: (v) => rule.name = v.trim(),
              decoration: InputDecoration(labelText: tr('Name')),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text(tr('Send matching traffic to'), style: const TextStyle(fontSize: 13, color: NX.secondaryText))),
              NxDropdown<RuleOutbound>(
                width: 250,
                value: rule.outbound,
                items: destinations,
                onChanged: (v) => setState(() => rule.outbound = v),
              ),
            ]),
            const SizedBox(height: 14),
            area(tr('Domains, one per line'), rule.domains, (v) => rule.domains = v,
                'google.com\ngeosite:telegram\nkeyword:shop\nregexp:\\.ir\$'),
            Text(tr('A bare domain also matches its subdomains. Prefixes: full:, keyword:, regexp:, geosite:, ext:file.dat:tag.'),
                style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText)),
            const SizedBox(height: 12),
            area(tr('IP ranges, one per line'), rule.ips, (v) => rule.ips = v, 'geoip:ir\n91.108.4.0/22\n2001:db8::/32'),
            Row(children: [
              Expanded(
                child: TextFormField(
                  initialValue: rule.ports,
                  textDirection: TextDirection.ltr,
                  onChanged: (v) => rule.ports = v.trim(),
                  decoration: InputDecoration(
                    labelText: tr('Ports'),
                    hintText: tr('443 or 1000-2000,8443'),
                    hintTextDirection: TextDirection.ltr,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              NxDropdown<String>(
                width: 150,
                value: rule.network,
                items: [('', tr('TCP and UDP')), ('tcp', tr('TCP only')), ('udp', tr('UDP only'))],
                onChanged: (v) => setState(() => rule.network = v),
              ),
            ]),
            const SizedBox(height: 12),
            Text(tr('Protocols (sniffed)'), style: const TextStyle(fontSize: 12.5, color: NX.secondaryText)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, children: [
              for (final p in protocols)
                FilterChip(
                  label: Text(p),
                  selected: rule.protocols.contains(p),
                  onSelected: (on) => setState(() {
                    if (on) {
                      rule.protocols.add(p);
                    } else {
                      rule.protocols.remove(p);
                    }
                  }),
                ),
            ]),
            if (state.supportsSystemProxy) ...[
              const SizedBox(height: 12),
              area(tr('Apps (process names or paths), one per line'), rule.processes, (v) => rule.processes = v,
                  'Telegram\n/Applications/Steam.app/Contents/MacOS/steam_osx'),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        FilledButton(
          onPressed: () {
            state.mutate((s) {
              final index = s.routing.rules.indexWhere((r) => r.id == rule.id);
              if (index < 0) {
                s.routing.rules.add(rule);
              } else {
                s.routing.rules[index] = rule;
              }
            });
            Navigator.pop(context);
          },
          child: Text(isNew ? tr('Add') : tr('Save')),
        ),
      ],
    );
  }
}
