import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/shadow_theme.dart';

/// Drifting ambient particle motes (sparks, crystal dust, micro-reticles).
/// Runs inside a single [RepaintBoundary] and pauses automatically when the
/// app moves out of the foreground to keep battery consumption low.
class AmbientParticleField extends StatefulWidget {
  final int count;
  final Color? color;
  final Color? secondaryColor;
  final double opacity;
  final bool showReticles;

  const AmbientParticleField({
    super.key,
    this.count = 20,
    this.color,
    this.secondaryColor,
    this.opacity = 0.55,
    this.showReticles = true,
  });

  @override
  State<AmbientParticleField> createState() => _AmbientParticleFieldState();
}

class _ParticleSeed {
  final double x;
  final double y;
  final double radius;
  final double speed;
  final double drift;
  final double phase;
  final bool secondary;
  final bool isReticle;

  const _ParticleSeed({
    required this.x,
    required this.y,
    required this.radius,
    required this.speed,
    required this.drift,
    required this.phase,
    required this.secondary,
    required this.isReticle,
  });
}

class _AmbientParticleFieldState extends State<AmbientParticleField>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl;
  late final List<_ParticleSeed> _seeds;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final rng = math.Random(2027);
    _seeds = List.generate(widget.count.clamp(4, 48), (i) {
      return _ParticleSeed(
        x: rng.nextDouble(),
        y: rng.nextDouble(),
        radius: 1.4 + rng.nextDouble() * 2.6,
        speed: 0.45 + rng.nextDouble() * 0.85,
        drift: (rng.nextDouble() - 0.5) * 0.08,
        phase: rng.nextDouble() * math.pi * 2,
        secondary: i % 3 == 0,
        isReticle: widget.showReticles && i % 7 == 0,
      );
    });
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 18),
    )..repeat();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      if (_ctrl.isAnimating) _ctrl.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c1 = widget.color ?? ShadowTheme.signalRed;
    final c2 = widget.secondaryColor ??
        (ShadowTheme.isCrystalGlass
            ? const Color(0xFFC7F2F4)
            : ShadowTheme.runnerAccent);
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, __) => CustomPaint(
            size: Size.infinite,
            painter: _AmbientParticlePainter(
              t: _ctrl.value,
              seeds: _seeds,
              primary: c1,
              secondary: c2,
              opacity: widget.opacity,
            ),
          ),
        ),
      ),
    );
  }
}

class _AmbientParticlePainter extends CustomPainter {
  final double t;
  final List<_ParticleSeed> seeds;
  final Color primary;
  final Color secondary;
  final double opacity;

  const _AmbientParticlePainter({
    required this.t,
    required this.seeds,
    required this.primary,
    required this.secondary,
    required this.opacity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final a = t * math.pi * 2;
    final dotPaint = Paint()..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    for (final s in seeds) {
      final px = ((s.x + math.sin(a * s.speed + s.phase) * s.drift) % 1.0) *
          size.width;
      final py = ((s.y - t * s.speed) % 1.0) * size.height;
      final twinkle = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(a * 2 + s.phase));
      final base = s.secondary ? secondary : primary;
      final alpha = (opacity * twinkle).clamp(0.0, 1.0);

      if (s.isReticle) {
        strokePaint.color = base.withValues(alpha: alpha * 0.72);
        final arm = s.radius * 2.1;
        canvas.drawLine(Offset(px - arm, py), Offset(px + arm, py), strokePaint);
        canvas.drawLine(Offset(px, py - arm), Offset(px, py + arm), strokePaint);
      } else {
        dotPaint.color = base.withValues(alpha: alpha);
        canvas.drawCircle(Offset(px, py), s.radius, dotPaint);
        if (s.radius > 2.8) {
          dotPaint.color = base.withValues(alpha: alpha * 0.25);
          canvas.drawCircle(Offset(px, py), s.radius * 2.3, dotPaint);
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AmbientParticlePainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary ||
      oldDelegate.opacity != opacity;
}

/// Diagonal specular light sheen that glides smoothly across CTAs or hero cards.
/// Pauses automatically when the app is backgrounded.
class ShimmerSweep extends StatefulWidget {
  final Widget child;
  final double borderRadius;
  final Duration period;
  final double intensity;
  final bool enabled;

  const ShimmerSweep({
    super.key,
    required this.child,
    this.borderRadius = 14,
    this.period = const Duration(milliseconds: 3800),
    this.intensity = 0.26,
    this.enabled = true,
  });

  @override
  State<ShimmerSweep> createState() => _ShimmerSweepState();
}

class _ShimmerSweepState extends State<ShimmerSweep>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl = AnimationController(vsync: this, duration: widget.period);
    if (widget.enabled) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant ShimmerSweep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.enabled && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.enabled) return;
    if (state == AppLifecycleState.resumed) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      if (_ctrl.isAnimating) _ctrl.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.borderRadius),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _ctrl,
                  builder: (_, __) {
                    // Spend first 38% sweeping across, rest resting for crisp taste.
                    final raw = _ctrl.value;
                    if (raw > 0.42) return const SizedBox.shrink();
                    final p = raw / 0.42;
                    final x = -1.4 + p * 2.8;
                    return FractionallySizedBox(
                      alignment: Alignment(x, 0),
                      widthFactor: 0.46,
                      heightFactor: 1.8,
                      child: Transform.rotate(
                        angle: -0.45,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Colors.white.withValues(alpha: 0.0),
                                Colors.white.withValues(alpha: widget.intensity),
                                Colors.white.withValues(alpha: 0.0),
                              ],
                              stops: const [0.0, 0.5, 1.0],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// One-shot celebratory particle & shockwave burst (stops completely when done
/// so it uses 0% ongoing CPU/battery).
class ConfettiBurstOverlay extends StatefulWidget {
  final List<Color> colors;
  final int particleCount;

  const ConfettiBurstOverlay({
    super.key,
    required this.colors,
    this.particleCount = 46,
  });

  @override
  State<ConfettiBurstOverlay> createState() => _ConfettiBurstOverlayState();
}

class _BurstParticle {
  final double angle;
  final double speed;
  final double spin;
  final double width;
  final double height;
  final Color color;
  final bool isCircle;

  const _BurstParticle({
    required this.angle,
    required this.speed,
    required this.spin,
    required this.width,
    required this.height,
    required this.color,
    required this.isCircle,
  });
}

class _ConfettiBurstOverlayState extends State<ConfettiBurstOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final List<_BurstParticle> _particles;

  @override
  void initState() {
    super.initState();
    final rng = math.Random();
    _particles = List.generate(widget.particleCount, (i) {
      final spread = (i / widget.particleCount) * math.pi * 2;
      return _BurstParticle(
        angle: spread + (rng.nextDouble() - 0.5) * 0.4,
        speed: 140 + rng.nextDouble() * 240,
        spin: (rng.nextDouble() - 0.5) * 12,
        width: 5 + rng.nextDouble() * 6,
        height: 8 + rng.nextDouble() * 8,
        color: widget.colors[i % widget.colors.length],
        isCircle: i % 4 == 0,
      );
    });
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, __) {
            if (_ctrl.value >= 1.0) return const SizedBox.shrink();
            return CustomPaint(
              size: Size.infinite,
              painter: _ConfettiBurstPainter(
                t: _ctrl.value,
                particles: _particles,
                ringColor: widget.colors.first,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ConfettiBurstPainter extends CustomPainter {
  final double t;
  final List<_BurstParticle> particles;
  final Color ringColor;

  const _ConfettiBurstPainter({
    required this.t,
    required this.particles,
    required this.ringColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final origin = Offset(size.width * 0.5, size.height * 0.30);
    final easeOut = Curves.easeOutCubic.transform(t);
    final fade = (1.0 - Curves.easeIn.transform(t)).clamp(0.0, 1.0);

    // Expanding double shockwave ring
    for (var r = 0; r < 2; r++) {
      final rt = ((t * 1.4) - r * 0.16).clamp(0.0, 1.0);
      if (rt > 0 && rt < 1) {
        canvas.drawCircle(
          origin,
          20 + Curves.easeOutCubic.transform(rt) * size.width * 0.65,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = (1 - rt) * 3.5
            ..color = ringColor.withValues(alpha: (1 - rt) * 0.45),
        );
      }
    }

    final paint = Paint()..style = PaintingStyle.fill;
    for (final p in particles) {
      final dx = math.cos(p.angle) * p.speed * easeOut;
      final dy = math.sin(p.angle) * p.speed * easeOut + (t * t * 260);
      final pos = origin + Offset(dx, dy);
      paint.color = p.color.withValues(alpha: fade * 0.92);

      canvas.save();
      canvas.translate(pos.dx, pos.dy);
      canvas.rotate(p.spin * t);
      if (p.isCircle) {
        canvas.drawCircle(Offset.zero, p.width * 0.55, paint);
      } else {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset.zero,
              width: p.width,
              height: p.height,
            ),
            const Radius.circular(2),
          ),
          paint,
        );
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _ConfettiBurstPainter oldDelegate) =>
      oldDelegate.t != t;
}

/// Animated tactical QR viewfinder with corner-bracket pulse and laser sweep.
class ScannerBeamOverlay extends StatefulWidget {
  final double size;
  final Color? color;

  const ScannerBeamOverlay({
    super.key,
    this.size = 228,
    this.color,
  });

  @override
  State<ScannerBeamOverlay> createState() => _ScannerBeamOverlayState();
}

class _ScannerBeamOverlayState extends State<ScannerBeamOverlay>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2100),
    )..repeat();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      if (_ctrl.isAnimating) _ctrl.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.color ?? ShadowTheme.signalRed;
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          width: widget.size,
          height: widget.size,
          child: AnimatedBuilder(
            animation: _ctrl,
            builder: (_, __) => CustomPaint(
              painter: _ScannerBeamPainter(t: _ctrl.value, color: c),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScannerBeamPainter extends CustomPainter {
  final double t;
  final Color color;

  const _ScannerBeamPainter({required this.t, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final a = t * math.pi * 2;
    final breathe = 0.5 + 0.5 * math.sin(a);
    final inset = 2.0 + breathe * 3.0;
    final cornerLen = 30.0;

    final cornerPaint = Paint()
      ..color = color.withValues(alpha: 0.78 + breathe * 0.22)
      ..strokeWidth = 3.6
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // 4 crisp tactical corner brackets
    final l = inset;
    final top = inset;
    final r = size.width - inset;
    final b = size.height - inset;

    final corners = [
      [Offset(l, top + cornerLen), Offset(l, top), Offset(l + cornerLen, top)],
      [Offset(r - cornerLen, top), Offset(r, top), Offset(r, top + cornerLen)],
      [Offset(l, b - cornerLen), Offset(l, b), Offset(l + cornerLen, b)],
      [Offset(r - cornerLen, b), Offset(r, b), Offset(r, b - cornerLen)],
    ];
    for (final pts in corners) {
      final path = Path()
        ..moveTo(pts[0].dx, pts[0].dy)
        ..lineTo(pts[1].dx, pts[1].dy)
        ..lineTo(pts[2].dx, pts[2].dy);
      canvas.drawPath(path, cornerPaint);
    }

    // Center subtle crosshair reticle
    final cx = size.width / 2;
    final cy = size.height / 2;
    final crossPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35 + breathe * 0.25)
      ..strokeWidth = 1.4;
    canvas.drawLine(Offset(cx - 10, cy), Offset(cx + 10, cy), crossPaint);
    canvas.drawLine(Offset(cx, cy - 10), Offset(cx, cy + 10), crossPaint);

    // Sweeping laser scan beam + soft gradient trail
    final sweep = 0.5 - 0.5 * math.cos(a);
    final y = 18 + sweep * (size.height - 36);
    final movingDown = math.sin(a) >= 0;
    final trailTop = movingDown ? y - 34 : y;
    final trailRect = Rect.fromLTWH(12, trailTop, size.width - 24, 34);
    canvas.drawRect(
      trailRect,
      Paint()
        ..shader = LinearGradient(
          begin: movingDown ? Alignment.topCenter : Alignment.bottomCenter,
          end: movingDown ? Alignment.bottomCenter : Alignment.topCenter,
          colors: [
            color.withValues(alpha: 0.0),
            color.withValues(alpha: 0.28),
          ],
        ).createShader(trailRect),
    );
    canvas.drawLine(
      Offset(12, y),
      Offset(size.width - 12, y),
      Paint()
        ..color = color
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      Offset(20, y),
      Offset(size.width - 20, y),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.85)
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _ScannerBeamPainter oldDelegate) =>
      oldDelegate.t != t || oldDelegate.color != color;
}

/// Pulsing radial halo ring emitted around an active voice/radar button.
class ActiveHaloPulse extends StatefulWidget {
  final Color color;
  final double size;
  final bool active;
  final Widget child;

  const ActiveHaloPulse({
    super.key,
    required this.color,
    required this.size,
    required this.active,
    required this.child,
  });

  @override
  State<ActiveHaloPulse> createState() => _ActiveHaloPulseState();
}

class _ActiveHaloPulseState extends State<ActiveHaloPulse>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1150),
    );
    if (widget.active) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant ActiveHaloPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.active && _ctrl.isAnimating) {
      _ctrl.stop();
      _ctrl.reset();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.active) return;
    if (state == AppLifecycleState.resumed) {
      if (!_ctrl.isAnimating) _ctrl.repeat();
    } else {
      if (_ctrl.isAnimating) _ctrl.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size + 26,
        height: widget.size + 26,
        child: Stack(
          alignment: Alignment.center,
          children: [
            if (widget.active)
              AnimatedBuilder(
                animation: _ctrl,
                builder: (_, __) {
                  final t = _ctrl.value;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      for (var i = 0; i < 2; i++)
                        Builder(builder: (_) {
                          final p = (t + i * 0.5) % 1.0;
                          return Opacity(
                            opacity: (1.0 - p) * 0.55,
                            child: Transform.scale(
                              scale: 0.72 + p * 0.62,
                              child: Container(
                                width: widget.size + 20,
                                height: widget.size + 20,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: widget.color,
                                    width: 2.2,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                    ],
                  );
                },
              ),
            widget.child,
          ],
        ),
      ),
    );
  }
}

/// Smooth count-up animation for match durations, scores, and telemetry.
class AnimatedDurationText extends StatelessWidget {
  final int seconds;
  final TextStyle style;

  const AnimatedDurationText({
    super.key,
    required this.seconds,
    required this.style,
  });

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: seconds.toDouble()),
      duration: const Duration(milliseconds: 900),
      curve: Curves.easeOutCubic,
      builder: (_, val, __) {
        final s = val.round().clamp(0, 359999);
        final mStr = (s ~/ 60).toString().padLeft(2, '0');
        final sStr = (s % 60).toString().padLeft(2, '0');
        return Text('$mStr:$sStr', style: style);
      },
    );
  }
}

/// Dramatic pop-and-fade entrance animation for cards and banners.
class PopInEntrance extends StatelessWidget {
  final Widget child;
  final int delayMs;
  final Duration duration;

  const PopInEntrance({
    super.key,
    required this.child,
    this.delayMs = 0,
    this.duration = const Duration(milliseconds: 420),
  });

  @override
  Widget build(BuildContext context) {
    final total = duration.inMilliseconds + delayMs;
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: Duration(milliseconds: total),
      builder: (_, raw, child) {
        final start = delayMs / total;
        final t = raw <= start ? 0.0 : ((raw - start) / (1 - start)).clamp(0.0, 1.0);
        final curve = Curves.easeOutBack.transform(t);
        final fade = Curves.easeOutCubic.transform(t);
        return Opacity(
          opacity: fade,
          child: Transform.translate(
            offset: Offset(0, (1 - fade) * 18),
            child: Transform.scale(
              scale: 0.90 + curve * 0.10,
              child: child,
            ),
          ),
        );
      },
      child: child,
    );
  }
}
