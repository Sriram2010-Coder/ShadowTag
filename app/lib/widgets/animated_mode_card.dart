import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/game_models.dart';
import '../theme/shadow_theme.dart';

class AnimatedModeCard extends StatefulWidget {
  final GameMode mode;
  final String badge;
  final List<Color> colors;
  final IconData icon;
  final VoidCallback onTap;
  final bool wide;

  const AnimatedModeCard({
    super.key,
    required this.mode,
    required this.badge,
    required this.colors,
    required this.icon,
    required this.onTap,
    this.wide = false,
  });

  @override
  State<AnimatedModeCard> createState() => _AnimatedModeCardState();
}

class _AnimatedModeCardState extends State<AnimatedModeCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: Duration(
        milliseconds: widget.mode == GameMode.imposter
            ? 2600
            : widget.mode == GameMode.outbreak
                ? 2400
                : 3800,
      ),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapCancel: () => setState(() => _pressed = false),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _pressed ? 0.95 : 1.0,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Container(
            padding: const EdgeInsets.all(15),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: widget.colors,
              ),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.08),
              ),
            ),
            child: Stack(
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: AnimatedBuilder(
                      animation: _controller,
                      builder: (_, __) => CustomPaint(
                        isComplex: true,
                        willChange: true,
                        painter: _CinematicModePainter(
                          mode: widget.mode,
                          t: _controller.value,
                        ),
                      ),
                    ),
                  ),
                ),
                if (widget.wide)
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _BadgePill(widget.badge),
                            const SizedBox(height: 8),
                            Text(
                              widget.mode.label,
                              style: ShadowTheme.modeTitleFont(size: 24),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.mode.tagline,
                              style: ShadowTheme.bodyFont(
                                size: 12.5,
                                color: Colors.white70,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(
                        widget.icon,
                        size: 38,
                        color: ShadowTheme.warningAmber,
                      ),
                    ],
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _BadgePill(widget.badge),
                          Icon(widget.icon, color: Colors.white70, size: 22),
                        ],
                      ),
                      const Spacer(),
                      Text(
                        widget.mode.label,
                        style: ShadowTheme.modeTitleFont(size: 21),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        widget.mode.tagline,
                        style: ShadowTheme.bodyFont(
                          size: 11.5,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BadgePill extends StatelessWidget {
  final String text;
  const _BadgePill(this.text);

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.2)),
      ),
      child: Text(text, style: ShadowTheme.badgeFont(size: 9)),
    );
  }
}

class _CinematicModePainter extends CustomPainter {
  final GameMode mode;
  final double t;

  const _CinematicModePainter({required this.mode, required this.t});

  @override
  void paint(Canvas canvas, Size size) {
    final a = t * 2 * math.pi;

    switch (mode) {
      case GameMode.classic:
        _paintClassicTrail(canvas, size, a);
        break;
      case GameMode.outbreak:
        _paintInfectionGrid(canvas, size, a);
        break;
      case GameMode.imposter:
        _paintImposterGlitch(canvas, size, a);
        break;
      case GameMode.mrx:
        _paintMrxCrosshair(canvas, size, a);
        break;
      case GameMode.curfew:
        _paintCurfewPerimeter(canvas, size, a);
        break;
    }
  }

  /// Classic: Weaving runner light trail chased by a sweeping flashlight cone.
  void _paintClassicTrail(Canvas canvas, Size size, double a) {
    final trailPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6
      ..strokeCap = StrokeCap.round;

    final path = Path();
    for (var i = 0; i <= 18; i++) {
      final p = i / 18.0;
      final x = size.width * (0.18 + p * 0.72);
      final y = size.height * (0.42 + math.sin(p * 4.5 - a) * 0.14);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    trailPaint.color = Colors.white.withValues(alpha: 0.22);
    canvas.drawPath(path, trailPaint);

    // Moving runner spark at end of wave
    final headX = size.width * (0.28 + ((t * 1.1) % 0.62));
    final headY = size.height *
        (0.42 + math.sin(((t * 1.1) % 0.62) * 5.0 - a) * 0.14);

    // Flashlight beam behind runner
    final cone = Path()
      ..moveTo(headX - 42, headY + 12)
      ..lineTo(headX + 12, headY - 22)
      ..lineTo(headX + 12, headY + 26)
      ..close();
    canvas.drawPath(
      cone,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      Offset(headX, headY),
      5.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      Offset(headX, headY),
      12,
      Paint()..color = Colors.white.withValues(alpha: 0.18),
    );
  }

  /// Infection: Diamond hazard matrix lighting up in crimson waves.
  void _paintInfectionGrid(Canvas canvas, Size size, double a) {
    const cols = 5;
    const rows = 4;
    final origin = Offset(size.width * 0.78, size.height * 0.36);

    for (var r = 0; r < rows; r++) {
      for (var c = 0; c < cols; c++) {
        final pt = Offset(
          size.width * (0.25 + c * 0.18),
          size.height * (0.18 + r * 0.22),
        );
        final dist = (pt - origin).distance / 120.0;
        final wave = math.sin(a * 1.6 - dist * 5.0);
        final intensity = ((wave + 1) / 2).clamp(0.0, 1.0);
        final s = 5.0 + intensity * 6.0;

        final diamond = Path()
          ..moveTo(pt.dx, pt.dy - s)
          ..lineTo(pt.dx + s, pt.dy)
          ..lineTo(pt.dx, pt.dy + s)
          ..lineTo(pt.dx - s, pt.dy)
          ..close();

        canvas.drawPath(
          diamond,
          Paint()
            ..color = const Color(0xFFFF3B30)
                .withValues(alpha: 0.08 + intensity * 0.32),
        );
      }
    }
  }

  /// Imposter: Horizontal stealth scanline glitch + fading '?' phantoms.
  void _paintImposterGlitch(Canvas canvas, Size size, double a) {
    // Sweeping horizontal scanline
    final scanY = size.height * ((t * 1.3) % 1.0);
    canvas.drawRect(
      Rect.fromLTWH(0, scanY, size.width, 16),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.transparent,
            const Color(0xFFC4B5FD).withValues(alpha: 0.18),
            Colors.transparent,
          ],
        ).createShader(Rect.fromLTWH(0, scanY, size.width, 16)),
    );

    // Floating phantom '?' marks
    final spots = [
      Offset(size.width * 0.56, size.height * 0.26),
      Offset(size.width * 0.78, size.height * 0.44),
      Offset(size.width * 0.38, size.height * 0.54),
    ];
    for (var i = 0; i < spots.length; i++) {
      final pulse = (0.5 + 0.5 * math.sin(a + i * 2.2));
      final tp = TextPainter(
        text: TextSpan(
          text: '?',
          style: ShadowTheme.brandFont(
            size: 20 + pulse * 6,
            color: Colors.white.withValues(alpha: 0.1 + pulse * 0.22),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, spots[i] + Offset(0, -pulse * 6));
    }
  }

  /// Mr. X: Tactical crosshair grid + locked target brackets tracking a blip.
  void _paintMrxCrosshair(Canvas canvas, Size size, double a) {
    final c = Offset(
      size.width * (0.64 + math.sin(a) * 0.14),
      size.height * (0.42 + math.cos(a * 0.5) * 0.10),
    );

    // Subtle crosshair lines across card
    final linePaint = Paint()
      ..color = ShadowTheme.runnerAccent.withValues(alpha: 0.16)
      ..strokeWidth = 1.2;
    canvas.drawLine(Offset(c.dx, 0), Offset(c.dx, size.height), linePaint);
    canvas.drawLine(Offset(0, c.dy), Offset(size.width, c.dy), linePaint);

    // Animated target lock brackets
    final b = 18.0 + math.sin(a * 2) * 3.0;
    const arm = 8.0;
    final bPaint = Paint()
      ..color = ShadowTheme.runnerAccent.withValues(alpha: 0.7)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(c.dx - b, c.dy - b + arm)
        ..lineTo(c.dx - b, c.dy - b)
        ..lineTo(c.dx - b + arm, c.dy - b),
      bPaint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(c.dx + b - arm, c.dy - b)
        ..lineTo(c.dx + b, c.dy - b)
        ..lineTo(c.dx + b, c.dy - b + arm),
      bPaint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(c.dx - b, c.dy + b - arm)
        ..lineTo(c.dx - b, c.dy + b)
        ..lineTo(c.dx - b + arm, c.dy + b),
      bPaint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(c.dx + b - arm, c.dy + b)
        ..lineTo(c.dx + b, c.dy + b)
        ..lineTo(c.dx + b, c.dy + b - arm),
      bPaint,
    );

    canvas.drawCircle(c, 4.5, Paint()..color = ShadowTheme.runnerAccent);
  }

  /// Curfew: Rotating dashed amber safe-zone rings shifting smoothly.
  void _paintCurfewPerimeter(Canvas canvas, Size size, double a) {
    final c = Offset(
      size.width * (0.76 + math.sin(a) * 0.08),
      size.height * 0.50,
    );

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(a);
    final dashPaint = Paint()
      ..color = ShadowTheme.warningAmber.withValues(alpha: 0.48)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6;
    const count = 16;
    for (var i = 0; i < count; i += 2) {
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: 42),
        (i * 2 * math.pi) / count,
        (math.pi * 2) / (count * 1.5),
        false,
        dashPaint,
      );
    }
    canvas.restore();

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-a * 1.5);
    final innerPaint = Paint()
      ..color = ShadowTheme.warningAmber.withValues(alpha: 0.30)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    for (var i = 0; i < 10; i += 2) {
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: 26),
        (i * 2 * math.pi) / 10,
        (math.pi * 2) / 15,
        false,
        innerPaint,
      );
    }
    canvas.restore();

    canvas.drawCircle(
      c,
      6 + math.sin(a * 2) * 2,
      Paint()..color = ShadowTheme.warningAmber,
    );
  }

  @override
  bool shouldRepaint(covariant _CinematicModePainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.mode != mode;
}
