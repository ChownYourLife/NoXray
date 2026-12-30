import 'dart:io';
import 'dart:ui' as ui show AppExitResponse, Image;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/l10n.dart';

import 'platform/launch_at_login.dart';
import 'platform/system.dart';
import 'state/app_state.dart';
import 'ui/desktop.dart';
import 'ui/gpu_guard.dart';
import 'ui/liquid_glass.dart';
import 'ui/shell.dart';
import 'ui/theme.dart';
import 'ui/widgets.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = AppState();
  // The way out of a blank or black window, which hides Settings: `NoXray --plain`.
  state.plainLookForced = arguments.contains('--plain') ||
      Platform.environment['NOXRAY_PLAIN'] == '1';
  state.plainLook.value = state.plainLookForced;
  final hidden = isDesktop && LaunchAtLogin.launchedAtLogin(arguments);
  await Future.wait([
    if (NX.glass && !state.plainLookForced) GlassRefraction.load(),
    if (isDesktop) DesktopIntegration.instance.init(state, startHidden: hidden),
  ]);
  // Log-out and shutdown send SIGTERM on Linux, which would otherwise kill Dart before cleanup.
  if (Platform.isLinux) {
    ProcessSignal.sigterm
        .watch()
        .listen((_) => DesktopIntegration.instance.quit());
  }
  runApp(NoXrayApp(state: state));
  GpuFrameGuard().attach(state);
  await state.start(
    launchedAtLogin: hidden,
    onLink: (link) {
      if (isDesktop) DesktopIntegration.instance.showWindow();
      state.openAppLink(link);
    },
  );
}

class NoXrayApp extends StatefulWidget {
  const NoXrayApp({super.key, required this.state});
  final AppState state;

  @override
  State<NoXrayApp> createState() => _NoXrayAppState();
}

class _NoXrayAppState extends State<NoXrayApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    // Quit from the Dock, ⌘Q, log out or shut down: undo the system proxy, kill switch and TUN first.
    _lifecycle = AppLifecycleListener(
      onResume: () => widget.state.checkClipboard(),
      onExitRequested: () async {
        await widget.state.prepareForQuit();
        return ui.AppExitResponse.exit;
      },
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppScope(
        state: widget.state,
        child: _LanguageCrossFade(
          child: ValueListenableBuilder<String>(
            valueListenable: appLanguage,
            // Persian ('fa') makes the whole app right-to-left.
            builder: (context, language, _) => MaterialApp(
              title: 'NoXray',
              debugShowCheckedModeBanner: false,
              theme: buildTheme(),
              locale: Locale(language),
              supportedLocales: const [Locale('en'), Locale('fa')],
              // ignore: deprecated_member_use
              localizationsDelegates: GlobalMaterialLocalizations.delegates,
              // The interface is always dark, so glass takes the dark tone whatever the system appearance.
              builder: NX.glass
                  ? (context, child) => ListenableBuilder(
                        listenable: Listenable.merge(
                            [displayOptions, widget.state.plainLook]),
                        builder: (context, _) {
                          final display = displayOptions.value;
                          // Plain: the high-contrast path, which draws no blur, readback or shader.
                          final plain = widget.state.plainLook.value;
                          return GlassTheme(
                            style: GlassStyle(
                              accent: NX.accent,
                              intensity: 0.5,
                              reduceTransparency:
                                  display.reduceTransparency || plain,
                              // Off here still lets Flutter's own high-contrast flag through.
                              increaseContrast:
                                  display.increaseContrast || plain
                                      ? true
                                      : null,
                              // On Metal a clipped, scrolling filter can redraw its rim inside a panel.
                              // Toolbar lenses still sample the fixed window background.
                              liveBackdrop:
                                  !Platform.isMacOS && !NX.frugalGpu && !plain,
                            ),
                            child: GlassToneScope(
                                tone: GlassTone.dark,
                                child: NxBackdrop(child: child!)),
                          );
                        },
                      )
                  : null,
              home: const Shell(),
            ),
          ),
        ),
      );
}

/// Switching language flips the whole layout (Persian is right to left). Instead of snapping, the
/// last frame is kept as a picture and fades out over the new layout.
class _LanguageCrossFade extends StatefulWidget {
  const _LanguageCrossFade({required this.child});
  final Widget child;

  @override
  State<_LanguageCrossFade> createState() => _LanguageCrossFadeState();
}

class _LanguageCrossFadeState extends State<_LanguageCrossFade>
    with SingleTickerProviderStateMixin {
  final _boundary = GlobalKey();
  late final _fade = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 320));
  ui.Image? _snapshot;

  @override
  void initState() {
    super.initState();
    appLanguage.addListener(_languageChanging);
  }

  /// Runs as the language changes, before the new layout is built: the old frame is still painted.
  void _languageChanging() {
    final boundary =
        _boundary.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null ||
        !boundary.hasSize ||
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures
            .disableAnimations) {
      return;
    }
    final ui.Image picture;
    try {
      picture =
          boundary.toImageSync(pixelRatio: View.of(context).devicePixelRatio);
    } on Object {
      return;
    }
    setState(() {
      _snapshot?.dispose();
      _snapshot = picture;
    });
    _fade.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted || _snapshot != picture) return;
      setState(() => _snapshot = null);
      picture.dispose();
    });
  }

  @override
  void dispose() {
    appLanguage.removeListener(_languageChanging);
    _fade.dispose();
    _snapshot?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final snapshot = _snapshot;
    return Stack(
        alignment: Alignment.topLeft,
        textDirection: TextDirection.ltr,
        children: [
          RepaintBoundary(key: _boundary, child: widget.child),
          if (snapshot != null)
            Positioned.fill(
              child: IgnorePointer(
                child: FadeTransition(
                  opacity: ReverseAnimation(CurvedAnimation(
                      parent: _fade, curve: Curves.easeInOutCubic)),
                  child: RawImage(image: snapshot, fit: BoxFit.fill),
                ),
              ),
            ),
        ]);
  }
}
