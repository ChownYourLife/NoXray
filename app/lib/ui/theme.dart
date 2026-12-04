import 'package:flutter/material.dart';

import '../l10n/l10n.dart';

/// NoXray's look, from the NoDelay identity: calm grey-navy for the interface (easy on the eyes
/// in long sessions) and the logo's exact colours for the fox and for charts.
/// Blue means "through the proxy", orange means "direct".
class NX {
  /// Liquid Glass is the default look; build the classic one with `--dart-define=LIQUID_GLASS=false`.
  static const glass = bool.fromEnvironment('LIQUID_GLASS', defaultValue: true);

  // Interface surfaces
  static const background = glass ? Color(0xFF10172A) : Color(0xFF151B28);
  static const sidebar = Color(0xFF182030);
  static const card = Color(0xFF1C2433);
  static const raised = Color(0xFF252F42);
  static const line = Color(0xFF283146);
  static const control = Color(0xFF313C54);
  static const switchOff = Color(0xFF46516A);
  static const selectedRow = Color(0xFF212B40);

  /// Fills for things drawn on top of glass (glass never sits on glass).
  static const chromeFill = Color(0x14FFFFFF);
  static const chromeSelected = Color(0x24FFFFFF);

  // Shapes. Liquid Glass: capsules for controls, radii concentric with the window
  // (window ≈ 26, sidebar inset 8 → 18 for the sidebar and cards).
  static const double cardRadius = glass ? 18 : 14;
  static const double controlRadius = glass ? 12 : 8;
  /// Modals keep the theme's glass dialog background; only the classic look paints its own.
  static const Color? dialogBackground = glass ? null : card;
  static const OutlinedBorder buttonShape =
      glass ? StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8)));

  // Text (all at least 4.5:1 on cards)
  static const text = Color(0xFFE3E7EF);
  static const secondaryText = Color(0xFFA3ADC0);
  static const tertiaryText = Color(0xFF8E99AE);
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

  /// Letter spacing pulls joined Persian letters apart, so Persian gets none.
  static double tracking(double value) => isPersian ? 0 : value;

  /// Display text (titles, server names, big numbers): Space Grotesk when it's bundled
  /// (see pubspec.yaml), otherwise the platform font; Vazirmatn in Persian.
  static TextStyle display(double size, {FontWeight weight = FontWeight.w600, Color color = text}) => TextStyle(
        fontFamily: font ?? 'SpaceGrotesk',
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: 1.15,
        letterSpacing: tracking(-0.2),
      );

  static const mono =
      TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Menlo', 'Consolas', 'DejaVu Sans Mono', 'Roboto Mono']);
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
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true, colorScheme: scheme);
  final text = base.textTheme.apply(bodyColor: NX.text, displayColor: NX.text);

  OutlineInputBorder border(Color color) =>
      OutlineInputBorder(borderRadius: BorderRadius.circular(NX.controlRadius), borderSide: BorderSide(color: color));

  return ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    colorScheme: scheme,
    // Liquid Glass: NxBackdrop paints the window behind every page so the glass has something to bend.
    scaffoldBackgroundColor: NX.glass ? Colors.transparent : NX.background,
    canvasColor: NX.background,
    dividerColor: NX.line,
    fontFamily: font,
    // Persian server names in the English interface also get Vazirmatn instead of the system Naskh.
    fontFamilyFallback: const ['Vazirmatn'],
    textTheme: text,
    visualDensity: VisualDensity.compact,
    splashFactory: InkRipple.splashFactory,
    dividerTheme: const DividerThemeData(color: NX.line, thickness: 1, space: 1),
    iconTheme: const IconThemeData(color: NX.secondaryText, size: 18),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Colors.white : NX.text),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? NX.accent : NX.switchOff),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor:
          WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? NX.accent : Colors.transparent),
      side: const BorderSide(color: NX.switchOff, width: 1.5),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
    radioTheme: RadioThemeData(fillColor: WidgetStateProperty.all(NX.radio)),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: NX.background,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      hintStyle: TextStyle(fontFamily: font, color: NX.tertiaryText),
      labelStyle: TextStyle(fontFamily: font, color: NX.secondaryText),
      helperStyle: TextStyle(fontFamily: font, color: NX.tertiaryText),
      border: border(NX.line),
      enabledBorder: border(NX.line),
      focusedBorder: border(NX.accent),
      errorBorder: border(NX.alert),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: NX.accent,
        foregroundColor: Colors.white,
        textStyle: TextStyle(fontFamily: font, fontWeight: FontWeight.w600, fontSize: 13),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: NX.buttonShape,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: NX.text,
        side: const BorderSide(color: NX.control),
        textStyle: TextStyle(fontFamily: font, fontWeight: FontWeight.w500, fontSize: 13),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        shape: NX.buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: NX.blueText,
        textStyle: TextStyle(fontFamily: font, fontWeight: FontWeight.w500, fontSize: 13),
        shape: NX.buttonShape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: NX.secondaryText, iconSize: 18),
    ),
    popupMenuTheme: PopupMenuThemeData(
      // Large glass is the most opaque kind; Flutter menus can't blur, so they get the near-opaque end.
      color: NX.glass ? const Color(0xF0192132) : NX.raised,
      surfaceTintColor: Colors.transparent,
      textStyle: TextStyle(fontFamily: font, color: NX.text, fontSize: 13),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NX.glass ? 16 : 10),
          side: BorderSide(color: NX.glass ? const Color(0x1FFFFFFF) : NX.line)),
    ),
    dialogTheme: NX.glass
        ? DialogThemeData(
            backgroundColor: const Color(0xF5192132),
            shape: RoundedSuperellipseBorder(
                borderRadius: BorderRadius.circular(28), side: const BorderSide(color: Color(0x1FFFFFFF))))
        : null,
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
          color: NX.raised,
          borderRadius: BorderRadius.circular(NX.glass ? 10 : 6),
          border: Border.all(color: NX.glass ? const Color(0x1FFFFFFF) : NX.line)),
      textStyle: TextStyle(fontFamily: font, color: NX.text, fontSize: 12),
      waitDuration: const Duration(milliseconds: 500),
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(NX.control),
      radius: const Radius.circular(8),
      thickness: WidgetStateProperty.all(6),
      // Keep the thumb off the window edge and out of its rounded corners.
      crossAxisMargin: 3,
      mainAxisMargin: 14,
    ),
    listTileTheme: const ListTileThemeData(iconColor: NX.secondaryText, textColor: NX.text, dense: true),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: NX.sidebar,
      indicatorColor: NX.selectedFill,
      surfaceTintColor: Colors.transparent,
      height: 64,
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
            fontFamily: font,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: s.contains(WidgetState.selected) ? NX.selectedText : NX.tertiaryText,
          )),
      iconTheme: WidgetStateProperty.resolveWith(
          (s) => IconThemeData(size: 22, color: s.contains(WidgetState.selected) ? NX.selectedText : NX.tertiaryText)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: NX.blueText, linearTrackColor: NX.control),
  );
}

/// The window background for the Liquid Glass build: night navy lit by the logo's blue and orange,
/// so the floating glass picks up colour as it frosts.
class NxBackdrop extends StatelessWidget {
  const NxBackdrop({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: NX.background,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(-0.2, -1.5), // not directional: the light spans the top either way
              radius: 1.6,
              colors: [Color(0x7A1E6BFF), Color(0x001E6BFF)],
            ),
          ),
          child: DecoratedBox(
            decoration: const BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(1.1, 1.3),
                radius: 1.2,
                colors: [Color(0x33FF8A00), Color(0x00FF8A00)],
              ),
            ),
            child: child,
          ),
        ),
      );
}
