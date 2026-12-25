import 'package:flutter/material.dart';

import '../theme/shadow_theme.dart';
import 'home_screen.dart';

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
  late final List<Animation<double>> _letterFades;
  late final List<Animation<Offset>> _letterSlides;
  late final Animation<double> _lineScale;
  late final Animation<double> _tagFade;
  late final Animation<double> _iconScale;
  late final Animation<double> _iconFade;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    _letterStyle = ShadowTheme.brandFont(
      size: 38,
      color: Colors.white,
      letterSpacing: 1.5,
    );
    _taglineStyle = ShadowTheme.badgeFont(
      size: 11,
      letterSpacing: 3.6,
      color: Colors.white.withValues(alpha: 0.85),
    );

    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed) {
          _enterHome();
        }
      });

    _iconScale = Tween<double>(begin: 0.4, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.32, curve: Curves.easeOutBack),
      ),
    );
    _iconFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.0, 0.22, curve: Curves.easeOut),
    );

    // Staggered letter-by-letter cascade (GPU-only fade + slide)
    _letterFades = List.generate(_word.length, (i) {
      final start = 0.16 + i * 0.042;
      final end = (start + 0.24).clamp(0.0, 1.0);
      return CurvedAnimation(
        parent: _controller,
        curve: Interval(start, end, curve: Curves.easeOut),
      );
    });

    _letterSlides = List.generate(_word.length, (i) {
      final start = 0.16 + i * 0.042;
      final end = (start + 0.28).clamp(0.0, 1.0);
      return Tween<Offset>(
        begin: const Offset(0, 0.45),
        end: Offset.zero,
      ).animate(
        CurvedAnimation(
          parent: _controller,
          curve: Interval(start, end, curve: Curves.easeOutCubic),
        ),
      );
    });

    _lineScale = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.56, 0.82, curve: Curves.easeInOutCubic),
    );
    _tagFade = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.64, 0.88, curve: Curves.easeOut),
    );

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _controller.forward();
    });
  }

  void _enterHome() {
    if (_navigated || !mounted) return;
    _navigated = true;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 340),
        pageBuilder: (_, __, ___) => const HomeScreen(),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOut,
            ),
            child: child,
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
        backgroundColor: ShadowTheme.signalRed,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Clean minimal emblem
              FadeTransition(
                opacity: _iconFade,
                child: ScaleTransition(
                  scale: _iconScale,
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white,
                    ),
                    child: const Icon(
                      Icons.radar_rounded,
                      size: 38,
                      color: ShadowTheme.signalRed,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 22),

              // Smooth staggered letter cascade
              Row(
                mainAxisSize: MainAxisSize.min,
                children: List.generate(_word.length, (i) {
                  return FadeTransition(
                    opacity: _letterFades[i],
                    child: SlideTransition(
                      position: _letterSlides[i],
                      child: Text(_word[i], style: _letterStyle),
                    ),
                  );
                }),
              ),
              const SizedBox(height: 10),

              // Razor-thin center-out underline reveal
              AnimatedBuilder(
                animation: _lineScale,
                builder: (_, __) => Container(
                  width: 140 * _lineScale.value,
                  height: 2.5,
                  decoration: BoxDecoration(
                    color: Colors.white,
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
      ),
    );
  }
}
