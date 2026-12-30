import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'chains.dart';
import 'connections.dart';
import 'dashboard.dart';
import 'fox.dart';
import 'liquid_glass.dart';
import 'logs.dart';
import 'routing.dart';
import 'servers.dart';
import 'settings.dart';
import 'subscriptions.dart';
import 'theme.dart';
import 'widgets.dart';

enum Section {
  dashboard('Dashboard', Icons.space_dashboard_outlined),
  servers('Servers', Icons.dns_outlined),
  subscriptions('Subscriptions', Icons.cloud_sync_outlined),
  chains('Chains', Icons.link_rounded),
  routing('Routing', Icons.alt_route_rounded),
  connections('Connections', Icons.swap_vert_rounded),
  logs('Logs', Icons.receipt_long_outlined),
  settings('Settings', Icons.tune_rounded);

  const Section(this._title, this.icon);
  final String _title;
  String get title => tr(_title);
  final IconData icon;
}

/// Lets any page switch the active navigation section (e.g. Dashboard status strip pills).
class ShellNav extends InheritedWidget {
  const ShellNav({super.key, required this.go, required super.child});
  final void Function(Section) go;

  static void Function(Section)? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ShellNav>()?.go;

  @override
  bool updateShouldNotify(ShellNav old) => false;
}

/// Sidebar on wide windows, bottom navigation on phones.
class Shell extends StatefulWidget {
  const Shell({super.key});

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Section _section = Section.dashboard;

  /// Whether there were servers at the last build (null until the saved state is loaded).
  bool? _hadServers;

  void _go(Section section) {
    if (section == _section) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _section = section);
  }

  Widget _page(AppState state) {
    if (!state.ready) return const Center(child: CircularProgressIndicator());
    return switch (_section) {
      Section.dashboard => const DashboardPage(),
      Section.servers => const ServersPage(),
      Section.subscriptions => const SubscriptionsPage(),
      Section.chains => const ChainsPage(),
      Section.routing => const RoutingPage(),
      Section.connections => const ConnectionsPage(),
      Section.logs => const LogsPage(),
      Section.settings => const SettingsPage(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final state =
        AppScope.watch(context, const {AppAspect.status, AppAspect.servers});
    // ⌘ on macOS, Ctrl elsewhere.
    SingleActivator key(LogicalKeyboardKey k) =>
        SingleActivator(k, meta: Platform.isMacOS, control: !Platform.isMacOS);
    const digits = [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
    ];
    return ShellNav(
      go: _go,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyV,
              meta: true, shift: true): state.importFromClipboard,
          const SingleActivator(LogicalKeyboardKey.keyV,
              control: true, shift: true): state.importFromClipboard,
          for (var i = 0; i < Section.values.length; i++)
            key(digits[i]): () => _go(Section.values[i]),
          key(LogicalKeyboardKey.enter): () {
            if (state.ready && state.status != ConnStatus.disconnecting) {
              state.toggleConnection();
            }
          },
          key(LogicalKeyboardKey.keyT): () {
            if (state.ready && state.store.nodes.isNotEmpty) state.testAll();
          },
          key(LogicalKeyboardKey.keyF): () {
            _go(Section.servers);
            WidgetsBinding.instance
                .addPostFrameCallback((_) => serverSearchFocus.requestFocus());
          },
        },
        child: Focus(autofocus: true, child: _layout(context, state)),
      ),
    );
  }

  Widget _layout(BuildContext context, AppState state) {
    if (state.ready) {
      final hasServers = state.store.nodes.isNotEmpty;
      // The first servers just arrived (a new subscription): show them so one can be picked.
      if (_hadServers == false && hasServers) _section = Section.servers;
      _hadServers = hasServers;
    }
    // Keep just one page under the pointer. Overlapping glass pages sample each
    // other during a cross-fade and keep old controls alive until it finishes.
    final compact = isCompact(context);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final page = NX.glass && !compact
        ? _page(state)
        : AnimatedSwitcher(
            duration: Duration(milliseconds: reduceMotion ? 150 : 240),
            // Android and Windows: only the new page fades in. Fading both drew two whole pages offscreen each frame.
            layoutBuilder: NX.frugalGpu
                ? (current, previous) => current!
                : AnimatedSwitcher.defaultLayoutBuilder,
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            transitionBuilder: (child, animation) => FadeTransition(
              opacity: animation,
              child: reduceMotion
                  ? child
                  : ScaleTransition(
                      scale: Tween(begin: 0.985, end: 1.0).animate(animation),
                      child: child),
            ),
            child: KeyedSubtree(key: ValueKey(_section), child: _page(state)),
          );
    final content = Stack(children: [
      Positioned.fill(child: page),
      const Align(
        alignment: Alignment.bottomCenter,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [ClipboardOfferBar(), BannerView()]),
      ),
    ]);

    if (compact) {
      const primary = [
        Section.dashboard,
        Section.servers,
        Section.subscriptions,
        Section.routing
      ];
      final index = primary.indexOf(_section);
      if (NX.glass) return _glassCompact(context, page, primary, index);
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
            for (final s in primary)
              NavigationDestination(
                  icon: Icon(s.icon),
                  label: s == Section.dashboard ? tr('Home') : s.title),
            NavigationDestination(
                icon: const Icon(Icons.more_horiz), label: tr('More')),
          ],
        ),
      );
    }

    if (NX.glass) {
      // Liquid Glass (macOS Tahoe style): the sidebar floats as an inset glass panel over the window
      // background, its corners concentric with the window's.
      return Scaffold(
        body: Stack(children: [
          PositionedDirectional(
              start: _Sidebar.width + 20,
              end: 10,
              top: 10,
              bottom: 10,
              child: content),
          if (Platform.isMacOS)
            const Positioned(
                left: 0,
                right: 0,
                top: 0,
                height: 24,
                child: DragToMoveArea(child: SizedBox.expand())),
          PositionedDirectional(
            start: 10,
            top: 10,
            bottom: 10,
            width: _Sidebar.width,
            child: _Sidebar(section: _section, onSelect: _go),
          ),
        ]),
      );
    }

    return Scaffold(
      body: Row(children: [
        _Sidebar(section: _section, onSelect: _go),
        const VerticalDivider(width: 1),
        Expanded(
          child: Stack(children: [
            Positioned.fill(child: content),
            if (Platform.isMacOS)
              const Positioned(
                  left: 0,
                  right: 0,
                  top: 0,
                  height: 24,
                  child: DragToMoveArea(child: SizedBox.expand())),
          ]),
        ),
      ]),
    );
  }

  /// Phones, Liquid Glass: content runs edge to edge under a floating glass tab bar.
  Widget _glassCompact(
      BuildContext context, Widget page, List<Section> primary, int index) {
    final media = MediaQuery.of(context);
    const barSpace = 62.0 + 12 + 8;
    return Scaffold(
      body: Stack(children: [
        Positioned.fill(
          child: MediaQuery(
            data: media.copyWith(
                padding: media.padding
                    .copyWith(bottom: media.padding.bottom + barSpace)),
            child: SafeArea(bottom: false, child: page),
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: media.padding.bottom + barSpace - 8,
          child: const Column(
              mainAxisSize: MainAxisSize.min,
              children: [ClipboardOfferBar(), BannerView()]),
        ),
        Positioned(
          left: 14,
          right: 14,
          bottom: media.padding.bottom + 12,
          // Android and Windows: the bar frosts a still copy of the window background, not the page
          // scrolling under it. Reading back the screen for it took more than half of each frame.
          child: GlassStillBackdrop(
            painter: NX.frugalGpu ? NxBackdrop.painter(context) : null,
            child: GlassTabBar(
              items: [
                for (final s in primary)
                  GlassTabItem(
                      icon: Icon(s.icon),
                      label: s == Section.dashboard ? tr('Home') : s.title),
                GlassTabItem(
                    icon: const Icon(Icons.more_horiz), label: tr('More')),
              ],
              selectedIndex: index < 0 ? primary.length : index,
              selectedColor: NX.blueText,
              onSelected: (i) =>
                  i < primary.length ? _go(primary[i]) : _showMore(context),
            ),
          ),
        ),
      ]),
    );
  }

  void _showMore(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      // Liquid Glass: the sheet is large glass, inset from the screen edges.
      backgroundColor: NX.glass ? Colors.transparent : NX.sidebar,
      elevation: NX.glass ? 0 : null,
      showDragHandle: !NX.glass,
      builder: (context) => NX.glass
          ? SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                child: GlassSurface(
                  large: true,
                  shape: RoundedSuperellipseBorder(
                      borderRadius: BorderRadius.circular(32)),
                  padding: const EdgeInsets.only(top: 12),
                  child: Material(
                      type: MaterialType.transparency,
                      child: _moreList(context)),
                ),
              ),
            )
          : SafeArea(child: _moreList(context)),
    );
  }

  Widget _moreList(BuildContext context) =>
      Column(mainAxisSize: MainAxisSize.min, children: [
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
          title: Text(tr('Telegram channel'),
              style: const TextStyle(fontSize: 15)),
          onTap: () {
            Navigator.pop(context);
            _openTelegramChannel();
          },
        ),
        ListTile(
          leading: const Icon(Icons.translate),
          title: Text(isPersian ? 'English' : 'فارسی',
              style: const TextStyle(fontSize: 15)),
          onTap: () {
            Navigator.pop(context);
            AppScope.read(context).switchLanguage();
          },
        ),
        const SizedBox(height: 8),
      ]);
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.section, required this.onSelect});
  static const width = 232.0;
  final Section section;
  final ValueChanged<Section> onSelect;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.servers);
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
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('NoXray',
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: NX.display(17, weight: FontWeight.w700)),
            Text(tr('by NoDelay'),
                maxLines: 1,
                overflow: TextOverflow.fade,
                softWrap: false,
                style: const TextStyle(fontSize: 11, color: NX.tertiaryText)),
          ]),
        ),
        IconButton(
          tooltip: tr('Telegram channel'),
          onPressed: _openTelegramChannel,
          visualDensity: VisualDensity.compact,
          icon: const Icon(Icons.telegram, size: 19, color: _telegramBlue),
        ),
        const SizedBox(width: 2),
        Tooltip(
          // Names the language a tap switches to, in that language.
          message: isPersian ? 'English' : 'فارسی',
          child: OutlinedButton.icon(
            onPressed: state.switchLanguage,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 30),
              padding: const EdgeInsets.symmetric(horizontal: 8),
              foregroundColor: NX.secondaryText,
              // On glass: a vibrant fill instead of a border.
              backgroundColor: NX.glass ? NX.chromeFill : null,
              side: BorderSide(
                  color: NX.glass ? const Color(0x1AFFFFFF) : NX.line),
            ),
            icon: const Icon(Icons.translate, size: 15),
            // Names the language a tap switches to.
            label: Text(isPersian ? 'EN' : 'فا',
                style:
                    const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
          ),
        ),
      ]),
    );
    final body = Column(children: [
      Platform.isMacOS ? DragToMoveArea(child: header) : header,
      Expanded(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          children: [
            if (NX.glass)
              GlassTabRail(
                items: [
                  for (final s in Section.values)
                    GlassTabRailItem(
                      icon: Icon(s.icon),
                      label: s.title,
                      shortcut: NX.shortcut('${Section.values.indexOf(s) + 1}'),
                      trailing: counts[s] != null && counts[s]! > 0
                          ? Text(
                              '${counts[s]}',
                              style: const TextStyle(
                                  fontSize: 11.5,
                                  color: NX.tertiaryText,
                                  fontFeatures: NX.tabular),
                            )
                          : null,
                    ),
                ],
                selectedIndex: Section.values.indexOf(section),
                selectedColor: NX.blueText,
                onSelected: (i) => onSelect(Section.values[i]),
              )
            else
              for (final s in Section.values)
                _NavItem(
                    section: s,
                    selected: s == section,
                    count: counts[s],
                    onTap: () => onSelect(s)),
          ],
        ),
      ),
      const _SidebarStatus(),
    ]);
    if (!NX.glass) {
      return Container(width: width, color: NX.sidebar, child: body);
    }
    // Live glass uses the lens shader where enabled. Frugal GPUs cache a still copy of the
    // window background instead.
    final panel = GlassSurface(
      large: true,
      shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(NX.cardRadius)),
      child: Material(type: MaterialType.transparency, child: body),
    );
    return NX.frugalGpu
        ? GlassStillBackdrop(painter: NxBackdrop.painter(context), child: panel)
        : panel;
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem(
      {required this.section,
      required this.selected,
      required this.onTap,
      this.count});
  final Section section;
  final bool selected;
  final int? count;
  final VoidCallback onTap;

  /// Liquid Glass rows have a fixed height so the selection lens can glide between them.
  static const rowHeight = 41.0;

  @override
  Widget build(BuildContext context) => Container(
        height: NX.glass ? rowHeight : null,
        padding: const EdgeInsets.symmetric(vertical: 1.5),
        child: Material(
          color: selected && !NX.glass ? NX.selectedRow : Colors.transparent,
          borderRadius: BorderRadius.circular(NX.glass ? 10 : 8),
          child: InkWell(
            borderRadius: BorderRadius.circular(NX.glass ? 12 : 8),
            hoverColor: NX.glass ? const Color(0x10FFFFFF) : null,
            splashFactory: NX.glass ? NoSplash.splashFactory : null,
            highlightColor: NX.glass ? Colors.transparent : null,
            onTap: onTap,
            child: _shortcutHint(
              NX.shortcut('${Section.values.indexOf(section) + 1}'),
              Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: 10, vertical: NX.glass ? 0 : 9),
                child: Row(children: [
                  Icon(section.icon,
                      size: 18,
                      color: selected ? NX.blueText : NX.tertiaryText),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Text(section.title,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500,
                          color: selected ? NX.selectedText : NX.secondaryText,
                        )),
                  ),
                  if (count != null && count! > 0)
                    Text('$count',
                        style: const TextStyle(
                            fontSize: 11.5,
                            color: NX.tertiaryText,
                            fontFeatures: NX.tabular)),
                ]),
              ),
            ),
          ),
        ),
      );

  static Widget _shortcutHint(String? keys, Widget child) => keys == null
      ? child
      : Tooltip(
          message: keys,
          waitDuration: const Duration(milliseconds: 700),
          child: child);
}

const _telegramBlue = Color(0xFF26A5E4);

void _openTelegramChannel() => launchUrl(Uri.parse('https://t.me/NodelayVPN'),
    mode: LaunchMode.externalApplication);

/// Connection status at the bottom of the sidebar, with an on/off switch.
class _SidebarStatus extends StatelessWidget {
  const _SidebarStatus();

  @override
  Widget build(BuildContext context) {
    final state =
        AppScope.watch(context, const {AppAspect.status, AppAspect.selection});
    final (title, color) = statusLook(state);
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsetsDirectional.fromSTEB(12, 10, 6, 10),
      decoration: NX.glass
          ? BoxDecoration(
              color: NX.chromeFill,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0x1AFFFFFF)),
            )
          : BoxDecoration(
              color: NX.card,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: NX.line)),
      child: Row(children: [
        StatusDot(color),
        const SizedBox(width: 9),
        Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w600, color: color)),
            const SizedBox(height: 2),
            Tooltip(
              message: state.nameOf(state.activeTarget),
              waitDuration: const Duration(milliseconds: 500),
              child: Text(state.nameOf(state.activeTarget),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      const TextStyle(fontSize: 11.5, color: NX.secondaryText)),
            ),
          ]),
        ),
        Transform.scale(
          scale: 0.8,
          child: Semantics(
            label: title,
            child: nxSwitch(
                value: state.isOn,
                onChanged: state.status == ConnStatus.disconnecting
                    ? null
                    : (_) => state.toggleConnection()),
          ),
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
      ConnStatus.disconnected => state.killSwitchEngaged
          ? (tr('Blocked by kill switch'), NX.alert)
          : (tr('Not connected'), NX.tertiaryText),
    };
