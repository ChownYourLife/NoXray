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

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/gestures.dart' show PointerDeviceKind, kTouchSlop;
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Motion
// ─────────────────────────────────────────────────────────────────────────────

/// Liquid Glass motion tokens (perceptual duration + bounce, the SwiftUI model).
/// Generated values: `python3 scripts/spring.py --tokens`.
abstract final class GlassSprings {
  static SpringDescription _s(int ms, double bounce) =>
      SpringDescription.withDurationAndBounce(
          duration: Duration(milliseconds: ms), bounce: bounce);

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

  // The compact GlassButton preset uses a longer release and a separate
  // light response. Bounce is 1 minus the damping ratio.
  static final SpringDescription compactPress = _s(262, .375);
  static final SpringDescription compactRelease = _s(400, .625);
  static final SpringDescription lightOn = _s(100, 0);
  static final SpringDescription lightOff = _s(500, 0);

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

  static SpringDescription resolve(
          BuildContext context, SpringDescription spring) =>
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
        settlingSeconds = _settle(2 * math.pi / duration,
            bounce >= 0 ? 1 - bounce : 1 / (1 + bounce));

  final double duration;
  final double bounce;
  final double _omega;
  final double _zeta;

  /// Time until the response stays within 0.1 % of the target.
  final double settlingSeconds;

  Duration get settlingDuration =>
      Duration(milliseconds: (settlingSeconds * 1000).round());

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
      return 1 -
          math.exp(-z * w * t) *
              (math.cos(wd * t) + (z * w / wd) * math.sin(wd * t));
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
  double transformInternal(double t) =>
      _step(t * settlingSeconds, _omega, _zeta);
}

/// Classic iOS rubber band: resistance grows with distance beyond a limit.
double rubberBand(double offset, double dimension, [double c = 0.55]) {
  if (dimension <= 0) return 0;
  final d = offset.abs();
  return offset.sign * (1 - 1 / ((d * c) / dimension + 1)) * dimension;
}

/// Concentric corner radius: shares the parent's corner centre.
double concentricRadius(
        {required double outer, required double inset, double minimum = 0}) =>
    math.max(minimum, outer - inset);

class _SpringValue {
  _SpringValue(TickerProvider vsync, double initial)
      : controller =
            AnimationController.unbounded(vsync: vsync, value: initial);

  final AnimationController controller;
  double get value => controller.value;
  double get velocity => controller.velocity;

  void to(double target, SpringDescription spring) => controller.animateWith(
      SpringSimulation(spring, controller.value, target, controller.velocity));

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
    this.intensity = 0.5,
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
  int get hashCode => Object.hash(
      intensity,
      blurSigma,
      largeBlurSigma,
      saturation,
      lightTint,
      darkTint,
      tintAlpha,
      largeTintAlpha,
      clearTintAlpha,
      accent,
      reduceTransparency,
      increaseContrast,
      reduceMotion,
      liveBackdrop);
}

class GlassTheme extends InheritedWidget {
  const GlassTheme({super.key, required this.style, required super.child});

  final GlassStyle style;

  static GlassStyle of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassTheme>()?.style ??
      const GlassStyle();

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
  const GlassStillBackdrop(
      {super.key, required this.painter, required super.child});

  final CustomPainter? painter;

  static CustomPainter? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassStillBackdrop>()?.painter;

  @override
  bool updateShouldNotify(GlassStillBackdrop oldWidget) =>
      oldWidget.painter != painter;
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
      increaseContrast: style.increaseContrast ??
          (MediaQuery.maybeHighContrastOf(context) ?? false),
      reduceMotion: style.reduceMotion ??
          (MediaQuery.maybeDisableAnimationsOf(context) ?? false),
    );
  }

  static bool isDark(BuildContext context, GlassTone tone) {
    final resolved = tone == GlassTone.auto
        ? (GlassToneScope.maybeOf(context) ?? GlassTone.auto)
        : tone;
    if (resolved == GlassTone.light) return false;
    if (resolved == GlassTone.dark) return true;
    return (MediaQuery.maybePlatformBrightnessOf(context) ??
            Brightness.light) ==
        Brightness.dark;
  }
}

// ─────────────────────────────────────────────────────────────────────────────
// The material
// ─────────────────────────────────────────────────────────────────────────────

/// Resolved Liquid Glass material for one surface — the reference `resolveMaterial`
/// (regular/clear, dark/light, tint amount) from @moerat/liquid-glass's core/material.ts.
@immutable
class _GlassMaterial {
  const _GlassMaterial({
    required this.frost,
    required this.bezel,
    required this.pull,
    required this.dispersion,
    required this.lift,
    required this.gain,
    required this.curve,
    required this.saturation,
    required this.shine,
    required this.sheen,
    required this.hairline,
    required this.hairlineCap,
  });

  final double frost;
  final double bezel;
  final double pull;
  final double dispersion;
  final double lift;
  final double gain;
  final double curve;
  final double saturation;
  final double shine;
  final double sheen;
  final double hairline;
  final double hairlineCap;
}

_GlassMaterial _resolveGlassMaterial({
  required bool dark,
  required GlassVariant variant,
  required bool large,
  required double intensity,
  required double width,
  required double height,
}) {
  final shorter = math.max(1.0, math.min(width, height));
  if (variant == GlassVariant.clear) {
    return _GlassMaterial(
      frost: large ? 3.0 : 0.0,
      bezel: math.min(20.0, shorter * 0.36),
      pull: math.min(1.3, 120.0 / shorter),
      dispersion: 0.22,
      lift: 0.0,
      gain: 1.0,
      curve: 0.0,
      saturation: 1.0,
      shine: dark ? 0.22 : 0.165,
      sheen: dark ? 0.0825 : 0.099,
      hairline: 0.34,
      hairlineCap: dark ? 0.0 : 0.3,
    );
  }
  final t = intensity.clamp(0.0, 1.0) - 0.5;
  final range = 1.0 - (dark ? 0.3 : 0.5) * t;
  return _GlassMaterial(
    frost: 10.0 * (1.0 + 0.8 * t),
    bezel: math.min(20.0, shorter * 0.25),
    pull: math.min(1.0, 120.0 / shorter),
    dispersion: 0.0,
    lift: dark
        ? 30.0 / 255.0
        : ((128.0 / 255.0) * (1.0 + 0.5 * t)).clamp(0.0, 1.0),
    gain: (dark ? 0.83 : 0.55) * range,
    curve: (dark ? 0.405 : 0.06) * range,
    saturation: (dark ? 1.3 : 1.2) * (1.0 - 0.4 * t),
    shine: dark ? 0.275 : 0.198,
    sheen: dark ? 0.0825 : 0.099,
    hairline: dark ? 0.46 : 0.38,
    hairlineCap: dark ? 0.0 : 0.3,
  );
}

class _GlassShadow {
  const _GlassShadow(this.y, this.blur, this.alpha);
  final double y;
  final double blur;
  final double alpha;
}

/// Reference shadows: controls a faint tight drop, larger glass a softer wide one, floating
/// glass (large surfaces here) the deepest.
_GlassShadow _shadowFor(
    {required bool dark,
    required bool large,
    required double width,
    required double height}) {
  if (large) return _GlassShadow(8.0, 48.0, dark ? 0.18 : 0.12);
  final shorter = math.max(1.0, math.min(width, height));
  final panel = ((shorter - 64.0) / 96.0).clamp(0.0, 1.0);
  final sigma = 2.2 + (12.0 - 2.2) * panel;
  return _GlassShadow(
      7.0 + (8.0 - 7.0) * panel, sigma * 2.0, 0.012 + (0.06 - 0.012) * panel);
}

/// A Liquid Glass surface: the reference material — continuous corners, rim lensing with
/// clear-glass dispersion, face tone, directional rim light (shade, sheen, bevel shine),
/// hairline and shadow — with our tint and press glow.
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

  /// Large surfaces (menus, sheets, sidebars): floating look, deeper shadow, never flip tone.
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

  /// False: what's beneath isn't read. Over smooth content (gradients, glows) a blur shows no
  /// difference, while reading back the screen for it costs a pass over the whole window.
  final bool frost;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final style = GlassTheme.of(context);
    final env = GlassEnvironment.of(context);
    final dark = GlassEnvironment.isDark(context, tone);
    final m = materialize.clamp(0.0, 1.0);
    final intensity = env.intensity.clamp(0.0, 1.0);
    final ink = tint != null
        ? const Color(0xFFFFFFFF)
        : (dark ? const Color(0xFFFFFFFF) : const Color(0xFF0C0C0E));

    Widget content = Padding(
      padding: padding ?? EdgeInsets.zero,
      child: DefaultTextStyle.merge(
        style: TextStyle(color: ink),
        child: IconTheme.merge(
          data: IconThemeData(color: ink),
          // Glass on this glass has this glass beneath it, not the still backdrop.
          child: GlassStillBackdrop(
              painter: null, child: child ?? const SizedBox.shrink()),
        ),
      ),
    );

    if (env.increaseContrast || env.reduceTransparency) {
      if (m <= .001) return content;
      final border =
          tint != null || !env.increaseContrast ? const Color(0x00000000) : ink;
      final base =
          tint ?? (dark ? const Color(0xFF141C2C) : const Color(0xFFF7F8FA));
      return DecoratedBox(
        decoration: ShapeDecoration(
          shape: shape.copyWith(side: BorderSide(color: border, width: 1.5)),
          color: base.withValues(alpha: 0.97),
        ),
        child: content,
      );
    }

    final textDirection = Directionality.maybeOf(context);
    // Glass that hasn't materialized (a switch thumb at rest) neither clips nor reads the screen.
    final visible = m > 0.001;
    final still = GlassStillBackdrop.of(context);
    final readsBackdrop = frost && (still != null || style.liveBackdrop);
    final lensOn = visible &&
        readsBackdrop &&
        !env.reduceTransparency &&
        GlassRefraction._program != null;
    final frostSigma = variant == GlassVariant.clear
        ? (large ? 3.0 : 0.0)
        : 10.0 * (1.0 + 0.8 * (intensity - 0.5));
    final blurOn = visible &&
        readsBackdrop &&
        frostSigma > 0.01 &&
        !env.reduceTransparency;
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    final shaderActive = lensOn && GlassRefraction._program != null;

    // Without the shader (no readback, Android, or a GPU without shader filters) paint a
    // translucent face and the rim strokes so glass stays visible.
    final fallbackBase =
        tint ?? (dark ? const Color(0xFF162034) : const Color(0xFFF7F8FA));
    final fallbackAlpha = tint != null
        ? 0.64 + 0.24 * intensity
        : variant == GlassVariant.clear
            ? (dark ? 0.22 : 0.18)
            : large && !readsBackdrop
                ? 0.94
                : ((large ? 0.52 : 0.40) + 0.36 * intensity).clamp(0.0, 0.94);

    return CustomPaint(
      painter: _OuterPainter(
        shape: shape,
        textDirection: textDirection,
        strength: m,
        large: large,
        dark: dark,
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: shape, textDirection: textDirection),
        clipBehavior: visible ? Clip.antiAlias : Clip.none,
        child: _GlassBackdrop(
          frost: blurOn
              ? ui.ImageFilter.blur(
                  sigmaX: frostSigma * m,
                  sigmaY: frostSigma * m,
                  tileMode: ui.TileMode.clamp,
                )
              : null,
          blurReach: 3 * frostSigma * m,
          stillBackdrop: visible && readsBackdrop ? still : null,
          backdropKey:
              still == null ? BackdropGroup.of(context)?.backdropKey : null,
          windowSize: still == null ? null : MediaQuery.sizeOf(context),
          cornerRadius: _cornerRadius(shape),
          morph: shape is _MorphBorder ? shape as _MorphBorder : null,
          smoothing: _shapeSmoothing(shape),
          lensEnabled: lensOn,
          dark: dark,
          variant: variant,
          large: large,
          intensity: intensity,
          tint: tint,
          tintAlpha: tint != null ? 0.64 + 0.24 * intensity : 0.0,
          opacity: m,
          devicePixelRatio: dpr,
          scrollPosition: Scrollable.maybeOf(context)?.position,
          child: CustomPaint(
            painter: _GlassPainter(
              shape: shape,
              textDirection: textDirection,
              fill: shaderActive
                  ? const Color(0x00000000)
                  : fallbackBase.withValues(alpha: fallbackAlpha * m),
              rim: shaderActive ? 0.0 : (dark ? 0.85 : 1.0) * m,
              large: large,
              glow: glow * m,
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
      // Fallback rim for glass without a shader readback: sheen, inner glow and specular ring.
      final sheenHeight = math.min(size.height * 0.5, large ? 90.0 : 28.0);
      canvas.save();
      canvas.clipPath(path);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, size.width, sheenHeight),
        Paint()
          ..shader =
              ui.Gradient.linear(Offset.zero, Offset(0, sheenHeight), <Color>[
            const Color(0xFFFFFFFF).withValues(alpha: 0.13 * rim),
            const Color(0x00FFFFFF),
          ]),
      );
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
      final ring =
          shape.getOuterPath(rect.deflate(0.5), textDirection: textDirection);
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          <Color>[
            const Color(0xFFFFFFFF).withValues(alpha: 0.70 * rim),
            const Color(0xFFFFFFFF).withValues(alpha: 0.18 * rim),
            const Color(0xFFFFFFFF).withValues(alpha: 0.05 * rim),
            const Color(0xFFFFFFFF)
                .withValues(alpha: (large ? 0.20 : 0.34) * rim),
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
      RoundedSuperellipseBorder(:final borderRadius) =>
        borderRadius.resolve(TextDirection.ltr).topLeft.x,
      RoundedRectangleBorder(:final borderRadius) =>
        borderRadius.resolve(TextDirection.ltr).topLeft.x,
      _ => null,
    };

/// Continuous (squircle) corners for superellipse, capsule and circle shapes; circular for
/// RoundedRectangleBorder.
double _shapeSmoothing(OutlinedBorder shape) => switch (shape) {
      RoundedRectangleBorder() => 0.0,
      _ => 1.0,
    };

/// Loads the refraction shader. Call once before runApp; without it (or off Impeller) glass is
/// frost + fallback paint only.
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
      _program =
          await ui.FragmentProgram.fromAsset('shaders/liquid_glass.frag');
    } on Object {
      // Frost only.
    }
  }
}

/// The backdrop of a glass surface: frost (blur) followed by the reference glass material shader.
class _GlassBackdrop extends SingleChildRenderObjectWidget {
  const _GlassBackdrop({
    required this.frost,
    required this.blurReach,
    required this.stillBackdrop,
    required this.backdropKey,
    required this.windowSize,
    required this.cornerRadius,
    required this.morph,
    required this.smoothing,
    required this.lensEnabled,
    required this.dark,
    required this.variant,
    required this.large,
    required this.intensity,
    required this.tint,
    required this.tintAlpha,
    required this.opacity,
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
  final _MorphBorder? morph;
  final double smoothing;
  final bool lensEnabled;
  final bool dark;
  final GlassVariant variant;
  final bool large;
  final double intensity;
  final Color? tint;
  final double tintAlpha;
  final double opacity;
  final double devicePixelRatio;
  final ScrollPosition? scrollPosition;

  @override
  _RenderGlassBackdrop createRenderObject(BuildContext context) =>
      _RenderGlassBackdrop(
        frost,
        stillBackdrop,
        backdropKey,
        blurReach,
        windowSize,
        cornerRadius,
        morph,
        smoothing,
        lensEnabled,
        dark,
        variant,
        large,
        intensity,
        tint,
        tintAlpha,
        opacity,
        devicePixelRatio,
        scrollPosition,
      );

  @override
  void updateRenderObject(
          BuildContext context, _RenderGlassBackdrop renderObject) =>
      renderObject
        ..frost = frost
        ..stillBackdrop = stillBackdrop
        ..backdropKey = backdropKey
        ..blurReach = blurReach
        ..windowSize = windowSize
        ..cornerRadius = cornerRadius
        ..morph = morph
        ..smoothing = smoothing
        ..lensEnabled = lensEnabled
        ..dark = dark
        ..variant = variant
        ..large = large
        ..intensity = intensity
        ..tint = tint
        ..tintAlpha = tintAlpha
        ..opacity = opacity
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
    this._morph,
    this._smoothing,
    this._lensEnabled,
    this._dark,
    this._variant,
    this._large,
    this._intensity,
    this._tint,
    this._tintAlpha,
    this._opacity,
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
  set blurReach(double value) {
    if (_blurReach == value) return;
    _blurReach = value;
    markNeedsPaint();
  }

  Size? _windowSize;
  set windowSize(Size? value) {
    if (_windowSize == value) return;
    _windowSize = value;
    markNeedsPaint();
  }

  _MorphBorder? _morph;
  set morph(_MorphBorder? value) {
    if (_morph == value) return;
    _morph = value;
    markNeedsPaint();
  }

  double? _cornerRadius;
  set cornerRadius(double? value) {
    if (_cornerRadius == value) return;
    _cornerRadius = value;
    markNeedsPaint();
  }

  double _smoothing = 1;
  set smoothing(double value) {
    if (_smoothing == value) return;
    _smoothing = value;
    markNeedsPaint();
  }

  bool _lensEnabled = false;
  set lensEnabled(bool value) {
    if (_lensEnabled == value) return;
    final was = _readsScreen;
    _lensEnabled = value;
    if (_readsScreen != was) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  bool _dark = true;
  set dark(bool value) {
    if (_dark == value) return;
    _dark = value;
    markNeedsPaint();
  }

  GlassVariant _variant = GlassVariant.regular;
  set variant(GlassVariant value) {
    if (_variant == value) return;
    _variant = value;
    markNeedsPaint();
  }

  bool _large = false;
  set large(bool value) {
    if (_large == value) return;
    _large = value;
    markNeedsPaint();
  }

  double _intensity = 0.5;
  set intensity(double value) {
    if (_intensity == value) return;
    _intensity = value;
    markNeedsPaint();
  }

  Color? _tint;
  set tint(Color? value) {
    if (_tint == value) return;
    _tint = value;
    markNeedsPaint();
  }

  double _tintAlpha = 0;
  set tintAlpha(double value) {
    if (_tintAlpha == value) return;
    _tintAlpha = value;
    markNeedsPaint();
  }

  double _opacity = 1;
  set opacity(double value) {
    if (_opacity == value) return;
    _opacity = value;
    markNeedsPaint();
  }

  double _devicePixelRatio = 1;
  set devicePixelRatio(double value) {
    if (_devicePixelRatio == value) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  ui.FragmentShader? _shader;
  Offset? _paintedAt;
  bool _positionCheckScheduled = false;

  /// Live glass reads back what's painted beneath it, which costs a pass over the whole window.
  bool get _readsScreen => (_frost != null || _lensEnabled) && _still == null;

  /// Whether this backdrop's visual output depends on its global screen position.
  bool get _positionSensitive =>
      (_frost != null || _lensEnabled) &&
      (_still != null || (_lensEnabled && GlassRefraction._program != null));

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

  /// The material shader, or null when there's no shader (fallback paint only).
  ui.ImageFilter? _lens({bool local = false}) {
    final program = GlassRefraction._program;
    if (program == null || !_lensEnabled || !hasSize) return null;
    final shader = _shader ??= program.fragmentShader();
    final material = _resolveGlassMaterial(
      dark: _dark,
      variant: _variant,
      large: _large,
      intensity: _intensity,
      width: size.width,
      height: size.height,
    );
    final dpr = _devicePixelRatio;
    final w = size.width * dpr;
    final h = size.height * dpr;
    final origin = local ? Offset.zero : localToGlobal(Offset.zero) * dpr;
    final radius = _cornerRadius ?? size.shortestSide / 2;
    final tint = _tint;
    shader
      ..setFloat(2, origin.dx)
      ..setFloat(3, origin.dy)
      ..setFloat(4, w)
      ..setFloat(5, h)
      ..setFloat(6, radius)
      ..setFloat(7, dpr)
      ..setFloat(8, _smoothing)
      ..setFloat(9, material.bezel)
      ..setFloat(10, material.pull)
      ..setFloat(11, material.dispersion)
      ..setFloat(12, material.lift)
      ..setFloat(13, material.gain)
      ..setFloat(14, material.curve)
      ..setFloat(15, material.saturation)
      ..setFloat(16, material.shine)
      ..setFloat(17, material.sheen)
      ..setFloat(18, tint?.r ?? 0.0)
      ..setFloat(19, tint?.g ?? 0.0)
      ..setFloat(20, tint?.b ?? 0.0)
      ..setFloat(21, tint != null ? _tintAlpha : 0.0)
      ..setFloat(22, _opacity);
    // Four vec4s follow the single-surface material uniforms. A zero
    // radius disables that slot, including when the spring has settled.
    final morph = _morph;
    for (var i = 0; i < 4; i++) {
      final index = 23 + i * 4;
      if (morph == null || i >= morph.circles.length) {
        shader.setFloat(index + 2, 0);
        continue;
      }
      final circle = morph.circles[i];
      shader
        ..setFloat(
            index, morph.shift.dx + (morph.horizontal ? circle.position : 0))
        ..setFloat(index + 1,
            morph.shift.dy + (morph.horizontal ? 0 : circle.position))
        ..setFloat(index + 2, circle.radius)
        ..setFloat(index + 3, circle.merge);
    }
    return ui.ImageFilter.shader(shader);
  }

  final _lensLayer = LayerHandle<BackdropFilterLayer>();

  // Frost and material are two backdrop passes: a blur pads its output, which would shift the
  // shader's coordinates; on its own the material gets exactly the glass's bounds.
  @override
  void paint(PaintingContext context, Offset offset) {
    _paintedAt = localToGlobal(Offset.zero);
    final frost = _frost;
    if (_still != null) {
      layer = null;
      _lensLayer.layer = null;
      _paintStill(context.canvas, offset, frost);
      return super.paint(context, offset);
    }
    final lens = _lens();
    if (frost == null && lens == null) {
      layer = null;
      _lensLayer.layer = null;
      return super.paint(context, offset);
    }
    if (frost != null) {
      final frostLayer =
          (layer as BackdropFilterLayer?) ?? BackdropFilterLayer();
      frostLayer
        ..filter = frost
        ..backdropKey = _backdropKey;
      layer = frostLayer;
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
    } else {
      layer = null;
      final lensLayer = _lensLayer.layer ?? BackdropFilterLayer();
      lensLayer.filter = lens!;
      _lensLayer.layer = lensLayer;
      context.pushLayer(lensLayer, super.paint, offset);
    }
  }

  ui.Image? _stillImage;
  Object? _stillKey;

  /// Still glass: the frosted backdrop is rendered once into an image and redrawn from it,
  /// with the material shader applied to the cached image.
  void _paintStill(Canvas canvas, Offset offset, ui.ImageFilter? frost) {
    if (size.isEmpty) return;
    final origin = _paintedAt!;
    final window = _windowSize ?? size;
    final key =
        (frost, _still, origin, size, window, _devicePixelRatio, _blurReach);
    if (_stillImage == null || key != _stillKey) {
      final recorder = ui.PictureRecorder();
      final still = Canvas(recorder)
        ..scale(_devicePixelRatio)
        ..translate(-origin.dx, -origin.dy)
        // Reaches as far as the blur samples, and clamps at the window's edges like a live backdrop.
        ..saveLayer(
            (origin & size).inflate(_blurReach).intersect(Offset.zero & window),
            Paint()..imageFilter = frost);
      _still!.paint(still, window);
      still.restore();
      final picture = recorder.endRecording();
      _stillImage?.dispose();
      _stillImage = picture.toImageSync((size.width * _devicePixelRatio).ceil(),
          (size.height * _devicePixelRatio).ceil());
      picture.dispose();
      _stillKey = key;
    }
    final image = _stillImage!;
    final lens = _lens(local: true);
    final paint = lens != null ? (Paint()..imageFilter = lens) : Paint();
    canvas.drawImageRect(
      image,
      Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
      offset &
          Size(image.width / _devicePixelRatio,
              image.height / _devicePixelRatio),
      paint,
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

/// Shadow + hairline painted only *outside* the shape, so translucent glass stays clean.
class _OuterPainter extends CustomPainter {
  _OuterPainter({
    required this.shape,
    required this.textDirection,
    required this.strength,
    required this.large,
    required this.dark,
  });

  final OutlinedBorder shape;
  final TextDirection? textDirection;
  final double strength;
  final bool large;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (strength <= 0.001) return;
    final rect = Offset.zero & size;
    final path = shape.getOuterPath(rect, textDirection: textDirection);
    // Even-odd fill cuts the shape out without a path boolean, which is slow to compute every paint.
    final outside = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(rect.inflate(100))
      ..addPath(path, Offset.zero);
    canvas.save();
    canvas.clipPath(outside);
    final shadow = _shadowFor(
        dark: dark, large: large, width: size.width, height: size.height);
    canvas.drawPath(
      path.shift(Offset(0, shadow.y)),
      Paint()
        ..color =
            const Color(0xFF000000).withValues(alpha: shadow.alpha * strength)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, shadow.blur / 2),
    );
    // Hairline just outside the edge, darkest on the flanks (left/right) and clear at top and
    // bottom, like the reference `hairline`.
    final material = _resolveGlassMaterial(
      dark: dark,
      variant: GlassVariant.regular,
      large: large,
      intensity: 0.5,
      width: size.width,
      height: size.height,
    );
    final luma = dark ? 0.1 : 0.9;
    final denom = math.max(luma, 0.35);
    final side = math.min(material.hairline / denom, 0.9);
    final cap = math.min(material.hairline * material.hairlineCap / denom, 0.9);
    if (side > 0.001) {
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.7
          ..shader = ui.Gradient.sweep(
            rect.center,
            <Color>[
              const Color(0xFF000000).withValues(alpha: side * strength),
              const Color(0xFF000000).withValues(alpha: cap * strength),
              const Color(0xFF000000).withValues(alpha: side * strength),
              const Color(0xFF000000).withValues(alpha: cap * strength),
              const Color(0xFF000000).withValues(alpha: side * strength),
            ],
            const <double>[0.0, 0.25, 0.5, 0.75, 1.0],
          ),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_OuterPainter old) =>
      old.strength != strength ||
      old.shape != shape ||
      old.large != large ||
      old.dark != dark;
}

// ─────────────────────────────────────────────────────────────────────────────
// Touch response
// ─────────────────────────────────────────────────────────────────────────────

typedef GlassInteractiveBuilder = Widget Function(
    BuildContext context, double glow, Offset? glowCenter);

/// Instant flex (scale-up), glow from the finger, gel stretch toward a drag, bouncy release.
/// Keyboard/switch-control activation via [FocusableActionDetector].
class GlassInteractive extends StatefulWidget {
  const GlassInteractive({
    super.key,
    required this.builder,
    this.onTap,
    this.enabled = true,
    this.compact = false,
    this.stretch = true,
    this.scale,
    this.semanticLabel,
  });

  final GlassInteractiveBuilder builder;
  final VoidCallback? onTap;
  final bool enabled;
  final bool compact;
  final bool stretch;

  /// Growth on press (0.06 = 6 %). Defaults to ~6 logical px, clamped to 3–8 %.
  final double? scale;
  final String? semanticLabel;

  @override
  State<GlassInteractive> createState() => _GlassInteractiveState();
}

class _GlassInteractiveState extends State<GlassInteractive>
    with TickerProviderStateMixin {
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

  SpringDescription _spring(SpringDescription s) =>
      GlassSprings.resolve(context, s);

  void _onDown(PointerDownEvent e) {
    if (!widget.enabled) return;
    final box = context.findRenderObject() as RenderBox?;
    _size = box?.size ?? Size.zero;
    final big = math.max(_size.width, _size.height);
    _growth = widget.scale ??
        (widget.compact && big > 0
            ? 16 / big
            : (big > 0 ? (6 / big).clamp(0.03, 0.08) : 0.06));
    _down = e.localPosition;
    setState(() => _glowCenter = e.localPosition);
    final reduce = GlassEnvironment.of(context).reduceMotion;
    _press.to(
        reduce ? 0 : 1,
        _spring(
            widget.compact ? GlassSprings.compactPress : GlassSprings.press));
    _glow.to(
        1, _spring(widget.compact ? GlassSprings.lightOn : GlassSprings.press));
  }

  void _onMove(PointerMoveEvent e) {
    if (_down == null) return;
    // A finger that moves past the touch slop is scrolling the page, not pressing this control:
    // let go, so labels don't squash and stretch under every scroll.
    if (e.kind == PointerDeviceKind.touch &&
        (e.localPosition - _down!).distance > kTouchSlop) {
      _onUp();
      return;
    }
    setState(() => _glowCenter = e.localPosition);
    if (!widget.stretch || GlassEnvironment.of(context).reduceMotion) return;
    final d = e.localPosition - _down!;
    if (widget.compact) {
      double pull(double travel, double start, double length) {
        final inside =
            (start + travel).clamp(0.0, length) - start.clamp(0.0, length);
        return travel.sign *
            math.min(32 / math.max(1, length),
                (travel.abs() - .75 * inside.abs()) / 2000);
      }

      final x = pull(d.dx, _down!.dx, _size.width);
      final y = pull(d.dy, _down!.dy, _size.height);
      final strain = x.abs() - y.abs();
      _tx.to(x * _size.width, GlassSprings.compactPress);
      _ty.to(y * _size.height, GlassSprings.compactPress);
      _sx.to(1 + strain, GlassSprings.compactPress);
      _sy.to(1 - strain, GlassSprings.compactPress);
      return;
    }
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
    final spring = _spring(
        widget.compact ? GlassSprings.compactRelease : GlassSprings.release);
    _press.to(0, spring);
    _glow.to(0, widget.compact ? _spring(GlassSprings.lightOff) : spring);
    _tx.to(0, spring);
    _ty.to(0, spring);
    _sx.to(1, spring);
    _sy.to(1, spring);
  }

  @override
  Widget build(BuildContext context) {
    final animation = Listenable.merge([
      _press.controller,
      _glow.controller,
      _tx.controller,
      _ty.controller,
      _sx.controller,
      _sy.controller
    ]);
    final interactive = Listener(
      onPointerDown: _onDown,
      onPointerMove: _onMove,
      onPointerUp: _onUp,
      onPointerCancel: _onUp,
      child: GestureDetector(
        behavior: widget.onTap != null
            ? HitTestBehavior.opaque
            : HitTestBehavior.deferToChild,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            final s = 1 + _press.value * _growth;
            final sx = widget.compact ? s + _sx.value - 1 : s * _sx.value;
            final sy = widget.compact ? s + _sy.value - 1 : s * _sy.value;
            return Transform.translate(
              offset: widget.compact
                  ? Offset(_tx.value * sx, _ty.value * sy)
                  : Offset(_tx.value, _ty.value),
              child: Transform.scale(
                scaleX: sx,
                scaleY: sy,
                child: widget.builder(
                    context, _glow.value.clamp(0.0, 1.0), _glowCenter),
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
        mouseCursor: widget.enabled
            ? SystemMouseCursors.click
            : SystemMouseCursors.basic,
        onShowFocusHighlight: (f) {
          if (_focused != f) setState(() => _focused = f);
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            widget.onTap?.call();
            return null;
          }),
          ButtonActivateIntent:
              CallbackAction<ButtonActivateIntent>(onInvoke: (_) {
            widget.onTap?.call();
            return null;
          }),
        },
        child: Container(
          foregroundDecoration: _focused
              ? ShapeDecoration(
                  shape: StadiumBorder(
                      side: BorderSide(color: focusColor, width: 2)),
                )
              : null,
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
  const GlassGroup({
    super.key,
    required this.children,
    this.tone = GlassTone.auto,
    this.variant = GlassVariant.regular,
    this.padding = const EdgeInsets.all(3),
  });

  final List<Widget> children;
  final GlassTone tone;
  final GlassVariant variant;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) => GlassInteractive(
        stretch: false,
        scale: 0.025,
        builder: (context, glow, center) => GlassSurface(
          tone: tone,
          variant: variant,
          glow: glow * 0.6,
          glowCenter: center,
          padding: padding,
          child: Row(mainAxisSize: MainAxisSize.min, children: children),
        ),
      );
}

/// Stable-footprint morphing glass group modeled on `@moerat/liquid-glass`'s `GlassMorph`:
/// keeps the layout footprint stable while pieces spring apart or gather back into the first piece
/// inside one shared glass capsule.
class GlassMorph extends StatefulWidget {
  const GlassMorph({
    super.key,
    required this.expanded,
    required this.children,
    this.gap = 16.0,
    this.orientation = Axis.horizontal,
    this.variant = GlassVariant.regular,
    this.tone = GlassTone.auto,
    this.padding = EdgeInsets.zero,
    this.tint,
    this.floating = false,
    this.spacing = 12,
    this.diameter,
  }) : assert(diameter == null || diameter > 0);

  /// Split the first piece into the group (`true`), or gather the group back into the first piece (`false`).
  final bool expanded;
  final List<Widget> children;

  /// Distance between expanded pieces in logical pixels.
  final double gap;
  final Axis orientation;
  final GlassVariant variant;
  final GlassTone tone;
  final EdgeInsetsGeometry padding;
  final Color? tint;
  final bool floating;

  /// Set for a row of equally sized circular controls with a shared lens.
  final double? diameter;

  /// Gap at which circular controls start merging.
  final double spacing;

  @override
  State<GlassMorph> createState() => _GlassMorphState();
}

class _GlassMorphState extends State<GlassMorph>
    with SingleTickerProviderStateMixin {
  late final _spring = _SpringValue(this, widget.expanded ? 1 : 0);
  bool _reduce = false;
  double get _target => widget.expanded ? 1 : 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduce = GlassEnvironment.of(context).reduceMotion;
    if (_reduce && _spring.controller.isAnimating) _spring.snap(_target);
  }

  @override
  void didUpdateWidget(GlassMorph old) {
    super.didUpdateWidget(old);
    if (old.expanded == widget.expanded) return;
    if (_reduce) {
      _spring.snap(_target);
      return;
    }
    // Retarget the running spring with its current position and velocity.
    final omega = 2 * math.pi / (widget.expanded ? .46 : .42);
    final spring = SpringDescription.withDampingRatio(
      mass: 1,
      stiffness: omega * omega,
      ratio: widget.expanded ? .91 : .94,
    );
    _spring.controller.animateWith(SpringSimulation(
      spring,
      _spring.value,
      _target,
      _spring.velocity,
      snapToEnd: true,
      tolerance: const Tolerance(distance: .0001, velocity: .001),
    ));
  }

  @override
  void dispose() {
    _spring.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.children.isEmpty) return const SizedBox.shrink();
    final padding = widget.padding.resolve(Directionality.of(context));
    return Padding(
      padding: padding,
      child: AnimatedBuilder(
        animation: _spring.controller,
        builder: (context, _) {
          final progress = _spring.value;
          final folded = 1 - progress.clamp(0.0, 1.0);
          final scale = 1 - folded * folded;
          final fade = ((progress - .25) * 2).clamp(0.0, 1.0);
          final opacity = fade * fade * (3 - 2 * fade);
          final horizontal = widget.orientation == Axis.horizontal;
          final rtl = Directionality.of(context) == TextDirection.rtl;
          final count = widget.children.length;
          final diameter = widget.diameter;
          final centerShift = Offset((padding.right - padding.left) / 2,
              (padding.bottom - padding.top) / 2);
          final double extent = diameter == null
              ? 0
              : count * diameter + (count - 1) * widget.gap;
          // As the circles meet, draw a single refracting outline under all
          // labels. Outside the merge range each button can flex independently.
          final merged = diameter != null &&
              count > 1 &&
              count <= 4 &&
              progress > 0 &&
              scale > .001 &&
              (diameter + widget.gap) * progress - diameter * (1 + scale) / 2 <
                  widget.spacing * scale;
          final shift = centerShift * (1 - progress);
          return Stack(
              alignment: Alignment.center,
              clipBehavior: Clip.none,
              children: [
                if (merged)
                  Positioned.fill(
                    child: IgnorePointer(
                        child: GlassSurface(
                      shape: _MorphBorder(
                        horizontal: horizontal,
                        circles: [
                          for (var i = 0; i < count; i++)
                            _MorphCircle(
                              ((diameter - extent) / 2 +
                                      i * (diameter + widget.gap)) *
                                  progress *
                                  (horizontal && rtl ? -1 : 1),
                              diameter / 2 * (i == 0 ? 1 : scale),
                            ),
                        ],
                        spacing: widget.spacing * scale,
                        shift: shift,
                      ),
                      variant: widget.variant,
                      large: widget.floating,
                      tint: widget.tint,
                      tone: widget.tone,
                    )),
                  ),
                _MorphWrap(
                  progress: progress,
                  shift: shift,
                  direction: widget.orientation,
                  gap: widget.gap,
                  children: [
                    for (var i = 0; i < count; i++)
                      _piece(
                          i, i == 0 ? 1 : scale, i == 0 ? 1 : opacity, merged),
                  ],
                ),
              ]);
        },
      ),
    );
  }

  Widget _piece(int i, double scale, double opacity, bool merged) {
    final hidden = i > 0 && !widget.expanded;
    final child = widget.children[i];
    final diameter = widget.diameter;
    final content = Opacity(
        opacity: opacity,
        child: diameter == null
            ? child
            : SizedBox.square(
                dimension: diameter,
                child: child,
              ));
    return ExcludeFocus(
      excluding: hidden,
      child: ExcludeSemantics(
        excluding: hidden,
        child: IgnorePointer(
          ignoring: hidden,
          child: Transform.scale(
            scale: scale,
            child: child is GlassButton
                ? content
                : GlassInteractive(
                    enabled: !merged,
                    compact: diameter != null,
                    builder: (context, glow, center) => GlassSurface(
                      variant: widget.variant,
                      large: widget.floating,
                      tint: widget.tint,
                      tone: widget.tone,
                      glow: glow,
                      glowCenter: center,
                      materialize: merged ? 0 : 1,
                      child: content,
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Use the actual resting offsets of each run. Layout, hit testing and
/// semantics agree even on the first frame after a resize or direction change.
class _MorphWrap extends Wrap {
  const _MorphWrap({
    required this.progress,
    required this.shift,
    required super.direction,
    required double gap,
    required super.children,
  }) : super(
            spacing: gap,
            runSpacing: gap,
            alignment: WrapAlignment.center,
            runAlignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center);

  final double progress;
  final Offset shift;

  @override
  _RenderMorphWrap createRenderObject(BuildContext context) {
    final render = _RenderMorphWrap();
    updateRenderObject(context, render);
    return render;
  }

  @override
  void updateRenderObject(
      BuildContext context, covariant _RenderMorphWrap renderObject) {
    super.updateRenderObject(context, renderObject);
    renderObject.pose = (progress, shift);
  }
}

class _RenderMorphWrap extends RenderWrap {
  (double, Offset) _pose = (1, Offset.zero);

  set pose((double, Offset) value) {
    if (_pose == value) return;
    _pose = value;
    markNeedsLayout();
  }

  @override
  void performLayout() {
    super.performLayout();
    final (progress, shift) = _pose;
    if (progress == 1) return;
    for (var child = firstChild; child != null; child = childAfter(child)) {
      final data = child.parentData! as WrapParentData;
      final folded = size.center(Offset.zero) - child.size.center(Offset.zero);
      data.offset = Offset.lerp(folded, data.offset, progress)! + shift;
    }
  }
}

class _MorphCircle {
  _MorphCircle(this.position, this.radius);
  final double position;
  final double radius;
  double merge = 0;
}

/// The same tapered polynomial smooth minimum as GlassGroup. Each axial
/// cross-section is symmetric, so a single contour also works without Impeller.
class _MorphBorder extends OutlinedBorder {
  _MorphBorder(
      {required this.circles,
      required this.horizontal,
      required this.spacing,
      required this.shift,
      super.side}) {
    for (var i = 1; i < circles.length; ++i) {
      final b = circles[i];
      for (var j = 0; j < i; ++j) {
        final a = circles[j];
        final gap = (a.position - b.position).abs() - a.radius - b.radius;
        b.merge = math.max(b.merge, _mergeRadius(gap));
      }
    }
  }

  final List<_MorphCircle> circles;
  final bool horizontal;
  final double spacing;
  final Offset shift;
  final _paths = <Rect, Path>{};

  double _mergeRadius(double gap) {
    final start = spacing.clamp(0.0, 4 * 7.33);
    final maxRadius = start * 24 / 7.33;
    if (gap <= 0) return maxRadius;
    if (gap >= start) return 0;
    final pinch = start * .8;
    if (gap < pinch) {
      final t = 1 - gap / pinch;
      return 2 * gap + maxRadius * t * t;
    }
    final t = (start - gap) / (start - pinch);
    return 2 * pinch * t * t * (3 - 2 * t);
  }

  double _distance(double x, double y) {
    var d = double.infinity;
    for (final circle in circles) {
      final dx = x - circle.position;
      final next = math.sqrt(dx * dx + y * y) - circle.radius;
      final k = circle.merge;
      if (k <= .001) {
        d = math.min(d, next);
      } else {
        final h = math.max(k - (d - next).abs(), 0.0) / k;
        d = math.min(d, next) - k * h * h / 4;
      }
    }
    return d;
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      _paths.putIfAbsent(rect, () {
        final path = Path();
        final center = rect.center + shift;
        final inset = circles.first.radius - rect.shortestSide / 2;
        final half = (horizontal ? rect.width : rect.height) / 2;
        final points = <Offset>[];
        void finish() {
          if (points.isEmpty) return;
          path.addPolygon([
            for (final p in points)
              center + (horizontal ? p : Offset(p.dy, p.dx)),
            for (final p in points.reversed)
              center + (horizontal ? Offset(p.dx, -p.dy) : Offset(-p.dy, p.dx)),
          ], true);
          points.clear();
        }

        for (var x = -half; x <= half; x += .5) {
          if (_distance(x, 0) > -inset) {
            finish();
            continue;
          }
          var lo = 0.0;
          var hi = rect.shortestSide;
          // Resolve the contour to better than a tenth of a logical pixel.
          for (var i = 0; i < 10; ++i) {
            final mid = (lo + hi) / 2;
            if (_distance(x, mid) > -inset) {
              hi = mid;
            } else {
              lo = mid;
            }
          }
          points.add(Offset(x, lo));
        }
        finish();
        return path;
      });

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect.deflate(side.width));

  @override
  _MorphBorder copyWith({BorderSide? side}) => _MorphBorder(
        circles: circles,
        horizontal: horizontal,
        spacing: spacing,
        shift: shift,
        side: side ?? this.side,
      );

  @override
  ShapeBorder scale(double t) => _MorphBorder(
        circles: [
          for (final c in circles) _MorphCircle(c.position * t, c.radius * t)
        ],
        horizontal: horizontal,
        spacing: spacing * t,
        shift: shift * t,
        side: side.scale(t),
      );

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style != BorderStyle.none) {
      canvas.drawPath(getOuterPath(rect), side.toPaint());
    }
  }
}

/// An item inside a [GlassGroup]: 44 pt target, subtle ink highlight while pressed.
class GlassGroupItem extends StatefulWidget {
  const GlassGroupItem(
      {super.key,
      required this.child,
      required this.onPressed,
      required this.semanticLabel});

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
  const GlassSwitch(
      {super.key,
      required this.value,
      required this.onChanged,
      this.activeColor,
      this.semanticLabel});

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
    final moveDuration = reduce
        ? const Duration(milliseconds: 180)
        : SpringCurve.bouncy.settlingDuration;
    final lift = reduce ? Curves.easeOut : SpringCurve.press;
    final liftDuration = reduce
        ? const Duration(milliseconds: 180)
        : SpringCurve.press.settlingDuration;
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
        mouseCursor:
            enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        onShowFocusHighlight: (f) {
          if (_focused != f) setState(() => _focused = f);
        },
        actions: <Type, Action<Intent>>{
          ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) {
            if (enabled) _toggle();
            return null;
          }),
          ButtonActivateIntent:
              CallbackAction<ButtonActivateIntent>(onInvoke: (_) {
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
                          shape: StadiumBorder(
                              side: BorderSide(color: focusColor, width: 2)),
                        ),
                      ),
                    ),
                  ),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  decoration: ShapeDecoration(
                    shape: const StadiumBorder(
                        side: BorderSide(color: Color(0x1FFFFFFF), width: 0.8)),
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
                    GlassSurface(
                        variant: GlassVariant.clear,
                        materialize: _pressed ? 1 : 0),
                    AnimatedOpacity(
                      opacity: _pressed ? 0 : 1,
                      duration: const Duration(milliseconds: 140),
                      child: const DecoratedBox(
                        decoration: ShapeDecoration(
                          shape: StadiumBorder(),
                          color: Color(0xFFFFFFFF),
                          shadows: [
                            BoxShadow(
                                color: Color(0x2E000000),
                                blurRadius: 6,
                                offset: Offset(0, 2))
                          ],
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

/// A vertical tab island for desktop navigation. The parent surface owns the backdrop, so this
/// rail paints only its moving lens and keeps scrolling content out of the animation path.
@immutable
class GlassTabRailItem {
  const GlassTabRailItem({
    required this.icon,
    required this.label,
    this.trailing,
    this.shortcut,
  });

  final Widget icon;
  final String label;
  final Widget? trailing;
  final String? shortcut;
}

class GlassTabRail extends StatefulWidget {
  const GlassTabRail({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    this.selectedColor,
  });

  final List<GlassTabRailItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Color? selectedColor;

  @override
  State<GlassTabRail> createState() => _GlassTabRailState();
}

class _GlassTabRailState extends State<GlassTabRail>
    with TickerProviderStateMixin {
  static const rowHeight = 41.0;

  late final AnimationController _position = AnimationController.unbounded(
      vsync: this, value: widget.selectedIndex.toDouble());
  late final AnimationController _lift =
      AnimationController.unbounded(vsync: this, value: 0);
  bool _dragging = false;

  @override
  void didUpdateWidget(GlassTabRail old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex && !_dragging) {
      _to(widget.selectedIndex.toDouble(), GlassSprings.selection);
    }
  }

  void _to(double target, SpringDescription spring) {
    if (GlassEnvironment.of(context).reduceMotion) {
      _position.stop();
      _position.value = target;
      return;
    }
    _position.animateWith(
        SpringSimulation(spring, _position.value, target, _position.velocity));
  }

  void _pressAt(double dy) {
    if (widget.items.isEmpty) return;
    final index = (dy / rowHeight).floor().clamp(0, widget.items.length - 1);
    _to(index.toDouble(), GlassSprings.drag);
    if (GlassEnvironment.of(context).reduceMotion) return;
    _lift.animateWith(
        SpringSimulation(GlassSprings.press, _lift.value, 1, _lift.velocity));
  }

  void _release() {
    _dragging = false;
    final reduce = GlassEnvironment.of(context).reduceMotion;
    if (reduce) {
      _lift.stop();
      _lift.value = 0;
      return;
    }
    _lift.animateWith(
        SpringSimulation(GlassSprings.release, _lift.value, 0, _lift.velocity));
  }

  KeyEventResult _key(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent || widget.items.isEmpty) {
      return KeyEventResult.ignored;
    }
    final current = widget.selectedIndex.clamp(0, widget.items.length - 1);
    final next = switch (event.logicalKey) {
      LogicalKeyboardKey.arrowDown =>
        math.min(current + 1, widget.items.length - 1),
      LogicalKeyboardKey.arrowUp => math.max(current - 1, 0),
      LogicalKeyboardKey.home => 0,
      LogicalKeyboardKey.end => widget.items.length - 1,
      LogicalKeyboardKey.enter || LogicalKeyboardKey.space => current,
      _ => -1,
    };
    if (next < 0) return KeyEventResult.ignored;
    widget.onSelected(next);
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _position.dispose();
    _lift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final selected = widget.selectedColor ?? GlassTheme.of(context).accent;
    final reduce = GlassEnvironment.of(context).reduceMotion;
    final height = widget.items.length * rowHeight;
    return Focus(
      onKeyEvent: _key,
      child: Listener(
        onPointerDown: (event) => _pressAt(event.localPosition.dy),
        onPointerUp: (_) => _release(),
        onPointerCancel: (_) => _release(),
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onVerticalDragStart: (_) => _dragging = true,
          onVerticalDragUpdate: (details) {
            if (widget.items.length < 2) return;
            final raw = _position.value + details.primaryDelta! / rowHeight;
            _position.value = raw.clamp(-0.45, widget.items.length - 0.55);
          },
          onVerticalDragEnd: (_) {
            final index =
                _position.value.round().clamp(0, widget.items.length - 1);
            _to(index.toDouble(), GlassSprings.bouncy);
            _release();
            if (index != widget.selectedIndex) widget.onSelected(index);
          },
          child: SizedBox(
            height: height,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                AnimatedBuilder(
                  animation: Listenable.merge([_position, _lift]),
                  builder: (context, _) {
                    final speed = (_position.velocity * rowHeight).abs();
                    final stretch =
                        reduce ? 1.0 : 1 + math.min(speed / 3000, 0.18);
                    final lift = 1 + 0.08 * _lift.value;
                    final ink =
                        IconTheme.of(context).color ?? const Color(0xFFFFFFFF);
                    return PositionedDirectional(
                      start: 0,
                      end: 0,
                      top: _position.value * rowHeight + 1.5,
                      height: rowHeight - 3,
                      child: IgnorePointer(
                        child: Transform.scale(
                          scaleX: lift * (1 - (stretch - 1) * 0.5),
                          scaleY: lift * stretch,
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              shape: RoundedSuperellipseBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                    color: ink.withValues(alpha: 0.24),
                                    width: 0.8),
                              ),
                              gradient: LinearGradient(
                                begin: AlignmentDirectional.topCenter,
                                end: AlignmentDirectional.bottomCenter,
                                colors: [
                                  ink.withValues(alpha: 0.17),
                                  selected.withValues(alpha: 0.08),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                for (var i = 0; i < widget.items.length; i++)
                  _railItem(context, widget.items[i], i, selected),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _railItem(BuildContext context, GlassTabRailItem item, int index,
      Color selectedColor) {
    final active = index == widget.selectedIndex;
    final child = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Row(
        children: [
          IconTheme.merge(
            data: IconThemeData(
                color: active ? selectedColor : const Color(0xFFA7B1C6),
                size: 18),
            child: item.icon,
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Text(
              item.label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color:
                    active ? const Color(0xFFC5D5FA) : const Color(0xFFA7B1C6),
              ),
            ),
          ),
          if (item.trailing != null) item.trailing!,
        ],
      ),
    );
    final row = Semantics(
      selected: active,
      button: true,
      label: item.label,
      child: ExcludeFocus(
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onSelected(index),
          child: SizedBox(height: rowHeight, child: child),
        ),
      ),
    );
    return PositionedDirectional(
      start: 0,
      end: 0,
      top: index * rowHeight,
      height: rowHeight,
      child: item.shortcut == null
          ? row
          : Semantics(hint: item.shortcut, child: row),
    );
  }
}

/// Feed scroll notifications; becomes true while scrolling down, false on scroll up / near the top.
class GlassScrollMinimizer extends ValueNotifier<bool> {
  GlassScrollMinimizer({this.down = 32, this.up = 12, this.top = 10})
      : super(false);

  final double down, up, top;
  double _travel = 0;

  /// Use as `NotificationListener<ScrollNotification>(onNotification: minimizer.handle, …)`.
  bool handle(ScrollNotification n) {
    if (n.depth != 0 ||
        n.metrics.axis != Axis.vertical ||
        n is! ScrollUpdateNotification) {
      return false;
    }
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

class _GlassTabBarState extends State<GlassTabBar>
    with TickerProviderStateMixin {
  // Lens position in *slot units* (0 … n-1), so layout changes never need a snap during build.
  late final _SpringValue _x =
      _SpringValue(this, widget.selectedIndex.toDouble());
  late final _SpringValue _lift = _SpringValue(this, 0);
  bool _dragging = false;

  static const double _gap = 10,
      _barH = 62,
      _miniH = 52,
      _accH = 52,
      _inset = 4;

  @override
  void didUpdateWidget(GlassTabBar old) {
    super.didUpdateWidget(old);
    if (old.selectedIndex != widget.selectedIndex && !_dragging) {
      _x.to(widget.selectedIndex.toDouble(),
          GlassSprings.resolve(context, GlassSprings.selection));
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
        final dx = Directionality.of(context) == TextDirection.rtl
            ? -d.delta.dx
            : d.delta.dx;
        _x.to((_x.value + dx / slot).clamp(0.0, n - 1.0),
            GlassSprings.resolve(context, GlassSprings.drag));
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
              final ink =
                  IconTheme.of(context).color ?? const Color(0xFF000000);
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
                            color: ink.withValues(
                                alpha:
                                    0.22 * (1 - _lift.value.clamp(0.0, 1.0))),
                            width: 0.8,
                          ),
                        ),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            ink.withValues(
                                alpha:
                                    0.16 * (1 - _lift.value.clamp(0.0, 1.0))),
                            ink.withValues(
                                alpha:
                                    0.06 * (1 - _lift.value.clamp(0.0, 1.0))),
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
                      data: IconThemeData(
                          color: i == widget.selectedIndex ? selected : null,
                          size: 24),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: i == widget.selectedIndex ? selected : null,
                        ),
                        child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              widget.items[i].icon,
                              const SizedBox(height: 3),
                              Text(widget.items[i].label,
                                  maxLines: 1, overflow: TextOverflow.ellipsis),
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
        onTap: () => widget.onSelected(
            widget.selectedIndex), // parent should expand (minimized = false)
        child: Center(
            child: IconTheme.merge(
                data: IconThemeData(color: selected, size: 24),
                child: item.icon)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final reduce = GlassEnvironment.of(context).reduceMotion;
    final Curve curve = reduce ? Curves.easeOut : SpringCurve.smooth;
    final duration = reduce
        ? const Duration(milliseconds: 180)
        : SpringCurve.smooth.settlingDuration;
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
                    ? KeyedSubtree(
                        key: const ValueKey('mini'),
                        child: _minimizedTab(context))
                    : KeyedSubtree(
                        key: const ValueKey('full'),
                        // measure the *animated* width so the lens and tabs always agree
                        child: LayoutBuilder(
                            builder: (context, c) =>
                                _tabs(context, c.maxWidth)),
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
  const GlassScrollEdge(
      {super.key,
      this.top = true,
      this.height = 96,
      this.hard = false,
      this.color});

  final bool top;
  final double height;
  final bool hard;

  /// Usually the page background color.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final dark = GlassEnvironment.isDark(context, GlassTone.auto);
    final base =
        color ?? (dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF));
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
                  bottom: top
                      ? const BorderSide(color: Color(0x1F000000), width: 0.5)
                      : BorderSide.none,
                  top: top
                      ? BorderSide.none
                      : const BorderSide(color: Color(0x1F000000), width: 0.5),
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
                  for (final sigma in top
                      ? const [6.4, 4.56, 2.92, 1.5]
                      : const [1.5, 2.92, 4.56, 6.4])
                    Expanded(
                      child: ClipRect(
                        child: BackdropFilter.grouped(
                          filter:
                              ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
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
                  colors: [
                    base.withValues(alpha: blur ? 0.55 : 0.85),
                    base.withValues(alpha: 0)
                  ],
                ),
              ),
            ),
          ],
        ]),
      ),
    );
  }
}
