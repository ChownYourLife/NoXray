import 'dart:typed_data';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';
import '../platform/mobile_vpn.dart';
import '../state/app_state.dart';
import 'theme.dart';
import 'widgets.dart';

/// Android: which apps the VPN takes (all, only the picked ones, or all but the picked ones).
class VpnAppsCard extends StatelessWidget {
  const VpnAppsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.settings);
    final settings = state.store.settings;
    final count = settings.vpnApps.length;
    final summary = Text(state.captureSummary, style: const TextStyle(fontSize: 12, color: NX.secondaryText, height: 1.35));
    return NxCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(tr('Apps'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
        const SizedBox(height: 10),
        SegmentedChoice<VpnAppMode>(
          value: settings.vpnAppMode,
          options: [for (final m in VpnAppMode.values) (m, tr(m.title))],
          onChanged: (m) => state.mutate((s) => s.settings.vpnAppMode = m),
        ),
        const SizedBox(height: 10),
        if (settings.vpnAppMode == VpnAppMode.all)
          summary
        else
          SettingRow(
            title: switch (count) { 0 => tr('No apps picked yet.'), 1 => tr('1 app picked'), _ => tr('{0} apps picked', [count]) },
            subtitle: state.captureSummary,
            trailing: OutlinedButton(onPressed: () => showVpnAppPicker(context), child: Text(tr('Choose apps…'))),
          ),
      ]),
    );
  }
}

Future<void> showVpnAppPicker(BuildContext context) => showNxDialog<void>(
      context: context,
      builder: (context) => Dialog.fullscreen(backgroundColor: NX.background, child: const _VpnAppPicker()),
    );

typedef _App = ({String package, String label, bool system});

class _VpnAppPicker extends StatefulWidget {
  const _VpnAppPicker();

  @override
  State<_VpnAppPicker> createState() => _VpnAppPickerState();
}

class _VpnAppPickerState extends State<_VpnAppPicker> {
  List<_App>? _apps;
  String? _error;
  late final Set<String> _picked;
  String _query = '';
  bool _system = false;

  @override
  void initState() {
    super.initState();
    _picked = Set.of(AppScope.read(context).store.settings.vpnApps);
    MobileVpn.apps().then((apps) {
      // Picked apps first, then by name. Not re-sorted while picking, so rows don't jump.
      apps.sort((a, b) => _picked.contains(a.package) != _picked.contains(b.package)
          ? (_picked.contains(a.package) ? -1 : 1)
          : a.label.toLowerCase().compareTo(b.label.toLowerCase()));
      if (mounted) setState(() => _apps = apps);
    }, onError: (Object e) {
      if (mounted) setState(() => _error = tr("Couldn't list the installed apps: {0}", [MobileVpn.describe(e)]));
    });
  }

  /// Saved when the picker closes, so the VPN restarts once rather than on every tap.
  void _save() {
    final apps = _apps;
    final state = AppScope.read(context);
    // Apps uninstalled since they were picked drop out.
    final picked = [for (final p in _picked) if (apps == null || apps.any((a) => a.package == p)) p]..sort();
    if (picked.join(',') != state.store.settings.vpnApps.join(',')) state.mutate((s) => s.settings.vpnApps = picked);
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.trim().toLowerCase();
    final shown = [
      for (final app in _apps ?? const <_App>[])
        if ((_system || !app.system || _picked.contains(app.package)) &&
            (q.isEmpty || app.label.toLowerCase().contains(q) || app.package.contains(q)))
          app,
    ];
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _save();
      },
      child: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsetsDirectional.fromSTEB(4, 4, 16, 0),
            child: Row(children: [
              IconButton(
                tooltip: tr('Done'),
                icon: const BackButtonIcon(),
                onPressed: () => Navigator.of(context).maybePop(),
              ),
              const SizedBox(width: 4),
              Expanded(child: Text(tr('Choose apps…'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600))),
              Text('${_picked.length}', style: const TextStyle(color: NX.secondaryText, fontFeatures: NX.tabular)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: tr('Search apps'),
                prefixIcon: const Icon(Icons.search_rounded, size: 18),
                isDense: true,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SettingSwitch(
              title: tr('Show system apps'),
              value: _system,
              onChanged: (v) => setState(() => _system = v),
            ),
          ),
          Expanded(
            child: _error != null
                ? Padding(padding: const EdgeInsets.all(16), child: Text(_error!, style: const TextStyle(color: NX.alert)))
                : _apps == null
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.builder(
                        itemCount: shown.length,
                        itemBuilder: (context, i) {
                          final app = shown[i];
                          return CheckboxListTile(
                            value: _picked.contains(app.package),
                            onChanged: (v) => setState(() => v == true ? _picked.add(app.package) : _picked.remove(app.package)),
                            secondary: _AppIcon(app.package),
                            title: Text(app.label, maxLines: 1, overflow: TextOverflow.ellipsis),
                            subtitle: Text(app.package,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textDirection: TextDirection.ltr,
                                style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText)),
                          );
                        },
                      ),
          ),
        ]),
      ),
    );
  }
}

class _AppIcon extends StatelessWidget {
  const _AppIcon(this.package);
  final String package;

  /// Loaded once per app while NoXray runs, only for rows that are shown.
  static final _cache = <String, Future<Uint8List?>>{};

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 36,
        child: FutureBuilder<Uint8List?>(
          future: _cache.putIfAbsent(package, () => MobileVpn.appIcon(package).catchError((Object _) => null)),
          builder: (context, snapshot) {
            final png = snapshot.data;
            return png == null ? const SizedBox.shrink() : Image.memory(png, gaplessPlayback: true);
          },
        ),
      );
}
