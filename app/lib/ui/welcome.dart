import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'fox.dart';
import 'theme.dart';
import 'widgets.dart';

/// First run, as designed: Roobi fills the left half, the subscription link is on the right.
/// Shown full window until the first servers arrive.
class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key, required this.onOpenSettings});
  final VoidCallback onOpenSettings;

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  static final _bot = Uri.parse('https://t.me/NodelayVpNBot');
  static const _fieldBorder = Color(0xFF3A4763);

  final TextEditingController _link = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _link.dispose();
    super.dispose();
  }

  /// A subscription that hasn't delivered any servers yet (its link is fixed in place, not duplicated).
  ProxySubscription? _pending(AppState state) =>
      state.store.subscriptions.where((s) => state.nodesIn(s.id).isEmpty).lastOrNull;

  void _add(AppState state) {
    final text = _link.text.trim();
    final uri = Uri.tryParse(text);
    if (uri == null || !(uri.scheme == 'http' || uri.scheme == 'https') || uri.host.isEmpty) {
      setState(() => _error = tr('Paste the link that starts with https://'));
      return;
    }
    setState(() => _error = null);
    final pending = _pending(state);
    if (pending != null) {
      state.mutate((_) => pending
        ..url = text
        ..name = uri.host
        ..lastError = null);
      state.refreshSubscription(pending.id);
    } else {
      state.saveSubscription(state.newSubscription()
        ..url = text
        ..name = uri.host);
    }
  }

  String? get _shortcut {
    if (Platform.isMacOS) return '⇧⌘V';
    if (Platform.isWindows || Platform.isLinux) return 'Ctrl+Shift+V';
    return null;
  }

  String get _lastStep {
    if (Platform.isMacOS) return tr('Click the fox to connect. TUN mode covers every app.');
    if (Platform.isAndroid || Platform.isIOS) return tr('Tap the fox to connect. Every app goes through the VPN.');
    return tr('Click the fox to connect.');
  }

  /// Progress and problems the design has no room for, shown only when they happen.
  Widget? _status(AppState state) {
    if (state.refreshing.isNotEmpty) return _StatusLine(text: tr('Getting your servers…'), busy: true);
    final failed = _pending(state)?.lastError;
    if (failed != null) return _StatusLine(text: tr("Couldn't load the subscription: {0}", [failed]), error: true);
    if (state.supportsSystemProxy && state.core == null) {
      return _StatusLine(text: AppState.missingCoreMessage, error: true);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 1040;
    final phone = size.width < 600;
    final horizontal = (size.width * (wide ? 0.5 : 1) * 0.06).clamp(24.0, 80.0).toDouble();
    final content = Padding(
      padding: EdgeInsets.symmetric(horizontal: horizontal, vertical: phone ? 32 : 56),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: _content(state, phone),
      ),
    );
    if (!wide) {
      return SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(height: phone ? 340 : 480, child: const _RoobiPanel()),
          Align(alignment: AlignmentDirectional.topStart, child: content),
        ]),
      );
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      const Expanded(child: _RoobiPanel()),
      Expanded(
        child: LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: constraints.maxHeight),
              child: Align(alignment: AlignmentDirectional.centerStart, child: content),
            ),
          ),
        ),
      ),
    ]);
  }

  Widget _content(AppState state, bool phone) {
    final status = _status(state);
    final shortcut = _shortcut;
    // The bold button name goes where {0} is.
    final step2 = tr('Pick a server, or press {0}.').split('{0}');
    final field = SizedBox(
      height: 48,
      child: TextField(
        controller: _link,
        keyboardType: TextInputType.url,
        textDirection: TextDirection.ltr,
        style: const TextStyle(fontSize: 15),
        onSubmitted: (_) => _add(state),
        decoration: InputDecoration(
          hintText: 'https://…',
          fillColor: NX.glass ? const Color(0x660A1020) : NX.sidebar,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          border: _border(NX.glass ? const Color(0x22FFFFFF) : _fieldBorder),
          enabledBorder: _border(NX.glass ? const Color(0x22FFFFFF) : _fieldBorder),
          focusedBorder: _border(NX.glass ? NX.blueText.withValues(alpha: 0.75) : NX.accent),
        ),
      ),
    );
    final rawAddButton = FilledButton(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 48),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        shape: NX.glass ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
        textStyle: TextStyle(
            fontFamily: NX.font, fontFamilyFallback: NX.fontFallback, fontSize: 15, fontWeight: FontWeight.w600),
      ),
      onPressed: () => _add(state),
      child: Text(tr('Add subscription')),
    );
    final addButton = SizedBox(height: 48, child: NX.glass ? GlassPrimary(child: rawAddButton) : rawAddButton);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Row(children: [
        const FoxMark(size: 34),
        const SizedBox(width: 10),
        Text('NoXray', style: NX.display(20, weight: FontWeight.w700)),
        const Spacer(),
        Tooltip(
          message: tr('Language'),
          child: OutlinedButton.icon(
            onPressed: state.switchLanguage,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              foregroundColor: NX.secondaryText,
              backgroundColor: NX.glass ? NX.chromeFill : null,
              side: BorderSide(color: NX.glass ? const Color(0x1AFFFFFF) : NX.line),
            ),
            icon: const Icon(Icons.translate, size: 15),
            label: Text(isPersian ? 'EN' : 'فا',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, fontFamilyFallback: NX.fontFallback)),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: tr('Settings'),
          onPressed: widget.onOpenSettings,
          icon: const Icon(Icons.tune_rounded, size: 18, color: NX.tertiaryText),
        ),
      ]),
      const SizedBox(height: 26),
      Text(
        tr('HI, I’M ROOBI'),
        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, letterSpacing: NX.tracking(0.84), color: NX.orangeText),
      ),
      const SizedBox(height: 12),
      Text(
        tr('Let’s get you online.'),
        style: NX.display(phone ? 34 : 44, weight: FontWeight.w700)
            .copyWith(height: isPersian ? 1.28 : 1.08, letterSpacing: NX.tracking(phone ? -0.68 : -0.88)),
      ),
      const SizedBox(height: 12),
      Text(
        tr('Paste your NoDelay subscription link. NoXray keeps your servers up to date and finds the fastest one for you.'),
        style: const TextStyle(fontSize: 16, height: 1.5, color: NX.secondaryText),
      ),
      const SizedBox(height: 26),
      Text(tr('Subscription link'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: NX.neutralTintText)),
      const SizedBox(height: 8),
      if (phone) ...[
        field,
        const SizedBox(height: 8),
        SizedBox(width: double.infinity, child: addButton),
      ] else
        Row(children: [Expanded(child: field), const SizedBox(width: 8), addButton]),
      if (_error != null) ...[
        const SizedBox(height: 8),
        Text(_error!, style: const TextStyle(fontSize: 13, color: NX.alert)),
      ],
      const SizedBox(height: 8),
      Wrap(spacing: 16, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        SizedBox(
          height: 36,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              side: const BorderSide(color: NX.control),
              shape: NX.buttonShape,
              textStyle: TextStyle(fontFamily: NX.font, fontFamilyFallback: NX.fontFallback, fontSize: 14, fontWeight: FontWeight.w400),
            ),
            onPressed: state.importFromClipboard,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(tr('Import from clipboard')),
              if (shortcut != null) ...[
                const SizedBox(width: 6),
                Text(shortcut, textDirection: TextDirection.ltr, style: const TextStyle(color: NX.tertiaryText)),
              ],
            ]),
          ),
        ),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          Text(tr('No subscription yet? '), style: const TextStyle(fontSize: 14, color: NX.secondaryText)),
          _Link(
            // The isolates keep '@' on the left of the handle inside Persian text.
            text: tr('Get one from {0}', ['\u2066@NodelayVpNBot\u2069']),
            onTap: () => launchUrl(_bot, mode: LaunchMode.externalApplication),
          ),
        ]),
      ]),
      if (status != null) ...[const SizedBox(height: 14), status],
      const SizedBox(height: 26),
      _Step(number: 1, child: Text(tr('Add your link and your servers show up in seconds.'))),
      const SizedBox(height: 10),
      _Step(
        number: 2,
        child: Text.rich(TextSpan(children: [
          TextSpan(text: step2.first),
          TextSpan(text: tr('Use fastest'), style: const TextStyle(fontWeight: FontWeight.w600)),
          TextSpan(text: step2.last),
        ])),
      ),
      const SizedBox(height: 10),
      _Step(number: 3, orange: true, child: Text(_lastStep)),
    ]);
  }

  static OutlineInputBorder _border(Color color) =>
      // Liquid Glass: a capsule field beside the capsule button.
      OutlineInputBorder(borderRadius: BorderRadius.circular(NX.glass ? 24 : 11), borderSide: BorderSide(color: color));
}

/// Roobi, filling the panel (the user's render from the design).
class _RoobiPanel extends StatelessWidget {
  const _RoobiPanel();

  @override
  Widget build(BuildContext context) => DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: BorderDirectional(
            end: BorderSide(color: NX.glass ? const Color(0x24FFFFFF) : Colors.transparent),
          ),
        ),
        child: ColoredBox(
          color: const Color(0xFFD5D4D9),
          child: Image.asset(
            'assets/brand/roobi.jpg',
            fit: BoxFit.cover,
            alignment: const Alignment(0, -0.35),
            semanticLabel: tr('Roobi, the NoDelay mascot, winking and making a peace sign'),
            errorBuilder: (context, error, stack) => const Center(child: FoxMark(size: 160)),
          ),
        ),
      );
}

class _Step extends StatelessWidget {
  const _Step({required this.number, required this.child, this.orange = false});
  final int number;
  final Widget child;
  final bool orange;

  @override
  Widget build(BuildContext context) => Row(children: [
        Container(
          width: 30,
          height: 30,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: orange ? NX.orangeTint : NX.blueTint, shape: BoxShape.circle),
          child: Text(
            '$number',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: orange ? NX.orangeText : NX.blueTintText),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: DefaultTextStyle.merge(style: const TextStyle(fontSize: 15, color: NX.text, height: 1.5), child: child),
        ),
      ]);
}

class _StatusLine extends StatelessWidget {
  const _StatusLine({required this.text, this.busy = false, this.error = false});
  final String text;
  final bool busy;
  final bool error;

  @override
  Widget build(BuildContext context) => Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: busy
              ? const SizedBox.square(dimension: 15, child: CircularProgressIndicator(strokeWidth: 1.8))
              : Icon(error ? Icons.error_outline_rounded : Icons.check_circle_outline_rounded,
                  size: 17, color: error ? NX.alert : NX.blueText),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(text, style: TextStyle(fontSize: 13.5, height: 1.4, color: error ? NX.alert : NX.secondaryText)),
        ),
      ]);
}

/// A text link (lighter on hover).
class _Link extends StatefulWidget {
  const _Link({required this.text, required this.onTap});
  final String text;
  final VoidCallback onTap;

  @override
  State<_Link> createState() => _LinkState();
}

class _LinkState extends State<_Link> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: Text(
            widget.text,
            style: TextStyle(fontSize: 14, color: _hover ? const Color(0xFFB4C9F7) : NX.blueText),
          ),
        ),
      );
}
