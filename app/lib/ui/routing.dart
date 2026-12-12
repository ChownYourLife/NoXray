import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'vpn_apps.dart';
import 'widgets.dart';

class RoutingPage extends StatelessWidget {
  const RoutingPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.routing, AppAspect.servers});
    final routing = state.store.routing;
    final rules = routing.rules;
    return PageBody(children: [
      PageHeader(
        title: tr('Routing'),
        subtitle: tr('What goes through the proxy, what goes direct'),
        primary: Builder(
          builder: (buttonContext) => FilledButton.icon(
            onPressed: () async {
              final box = buttonContext.findRenderObject() as RenderBox?;
              if (box == null || !box.hasSize) return;
              final make = await showNxMenu<RoutingRule Function()>(
                context: buttonContext,
                anchor: box.localToGlobal(Offset.zero) & box.size,
                items: _templates(state),
                minWidth: 250,
              );
              if (make != null && context.mounted) showRuleEditor(context, make());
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
      Row(children: [
        Expanded(child: SectionLabel(tr('Your rules (first match wins)'))),
        Text('${rules.length}', style: const TextStyle(fontSize: 11, color: NX.tertiaryText, fontFeatures: NX.tabular)),
      ]),
      const SizedBox(height: 8),
      if (rules.isEmpty)
        NxCard(
          child: Text(tr('No rules yet. Add one to send sites through a specific server, keep them direct, or block them.'),
              style: const TextStyle(color: NX.secondaryText, fontSize: 13)),
        ),
      for (final (index, rule) in rules.indexed) _RuleRow(rule: rule, index: index, count: rules.length),
    ]);
  }

  static List<NxMenuEntry<RoutingRule Function()>> _templates(AppState state) {
    RoutingRule template(String name, RuleOutbound outbound,
            {List<String> domains = const [], List<String> ips = const []}) =>
        RoutingRule()
          ..name = name
          ..outbound = outbound
          ..domains = List.of(domains)
          ..ips = List.of(ips);
    NxMenuEntry<RoutingRule Function()> item(String title, IconData icon, RoutingRule Function() make) =>
        NxMenuAction(value: make, icon: icon, label: title);
    final firstNode = state.store.nodes.firstOrNull;
    return [
      item(tr('Empty rule'), Icons.add_circle_outline_rounded, () => template(tr('New rule'), RuleOutbound.direct)),
      const NxMenuDivider(),
      item(tr('Send domains through the proxy'), Icons.shield_outlined,
          () => template(tr('Always proxy'), RuleOutbound.proxy, domains: ['example.com'])),
      item(tr('Send domains directly'), Icons.arrow_outward_rounded,
          () => template(tr('Always direct'), RuleOutbound.direct, domains: ['example.com'])),
      item(tr('Block domains'), Icons.block_rounded,
          () => template(tr('Block'), RuleOutbound.block, domains: ['example.com'])),
      const NxMenuDivider(),
      item(tr('Telegram through the proxy'), Icons.telegram,
          () => template('Telegram', RuleOutbound.proxy, domains: ['geosite:telegram'], ips: ['geoip:telegram'])),
      item(tr('BitTorrent directly'), Icons.download_rounded,
          () => template('BitTorrent', RuleOutbound.direct)..protocols = ['bittorrent']),
      if (firstNode != null)
        item(tr('Route sites through a specific server…'), Icons.dns_outlined,
            () => template(tr('Via server'), RuleOutbound.node(firstNode.id), domains: ['example.com'])),
    ];
  }
}

class _RuleRow extends StatelessWidget {
  const _RuleRow({required this.rule, required this.index, required this.count});
  final RoutingRule rule;
  final int index;
  final int count;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.routing, AppAspect.servers});
    final (label, color, tint) = outboundLook(state, rule.outbound);
    final parts = [
      if (rule.domains.isNotEmpty) rule.domains.length == 1 ? tr('{0} domain', [1]) : tr('{0} domains', [rule.domains.length]),
      if (rule.ips.isNotEmpty) rule.ips.length == 1 ? tr('{0} IP range', [1]) : tr('{0} IP ranges', [rule.ips.length]),
      if (rule.ports.trim().isNotEmpty) tr('ports {0}', [rule.ports.trim()]),
      if (rule.network.trim().isNotEmpty) rule.network.trim(),
      if (rule.protocols.isNotEmpty) rule.protocols.join(', '),
      if (rule.processes.isNotEmpty) rule.processes.length == 1 ? tr('{0} app', [1]) : tr('{0} apps', [rule.processes.length]),
    ];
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
                      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500, color: rule.enabled ? NX.text : NX.tertiaryText)),
                  const SizedBox(height: 2),
                  Text(parts.isEmpty ? tr('matches nothing yet') : parts.join(' · '),
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText)),
                ]),
              ),
              Flexible(child: Tag(label, background: tint, foreground: color)),
              IconButton(
                tooltip: tr('Move up'),
                onPressed:
                    index == 0 ? null : () => state.mutate((s) => s.routing.rules.insert(index - 1, s.routing.rules.removeAt(index))),
                icon: const Icon(Icons.arrow_upward_rounded, size: 16),
              ),
              IconButton(
                tooltip: tr('Move down'),
                onPressed: index == count - 1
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
                  onChanged: (v) => rule.ports = v.trim(),
                  decoration: InputDecoration(labelText: tr('Ports'), hintText: tr('443 or 1000-2000,8443')),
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
