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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _controller;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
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
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      if (_controller.isAnimating) _controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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
        _paintClassicSonar(canvas, size, a);
        break;
      case GameMode.outbreak:
        _paintOutbreakSwarm(canvas, size, a);
        break;
      case GameMode.imposter:
        _paintImposterWaveform(canvas, size, a);
        break;
      case GameMode.mrx:
        _paintMrxRadarSweep(canvas, size, a);
        break;
      case GameMode.curfew:
        _paintCurfewCollapse(canvas, size, a);
        break;
    }
  }

  /// Classic: Twin GPS sonar rings + diagonal sprint vector ribbons.
  void _paintClassicSonar(Canvas canvas, Size size, double a) {
    final center = Offset(size.width * 0.72, size.height * 0.42);
    for (var i = 0; i < 3; i++) {
      final phase = (t + i / 3.0) % 1.0;
      canvas.drawCircle(
        center,
        10 + phase * 54,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..color = Colors.white.withValues(alpha: (1 - phase) * 0.38),
      );
    }

    // Diagonal sprint ribbons
    final ribbonPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round;
    for (var lane = 0; lane < 3; lane++) {
      final shift = ((t * 1.4 + lane * 0.33) % 1.0);
      final x0 = size.width * (0.12 + shift * 0.65);
      final y0 = size.height * (0.64 - lane * 0.14 - shift * 0.18);
      ribbonPaint.color =
          Colors.white.withValues(alpha: math.sin(shift * math.pi) * 0.34);
      canvas.drawLine(
        Offset(x0, y0),
        Offset(x0 + 26, y0 - 12),
        ribbonPaint,
      );
    }

    canvas.drawCircle(center, 5.5, Paint()..color = Colors.white);
  }

  /// Outbreak: Central bio-core pulsing contagion links to orbiting swarm nodes.
  void _paintOutbreakSwarm(Canvas canvas, Size size, double a) {
    final core = Offset(size.width * 0.68, size.height * 0.44);
    final linkPaint = Paint()
      ..color = const Color(0xFFFF453A).withValues(alpha: 0.28)
      ..strokeWidth = 1.6;

    for (var i = 0; i < 6; i++) {
      final theta = a + (i * math.pi * 2) / 6;
      final radius = 26.0 + math.sin(a * 2 + i) * 10.0;
      final node = core + Offset(math.cos(theta), math.sin(theta)) * radius;
      canvas.drawLine(core, node, linkPaint);
      canvas.drawCircle(
        node,
        4.2 + math.sin(a * 2 + i) * 1.4,
        Paint()..color = const Color(0xFFFF6961).withValues(alpha: 0.85),
      );
    }

    final pulse = (t * 1.5) % 1.0;
    canvas.drawCircle(
      core,
      10 + pulse * 42,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..color = const Color(0xFFFF3B30).withValues(alpha: (1 - pulse) * 0.5),
    );
    canvas.drawCircle(core, 7, Paint()..color = const Color(0xFFFF453A));
  }

  /// Imposter: Dual stealth oscilloscope waves + drifting phantom '?' nodes.
  void _paintImposterWaveform(Canvas canvas, Size size, double a) {
    for (var waveIdx = 0; waveIdx < 2; waveIdx++) {
      final path = Path();
      final freq = waveIdx == 0 ? 3.2 : 5.0;
      final amp = waveIdx == 0 ? 0.12 : 0.07;
      for (var i = 0; i <= 28; i++) {
        final p = i / 28.0;
        final x = size.width * p;
        final y = size.height *
            (0.45 +
                math.sin(p * math.pi * freq + a * (waveIdx == 0 ? 1 : -1.5)) *
                    amp);
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = waveIdx == 0 ? 2.4 : 1.6
          ..color = const Color(0xFFC4B5FD)
              .withValues(alpha: waveIdx == 0 ? 0.42 : 0.24),
      );
    }

    for (var i = 0; i < 3; i++) {
      final phase = (0.5 + 0.5 * math.sin(a + i * 2.1));
      final pt = Offset(
        size.width * (0.28 + i * 0.24),
        size.height * (0.28 + (i % 2) * 0.22 - phase * 0.06),
      );
      canvas.drawCircle(
        pt,
        3.5 + phase * 2.5,
        Paint()..color = Colors.white.withValues(alpha: 0.2 + phase * 0.4),
      );
    }
  }

  /// Mr. X: 360° rotating emerald radar sweep illuminating target blips.
  void _paintMrxRadarSweep(Canvas canvas, Size size, double a) {
    final c = Offset(size.width * 0.68, size.height * 0.44);
    const maxR = 52.0;

    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = ShadowTheme.runnerAccent.withValues(alpha: 0.22);
    canvas.drawCircle(c, maxR * 0.45, ringPaint);
    canvas.drawCircle(c, maxR * 0.75, ringPaint);
    canvas.drawCircle(c, maxR, ringPaint);

    // Sweeping radar cone
    final sweepRect = Rect.fromCircle(center: c, radius: maxR);
    canvas.drawArc(
      sweepRect,
      a,
      0.85,
      true,
      Paint()
        ..shader = SweepGradient(
          startAngle: 0,
          endAngle: 0.85,
          colors: [
            ShadowTheme.runnerAccent.withValues(alpha: 0.0),
            ShadowTheme.runnerAccent.withValues(alpha: 0.34),
          ],
          transform: GradientRotation(a),
        ).createShader(sweepRect),
    );

    // Blips that flare when the sweep passes
    final blips = [
      Offset(c.dx + 22, c.dy - 18),
      Offset(c.dx - 28, c.dy + 14),
      Offset(c.dx + 8, c.dy + 28),
    ];
    for (final b in blips) {
      final angleToBlip = math.atan2(b.dy - c.dy, b.dx - c.dx);
      final diff = ((a + 0.85 - angleToBlip) % (2 * math.pi));
      final glow = diff < 1.2 ? (1.0 - diff / 1.2) : 0.15;
      canvas.drawCircle(
        b,
        3.5 + glow * 2.5,
        Paint()..color = ShadowTheme.runnerAccent.withValues(alpha: glow),
      );
    }
    canvas.drawCircle(c, 4, Paint()..color = ShadowTheme.runnerAccent);
  }

  /// Curfew: Collapsing amber hexagonal perimeter breathing smoothly.
  void _paintCurfewCollapse(Canvas canvas, Size size, double a) {
    final c = Offset(size.width * 0.70, size.height * 0.46);
    final shrink = 0.62 + 0.38 * (0.5 + 0.5 * math.cos(a));

    for (var layer = 0; layer < 2; layer++) {
      final r = (layer == 0 ? 48.0 : 30.0) * (layer == 0 ? shrink : 1.0);
      final rot = a * (layer == 0 ? 0.5 : -0.8);
      final hex = Path();
      for (var i = 0; i < 6; i++) {
        final theta = rot + (i * math.pi * 2) / 6;
        final pt = c + Offset(math.cos(theta), math.sin(theta)) * r;
        if (i == 0) {
          hex.moveTo(pt.dx, pt.dy);
        } else {
          hex.lineTo(pt.dx, pt.dy);
        }
      }
      hex.close();
      canvas.drawPath(
        hex,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = layer == 0 ? 2.4 : 1.6
          ..color = ShadowTheme.warningAmber
              .withValues(alpha: layer == 0 ? 0.55 : 0.30),
      );
    }

    canvas.drawCircle(
      c,
      5.5 + shrink * 2.5,
      Paint()..color = ShadowTheme.warningAmber,
    );
  }

  @override
  bool shouldRepaint(covariant _CinematicModePainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.mode != mode;
}
