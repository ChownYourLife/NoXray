// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../core/models.dart';
import '../core/subscription.dart';
import '../l10n/l10n.dart';
import '../platform/system.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

class SubscriptionsPage extends StatelessWidget {
  const SubscriptionsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final subs = state.store.subscriptions;
    return PageBody(children: [
      PageHeader(
        title: tr('Subscriptions'),
        subtitle: subs.isEmpty
            ? tr('Server lists from your provider, kept up to date')
            : (subs.length == 1 ? tr('1 subscription') : tr('{0} subscriptions', [subs.length])),
        actions: [
          OutlinedButton.icon(
            onPressed: subs.isEmpty ? null : state.refreshAllSubscriptions,
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(tr('Update all')),
          ),
        ],
        primary: FilledButton.icon(
          onPressed: () => showSubscriptionEditor(context, state.newSubscription()),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: Text(tr('Add')),
        ),
      ),
      if (subs.isEmpty)
        NxCard(
          child: Text(
            tr('Paste the subscription link your provider gave you (it starts with https://). NoXray downloads the servers, keeps them updated and shows how much traffic is left.'),
            style: const TextStyle(color: NX.secondaryText, height: 1.4),
          ),
        ),
      for (final sub in subs) ...[_SubscriptionCard(subscription: sub), const SizedBox(height: 14)],
    ]);
  }
}

class _SubscriptionCard extends StatelessWidget {
  const _SubscriptionCard({required this.subscription});
  final ProxySubscription subscription;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
    final sub = subscription;
    final count = state.nodesIn(sub.id).length;
    final refreshing = state.refreshing.contains(sub.id);
    final hasAlert = computeAccountAlerts([sub]).isNotEmpty;
    final used = sub.usedBytes;
    final total = sub.totalBytes;
    final host = Uri.tryParse(sub.url)?.host ?? sub.url;
    final details = [
      count == 1 ? tr('{0} server', [1]) : tr('{0} servers', [count]),
      sub.lastUpdated == null ? tr('never updated') : tr('updated {0}', [Format.relative(sub.lastUpdated!)]),
      sub.autoUpdateHours > 0 ? tr('auto every {0} h', [sub.autoUpdateHours]) : tr('manual updates'),
    ].join(' · ');
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(sub.name.isEmpty ? host : sub.name, style: NX.display(17)),
              const SizedBox(height: 3),
              Text(host,
                  textDirection: TextDirection.ltr,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: NX.tertiaryText)),
            ]),
          ),
          nxSwitch(
            value: sub.enabled,
            onChanged: (v) => state.mutate((_) => sub.enabled = v),
          ),
        ]),
        const SizedBox(height: 10),
        Text(details, style: const TextStyle(fontSize: 12.5, color: NX.secondaryText)),
        if (supportsLocalProxy)
          SettingSwitch(
            title: tr('Update through the proxy'),
            subtitle: tr('Only while connected. Turn on if the link is blocked without a proxy.'),
            value: sub.updateViaProxy,
            onChanged: (v) => state.mutate((_) => sub.updateViaProxy = v),
          ),
        if (used != null || sub.expiresAt != null) ...[
          const SizedBox(height: 12),
          if (used != null && total != null && total > 0) _UsageBar(used: used, total: total),
          if (used != null && (total == null || total == 0))
            Text(tr('{0} used', ['\u2066${Format.bytes(used)}\u2069']),
                style: const TextStyle(fontSize: 12.5, color: NX.secondaryText, fontFeatures: NX.tabular)),
          if (sub.expiresAt != null) ...[
            const SizedBox(height: 6),
            Text(
              sub.expiresAt!.isBefore(DateTime.now())
                  ? tr('Expired on {0}', [Format.day(sub.expiresAt!)])
                  : tr('Expires {0} ({1})', [Format.until(sub.expiresAt!), Format.day(sub.expiresAt!)]),
              style: TextStyle(
                fontSize: 12.5,
                color: sub.expiresAt!.difference(DateTime.now()).inDays < 3 ? NX.orangeText : NX.secondaryText,
              ),
            ),
          ],
        ],
        if (sub.lastError != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: NX.redTint, borderRadius: BorderRadius.circular(8)),
            child: Text(sub.lastError!, style: const TextStyle(fontSize: 12.5, color: NX.redTintText)),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 8, runSpacing: 8, children: [
          OutlinedButton.icon(
            onPressed: refreshing ? null : () => state.refreshSubscription(sub.id),
            icon: refreshing
                ? const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 1.6))
                : const Icon(Icons.refresh_rounded, size: 16),
            label: Text(refreshing ? tr('Updating…') : tr('Update')),
          ),
          OutlinedButton(onPressed: () => showSubscriptionEditor(context, sub.copy()), child: Text(tr('Edit'))),
          OutlinedButton(onPressed: () => copyText(context, sub.url, tr('Subscription link copied.')), child: Text(tr('Copy link'))),
          if (hasAlert)
            OutlinedButton.icon(
              onPressed: state.openRenewBot,
              icon: const Icon(Icons.telegram, size: 16),
              label: Text(tr('Renew')),
            ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: NX.alert),
            onPressed: () async {
              if (await confirm(context,
                  title: tr('Delete “{0}”?', [sub.name]),
                  message: count == 0
                      ? tr('No servers are removed.')
                      : (count == 1 ? tr('Its server is removed too.') : tr('Its {0} servers are removed too.', [count])))) {
                state.deleteSubscription(sub.id);
              }
            },
            child: Text(tr('Delete')),
          ),
        ]),
      ]),
    );
  }
}

class _UsageBar extends StatelessWidget {
  const _UsageBar({required this.used, required this.total});
  final int used;
  final int total;

  @override
  Widget build(BuildContext context) {
    final fraction = (used / total).clamp(0.0, 1.0).toDouble();
    final high = fraction >= 0.8;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(NX.glass ? 999 : 4),
        child: LinearProgressIndicator(
          value: fraction,
          minHeight: 8,
          backgroundColor: NX.glass ? const Color(0x1AFFFFFF) : NX.control,
          color: high ? NX.directData : NX.proxyData,
        ),
      ),
      const SizedBox(height: 6),
      Text(
          tr('{0} of {1} used · {2} left', [
            '\u2066${Format.bytes(used)}\u2069',
            '\u2066${Format.bytes(total)}\u2069',
            '\u2066${Format.bytes(total - used < 0 ? 0 : total - used)}\u2069',
          ]),
          style: TextStyle(
              fontSize: 12.5, color: high ? NX.orangeText : NX.secondaryText, fontFeatures: NX.tabular)),
    ]);
  }
}

Future<void> showSubscriptionEditor(BuildContext context, ProxySubscription subscription) => showNxDialog<void>(
      context: context,
      builder: (context) => _SubscriptionEditor(subscription: subscription),
    );

class _SubscriptionEditor extends StatefulWidget {
  const _SubscriptionEditor({required this.subscription});
  final ProxySubscription subscription;

  @override
  State<_SubscriptionEditor> createState() => _SubscriptionEditorState();
}

class _SubscriptionEditorState extends State<_SubscriptionEditor> {
  late final ProxySubscription sub = widget.subscription;
  String? _error;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.read(context);
    final isNew = state.store.subscription(sub.id) == null;
    // ltr: links, user agents and regexes are code-like, so they stay left-to-right in Persian.
    Widget field(String label, String value, ValueChanged<String> onChanged, {String? hint, bool ltr = true}) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: TextFormField(
            initialValue: value,
            onChanged: onChanged,
            style: const TextStyle(fontSize: 13.5),
            textDirection: ltr ? TextDirection.ltr : null,
            decoration: InputDecoration(
              labelText: label,
              hintText: hint,
              hintTextDirection: ltr ? TextDirection.ltr : null,
            ),
          ),
        );
    return NxGlassDialog(
      maxWidth: 540,
      title: Text(isNew ? tr('Add subscription') : tr('Edit subscription'), style: NX.display(19)),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            field(tr('Link'), sub.url, (v) => sub.url = v.trim(), hint: 'https://…'),
            field(tr('Name (optional)'), sub.name, (v) => sub.name = v.trim(), ltr: false),
            Row(children: [
              Expanded(child: Text(tr('Update automatically'), style: const TextStyle(fontSize: 13, color: NX.secondaryText))),
              NxDropdown<int>(
                width: 160,
                value: sub.autoUpdateHours,
                items: [
                  (0, tr('Off')),
                  (1, tr('Every hour')),
                  (3, tr('Every 3 h')),
                  (6, tr('Every 6 h')),
                  (12, tr('Every 12 h')),
                  (24, tr('Daily')),
                  (48, tr('Every 2 days')),
                ],
                onChanged: (v) => setState(() => sub.autoUpdateHours = v),
              ),
            ]),
            const SizedBox(height: 12),
            field(tr('User-Agent (optional)'), sub.userAgent, (v) => sub.userAgent = v.trim(),
                hint: state.store.settings.subscriptionUserAgent),
            field(tr('Only servers matching (regex)'), sub.includeFilter, (v) => sub.includeFilter = v, hint: tr('e.g. DE|NL')),
            field(tr('Skip servers matching (regex)'), sub.excludeFilter, (v) => sub.excludeFilter = v, hint: tr('e.g. expired|info')),
            if (_error != null) Text(_error!, style: const TextStyle(color: NX.alert, fontSize: 12.5)),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
        FilledButton(
          onPressed: () {
            final uri = Uri.tryParse(sub.url);
            if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
              setState(() => _error = tr('Enter a link that starts with https://'));
              return;
            }
            if (sub.name.isEmpty) sub.name = uri.host;
            state.saveSubscription(sub);
            Navigator.pop(context);
          },
          child: Text(isNew ? tr('Add') : tr('Save')),
        ),
      ],
    );
  }
}
