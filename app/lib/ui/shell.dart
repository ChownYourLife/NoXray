import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'chains.dart';
import 'dashboard.dart';
import 'fox.dart';
import 'logs.dart';
import 'routing.dart';
import 'servers.dart';
import 'settings.dart';
import 'subscriptions.dart';
import 'theme.dart';
import 'welcome.dart';
import 'widgets.dart';

enum Section {
  dashboard('Dashboard', Icons.space_dashboard_outlined),
  servers('Servers', Icons.dns_outlined),
  subscriptions('Subscriptions', Icons.cloud_sync_outlined),
  chains('Chains', Icons.link_rounded),
  routing('Routing', Icons.alt_route_rounded),
  logs('Logs', Icons.receipt_long_outlined),
  settings('Settings', Icons.tune_rounded);

  const Section(this._title, this.icon);
  final String _title;
  String get title => tr(_title);
  final IconData icon;
}

/// Sidebar on wide windows, bottom navigation on phones.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Section _section = Section.dashboard;

  /// Left the first-run page for Settings before adding any servers.
  bool _skipWelcome = false;

  /// Whether there were servers at the last build (null until the saved state is loaded).
  bool? _hadServers;

  void _go(Section section) => setState(() => _section = section);

  Widget _page(AppState state) {
    if (!state.ready) return const Center(child: CircularProgressIndicator());
    return switch (_section) {
      Section.dashboard => const DashboardPage(),
      Section.servers => const ServersPage(),
      Section.subscriptions => const SubscriptionsPage(),
      Section.chains => const ChainsPage(),
      Section.routing => const RoutingPage(),
      Section.logs => const LogsPage(),
      Section.settings => const SettingsPage(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyV, meta: true, shift: true): state.importFromClipboard,
        const SingleActivator(LogicalKeyboardKey.keyV, control: true, shift: true): state.importFromClipboard,
      },
      child: Focus(autofocus: true, child: _layout(context, state)),
    );
  }

  Widget _layout(BuildContext context, AppState state) {
    if (state.ready) {
      final hasServers = state.store.nodes.isNotEmpty;
      // The first servers just arrived: step 2 of the first run is picking one.
      if (_hadServers == false && hasServers) _section = Section.servers;
      _hadServers = hasServers;
      if (!hasServers && !_skipWelcome) {
        return Scaffold(
          body: Stack(children: [
            Positioned.fill(
              child: WelcomePage(
                onOpenSettings: () => setState(() {
                  _skipWelcome = true;
                  _section = Section.settings;
                }),
              ),
            ),
            if (Platform.isMacOS)
              const Positioned(left: 0, right: 0, top: 0, height: 28, child: DragToMoveArea(child: SizedBox.expand())),
            const Align(alignment: Alignment.bottomCenter, child: BannerView()),
          ]),
        );
      }
    }
    final page = KeyedSubtree(key: ValueKey(_section), child: _page(state));
    final content = Stack(children: [
      Positioned.fill(child: page),
      const Align(alignment: Alignment.bottomCenter, child: BannerView()),
    ]);

    if (isCompact(context)) {
      const primary = [Section.dashboard, Section.servers, Section.subscriptions, Section.routing];
      final index = primary.indexOf(_section);
      return Scaffold(
        body: SafeArea(bottom: false, child: content),
        bottomNavigationBar: NavigationBar(
          selectedIndex: index < 0 ? primary.length : index,
          onDestinationSelected: (i) {
            if (i < primary.length) {
              _go(primary[i]);
            } else {
              _showMore(context);
            }
          },
          destinations: [
            for (final s in primary) NavigationDestination(icon: Icon(s.icon), label: s == Section.dashboard ? tr('Home') : s.title),
            NavigationDestination(icon: const Icon(Icons.more_horiz), label: tr('More')),
          ],
        ),
      );
    }

    return Scaffold(
      body: Row(children: [
        _Sidebar(section: _section, onSelect: _go),
        const VerticalDivider(width: 1),
        Expanded(
          child: Stack(children: [
            Positioned.fill(child: content),
            if (Platform.isMacOS) const Positioned(left: 0, right: 0, top: 0, height: 24, child: DragToMoveArea(child: SizedBox.expand())),
          ]),
        ),
      ]),
    );
  }

  void _showMore(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: NX.sidebar,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final s in [Section.chains, Section.logs, Section.settings])
            ListTile(
              leading: Icon(s.icon),
              title: Text(s.title, style: const TextStyle(fontSize: 15)),
              onTap: () {
                Navigator.pop(context);
                _go(s);
              },
            ),
          ListTile(
            leading: const Icon(Icons.telegram, color: _telegramBlue),
            title: Text(tr('Telegram channel'), style: const TextStyle(fontSize: 15)),
            onTap: () {
              Navigator.pop(context);
              _openTelegramChannel();
            },
          ),
          ListTile(
            leading: const Icon(Icons.translate),
            title: Text(isPersian ? 'English' : 'فارسی', style: const TextStyle(fontSize: 15)),
            onTap: () {
              Navigator.pop(context);
              AppScope.read(context).switchLanguage();
            },
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.section, required this.onSelect});
  final Section section;
  final ValueChanged<Section> onSelect;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final counts = <Section, int>{
      Section.servers: state.store.nodes.length,
      Section.subscriptions: state.store.subscriptions.length,
      Section.chains: state.store.chains.length,
    };
    final header = Padding(
      padding: EdgeInsets.fromLTRB(18, Platform.isMacOS ? 40 : 20, 18, 18),
      child: Row(children: [
        const FoxMark(size: 30),
        const SizedBox(width: 11),
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('NoXray', style: NX.display(17, weight: FontWeight.w700)),
          Text(tr('by NoDelay'), style: const TextStyle(fontSize: 11, color: NX.tertiaryText)),
        ]),
        const Spacer(),
        Tooltip(
          message: tr('Language'),
          child: OutlinedButton.icon(
            onPressed: state.switchLanguage,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              foregroundColor: NX.secondaryText,
              side: const BorderSide(color: NX.line),
            ),
            icon: const Icon(Icons.translate, size: 15),
            // Names the language a tap switches to.
            label: Text(isPersian ? 'EN' : 'فا', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ),
      ]),
    );
    return Container(
      width: 232,
      color: NX.sidebar,
      child: Column(children: [
        Platform.isMacOS ? DragToMoveArea(child: header) : header,
        Expanded(
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            children: [
              for (final s in Section.values)
                _NavItem(section: s, selected: s == section, count: counts[s], onTap: () => onSelect(s)),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: _openTelegramChannel,
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 36),
                foregroundColor: NX.secondaryText,
                side: const BorderSide(color: NX.line),
              ),
              icon: const Icon(Icons.telegram, size: 18, color: _telegramBlue),
              label: Text(tr('Telegram channel'), style: const TextStyle(fontSize: 13)),
            ),
          ),
        ),
        const _SidebarStatus(),
      ]),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({required this.section, required this.selected, required this.onTap, this.count});
  final Section section;
  final bool selected;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: Material(
          color: selected ? NX.selectedRow : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              child: Row(children: [
                Icon(section.icon, size: 18, color: selected ? NX.blueText : NX.tertiaryText),
                const SizedBox(width: 11),
                Expanded(
                  child: Text(section.title,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                        color: selected ? NX.selectedText : NX.secondaryText,
                      )),
                ),
                if (count != null && count! > 0)
                  Text('$count', style: const TextStyle(fontSize: 11.5, color: NX.tertiaryText)),
              ]),
            ),
          ),
        ),
      );
}

const _telegramBlue = Color(0xFF26A5E4);

void _openTelegramChannel() => launchUrl(Uri.parse('https://t.me/NodelayVPN'), mode: LaunchMode.externalApplication);

/// Connection status at the bottom of the sidebar, with an on/off switch.
class _SidebarStatus extends StatelessWidget {
  const _SidebarStatus();

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final (title, color) = statusLook(state);
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: NX.card,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: NX.line),
      ),
      child: Row(children: [
        StatusDot(color),
        const SizedBox(width: 9),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
            const SizedBox(height: 2),
            Text(state.nameOf(state.activeTarget),
                maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: NX.secondaryText)),
          ]),
        ),
        Transform.scale(
          scale: 0.8,
          child: Switch(value: state.isOn, onChanged: state.isTransitioning ? null : (_) => state.toggleConnection()),
        ),
      ]),
    );
  }
}

/// Status title and colour, shared by the dashboard, sidebar and tray.
(String, Color) statusLook(AppState state) => switch (state.status) {
      ConnStatus.connected => (tr('Protected'), NX.blueText),
      ConnStatus.connecting => (tr('Connecting'), NX.orangeText),
      ConnStatus.disconnecting => (tr('Disconnecting'), NX.orangeText),
      ConnStatus.failed => (tr('Connection problem'), NX.alert),
      ConnStatus.disconnected =>
        state.killSwitchEngaged ? (tr('Blocked by kill switch'), NX.alert) : (tr('Not connected'), NX.tertiaryText),
    };
