import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../theme/shadow_theme.dart';

class HowItWorksScreen extends StatefulWidget {
  const HowItWorksScreen({super.key});

  @override
  State<HowItWorksScreen> createState() => _HowItWorksScreenState();
}

class _HowItWorksScreenState extends State<HowItWorksScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _slideProgress;
  late final AnimationController _sceneAnim;
  int _index = 0;

  static const _slides = [
    (
      tag: 'STEP 1 · HOST OR JOIN',
      title: 'Create a room\nwith your squad.',
      body: 'Start a multiplayer lobby with a 6-digit code and invite at least 2 friends to begin.',
    ),
    (
      tag: 'STEP 2 · DRAW THE ZONE',
      title: 'Sketch any real\nstreet boundary.',
      body: 'Use Circle or Freehand Draw on satellite maps. Stray outside for 30s and your GPS is exposed.',
    ),
    (
      tag: 'STEP 3 · AUTO TEAMS',
      title: 'Balanced teams.\n6 game modes.',
      body: '1 Hunter per 5 Runners automatically. Pick Classic, Outbreak, Imposter, Mr. X, Curfew, or Random.',
    ),
    (
      tag: 'STEP 4 · HEAD START',
      title: 'Runners scatter\nand take cover.',
      body: 'Hunters wait while the countdown ticks. Runners see teammates live—never Hunters.',
    ),
    (
      tag: 'STEP 5 · RADAR PINGS',
      title: 'Snapshots & items\nshape the chase.',
      body: 'Every cycle, a ping reveals Runner spots. Use Ghost Cloak, Decoy, or Pulse Scan to outplay.',
    ),
    (
      tag: 'STEP 6 · SHRINK & RADIO',
      title: 'Zone tightens.\nSquads stay sharp.',
      body: 'As the match timer drops, the safe zone shrinks inward. Coordinate over your team Walkie-Talkie.',
    ),
    (
      tag: 'STEP 7 · QR TAG TO WIN',
      title: 'Scan QR or code\nto tag Runners.',
      body: 'Hunters catch Runners in person and scan their Tag QR—even from the lock screen—to win.',
    ),
  ];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _slideProgress = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 4800),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          if (_index < _slides.length - 1) {
            _goTo(_index + 1);
          }
        }
      });

    _sceneAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();

    _slideProgress.forward();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_sceneAnim.isAnimating) _sceneAnim.repeat();
      if (!_slideProgress.isAnimating &&
          _slideProgress.status != AnimationStatus.completed) {
        _slideProgress.forward();
      }
    } else {
      if (_sceneAnim.isAnimating) _sceneAnim.stop();
      if (_slideProgress.isAnimating) _slideProgress.stop();
    }
  }

  void _goTo(int next) {
    setState(() => _index = next.clamp(0, _slides.length - 1));
    _slideProgress
      ..reset()
      ..forward();
  }

  void _restart() {
    _goTo(0);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _slideProgress.dispose();
    _sceneAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final slide = _slides[_index];
    final isLast = _index == _slides.length - 1;

    return Scaffold(
      backgroundColor: const Color(0xFF0E0B0A),
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) {
          final w = MediaQuery.of(context).size.width;
          if (details.globalPosition.dx < w * 0.32 && _index > 0) {
            _goTo(_index - 1);
          } else if (_index < _slides.length - 1) {
            _goTo(_index + 1);
          }
        },
        child: Stack(
          children: [
            // Full-bleed animated city-map scene
            Positioned.fill(
              child: AnimatedBuilder(
                animation: Listenable.merge([_slideProgress, _sceneAnim]),
                builder: (_, __) => CustomPaint(
                  painter: _HowItWorksMapPainter(
                    slideIndex: _index,
                    slideT: _slideProgress.value,
                    loopT: _sceneAnim.value,
                  ),
                ),
              ),
            ),

            // Subtle top & bottom gradient scrim for readability
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.65),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.85),
                      ],
                      stops: const [0.0, 0.25, 0.58, 1.0],
                    ),
                  ),
                ),
              ),
            ),

            // Foreground HUD
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Auto-advancing story progress bars + Skip/Done
                    Row(
                      children: [
                        Expanded(
                          child: AnimatedBuilder(
                            animation: _slideProgress,
                            builder: (_, __) {
                              return Row(
                                children: List.generate(_slides.length, (i) {
                                  final fill = i < _index
                                      ? 1.0
                                      : i == _index
                                          ? _slideProgress.value
                                          : 0.0;
                                  return Expanded(
                                    child: Container(
                                      height: 3.5,
                                      margin: const EdgeInsets.only(right: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.22),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: FractionallySizedBox(
                                        alignment: Alignment.centerLeft,
                                        widthFactor: fill,
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: Colors.white,
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              );
                            },
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(
                            isLast ? 'Done' : 'Skip',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                        ),
                      ],
                    ),

                    // Scram-style Split Live HUD (appears from Slide 2+)
                    AnimatedOpacity(
                      duration: const Duration(milliseconds: 280),
                      opacity: _index >= 1 ? 1.0 : 0.0,
                      child: AnimatedBuilder(
                        animation: _slideProgress,
                        builder: (_, __) {
                          final countdownSec = _index == 1
                              ? (60 - (_slideProgress.value * 40).round())
                              : (10 - (_slideProgress.value * 10).round())
                                  .clamp(0, 10);
                          final pingFill = _index >= 2 ? _slideProgress.value : 0.0;
                          return Container(
                            margin: const EdgeInsets.only(top: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xD9151110),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.12),
                              ),
                            ),
                            child: IntrinsicHeight(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 12,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            _index == 1
                                                ? 'Head start'
                                                : 'Time left',
                                            style: TextStyle(
                                              fontSize: 11,
                                              color: ShadowTheme.textSecondary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            _index == 1
                                                ? '0:${countdownSec.toString().padLeft(2, '0')}'
                                                : '24:${countdownSec.toString().padLeft(2, '0')}',
                                            style: ShadowTheme.monoFont(
                                              size: 26,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 1,
                                    color: Colors.white.withValues(alpha: 0.1),
                                  ),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 12,
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Text(
                                                'Next ping',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color:
                                                      ShadowTheme.textSecondary,
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                              Text(
                                                _index >= 4
                                                    ? '0:${countdownSec.toString().padLeft(2, '0')}'
                                                    : '—',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 8),
                                          ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(4),
                                            child: LinearProgressIndicator(
                                              value: pingFill,
                                              minHeight: 5,
                                              backgroundColor:
                                                  ShadowTheme.surfaceElevated,
                                              valueColor:
                                                  AlwaysStoppedAnimation<
                                                      Color>(
                                                ShadowTheme.signalRed,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            'Hunters see every runner',
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: ShadowTheme.textSecondary,
                                            ),
                                          ),
                                        ],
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

                    const Spacer(),

                    // Bottom Scram-style narration card
                    Container(
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: const Color(0xEB151110),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.1),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            slide.tag,
                            style: ShadowTheme.badgeFont(
                              size: 11,
                              letterSpacing: 1.5,
                              color: ShadowTheme.signalRed,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            slide.title,
                            style: ShadowTheme.heroFont(
                              size: 28,
                              height: 1.05,
                              letterSpacing: -0.8,
                            ),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            slide.body,
                            style: TextStyle(
                              fontSize: 14,
                              color: ShadowTheme.textSecondary,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 18),
                          if (!isLast)
                            SizedBox(
                              width: double.infinity,
                              child: ElevatedButton(
                                onPressed: () => _goTo(_index + 1),
                                child: const Text('Next'),
                              ),
                            )
                          else
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: _restart,
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: BorderSide(
                                        color: ShadowTheme.borderBright,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 15,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                    ),
                                    child: const Text(
                                      'Watch again',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: ElevatedButton(
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                    child: const Text('Start playing'),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Custom-painted animated dark miniature city block inspired by Scram's walkthrough.
class _HowItWorksMapPainter extends CustomPainter {
  final int slideIndex;
  final double slideT;
  final double loopT;

  const _HowItWorksMapPainter({
    required this.slideIndex,
    required this.slideT,
    required this.loopT,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height * 0.44);

    // 1. Dark street ground
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF191817),
    );

    // 2. Street grid lines
    final roadPaint = Paint()
      ..color = const Color(0xFF282523)
      ..strokeWidth = 14;
    for (var x = 0.0; x <= size.width; x += 92) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), roadPaint);
    }
    for (var y = 0.0; y <= size.height; y += 108) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), roadPaint);
    }

    // 3. Subtle city blocks & central park
    final blockPaint = Paint()..color = const Color(0xFF23201E);
    final blockBorder = Paint()
      ..color = const Color(0xFF322D2A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;

    for (var gx = 0; gx < 5; gx++) {
      for (var gy = 0; gy < 9; gy++) {
        final rect = Rect.fromLTWH(
          gx * 92 + 12,
          gy * 108 + 12,
          68,
          84,
        );
        final isPark = rect.contains(center);
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(6)),
          isPark ? (Paint()..color = const Color(0xFF222E24)) : blockPaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect, const Radius.circular(6)),
          blockBorder,
        );
        if (isPark) {
          // Draw tiny stylized trees inside the central park
          final treePaint = Paint()..color = const Color(0xFF344B37);
          for (var tx = 0; tx < 3; tx++) {
            for (var ty = 0; ty < 3; ty++) {
              canvas.drawCircle(
                Offset(rect.left + 15 + tx * 19, rect.top + 18 + ty * 24),
                6.5,
                treePaint,
              );
            }
          }
        }
      }
    }

    // 4. Red Play Zone ring (draws/expands on slide 0, shrinks on slide 3)
    final baseRadius = math.min(size.width, size.height) * 0.36;
    final zoneCenter = slideIndex == 3
        ? center +
            Offset(
              math.sin(slideT * math.pi) * 18,
              -math.cos(slideT * math.pi) * 12,
            )
        : center;

    final zoneRadius = slideIndex == 0
        ? baseRadius * Curves.easeOutBack.transform(slideT.clamp(0.0, 1.0))
        : slideIndex == 3
            ? baseRadius * (1.0 - (slideT * 0.30))
            : baseRadius;

    final zoneFill = Paint()
      ..color = ShadowTheme.signalRed.withValues(alpha: 0.08);
    canvas.drawCircle(zoneCenter, zoneRadius, zoneFill);

    final zoneStroke = Paint()
      ..color = ShadowTheme.signalRed
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.0;
    canvas.drawCircle(zoneCenter, zoneRadius, zoneStroke);

    // 5. Animated players (scatter on slide 1, ping wave on slide 2, tag on slide 3)
    if (slideIndex >= 1) {
      final scatterT = slideIndex == 3
          ? Curves.easeOutCubic.transform(slideT.clamp(0.0, 1.0))
          : (slideIndex < 3 ? 0.35 : 1.0);
      final shrinkScale = slideIndex == 5 ? (1.0 - slideT * 0.28) : 1.0;

      final players = [
        ('You', const Offset(0.55, 0.72), Colors.white, false),
        ('Maya', const Offset(-0.62, -0.45), Colors.white, false),
        ('Priya', const Offset(-0.42, 0.65), Colors.white, false),
        (
          slideIndex == 6 && slideT > 0.40 ? 'Kai tagged' : 'Kai',
          const Offset(0.68, -0.35),
          slideIndex == 6 && slideT > 0.40
              ? ShadowTheme.signalRed
              : Colors.white,
          slideIndex == 6 && slideT > 0.40,
        ),
      ];

      for (final (name, dir, dotColor, tagged) in players) {
        final wobble = Offset(
          math.sin(loopT * 2 * math.pi + dir.dx * 4) * 5,
          math.cos(loopT * 2 * math.pi + dir.dy * 4) * 5,
        );
        final pos = center +
            Offset(dir.dx * baseRadius * 0.85 * scatterT * shrinkScale,
                dir.dy * baseRadius * 0.85 * scatterT * shrinkScale) +
            wobble;

        // Ping expanding pulse ring on slide 4 (Radar Pings)
        if (slideIndex == 4) {
          final pingR = 10 + (loopT * 52);
          final alpha = (1.0 - loopT).clamp(0.0, 1.0) * 0.75;
          canvas.drawCircle(
            pos,
            pingR,
            Paint()
              ..color = ShadowTheme.signalRed.withValues(alpha: alpha)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2.2,
          );
        }

        // Player dot
        canvas.drawCircle(pos, 9, Paint()..color = dotColor);
        canvas.drawCircle(
          pos,
          9,
          Paint()
            ..color = tagged ? Colors.white : Colors.black
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );

        // Name pill badge next to dot
        final tp = TextPainter(
          text: TextSpan(
            text: name,
            style: TextStyle(
              color: Colors.white,
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.2,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();

        final pillRect = Rect.fromLTWH(
          pos.dx + 13,
          pos.dy - 11,
          tp.width + 14,
          22,
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(pillRect, const Radius.circular(11)),
          Paint()
            ..color = tagged
                ? ShadowTheme.signalRed
                : const Color(0xE014100F),
        );
        tp.paint(canvas, Offset(pillRect.left + 7, pillRect.top + 4));
      }

      // Moving Hunter dot on slide 3 chasing Kai
      if (slideIndex == 3) {
        final chaseT = Curves.easeInOut.transform((slideT * 1.4).clamp(0.0, 1.0));
        final hunterStart = center + const Offset(-10, -10);
        final hunterEnd = center + Offset(0.56 * baseRadius * 0.85, -0.35 * baseRadius * 0.85);
        final hunterPos = Offset.lerp(hunterStart, hunterEnd, chaseT)!;

        // Vision cone
        canvas.drawCircle(
          hunterPos,
          28,
          Paint()..color = ShadowTheme.signalRed.withValues(alpha: 0.2),
        );
        canvas.drawCircle(
          hunterPos,
          10,
          Paint()..color = ShadowTheme.signalRed,
        );
        canvas.drawCircle(
          hunterPos,
          10,
          Paint()
            ..color = Colors.white
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HowItWorksMapPainter oldDelegate) =>
      oldDelegate.slideIndex != slideIndex ||
      oldDelegate.slideT != slideT ||
      oldDelegate.loopT != loopT;
}
