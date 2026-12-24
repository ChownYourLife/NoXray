import 'dart:math' as math;
import 'dart:ui' as ui;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../state/app_state.dart';
import 'liquid_glass.dart';
import 'theme.dart';

/// The NoDelay fox, traced from the logo: polygons normalised to the mark's bounding box
/// (x to the right, y down). Each half is a silhouette with its eye cut out; the white ears and
/// chins are drawn on top. The gap between the halves is the bolt.
class FoxGeometry {
  /// Width / height of the mark.
  static const aspectRatio = 1.0153;

  static const leftHead = [0.124, 0.0, 0.1374, 0.369, 0.0, 0.6003, 0.263, 0.716, 0.5008, 1.0, 0.5042, 0.7143, 0.397, 0.7126, 0.4523, 0.2874, 0.3903, 0.2653];
  static const leftEye = [0.2312, 0.4643, 0.2395, 0.4643, 0.407, 0.534, 0.3266, 0.5697];
  static const leftEar = [0.1826, 0.1122, 0.1776, 0.3435, 0.3434, 0.2687];
  static const leftChin = [0.0017, 0.602, 0.2663, 0.7177, 0.4992, 1.0, 0.5025, 0.7143, 0.3987, 0.7143, 0.397, 0.6956, 0.1742, 0.585];
  static const rightHead = [0.876, 0.0, 0.6114, 0.2653, 0.5896, 0.2721, 0.5494, 0.5646, 0.6449, 0.5646, 0.6466, 0.5697, 0.526, 0.9694, 0.737, 0.716, 1.0, 0.6003, 0.8626, 0.3673];
  static const rightEye = [0.7688, 0.4643, 0.6734, 0.5697, 0.593, 0.534, 0.7655, 0.4626];
  static const rightEar = [0.8191, 0.1122, 0.6583, 0.2687, 0.8224, 0.3435];
  static const rightChin = [0.9983, 0.602, 0.8258, 0.585, 0.6114, 0.6922, 0.6047, 0.7058, 0.526, 0.9694, 0.737, 0.716];

  /// The largest rect with the mark's proportions, centred in [rect].
  static Rect fit(Rect rect) {
    var width = rect.width;
    var height = width / aspectRatio;
    if (height > rect.height) {
      height = rect.height;
      width = height * aspectRatio;
    }
    return Rect.fromCenter(center: rect.center, width: width, height: height);
  }

  static Path polygon(List<double> values, Rect frame, [Path? into]) {
    final path = into ?? Path();
    for (var i = 0; i + 1 < values.length; i += 2) {
      final point = Offset(frame.left + values[i] * frame.width, frame.top + values[i + 1] * frame.height);
      if (i == 0) {
        path.moveTo(point.dx, point.dy);
      } else {
        path.lineTo(point.dx, point.dy);
      }
    }
    return path..close();
  }

  /// A head with its eye cut out.
  static Path head(List<double> head, List<double> eye, Rect frame) =>
      polygon(eye, frame, polygon(head, frame)..fillType = PathFillType.evenOdd);
}

class _FoxPainter extends CustomPainter {
  _FoxPainter(this.tint);
  final Color? tint;

  @override
  void paint(Canvas canvas, Size size) {
    final frame = FoxGeometry.fit(Offset.zero & size);
    final left = FoxGeometry.head(FoxGeometry.leftHead, FoxGeometry.leftEye, frame);
    final right = FoxGeometry.head(FoxGeometry.rightHead, FoxGeometry.rightEye, frame);
    final paint = Paint()..isAntiAlias = true;
    final color = tint;
    if (color != null) {
      paint.color = color;
      canvas.drawPath(left, paint);
      canvas.drawPath(right, paint);
      return;
    }
    canvas.drawPath(left, paint..color = NX.signalBlue);
    canvas.drawPath(right, paint..color = NX.blaze);
    paint.color = NX.frost;
    for (final part in [FoxGeometry.leftEar, FoxGeometry.rightEar, FoxGeometry.leftChin, FoxGeometry.rightChin]) {
      canvas.drawPath(FoxGeometry.polygon(part, frame), paint);
    }
  }

  @override
  bool shouldRepaint(_FoxPainter old) => old.tint != tint;
}

/// The fox in the logo's colours, or as a single-colour silhouette with [tint].
class FoxMark extends StatelessWidget {
  const FoxMark({super.key, this.size = 24, this.tint});
  final double size;
  final Color? tint;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size / FoxGeometry.aspectRatio,
        child: CustomPaint(painter: _FoxPainter(tint)),
      );
}

/// The connect button: the fox in a ring. Connected, the ring is split like the logo
/// (orange right half, blue left half); while connecting, a 3-stage ring fills step by step.
class FoxConnectButton extends StatefulWidget {
  const FoxConnectButton({
    super.key,
    required this.status,
    required this.onPressed,
    this.stage,
    this.failedStage,
    this.size = 148,
    this.idleLabel,
  });
  final ConnStatus status;
  final ConnectStage? stage;
  final ConnectStage? failedStage;
  final VoidCallback onPressed;
  final double size;

  /// Optional override for the idle label (e.g. "Import" when no servers are added yet).
  final String? idleLabel;

  @override
  State<FoxConnectButton> createState() => _FoxConnectButtonState();
}

class _FoxConnectButtonState extends State<FoxConnectButton> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  bool _hover = false;

  bool get _busy =>
      widget.status == ConnStatus.connecting ||
      widget.status == ConnStatus.disconnecting ||
      widget.stage != null;

  @override
  void initState() {
    super.initState();
    if (_busy) _spin.repeat();
  }

  @override
  void didUpdateWidget(FoxConnectButton old) {
    super.didUpdateWidget(old);
    if (_busy && !_spin.isAnimating) {
      _spin.repeat();
    } else if (!_busy && _spin.isAnimating) {
      _spin.stop();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.status == ConnStatus.connected;
    final on = connected || widget.status == ConnStatus.connecting;
    final label = widget.status == ConnStatus.connecting
        ? tr('Cancel')
        : (on ? tr('Disconnect') : (widget.idleLabel ?? tr('Connect')));
    // Pressing it while connecting cancels; only a disconnect in progress can't be interrupted.
    final locked = widget.status == ConnStatus.disconnecting;
    // Always keep the NoDelay fox colours; disconnected stays crisp and inviting, never greyed out.
    final idle = !connected && !_busy;
    final fox = FoxMark(size: widget.size * 0.5);
    // Its own layer: the spinning arc repaints alone, not the card around it.
    final ring = RepaintBoundary(
      child: AnimatedBuilder(
        animation: _spin,
        builder: (context, child) => CustomPaint(
          painter: _RingPainter(
            status: widget.status,
            stage: widget.stage,
            failedStage: widget.failedStage,
            turn: _spin.value,
            hover: _hover,
            glass: NX.glass,
          ),
          child: child,
        ),
        child: Stack(alignment: Alignment.center, children: [
          AnimatedOpacity(
            opacity: idle ? (_hover ? 1.0 : 0.88) : 1.0,
            duration: const Duration(milliseconds: 160),
            child: fox,
          ),
          // The button's own name under the fox; screen readers already get it from the button.
          if (idle)
            Align(
              alignment: const Alignment(0, 0.7),
              child: ExcludeSemantics(
                child: Text(label,
                    style: TextStyle(
                        fontFamily: NX.font,
                        fontFamilyFallback: NX.fontFallback,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _hover ? NX.text : NX.secondaryText)),
              ),
            ),
        ]),
      ),
    );

    if (NX.glass) {
      return Tooltip(
        message: NX.withShortcut(label, '↩'),
        child: MouseRegion(
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GlassInteractive(
            enabled: !locked,
            onTap: widget.onPressed,
            scale: 0.045,
            semanticLabel: label,
            builder: (context, glow, center) => SizedBox.square(
              dimension: widget.size,
              child: CustomPaint(
                painter: _HaloPainter(status: widget.status, hover: _hover),
                child: GlassSurface(
                  shape: const CircleBorder(),
                  glow: glow,
                  glowCenter: center,
                  child: ring,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: NX.withShortcut(label, '↩'),
        child: MouseRegion(
          cursor: locked ? SystemMouseCursors.basic : SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hover = true),
          onExit: (_) => setState(() => _hover = false),
          child: GestureDetector(
            onTap: locked ? null : widget.onPressed,
            child: SizedBox.square(dimension: widget.size, child: ring),
          ),
        ),
      ),
    );
  }
}

class _HaloPainter extends CustomPainter {
  _HaloPainter({required this.status, required this.hover});
  final ConnStatus status;
  final bool hover;

  @override
  void paint(Canvas canvas, Size size) {
    final center = (Offset.zero & size).center;
    final radius = size.shortestSide * 0.72;
    void halo(Offset c, Color color) {
      canvas.drawCircle(
        c,
        radius,
        Paint()..shader = ui.Gradient.radial(c, radius, [color, color.withValues(alpha: 0)], const [0, 1]),
      );
    }

    // Only a faint hover cue: the ring already says the state, so no coloured glow around it.
    if (status == ConnStatus.disconnected && hover) halo(center, const Color(0x16FFFFFF));
  }

  @override
  bool shouldRepaint(_HaloPainter old) => old.status != status || old.hover != hover;
}

class _RingPainter extends CustomPainter {
  _RingPainter({
    required this.status,
    this.stage,
    this.failedStage,
    required this.turn,
    required this.hover,
    this.glass = false,
  });
  final ConnStatus status;
  final ConnectStage? stage;
  final ConnectStage? failedStage;
  final double turn;
  final bool hover;
  final bool glass;

  void _paintSegments(Canvas canvas, Rect rect, double width, {required int activeIndex, required bool isFailure}) {
    const gap = 14.0 * math.pi / 180;
    const sweep = (2 * math.pi / 3) - gap;
    final trackColor = glass ? const Color(0x22FFFFFF) : NX.control;
    for (var i = 0; i < 3; i++) {
      final start = -math.pi / 2 + gap / 2 + i * (2 * math.pi / 3);
      final track = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..isAntiAlias = true
        ..color = trackColor;
      if (isFailure) {
        if (i < activeIndex) {
          track.color = NX.signalBlue.withValues(alpha: 0.45);
        } else if (i == activeIndex) {
          track.color = NX.alert;
        }
        canvas.drawArc(rect, start, sweep, false, track);
        continue;
      }
      if (i < activeIndex) {
        track.color = NX.signalBlue;
        canvas.drawArc(rect, start, sweep, false, track);
      } else if (i == activeIndex) {
        canvas.drawArc(rect, start, sweep, false, track);
        final pulse = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true
          ..color = NX.signalBlue;
        const head = sweep * 0.58;
        final offset = (sweep - head) * (0.5 - 0.5 * math.cos(turn * 2 * math.pi));
        canvas.drawArc(rect, start + offset, head, false, pulse);
      } else {
        canvas.drawArc(rect, start, sweep, false, track);
      }
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final width = math.max(3.0, (size.width * 0.04).roundToDouble());
    final rect = (Offset.zero & size).deflate(width / 2);
    if (!glass) {
      canvas.drawCircle(rect.center, rect.width / 2 + width / 2 - 0.5, Paint()..color = hover ? NX.raised : NX.background);
    }
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..isAntiAlias = true;
    if (status == ConnStatus.connected && stage == null && failedStage == null) {
      ring.shader = const SweepGradient(
        colors: [NX.blaze, NX.blaze, NX.signalBlue, NX.signalBlue],
        stops: [0, 0.5, 0.5, 1],
        transform: GradientRotation(-math.pi / 2),
      ).createShader(rect);
      canvas.drawOval(rect, ring);
      return;
    }
    if (status == ConnStatus.connecting || (status == ConnStatus.connected && stage != null)) {
      _paintSegments(canvas, rect, width, activeIndex: stage?.index ?? 0, isFailure: false);
      return;
    }
    if (status == ConnStatus.disconnecting) {
      canvas.drawOval(rect, ring..color = glass ? const Color(0x22FFFFFF) : NX.control);
      final arc = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..color = NX.orangeText;
      canvas.drawArc(rect, -math.pi / 2 + turn * 2 * math.pi, 0.28 * 2 * math.pi, false, arc);
      return;
    }
    if (status == ConnStatus.failed || failedStage != null) {
      if (failedStage != null) {
        _paintSegments(canvas, rect, width, activeIndex: failedStage!.index, isFailure: true);
      } else {
        canvas.drawOval(rect, ring..color = NX.alert.withValues(alpha: 0.75));
      }
      return;
    }
    if (hover) {
      ring.shader = SweepGradient(
        colors: [
          NX.blaze.withValues(alpha: 0.55),
          NX.blaze.withValues(alpha: 0.55),
          NX.signalBlue.withValues(alpha: 0.55),
          NX.signalBlue.withValues(alpha: 0.55),
        ],
        stops: const [0, 0.5, 0.5, 1],
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect);
      canvas.drawOval(rect, ring);
    } else {
      canvas.drawOval(
        rect,
        ring..color = glass ? const Color(0x28FFFFFF) : NX.control,
      );
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) =>
      old.status != status ||
      old.stage != stage ||
      old.failedStage != failedStage ||
      old.turn != turn ||
      old.hover != hover ||
      old.glass != glass;
}
