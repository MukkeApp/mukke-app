import 'dart:math' as math;
import 'dart:ui' show PointMode;

import 'package:flutter/material.dart';

/// A rotating, rippling point cloud. Only the canvas repaints on each tick.
class JarvizOrb extends StatefulWidget {
  const JarvizOrb({
    super.key,
    required this.size,
    required this.astra,
    required this.active,
  });

  final double size;
  final bool astra;
  final bool active;

  @override
  State<JarvizOrb> createState() => _JarvizOrbState();
}

class _JarvizOrbState extends State<JarvizOrb>
    with SingleTickerProviderStateMixin {
  late final _phase = AnimationController(
    duration: const Duration(seconds: 9),
    vsync: this,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context) || !TickerMode.of(context)) {
      _phase.stop();
    } else if (!_phase.isAnimating) {
      _phase.repeat();
    }
  }

  @override
  void dispose() {
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size.square(widget.size),
          painter: _ParticlePainter(_phase, widget.astra, widget.active),
        ),
      );
}

class _ParticlePainter extends CustomPainter {
  _ParticlePainter(this.phase, this.astra, this.active) : super(repaint: phase);

  final Animation<double> phase;
  final bool astra;
  final bool active;

  static const _cyan = Color(0xFF59EAFF);
  static const _pink = Color(0xFFFF68CA);

  @override
  void paint(Canvas canvas, Size size) {
    final t = phase.value * 2 * math.pi;
    final primary = astra ? _pink : _cyan;
    final accent = astra ? _cyan : _pink;
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * (0.33 + 0.015 * math.sin(t * 3));
    final bounds = Offset.zero & size;
    canvas.drawCircle(
      center,
      size.shortestSide / 2,
      Paint()
        ..shader = RadialGradient(
          colors: [
            primary.withAlpha(active ? 125 : 70),
            const Color(0x452F4ED9),
            primary.withAlpha(0),
          ],
          stops: const [0, 0.55, 1],
        ).createShader(bounds),
    );

    final halo = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = active ? 2 : 1
      ..shader = SweepGradient(
        colors: [primary, primary.withAlpha(0), accent, accent.withAlpha(0), primary],
        transform: GradientRotation(t),
      ).createShader(bounds);
    canvas.drawCircle(center, radius * 1.21, halo);
    canvas.translate(center.dx, center.dy);
    canvas.rotate((astra ? 0.32 : -0.32) + 0.1 * math.sin(t));
    final dot = Paint()..strokeCap = StrokeCap.round;
    final steps = size.width < 80 ? 32 : 84;
    final bands = size.width < 80 ? 9 : 23;
    final amplitude = active ? 0.19 : 0.08;
    for (var i = 0; i < bands; i++) {
      final v = i / (bands - 1);
      final latitude = (v - 0.5) * 2.85;
      final height = math.sin(latitude);
      final width = math.cos(latitude);
      final dots = <Offset>[];
      for (var j = 0; j < steps; j++) {
        final angle = j * 2 * math.pi / steps + t;
        final wave = amplitude * math.sin(angle * 3 + t * 2 + latitude * 4);
        final x = width * math.cos(angle);
        final z = width * math.sin(angle);
        dots.add(Offset(
          radius * x * (1 + wave),
          radius * (height + z * (0.16 + wave) + x * wave),
        ));
      }
      dot
        ..color = Color.lerp(primary, accent, v)!.withAlpha(220)
        ..strokeWidth = size.width < 80 ? 1.1 : 1.6 + 0.7 * math.sin(v * math.pi);
      canvas.drawPoints(PointMode.points, dots, dot);
    }
  }

  @override
  bool shouldRepaint(_ParticlePainter oldDelegate) =>
      oldDelegate.active != active || oldDelegate.astra != astra;
}
