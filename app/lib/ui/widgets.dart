import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';
import '../platform/engine.dart';
import '../state/app_state.dart';
import 'liquid_glass.dart';
import 'theme.dart';

/// Gives every widget below it the app state; widgets that call [AppScope.of] rebuild on changes.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// Without subscribing to changes (for callbacks).
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

bool isCompact(BuildContext context) => MediaQuery.sizeOf(context).width < 720;

class NxCard extends StatelessWidget {
  const NxCard({super.key, required this.child, this.padding = const EdgeInsets.all(18)});
  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(
          color: NX.card,
          borderRadius: BorderRadius.circular(NX.cardRadius),
          border: Border.all(color: NX.glass ? const Color(0x12FFFFFF) : NX.line),
        ),
        child: child,
      );
}

/// Page title row with actions; scrolls with the content on phones.
class PageHeader extends StatelessWidget {
  const PageHeader({super.key, required this.title, this.subtitle, this.actions = const [], this.primary});
  final String title;
  final String? subtitle;
  final List<Widget> actions;

  /// The page's one primary action (a [FilledButton]), placed last. In Liquid Glass it gets its own
  /// tinted capsule instead of sharing the secondary actions' glass.
  final Widget? primary;

  @override
  Widget build(BuildContext context) {
    final compact = isCompact(context);
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: NX.display(compact ? 24 : 26)),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(subtitle!, style: const TextStyle(color: NX.secondaryText, fontSize: 13)),
        ],
      ],
    );
    // On macOS the sidebar logo sits below the window buttons; drop the title to its line.
    final belowWindowButtons = Platform.isMacOS && !compact;
    final all = [...actions, if (primary != null) primary!];
    return Padding(
      padding: EdgeInsets.only(top: belowWindowButtons ? 14 : 0, bottom: 18),
      child: compact && all.length > 1
          ? Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              titleBlock,
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: all),
            ])
          : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(child: titleBlock),
              if (NX.glass) ...[
                if (actions.isNotEmpty)
                  Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: GlassActions(children: actions)),
                // A fixed space between groups: the primary action never shares the secondary glass.
                if (primary != null)
                  Padding(padding: const EdgeInsetsDirectional.only(start: 10), child: GlassPrimary(child: primary!)),
              ] else
                for (final action in all)
                  Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: action),
            ]),
    );
  }
}

/// Liquid Glass toolbar group: related actions share one glass capsule; inside it buttons lose their
/// borders and fills (no glass on glass), except the tinted primary action.
class GlassActions extends StatelessWidget {
  const GlassActions({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final flat = OutlinedButton.styleFrom(
      side: BorderSide.none,
      backgroundColor: Colors.transparent,
      foregroundColor: NX.text,
      minimumSize: const Size(0, 36),
      padding: const EdgeInsets.symmetric(horizontal: 14),
    );
    return GlassSurface(
      padding: const EdgeInsets.all(4),
      child: Theme(
        data: theme.copyWith(
          outlinedButtonTheme: OutlinedButtonThemeData(style: flat.merge(theme.outlinedButtonTheme.style)),
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(minimumSize: const Size(0, 36)).merge(theme.filledButtonTheme.style),
          ),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          for (final (i, child) in children.indexed) ...[
            if (i > 0) const SizedBox(width: 2),
            child,
          ],
        ]),
      ),
    );
  }
}

/// Liquid Glass prominent action: the button becomes a capsule of accent-tinted glass, the same
/// height as a toolbar group.
class GlassPrimary extends StatelessWidget {
  const GlassPrimary({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return GlassSurface(
      tint: NX.accent,
      child: Theme(
        data: theme.copyWith(
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              backgroundColor: Colors.transparent,
              disabledBackgroundColor: Colors.transparent,
              foregroundColor: Colors.white,
              disabledForegroundColor: Colors.white38,
              minimumSize: const Size(0, 44),
              padding: const EdgeInsets.symmetric(horizontal: 18),
            ).merge(theme.filledButtonTheme.style),
          ),
        ),
        child: child,
      ),
    );
  }
}

/// A menu item with a leading symbol, so common actions scan at a glance.
PopupMenuItem<T> menuItem<T>(T value, IconData icon, String label, {bool destructive = false}) {
  final color = destructive ? NX.alert : null;
  return PopupMenuItem<T>(
    value: value,
    child: Row(children: [
      Icon(icon, size: 16, color: color ?? NX.secondaryText),
      const SizedBox(width: 10),
      Flexible(child: Text(label, style: TextStyle(color: color))),
    ]),
  );
}

/// A scrolling page with the standard padding and width limit.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.maxWidth = 1120});
  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final compact = isCompact(context);
    // Bottom inset: room for the floating tab bar in the Liquid Glass build.
    final padding = EdgeInsets.fromLTRB(
        compact ? 16 : 28, compact ? 12 : 26, compact ? 16 : 28, 32 + MediaQuery.paddingOf(context).bottom);
    Widget limit(List<Widget> column) => Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: column),
          ),
        );
    if (NX.glass && !compact && children.isNotEmpty && children.first is PageHeader) {
      return _PinnedHeaderPage(header: limit([children.first]), body: limit(children.sublist(1)), padding: padding);
    }
    return ListView(padding: padding, children: [limit(children)]);
  }
}

/// Liquid Glass (Mac): the page header stays put and content scrolls under its glass actions, fading
/// out beneath the title (a soft scroll edge, shown only once something is under it).
class _PinnedHeaderPage extends StatefulWidget {
  const _PinnedHeaderPage({required this.header, required this.body, required this.padding});
  final Widget header;
  final Widget body;
  final EdgeInsets padding;

  @override
  State<_PinnedHeaderPage> createState() => _PinnedHeaderPageState();
}

class _PinnedHeaderPageState extends State<_PinnedHeaderPage> {
  bool _scrolled = false;

  bool _onScroll(ScrollNotification n) {
    final scrolled = n.metrics.pixels > 1;
    if (n.depth == 0 && scrolled != _scrolled) setState(() => _scrolled = scrolled);
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.padding;
    return NotificationListener<ScrollNotification>(
      onNotification: _onScroll,
      child: CustomScrollView(slivers: [
        PinnedHeaderSliver(
          child: Stack(clipBehavior: Clip.none, children: [
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              bottom: -28,
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _scrolled ? 1 : 0,
                  duration: const Duration(milliseconds: 220),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          NX.background.withValues(alpha: 0.8),
                          NX.background.withValues(alpha: 0.45),
                          NX.background.withValues(alpha: 0),
                        ],
                        stops: const [0, 0.5, 1],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(padding: EdgeInsets.fromLTRB(p.left, p.top, p.right, 0), child: widget.header),
          ]),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(p.left, 0, p.right, p.bottom),
          sliver: SliverToBoxAdapter(child: widget.body),
        ),
      ]),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) => Text(
        // Liquid Glass drops all-caps section headers.
        NX.glass ? text : text.toUpperCase(),
        style: NX.glass
            ? const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: NX.secondaryText)
            : TextStyle(
                fontSize: 11, fontWeight: FontWeight.w600, letterSpacing: NX.tracking(0.8), color: NX.tertiaryText),
      );
}

class Tag extends StatelessWidget {
  const Tag(this.text, {super.key, this.background = NX.raised, this.foreground = NX.secondaryText});
  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(color: background, borderRadius: BorderRadius.circular(6)),
        child: Text(text, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: foreground)),
      );
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key, this.size = 8});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) =>
      Container(width: size, height: size, decoration: BoxDecoration(color: color, shape: BoxShape.circle));
}

/// Real-delay result as a tinted pill.
class LatencyBadge extends StatelessWidget {
  const LatencyBadge({super.key, this.result, this.testing = false});
  final LatencyResult? result;
  final bool testing;

  @override
  Widget build(BuildContext context) {
    if (testing) {
      return const SizedBox(
        width: 64,
        child: Center(child: SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.6))),
      );
    }
    final r = result;
    if (r == null) return const SizedBox(width: 64);
    final ms = r.milliseconds;
    final (Color bg, Color fg, String text) = ms == null
        ? (NX.redTint, NX.redTintText, r.error ?? tr('Failed'))
        : ms < 400
            ? (NX.blueTint, NX.blueTintText, '$ms ms')
            : ms < 1000
                ? (NX.raised, NX.neutralTintText, '$ms ms')
                : (NX.orangeTint, NX.orangeText, '$ms ms');
    return Container(
      constraints: const BoxConstraints(minWidth: 64),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.w600, color: fg, fontFeatures: const [FontFeature.tabularFigures()]),
      ),
    );
  }
}

/// A row of mutually exclusive choices; the selected one gets a tint.
class SegmentedChoice<T> extends StatelessWidget {
  const SegmentedChoice(
      {super.key, required this.value, required this.options, required this.onChanged, this.height = 32});
  final T value;
  final List<(T, String)> options;
  final ValueChanged<T> onChanged;
  final double height;

  @override
  Widget build(BuildContext context) {
    final index = options.indexWhere((o) => o.$1 == value);
    final row = Row(
          children: [
            for (final (option, title) in options)
              Expanded(
                child: Semantics(
                  selected: option == value,
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(NX.glass ? height / 2 : 6),
                    onTap: () => onChanged(option),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 140),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        // Liquid Glass draws one selection that glides instead (below).
                        color: option == value && !NX.glass ? NX.selectedFill : Colors.transparent,
                        borderRadius: BorderRadius.circular(NX.glass ? height / 2 : 6),
                      ),
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: option == value ? FontWeight.w600 : FontWeight.w500,
                          color: option == value ? NX.selectedText : NX.secondaryText,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
    Widget? lens;
    if (NX.glass && index >= 0) {
      final reduce = GlassEnvironment.of(context).reduceMotion;
      lens = AnimatedAlign(
        alignment: AlignmentDirectional(options.length == 1 ? 0 : -1 + 2 * index / (options.length - 1), 0),
        duration: reduce ? const Duration(milliseconds: 180) : SpringCurve.selection.settlingDuration,
        curve: reduce ? Curves.easeOut : SpringCurve.selection,
        child: FractionallySizedBox(
          widthFactor: 1 / options.length,
          heightFactor: 1,
          child: DecoratedBox(
            decoration: BoxDecoration(color: NX.selectedFill, borderRadius: BorderRadius.circular(height / 2)),
          ),
        ),
      );
    }
    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: NX.background,
        borderRadius: BorderRadius.circular(NX.glass ? height / 2 : 9),
        border: Border.all(color: NX.glass ? const Color(0x12FFFFFF) : NX.line),
      ),
      child: lens == null ? row : Stack(children: [Positioned.fill(child: lens), row]),
    );
  }
}

/// Title, optional explanation, and a control on the right.
class SettingRow extends StatelessWidget {
  const SettingRow({super.key, required this.title, this.subtitle, this.trailing, this.below});
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) => Padding(
        // Liquid Glass rows are roomier.
        padding: EdgeInsets.symmetric(vertical: NX.glass ? 11 : 9),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                if (subtitle != null) ...[
                  const SizedBox(height: 3),
                  Text(subtitle!, style: const TextStyle(fontSize: 12, color: NX.secondaryText, height: 1.35)),
                ],
              ]),
            ),
            if (trailing != null) ...[const SizedBox(width: 16), trailing!],
          ]),
          if (below != null) ...[const SizedBox(height: 8), below!],
        ]),
      );
}

class SettingSwitch extends StatelessWidget {
  const SettingSwitch({super.key, required this.title, this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => SettingRow(
        title: title,
        subtitle: subtitle,
        trailing: nxSwitch(value: value, onChanged: onChanged),
      );
}

/// Liquid Glass: the thumb lifts into a glass lens while it's held.
Widget nxSwitch({required bool value, required ValueChanged<bool>? onChanged}) => NX.glass
    ? GlassSwitch(value: value, onChanged: onChanged, activeColor: NX.accent)
    : Switch(value: value, onChanged: onChanged);

/// A text field that reports its value when editing ends (Enter or focus loss), so the core
/// isn't restarted on every keystroke.
class CommitField extends StatefulWidget {
  const CommitField({
    super.key,
    required this.value,
    required this.onCommit,
    this.hint,
    this.label,
    this.width,
    this.numeric = false,
    this.maxLines = 1,
    this.monospace = false,
    this.obscure = false,
  });

  final String value;
  final ValueChanged<String> onCommit;
  final String? hint;
  final String? label;
  final double? width;
  final bool numeric;
  final int maxLines;
  final bool monospace;
  final bool obscure;

  @override
  State<CommitField> createState() => _CommitFieldState();
}

class _CommitFieldState extends State<CommitField> {
  late final TextEditingController _controller = TextEditingController(text: widget.value);
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _commit();
    });
  }

  @override
  void didUpdateWidget(CommitField old) {
    super.didUpdateWidget(old);
    if (!_focus.hasFocus && widget.value != _controller.text) _controller.text = widget.value;
  }

  void _commit() {
    if (_controller.text != widget.value) widget.onCommit(_controller.text);
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final field = TextField(
      controller: _controller,
      focusNode: _focus,
      maxLines: widget.obscure ? 1 : widget.maxLines,
      minLines: 1,
      obscureText: widget.obscure,
      keyboardType: widget.numeric ? TextInputType.number : (widget.maxLines > 1 ? TextInputType.multiline : null),
      inputFormatters: widget.numeric ? [FilteringTextInputFormatter.digitsOnly] : null,
      style: widget.monospace ? NX.mono.copyWith(fontSize: 12.5) : const TextStyle(fontSize: 13.5),
      // Every CommitField holds a config value (port, URL, DNS, list), so it reads left to right in Persian too.
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(hintText: widget.hint, labelText: widget.label),
      onSubmitted: (_) => _commit(),
    );
    return widget.width == null ? field : SizedBox(width: widget.width, child: field);
  }
}

/// A labelled dropdown that fits the dark cards.
class NxDropdown<T> extends StatelessWidget {
  const NxDropdown({super.key, required this.value, required this.items, required this.onChanged, this.width});
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;
  final double? width;

  @override
  Widget build(BuildContext context) {
    final box = Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: NX.background,
        borderRadius: BorderRadius.circular(NX.controlRadius),
        border: Border.all(color: NX.line),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: items.any((i) => i.$1 == value) ? value : null,
          isExpanded: true,
          isDense: true,
          dropdownColor: NX.glass ? const Color(0xF0192132) : NX.raised,
          borderRadius: BorderRadius.circular(NX.glass ? 16 : 10),
          style: const TextStyle(fontSize: 13.5, color: NX.text),
          icon: const Icon(Icons.expand_more, size: 18, color: NX.secondaryText),
          items: [
            for (final (v, title) in items)
              DropdownMenuItem<T>(value: v, child: Text(title, overflow: TextOverflow.ellipsis))
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    );
    return SizedBox(width: width ?? 220, child: box);
  }
}

/// The app's message strip (success in blue, problems in red).
class BannerView extends StatelessWidget {
  const BannerView({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final banner = state.banner;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: banner == null
          ? const SizedBox.shrink()
          : Padding(
              key: ValueKey(banner.id),
              padding: const EdgeInsets.all(16),
              child: Material(
                color: banner.isError ? NX.redTint : NX.blueTint,
                borderRadius: BorderRadius.circular(10),
                elevation: 6,
                shadowColor: Colors.black54,
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: state.dismissBanner,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(banner.isError ? Icons.error_outline : Icons.check_circle_outline,
                            size: 18, color: banner.isError ? NX.redTintText : NX.blueTintText),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(banner.message,
                              style: TextStyle(fontSize: 13, color: banner.isError ? NX.redTintText : NX.blueTintText)),
                        ),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

Future<bool> confirm(BuildContext context, {required String title, required String message, String? action}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: NX.dialogBackground,
      title: Text(title, style: NX.display(18)),
      content: Text(message, style: const TextStyle(color: NX.secondaryText, fontSize: 13.5)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('Cancel'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: action == null ? const Color(0xFFB4424F) : NX.accent),
          onPressed: () => Navigator.pop(context, true),
          child: Text(action ?? tr('Delete')),
        ),
      ],
    ),
  );
  return result ?? false;
}

/// Copies text and tells the user.
void copyText(BuildContext context, String text, String message) {
  Clipboard.setData(ClipboardData(text: text));
  AppScope.read(context).show(message);
}

/// A read-only monospace text sheet (generated config, share link).
Future<void> showTextSheet(BuildContext context, {required String title, required String text}) => showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: NX.dialogBackground,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 860, maxHeight: 680),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(title, style: NX.display(18))),
                TextButton.icon(
                  onPressed: () => copyText(context, text, tr('Copied.')),
                  icon: const Icon(Icons.copy, size: 16),
                  label: Text(tr('Copy')),
                ),
                IconButton(tooltip: tr('Close'), onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ]),
              const SizedBox(height: 12),
              Expanded(
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: NX.background, borderRadius: BorderRadius.circular(10)),
                  child: SingleChildScrollView(
                    child: SelectableText(text,
                        textDirection: TextDirection.ltr,
                        style: NX.mono.copyWith(fontSize: 12, color: NX.neutralTintText)),
                  ),
                ),
              ),
            ]),
          ),
        ),
      ),
    );

/// True on platforms where hover and right-click are the norm.
bool get pointerFirst => Platform.isMacOS || Platform.isWindows || Platform.isLinux;
