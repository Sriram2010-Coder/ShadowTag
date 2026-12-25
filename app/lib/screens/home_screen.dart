import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/game_models.dart';
import '../services/auth_service.dart';
import '../services/game_engine.dart';
import '../services/local_game_server.dart';
import '../services/stats_service.dart';
import '../services/update_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/animated_mode_card.dart';
import '../widgets/update_sheet.dart';
import 'auth_sheet.dart';
import 'how_it_works_sheet.dart';
import 'lobby_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const _prefNickname = 'shadowtag_nickname';
  static const _prefPlayerId = 'shadowtag_player_id';

  final _nicknameController = TextEditingController(text: 'Shadow');

  String _playerId = '';
  AgentStats _stats = const AgentStats();
  AuthAccount? _account;
  bool _fitnessEnabled = false;
  bool _offlineLan = false;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    _loadPrefsAndStats();
    _checkForAppUpdate();
  }

  Future<void> _checkForAppUpdate() async {
    final release = await UpdateService.checkForUpdate();
    if (release != null && mounted) {
      await showUpdateNotificationSheet(context, release);
    }
  }

  Future<void> _loadPrefsAndStats() async {
    final prefs = await SharedPreferences.getInstance();
    final savedName = prefs.getString(_prefNickname);
    var savedId = prefs.getString(_prefPlayerId);
    if (savedId == null || savedId.isEmpty) {
      savedId = _generateRandomId();
      await prefs.setString(_prefPlayerId, savedId);
    }
    final stats = await StatsService.load();
    final fitness = await StatsService.isFitnessEnabled();
    final account = await AuthService.loadSession();
    if (!mounted) return;
    setState(() {
      _playerId = savedId!;
      _stats = stats;
      _fitnessEnabled = fitness;
      _account = account;
      if (savedName != null && savedName.isNotEmpty) {
        _nicknameController.text = savedName;
      }
    });
  }

  Future<void> _saveNickname() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefNickname, _nicknameController.text.trim());
  }

  String _generateRandomId() {
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    final rng = Random.secure();
    return List.generate(12, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  String _generatePairNumber() {
    final rng = Random.secure();
    return (100000 + rng.nextInt(900000)).toString();
  }

  String get _effectiveNickname {
    final text = _nicknameController.text.trim();
    return text.isEmpty ? 'Shadow' : text;
  }

  String get _effectivePlayerId {
    if (_playerId.isNotEmpty) return _playerId;
    _playerId = _generateRandomId();
    return _playerId;
  }

  String get _rankTitle {
    if (_stats.wins >= 15) return 'Apex';
    if (_stats.wins >= 6) return 'Phantom';
    if (_stats.matchesPlayed >= 3) return 'Tracker';
    return 'Rookie';
  }

  Future<bool> _hasInternet() async {
    try {
      final host = Uri.parse(workerHttpBaseUrl).host;
      final res = await InternetAddress.lookup(host)
          .timeout(const Duration(milliseconds: 1400));
      return res.isNotEmpty && res.first.rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _hostGame({
    GameMode mode = GameMode.classic,
    bool lockRandomMode = false,
  }) async {
    HapticFeedback.lightImpact();
    await _saveNickname();
    final pairNumber = _generatePairNumber();

    var useOffline = _offlineLan;
    if (!useOffline) {
      final online = await _hasInternet();
      if (!online) {
        useOffline = true;
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'No internet — hosting Offline LAN room. Share your hotspot or Wi-Fi.',
              ),
            ),
          );
        }
      }
    }

    if (useOffline) {
      final server = await LocalGameServer.start(
        roomCode: pairNumber,
        hostName: _effectiveNickname,
      );
      final controller = WorkerGameController(
        workerBaseUrl: server.wsBaseUrl,
        roomCode: pairNumber,
        playerId: _effectivePlayerId,
        nickname: _effectiveNickname,
        initialRole: PlayerRole.hunter,
        isOfflineLan: true,
        lanEndpointLabel: server.endpointLabel,
        lanJoinUri: server.joinUri,
        onDispose: server.dispose,
      );
      controller.updateConfig(
        MatchConfig(mode: mode, isRandomMode: lockRandomMode),
      );
      if (!mounted) {
        controller.dispose();
        return;
      }
      _openLobby(controller, lockRandomMode: lockRandomMode);
      return;
    }

    final controller = WorkerGameController(
      workerBaseUrl: defaultWorkerWsUrl,
      roomCode: pairNumber,
      playerId: _effectivePlayerId,
      nickname: _effectiveNickname,
      initialRole: PlayerRole.hunter,
    );
    controller.updateConfig(
      MatchConfig(mode: mode, isRandomMode: lockRandomMode),
    );
    if (!mounted) {
      controller.dispose();
      return;
    }
    _openLobby(controller, lockRandomMode: lockRandomMode);
  }

  Future<void> _showJoinSheet() async {
    HapticFeedback.selectionClick();
    final result = await showModalBottomSheet<_JoinTarget>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ShadowTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => const _JoinCodeSheet(),
    );
    if (result == null) return;
    await _saveNickname();
    final controller = WorkerGameController(
      workerBaseUrl: result.isOffline ? result.wsBaseUrl : defaultWorkerWsUrl,
      roomCode: result.roomCode,
      playerId: _effectivePlayerId,
      nickname: _effectiveNickname,
      initialRole: PlayerRole.runner,
      isOfflineLan: result.isOffline,
      lanEndpointLabel: result.endpointLabel,
    );
    _openLobby(controller);
  }

  Future<void> _hostRandomMode() async {
    HapticFeedback.mediumImpact();
    const pool = GameMode.values;
    final picked = pool[Random.secure().nextInt(pool.length)];
    await _hostGame(mode: picked, lockRandomMode: true);
  }

  Future<void> _editNicknameDialog() async {
    HapticFeedback.selectionClick();
    final result = await showDialog<String>(
      context: context,
      builder: (_) => _CallsignDialog(initialName: _effectiveNickname),
    );
    if (result != null && result.isNotEmpty) {
      setState(() => _nicknameController.text = result);
      await _saveNickname();
    }
  }

  Future<void> _openLobby(
    GameSessionController controller, {
    bool lockRandomMode = false,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => LobbyScreen(
          controller: controller,
          lockRandomMode: lockRandomMode,
        ),
      ),
    );
    await _loadPrefsAndStats();
  }

  Future<void> _openAuthSheet() async {
    HapticFeedback.selectionClick();
    final signedIn = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ShadowTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => AuthSheet(initialNickname: _effectiveNickname),
    );
    if (signedIn == true) {
      await _loadPrefsAndStats();
    }
  }

  Future<void> _openSettings() async {
    HapticFeedback.selectionClick();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
    );
    await _loadPrefsAndStats();
  }

  String _formatBest(int seconds) {
    if (seconds <= 0) return '-';
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  void dispose() {
    _nicknameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isPlay = _tab == 0;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      color: isPlay ? ShadowTheme.signalRed : ShadowTheme.bg,
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: Stack(
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.02),
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              ),
              child: KeyedSubtree(
                key: ValueKey(_tab),
                child: _tab == 0 ? _buildPlayTab() : _buildYouTab(),
              ),
            ),

          // Minimal 2-Tab Floating Bottom Pill Dock (Play | You)
          Positioned(
            left: 56,
            right: 56,
            bottom: 14,
            child: SafeArea(
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: const Color(0xF014100F),
                  borderRadius: BorderRadius.circular(36),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x88000000),
                      blurRadius: 24,
                      offset: Offset(0, 10),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    _DockItem(
                      icon: Icons.map_outlined,
                      label: 'Play',
                      selected: _tab == 0,
                      onTap: () => setState(() => _tab = 0),
                    ),
                    _DockItem(
                      icon: Icons.person_outline_rounded,
                      label: 'You',
                      initial: _effectiveNickname[0].toUpperCase(),
                      selected: _tab == 1,
                      onTap: () => setState(() => _tab = 1),
                    ),
                  ],
                ),
              ),
            ),
          ),
          ],
        ),
      ),
    );
  }

  // ── Tab 0: Signal-Red Play Home (Scram-inspired) ──
  Widget _buildPlayTab() {
    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 110),
        children: [
          Row(
            children: [
              const _LivePulseRadar(),
              const SizedBox(width: 8),
              Text(
                'SHADOWTAG',
                style: ShadowTheme.brandFont(size: 18, letterSpacing: 1.8),
              ),
              const Spacer(),
              if (_fitnessEnabled)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.directions_run_rounded,
                        size: 14,
                        color: ShadowTheme.fitnessLime,
                      ),
                      SizedBox(width: 4),
                      Text(
                        'FIT',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: ShadowTheme.fitnessLime,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SizedBox(height: 18),
          Text(
            'Hi,\n$_effectiveNickname.',
            style: ShadowTheme.heroFont(
              size: 46,
              color: Colors.white,
              height: 0.96,
              letterSpacing: -1.6,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Host a game or grab a 6-digit\ncode from a friend.',
            style: ShadowTheme.bodyFont(
              size: 16,
              weight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.92),
              height: 1.3,
            ),
          ),
          const SizedBox(height: 18),

          // Online / Offline LAN segmented selector
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _offlineLan = false);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        color: !_offlineLan
                            ? Colors.white.withValues(alpha: 0.95)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.public_rounded,
                            size: 15,
                            color: !_offlineLan
                                ? const Color(0xFF141110)
                                : Colors.white70,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Online',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: !_offlineLan
                                  ? const Color(0xFF141110)
                                  : Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _offlineLan = true);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(vertical: 9),
                      decoration: BoxDecoration(
                        color: _offlineLan
                            ? Colors.white.withValues(alpha: 0.95)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.wifi_tethering_rounded,
                            size: 15,
                            color: _offlineLan
                                ? const Color(0xFF141110)
                                : Colors.white70,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Offline LAN',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 13,
                              color: _offlineLan
                                  ? const Color(0xFF141110)
                                  : Colors.white70,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Primary White Host button (multiplayer only)
          ElevatedButton(
            onPressed: () => _hostGame(),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF6F4F2),
              foregroundColor: const Color(0xFF141110),
              padding: const EdgeInsets.symmetric(vertical: 17),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            child: Text(
              _offlineLan ? 'Host offline game' : 'Host a game',
              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
            ),
          ),
          const SizedBox(height: 10),
          ElevatedButton(
            onPressed: _showJoinSheet,
            style: ElevatedButton.styleFrom(
              backgroundColor: Colors.white.withValues(alpha: 0.22),
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 17),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
            child: const Text(
              'Join with a code',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
          ),
          const SizedBox(height: 28),

          Text(
            'Game modes',
            style: ShadowTheme.heroFont(
              size: 22,
              color: Colors.white,
              letterSpacing: -0.5,
            ),
          ),
          const SizedBox(height: 14),
          _StaggerSlideFade(
            delayMs: 60,
            child: GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.92,
              children: [
                AnimatedModeCard(
                  mode: GameMode.classic,
                  badge: 'POPULAR',
                  colors: const [Color(0xFF4A2545), Color(0xFF1D101B)],
                  icon: Icons.directions_run_rounded,
                  onTap: () => _hostGame(mode: GameMode.classic),
                ),
                AnimatedModeCard(
                  mode: GameMode.outbreak,
                  badge: 'NEW',
                  colors: const [Color(0xFF7A1C1C), Color(0xFF210909)],
                  icon: Icons.coronavirus_outlined,
                  onTap: () => _hostGame(mode: GameMode.outbreak),
                ),
                AnimatedModeCard(
                  mode: GameMode.imposter,
                  badge: 'STEALTH',
                  colors: const [Color(0xFF3E2E5E), Color(0xFF141022)],
                  icon: Icons.visibility_off_rounded,
                  onTap: () => _hostGame(mode: GameMode.imposter),
                ),
                AnimatedModeCard(
                  mode: GameMode.mrx,
                  badge: 'REVERSE',
                  colors: const [Color(0xFF0E4D45), Color(0xFF061E1B)],
                  icon: Icons.radar_rounded,
                  onTap: () => _hostGame(mode: GameMode.mrx),
                ),
                AnimatedModeCard(
                  mode: GameMode.curfew,
                  badge: 'SHIFTING',
                  colors: const [Color(0xFF6B3F00), Color(0xFF211303)],
                  icon: Icons.blur_circular_rounded,
                  onTap: () => _hostGame(mode: GameMode.curfew),
                ),
                _RandomModeCard(onTap: _hostRandomMode),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Scram-style utility row
          _RedUtilityTile(
            icon: Icons.help_outline_rounded,
            label: 'How it works',
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const HowItWorksScreen(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── Tab 1: You (Profile, Account Sync, Stats Grid) ──
  Widget _buildYouTab() {
    final winRate = _stats.matchesPlayed > 0
        ? '${((_stats.wins / _stats.matchesPlayed) * 100).round()}%'
        : '-';

    return SafeArea(
      bottom: false,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 110),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'You.',
                style: ShadowTheme.heroFont(size: 32, letterSpacing: -1.0),
              ),
              IconButton(
                onPressed: _openSettings,
                icon: const Icon(Icons.settings_outlined),
                style: IconButton.styleFrom(
                  backgroundColor: ShadowTheme.surfaceElevated,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Account / Cross-device Sync Card
          TacticalPanel(
            padding: const EdgeInsets.all(16),
            child: _account == null
                ? Row(
                    children: [
                      const Icon(
                        Icons.sync_rounded,
                        color: ShadowTheme.signalRed,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Sync across devices',
                              style: TextStyle(fontWeight: FontWeight.w800),
                            ),
                            Text(
                              'Sign in with email',
                              style: ShadowTheme.bodyFont(size: 12),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        onPressed: _openAuthSheet,
                        style: ElevatedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                        ),
                        child: const Text('Sign in'),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      const Icon(
                        Icons.verified_user_outlined,
                        color: ShadowTheme.runnerAccent,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _account!.email,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 13.5,
                              ),
                            ),
                            Text(
                              'Synced',
                              style: ShadowTheme.badgeFont(
                                size: 10,
                                color: ShadowTheme.runnerAccent,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'New recovery key',
                        icon: const Icon(Icons.key_rounded),
                        onPressed: () async {
                          final (ok, code, err) =
                              await AuthService.regenerateRecoveryCode();
                          if (!mounted) return;
                          if (ok && code != null) {
                            await showRecoveryCodeDialog(
                              context,
                              code: code,
                              title: 'New recovery key',
                            );
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  err ?? 'Could not create recovery key.',
                                ),
                              ),
                            );
                          }
                        },
                      ),
                      IconButton(
                        tooltip: 'Sync now',
                        icon: const Icon(Icons.refresh_rounded),
                        onPressed: () async {
                          final ok = await AuthService.syncNow();
                          await _loadPrefsAndStats();
                          if (!mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                ok ? 'Synced!' : 'Sync failed (offline)',
                              ),
                            ),
                          );
                        },
                      ),
                      TextButton(
                        onPressed: () async {
                          await AuthService.logout();
                          await _loadPrefsAndStats();
                        },
                        child: const Text(
                          'Sign out',
                          style: TextStyle(
                            color: ShadowTheme.signalRed,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 14),

          // Profile + 2×3 hairline stats grid
          TacticalPanel(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    GestureDetector(
                      onTap: _editNicknameDialog,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _effectiveNickname,
                            style: const TextStyle(
                              fontSize: 24,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            _rankTitle.toUpperCase(),
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.4,
                              color: ShadowTheme.signalRed,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GestureDetector(
                      onTap: _editNicknameDialog,
                      child: CircleAvatar(
                        radius: 28,
                        backgroundColor: ShadowTheme.surfaceElevated,
                        child: Text(
                          _effectiveNickname[0].toUpperCase(),
                          style: const TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(color: ShadowTheme.border, height: 1),
                Row(
                  children: [
                    Expanded(
                      child: _GridCell('${_stats.matchesPlayed}', 'ROUNDS'),
                    ),
                    Container(width: 1, height: 64, color: ShadowTheme.border),
                    Expanded(child: _GridCell('${_stats.wins}', 'WON')),
                  ],
                ),
                const Divider(color: ShadowTheme.border, height: 1),
                Row(
                  children: [
                    Expanded(child: _GridCell(winRate, 'WIN RATE')),
                    Container(width: 1, height: 64, color: ShadowTheme.border),
                    Expanded(
                      child: _GridCell(
                        _formatBest(_stats.bestSurvivalSeconds),
                        'BEST ESCAPE',
                      ),
                    ),
                  ],
                ),
                const Divider(color: ShadowTheme.border, height: 1),
                Row(
                  children: [
                    Expanded(
                      child: _GridCell(
                        _fitnessEnabled
                            ? '${(_stats.totalDistanceMeters / 1000).toStringAsFixed(1)}k'
                            : '-',
                        'DISTANCE',
                      ),
                    ),
                    Container(width: 1, height: 64, color: ShadowTheme.border),
                    Expanded(
                      child: _GridCell(
                        _fitnessEnabled
                            ? '${_stats.totalCalories.round()}'
                            : '-',
                        'CALORIES',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Red Radar CTA Card ("Go on. Tag.")
          InkWell(
            onTap: () => _hostGame(),
            borderRadius: BorderRadius.circular(24),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: Container(
                height: 150,
                color: ShadowTheme.signalRed,
                child: const Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(painter: RadarRingPainter()),
                    ),
                    Padding(
                      padding: EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'YOUR STATS LIVE HERE',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.4,
                              color: Colors.white70,
                            ),
                          ),
                          SizedBox(height: 4),
                          Text(
                            'Go on.\nTag.',
                            style: TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w900,
                              height: 0.98,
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
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final String? initial;
  final VoidCallback onTap;

  const _DockItem({
    required this.icon,
    required this.label,
    required this.selected,
    this.initial,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? ShadowTheme.signalRed : ShadowTheme.textSecondary;
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? ShadowTheme.signalRedSoft
                : Colors.transparent,
            borderRadius: BorderRadius.circular(28),
          ),
          child: AnimatedScale(
            scale: selected ? 1.04 : 0.96,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutBack,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (initial != null)
                  CircleAvatar(
                    radius: 10,
                    backgroundColor:
                        selected ? ShadowTheme.signalRed : ShadowTheme.borderBright,
                    child: Text(
                      initial!,
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                      ),
                    ),
                  )
                else
                  Icon(icon, size: 20, color: color),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: color,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RedUtilityTile extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _RedUtilityTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_RedUtilityTile> createState() => _RedUtilityTileState();
}

class _RedUtilityTileState extends State<_RedUtilityTile> {
  bool _pressed = false;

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
        scale: _pressed ? 0.97 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.16),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Icon(widget.icon, color: Colors.white, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  widget.label,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                  ),
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: Colors.white70),
            ],
          ),
        ),
      ),
    );
  }
}

class _LivePulseRadar extends StatefulWidget {
  const _LivePulseRadar();

  @override
  State<_LivePulseRadar> createState() => _LivePulseRadarState();
}

class _LivePulseRadarState extends State<_LivePulseRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: 26,
        height: 26,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, child) {
            final t = _ctrl.value;
            return Stack(
              alignment: Alignment.center,
              children: [
                Transform.scale(
                  scale: 0.8 + t * 0.7,
                  child: Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: (1 - t) * 0.55),
                        width: 1.6,
                      ),
                    ),
                  ),
                ),
                child!,
              ],
            );
          },
          child: const Icon(Icons.radar_rounded, color: Colors.white, size: 20),
        ),
      ),
    );
  }
}

class _StaggerSlideFade extends StatefulWidget {
  final int delayMs;
  final Widget child;

  const _StaggerSlideFade({
    required this.delayMs,
    required this.child,
  });

  @override
  State<_StaggerSlideFade> createState() => _StaggerSlideFadeState();
}

class _StaggerSlideFadeState extends State<_StaggerSlideFade>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    _fade = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic);
    _slide = Tween<Offset>(
      begin: const Offset(0, 0.04),
      end: Offset.zero,
    ).animate(_fade);
    Future.delayed(Duration(milliseconds: widget.delayMs), () {
      if (mounted) _ctrl.forward();
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(
      opacity: _fade,
      child: SlideTransition(
        position: _slide,
        child: widget.child,
      ),
    );
  }
}

class _GridCell extends StatelessWidget {
  final String value;
  final String label;

  const _GridCell(this.value, this.label);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            style: ShadowTheme.monoFont(size: 21),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: ShadowTheme.badgeFont(
              size: 10,
              color: ShadowTheme.textSecondary,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }
}

class _RandomModeCard extends StatefulWidget {
  final VoidCallback onTap;

  const _RandomModeCard({required this.onTap});

  @override
  State<_RandomModeCard> createState() => _RandomModeCardState();
}

class _RandomModeCardState extends State<_RandomModeCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spin;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
  }

  @override
  void dispose() {
    _spin.dispose();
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
        child: Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF1F2430), Color(0xFF0E1016)],
            ),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.16),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      'SURPRISE',
                      style: ShadowTheme.badgeFont(size: 9),
                    ),
                  ),
                  RotationTransition(
                    turns: _spin,
                    child: const Icon(
                      Icons.casino_outlined,
                      color: Colors.white70,
                      size: 22,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              Text(
                'Random',
                style: ShadowTheme.modeTitleFont(size: 21),
              ),
              const SizedBox(height: 3),
              Text(
                'Picks a mode for you.',
                style: ShadowTheme.bodyFont(
                  size: 11.5,
                  color: Colors.white70,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _JoinTarget {
  final String roomCode;
  final bool isOffline;
  final String wsBaseUrl;
  final String? endpointLabel;

  const _JoinTarget({
    required this.roomCode,
    this.isOffline = false,
    this.wsBaseUrl = defaultWorkerWsUrl,
    this.endpointLabel,
  });
}

class _JoinCodeSheet extends StatefulWidget {
  const _JoinCodeSheet();

  @override
  State<_JoinCodeSheet> createState() => _JoinCodeSheetState();
}

class _JoinCodeSheetState extends State<_JoinCodeSheet> {
  final _ctrl = TextEditingController();
  final _ipCtrl = TextEditingController();
  final _discovery = LocalGameDiscovery();
  bool _showManualIp = false;
  String? _lanError;

  @override
  void initState() {
    super.initState();
    _discovery.addListener(_onDiscoveryChanged);
    _discovery.start();
  }

  void _onDiscoveryChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _discovery.removeListener(_onDiscoveryChanged);
    _discovery.dispose();
    _ctrl.dispose();
    _ipCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanHostQr() async {
    final parsed = await showModalBottomSheet<({String ip, int port, String code})>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ShadowTheme.bg,
      builder: (_) => const _LanQrScanSheet(),
    );
    if (parsed == null || !mounted) return;
    Navigator.of(context).pop(
      _JoinTarget(
        roomCode: parsed.code,
        isOffline: true,
        wsBaseUrl: 'ws://${parsed.ip}:${parsed.port}',
        endpointLabel: '${parsed.ip}:${parsed.port}',
      ),
    );
  }

  void _submit() {
    final code = _ctrl.text.trim().toUpperCase();
    if (!RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)) {
      setState(() => _lanError = 'Enter a 6-digit game code.');
      return;
    }
    if (_showManualIp && _ipCtrl.text.trim().isNotEmpty) {
      final rawHost = _ipCtrl.text.trim();
      final parts = rawHost.split(':');
      final ip = parts[0].trim();
      final port = parts.length > 1
          ? (int.tryParse(parts[1].trim()) ?? defaultLanPort)
          : defaultLanPort;
      Navigator.of(context).pop(
        _JoinTarget(
          roomCode: code,
          isOffline: true,
          wsBaseUrl: 'ws://$ip:$port',
          endpointLabel: '$ip:$port',
        ),
      );
      return;
    }
    Navigator.of(context).pop(_JoinTarget(roomCode: code));
  }

  @override
  Widget build(BuildContext context) {
    final nearby = _discovery.games;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        20,
        22,
        22 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Join a game',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                  ),
                ),
                TextButton.icon(
                  onPressed: _scanHostQr,
                  icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                  label: const Text('Scan QR'),
                ),
              ],
            ),
            if (nearby.isNotEmpty) ...[
              const SizedBox(height: 10),
              const Text(
                'NEARBY OFFLINE GAMES',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: ShadowTheme.runnerAccent,
                ),
              ),
              const SizedBox(height: 6),
              for (final g in nearby) ...[
                Material(
                  color: ShadowTheme.surfaceElevated,
                  borderRadius: BorderRadius.circular(14),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: () => Navigator.of(context).pop(
                      _JoinTarget(
                        roomCode: g.roomCode,
                        isOffline: true,
                        wsBaseUrl: g.wsBaseUrl,
                        endpointLabel: g.endpointLabel,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.wifi_tethering_rounded,
                            color: ShadowTheme.runnerAccent,
                            size: 20,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  "${g.hostName}'s room · ${g.roomCode}",
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 14,
                                  ),
                                ),
                                Text(
                                  '${g.playerCount} player${g.playerCount == 1 ? '' : 's'} · ${g.endpointLabel}',
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: ShadowTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            color: ShadowTheme.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              const Divider(color: ShadowTheme.border, height: 18),
            ] else ...[
              const SizedBox(height: 6),
              const Text(
                'Searching Wi-Fi / hotspot for nearby offline games...',
                style: TextStyle(
                  fontSize: 12,
                  color: ShadowTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _ctrl,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              maxLength: 6,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 28,
                fontWeight: FontWeight.w900,
                letterSpacing: 8,
              ),
              onChanged: (_) {
                if (_lanError != null) setState(() => _lanError = null);
              },
              decoration: const InputDecoration(
                hintText: '000000',
                counterText: '',
              ),
            ),
            if (_showManualIp) ...[
              const SizedBox(height: 10),
              TextField(
                controller: _ipCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'Host IP (Offline LAN)',
                  hintText: '192.168.43.1:8787',
                ),
              ),
            ],
            if (_lanError != null) ...[
              const SizedBox(height: 8),
              Text(
                _lanError!,
                style: const TextStyle(
                  color: ShadowTheme.signalRed,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () =>
                    setState(() => _showManualIp = !_showManualIp),
                child: Text(
                  _showManualIp ? 'Hide LAN IP' : 'Enter offline LAN IP manually',
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: ShadowTheme.textSecondary,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            ElevatedButton(
              onPressed: _submit,
              child: const Text('Join lobby'),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanQrScanSheet extends StatefulWidget {
  const _LanQrScanSheet();

  @override
  State<_LanQrScanSheet> createState() => _LanQrScanSheetState();
}

class _LanQrScanSheetState extends State<_LanQrScanSheet> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.62,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                const Expanded(
                  child: Text(
                    'Scan Offline Host QR',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900),
                  ),
                ),
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: MobileScanner(
                onDetect: (capture) {
                  if (_handled) return;
                  for (final barcode in capture.barcodes) {
                    final raw = barcode.rawValue;
                    if (raw == null) continue;
                    final parsed = DiscoveredLanGame.parseJoinUri(raw);
                    if (parsed != null) {
                      _handled = true;
                      Navigator.of(context).pop(parsed);
                      return;
                    }
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _CallsignDialog extends StatefulWidget {
  final String initialName;

  const _CallsignDialog({required this.initialName});

  @override
  State<_CallsignDialog> createState() => _CallsignDialogState();
}

class _CallsignDialogState extends State<_CallsignDialog> {
  late final TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: ShadowTheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: ShadowTheme.border),
      ),
      title: const Text('Name'),
      content: TextField(
        controller: _controller,
        maxLength: 20,
        autofocus: true,
        decoration: const InputDecoration(
          hintText: 'Enter name',
          counterText: '',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(_controller.text.trim()),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
