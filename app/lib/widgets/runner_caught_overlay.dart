import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/shadow_theme.dart';
import 'vfx_effects.dart';

class RunnerCatchEvent {
  final String nickname;
  final bool isSelf;
  final bool isInfection;
  final bool showRunnersLeft;
  final int huntersCount;
  final int runnersLeft;

  const RunnerCatchEvent({
    required this.nickname,
    required this.isSelf,
    required this.isInfection,
    required this.showRunnersLeft,
    required this.huntersCount,
    required this.runnersLeft,
  });
}

/// Full-screen dramatic catch/elimination animation played on every player's
/// device whenever a Runner is caught. In Infection (`outbreak`) mode, it
/// transforms into a bio-contagion **+1 HUNTER** conversion reveal.
class RunnerCaughtOverlay extends StatefulWidget {
  final RunnerCatchEvent event;
  final VoidCallback onComplete;

  const RunnerCaughtOverlay({
    super.key,
    required this.event,
    required this.onComplete,
  });

  @override
  State<RunnerCaughtOverlay> createState() => _RunnerCaughtOverlayState();
}

class _CatchSpark {
  final double angle;
  final double speed;
  final double radius;
  final bool alt;

  const _CatchSpark({
    required this.angle,
    required this.speed,
    required this.radius,
    required this.alt,
  });
}

class _RunnerCaughtOverlayState extends State<RunnerCaughtOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final List<_CatchSpark> _sparks;
  bool _bonusBuzzFired = false;
  bool _completed = false;

  @override
  void initState() {
    super.initState();
    final rng = math.Random(widget.event.nickname.hashCode ^ 2027);
    _sparks = List.generate(34, (i) {
      return _CatchSpark(
        angle: (i / 34) * math.pi * 2 + (rng.nextDouble() - 0.5) * 0.25,
        speed: 95 + rng.nextDouble() * 210,
        radius: 2.5 + rng.nextDouble() * 4.5,
        alt: i % 3 == 0,
      );
    });
    _ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.event.isInfection ? 3100 : 2700),
    )
      ..addListener(_handleHaptics)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _finish();
        }
      });

    HapticFeedback.heavyImpact();
    _ctrl.forward();
  }

  void _handleHaptics() {
    if (!_bonusBuzzFired && _ctrl.value >= (widget.event.isInfection ? 0.36 : 0.18)) {
      _bonusBuzzFired = true;
      HapticFeedback.mediumImpact();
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

  @override
  Widget build(BuildContext context) {
    final ev = widget.event;
    final infection = ev.isInfection;
    final primary =
        infection ? const Color(0xFFFF3B30) : ShadowTheme.hunterAccent;
    final secondary =
        infection ? ShadowTheme.fitnessLime : const Color(0xFFFF8A65);
    final name = ev.nickname.trim().isEmpty ? 'RUNNER' : ev.nickname.trim().toUpperCase();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (_ctrl.value >= 0.32) _finish();
      },
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (context, _) {
            final t = _ctrl.value;

            final enter = (t / 0.10).clamp(0.0, 1.0);
            final exitT = ((t - 0.80) / 0.20).clamp(0.0, 1.0);
            final exitFade = 1.0 - Curves.easeInCubic.transform(exitT);
            final alpha = (enter * exitFade).clamp(0.0, 1.0);

            // Sharp impact flash at start
            final flashT = (t / 0.16).clamp(0.0, 1.0);
            final flashAlpha = (1.0 - flashT) * (1.0 - flashT) * 0.44;

            // Spring slam-in for the badge
            final cardT = ((t - 0.02) / 0.22).clamp(0.0, 1.0);
            final cardScale = 0.62 + Curves.easeOutBack.transform(cardT) * 0.38;

            // Slight horizontal shake during first 16% for impact punch
            final shake = t < 0.16
                ? math.sin(t * math.pi * 16) * (1.0 - t / 0.16) * 9.0
                : 0.0;

            // Infection icon flips from bio-virus to Hunter target at t=0.34
            final morphDone = infection && t >= 0.34;
            final morphT = infection
                ? ((t - 0.26) / 0.18).clamp(0.0, 1.0)
                : 0.0;
            final iconScale = infection
                ? (1.0 + math.sin(morphT * math.pi) * 0.28)
                : 1.0;

            // +1 HUNTER pop-in badge
            final bonusT = ((t - 0.34) / 0.20).clamp(0.0, 1.0);
            final bonusScale = 0.35 + Curves.easeOutBack.transform(bonusT) * 0.65;
            final bonusFade = (bonusT * 1.4).clamp(0.0, 1.0);

            return Opacity(
              opacity: alpha,
              child: Material(
                color: Colors.transparent,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // Tinted scrim so the map remains subtly visible underneath
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: const Alignment(0, -0.06),
                          radius: 1.0,
                          colors: [
                            (morphDone ? secondary : primary)
                                .withValues(alpha: 0.28),
                            primary.withValues(alpha: 0.20),
                            const Color(0xD8050608),
                          ],
                          stops: const [0.0, 0.45, 1.0],
                        ),
                      ),
                    ),

                    // Shockwave rings + diagonal slash + spark/spore burst
                    CustomPaint(
                      painter: _CatchVfxPainter(
                        t: t,
                        primary: primary,
                        secondary: secondary,
                        infection: infection,
                        sparks: _sparks,
                      ),
                    ),

                    if (flashAlpha > 0.01)
                      ColoredBox(
                        color: (infection ? secondary : primary)
                            .withValues(alpha: flashAlpha),
                      ),

                    // Centered announcement card
                    SafeArea(
                      child: Center(
                        child: Transform.translate(
                          offset: Offset(shake, 0),
                          child: Transform.scale(
                            scale: cardScale,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  // Top pill tag
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: (infection ? secondary : primary)
                                          .withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(20),
                                      border: Border.all(
                                        color: (infection ? secondary : primary)
                                            .withValues(alpha: 0.72),
                                      ),
                                    ),
                                    child: Text(
                                      infection
                                          ? 'OUTBREAK · CONTAGION SPREADS'
                                          : 'ELIMINATION CONFIRMED',
                                      style: ShadowTheme.badgeFont(
                                        size: 10.5,
                                        letterSpacing: 1.8,
                                        color: infection ? secondary : Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 22),

                                  // Crest emblem (morphs into Hunter reticle in Infection!)
                                  Transform.scale(
                                    scale: iconScale,
                                    child: Container(
                                      width: 104,
                                      height: 104,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        gradient: RadialGradient(
                                          colors: [
                                            (morphDone ? secondary : primary)
                                                .withValues(alpha: 0.42),
                                            Colors.black.withValues(alpha: 0.55),
                                          ],
                                        ),
                                        border: Border.all(
                                          color: morphDone ? secondary : primary,
                                          width: 3,
                                        ),
                                        boxShadow: [
                                          BoxShadow(
                                            color: (morphDone ? secondary : primary)
                                                .withValues(alpha: 0.48),
                                            blurRadius: 28,
                                            spreadRadius: 2,
                                          ),
                                        ],
                                      ),
                                      child: Icon(
                                        infection
                                            ? (morphDone
                                                ? Icons.my_location_rounded
                                                : Icons.coronavirus_rounded)
                                            : Icons.person_off_rounded,
                                        size: 52,
                                        color: morphDone
                                            ? secondary
                                            : Colors.white,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 20),

                                  // Player nickname + OUT / INFECTED headline
                                  Text(
                                    ev.isSelf ? 'YOU' : name,
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ShadowTheme.heroFont(
                                      size: 32,
                                      color: Colors.white,
                                      letterSpacing: -0.6,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  ShimmerSweep(
                                    borderRadius: 12,
                                    period: const Duration(milliseconds: 1400),
                                    intensity: 0.40,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 2,
                                      ),
                                      child: Text(
                                        infection
                                            ? (ev.isSelf
                                                ? 'GOT INFECTED!'
                                                : 'IS INFECTED!')
                                            : (ev.isSelf ? 'ARE OUT!' : 'IS OUT!'),
                                        textAlign: TextAlign.center,
                                        style: ShadowTheme.brandFont(
                                          size: 40,
                                          color: infection ? secondary : primary,
                                          letterSpacing: 2.2,
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Signature Infection "+1 HUNTER" conversion banner!
                                  if (infection) ...[
                                    const SizedBox(height: 18),
                                    Opacity(
                                      opacity: bonusFade,
                                      child: Transform.scale(
                                        scale: bonusScale,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 20,
                                            vertical: 12,
                                          ),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                primary.withValues(alpha: 0.92),
                                                const Color(0xFFB71C1C)
                                                    .withValues(alpha: 0.92),
                                              ],
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(20),
                                            border: Border.all(
                                              color: secondary,
                                              width: 2,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: secondary
                                                    .withValues(alpha: 0.38),
                                                blurRadius: 22,
                                                spreadRadius: 1,
                                              ),
                                            ],
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.person_add_alt_1_rounded,
                                                color: secondary,
                                                size: 24,
                                              ),
                                              const SizedBox(width: 10),
                                              Flexible(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      '+1 HUNTER',
                                                      style: ShadowTheme
                                                          .brandFont(
                                                        size: 20,
                                                        color: secondary,
                                                        letterSpacing: 1.6,
                                                      ),
                                                    ),
                                                    Text(
                                                      ev.isSelf
                                                          ? 'You joined the Hunters!'
                                                          : 'Hunters gained one more (${ev.huntersCount} total)',
                                                      style: ShadowTheme
                                                          .bodyFont(
                                                        size: 12,
                                                        weight: FontWeight.w700,
                                                        color: Colors.white,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],

                                  if (ev.showRunnersLeft) ...[
                                    const SizedBox(height: 16),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 7,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black
                                            .withValues(alpha: 0.52),
                                        borderRadius: BorderRadius.circular(18),
                                        border: Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.20),
                                        ),
                                      ),
                                      child: Text(
                                        '${ev.runnersLeft} RUNNER${ev.runnersLeft == 1 ? '' : 'S'} LEFT',
                                        style: ShadowTheme.badgeFont(
                                          size: 11.5,
                                          letterSpacing: 1.5,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _CatchVfxPainter extends CustomPainter {
  final double t;
  final Color primary;
  final Color secondary;
  final bool infection;
  final List<_CatchSpark> sparks;

  const _CatchVfxPainter({
    required this.t,
    required this.primary,
    required this.secondary,
    required this.infection,
    required this.sparks,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width * 0.5, size.height * 0.45);
    final burstT = (t / 0.58).clamp(0.0, 1.0);
    final ease = Curves.easeOutCubic.transform(burstT);

    // Expanding double shockwave rings (plus a third contagion ring in Infection)
    final ringCount = infection ? 3 : 2;
    for (var i = 0; i < ringCount; i++) {
      final rt = ((t * 1.45) - i * 0.14).clamp(0.0, 1.0);
      if (rt > 0 && rt < 1) {
        final ringColor = (infection && i.isOdd) ? secondary : primary;
        canvas.drawCircle(
          center,
          36 + Curves.easeOutCubic.transform(rt) * size.width * 0.72,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = (1 - rt) * 5.2
            ..color = ringColor.withValues(alpha: (1 - rt) * 0.60),
        );
      }
    }

    // Crossed elimination slash lines fading swiftly
    if (t < 0.52) {
      final st = Curves.easeOutCubic.transform((t / 0.22).clamp(0.0, 1.0));
      final fade = (1.0 - (t / 0.52)).clamp(0.0, 1.0);
      final slashPaint = Paint()
        ..color = (infection ? secondary : primary).withValues(alpha: fade * 0.55)
        ..strokeWidth = 3.2 * fade
        ..strokeCap = StrokeCap.round;
      final span = size.width * 0.42 * st;
      canvas.drawLine(
        center + Offset(-span, -span),
        center + Offset(span, span),
        slashPaint,
      );
      if (!infection) {
        canvas.drawLine(
          center + Offset(span, -span),
          center + Offset(-span, span),
          slashPaint,
        );
      }
    }

    // Radial sparks / bio-spores
    final sparkFade = (1.0 - Curves.easeIn.transform(burstT)).clamp(0.0, 1.0);
    final paint = Paint()..style = PaintingStyle.fill;
    for (final s in sparks) {
      final dist = 42 + ease * s.speed * 1.4;
      final pt =
          center + Offset(math.cos(s.angle) * dist, math.sin(s.angle) * dist);
      final c = s.alt ? secondary : primary;
      paint.color = c.withValues(alpha: sparkFade * 0.90);
      canvas.drawCircle(pt, s.radius * (1 - burstT * 0.35), paint);
      paint.color = Colors.white.withValues(alpha: sparkFade * 0.72);
      canvas.drawCircle(pt, s.radius * 0.38, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CatchVfxPainter oldDelegate) =>
      oldDelegate.t != t ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary;
}
