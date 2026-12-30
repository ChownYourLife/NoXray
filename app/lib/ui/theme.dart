import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../l10n/l10n.dart';
import 'liquid_glass.dart';

/// NoXray's look, from the NoDelay identity: calm grey-navy for the interface (easy on the eyes
/// in long sessions) and the logo's exact colours for the fox and for charts.
/// Blue means "through the proxy", orange means "direct".
class NX {
  /// Liquid Glass is the default look; build the classic one with `--dart-define=LIQUID_GLASS=false`.
  static const glass = bool.fromEnvironment('LIQUID_GLASS', defaultValue: true);

  /// Android and Windows: reading back the screen for glass each frame, or redrawing screen-sized
  /// gradients, costs more than a 120 Hz (or a slow GPU's 60 Hz) frame allows. Glass frosts cached
  /// copies of the window background there instead. `--dart-define=FRUGAL_GPU=true|false` forces it,
  /// to compare both paths on one machine.
  static bool get frugalGpu => bool.hasEnvironment('FRUGAL_GPU')
      ? const bool.fromEnvironment('FRUGAL_GPU')
      : defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.windows;

  // Interface surfaces
  static const background = glass ? Color(0xFF080E1E) : Color(0xFF151B28);
  static const sidebar = glass ? Color(0xFF131C30) : Color(0xFF182030);
  static const card = glass ? Color(0xFF162034) : Color(0xFF1C2433);
  static const raised = glass ? Color(0xFF1E2A42) : Color(0xFF252F42);
  static const line = glass ? Color(0x28FFFFFF) : Color(0xFF283146);
  static const control = glass ? Color(0x32FFFFFF) : Color(0xFF313C54);
  static const switchOff = Color(0xFF46516A);
  static const selectedRow = glass ? Color(0x302C4D8C) : Color(0xFF212B40);

  /// Fills for things drawn on top of glass (glass never sits on glass).
  static const chromeFill = Color(0x1CFFFFFF);
  static const chromeSelected = Color(0x32FFFFFF);

  // Shapes. Liquid Glass: capsules for controls, radii concentric with the window
  // (window ≈ 28, sidebar inset 10 → 20 for the sidebar and cards).
  static const double cardRadius = glass ? 22 : 14;
  static const double controlRadius = glass ? 14 : 8;

  /// Modals keep the theme's glass dialog background; only the classic look paints its own.
  static const Color? dialogBackground = glass ? null : card;
  static const OutlinedBorder buttonShape = glass
      ? StadiumBorder()
      : RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)));

  // Text (all at least 4.5:1 on cards)
  static const text = Color(0xFFE6EAF3);
  static const secondaryText = Color(0xFFA7B1C6);
  static const tertiaryText = Color(0xFF8E99B0);
  static const blueText = Color(0xFF8FB0F5);
  static const orangeText = Color(0xFFF0A458);
  static const alert = Color(0xFFF0848F);

  /// Buttons, switches and checkboxes: a calmer step of the logo blue.
  static const accent = Color(0xFF3567D6);

  /// Selected segments get a tint instead of a solid accent block.
  static const selectedFill = Color(0xFF263556);
  static const selectedText = Color(0xFFC5D5FA);
  static const radio = Color(0xFF6E95EB);

  // Badges: background tint and text
  static const blueTint = Color(0xFF22345A);
  static const blueTintText = Color(0xFFA9C2F5);
  static const orangeTint = Color(0xFF382D25);
  static const redTint = Color(0xFF3B252D);
  static const redTintText = Color(0xFFF09AA5);
  static const greenTint = Color(0xFF173E31);
  static const greenTintText = Color(0xFF7EE6B7);
  static const greenFastTint = Color(0xFF0D6943);
  static const greenFastTintText = Color(0xFFB8FFDA);
  static const neutralTintText = Color(0xFFC3CAD8);

  // The logo's colours, exact
  static const night = Color(0xFF0A1530);
  static const signalBlue = Color(0xFF1E6BFF);
  static const blaze = Color(0xFFFF8A00);
  static const frost = Color(0xFFF4F7FF);

  // Charts: a pair checked for colour-blind separation on cards
  static const proxyData = signalBlue;
  static const directData = Color(0xFFE87A00);

  /// Persian text uses the bundled Vazirmatn; English keeps the platform font.
  /// Styles that don't inherit from the theme (button and menu text) must set this themselves.
  static String? get font => isPersian ? 'Vazirmatn' : null;

  static const fontFallback = ['Vazirmatn'];

  static const tabular = [FontFeature.tabularFigures()];

  /// How a keyboard shortcut reads in tooltips: ⌘ on macOS, Ctrl+ on Windows and Linux, none on phones.
  static String? shortcut(String key) => switch (defaultTargetPlatform) {
        TargetPlatform.macOS => '⌘$key',
        TargetPlatform.windows || TargetPlatform.linux => 'Ctrl+$key',
        _ => null,
      };

  /// [text], followed by its shortcut where there is a keyboard.
  static String withShortcut(String text, String key) {
    final keys = shortcut(key);
    return keys == null ? text : '$text   $keys';
  }

  static double get bodyHeight => isPersian ? 1.52 : 1.38;

  /// Letter spacing pulls joined Persian letters apart, so Persian gets none.
  static double tracking(double value) => isPersian ? 0 : value;

  /// Display text (titles, server names, big numbers): platform optical font in English,
  /// Vazirmatn in Persian (with taller line height so dots and ascenders never clip).
  static TextStyle display(double size,
          {FontWeight weight = FontWeight.w600, Color color = text}) =>
      TextStyle(
        fontFamily: font,
        fontFamilyFallback: fontFallback,
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: isPersian ? 1.32 : 1.15,
        letterSpacing: tracking(size >= 24 ? -0.4 : -0.2),
      );

  /// Card and section heading style.
  static TextStyle cardTitle({Color color = text}) => TextStyle(
        fontFamily: font,
        fontFamilyFallback: fontFallback,
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: color,
        height: isPersian ? 1.42 : 1.25,
        letterSpacing: tracking(-0.15),
      );

  static const mono = TextStyle(fontFamily: 'monospace', fontFamilyFallback: [
    'Menlo',
    'Consolas',
    'DejaVu Sans Mono',
    'Roboto Mono'
  ]);
}

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    primary: NX.accent,
    onPrimary: Colors.white,
    primaryContainer: NX.selectedFill,
    onPrimaryContainer: NX.selectedText,
    secondary: NX.blaze,
    onSecondary: NX.night,
    surface: NX.card,
    onSurface: NX.text,
    onSurfaceVariant: NX.secondaryText,
    surfaceContainerLowest: NX.background,
    surfaceContainerLow: NX.sidebar,
    surfaceContainer: NX.card,
    surfaceContainerHigh: NX.card,
    surfaceContainerHighest: NX.raised,
    error: NX.alert,
    onError: NX.night,
    outline: NX.control,
    outlineVariant: NX.line,
  );

  final font = NX.font;
  final base = ThemeData(
      brightness: Brightness.dark, useMaterial3: true, colorScheme: scheme);
  final text = base.textTheme.apply(bodyColor: NX.text, displayColor: NX.text);

  OutlineInputBorder border(Color color) => OutlineInputBorder(
      borderRadius: BorderRadius.circular(NX.controlRadius),
      borderSide: BorderSide(color: color));

  return ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    colorScheme: scheme,
    // Liquid Glass: NxBackdrop paints the window behind every page so the glass has something to bend.
    scaffoldBackgroundColor: NX.glass ? Colors.transparent : NX.background,
    canvasColor: NX.background,
    dividerColor: NX.glass ? const Color(0x14FFFFFF) : NX.line,
    fontFamily: font,
    // Persian server names in the English interface also get Vazirmatn instead of the system Naskh.
    fontFamilyFallback: NX.fontFallback,
    textTheme: text,
    visualDensity: VisualDensity.compact,
    splashFactory: InkRipple.splashFactory,
    dividerTheme: DividerThemeData(
        color: NX.glass ? const Color(0x14FFFFFF) : NX.line,
        thickness: 1,
        space: 1),
    iconTheme: const IconThemeData(color: NX.secondaryText, size: 18),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? Colors.white : NX.text),
      trackColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.selected) ? NX.accent : NX.switchOff),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) =>
          s.contains(WidgetState.selected) ? NX.accent : Colors.transparent),
      side: const BorderSide(color: NX.switchOff, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.all(NX.radio)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: NX.glass ? const Color(0x480A1226) : NX.background,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: TextStyle(
          fontFamily: font,
          fontFamilyFallback: NX.fontFallback,
          color: NX.tertiaryText),
      labelStyle: TextStyle(
          fontFamily: font,
          fontFamilyFallback: NX.fontFallback,
          color: NX.secondaryText),
      helperStyle: TextStyle(
          fontFamily: font,
          fontFamilyFallback: NX.fontFallback,
          color: NX.tertiaryText),
      border: border(NX.glass ? const Color(0x28FFFFFF) : NX.line),
      enabledBorder: border(NX.glass ? const Color(0x28FFFFFF) : NX.line),
      focusedBorder:
          border(NX.glass ? NX.blueText.withValues(alpha: 0.85) : NX.accent),
      errorBorder: border(NX.alert),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: NX.accent,
        foregroundColor: Colors.white,
        textStyle: TextStyle(
            fontFamily: font,
            fontFamilyFallback: NX.fontFallback,
            fontWeight: FontWeight.w600,
            fontSize: 13),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: NX.buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        backgroundColor: NX.glass ? const Color(0x16FFFFFF) : null,
        foregroundColor: NX.text,
        side:
            BorderSide(color: NX.glass ? const Color(0x2EFFFFFF) : NX.control),
        textStyle: TextStyle(
            fontFamily: font,
            fontFamilyFallback: NX.fontFallback,
            fontWeight: FontWeight.w500,
            fontSize: 13),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: NX.buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: NX.blueText,
        textStyle: TextStyle(
            fontFamily: font,
            fontFamilyFallback: NX.fontFallback,
            fontWeight: FontWeight.w500,
            fontSize: 13),
        shape: NX.buttonShape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style:
          IconButton.styleFrom(foregroundColor: NX.secondaryText, iconSize: 18),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: NX.glass ? NX.chromeFill : NX.raised,
      selectedColor: NX.selectedFill,
      side: BorderSide(color: NX.glass ? const Color(0x22FFFFFF) : NX.line),
      shape: NX.glass
          ? const StadiumBorder()
          : RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      labelStyle: TextStyle(
          fontFamily: font,
          fontFamilyFallback: NX.fontFallback,
          fontSize: 12.5,
          color: NX.text),
      secondaryLabelStyle: TextStyle(
          fontFamily: font,
          fontFamilyFallback: NX.fontFallback,
          fontSize: 12.5,
          color: NX.selectedText),
      checkmarkColor: NX.selectedText,
    ),
    popupMenuTheme: PopupMenuThemeData(
      // Large glass is the most opaque kind; Flutter menus can't blur, so they get the near-opaque end.
      color: NX.glass ? const Color(0xE8141C2E) : NX.raised,
      elevation: NX.glass ? 12 : null,
      surfaceTintColor: Colors.transparent,
      textStyle: TextStyle(
          fontFamily: font,
          fontFamilyFallback: NX.fontFallback,
          color: NX.text,
          fontSize: 13),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NX.glass ? 16 : 10),
          side:
              BorderSide(color: NX.glass ? const Color(0x26FFFFFF) : NX.line)),
    ),
    dialogTheme: NX.glass
        ? DialogThemeData(
            backgroundColor: const Color(0xEA141C2E),
            shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(28),
                side: const BorderSide(color: Color(0x24FFFFFF))))
        : null,
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
          color: NX.glass ? const Color(0xEA182238) : NX.raised,
          borderRadius: BorderRadius.circular(NX.glass ? 10 : 6),
          border:
              Border.all(color: NX.glass ? const Color(0x24FFFFFF) : NX.line)),
      textStyle: TextStyle(
          fontFamily: font,
          fontFamilyFallback: NX.fontFallback,
          color: NX.text,
          fontSize: 12),
      waitDuration: const Duration(milliseconds: 500),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(
          NX.glass ? const Color(0x38FFFFFF) : NX.control),
      radius: const Radius.circular(8),
      thickness: WidgetStateProperty.all(6),
      // Keep the thumb off the window edge and out of its rounded corners.
      crossAxisMargin: 3,
      mainAxisMargin: 14,
    ),
    listTileTheme: const ListTileThemeData(
        iconColor: NX.secondaryText, textColor: NX.text, dense: true),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: NX.sidebar,
      indicatorColor: NX.selectedFill,
      surfaceTintColor: Colors.transparent,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontFamily: font,
            fontFamilyFallback: NX.fontFallback,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: s.contains(WidgetState.selected)
                ? NX.selectedText
                : NX.tertiaryText,
          )),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
          size: 22,
          color: s.contains(WidgetState.selected)
              ? NX.selectedText
              : NX.tertiaryText)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
        color: NX.blueText, linearTrackColor: NX.control),
  );
}

/// The window background for the Liquid Glass build: night navy with soft atmospheric blue and
/// amber light pools, giving floating glass surfaces depth and colour to refract.
class NxBackdrop extends StatelessWidget {
  const NxBackdrop({super.key, required this.child});
  final Widget child;

  /// Paints the window background; still glass (the sidebar) frosts a copy of it.
  static CustomPainter painter(BuildContext context) {
    final env = GlassEnvironment.of(context);
    return env.reduceTransparency || env.increaseContrast
        ? const _BackdropPainter(flat: true)
        : const _BackdropPainter();
  }

  @override
  Widget build(BuildContext context) => _CachedBackdrop(
      painter: painter(context),
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      child: child);
}

/// The window background drawn once into an image and redrawn from it. Its gradient and three
/// screen-sized glows filled the screen four times over every frame.
class _CachedBackdrop extends SingleChildRenderObjectWidget {
  const _CachedBackdrop(
      {required this.painter, required this.devicePixelRatio, super.child});
  final CustomPainter painter;
  final double devicePixelRatio;

  @override
  _RenderCachedBackdrop createRenderObject(BuildContext context) =>
      _RenderCachedBackdrop(painter, devicePixelRatio);

  @override
  void updateRenderObject(
          BuildContext context, _RenderCachedBackdrop renderObject) =>
      renderObject
        ..painter = painter
        ..devicePixelRatio = devicePixelRatio
        ..markNeedsPaint();
}

class _RenderCachedBackdrop extends RenderProxyBox {
  _RenderCachedBackdrop(this.painter, this.devicePixelRatio);
  CustomPainter painter;
  double devicePixelRatio;
  ui.Image? _image;
  Object? _key;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (!size.isEmpty) {
      final key = (painter, size, devicePixelRatio);
      if (_image == null || key != _key) {
        final recorder = ui.PictureRecorder();
        painter.paint(Canvas(recorder)..scale(devicePixelRatio), size);
        final picture = recorder.endRecording();
        _image?.dispose();
        _image = picture.toImageSync((size.width * devicePixelRatio).ceil(),
            (size.height * devicePixelRatio).ceil());
        picture.dispose();
        _key = key;
      }
      final image = _image!;
      context.canvas.drawImageRect(
        image,
        Offset.zero & Size(image.width.toDouble(), image.height.toDouble()),
        offset &
            Size(image.width / devicePixelRatio,
                image.height / devicePixelRatio),
        Paint(),
      );
    }
    super.paint(context, offset);
  }

  @override
  void dispose() {
    _image?.dispose();
    super.dispose();
  }
}

class _BackdropPainter extends CustomPainter {
  const _BackdropPainter({this.flat = false});
  final bool flat;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    if (flat) {
      canvas.drawRect(rect, Paint()..color = NX.background);
      return;
    }
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topCenter,
          rect.bottomCenter,
          const [Color(0xFF0C152E), Color(0xFF0A1226), Color(0xFF050914)],
          const [0, 0.48, 1],
        ),
    );
    void glow(Offset center, double radius, Color color) {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..shader = ui.Gradient.radial(
            center,
            radius,
            [color, color.withValues(alpha: 0)],
            const [0, 1],
          ),
      );
    }

    final w = size.width, h = size.height;
    // Top-left Signal Blue pool behind the floating sidebar and hero card.
    glow(Offset(w * 0.12, h * 0.10), math.max(w, h) * 0.78,
        NX.signalBlue.withValues(alpha: 0.14));
    // Upper-right cool sapphire pool behind floating header actions.
    glow(Offset(w * 0.85, h * 0.06), math.max(w, h) * 0.58,
        const Color(0xFF6B98FF).withValues(alpha: 0.085));
    // Lower-right subtle warm Blaze horizon echo of the NoDelay duality.
    glow(Offset(w * 0.86, h * 0.88), math.max(w, h) * 0.56,
        NX.blaze.withValues(alpha: 0.06));
  }

  @override
  bool shouldRepaint(_BackdropPainter old) => old.flat != flat;
}
