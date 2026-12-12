import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/app_link.dart';
import '../l10n/l10n.dart';
import '../platform/engine.dart';
import '../state/app_state.dart';
import 'liquid_glass.dart';
import 'theme.dart';

/// Gives every widget below it the app state; widgets can subscribe to a single [AppAspect]
/// or a small set via [AppScope.watch] so latency tests, banners, and status ticks don't rebuild
/// the whole app.
class AppScope extends StatelessWidget {
  const AppScope({super.key, required this.state, required this.child});
  final AppState state;
  final Widget child;

  static AppState of(BuildContext context, {AppAspect? aspect}) {
    if (aspect != null) {
      return InheritedModel.inheritFrom<_AppScopeModel>(context, aspect: aspect)!.state;
    }
    return context.dependOnInheritedWidgetOfExactType<_AppScopeModel>()!.state;
  }

  static AppState watch(BuildContext context, Set<AppAspect> aspects) {
    assert(aspects.isNotEmpty);
    late AppState state;
    for (final a in aspects) {
      state = InheritedModel.inheritFrom<_AppScopeModel>(context, aspect: a)!.state;
    }
    return state;
  }

  /// Without subscribing to changes (for callbacks).
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<_AppScopeModel>()!.state;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: state,
        builder: (context, child) => _AppScopeModel(
          state: state,
          revisions: [for (final a in AppAspect.values) state.revisionOf(a)],
          child: child!,
        ),
        child: child,
      );
}

class _AppScopeModel extends InheritedModel<AppAspect> {
  const _AppScopeModel({required this.state, required this.revisions, required super.child});
  final AppState state;
  final List<int> revisions;

  @override
  bool updateShouldNotify(_AppScopeModel old) {
    if (!identical(state, old.state)) return true;
    for (var i = 0; i < revisions.length; i++) {
      if (revisions[i] != old.revisions[i]) return true;
    }
    return false;
  }

  @override
  bool updateShouldNotifyDependent(_AppScopeModel old, Set<AppAspect> dependencies) {
    if (!identical(state, old.state)) return true;
    for (final dep in dependencies) {
      if (revisions[dep.index] != old.revisions[dep.index]) return true;
    }
    return false;
  }
}

bool isCompact(BuildContext context) => MediaQuery.sizeOf(context).width < 720;

/// Smoked-glass card with continuous squircle corners and a subtle top-lit specular rim in
/// Liquid Glass mode; plain bordered card in classic or high-contrast mode.
class NxCard extends StatelessWidget {
  const NxCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.clip = false,
    this.radius,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool clip;
  final double? radius;

  /// The card's look, also for [DecoratedSliver] behind a lazily built list of rows.
  static Decoration decoration(BuildContext context, {double? radius}) {
    final r = radius ?? NX.cardRadius;
    final env = NX.glass ? GlassEnvironment.of(context) : null;
    if (env == null || env.reduceTransparency || env.increaseContrast) {
      return BoxDecoration(
        color: NX.card,
        borderRadius: BorderRadius.circular(r),
        border: Border.all(color: env?.increaseContrast == true ? const Color(0x40FFFFFF) : NX.line),
      );
    }
    return _SmokedGlass(r);
  }

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        clipBehavior: clip ? Clip.antiAlias : Clip.none,
        decoration: decoration(context, radius: radius),
        child: child,
      );
}

/// Smoked glass: a squircle with a soft outer shadow and a top-lit specular rim.
class _SmokedGlass extends Decoration {
  const _SmokedGlass(this.radius);
  final double radius;

  OutlinedBorder get shape => RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(radius));

  @override
  Path getClipPath(Rect rect, TextDirection textDirection) => shape.getOuterPath(rect, textDirection: textDirection);

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _SmokedGlassPainter(this, onChanged ?? () {});

  @override
  bool operator ==(Object other) => other is _SmokedGlass && other.radius == radius;

  @override
  int get hashCode => radius.hashCode;
}

class _SmokedGlassPainter extends BoxPainter {
  _SmokedGlassPainter(_SmokedGlass glass, VoidCallback onChanged)
      : _shape = glass.shape,
        // Under the blur a rounded rect looks like the superellipse, and it's drawn in one cheap pass
        // where a path's blur needs an offscreen pass every frame.
        _shadow = BoxDecoration(
          borderRadius: BorderRadius.circular(glass.radius),
          boxShadow: const [BoxShadow(color: Color(0x28000000), blurRadius: 20, offset: Offset(0, 8))],
        ).createBoxPainter(onChanged),
        _fill = ShapeDecoration(
          shape: glass.shape,
          gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xB81B253A), Color(0xA8131B2C)],
          ),
        ).createBoxPainter(onChanged);

  final OutlinedBorder _shape;
  final BoxPainter _shadow;
  final BoxPainter _fill;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    _shadow.paint(canvas, offset, configuration);
    _fill.paint(canvas, offset, configuration);
    canvas.save();
    canvas.translate(offset.dx, offset.dy);
    _SmokedGlassRimPainter(shape: _shape, textDirection: configuration.textDirection)
        .paint(canvas, configuration.size ?? Size.zero);
    canvas.restore();
  }

  @override
  void dispose() {
    _shadow.dispose();
    _fill.dispose();
    super.dispose();
  }
}

class _SmokedGlassRimPainter extends CustomPainter {
  const _SmokedGlassRimPainter({required this.shape, required this.textDirection});
  final OutlinedBorder shape;
  final TextDirection? textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final path = shape.getOuterPath(rect, textDirection: textDirection);

    // Subtle curved top sheen inside the card.
    canvas.save();
    canvas.clipPath(path);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 10000, 32),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(0, 32),
          [const Color(0x09FFFFFF), const Color(0x00FFFFFF)],
        ),
    );
    canvas.restore();

    // Top-lit specular hairline along the squircle edge.
    final ring = shape.getOuterPath(rect.deflate(0.5), textDirection: textDirection);
    canvas.drawPath(
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          const [Color(0x28FFFFFF), Color(0x10FFFFFF), Color(0x0AFFFFFF)],
          const [0, 0.45, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(_SmokedGlassRimPainter old) => old.shape != shape || old.textDirection != textDirection;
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
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: NX.glass
                    ? [
                        if (actions.isNotEmpty) GlassActions(children: actions),
                        if (primary != null) GlassPrimary(child: primary!),
                      ]
                    : all,
              ),
            ])
          : Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
              Expanded(child: titleBlock),
              if (NX.glass) ...[
                BackdropGroup(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (actions.isNotEmpty)
                      Padding(padding: const EdgeInsetsDirectional.only(start: 8), child: GlassActions(children: actions)),
                    // A fixed space between groups: the primary action never shares the secondary glass.
                    if (primary != null)
                      Padding(padding: const EdgeInsetsDirectional.only(start: 10), child: GlassPrimary(child: primary!)),
                  ]),
                ),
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
    return GlassInteractive(
      stretch: false,
      scale: 0.015,
      builder: (context, glow, center) => GlassSurface(
        glow: glow * 0.6,
        glowCenter: center,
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
    return GlassInteractive(
      scale: 0.035,
      builder: (context, glow, center) => GlassSurface(
        tint: NX.accent,
        glow: glow,
        glowCenter: center,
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
      ),
    );
  }
}

/// An entry in a Liquid Glass popover menu ([showNxMenu]).
sealed class NxMenuEntry<T> {
  const NxMenuEntry();
}

class NxMenuAction<T> extends NxMenuEntry<T> {
  const NxMenuAction({
    required this.value,
    required this.label,
    this.icon,
    this.destructive = false,
    this.selected = false,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool destructive;
  final bool selected;
}

class NxMenuDivider<T> extends NxMenuEntry<T> {
  const NxMenuDivider();
}

/// Opens a frosted Liquid Glass popover menu anchored to [anchor] (in global coordinates).
Future<T?> showNxMenu<T>({
  required BuildContext context,
  required Rect anchor,
  required List<NxMenuEntry<T>> items,
  double minWidth = 180,
  double? maxWidth,
}) {
  final overlay = Navigator.of(context).overlay!.context.findRenderObject() as RenderBox;
  final anchorRect = overlay.globalToLocal(anchor.topLeft) & anchor.size;
  final media = MediaQuery.of(context);
  final reduceMotion = NX.glass ? GlassEnvironment.of(context).reduceMotion : media.disableAnimations;
  return Navigator.of(context).push<T>(
    _GlassMenuRoute<T>(
      anchor: anchorRect,
      items: items,
      minWidth: minWidth,
      maxWidth: maxWidth,
      textDirection: Directionality.of(context),
      mediaPadding: media.padding,
      reduceMotion: reduceMotion,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    ),
  );
}

class _GlassMenuRoute<T> extends PopupRoute<T> {
  _GlassMenuRoute({
    required this.anchor,
    required this.items,
    required this.minWidth,
    required this.maxWidth,
    required this.textDirection,
    required this.mediaPadding,
    required this.reduceMotion,
    required String barrierLabel,
  }) : _barrierLabel = barrierLabel;

  final Rect anchor;
  final List<NxMenuEntry<T>> items;
  final double minWidth;
  final double? maxWidth;
  final TextDirection textDirection;
  final EdgeInsets mediaPadding;
  final bool reduceMotion;
  final String _barrierLabel;

  @override
  Color? get barrierColor => null;

  @override
  bool get barrierDismissible => true;

  @override
  String get barrierLabel => _barrierLabel;

  @override
  Duration get transitionDuration => Duration(milliseconds: reduceMotion ? 120 : 220);

  @override
  Duration get reverseTransitionDuration => Duration(milliseconds: reduceMotion ? 100 : 150);

  double get _estimatedHeight =>
      math.min(320.0, 10.0 + items.fold<double>(0.0, (sum, e) => sum + (e is NxMenuDivider<T> ? 9.0 : 34.0)));

  bool _shouldOpenUp(Size overlaySize) {
    const edge = 12.0;
    final spaceBelow =
        (overlaySize.height - mediaPadding.bottom - edge - (anchor.bottom + 6)).clamp(0.0, overlaySize.height);
    final spaceAbove = ((anchor.top - 6) - (mediaPadding.top + edge)).clamp(0.0, overlaySize.height);
    return spaceBelow < _estimatedHeight && spaceAbove > spaceBelow;
  }

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final env = NX.glass ? GlassEnvironment.of(context) : null;
    final plain = env == null || env.reduceTransparency || env.increaseContrast;
    final shape = RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(16));
    final openUp = _shouldOpenUp(MediaQuery.sizeOf(context));

    final menuContent = Material(
      type: MaterialType.transparency,
      child: SingleChildScrollView(
        child: IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final entry in items)
                switch (entry) {
                  NxMenuDivider<T>() => Divider(
                      height: 9,
                      thickness: 1,
                      indent: 8,
                      endIndent: 8,
                      color: NX.glass ? const Color(0x14FFFFFF) : NX.line,
                    ),
                  NxMenuAction<T>() => _NxMenuRow<T>(
                      entry: entry,
                      onTap: () => Navigator.of(context).pop(entry.value),
                    ),
                },
            ],
          ),
        ),
      ),
    );

    const springOut = Cubic(0.16, 1.0, 0.3, 1.0);
    final animatedPanel = AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        final isClosing = animation.status == AnimationStatus.reverse;
        final raw = animation.value.clamp(0.0, 1.0);
        final t = reduceMotion
            ? raw
            : (isClosing ? Curves.easeInCubic.transform(raw) : springOut.transform(raw));
        final contentOpacity = isClosing
            ? Curves.easeInCubic.transform(raw)
            : const Interval(0.0, 0.72, curve: Curves.easeOutCubic).transform(raw);

        // Opacity only goes inside GlassSurface (or on plain non-glass menus), never around
        // GlassSurface, so BackdropFilter samples the live backdrop from frame 0.
        final panel = plain
            ? Opacity(
                opacity: contentOpacity,
                child: DecoratedBox(
                  decoration: ShapeDecoration(
                    color: NX.glass ? const Color(0xFF141C2E) : NX.raised,
                    shape: shape.copyWith(side: BorderSide(color: NX.glass ? const Color(0x28FFFFFF) : NX.line)),
                    shadows: const [BoxShadow(color: Color(0x55000000), blurRadius: 24, offset: Offset(0, 10))],
                  ),
                  child: Padding(padding: const EdgeInsets.all(5), child: menuContent),
                ),
              )
            : GlassSurface(
                large: true,
                materialize: t.clamp(0.0, 1.0),
                shape: shape,
                padding: const EdgeInsets.all(5),
                child: Opacity(opacity: contentOpacity, child: menuContent),
              );

        if (reduceMotion) return panel;
        return Transform.translate(
          offset: Offset(0, (openUp ? 8.0 : -8.0) * (1 - t)),
          child: Transform.scale(
            scale: 0.95 + 0.05 * t,
            alignment: openUp ? Alignment.bottomCenter : Alignment.topCenter,
            child: panel,
          ),
        );
      },
    );

    return CustomSingleChildLayout(
      delegate: _MenuPositionDelegate(
        anchor: anchor,
        textDirection: textDirection,
        minWidth: minWidth,
        maxWidth: maxWidth,
        mediaPadding: mediaPadding,
        openUp: openUp,
      ),
      child: animatedPanel,
    );
  }

  @override
  Widget buildTransitions(
      BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation, Widget child) =>
      child;
}

class _MenuPositionDelegate extends SingleChildLayoutDelegate {
  const _MenuPositionDelegate({
    required this.anchor,
    required this.textDirection,
    required this.minWidth,
    required this.maxWidth,
    required this.mediaPadding,
    required this.openUp,
  });

  final Rect anchor;
  final TextDirection textDirection;
  final double minWidth;
  final double? maxWidth;
  final EdgeInsets mediaPadding;
  final bool openUp;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    const edge = 12.0;
    final leftPad = mediaPadding.left + edge;
    final rightPad = mediaPadding.right + edge;
    final topPad = mediaPadding.top + edge;
    final bottomPad = mediaPadding.bottom + edge;
    final spaceBelow = (constraints.maxHeight - bottomPad - (anchor.bottom + 6)).clamp(0.0, constraints.maxHeight);
    final spaceAbove = ((anchor.top - 6) - topPad).clamp(0.0, constraints.maxHeight);
    final maxH = math.min(320.0, (openUp ? spaceAbove : spaceBelow).clamp(96.0, constraints.maxHeight));
    final effMaxW = math.min(maxWidth ?? 340.0, (constraints.maxWidth - leftPad - rightPad).clamp(minWidth, constraints.maxWidth));
    final effMinW = math.min(minWidth, effMaxW);
    return BoxConstraints(minWidth: effMinW, maxWidth: effMaxW, maxHeight: maxH);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    const edge = 12.0;
    final leftPad = mediaPadding.left + edge;
    final rightPad = mediaPadding.right + edge;
    final topPad = mediaPadding.top + edge;
    final bottomPad = mediaPadding.bottom + edge;
    final y = (openUp ? anchor.top - 6 - childSize.height : anchor.bottom + 6)
        .clamp(topPad, math.max(topPad, size.height - bottomPad - childSize.height))
        .toDouble();
    final rawX = textDirection == TextDirection.rtl ? anchor.right - childSize.width : anchor.left;
    final x = rawX.clamp(leftPad, math.max(leftPad, size.width - rightPad - childSize.width)).toDouble();
    return Offset(x, y);
  }

  @override
  bool shouldRelayout(_MenuPositionDelegate old) =>
      old.anchor != anchor ||
      old.textDirection != textDirection ||
      old.minWidth != minWidth ||
      old.maxWidth != maxWidth ||
      old.mediaPadding != mediaPadding ||
      old.openUp != openUp;
}

class _NxMenuRow<T> extends StatefulWidget {
  const _NxMenuRow({required this.entry, required this.onTap});
  final NxMenuAction<T> entry;
  final VoidCallback onTap;

  @override
  State<_NxMenuRow<T>> createState() => _NxMenuRowState<T>();
}

class _NxMenuRowState<T> extends State<_NxMenuRow<T>> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final fg = e.destructive ? NX.alert : (e.selected ? NX.selectedText : NX.text);
    final bg = _hover
        ? (e.destructive ? NX.alert.withValues(alpha: 0.14) : const Color(0x18FFFFFF))
        : (e.selected ? const Color(0x224D82F5) : Colors.transparent);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
          child: Row(children: [
            if (e.icon != null) ...[
              Icon(e.icon, size: 16, color: e.destructive ? NX.alert : (e.selected ? NX.blueText : NX.secondaryText)),
              const SizedBox(width: 9),
            ],
            Expanded(
              child: Text(
                e.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: NX.font,
                  fontFamilyFallback: NX.fontFallback,
                  fontSize: 13,
                  fontWeight: e.selected ? FontWeight.w600 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ),
            if (e.selected) ...[
              const SizedBox(width: 10),
              const Icon(Icons.check_rounded, size: 15, color: NX.blueText),
            ],
          ]),
        ),
      ),
    );
  }
}

/// A scrolling page with the standard padding and width limit.
class PageBody extends StatelessWidget {
  const PageBody({super.key, required this.children, this.slivers = const [], this.maxWidth = 1120});
  final List<Widget> children;

  /// Sections after [children] that build lazily row by row (long lists), under the same width limit.
  final List<Widget> slivers;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final compact = isCompact(context);
    // Bottom inset: room for the floating tab bar in the Liquid Glass build.
    final padding = EdgeInsets.fromLTRB(
        compact ? 16 : 28, compact ? 12 : 26, compact ? 16 : 28, 32 + MediaQuery.paddingOf(context).bottom);
    // Full width up to maxWidth, so a narrow child still lines up at the start rather than centered.
    Widget limit(List<Widget> column) => Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth),
            child: SizedBox(
              width: double.infinity,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: column),
            ),
          ),
        );
    final pinned = NX.glass && !compact && children.isNotEmpty && children.first is PageHeader;
    // A header that scrolls away with the page only ever has the window background beneath it.
    final first = children.isNotEmpty && children.first is PageHeader && !pinned
        ? GlassStillBackdrop(painter: NxBackdrop.painter(context), child: children.first)
        : null;
    // One list item per child: only what's on screen is built and laid out.
    final body = <Widget>[
      SliverList.list(children: [
        if (first != null) limit([first]),
        for (final child in children.skip(pinned || first != null ? 1 : 0)) limit([child]),
      ]),
      if (slivers.isNotEmpty)
        SliverLayoutBuilder(
          builder: (context, constraints) => SliverPadding(
            padding: EdgeInsets.symmetric(horizontal: math.max(0.0, (constraints.crossAxisExtent - maxWidth) / 2)),
            sliver: SliverMainAxisGroup(slivers: slivers),
          ),
        ),
    ];
    if (pinned) return _PinnedHeaderPage(header: limit([children.first]), body: body, padding: padding);
    return CustomScrollView(slivers: [SliverPadding(padding: padding, sliver: SliverMainAxisGroup(slivers: body))]);
  }
}

/// Liquid Glass (Mac): the page header stays put and content scrolls under its glass actions, with a
/// progressive blur and soft gradient edge shown once content scrolls beneath it.
class _PinnedHeaderPage extends StatefulWidget {
  const _PinnedHeaderPage({required this.header, required this.body, required this.padding});
  final Widget header;

  /// Slivers.
  final List<Widget> body;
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
                  child: const GlassScrollEdge(top: true, height: 112, color: NX.background),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(p.left, p.top, p.right, 0),
              // Until content scrolls under it, the header's glass only covers the window background.
              child: GlassStillBackdrop(painter: _scrolled ? null : NxBackdrop.painter(context), child: widget.header),
            ),
          ]),
        ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(p.left, 0, p.right, p.bottom),
          sliver: SliverMainAxisGroup(slivers: widget.body),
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
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(NX.glass ? 20 : 6),
          border: NX.glass ? Border.all(color: foreground.withValues(alpha: 0.22)) : null,
        ),
        child: Text(text,
            maxLines: 1, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: foreground)),
      );
}

class StatusDot extends StatelessWidget {
  const StatusDot(this.color, {super.key, this.size = 8});
  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          boxShadow:
              NX.glass && color != NX.tertiaryText ? [BoxShadow(color: color.withValues(alpha: 0.5), blurRadius: 8)] : null,
        ),
      );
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
        ? (NX.redTint, NX.redTintText, r.error != null ? tr(r.error!) : tr('Failed'))
        : ms < 400
            ? (NX.blueTint, NX.blueTintText, '$ms ms')
            : ms < 1000
                ? (NX.raised, NX.neutralTintText, '$ms ms')
                : (NX.orangeTint, NX.orangeText, '$ms ms');
    return Container(
      constraints: const BoxConstraints(minWidth: 64),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        border: NX.glass ? Border.all(color: fg.withValues(alpha: 0.22)) : null,
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        textDirection: ms != null ? TextDirection.ltr : null,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, fontFeatures: NX.tabular).copyWith(color: fg),
      ),
    );
  }
}

/// Compact server-row latency meter: a coloured quality bar with a micro sparkline of recent checks.
class LatencyMeter extends StatelessWidget {
  const LatencyMeter({super.key, this.result, this.history = const [], this.testing = false});
  final LatencyResult? result;
  final List<int?> history;
  final bool testing;

  @override
  Widget build(BuildContext context) {
    if (testing) {
      return const SizedBox(
        width: 72,
        child: Center(child: SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.6))),
      );
    }
    final r = result;
    if (r == null) return const SizedBox(width: 72);
    final ms = r.milliseconds;
    final samples = history.isNotEmpty ? history : <int?>[ms];
    final histText = samples.map((v) => v == null ? '×' : '$v').join(' → ');
    if (ms == null) {
      final err = r.error != null ? tr(r.error!) : tr('Failed');
      return Tooltip(
        message: histText,
        child: SizedBox(
          width: 72,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Container(
              width: 56,
              height: 5,
              decoration: BoxDecoration(color: NX.glass ? const Color(0x18FFFFFF) : NX.control, borderRadius: BorderRadius.circular(3)),
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: 0.22,
                child: Container(decoration: BoxDecoration(color: NX.alert, borderRadius: BorderRadius.circular(3))),
              ),
            ),
            const SizedBox(height: 3),
            Text(err, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10, color: NX.redTintText, fontWeight: FontWeight.w600)),
          ]),
        ),
      );
    }
    final color = ms < 300 ? NX.blueText : (ms < 800 ? NX.orangeText : NX.alert);
    final fill = ((1200 - ms.clamp(60, 1200)) / 1140).clamp(0.18, 1.0);
    return Semantics(
      label: '$ms ms',
      child: Tooltip(
        message: '$ms ms · $histText',
        child: SizedBox(
          width: 72,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
            Container(
              width: 56,
              height: 5,
              decoration: BoxDecoration(color: NX.glass ? const Color(0x18FFFFFF) : NX.control, borderRadius: BorderRadius.circular(3)),
              alignment: AlignmentDirectional.centerStart,
              child: FractionallySizedBox(
                widthFactor: fill,
                child: Container(decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
              ),
            ),
            const SizedBox(height: 3),
            SizedBox(
              width: 56,
              height: 12,
              child: CustomPaint(painter: _LatencySparkPainter(samples: samples, color: color)),
            ),
          ]),
        ),
      ),
    );
  }
}

class _LatencySparkPainter extends CustomPainter {
  const _LatencySparkPainter({required this.samples, required this.color});
  final List<int?> samples;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (samples.isEmpty) return;
    final okValues = [for (final v in samples) if (v != null) v];
    final minMs = okValues.isEmpty ? 0 : okValues.reduce(math.min);
    final maxMs = okValues.isEmpty ? 1000 : math.max(minMs + 50, okValues.reduce(math.max));
    final count = samples.length;
    final path = Path();
    var hasPrev = false;
    final dotPaint = Paint()..style = PaintingStyle.fill;
    for (var i = 0; i < count; i++) {
      final x = count == 1 ? size.width / 2 : (i / (count - 1)) * (size.width - 4) + 2;
      final v = samples[i];
      if (v == null) {
        hasPrev = false;
        dotPaint.color = NX.alert;
        canvas.drawCircle(Offset(x, size.height - 2), 1.6, dotPaint);
        continue;
      }
      final norm = ((v - minMs) / (maxMs - minMs)).clamp(0.0, 1.0);
      final y = 2 + norm * (size.height - 4);
      if (!hasPrev) {
        path.moveTo(x, y);
        hasPrev = true;
      } else {
        path.lineTo(x, y);
      }
      if (i == count - 1 || count == 1) {
        dotPaint.color = color;
        canvas.drawCircle(Offset(x, y), 1.8, dotPaint);
      }
    }
    if (okValues.length >= 2) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.3
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: 0.8),
      );
    }
  }

  @override
  bool shouldRepaint(_LatencySparkPainter old) => old.color != color || old.samples != samples;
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
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x523E6FE0), Color(0x36284794)],
              ),
              borderRadius: BorderRadius.circular(height / 2),
              border: Border.all(color: const Color(0x38FFFFFF), width: 0.8),
              boxShadow: const [BoxShadow(color: Color(0x28000000), blurRadius: 8, offset: Offset(0, 2))],
            ),
          ),
        ),
      );
    }
    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: NX.glass ? const Color(0x660A1020) : NX.background,
        borderRadius: BorderRadius.circular(NX.glass ? height / 2 : 9),
        border: Border.all(color: NX.glass ? const Color(0x16FFFFFF) : NX.line),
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
                  Text(subtitle!, style: TextStyle(fontSize: 12, color: NX.secondaryText, height: NX.bodyHeight)),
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

/// A labelled dropdown that opens a frosted Liquid Glass popover menu.
class NxDropdown<T> extends StatefulWidget {
  const NxDropdown({super.key, required this.value, required this.items, required this.onChanged, this.width});
  final T value;
  final List<(T, String)> items;
  final ValueChanged<T> onChanged;
  final double? width;

  @override
  State<NxDropdown<T>> createState() => _NxDropdownState<T>();
}

class _NxDropdownState<T> extends State<NxDropdown<T>> {
  bool _hover = false;
  bool _open = false;

  Future<void> _toggle() async {
    if (_open || widget.items.isEmpty) return;
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return;
    final rect = box.localToGlobal(Offset.zero) & box.size;
    setState(() => _open = true);
    try {
      final picked = await showNxMenu<T>(
        context: context,
        anchor: rect,
        minWidth: box.size.width,
        maxWidth: math.max(box.size.width, 320),
        items: [
          for (final (v, title) in widget.items)
            NxMenuAction<T>(value: v, label: title, selected: v == widget.value),
        ],
      );
      if (picked != null && mounted) widget.onChanged(picked);
    } finally {
      if (mounted) setState(() => _open = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.items.where((i) => i.$1 == widget.value).firstOrNull?.$2 ?? '';
    final bg = NX.glass
        ? (_hover || _open ? const Color(0x70141E36) : const Color(0x5A0A1020))
        : (_hover || _open ? NX.raised : NX.background);
    final border = NX.glass
        ? (_open
            ? NX.blueText.withValues(alpha: 0.75)
            : (_hover ? const Color(0x2EFFFFFF) : const Color(0x1CFFFFFF)))
        : (_open ? NX.accent : NX.line);

    return SizedBox(
      width: widget.width ?? 220,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowHoverHighlight: (h) => setState(() => _hover = h),
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            _toggle();
            return null;
          }),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _toggle,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 11),
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(NX.controlRadius),
              border: Border.all(color: border),
            ),
            child: Row(children: [
              Expanded(
                child: Text(
                  current,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: NX.font,
                    fontFamilyFallback: NX.fontFallback,
                    fontSize: 13.5,
                    color: NX.text,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              AnimatedRotation(
                turns: _open ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOutCubic,
                child: Icon(Icons.expand_more_rounded, size: 18, color: _open ? NX.blueText : NX.secondaryText),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The app's message strip (success in blue, problems in red).
class BannerView extends StatelessWidget {
  const BannerView({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.banner);
    final banner = state.banner;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: banner == null
          ? const SizedBox.shrink()
          // liveRegion: screen readers announce errors before the banner fades out.
          : Semantics(
              key: ValueKey(banner.id),
              liveRegion: true,
              child: Padding(
              padding: const EdgeInsets.all(16),
              child: NX.glass
                  ? GlassSurface(
                      shape: const StadiumBorder(),
                      tint: banner.isError ? const Color(0xFF9E2E3D) : const Color(0xFF2152B8),
                      child: Material(
                        type: MaterialType.transparency,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(999),
                          onTap: state.dismissBanner,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 620),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                              child: Row(mainAxisSize: MainAxisSize.min, children: [
                                Icon(banner.isError ? Icons.error_outline : Icons.check_circle_outline,
                                    size: 18, color: Colors.white),
                                const SizedBox(width: 10),
                                Flexible(
                                  child: Text(banner.message,
                                      style: const TextStyle(
                                          fontSize: 13, fontWeight: FontWeight.w500, color: Colors.white)),
                                ),
                                if (banner.actionLabel != null && banner.onAction != null) ...[
                                  const SizedBox(width: 12),
                                  TextButton(
                                    style: TextButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      backgroundColor: const Color(0x2EFFFFFF),
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      minimumSize: const Size(0, 28),
                                    ),
                                    onPressed: () {
                                      state.dismissBanner();
                                      banner.onAction!();
                                    },
                                    child: Text(banner.actionLabel!),
                                  ),
                                ],
                              ]),
                            ),
                          ),
                        ),
                      ),
                    )
                  : Material(
                      color: banner.isError ? NX.redTint : NX.blueTint,
                      borderRadius: BorderRadius.circular(10),
                      elevation: 6,
                      shadowColor: Colors.black54,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: state.dismissBanner,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 620),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(banner.isError ? Icons.error_outline : Icons.check_circle_outline,
                                  size: 18, color: banner.isError ? NX.redTintText : NX.blueTintText),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(banner.message,
                                    style: TextStyle(
                                        fontSize: 13, color: banner.isError ? NX.redTintText : NX.blueTintText)),
                              ),
                              if (banner.actionLabel != null && banner.onAction != null) ...[
                                const SizedBox(width: 12),
                                TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: banner.isError ? NX.redTintText : NX.blueTintText,
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                    minimumSize: const Size(0, 28),
                                  ),
                                  onPressed: () {
                                    state.dismissBanner();
                                    banner.onAction!();
                                  },
                                  child: Text(banner.actionLabel!),
                                ),
                              ],
                            ]),
                          ),
                        ),
                      ),
                    ),
            ),
            ),
    );
  }
}

/// One-step clipboard import prompt shown when the clipboard holds a subscription or share link.
class ClipboardOfferBar extends StatelessWidget {
  const ClipboardOfferBar({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context, aspect: AppAspect.banner);
    final offer = state.clipboardOffer;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 200),
      child: offer == null
          ? const SizedBox.shrink()
          : Padding(
              key: ValueKey(offer.rawText),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: NX.glass
                    ? GlassSurface(
                        shape: const StadiumBorder(),
                        tint: const Color(0xFF1A2A4D),
                        child: Material(
                          type: MaterialType.transparency,
                          child: _offerContent(state, offer),
                        ),
                      )
                    : Material(
                        color: NX.raised,
                        borderRadius: BorderRadius.circular(12),
                        elevation: 6,
                        child: _offerContent(state, offer),
                      ),
              ),
            ),
    );
  }

  Widget _offerContent(AppState state, ClipboardOffer offer) {
    final label = offer.isSubscription
        ? tr('Clipboard has subscription {0}. Add and connect?', [offer.title])
        : tr('Clipboard has {0}. Add and connect?', [offer.title]);
    return Padding(
      padding: const EdgeInsetsDirectional.fromSTEB(16, 8, 8, 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.content_paste_go_rounded, size: 18, color: NX.blueText),
        const SizedBox(width: 10),
        Flexible(
          child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
        ),
        const SizedBox(width: 12),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(0, 32), padding: const EdgeInsets.symmetric(horizontal: 14)),
          onPressed: () => state.acceptClipboardOffer(autoConnect: true),
          child: Text(tr('Add & connect')),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: tr('Dismiss'),
          onPressed: state.dismissClipboardOffer,
          icon: const Icon(Icons.close_rounded, size: 17),
        ),
      ]),
    );
  }
}

/// Presents a modal dialog with a dimmed Liquid Glass backdrop.
Future<T?> showNxDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) =>
    showDialog<T>(
      context: context,
      barrierColor: NX.glass ? const Color(0x66060A14) : null,
      builder: builder,
    );

/// Frosted Liquid Glass modal container (falls back to standard AlertDialog/Dialog in classic mode).
class NxGlassDialog extends StatelessWidget {
  const NxGlassDialog({
    super.key,
    this.title,
    this.content,
    this.actions,
    this.child,
    this.insetPadding = const EdgeInsets.all(24),
    this.maxWidth,
    this.maxHeight,
  });

  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;
  final Widget? child;
  final EdgeInsets insetPadding;
  final double? maxWidth;
  final double? maxHeight;

  @override
  Widget build(BuildContext context) {
    if (!NX.glass) {
      if (child != null) {
        return Dialog(
          backgroundColor: NX.dialogBackground,
          insetPadding: insetPadding,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth ?? double.infinity, maxHeight: maxHeight ?? double.infinity),
            child: child,
          ),
        );
      }
      return AlertDialog(backgroundColor: NX.dialogBackground, title: title, content: content, actions: actions);
    }

    final body = child ??
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (title != null) ...[
                DefaultTextStyle.merge(style: const TextStyle(color: NX.text), child: title!),
                const SizedBox(height: 14),
              ],
              if (content != null)
                Flexible(
                  child: DefaultTextStyle.merge(
                    style: const TextStyle(color: NX.secondaryText, fontSize: 13.5),
                    child: content!,
                  ),
                ),
              if (actions != null && actions!.isNotEmpty) ...[
                const SizedBox(height: 18),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: 8,
                  overflowSpacing: 8,
                  children: actions!,
                ),
              ],
            ],
          ),
        );

    final env = GlassEnvironment.of(context);
    final shape = RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(28));
    final constrained = ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxWidth ?? (child != null ? double.infinity : 540),
        maxHeight: maxHeight ?? double.infinity,
      ),
      child: env.reduceTransparency || env.increaseContrast
          ? DecoratedBox(
              decoration: ShapeDecoration(
                color: const Color(0xFF141C2E),
                shape: shape.copyWith(side: const BorderSide(color: Color(0x28FFFFFF))),
              ),
              child: Material(type: MaterialType.transparency, child: body),
            )
          : GlassSurface(
              large: true,
              shape: shape,
              child: Material(type: MaterialType.transparency, child: body),
            ),
    );

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: insetPadding,
      child: constrained,
    );
  }
}

Future<bool> confirm(BuildContext context, {required String title, required String message, String? action}) async {
  final result = await showNxDialog<bool>(
    context: context,
    builder: (context) => NxGlassDialog(
      maxWidth: 420,
      title: Text(title, style: NX.display(18)),
      content: Text(message, style: TextStyle(color: NX.secondaryText, fontSize: 13.5, height: NX.bodyHeight)),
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
Future<void> showTextSheet(BuildContext context, {required String title, required String text}) => showNxDialog<void>(
      context: context,
      builder: (context) => NxGlassDialog(
        insetPadding: const EdgeInsets.all(24),
        maxWidth: 860,
        maxHeight: 680,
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
                decoration: BoxDecoration(
                  color: NX.glass ? const Color(0x660A1020) : NX.background,
                  borderRadius: BorderRadius.circular(12),
                  border: NX.glass ? Border.all(color: const Color(0x16FFFFFF)) : null,
                ),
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
    );

/// True on platforms where hover and right-click are the norm.
bool get pointerFirst => Platform.isMacOS || Platform.isWindows || Platform.isLinux;
