import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../config.dart';
import '../models/game_models.dart';
import '../services/game_engine.dart';
import '../services/stats_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/vfx_effects.dart';
import 'home_screen.dart';
import 'match_map_screen.dart';
import 'onboarding_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  static const _word = 'SHADOWTAG';

  late final AnimationController _controller;
  late final TextStyle _letterStyle;
  late final TextStyle _taglineStyle;
  late final Animation<double> _ringProgress;
  late final Animation<double> _reticleSpin;
  late final Animation<double> _wordTrack;
  late final Animation<double> _wordFade;
  late final Animation<double> _lineScale;
  late final Animation<double> _tagFade;
  late final Animation<double> _iconScale;
  late final Animation<double> _iconFade;
  bool _navigated = false;
  String _logoId = '13';

  @override
  void initState() {
    super.initState();
    StatsService.getLogoId().then((id) {
      if (mounted) setState(() => _logoId = id);
    }).catchError((_) {});
    _letterStyle = ShadowTheme.brandFont(
      size: 38,
      color: Colors.white,
      letterSpacing: 1.5,
    );
    _taglineStyle = ShadowTheme.badgeFont(
      size: 11,
      letterSpacing: 3.6,
      color: Colors.white.withValues(alpha: 0.88),
    );

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _enterHome();
        }
      });

    _iconScale = Tween<double>(begin: 0.35, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.34, curve: Curves.easeOutBack),
      ),
    );
    _iconFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.22, curve: Curves.easeOut),
    );

    _ringProgress = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.08, 0.72, curve: Curves.easeOutCubic),
    );
    _reticleSpin = Tween<double>(begin: -0.65, end: 0.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.05, 0.48, curve: Curves.easeOutExpo),
      ),
    );

    _wordFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.24, 0.54, curve: Curves.easeOut),
    );
    _wordTrack = Tween<double>(begin: -2.0, end: 1.8).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.24, 0.64, curve: Curves.easeOutCubic),
      ),
    );

    _lineScale = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.52, 0.80, curve: Curves.easeInOutCubic),
    );
    _tagFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.62, 0.88, curve: Curves.easeOut),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.forward();
    });
  }

  Future<void> _enterHome() async {
    if (_navigated || !mounted) return;
    _navigated = true;
    Widget next = const HomeScreen();
    try {
      final done = await StatsService.isOnboardingComplete();
      if (!mounted) {
        _navigated = false;
        return;
      }

      next = done ? const HomeScreen() : const OnboardingScreen();
      if (done) {
        final session = await StatsService.getActiveSession();
        if (session != null && mounted) {
          final controller = WorkerGameController(
            workerBaseUrl: defaultWorkerWsUrl,
            roomCode: session.roomCode,
            playerId: session.playerId,
            nickname: session.nickname,
          );
          final completer = Completer<bool>();
          void onUpdate() {
            final s = controller.state;
            if (s != null && !completer.isCompleted) {
              completer.complete(
                s.phase == RoomPhase.headStart || s.phase == RoomPhase.active,
              );
            }
          }

          controller.addListener(onUpdate);
          onUpdate();
          final active = await completer.future.timeout(
            const Duration(seconds: 4),
            onTimeout: () => false,
          );
          controller.removeListener(onUpdate);

          if (active && mounted) {
            next = MatchMapScreen(controller: controller);
          } else {
            final receivedDefinitiveState = controller.state != null;
            controller.dispose();
            if (mounted && receivedDefinitiveState) {
              await StatsService.clearActiveSession();
            }
          }
        }
      }
    } catch (_) {
      next = const HomeScreen();
    }

    if (!mounted) {
      _navigated = false;
      return;
    }
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 360),
        pageBuilder: (_, __, ___) => next,
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return FadeTransition(
            opacity: curved,
            child: ScaleTransition(
              scale: Tween<double>(begin: 1.04, end: 1.0).animate(curved),
              child: child,
            ),
          );
        },
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _enterHome,
      child: Scaffold(
        backgroundColor: ShadowTheme.bg,
        body: Stack(
          alignment: Alignment.center,
          children: [
            const Positioned.fill(
              child: AmbientParticleField(
                count: 26,
                opacity: 0.45,
              ),
            ),
            // Expanding Signal Red shockwave rings
            RepaintBoundary(
              child: AnimatedBuilder(
                animation: _ringProgress,
                builder: (_, __) => CustomPaint(
                  size: const Size(290, 290),
                  painter: _SplashShockwavePainter(_ringProgress.value),
                ),
              ),
            ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Rotating target-lock reticle + new ShadowTag emblem
                  SizedBox(
                    width: 152,
                    height: 152,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        RepaintBoundary(
                          child: AnimatedBuilder(
                            animation: _reticleSpin,
                            builder: (_, __) => Transform.rotate(
                              angle: _reticleSpin.value * math.pi,
                              child: CustomPaint(
                                size: const Size(146, 146),
                                painter: _ReticleBracketPainter(
                                  opacity: _iconFade.value,
                                ),
                              ),
                            ),
                          ),
                        ),
                        FadeTransition(
                          opacity: _iconFade,
                          child: ScaleTransition(
                            scale: _iconScale,
                            child: Container(
                              width: 120,
                              height: 120,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                boxShadow: [
                                  BoxShadow(
                                    color: ShadowTheme.signalRed
                                        .withValues(alpha: 0.42),
                                    blurRadius: 28,
                                    spreadRadius: 2,
                                  ),
                                ],
                              ),
                              child: ClipOval(
                                child: Image.asset(
                                  'assets/logos/logo_$_logoId.png',
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, __, ___) => Image.asset(
                                    'assets/logo.png',
                                    fit: BoxFit.cover,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),

                  // Smooth tracking expansion wordmark
                  AnimatedBuilder(
                    animation: _wordFade,
                    builder: (_, __) => Opacity(
                      opacity: _wordFade.value,
                      child: Text(
                        _word,
                        style: _letterStyle.copyWith(
                          letterSpacing: _wordTrack.value,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Razor-thin center-out underline reveal
                  AnimatedBuilder(
                    animation: _lineScale,
                    builder: (_, __) => Container(
                      width: 150 * _lineScale.value,
                      height: 2.5,
                      decoration: BoxDecoration(
                        color: ShadowTheme.signalRed,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  // Minimal tagline
                  FadeTransition(
                    opacity: _tagFade,
                    child: Text('GPS HIDE & SEEK', style: _taglineStyle),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SplashShockwavePainter extends CustomPainter {
  final double progress;
  const _SplashShockwavePainter(this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;
    final center = Offset(size.width / 2, size.height / 2);
    for (var i = 0; i < 2; i++) {
      final p = ((progress - i * 0.22) / 0.78).clamp(0.0, 1.0);
      if (p <= 0) continue;
      canvas.drawCircle(
        center,
        36 + p * 96,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 * (1 - p)
          ..color = ShadowTheme.signalRed.withValues(alpha: (1 - p) * 0.55),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SplashShockwavePainter oldDelegate) =>
      oldDelegate.progress != progress;
}

class _ReticleBracketPainter extends CustomPainter {
  final double opacity;
  const _ReticleBracketPainter({required this.opacity});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = ShadowTheme.signalRed.withValues(alpha: opacity * 0.78)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const arm = 16.0;
    final w = size.width;
    final h = size.height;
    // Top-left
    canvas.drawPath(
      Path()
        ..moveTo(0, arm)
        ..lineTo(0, 0)
        ..lineTo(arm, 0),
      paint,
    );
    // Top-right
    canvas.drawPath(
      Path()
        ..moveTo(w - arm, 0)
        ..lineTo(w, 0)
        ..lineTo(w, arm),
      paint,
    );
    // Bottom-left
    canvas.drawPath(
      Path()
        ..moveTo(0, h - arm)
        ..lineTo(0, h)
        ..lineTo(arm, h),
      paint,
    );
    // Bottom-right
    canvas.drawPath(
      Path()
        ..moveTo(w - arm, h)
        ..lineTo(w, h)
        ..lineTo(w, h - arm),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _ReticleBracketPainter oldDelegate) =>
      oldDelegate.opacity != opacity;
}
