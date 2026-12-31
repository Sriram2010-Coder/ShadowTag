import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/game_models.dart';
import '../theme/shadow_theme.dart';
import 'vfx_effects.dart';

/// Full-screen cinematic Hunter / Runner role reveal played once when a match
/// starts. Disposes and unmounts cleanly upon completion so ongoing match
/// battery usage is zero.
class RoleRevealOverlay extends StatefulWidget {
  final PlayerRole role;
  final GameMode mode;
  final bool isHeadStart;
  final bool isRandomMode;
  final VoidCallback onComplete;

  const RoleRevealOverlay({
    super.key,
    required this.role,
    required this.mode,
    required this.isHeadStart,
    required this.isRandomMode,
    required this.onComplete,
  });

  @override
  State<RoleRevealOverlay> createState() => _RoleRevealOverlayState();
}

class _SparkSeed {
  final double angle;
  final double speed;
  final double size;
  final double alpha;

  const _SparkSeed({
    required this.angle,
    required this.speed,
    required this.size,
    required this.alpha,
  });
}

class _RoleRevealOverlayState extends State<RoleRevealOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final List<_SparkSeed> _sparks;
  bool _impactFired = false;
  bool _tick1Fired = false;
  bool _tick2Fired = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    final rng = math.Random(1337);
    _sparks = List.generate(36, (i) {
      return _SparkSeed(
        angle: (i / 36) * math.pi * 2 + (rng.nextDouble() - 0.5) * 0.25,
        speed: 110 + rng.nextDouble() * 210,
        size: 2.2 + rng.nextDouble() * 4.2,
        alpha: 0.6 + rng.nextDouble() * 0.4,
      );
    });

    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    )
      ..addListener(_handleTimelineHaptics)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _finish();
        }
      });

    HapticFeedback.selectionClick();
    _ctrl.forward();
  }

  void _handleTimelineHaptics() {
    final t = _ctrl.value;
    if (!_tick1Fired && t >= 0.14) {
      _tick1Fired = true;
      HapticFeedback.selectionClick();
    }
    if (!_tick2Fired && t >= 0.26) {
      _tick2Fired = true;
      HapticFeedback.lightImpact();
    }
    if (!_impactFired && t >= 0.36) {
      _impactFired = true;
      HapticFeedback.heavyImpact();
    }
  }

  void _finish() {
    if (_completed) return;
    _completed = true;
    widget.onComplete();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Color get _roleColor {
    switch (widget.role) {
      case PlayerRole.hunter:
        return ShadowTheme.hunterAccent;
      case PlayerRole.runner:
        return ShadowTheme.runnerAccent;
      case PlayerRole.spectator:
        return const Color(0xFF85CED1);
    }
  }

  Color get _roleDeep {
    switch (widget.role) {
      case PlayerRole.hunter:
        return ShadowTheme.hunterDeep;
      case PlayerRole.runner:
        return ShadowTheme.runnerDeep;
      case PlayerRole.spectator:
        return const Color(0xFF0F766E);
    }
  }

  String get _roleLabel {
    switch (widget.role) {
      case PlayerRole.hunter:
        return 'HUNTER';
      case PlayerRole.runner:
        return 'RUNNER';
      case PlayerRole.spectator:
        return 'SPECTATOR';
    }
  }

  String get _roleTagline {
    switch (widget.role) {
      case PlayerRole.hunter:
        return widget.isHeadStart
            ? 'Wait for the head start, then track every ping and tag.'
            : 'Track every ping. Tag all Runners to win.';
      case PlayerRole.runner:
        return widget.isHeadStart
            ? 'Scatter now and stay out of sight.'
            : 'Stay off the radar. Outlast the countdown.';
      case PlayerRole.spectator:
        return 'Watch the hunt unfold live.';
    }
  }

  IconData get _roleIcon {
    switch (widget.role) {
      case PlayerRole.hunter:
        return Icons.my_location_rounded;
      case PlayerRole.runner:
        return Icons.directions_run_rounded;
      case PlayerRole.spectator:
        return Icons.visibility_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = _roleColor;
    final deep = _roleDeep;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        // Allow tapping to dismiss after the reveal lock lands.
        if (_ctrl.value >= 0.42) {
          _finish();
        }
      },
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = _ctrl.value;
            final isRevealed = t >= 0.36;

            // Backdrop fade-in and split-fade exit
            final enterAlpha = (t / 0.12).clamp(0.0, 1.0);
            final exitT = ((t - 0.80) / 0.20).clamp(0.0, 1.0);
            final exitFade = 1.0 - Curves.easeInCubic.transform(exitT);
            final exitScale = 1.0 + Curves.easeInCubic.transform(exitT) * 0.08;
            final totalAlpha = (enterAlpha * exitFade).clamp(0.0, 1.0);

            // Flash pulse right at reveal moment (t = 0.36 -> 0.56)
            final flashT = ((t - 0.36) / 0.20).clamp(0.0, 1.0);
            final flashAlpha =
                isRevealed ? (1.0 - flashT) * (1.0 - flashT) * 0.52 : 0.0;

            // Mystery slot-roulette phase (t = 0.0 -> 0.36)
            final flickerStep = (t * 22).floor();
            final mysteryShowsHunter = flickerStep.isEven;
            final displayColor = isRevealed
                ? accent
                : (mysteryShowsHunter
                    ? ShadowTheme.hunterAccent
                    : ShadowTheme.runnerAccent);
            final displayIcon = isRevealed
                ? _roleIcon
                : (mysteryShowsHunter
                    ? Icons.my_location_rounded
                    : Icons.directions_run_rounded);
            final displayTitle = isRevealed
                ? _roleLabel
                : (mysteryShowsHunter ? 'HUNTER?' : 'RUNNER?');

            // Reveal impact spring scale
            final revealProgress = ((t - 0.36) / 0.18).clamp(0.0, 1.0);
            final emblemScale = isRevealed
                ? 0.42 + Curves.easeOutBack.transform(revealProgress) * 0.58
                : 0.72 + math.sin(t * math.pi * 10) * 0.06;

            final textFade = ((t - 0.40) / 0.14).clamp(0.0, 1.0);
            final subFade = ((t - 0.48) / 0.14).clamp(0.0, 1.0);
            final tracking = isRevealed
                ? 8.0 - Curves.easeOutCubic.transform(revealProgress) * 4.5
                : 2.5;

            return Opacity(
              opacity: totalAlpha,
              child: Transform.scale(
                scale: exitScale,
                child: Material(
                  color: Colors.transparent,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Deep tactical gradient backdrop shifting to role hue
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: const Alignment(0, -0.10),
                            radius: 1.05,
                            colors: [
                              displayColor.withValues(
                                alpha: isRevealed ? 0.30 : 0.14,
                              ),
                              deep.withValues(alpha: isRevealed ? 0.24 : 0.10),
                              const Color(0xF604060A),
                            ],
                            stops: const [0.0, 0.42, 1.0],
                          ),
                        ),
                      ),

                      // Custom VFX canvas: reticle rings, diagonal slashes, shockwaves, spark burst
                      CustomPaint(
                        painter: _RoleRevealVfxPainter(
                          t: t,
                          color: displayColor,
                          revealed: isRevealed,
                          sparks: _sparks,
                        ),
                      ),

                      // Impact color flash right on reveal lock
                      if (flashAlpha > 0.01)
                        ColoredBox(
                          color: accent.withValues(alpha: flashAlpha),
                        ),

                      // Foreground role emblem & typography
                      SafeArea(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 28),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // Top phase / mode badge
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: displayColor.withValues(alpha: 0.55),
                                  ),
                                ),
                                child: Text(
                                  isRevealed
                                      ? (widget.isRandomMode
                                          ? 'RANDOM MODE · ${widget.mode.label.toUpperCase()}'
                                          : 'MATCH START · ${widget.mode.label.toUpperCase()}')
                                      : 'ASSIGNING YOUR ROLE…',
                                  style: ShadowTheme.badgeFont(
                                    size: 11,
                                    letterSpacing: 1.8,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 36),

                              // Crest icon orb
                              Transform.scale(
                                scale: emblemScale,
                                child: Container(
                                  width: 126,
                                  height: 126,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        displayColor.withValues(alpha: 0.38),
                                        Colors.black.withValues(alpha: 0.45),
                                      ],
                                    ),
                                    border: Border.all(
                                      color:
                                          displayColor.withValues(alpha: 0.92),
                                      width: 2.6,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color:
                                            displayColor.withValues(alpha: 0.45),
                                        blurRadius: isRevealed ? 34 : 18,
                                        spreadRadius: isRevealed ? 4 : 0,
                                      ),
                                    ],
                                  ),
                                  child: Icon(
                                    displayIcon,
                                    size: 62,
                                    color: Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 28),

                              // "YOU ARE" eyebrow
                              Opacity(
                                opacity: isRevealed ? textFade : 0.72,
                                child: Text(
                                  isRevealed ? 'YOU ARE A' : 'SCANNING SQUAD',
                                  style: ShadowTheme.badgeFont(
                                    size: 12.5,
                                    letterSpacing: 3.4,
                                    color: Colors.white.withValues(alpha: 0.78),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Massive kinetic Role title with shimmer sweep once revealed
                              isRevealed
                                  ? ShimmerSweep(
                                      borderRadius: 12,
                                      period:
                                          const Duration(milliseconds: 1600),
                                      intensity: 0.42,
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        child: Text(
                                          displayTitle,
                                          textAlign: TextAlign.center,
                                          style: ShadowTheme.brandFont(
                                            size: 52,
                                            color: accent,
                                            letterSpacing: tracking,
                                          ),
                                        ),
                                      ),
                                    )
                                  : Text(
                                      displayTitle,
                                      textAlign: TextAlign.center,
                                      style: ShadowTheme.brandFont(
                                        size: 42,
                                        color: displayColor
                                            .withValues(alpha: 0.82),
                                        letterSpacing: tracking,
                                      ),
                                    ),

                              const SizedBox(height: 16),

                              // Accent divider expanding on reveal
                              AnimatedContainer(
                                duration: const Duration(milliseconds: 220),
                                width: isRevealed ? 96 : 28,
                                height: 3,
                                decoration: BoxDecoration(
                                  color: displayColor,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(height: 16),

                              // Role objective tagline
                              Opacity(
                                opacity: isRevealed ? subFade : 0.0,
                                child: Transform.translate(
                                  offset: Offset(0, (1 - subFade) * 14),
                                  child: Text(
                                    _roleTagline,
                                    textAlign: TextAlign.center,
                                    style: ShadowTheme.bodyFont(
                                      size: 15.5,
                                      weight: FontWeight.w600,
                                      color:
                                          Colors.white.withValues(alpha: 0.90),
                                      height: 1.4,
                                    ),
                                  ),
                                ),
                              ),

                              const SizedBox(height: 44),
                              Opacity(
                                opacity: t >= 0.56 ? subFade * 0.65 : 0.0,
                                child: Text(
                                  'Tap anywhere to drop in',
                                  style: ShadowTheme.badgeFont(
                                    size: 10.5,
                                    letterSpacing: 1.4,
                                    color: Colors.white70,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _RoleRevealVfxPainter extends CustomPainter {
  final double t;
  final Color color;
  final bool revealed;
  final List<_SparkSeed> sparks;

  const _RoleRevealVfxPainter({
    required this.t,
    required this.color,
    required this.revealed,
    required this.sparks,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.45);
    final a = t * math.pi * 2;

    // Subtle horizontal scanlines for tactical HUD texture
    final scanPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.028)
      ..strokeWidth = 1;
    for (double y = 0; y < size.height; y += 8) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), scanPaint);
    }

    // Rotating dashed reticle rings charging around center
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = revealed ? 2.0 : 1.5
      ..color = color.withValues(alpha: revealed ? 0.34 : 0.28);

    final baseR = revealed ? 126.0 : (112.0 + math.sin(a * 6) * 8.0);
    canvas.drawCircle(center, baseR, ringPaint);

    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round
      ..color = color.withValues(alpha: revealed ? 0.72 : 0.55);
    final spin = a * (revealed ? 1.0 : 3.2);
    for (var i = 0; i < 4; i++) {
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: baseR + 18),
        spin + (i * math.pi / 2),
        0.58,
        false,
        arcPaint,
      );
    }

    // Diagonal light slash across the frame right at reveal impact
    if (revealed) {
      final rt = ((t - 0.36) / 0.50).clamp(0.0, 1.0);
      final ease = Curves.easeOutCubic.transform(rt);

      // Double expanding shockwave rings
      for (var i = 0; i < 2; i++) {
        final waveT = ((rt * 1.35) - i * 0.18).clamp(0.0, 1.0);
        if (waveT > 0 && waveT < 1) {
          canvas.drawCircle(
            center,
            40 + Curves.easeOutCubic.transform(waveT) * size.width * 0.78,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = (1 - waveT) * 5.0
              ..color = color.withValues(alpha: (1 - waveT) * 0.58),
          );
        }
      }

      // Radial spark & ember burst
      final sparkPaint = Paint()..style = PaintingStyle.fill;
      final sparkFade = (1.0 - Curves.easeIn.transform(rt)).clamp(0.0, 1.0);
      for (final s in sparks) {
        final dist = 48 + ease * s.speed * 1.35;
        final pos = center +
            Offset(math.cos(s.angle) * dist, math.sin(s.angle) * dist);
        sparkPaint.color = color.withValues(alpha: sparkFade * s.alpha);
        canvas.drawCircle(pos, s.size * (1 - rt * 0.45), sparkPaint);
        sparkPaint.color = Colors.white.withValues(alpha: sparkFade * 0.75);
        canvas.drawCircle(pos, s.size * 0.38, sparkPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _RoleRevealVfxPainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.color != color ||
      oldDelegate.revealed != revealed;
}
