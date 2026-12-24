// liquid_glass.dart — portable Liquid Glass kit for Flutter (part of the liquid-glass skill).
//
// No package dependencies; works on iOS, Android, macOS, Windows, Linux and web.
// Requires Flutter 3.32+ (RoundedSuperellipseBorder, SpringDescription.withDurationAndBounce,
// Color.withValues). For real refraction on Impeller platforms, see references/flutter.md
// (liquid_glass_renderer) — this kit provides frost, tint, rim light, glow, adaptive tone,
// accessibility, and the Liquid Glass motion system.
//
// Contents
//   GlassSprings, SpringCurve, rubberBand, concentricRadius      — motion + shape helpers
//   GlassStyle, GlassTheme, GlassEnvironment, GlassToneScope      — configuration
//   GlassSurface                                                 — the material
//   GlassInteractive, GlassButton, GlassGroup, GlassGroupItem     — touch response
//   GlassSwitch                                                  — "lift into glass" control
//   GlassTabBar, GlassTabItem, GlassScrollMinimizer               — floating tab bar
//   GlassScrollEdge                                              — soft/hard scroll edge effect

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kTouchSlop;
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Motion
// ─────────────────────────────────────────────────────────────────────────────

/// Liquid Glass motion tokens (perceptual duration + bounce, the SwiftUI model).
/// Generated values: `python3 scripts/spring.py --tokens`.
abstract final class GlassSprings {
  static SpringDescription _s(int ms, double bounce) =>
      SpringDescription.withDurationAndBounce(duration: Duration(milliseconds: ms), bounce: bounce);

  /// Layout changes, tab bar minimize, sidebars, detents.
  static final SpringDescription smooth = _s(500, 0.0);
  /// Morphs, menus, selection moves (small bounce).
  static final SpringDescription snappy = _s(500, 0.15);
  /// Playful settles, toggles, cluster expansion.
  static final SpringDescription bouncy = _s(500, 0.3);
  /// Touch-down flex.
  static final SpringDescription press = _s(250, 0.15);
  /// Finger lifts: spring back with visible overshoot.
  static final SpringDescription release = _s(450, 0.3);
  /// Button ↔ menu/popover/sheet.
  static final SpringDescription morph = _s(450, 0.12);
  /// Glass appearing/disappearing.
  static final SpringDescription materialize = _s(350, 0.0);
  /// Near-direct finger tracking.
  static final SpringDescription drag = _s(150, 0.0);
  /// Selection lens gliding between items.
  static final SpringDescription selection = _s(400, 0.2);

  /// Under Reduce Motion every spring becomes short and non-bouncy.
  static final SpringDescription reduced = _s(180, 0.0);

  static SpringDescription resolve(BuildContext context, SpringDescription spring) =>
      GlassEnvironment.of(context).reduceMotion ? reduced : spring;
}

/// A [Curve] that follows a spring's step response, for implicit animations
/// (AnimatedContainer, AnimatedPositioned, …). Use [settlingDuration] as the duration.
class SpringCurve extends Curve {
  SpringCurve({this.duration = 0.5, this.bounce = 0.0})
      : assert(duration > 0),
        assert(bounce > -1 && bounce < 1),
        _omega = 2 * math.pi / duration,
        _zeta = bounce >= 0 ? 1 - bounce : 1 / (1 + bounce),
        settlingSeconds = _settle(2 * math.pi / duration, bounce >= 0 ? 1 - bounce : 1 / (1 + bounce));

  final double duration;
  final double bounce;
  final double _omega;
  final double _zeta;

  /// Time until the response stays within 0.1 % of the target.
  final double settlingSeconds;

  Duration get settlingDuration => Duration(milliseconds: (settlingSeconds * 1000).round());

  static final SpringCurve smooth = SpringCurve();
  static final SpringCurve snappy = SpringCurve(bounce: 0.15);
  static final SpringCurve bouncy = SpringCurve(bounce: 0.3);
  static final SpringCurve press = SpringCurve(duration: 0.25, bounce: 0.15);
  static final SpringCurve morph = SpringCurve(duration: 0.45, bounce: 0.12);
  static final SpringCurve selection = SpringCurve(duration: 0.4, bounce: 0.2);

  static double _step(double t, double w, double z) {
    if (t <= 0) return 0;
    if (z < 1 - 1e-9) {
      final wd = w * math.sqrt(1 - z * z);
      return 1 - math.exp(-z * w * t) * (math.cos(wd * t) + (z * w / wd) * math.sin(wd * t));
    }
    if (z <= 1 + 1e-9) return 1 - math.exp(-w * t) * (1 + w * t);
    final s = math.sqrt(z * z - 1);
    final r1 = -w * (z - s), r2 = -w * (z + s);
    return 1 + (r2 * math.exp(r1 * t) - r1 * math.exp(r2 * t)) / (r1 - r2);
  }

  static double _settle(double w, double z) {
    double last = 0;
    for (double t = 0; t < 10; t += 0.0005) {
      if ((_step(t, w, z) - 1).abs() > 0.001) last = t;
    }
    return last + 0.0005;
  }

  @override
  double transformInternal(double t) => _step(t * settlingSeconds, _omega, _zeta);
}

/// Classic iOS rubber band: resistance grows with distance beyond a limit.
double rubberBand(double offset, double dimension, [double c = 0.55]) {
  if (dimension <= 0) return 0;
  final d = offset.abs();
  return offset.sign * (1 - 1 / ((d * c) / dimension + 1)) * dimension;
}

/// Concentric corner radius: shares the parent's corner centre.
double concentricRadius({required double outer, required double inset, double minimum = 0}) =>
    math.max(minimum, outer - inset);

class _SpringValue {
  _SpringValue(TickerProvider vsync, double initial)
      : controller = AnimationController.unbounded(vsync: vsync, value: initial);

  final AnimationController controller;
  double get value => controller.value;
  double get velocity => controller.velocity;

  void to(double target, SpringDescription spring) =>
      controller.animateWith(SpringSimulation(spring, controller.value, target, controller.velocity));

  void snap(double v) {
    controller.stop();
    controller.value = v;
  }

  void dispose() => controller.dispose();
}

// ─────────────────────────────────────────────────────────────────────────────
// Configuration
// ─────────────────────────────────────────────────────────────────────────────

enum GlassVariant { regular, clear }

enum GlassTone { auto, light, dark }

/// Visual tokens. Starting points tuned against iOS 26/27 — Apple publishes no values.
@immutable
class GlassStyle {
  const GlassStyle({
    this.intensity = 0.0,
    this.blurSigma = 5.0,
    this.largeBlurSigma = 13.0,
    this.saturation = 1.7,
    this.lightTint = const Color(0xFFFFFFFF),
    this.darkTint = const Color(0xFF18181B),
    this.tintAlpha = 0.16,
    this.largeTintAlpha = 0.52,
    this.clearTintAlpha = 0.04,
    this.accent = const Color(0xFF0088FF),
    this.reduceTransparency,
    this.increaseContrast,
    this.reduceMotion,
    this.liveBackdrop = true,
  });

  /// 0 = ultra clear … 1 = fully tinted (mirror the iOS/macOS 27 Liquid Glass slider in your settings).
  final double intensity;
  final double blurSigma;
  final double largeBlurSigma;
  final double saturation;
  final Color lightTint;
  final Color darkTint;
  final double tintAlpha;
  final double largeTintAlpha;
  final double clearTintAlpha;

  /// Prominent (tinted) glass color — use for the one primary action.
  final Color accent;

  /// Flutter doesn't expose Reduce Transparency: read it through a platform channel
  /// (UIAccessibility.isReduceTransparencyEnabled, NSWorkspace accessibilityDisplayShouldReduceTransparency,
  /// Windows UISettings.AdvancedEffectsEnabled == false) or an in-app switch, and pass it here.
  final bool? reduceTransparency;

  /// null → MediaQuery high contrast (iOS Increase Contrast / Android high-contrast text).
  final bool? increaseContrast;

  /// null → MediaQuery disableAnimations (Reduce Motion / Remove animations).
  final bool? reduceMotion;

  /// false: glass never reads back the screen, a full-window GPU pass per surface each frame. Under a
  /// [GlassStillBackdrop] it frosts that; elsewhere it's tint only (large glass nearly opaque), and
  /// scroll edges fade without blur. For GPUs that can't afford the readbacks at full frame rate.
  final bool liveBackdrop;

  GlassStyle copyWith({
    double? intensity,
    double? blurSigma,
    double? largeBlurSigma,
    double? saturation,
    Color? lightTint,
    Color? darkTint,
    double? tintAlpha,
    double? largeTintAlpha,
    double? clearTintAlpha,
    Color? accent,
    bool? reduceTransparency,
    bool? increaseContrast,
    bool? reduceMotion,
    bool? liveBackdrop,
  }) =>
      GlassStyle(
        intensity: intensity ?? this.intensity,
        blurSigma: blurSigma ?? this.blurSigma,
        largeBlurSigma: largeBlurSigma ?? this.largeBlurSigma,
        saturation: saturation ?? this.saturation,
        lightTint: lightTint ?? this.lightTint,
        darkTint: darkTint ?? this.darkTint,
        tintAlpha: tintAlpha ?? this.tintAlpha,
        largeTintAlpha: largeTintAlpha ?? this.largeTintAlpha,
        clearTintAlpha: clearTintAlpha ?? this.clearTintAlpha,
        accent: accent ?? this.accent,
        reduceTransparency: reduceTransparency ?? this.reduceTransparency,
        increaseContrast: increaseContrast ?? this.increaseContrast,
        reduceMotion: reduceMotion ?? this.reduceMotion,
        liveBackdrop: liveBackdrop ?? this.liveBackdrop,
      );

  @override
  bool operator ==(Object other) =>
      other is GlassStyle &&
      other.intensity == intensity &&
      other.blurSigma == blurSigma &&
      other.largeBlurSigma == largeBlurSigma &&
      other.saturation == saturation &&
      other.lightTint == lightTint &&
      other.darkTint == darkTint &&
      other.tintAlpha == tintAlpha &&
      other.largeTintAlpha == largeTintAlpha &&
      other.clearTintAlpha == clearTintAlpha &&
      other.accent == accent &&
      other.reduceTransparency == reduceTransparency &&
      other.increaseContrast == increaseContrast &&
      other.reduceMotion == reduceMotion &&
      other.liveBackdrop == liveBackdrop;

  @override
  int get hashCode => Object.hash(intensity, blurSigma, largeBlurSigma, saturation, lightTint, darkTint,
      tintAlpha, largeTintAlpha, clearTintAlpha, accent, reduceTransparency, increaseContrast, reduceMotion, liveBackdrop);
}

class GlassTheme extends InheritedWidget {
  const GlassTheme({super.key, required this.style, required super.child});

  final GlassStyle style;

  static GlassStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassTheme>()?.style ?? const GlassStyle();

  @override
  bool updateShouldNotify(GlassTheme oldWidget) => oldWidget.style != style;
}

/// Overrides the tone of small glass in a subtree (e.g., wrap bars that float over dark media).
class GlassToneScope extends InheritedWidget {
  const GlassToneScope({super.key, required this.tone, required super.child});

  final GlassTone tone;

  static GlassTone? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassToneScope>()?.tone;

  @override
  bool updateShouldNotify(GlassToneScope oldWidget) => oldWidget.tone != tone;
}

/// What lies beneath the glass below it while nothing moves there: a painter of that backdrop in
/// window coordinates (a sidebar over the window background, a page header before anything has
/// scrolled under it). Glass then frosts a cached copy instead of reading back the screen, which
/// costs a pass over the whole window every frame. Null: content can move beneath, read it live.
class GlassStillBackdrop extends InheritedWidget {
  const GlassStillBackdrop({super.key, required this.painter, required super.child});

  final CustomPainter? painter;

  static CustomPainter? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassStillBackdrop>()?.painter;

  @override
  bool updateShouldNotify(GlassStillBackdrop oldWidget) => oldWidget.painter != painter;
}

/// Resolved accessibility + intensity environment.
@immutable
class GlassEnvironment {
  const GlassEnvironment({
    required this.intensity,
    required this.reduceTransparency,
    required this.increaseContrast,
    required this.reduceMotion,
  });

  final double intensity;
  final bool reduceTransparency;
  final bool increaseContrast;
  final bool reduceMotion;

  static GlassEnvironment of(BuildContext context) {
    final style = GlassTheme.of(context);
    final rt = style.reduceTransparency ?? false;
    return GlassEnvironment(
      intensity: rt ? 1.0 : style.intensity.clamp(0.0, 1.0),
      reduceTransparency: rt,
      increaseContrast: style.increaseContrast ?? (MediaQuery.maybeHighContrastOf(context) ?? false),
      reduceMotion: style.reduceMotion ?? (MediaQuery.maybeDisableAnimationsOf(context) ?? false),
    );
  }

  static bool isDark(BuildContext context, GlassTone tone) {
    final resolved = tone == GlassTone.auto ? (GlassToneScope.maybeOf(context) ?? GlassTone.auto) : tone;
    if (resolved == GlassTone.light) return false;
    if (resolved == GlassTone.dark) return true;
    return (MediaQuery.maybePlatformBrightnessOf(context) ?? Brightness.light) == Brightness.dark;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// The material
// ─────────────────────────────────────────────────────────────────────────────

List<double> _saturationMatrix(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  return <double>[
    sr + s, sg, sb, 0, 0, //
    sr, sg + s, sb, 0, 0, //
    sr, sg, sb + s, 0, 0, //
    0, 0, 0, 1, 0,
  ];
}

/// A Liquid Glass surface: backdrop frost + saturation, tone-aware tint, rim highlight,
/// interaction glow, darkened edge and an outer-only shadow (never darkens the glass itself).
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    this.shape = const StadiumBorder(),
    this.variant = GlassVariant.regular,
    this.large = false,
    this.tint,
    this.tone = GlassTone.auto,
    this.padding,
    this.materialize = 1.0,
    this.glow = 0.0,
    this.glowCenter,
    this.frost = true,
    this.child,
  });

  /// Use capsules (StadiumBorder), circles, or RoundedSuperellipseBorder for continuous corners.
  final OutlinedBorder shape;
  final GlassVariant variant;

  /// Large surfaces (menus, sheets, sidebars): thicker, more opaque, never flip tone.
  final bool large;

  /// Prominent glass color (one primary action). Labels turn white.
  final Color? tint;
  final GlassTone tone;
  final EdgeInsetsGeometry? padding;

  /// 0 → 1 while the glass materializes (frost, tint, rim and shadow scale with it).
  final double materialize;

  /// 0 → 1 interaction glow, centred at [glowCenter] (local coordinates).
  final double glow;
  final Offset? glowCenter;

  /// False: what's beneath isn't blurred. Over smooth content (gradients, glows) a blur shows no
  /// difference, while reading back the screen for it costs a pass over the whole window.
  final bool frost;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final style = GlassTheme.of(context);
    final env = GlassEnvironment.of(context);
    final dark = !large && variant == GlassVariant.regular
        ? GlassEnvironment.isDark(context, tone)
        : (large && GlassEnvironment.isDark(context, tone));
    final m = materialize.clamp(0.0, 1.0);

    late Color base;
    late double alpha;
    late double sigma;
    late Color ink;
    if (tint != null) {
      base = tint!;
      alpha = 0.64 + 0.24 * env.intensity;
      sigma = style.blurSigma;
      ink = const Color(0xFFFFFFFF);
    } else if (variant == GlassVariant.clear) {
      base = style.lightTint;
      alpha = style.clearTintAlpha + (0.88 - style.clearTintAlpha) * env.intensity;
      sigma = 1 + 5 * env.intensity;
      ink = const Color(0xFFFFFFFF);
    } else {
      base = dark ? style.darkTint : style.lightTint;
      final a0 = large ? style.largeTintAlpha : style.tintAlpha + (dark ? 0.08 : 0);
      alpha = a0 + (0.88 - a0) * env.intensity;
      sigma = (large ? style.largeBlurSigma : style.blurSigma) * (1 + 0.5 * env.intensity);
      ink = dark ? const Color(0xFFFFFFFF) : const Color(0xFF0C0C0E);
    }
    if (env.reduceTransparency) {
      alpha = math.max(alpha, 0.9);
      sigma = math.max(sigma, 15);
    }
    final still = GlassStillBackdrop.of(context);
    // Without a still backdrop and without readbacks, large glass (menus, sheets, dialogs) would
    // show sharp content through it: make it nearly opaque instead.
    final frosted = frost && (still != null || style.liveBackdrop);
    if (frost && !frosted && large) alpha = math.max(alpha, 0.9);

    Widget content = Padding(
      padding: padding ?? EdgeInsets.zero,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: ink),
        child: IconTheme.merge(
          data: IconThemeData(color: ink),
          // Glass on this glass has this glass beneath it, not the still backdrop.
          child: GlassStillBackdrop(painter: null, child: child ?? const SizedBox.shrink()),
        ),
      ),
    );

    if (env.increaseContrast) {
      final border = tint != null ? const Color(0x00000000) : ink;
      return DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape.copyWith(side: BorderSide(color: border, width: 1.5)),
          color: (tint ?? base).withValues(alpha: 0.97),
        ),
        child: content,
      );
    }

    final textDirection = Directionality.maybeOf(context);
    // Glass that hasn't materialized (a switch thumb at rest) neither clips nor reads the screen.
    final visible = m > 0.001;
    return CustomPaint(
      painter: _OuterPainter(shape: shape, textDirection: textDirection, strength: m, large: large),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape, textDirection: textDirection),
        clipBehavior: visible ? Clip.antiAlias : Clip.none,
        child: _GlassBackdrop(
          frost: visible && frosted
              ? ui.ImageFilter.compose(
                  outer: ColorFilter.matrix(_saturationMatrix(1 + (style.saturation - 1) * m)),
                  inner: ui.ImageFilter.blur(sigmaX: sigma * m, sigmaY: sigma * m, tileMode: ui.TileMode.clamp),
                )
              : null,
          blurReach: 3 * sigma * m,
          stillBackdrop: still,
          backdropKey: still == null ? BackdropGroup.of(context)?.backdropKey : null,
          windowSize: still == null ? null : MediaQuery.sizeOf(context),
          cornerRadius: _cornerRadius(shape),
          // Lensing fades out under Reduce Transparency, like the system's.
          depth: env.reduceTransparency ? 0 : (large ? 20.0 : 14.0) * m,
          devicePixelRatio: MediaQuery.maybeDevicePixelRatioOf(context) ?? 1,
          scrollPosition: Scrollable.maybeOf(context)?.position,
          child: CustomPaint(
            painter: _GlassPainter(
              shape: shape,
              textDirection: textDirection,
              fill: base.withValues(alpha: alpha * m),
              rim: (dark ? 0.85 : 1.0) * m,
              large: large,
              glow: glow,
              glowCenter: glowCenter,
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

class _GlassPainter extends CustomPainter {
  _GlassPainter({
    required this.shape,
    required this.textDirection,
    required this.fill,
    required this.rim,
    required this.glow,
    required this.glowCenter,
    this.large = false,
  });

  final OutlinedBorder shape;
  final TextDirection? textDirection;
  final Color fill;
  final double rim;
  final double glow;
  final Offset? glowCenter;
  final bool large;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final path = shape.getOuterPath(rect, textDirection: textDirection);
    if (fill.a > 0) canvas.drawPath(path, Paint()..color = fill);

    if (glow > 0.001) {
      final c = glowCenter ?? rect.center;
      final radius = (size.longestSide * 1.15).clamp(24.0, 600.0);
      final paint = Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(
          c,
          radius,
          <Color>[
            const Color(0xFFFFFFFF).withValues(alpha: 0.42 * glow),
            const Color(0xFFFFFFFF).withValues(alpha: 0.14 * glow),
            const Color(0x00FFFFFF),
          ],
          const <double>[0, 0.45, 1],
        );
      canvas.drawPath(path, paint);
    }

    if (rim > 0.001) {
      // Sheen: light caught by the curved top of the glass.
      final sheenHeight = math.min(size.height * 0.5, large ? 90.0 : 28.0);
      canvas.save();
      canvas.clipPath(path);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, sheenHeight),
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, sheenHeight), <Color>[
            const Color(0xFFFFFFFF).withValues(alpha: 0.13 * rim),
            const Color(0x00FFFFFF),
          ]),
      );
      // Inner glow along the rim: the glass is thickest at its edge. Plain strokes stepping down
      // inward, widest and faintest first: a blurred stroke costs an offscreen blur every frame.
      final steps = large ? _rimGlowLarge : _rimGlow;
      for (var i = steps.length - 1; i >= 0; i--) {
        canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4.0 * (i + 1)
            ..color = const Color(0xFFFFFFFF).withValues(alpha: steps[i] * rim),
        );
      }
      canvas.restore();
      final ring = shape.getOuterPath(rect.deflate(0.5), textDirection: textDirection);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        // Specular: bright toward the light (top), dim on the sides, a second catch at the bottom.
        // Kept thin and soft: a hairline catch of light, not a drawn outline.
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          <Color>[
            const Color(0xFFFFFFFF).withValues(alpha: 0.70 * rim),
            const Color(0xFFFFFFFF).withValues(alpha: 0.18 * rim),
            const Color(0xFFFFFFFF).withValues(alpha: 0.05 * rim),
            const Color(0xFFFFFFFF).withValues(alpha: (large ? 0.20 : 0.34) * rim),
          ],
          const <double>[0, 0.32, 0.58, 1],
        );
      canvas.drawPath(ring, paint);
    }
  }

  @override
  bool shouldRepaint(_GlassPainter old) =>
      old.fill != fill ||
      old.rim != rim ||
      old.glow != glow ||
      old.glowCenter != glowCenter ||
      old.shape != shape ||
      old.large != large;
}

/// Alpha of each rim-glow stroke, reaching 2, 4, 6 … px inside the glass: together they trace a
/// white stroke of 5.5 % (6 px wide, or 10 px on large glass) under a σ 4 blur, sampled every 2 px.
const _rimGlow = [0.0055, 0.0081, 0.0073, 0.0048, 0.0036];
const _rimGlowLarge = [0.0058, 0.0096, 0.0103, 0.0082, 0.005, 0.0037];

/// Corner radius of a glass shape, or null for a capsule/circle (half the short side).
double? _cornerRadius(OutlinedBorder shape) => switch (shape) {
      RoundedSuperellipseBorder(:final borderRadius) => borderRadius.resolve(TextDirection.ltr).topLeft.x,
      RoundedRectangleBorder(:final borderRadius) => borderRadius.resolve(TextDirection.ltr).topLeft.x,
      _ => null,
    };

/// Loads the refraction shader. Call once before runApp; without it (or off Impeller) glass is frost only.
abstract final class GlassRefraction {
  static ui.FragmentProgram? _program;

  static Future<void> load() async {
    // Android: each lens reads back the whole screen once more every frame, which mid-range phones
    // can't afford, and at phone size the bend barely shows.
    if (defaultTargetPlatform == TargetPlatform.android ||
        !ui.ImageFilter.isShaderFilterSupported ||
        !const bool.fromEnvironment('GLASS_LENS', defaultValue: true)) {
      return;
    }
    try {
      _program = await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
    } on Object {
      // Frost only.
    }
  }
}

/// The backdrop of a glass surface: frost (blur + saturation) followed by rim lensing.
class _GlassBackdrop extends SingleChildRenderObjectWidget {
  const _GlassBackdrop({
    required this.frost,
    required this.blurReach,
    required this.stillBackdrop,
    required this.backdropKey,
    required this.windowSize,
    required this.cornerRadius,
    required this.depth,
    required this.devicePixelRatio,
    this.scrollPosition,
    super.child,
  });

  /// Null: nothing behind the content.
  final ui.ImageFilter? frost;

  /// How far around the glass the frost's blur samples.
  final double blurReach;
  final CustomPainter? stillBackdrop;
  final BackdropKey? backdropKey;
  final Size? windowSize;
  final double? cornerRadius;
  final double depth;
  final double devicePixelRatio;
  final ScrollPosition? scrollPosition;

  @override
  _RenderGlassBackdrop createRenderObject(BuildContext context) => _RenderGlassBackdrop(
        frost,
        stillBackdrop,
        backdropKey,
        blurReach,
        windowSize,
        cornerRadius,
        depth,
        devicePixelRatio,
        scrollPosition,
      );

  @override
  void updateRenderObject(BuildContext context, _RenderGlassBackdrop renderObject) => renderObject
    ..frost = frost
    ..stillBackdrop = stillBackdrop
    ..backdropKey = backdropKey
    ..blurReach = blurReach
    ..windowSize = windowSize
    ..cornerRadius = cornerRadius
    ..lensDepth = depth
    ..devicePixelRatio = devicePixelRatio
    ..scrollPosition = scrollPosition
    ..schedulePositionCheck();
}

class _RenderGlassBackdrop extends RenderProxyBox {
  _RenderGlassBackdrop(
    this._frost,
    this._still,
    this._backdropKey,
    this._blurReach,
    this._windowSize,
    this._cornerRadius,
    this._lensDepth,
    this._devicePixelRatio,
    this._scrollPosition,
  );

  ui.ImageFilter? _frost;
  set frost(ui.ImageFilter? value) {
    if (_frost == value) return;
    final was = _readsScreen;
    _frost = value;
    if (_readsScreen != was) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  CustomPainter? _still;
  set stillBackdrop(CustomPainter? value) {
    if (_still == value) return;
    final was = _readsScreen;
    _still = value;
    if (_readsScreen != was) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  BackdropKey? _backdropKey;
  set backdropKey(BackdropKey? value) {
    if (_backdropKey == value) return;
    _backdropKey = value;
    markNeedsPaint();
  }

  ScrollPosition? _scrollPosition;
  set scrollPosition(ScrollPosition? value) {
    if (identical(_scrollPosition, value)) return;
    if (attached) _scrollPosition?.removeListener(_onScrollPositionChanged);
    _scrollPosition = value;
    if (attached) _scrollPosition?.addListener(_onScrollPositionChanged);
  }

  double _blurReach = 0;
  double get blurReach => _blurReach;
  set blurReach(double value) {
    if (_blurReach == value) return;
    _blurReach = value;
    markNeedsPaint();
  }

  Size? _windowSize;
  Size? get windowSize => _windowSize;
  set windowSize(Size? value) {
    if (_windowSize == value) return;
    _windowSize = value;
    markNeedsPaint();
  }

  double? _cornerRadius;
  double? get cornerRadius => _cornerRadius;
  set cornerRadius(double? value) {
    if (_cornerRadius == value) return;
    _cornerRadius = value;
    markNeedsPaint();
  }

  double _lensDepth = 0;
  double get lensDepth => _lensDepth;
  set lensDepth(double value) {
    if (_lensDepth == value) return;
    _lensDepth = value;
    markNeedsPaint();
  }

  double _devicePixelRatio = 1;
  double get devicePixelRatio => _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  ui.FragmentShader? _shader;
  Offset? _paintedAt;
  bool _positionCheckScheduled = false;

  /// Live glass reads back what's painted beneath it, which costs a pass over the whole window.
  bool get _readsScreen => _frost != null && _still == null;

  /// Whether this backdrop's visual output depends on its global screen position.
  bool get _positionSensitive =>
      _frost != null && (_still != null || (GlassRefraction._program != null && lensDepth >= 0.5));

  @override
  bool get alwaysNeedsCompositing => _readsScreen;

  void _onScrollPositionChanged() {
    schedulePositionCheck();
  }

  /// Schedules a single post-frame check (never a self-rearming loop) when layout, scroll,
  /// or widget updates may have moved the glass in global coordinates.
  void schedulePositionCheck() {
    if (!attached || !_positionSensitive || _positionCheckScheduled) return;
    _positionCheckScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback(_checkPosition);
  }

  void _checkPosition(Duration _) {
    _positionCheckScheduled = false;
    if (!attached || !hasSize || !_positionSensitive) return;
    final origin = localToGlobal(Offset.zero);
    if (_paintedAt != null && origin != _paintedAt) {
      markNeedsPaint();
    }
  }

  /// The lens, or null when there's no shader (frost only).
  ui.ImageFilter? _lens() {
    final program = GlassRefraction._program;
    if (program == null || lensDepth < 0.5 || !hasSize) return null;
    final shader = _shader ??= program.fragmentShader();
    // The shader works in window pixels; it also handles an input cropped to the glass's bounds.
    final origin = localToGlobal(Offset.zero) * devicePixelRatio;
    final w = size.width * devicePixelRatio, h = size.height * devicePixelRatio;
    final radius = (cornerRadius ?? size.shortestSide / 2) * devicePixelRatio;
    final band = math.min(22.0, size.shortestSide / 2.5) * devicePixelRatio;
    shader
      ..setFloat(2, origin.dx)
      ..setFloat(3, origin.dy)
      ..setFloat(4, w)
      ..setFloat(5, h)
      ..setFloat(6, radius)
      ..setFloat(7, band)
      ..setFloat(8, lensDepth * devicePixelRatio);
    return ui.ImageFilter.shader(shader);
  }

  final _lensLayer = LayerHandle<BackdropFilterLayer>();

  // Frost and lens are two backdrop passes: a blur pads its output, which would shift the lens's
  // coordinates; on its own the lens gets exactly the glass's bounds.
  @override
  void paint(PaintingContext context, Offset offset) {
    _paintedAt = localToGlobal(Offset.zero);
    final frost = _frost;
    if (frost == null || _still != null) {
      layer = null;
      _lensLayer.layer = null;
      if (frost != null) _paintStill(context.canvas, offset, frost);
      return super.paint(context, offset);
    }
    final frostLayer = (layer as BackdropFilterLayer?) ?? BackdropFilterLayer();
    frostLayer
      ..filter = frost
      ..backdropKey = _backdropKey;
    layer = frostLayer;
    final lens = _lens();
    context.pushLayer(frostLayer, (context, offset) {
      if (lens == null) {
        _lensLayer.layer = null;
        return super.paint(context, offset);
      }
      final lensLayer = _lensLayer.layer ?? BackdropFilterLayer();
      lensLayer.filter = lens;
      _lensLayer.layer = lensLayer;
      context.pushLayer(lensLayer, super.paint, offset);
    }, offset);
  }

  ui.Image? _stillImage;
  Object? _stillKey;

  /// Still glass: the frosted backdrop is rendered once into an image and redrawn from it.
  // shortcut: no rim lensing on still glass; over a smooth window background it doesn't show.
  // Run the lens shader over the cached image if the backdrop ever gets detail.
  void _paintStill(Canvas canvas, Offset offset, ui.ImageFilter frost) {
    if (size.isEmpty) return;
    final origin = _paintedAt!;
    final window = windowSize ?? size;
    final key = (frost, _still, origin, size, window, devicePixelRatio, blurReach);
    if (_stillImage == null || key != _stillKey) {
      final recorder = ui.PictureRecorder();
      final still = Canvas(recorder)
        ..scale(devicePixelRatio)
        ..translate(-origin.dx, -origin.dy)
        // Reaches as far as the blur samples, and clamps at the window's edges like a live backdrop.
        ..saveLayer((origin & size).inflate(blurReach).intersect(Offset.zero & window), Paint()..imageFilter = frost);
      _still!.paint(still, window);
      still.restore();
      final picture = recorder.endRecording();
      _stillImage?.dispose();
      _stillImage =
          picture.toImageSync((size.width * devicePixelRatio).ceil(), (size.height * devicePixelRatio).ceil());
      picture.dispose();
      _stillKey = key;
    }
    final image = _stillImage!;
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      offset & Size(image.width / devicePixelRatio, image.height / devicePixelRatio),
      Paint(),
    );
  }

  @override
  void performLayout() {
    super.performLayout();
    markNeedsPaint();
    schedulePositionCheck();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _scrollPosition?.addListener(_onScrollPositionChanged);
    schedulePositionCheck();
  }

  @override
  void detach() {
    _scrollPosition?.removeListener(_onScrollPositionChanged);
    _positionCheckScheduled = false;
    super.detach();
  }

  @override
  void dispose() {
    _scrollPosition?.removeListener(_onScrollPositionChanged);
    _lensLayer.layer = null;
    _shader?.dispose();
    _stillImage?.dispose();
    super.dispose();
  }
}

/// Shadow + darkened edge painted only *outside* the shape, so translucent glass stays clean.
class _OuterPainter extends CustomPainter {
  _OuterPainter({required this.shape, required this.textDirection, required this.strength, required this.large});

  final OutlinedBorder shape;
  final TextDirection? textDirection;
  final double strength;
  final bool large;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength <= 0.001) return;
    final rect = Offset.zero & size;
    final path = shape.getOuterPath(rect, textDirection: textDirection);
    // Even-odd fill cuts the shape out without a path boolean, which is slow to compute every paint.
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(80))
      ..addPath(path, Offset.zero);
    canvas.save();
    canvas.clipPath(outside);
    // Large glass (sidebars) sits a few points from the window edge: a long, low shadow would pool
    // in that gap as a dark band, so it stays tight and faint.
    final dy = large ? 2.0 : 6.0;
    final sigma = large ? 8.0 : 10.0;
    canvas.drawPath(
      path.shift(Offset(0, dy)),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: (large ? 0.08 : 0.13) * strength)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma),
    );
    canvas.drawPath(
      shape.getOuterPath(rect.inflate(0.375), textDirection: textDirection),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75
        ..color = const Color(0xFF000000).withValues(alpha: 0.09 * strength),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterPainter old) => old.strength != strength || old.shape != shape || old.large != large;
}

// ─────────────────────────────────────────────────────────────────────────────
// Touch response
// ─────────────────────────────────────────────────────────────────────────────

typedef GlassInteractiveBuilder = Widget Function(BuildContext context, double glow, Offset? glowCenter);

/// Instant flex (scale-up), glow from the finger, gel stretch toward a drag, bouncy release.
/// Keyboard/switch-control activation via [FocusableActionDetector].
class GlassInteractive extends StatefulWidget {
  const GlassInteractive({
    super.key,
    required this.builder,
    this.onTap,
    this.enabled = true,
    this.stretch = true,
    this.scale,
    this.semanticLabel,
  });

  final GlassInteractiveBuilder builder;
  final VoidCallback? onTap;
  final bool enabled;
  final bool stretch;

  /// Growth on press (0.06 = 6 %). Defaults to ~6 logical px, clamped to 3–8 %.
  final double? scale;
  final String? semanticLabel;

  @override
  State<GlassInteractive> createState() => _GlassInteractiveState();
}

class _GlassInteractiveState extends State<GlassInteractive> with TickerProviderStateMixin {
  late final _SpringValue _press = _SpringValue(this, 0);
  late final _SpringValue _glow = _SpringValue(this, 0);
  late final _SpringValue _tx = _SpringValue(this, 0);
  late final _SpringValue _ty = _SpringValue(this, 0);
  late final _SpringValue _sx = _SpringValue(this, 1);
  late final _SpringValue _sy = _SpringValue(this, 1);
  Offset? _down;
  Offset? _glowCenter;
  Size _size = Size.zero;
  double _growth = 0.06;
  bool _focused = false;

  @override
  void dispose() {
    for (final s in [_press, _glow, _tx, _ty, _sx, _sy]) {
      s.dispose();
    }
    super.dispose();
  }

  SpringDescription _spring(SpringDescription s) => GlassSprings.resolve(context, s);

  void _onDown(PointerDownEvent e) {
    if (!widget.enabled) return;
    final box = context.findRenderObject() as RenderBox?;
    _size = box?.size ?? Size.zero;
    final big = math.max(_size.width, _size.height);
    _growth = widget.scale ?? (big > 0 ? (6 / big).clamp(0.03, 0.08) : 0.06);
    _down = e.localPosition;
    setState(() => _glowCenter = e.localPosition);
    final reduce = GlassEnvironment.of(context).reduceMotion;
    _press.to(reduce ? 0 : 1, _spring(GlassSprings.press));
    _glow.to(1, _spring(GlassSprings.press));
  }

  void _onMove(PointerMoveEvent e) {
    if (_down == null) return;
    // A finger that moves past the touch slop is scrolling the page, not pressing this control:
    // let go, so labels don't squash and stretch under every scroll.
    if (e.kind == PointerDeviceKind.touch && (e.localPosition - _down!).distance > kTouchSlop) {
      _onUp();
      return;
    }
    setState(() => _glowCenter = e.localPosition);
    if (!widget.stretch || GlassEnvironment.of(context).reduceMotion) return;
    final d = e.localPosition - _down!;
    final big = math.max(_size.width, _size.height);
    final amount = big > 0 ? (d.distance / big).clamp(0.0, 1.0) * 0.08 : 0.0;
    final horizontal = d.dx.abs() >= d.dy.abs();
    final spring = _spring(GlassSprings.drag);
    _tx.to(rubberBand(d.dx, _size.width) * 0.3, spring);
    _ty.to(rubberBand(d.dy, _size.height) * 0.3, spring);
    _sx.to(horizontal ? 1 + amount : 1 - amount / 2, spring);
    _sy.to(horizontal ? 1 - amount / 2 : 1 + amount, spring);
  }

  void _onUp([PointerEvent? _]) {
    if (_down == null) return;
    _down = null;
    final spring = _spring(GlassSprings.release);
    _press.to(0, spring);
    _glow.to(0, spring);
    _tx.to(0, spring);
    _ty.to(0, spring);
    _sx.to(1, spring);
    _sy.to(1, spring);
  }

  @override
  Widget build(BuildContext context) {
    final animation = Listenable.merge(
        [_press.controller, _glow.controller, _tx.controller, _ty.controller, _sx.controller, _sy.controller]);
    final interactive = Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: GestureDetector(
        behavior: widget.onTap != null ? HitTestBehavior.opaque : HitTestBehavior.deferToChild,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            final s = 1 + _press.value * _growth;
            return Transform.translate(
              offset: Offset(_tx.value, _ty.value),
              child: Transform.scale(
                scaleX: s * _sx.value,
                scaleY: s * _sy.value,
                child: widget.builder(context, _glow.value.clamp(0.0, 1.0), _glowCenter),
              ),
            );
          },
        ),
      ),
    );
    if (widget.onTap == null) return interactive;
    final focusColor = GlassTheme.of(context).accent;
    return Semantics(
      button: true,
      enabled: widget.enabled,
      label: widget.semanticLabel,
      child: FocusableActionDetector(
        enabled: widget.enabled,
        mouseCursor: widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (f) {
          if (_focused != f) setState(() => _focused = f);
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            widget.onTap?.call();
            return null;
          }),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(onInvoke: (_) {
            widget.onTap?.call();
            return null;
          }),
        },
        child: Container(
          decoration: _focused
              ? ShapeDecoration(
                  shape: StadiumBorder(side: BorderSide(color: focusColor, width: 2)),
                )
              : null,
          padding: _focused ? const EdgeInsets.all(2) : EdgeInsets.zero,
          child: interactive,
        ),
      ),
    );
  }
}

/// A glass button. Use [GlassButton.icon] for 44 pt circular icon buttons.
class GlassButton extends StatelessWidget {
  const GlassButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.prominent = false,
    this.variant = GlassVariant.regular,
    this.shape = const StadiumBorder(),
    this.padding = const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    this.semanticLabel,
    this.tone = GlassTone.auto,
  });

  factory GlassButton.icon({
    Key? key,
    required VoidCallback? onPressed,
    required Widget icon,
    required String semanticLabel,
    bool prominent = false,
    GlassVariant variant = GlassVariant.regular,
    double size = 44,
    GlassTone tone = GlassTone.auto,
  }) =>
      GlassButton(
        key: key,
        onPressed: onPressed,
        prominent: prominent,
        variant: variant,
        shape: const CircleBorder(),
        padding: EdgeInsets.zero,
        semanticLabel: semanticLabel,
        tone: tone,
        child: SizedBox.square(dimension: size, child: Center(child: icon)),
      );

  final VoidCallback? onPressed;
  final Widget child;

  /// Tinted with the theme accent — reserve for the single primary action.
  final bool prominent;
  final GlassVariant variant;
  final OutlinedBorder shape;
  final EdgeInsetsGeometry padding;
  final String? semanticLabel;
  final GlassTone tone;

  @override
  Widget build(BuildContext context) {
    final accent = GlassTheme.of(context).accent;
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
      child: GlassInteractive(
        onTap: onPressed,
        enabled: onPressed != null,
        semanticLabel: semanticLabel,
        builder: (context, glow, center) => GlassSurface(
          shape: shape,
          variant: variant,
          tint: prominent ? accent : null,
          tone: tone,
          glow: glow,
          glowCenter: center,
          padding: padding,
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Several related actions on one shared glass background (a toolbar group).
class GlassGroup extends StatelessWidget {
  const GlassGroup({super.key, required this.children, this.tone = GlassTone.auto});

  final List<Widget> children;
  final GlassTone tone;

  @override
  Widget build(BuildContext context) => GlassInteractive(
        stretch: false,
        scale: 0.025,
        builder: (context, glow, center) => GlassSurface(
          tone: tone,
          glow: glow * 0.6,
          glowCenter: center,
          padding: const EdgeInsets.all(3),
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      );
}

/// An item inside a [GlassGroup]: 44 pt target, subtle ink highlight while pressed.
class GlassGroupItem extends StatefulWidget {
  const GlassGroupItem({super.key, required this.child, required this.onPressed, required this.semanticLabel});

  final Widget child;
  final VoidCallback? onPressed;
  final String semanticLabel;

  @override
  State<GlassGroupItem> createState() => _GlassGroupItemState();
}

class _GlassGroupItemState extends State<GlassGroupItem> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final ink = IconTheme.of(context).color ?? const Color(0xFF000000);
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: ShapeDecoration(
            shape: const StadiumBorder(),
            color: ink.withValues(alpha: _pressed ? 0.12 : 0),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Lift into glass: switch
// ─────────────────────────────────────────────────────────────────────────────

/// A switch whose thumb lifts into a glass lens while pressed (iOS 26 behaviour).
class GlassSwitch extends StatefulWidget {
  const GlassSwitch({super.key, required this.value, required this.onChanged, this.activeColor, this.semanticLabel});

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color? activeColor;
  final String? semanticLabel;

  @override
  State<GlassSwitch> createState() => _GlassSwitchState();
}

class _GlassSwitchState extends State<GlassSwitch> {
  bool _pressed = false;
  bool _focused = false;

  void _toggle() {
    widget.onChanged?.call(!widget.value);
  }

  @override
  Widget build(BuildContext context) {
    final reduce = GlassEnvironment.of(context).reduceMotion;
    final move = reduce ? Curves.easeOut : SpringCurve.bouncy;
    final moveDuration = reduce ? const Duration(milliseconds: 180) : SpringCurve.bouncy.settlingDuration;
    final lift = reduce ? Curves.easeOut : SpringCurve.press;
    final liftDuration = reduce ? const Duration(milliseconds: 180) : SpringCurve.press.settlingDuration;
    const w = 52.0, h = 28.0;
    final thumbW = _pressed ? 38.0 : 30.0, thumbH = _pressed ? 34.0 : 24.0;
    final start = widget.value ? w - thumbW - 2 : 2.0;
    final enabled = widget.onChanged != null;
    final active = widget.activeColor ?? const Color(0xFF34C759);
    final focusColor = GlassTheme.of(context).accent;

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      onTap: enabled ? _toggle : null,
      child: FocusableActionDetector(
        enabled: enabled,
        mouseCursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (f) {
          if (_focused != f) setState(() => _focused = f);
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            if (enabled) _toggle();
            return null;
          }),
          ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(onInvoke: (_) {
            if (enabled) _toggle();
            return null;
          }),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onTapCancel: () => setState(() => _pressed = false),
          onTapUp: enabled
              ? (_) {
                  setState(() => _pressed = false);
                  _toggle();
                }
              : null,
          child: SizedBox(
            width: w,
            height: h,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                if (_focused)
                  Positioned(
                    left: -3,
                    right: -3,
                    top: -3,
                    bottom: -3,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: ShapeDecoration(
                          shape: StadiumBorder(side: BorderSide(color: focusColor, width: 2)),
                        ),
                      ),
                    ),
                  ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(side: BorderSide(color: Color(0x1FFFFFFF), width: 0.8)),
                    color: widget.value ? active : const Color(0x26FFFFFF),
                  ),
                ),
                AnimatedPositionedDirectional(
                  duration: _pressed ? liftDuration : moveDuration,
                  curve: _pressed ? lift : move,
                  start: start,
                  top: (h - thumbH) / 2,
                  width: thumbW,
                  height: thumbH,
                  child: Stack(fit: StackFit.expand, children: [
                    GlassSurface(variant: GlassVariant.clear, materialize: _pressed ? 1 : 0),
                    AnimatedOpacity(
                      opacity: _pressed ? 0 : 1,
                      duration: const Duration(milliseconds: 140),
                      child: const DecoratedBox(
                        decoration: ShapeDecoration(
                          shape: StadiumBorder(),
                          color: Color(0xFFFFFFFF),
                          shadows: [BoxShadow(color: Color(0x2E000000), blurRadius: 6, offset: Offset(0, 2))],
                        ),
                      ),
                    ),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Floating tab bar with selection lens, accessory, search button, minimize
// ─────────────────────────────────────────────────────────────────────────────

@immutable
class GlassTabItem {
  const GlassTabItem({required this.icon, required this.label});
  final Widget icon;
  final String label;
}

/// Feed scroll notifications; becomes true while scrolling down, false on scroll up / near the top.
class GlassScrollMinimizer extends ValueNotifier<bool> {
  GlassScrollMinimizer({this.down = 32, this.up = 12, this.top = 10}) : super(false);

  final double down, up, top;
  double _travel = 0;

  /// Use as `NotificationListener<ScrollNotification>(onNotification: minimizer.handle, …)`.
  bool handle(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical || n is! ScrollUpdateNotification) return false;
    final dy = n.scrollDelta ?? 0;
    if (n.metrics.pixels < top) {
      _travel = 0;
      value = false;
      return false;
    }
    if (dy != 0 && dy.sign != _travel.sign) _travel = 0;
    _travel += dy;
    if (_travel > down) value = true;
    if (_travel < -up) value = false;
    return false;
  }
}

class GlassTabBar extends StatefulWidget {
  const GlassTabBar({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.minimized = false,
    this.accessory,
    this.trailing,
    this.selectedColor,
    this.tone = GlassTone.auto,
  });

  /// Two to five items work best.
  final List<GlassTabItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  /// Minimized: only the selected tab remains; [accessory] moves inline (iOS 26 behaviour).
  final bool minimized;

  /// Optional persistent accessory (mini player, global status) — content inside a glass capsule.
  final Widget? accessory;

  /// Optional separate trailing button (e.g., a search button) — a widget such as GlassButton.icon.
  final Widget? trailing;
  final Color? selectedColor;
  final GlassTone tone;

  @override
  State<GlassTabBar> createState() => _GlassTabBarState();
}

class _GlassTabBarState extends State<GlassTabBar> with TickerProviderStateMixin {
  // Lens position in *slot units* (0 … n-1), so layout changes never need a snap during build.
  late final _SpringValue _x = _SpringValue(this, widget.selectedIndex.toDouble());
  late final _SpringValue _lift = _SpringValue(this, 0);
  bool _dragging = false;

  static const double _gap = 10, _barH = 62, _miniH = 52, _accH = 52, _inset = 4;

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex && !_dragging) {
      _x.to(widget.selectedIndex.toDouble(), GlassSprings.resolve(context, GlassSprings.selection));
    }
  }

  @override
  void dispose() {
    _x.dispose();
    _lift.dispose();
    super.dispose();
  }

  Widget _tabs(BuildContext context, double barWidth) {
    final n = widget.items.length;
    final inner = math.max(0.0, barWidth - _inset * 2);
    final slot = inner / n;
    final selected = widget.selectedColor ?? GlassTheme.of(context).accent;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: (_) {
        _dragging = true;
        _lift.to(1, GlassSprings.resolve(context, GlassSprings.press));
      },
      onHorizontalDragUpdate: (d) {
        if (slot <= 0) return;
        // Slots follow the reading direction: in RTL the first tab is on the right.
        final dx = Directionality.of(context) == TextDirection.rtl ? -d.delta.dx : d.delta.dx;
        _x.to((_x.value + dx / slot).clamp(0.0, n - 1.0), GlassSprings.resolve(context, GlassSprings.drag));
      },
      onHorizontalDragEnd: (_) {
        _dragging = false;
        final i = _x.value.round().clamp(0, n - 1);
        _x.to(i.toDouble(), GlassSprings.resolve(context, GlassSprings.bouncy));
        _lift.to(0, GlassSprings.resolve(context, GlassSprings.release));
        if (i != widget.selectedIndex) widget.onSelected(i);
      },
      child: Padding(
        padding: const EdgeInsets.all(_inset),
        child: Stack(clipBehavior: Clip.none, children: [
          AnimatedBuilder(
            animation: Listenable.merge([_x.controller, _lift.controller]),
            builder: (context, _) {
              final reduce = GlassEnvironment.of(context).reduceMotion;
              final speed = (_x.velocity * slot).abs(); // px/s
              final stretch = reduce ? 1.0 : 1 + math.min(speed / 3000, 0.25);
              final lift = 1 + 0.14 * _lift.value;
              final ink = IconTheme.of(context).color ?? const Color(0xFF000000);
              // Reaches into the bar's inset on both sides so long labels ("Subscriptions") have room;
              // on the end tabs it just touches the bar's rounded edge from inside.
              return PositionedDirectional(
                start: _x.value * slot - _inset,
                top: 0,
                bottom: 0,
                width: slot + _inset * 2,
                child: Transform.scale(
                  scaleX: lift * stretch,
                  scaleY: lift * (1 - (stretch - 1) * 0.5),
                  child: Stack(fit: StackFit.expand, children: [
                    DecoratedBox(
                      decoration: ShapeDecoration(
                        shape: StadiumBorder(
                          side: BorderSide(
                            color: ink.withValues(alpha: 0.22 * (1 - _lift.value.clamp(0.0, 1.0))),
                            width: 0.8,
                          ),
                        ),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            ink.withValues(alpha: 0.16 * (1 - _lift.value.clamp(0.0, 1.0))),
                            ink.withValues(alpha: 0.06 * (1 - _lift.value.clamp(0.0, 1.0))),
                          ],
                        ),
                      ),
                    ),
                    if (_lift.value > 0.01)
                      Opacity(
                        opacity: _lift.value.clamp(0.0, 1.0),
                        child: const GlassSurface(variant: GlassVariant.clear),
                      ),
                  ]),
                ),
              );
            },
          ),
          Row(children: [
            for (var i = 0; i < n; i++)
              Expanded(
                child: Semantics(
                  selected: i == widget.selectedIndex,
                  button: true,
                  label: widget.items[i].label,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onSelected(i),
                    child: IconTheme.merge(
                      data: IconThemeData(color: i == widget.selectedIndex ? selected : null, size: 24),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: i == widget.selectedIndex ? selected : null,
                        ),
                        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                          widget.items[i].icon,
                          const SizedBox(height: 3),
                          Text(widget.items[i].label, maxLines: 1, overflow: TextOverflow.ellipsis),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ]),
      ),
    );
  }

  Widget _minimizedTab(BuildContext context) {
    final item = widget.items[widget.selectedIndex];
    final selected = widget.selectedColor ?? GlassTheme.of(context).accent;
    return Semantics(
      button: true,
      label: item.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSelected(widget.selectedIndex), // parent should expand (minimized = false)
        child: Center(child: IconTheme.merge(data: IconThemeData(color: selected, size: 24), child: item.icon)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduce = GlassEnvironment.of(context).reduceMotion;
    final Curve curve = reduce ? Curves.easeOut : SpringCurve.smooth;
    final duration = reduce ? const Duration(milliseconds: 180) : SpringCurve.smooth.settlingDuration;
    final hasAcc = widget.accessory != null, hasTrail = widget.trailing != null;
    final m = widget.minimized;

    return LayoutBuilder(builder: (context, constraints) {
      final w = constraints.maxWidth;
      final trailSize = m ? _miniH : _barH;
      final trailW = hasTrail ? trailSize + _gap : 0.0;
      final barW = m ? 60.0 : w - trailW;
      final barH = m ? _miniH : _barH;
      final totalH = m ? _miniH : _barH + (hasAcc ? _accH + _gap : 0);
      final accLeft = m ? 60 + _gap : 0.0;
      final accW = m ? w - accLeft - trailW : w;

      return AnimatedContainer(
        duration: duration,
        curve: curve,
        height: totalH,
        child: Stack(clipBehavior: Clip.none, children: [
          if (hasAcc)
            AnimatedPositioned(
              duration: duration,
              curve: curve,
              left: accLeft,
              bottom: m ? 0 : _barH + _gap,
              width: math.max(0, accW),
              height: _accH,
              child: GlassSurface(
                tone: widget.tone,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: widget.accessory,
              ),
            ),
          AnimatedPositioned(
            duration: duration,
            curve: curve,
            left: 0,
            bottom: 0,
            width: barW,
            height: barH,
            child: GlassSurface(
              tone: widget.tone,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 200),
                child: m
                    ? KeyedSubtree(key: const ValueKey('mini'), child: _minimizedTab(context))
                    : KeyedSubtree(
                        key: const ValueKey('full'),
                        // measure the *animated* width so the lens and tabs always agree
                        child: LayoutBuilder(builder: (context, c) => _tabs(context, c.maxWidth)),
                      ),
              ),
            ),
          ),
          if (hasTrail)
            AnimatedPositioned(
              duration: duration,
              curve: curve,
              right: 0,
              bottom: 0,
              width: trailSize,
              height: trailSize,
              child: widget.trailing!,
            ),
        ]),
      );
    });
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// Scroll edge effect
// ─────────────────────────────────────────────────────────────────────────────

/// Place in a Stack above scrolling content, under floating bars.
/// Soft: progressive blur + fade (stacked bands). Hard: uniform frosted band with a hairline.
class GlassScrollEdge extends StatelessWidget {
  const GlassScrollEdge({super.key, this.top = true, this.height = 96, this.hard = false, this.color});

  final bool top;
  final double height;
  final bool hard;

  /// Usually the page background color.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dark = GlassEnvironment.isDark(context, GlassTone.auto);
    final base = color ?? (dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF));
    final align = top ? Alignment.topCenter : Alignment.bottomCenter;
    final blur = GlassTheme.of(context).liveBackdrop;

    Widget band(double fraction, double sigma) => Align(
          alignment: align,
          child: FractionallySizedBox(
            heightFactor: fraction,
            widthFactor: 1,
            child: ClipRect(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        );

    return IgnorePointer(
      child: SizedBox(
        height: height,
        child: Stack(fit: StackFit.expand, children: [
          if (hard) ...[
            if (blur) band(1, 9),
            DecoratedBox(
              decoration: BoxDecoration(
                color: base.withValues(alpha: 0.82),
                border: Border(
                  bottom: top ? const BorderSide(color: Color(0x1F000000), width: 0.5) : BorderSide.none,
                  top: top ? BorderSide.none : const BorderSide(color: Color(0x1F000000), width: 0.5),
                ),
              ),
            ),
          ] else ...[
            // Progressive blur, strongest at the edge. The bands share one read of the screen
            // (BackdropGroup), so they sit side by side and each carries the blur of the stacked
            // bands it replaces (sigmas add in quadrature: 1.5, 2.5, 3.5, 4.5).
            if (blur)
              BackdropGroup(
              child: Column(children: [
                for (final sigma in top ? const [6.4, 4.56, 2.92, 1.5] : const [1.5, 2.92, 4.56, 6.4])
                  Expanded(
                    child: ClipRect(
                      child: BackdropFilter.grouped(
                        filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
              ]),
            ),
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: top ? Alignment.topCenter : Alignment.bottomCenter,
                  end: top ? Alignment.bottomCenter : Alignment.topCenter,
                  // Without the blur, a denser fade keeps text under the edge from reading as sharp.
                  colors: [base.withValues(alpha: blur ? 0.55 : 0.85), base.withValues(alpha: 0)],
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
