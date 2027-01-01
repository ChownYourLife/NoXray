// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

class ChainsPage extends StatelessWidget {
  const ChainsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final chains = state.store.chains;
    return PageBody(children: [
      PageHeader(
        title: tr('Chains'),
        subtitle: tr('Several servers in a row, or a group that switches on its own'),
        actions: [
          OutlinedButton.icon(
            onPressed: state.store.nodes.length < 2
                ? null
                : () => showChainEditor(context, ProxyChain()..strategy = ProxyChain.strategies.first),
            icon: const Icon(Icons.alt_route_rounded, size: 16),
            label: Text(tr('New group')),
          ),
        ],
        primary: FilledButton.icon(
          onPressed: state.store.nodes.length < 2 ? null : () => showChainEditor(context, ProxyChain()),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: Text(tr('New chain')),
        ),
      ),
      NxCard(
        child: Text(
          tr('Traffic enters the first server and leaves for the internet from the last. Use a chain to hide your real address from the exit server, or to reach a server that is blocked from your network.'),
          style: const TextStyle(color: NX.secondaryText, height: 1.4, fontSize: 13),
        ),
      ),
      const SizedBox(height: 8),
      NxCard(
        child: Text(
          tr('A group uses one of its servers and checks them all every minute. When that server stops working, traffic moves to another, without disconnecting.'),
          style: const TextStyle(color: NX.secondaryText, height: 1.4, fontSize: 13),
        ),
      ),
      const SizedBox(height: 14),
      if (state.incompleteChains.isNotEmpty) ...[
        NxCard(
          child: Row(children: [
            const Icon(Icons.warning_amber_rounded, size: 18, color: NX.orangeText),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                state.incompleteChains.length == 1
                    ? tr('Chain “{0}” is missing a server. Edit it to choose a replacement.',
                        [state.incompleteChains.first.title])
                    : tr('A server in this chain is missing. Choose a replacement before connecting.'),
                style: const TextStyle(fontSize: 13, color: NX.orangeText),
              ),
            ),
          ]),
        ),
        const SizedBox(height: 12),
      ],
      if (chains.isEmpty && state.store.nodes.length < 2)
        Text(tr('Add at least two servers to build a chain or a group.'), style: const TextStyle(color: NX.tertiaryText)),
      for (final chain in chains) ...[_ChainCard(chain: chain), const SizedBox(height: 12)],
    ]);
  }
}

class _ChainCard extends StatelessWidget {
  const _ChainCard({required this.chain});
  final ProxyChain chain;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.watch(context, const {AppAspect.servers, AppAspect.selection, AppAspect.latencies});
    final target = Target.chain(chain.id);
    final selected = state.store.selected == target;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final hopArrow = rtl ? Icons.arrow_back_rounded : Icons.arrow_forward_rounded;
    final missingIds = state.missingHopsOf(chain);
    final incomplete = state.isChainIncomplete(chain);
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text(chain.title, style: NX.display(17))),
          if (chain.isGroup)
            Tag(ProxyChain.strategyTitle(chain.strategy), background: NX.raised, foreground: NX.neutralTintText),
          if (incomplete) ...[
            const SizedBox(width: 6),
            Tag(tr('Incomplete'), background: NX.orangeTint, foreground: NX.orangeText),
          ],
          if (selected) ...[
            const SizedBox(width: 6),
            Tag(tr('Selected'), background: NX.blueTint, foreground: NX.blueTintText),
          ],
        ]),
        const SizedBox(height: 10),
        if (chain.isGroup)
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final id in chain.hops)
              Tag(state.store.node(id)?.displayName ?? tr('Deleted server'),
                  background: NX.raised, foreground: NX.neutralTintText),
          ])
        else
          Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, runSpacing: 6, children: [
            Tag(tr('You'), background: NX.raised, foreground: NX.tertiaryText),
            for (final (index, id) in chain.hops.indexed) ...[
              Icon(hopArrow, size: 14, color: NX.tertiaryText),
              Builder(builder: (context) {
                final missing = state.store.node(id) == null;
                final isExit = index == chain.hops.length - 1;
                return Tag(
                  state.store.node(id)?.displayName ?? tr('Missing server'),
                  background: missing ? NX.redTint : (isExit ? NX.blueTint : NX.raised),
                  foreground: missing ? NX.redTintText : (isExit ? NX.blueTintText : NX.neutralTintText),
                );
              }),
            ],
            Icon(hopArrow, size: 14, color: NX.tertiaryText),
            Tag(tr('Internet'), background: NX.raised, foreground: NX.tertiaryText),
          ]),
        if (incomplete) ...[
          const SizedBox(height: 10),
          Text(
            missingIds.length <= 1
                ? tr('A server in this chain is missing. Choose a replacement before connecting.')
                : tr('Incomplete chain · {0} missing servers — choose a replacement', [missingIds.length]),
            style: const TextStyle(fontSize: 12.5, color: NX.orangeText),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          if (incomplete)
            FilledButton.icon(
              onPressed: () => showChainEditor(context, chain.copy()),
              icon: const Icon(Icons.build_outlined, size: 15),
              label: Text(tr('Choose replacement')),
            )
          else
            FilledButton(onPressed: () => state.selectAndConnect(target), child: Text(tr('Use'))),
          OutlinedButton(onPressed: () => showChainEditor(context, chain.copy()), child: Text(tr('Edit'))),
          if (state.supportsDelayTests) ...[
            OutlinedButton(onPressed: () => state.testLatency([target]), child: Text(tr('Test delay'))),
            LatencyBadge(result: state.latencies[chain.id], testing: state.testing.contains(chain.id)),
          ],
          TextButton(
            style: TextButton.styleFrom(foregroundColor: NX.alert),
            onPressed: () async {
              if (await confirm(context, title: tr('Delete “{0}”?', [chain.name]), message: tr('The servers stay.'))) {
                state.deleteChain(chain.id);
              }
            },
            child: Text(tr('Delete')),
          ),
        ]),
      ]),
    );
  }
}

Future<void> showChainEditor(BuildContext context, ProxyChain chain) =>
    showNxDialog<void>(context: context, builder: (context) => _ChainEditor(chain: chain));

class _ChainEditor extends StatefulWidget {
  const _ChainEditor({required this.chain});
  final ProxyChain chain;

  @override
  State<_ChainEditor> createState() => _ChainEditorState();
}

class _ChainEditorState extends State<_ChainEditor> {
  late final ProxyChain chain = widget.chain;

  Future<void> _addHop() async {
    final state = AppScope.read(context);
    final nodes = state.store.nodes.where(
      (n) => n.proto != ProxyProtocol.tailscale || (state.supportsTailscale && !chain.isGroup && !_endsInTailscale),
    );
    final id = await showDialog<String>(context: context, builder: (context) => _ServerPicker(nodes: nodes.toList()));
    if (id != null) setState(() => chain.hops.insert(chain.hops.length - (_endsInTailscale ? 1 : 0), id));
  }

  Future<void> _replaceHop(int index) async {
    final state = AppScope.read(context);
    final isLast = index == chain.hops.length - 1;
    final nodes = state.store.nodes.where(
      (n) => n.proto != ProxyProtocol.tailscale || (state.supportsTailscale && !chain.isGroup && isLast),
    );
    final id = await showDialog<String>(context: context, builder: (context) => _ServerPicker(nodes: nodes.toList()));
    if (id != null) setState(() => chain.hops[index] = id);
  }

  bool get _endsInTailscale =>
      AppScope.read(context).store.node(chain.hops.lastOrNull ?? '')?.proto == ProxyProtocol.tailscale;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final isNew = state.store.chain(chain.id) == null;
    final lastMovable = chain.hops.length - (_endsInTailscale ? 2 : 1);
    return NxGlassDialog(
      maxWidth: 560,
      title: Text(
          chain.isGroup ? (isNew ? tr('New group') : tr('Edit group')) : (isNew ? tr('New chain') : tr('Edit chain')),
          style: NX.display(19)),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextFormField(
            initialValue: chain.name,
            onChanged: (v) => chain.name = v.trim(),
            decoration: InputDecoration(labelText: tr('Name')),
          ),
          if (chain.isGroup) ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text(tr('Pick the server with'), style: const TextStyle(fontSize: 13, color: NX.secondaryText))),
              NxDropdown<String>(
                width: 200,
                value: chain.strategy,
                items: [for (final s in ProxyChain.strategies) (s, ProxyChain.strategyTitle(s))],
                onChanged: (v) => setState(() => chain.strategy = v),
              ),
            ]),
            const SizedBox(height: 6),
            Text(
              switch (chain.strategy) {
                'leastPing' => tr('Uses the server with the lowest delay in the last check.'),
                'leastLoad' => tr('Measures each server several times and uses the one with the steadiest delay.'),
                'roundRobin' => tr('Uses the working servers one after another.'),
                _ => tr('Uses any working server.'),
              },
              style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText),
            ),
          ],
          const SizedBox(height: 14),
          SectionLabel(chain.isGroup ? tr('Servers') : tr('Servers, in order')),
          const SizedBox(height: 8),
          if (chain.hops.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                  chain.isGroup
                      ? tr('The first server is used until the first check finishes.')
                      : tr('Add the entry server first, the exit server last.'),
                  style: const TextStyle(color: NX.tertiaryText)),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView(shrinkWrap: true, children: [
              for (final (index, id) in chain.hops.indexed)
                Builder(builder: (context) {
                  final existing = state.store.node(id);
                  return Container(
                    margin: const EdgeInsets.only(bottom: 6),
                    padding: const EdgeInsetsDirectional.only(start: 12),
                    decoration: BoxDecoration(
                      color: existing == null ? NX.redTint : NX.background,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(children: [
                      Text('${index + 1}',
                          style: const TextStyle(color: NX.tertiaryText, fontSize: 12, fontFeatures: NX.tabular)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          existing?.displayName ?? tr('Missing server'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: existing == null ? const TextStyle(color: NX.redTintText) : null,
                        ),
                      ),
                      if (existing == null)
                        TextButton(
                          onPressed: () => _replaceHop(index),
                          child: Text(tr('Replace')),
                        ),
                      IconButton(
                        tooltip: tr('Move up'),
                        onPressed: index == 0 || index > lastMovable
                            ? null
                            : () => setState(() => chain.hops.insert(index - 1, chain.hops.removeAt(index))),
                        icon: const Icon(Icons.arrow_upward_rounded, size: 16),
                      ),
                      IconButton(
                        tooltip: tr('Move down'),
                        onPressed: index >= lastMovable
                            ? null
                            : () => setState(() => chain.hops.insert(index + 1, chain.hops.removeAt(index))),
                        icon: const Icon(Icons.arrow_downward_rounded, size: 16),
                      ),
                      IconButton(
                        tooltip: tr('Remove'),
                        onPressed: () => setState(() => chain.hops.removeAt(index)),
                        icon: const Icon(Icons.close_rounded, size: 16),
                      ),
                    ]),
                  );
                }),
            ]),
          ),
          if (_endsInTailscale)
            Text(
              tr('Tailscale stays last. Its own connection goes through the servers before it, also while another server is selected.'),
              style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText),
            ),
          TextButton.icon(onPressed: _addHop, icon: const Icon(Icons.add_rounded, size: 16), label: Text(tr('Add server'))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        FilledButton(
          onPressed: chain.hops.length < 2 || chain.isIncompleteIn(state.store)
              ? null
              : () {
                  if (chain.name.isEmpty) {
                    final n = state.store.chains.where((c) => c.isGroup == chain.isGroup).length + 1;
                    chain.name = chain.isGroup ? tr('Group {0}', [n]) : tr('Chain {0}', [n]);
                  }
                  state.saveChain(chain);
                  Navigator.pop(context);
                },
          child: Text(isNew ? tr('Create') : tr('Save')),
        ),
      ],
    );
  }
}

class _ServerPicker extends StatefulWidget {
  const _ServerPicker({required this.nodes});
  final List<Node> nodes;

  @override
  State<_ServerPicker> createState() => _ServerPickerState();
}

class _ServerPickerState extends State<_ServerPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.toLowerCase();
    final nodes = widget.nodes
        .where((n) => n.proto != ProxyProtocol.custom || n.customJSON.isNotEmpty)
        .where((n) => query.isEmpty || n.displayName.toLowerCase().contains(query))
        .toList();
    return NxGlassDialog(
      maxWidth: 500,
      title: Text(tr('Choose a server'), style: NX.display(18)),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(children: [
          TextField(
            autofocus: true,
            onChanged: (v) => setState(() => _query = v),
            decoration: InputDecoration(hintText: tr('Search'), prefixIcon: const Icon(Icons.search_rounded, size: 18)),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.builder(
              itemCount: nodes.length,
              itemBuilder: (context, i) => ListTile(
                title: Text(nodes[i].displayName, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(nodes[i].summary, style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText)),
                onTap: () => Navigator.pop(context, nodes[i].id),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
