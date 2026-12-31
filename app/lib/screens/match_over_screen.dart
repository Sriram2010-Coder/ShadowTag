import 'package:flutter/material.dart';

import '../models/game_models.dart';
import '../services/fitness_integration_service.dart';
import '../services/game_engine.dart';
import '../services/stats_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/vfx_effects.dart';
import 'home_screen.dart';
import 'lobby_screen.dart';

class MatchOverScreen extends StatefulWidget {
  final GameSessionController controller;
  final double distanceMeters;
  final double calories;

  const MatchOverScreen({
    super.key,
    required this.controller,
    this.distanceMeters = 0,
    this.calories = 0,
  });

  @override
  State<MatchOverScreen> createState() => _MatchOverScreenState();
}

class _MatchOverScreenState extends State<MatchOverScreen> {
  bool _fitnessEnabled = false;
  bool _savedToHealthConnect = false;
  bool _handedOffToLobby = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onStateChanged);
    _recordStats();
  }

  void _onStateChanged() {
    if (!mounted || _handedOffToLobby) return;
    final state = widget.controller.state;
    if (state != null && state.phase == RoomPhase.lobby) {
      _handedOffToLobby = true;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => LobbyScreen(controller: widget.controller),
        ),
      );
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onStateChanged);
    if (!_handedOffToLobby) {
      widget.controller.dispose();
    }
    super.dispose();
  }

  Future<void> _recordStats() async {
    final fitness = await StatsService.isFitnessEnabled();
    if (mounted) setState(() => _fitnessEnabled = fitness);

    final state = widget.controller.state;
    if (state == null || state.winner == null) return;
    final huntersWon = state.winner == 'hunters';
    final selfRole = state.self.role;
    final won = (huntersWon && selfRole == PlayerRole.hunter) ||
        (!huntersWon && selfRole == PlayerRole.runner);
    await StatsService.recordMatch(
      won: won,
      survivalSeconds: state.matchDurationSeconds ?? 0,
      distanceMeters: widget.distanceMeters,
      calories: widget.calories,
    );

    final endMs = DateTime.now().millisecondsSinceEpoch;
    final startMs =
        state.startedAt ?? (endMs - (state.matchDurationSeconds ?? 1) * 1000);
    final hcSaved =
        await FitnessIntegrationService.recordHealthConnectWorkout(
      startMs: startMs,
      endMs: endMs,
      distanceMeters: widget.distanceMeters,
      calories: widget.calories,
    );
    if (hcSaved && mounted) {
      setState(() => _savedToHealthConnect = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.controller.state;
    final huntersWon = state?.winner == 'hunters';
    final duration = state?.matchDurationSeconds ?? 0;
    final accent =
        huntersWon ? ShadowTheme.signalRed : ShadowTheme.runnerAccent;

    final burstColors = huntersWon
        ? [
            ShadowTheme.signalRed,
            ShadowTheme.warningAmber,
            Colors.white,
            const Color(0xFFFF6B8A),
          ]
        : [
            ShadowTheme.runnerAccent,
            const Color(0xFF85CED1),
            ShadowTheme.fitnessLime,
            Colors.white,
          ];

    return Scaffold(
      backgroundColor: ShadowTheme.bg,
      body: Stack(
        children: [
          Positioned.fill(
            child: AmbientParticleField(
              count: 22,
              color: accent,
              opacity: 0.36,
            ),
          ),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Bold Scram-style hero card with pop-in & specular sweep
                      PopInEntrance(
                        duration: const Duration(milliseconds: 520),
                        child: ShimmerSweep(
                          borderRadius: 28,
                          period: const Duration(milliseconds: 3200),
                          intensity: 0.32,
                          child: Container(
                            padding: const EdgeInsets.all(24),
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius: BorderRadius.circular(28),
                              boxShadow: [
                                BoxShadow(
                                  color: accent.withValues(alpha: 0.38),
                                  blurRadius: 28,
                                  offset: const Offset(0, 10),
                                ),
                              ],
                            ),
                            child: Column(
                              children: [
                                Text(
                                  huntersWon
                                      ? 'HUNTERS WIN.'
                                      : 'RUNNERS\nSURVIVED.',
                                  textAlign: TextAlign.center,
                                  style: ShadowTheme.heroFont(
                                    size: 34,
                                    height: 0.98,
                                    letterSpacing: -1,
                                    color: huntersWon
                                        ? Colors.white
                                        : Colors.black,
                                  ),
                                ),
                                const SizedBox(height: 16),
                                AnimatedDurationText(
                                  seconds: duration,
                                  style: ShadowTheme.monoFont(
                                    size: 46,
                                    color: huntersWon
                                        ? Colors.white
                                        : Colors.black,
                                  ),
                                ),
                                Text(
                                  'TIME',
                                  style: ShadowTheme.badgeFont(
                                    size: 11,
                                    letterSpacing: 1.5,
                                    color: huntersWon
                                        ? Colors.white70
                                        : Colors.black54,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),

                  if (_fitnessEnabled && state != null) ...[
                    TacticalPanel(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'SQUAD HEALTH',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 1.4,
                                  color: ShadowTheme.fitnessLime,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () =>
                                    FitnessIntegrationService.shareWorkout(
                                  durationSeconds: duration,
                                  distanceMeters: widget.distanceMeters,
                                  calories: widget.calories,
                                ),
                                style: TextButton.styleFrom(
                                  foregroundColor: ShadowTheme.fitnessLime,
                                  padding: EdgeInsets.zero,
                                  minimumSize: const Size(0, 28),
                                ),
                                icon: const Icon(Icons.share_rounded, size: 15),
                                label: const Text(
                                  'Share run',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_savedToHealthConnect)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.check_circle_rounded,
                                    size: 14,
                                    color: ShadowTheme.fitnessLime,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'Saved to Health Connect',
                                    style: ShadowTheme.bodyFont(
                                      size: 11.5,
                                      color: ShadowTheme.fitnessLime,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          for (final p in state.players)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(
                                    child: Text(
                                      p.id == state.self.id
                                          ? '${p.nickname} (You)'
                                          : p.nickname,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${(p.healthDetails.distanceMeters / 1000).toStringAsFixed(2)}km · ${p.healthDetails.calories.round()}kcal · ${p.healthDetails.staminaPercent}%',
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                      color: ShadowTheme.fitnessLime,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  if (state?.self.isHost ?? false)
                    ElevatedButton.icon(
                      onPressed: () async {
                        if (_handedOffToLobby) return;
                        _handedOffToLobby = true;
                        await widget.controller.playAgain();
                        if (!context.mounted) return;
                        Navigator.of(context).pushReplacement(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                LobbyScreen(controller: widget.controller),
                          ),
                        );
                      },
                      icon: const Icon(Icons.replay_rounded),
                      label: const Text('Play again'),
                    ),
                  const SizedBox(height: 10),
                  OutlinedButton(
                    onPressed: () {
                      if (Navigator.of(context).canPop()) {
                        Navigator.of(context).popUntil((route) => route.isFirst);
                      } else {
                        Navigator.of(context).pushAndRemoveUntil(
                          MaterialPageRoute<void>(
                            builder: (_) => const HomeScreen(),
                          ),
                          (_) => false,
                        );
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: ShadowTheme.textSecondary,
                      side: BorderSide(color: ShadowTheme.borderBright),
                      padding: const EdgeInsets.symmetric(vertical: 15),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                      ),
                    ),
                    child: const Text('Home'),
                  ),
                ],
              ),
            ),
          ),
          ),
          ),
          Positioned.fill(
            child: ConfettiBurstOverlay(colors: burstColors),
          ),
        ],
      ),
    );
  }
}
