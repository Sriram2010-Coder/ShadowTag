import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import '../models/game_models.dart';
import '../services/game_engine.dart';
import '../services/stats_service.dart';
import '../services/update_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/animated_mode_card.dart';
import '../widgets/fluid_navigation.dart';
import '../widgets/micro_interactions.dart';
import '../widgets/update_sheet.dart';
import '../widgets/vfx_effects.dart';
import 'how_it_works_sheet.dart';
import 'lobby_screen.dart';
import 'settings_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const _prefNickname = 'shadowtag_nickname';
  static const _prefPlayerId = 'shadowtag_player_id';

  final _nicknameController = TextEditingController(text: 'Shadow');
  final _pageController = PageController();
  final ValueNotifier<bool> _dockCompact = ValueNotifier<bool>(false);
  final ValueNotifier<double> _pageOffset = ValueNotifier<double>(0.0);

  String _playerId = '';
  AgentStats _stats = const AgentStats();
  bool _fitnessEnabled = false;
  bool _isOffline = false;
  bool _checkingNetwork = false;
  bool _probing = false;
  bool _openingRoom = false;
  bool _menuExpanded = false;
  double _lastScrollOffset = 0;
  int? _homePingMs;
  Timer? _networkTimer;
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pageController.addListener(() {
      if (_pageController.hasClients && _pageController.position.hasContentDimensions) {
        final p = _pageController.page;
        if (p != null) {
          _pageOffset.value = p.clamp(0.0, 1.0);
        }
      }
    });
    _loadPrefsAndStats();
    _checkForAppUpdate();
    _checkConnectivity();
    _networkTimer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _checkConnectivity(),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkConnectivity();
      _networkTimer ??= Timer.periodic(
        const Duration(seconds: 20),
        (_) => _checkConnectivity(),
      );
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      _networkTimer?.cancel();
      _networkTimer = null;
    }
  }

  Future<({bool online, int? pingMs})> _probeServer() async {
    final uri = Uri.parse('$workerHttpBaseUrl/health');
    for (var attempt = 0; attempt < 2; attempt++) {
      final client = HttpClient()
        ..connectionTimeout = const Duration(milliseconds: 4500);
      try {
        final sw = Stopwatch()..start();
        final req = await client
            .getUrl(uri)
            .timeout(const Duration(milliseconds: 4500));
        final resp =
            await req.close().timeout(const Duration(milliseconds: 4500));
        await resp.drain<void>();
        sw.stop();
        if (resp.statusCode >= 200 && resp.statusCode < 500) {
          return (online: true, pingMs: sw.elapsedMilliseconds.clamp(1, 9999));
        }
      } catch (_) {
        if (attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
        }
      } finally {
        client.close(force: true);
      }
    }
    return (online: false, pingMs: null);
  }

  Future<bool> _checkConnectivity({bool showSpinner = false}) async {
    if (_probing) return !_isOffline;
    _probing = true;
    try {
      if (showSpinner && mounted) {
        setState(() => _checkingNetwork = true);
      }
      final result = await _probeServer();
      if (!mounted) return result.online;
      setState(() {
        _isOffline = !result.online;
        _homePingMs = result.pingMs;
        _checkingNetwork = false;
      });
      return result.online;
    } finally {
      _probing = false;
    }
  }

  Future<void> _showOfflineWarningDialog() async {
    HapticFeedback.heavyImpact();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ShadowTheme.modalSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: const BorderSide(color: ShadowTheme.warningAmber, width: 1.2),
        ),
        icon: const Icon(
          Icons.wifi_off_rounded,
          color: ShadowTheme.warningAmber,
          size: 38,
        ),
        title: const Text(
          'You are offline',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        content: Text(
          'ShadowTag requires an active internet connection to host or join multiplayer matches. Please turn on mobile data or connect to Wi-Fi.',
          textAlign: TextAlign.center,
          style: TextStyle(color: ShadowTheme.textSecondary, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _checkConnectivity(showSpinner: true);
            },
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Future<void> _checkForAppUpdate() async {
    final release = await UpdateService.checkForUpdate();
    if (release != null && mounted && (ModalRoute.of(context)?.isCurrent ?? true)) {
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
    if (!mounted) return;
    setState(() {
      _playerId = savedId!;
      _stats = stats;
      _fitnessEnabled = fitness;
      if (savedName != null && savedName.isNotEmpty) {
        _nicknameController.text = savedName;
      }
    });
  }

  Future<void> _saveNickname() async {
    final saved = await StatsService.saveNickname(_nicknameController.text);
    if (mounted && _nicknameController.text.trim() != saved) {
      _nicknameController.text = saved;
    }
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

  Future<void> _hostGame({
    GameMode mode = GameMode.classic,
    bool lockRandomMode = false,
  }) async {
    if (_openingRoom) return;
    _openingRoom = true;
    try {
      HapticFeedback.lightImpact();
      final online = await _checkConnectivity();
      if (!mounted) return;
      if (!online) {
        await _showOfflineWarningDialog();
        return;
      }
      await _saveNickname();
      if (!mounted) return;
      final pairNumber = _generatePairNumber();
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
      await _openLobby(controller, lockRandomMode: lockRandomMode);
    } finally {
      _openingRoom = false;
    }
  }

  Future<void> _showJoinSheet() async {
    if (_openingRoom) return;
    _openingRoom = true;
    try {
      HapticFeedback.selectionClick();
      final online = await _checkConnectivity();
      if (!mounted) return;
      if (!online) {
        await _showOfflineWarningDialog();
        return;
      }
      final code = await showModalBottomSheet<String>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        backgroundColor: ShadowTheme.modalSurface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        builder: (_) => const _JoinCodeSheet(),
      );
      if (!mounted || code == null || !RegExp(r'^\d{6}$').hasMatch(code)) {
        return;
      }
      await _saveNickname();
      if (!mounted) return;
      final controller = WorkerGameController(
        workerBaseUrl: defaultWorkerWsUrl,
        roomCode: code,
        playerId: _effectivePlayerId,
        nickname: _effectiveNickname,
        initialRole: PlayerRole.runner,
      );
      await _openLobby(controller);
    } finally {
      _openingRoom = false;
    }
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
    if (!mounted || result == null || result.isEmpty) return;
    setState(() => _nicknameController.text = result);
    await _saveNickname();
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

  void _goToTab(int index) {
    if (_menuExpanded) setState(() => _menuExpanded = false);
    if (_dockCompact.value) _dockCompact.value = false;
    if (_tab != index) {
      setState(() => _tab = index);
    }
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  bool _onVerticalScroll(ScrollNotification notification) {
    if (notification.metrics.axis != Axis.vertical) return false;
    final pixels = notification.metrics.pixels;
    if (pixels <= 24) {
      if (_dockCompact.value) _dockCompact.value = false;
      _lastScrollOffset = pixels;
      return false;
    }
    final delta = pixels - _lastScrollOffset;
    if (delta > 14 && !_dockCompact.value) {
      _dockCompact.value = true;
      if (_menuExpanded) setState(() => _menuExpanded = false);
    } else if (delta < -10 && _dockCompact.value) {
      _dockCompact.value = false;
    }
    _lastScrollOffset = pixels;
    return false;
  }

  List<QuickNavAction> get _quickMenuActions => [
        QuickNavAction(
          icon: Icons.add_location_alt_rounded,
          label: 'Host Classic',
          subtitle: 'Create a 6-digit room',
          onTap: () => _hostGame(mode: GameMode.classic),
        ),
        QuickNavAction(
          icon: Icons.casino_rounded,
          label: 'Random Mode',
          subtitle: 'Surprise match rules',
          accent: ShadowTheme.warningAmber,
          onTap: _hostRandomMode,
        ),
        QuickNavAction(
          icon: Icons.pin_rounded,
          label: 'Join with Code',
          subtitle: 'Enter friend’s 6-digit code',
          accent: ShadowTheme.runnerAccent,
          onTap: _showJoinSheet,
        ),
        QuickNavAction(
          icon: Icons.help_outline_rounded,
          label: 'How it works',
          subtitle: 'Quick 7-step guide',
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => const HowItWorksScreen(),
            ),
          ),
        ),
        QuickNavAction(
          icon: Icons.settings_outlined,
          label: 'Settings',
          subtitle: 'Themes, logos & display',
          onTap: _openSettings,
        ),
      ];

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _networkTimer?.cancel();
    _pageController.dispose();
    _dockCompact.dispose();
    _pageOffset.dispose();
    _nicknameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppThemeId>(
      valueListenable: ShadowTheme.themeNotifier,
      builder: (_, __, ___) {
        final isPlay = _tab == 0;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
          color: isPlay ? ShadowTheme.playCanvasBg : ShadowTheme.bg,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              children: [
                if (ShadowTheme.isGlass)
                  const Positioned.fill(
                    child: IgnorePointer(child: LivingGlassBackdrop()),
                  )
                else if (isPlay)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(
                        painter: _PlayThemeBackdropPainter(
                          accent: ShadowTheme.signalRed,
                          isLight: ShadowTheme.isLight,
                        ),
                      ),
                    ),
                  ),
                Positioned.fill(
                  child: AmbientParticleField(
                    count: ShadowTheme.isCrystalGlass ? 26 : 18,
                    opacity: ShadowTheme.isLight ? 0.25 : 0.44,
                  ),
                ),
                NotificationListener<ScrollNotification>(
                  onNotification: _onVerticalScroll,
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (index) {
                      if (_tab != index) {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _tab = index;
                          _menuExpanded = false;
                        });
                      }
                      if (_dockCompact.value) _dockCompact.value = false;
                    },
                    children: [
                      _buildPlayTab(),
                      _buildYouTab(),
                    ],
                  ),
                ),

                if (_menuExpanded)
                  Positioned.fill(
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() => _menuExpanded = false),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        color: Colors.black.withValues(alpha: 0.36),
                      ),
                    ),
                  ),

                // Floating Pill Dock (Shrinks on scroll · Swipe-synced · Hold for shortcuts)
                // paired with a morphing quick-menu orb (+).
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 14,
                  child: SafeArea(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _dockCompact,
                      builder: (_, compact, __) {
                        final playShortcuts = [
                          QuickNavAction(
                            icon: Icons.add_location_alt_rounded,
                            label: 'Host Classic',
                            subtitle: 'Start a fresh room right now',
                            onTap: () => _hostGame(mode: GameMode.classic),
                          ),
                          QuickNavAction(
                            icon: Icons.casino_rounded,
                            label: 'Random Mode',
                            subtitle: 'Mystery rules revealed in match',
                            accent: ShadowTheme.warningAmber,
                            onTap: _hostRandomMode,
                          ),
                          QuickNavAction(
                            icon: Icons.pin_rounded,
                            label: 'Join with Code',
                            subtitle: 'Enter a friend’s 6-digit code',
                            accent: ShadowTheme.runnerAccent,
                            onTap: _showJoinSheet,
                          ),
                        ];
                        final youShortcuts = [
                          QuickNavAction(
                            icon: Icons.edit_outlined,
                            label: 'Edit Callsign',
                            subtitle: 'Current: $_effectiveNickname',
                            onTap: _editNicknameDialog,
                          ),
                          QuickNavAction(
                            icon: Icons.settings_outlined,
                            label: 'Settings & Themes',
                            subtitle: 'Switch theme, logo or display Hz',
                            onTap: _openSettings,
                          ),
                          QuickNavAction(
                            icon: Icons.help_outline_rounded,
                            label: 'How it works',
                            subtitle: '7-step quick game guide',
                            accent: ShadowTheme.runnerAccent,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => const HowItWorksScreen(),
                              ),
                            ),
                          ),
                        ];

                        final dockInner = SizedBox(
                          height: compact ? 42 : 50,
                          child: Stack(
                            children: [
                              ValueListenableBuilder<double>(
                                valueListenable: _pageOffset,
                                builder: (_, page, __) {
                                  final alignX = -1.0 + (page * 2.0);
                                  return Align(
                                    alignment: Alignment(alignX, 0),
                                    child: FractionallySizedBox(
                                      widthFactor: 0.5,
                                      heightFactor: 1.0,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          color: ShadowTheme.signalRedSoft,
                                          borderRadius:
                                              BorderRadius.circular(28),
                                          border: Border.all(
                                            color: ShadowTheme.signalRed
                                                .withValues(alpha: 0.34),
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              Row(
                                children: [
                                  _DockItem(
                                    icon: Icons.map_outlined,
                                    activeIcon: Icons.map_rounded,
                                    label: 'Play',
                                    selected: _tab == 0,
                                    compact: compact,
                                    onTap: () => _goToTab(0),
                                    onLongPress: () => showDockShortcutsSheet(
                                      context,
                                      title: 'Play Shortcuts',
                                      actions: playShortcuts,
                                    ),
                                  ),
                                  _DockItem(
                                    icon: Icons.person_outline_rounded,
                                    activeIcon: Icons.person_rounded,
                                    label: 'You',
                                    initial: _effectiveNickname[0].toUpperCase(),
                                    selected: _tab == 1,
                                    compact: compact,
                                    onTap: () => _goToTab(1),
                                    onLongPress: () => showDockShortcutsSheet(
                                      context,
                                      title: 'Profile Shortcuts',
                                      actions: youShortcuts,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );

                        final dockPill = AnimatedContainer(
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          width: compact ? 132 : 216,
                          child: ShadowTheme.isCrystalGlass
                              ? GlassSurface(
                                  borderRadius: 36,
                                  padding: EdgeInsets.all(compact ? 4 : 5),
                                  blurSigma: 14,
                                  borderColor: ShadowTheme.borderBright,
                                  child: dockInner,
                                )
                              : Container(
                                  padding: EdgeInsets.all(compact ? 4 : 5),
                                  decoration: BoxDecoration(
                                    color: ShadowTheme.glass,
                                    borderRadius: BorderRadius.circular(36),
                                    border: Border.all(
                                      color: ShadowTheme.borderBright,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(
                                          alpha: ShadowTheme.isLight
                                              ? 0.14
                                              : 0.45,
                                        ),
                                        blurRadius: 20,
                                        offset: const Offset(0, 8),
                                      ),
                                    ],
                                  ),
                                  child: dockInner,
                                ),
                        );

                        return Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            dockPill,
                            const SizedBox(width: 10),
                            MorphingQuickMenu(
                              expanded: _menuExpanded,
                              compact: compact,
                              actions: _quickMenuActions,
                              onToggle: () => setState(
                                () => _menuExpanded = !_menuExpanded,
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ── Tab 0: Signal-Red Play Home (Scram-inspired) ──
  Widget _buildPlayTab() {
    return SafeArea(
      bottom: false,
      child: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            automaticallyImplyLeading: false,
            elevation: 0,
            scrolledUnderElevation: 0,
            backgroundColor: ShadowTheme.isGlass
                ? Colors.transparent
                : ShadowTheme.playCanvasBg.withValues(alpha: 0.94),
            expandedHeight: 168,
            toolbarHeight: 56,
            titleSpacing: 20,
            title: Row(
              children: [
                const _LivePulseRadar(),
                const SizedBox(width: 8),
                Text(
                  'SHADOWTAG',
                  style: ShadowTheme.brandFont(size: 18, letterSpacing: 1.8),
                ),
                const Spacer(),
                PingBadge(
                  latencyMs: _homePingMs,
                  connected: !_isOffline,
                  onTap: () => _checkConnectivity(showSpinner: true),
                ),
                if (_fitnessEnabled) ...[
                  const SizedBox(width: 6),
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
              ],
            ),
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: Padding(
                padding: const EdgeInsets.fromLTRB(20, 62, 20, 6),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    'Hi,\n$_effectiveNickname.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ShadowTheme.heroFont(
                      size: 44,
                      color: ShadowTheme.textPrimary,
                      height: 0.96,
                      letterSpacing: -1.6,
                    ),
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 120),
            sliver: SliverList(
              delegate: SliverChildListDelegate([
                Text(
                  'Host a game or grab a 6-digit\ncode from a friend.',
                  style: ShadowTheme.bodyFont(
                    size: 16,
                    weight: FontWeight.w600,
                    color: ShadowTheme.textSecondary,
                    height: 1.3,
                  ),
                ),
          const SizedBox(height: 18),

          if (_isOffline) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFF1A1514),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: ShadowTheme.warningAmber.withValues(alpha: 0.75),
                ),
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.wifi_off_rounded,
                    color: ShadowTheme.warningAmber,
                    size: 22,
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'No internet connection',
                          style: TextStyle(
                            color: ShadowTheme.warningAmber,
                            fontWeight: FontWeight.w800,
                            fontSize: 13.5,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Turn on mobile data or Wi-Fi to play multiplayer.',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 11.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: _checkingNetwork
                        ? null
                        : () => _checkConnectivity(showSpinner: true),
                    child: _checkingNetwork
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: ShadowTheme.warningAmber,
                            ),
                          )
                        : const Text(
                            'Retry',
                            style: TextStyle(
                              color: ShadowTheme.warningAmber,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Primary Themed Host button (multiplayer only)
          PopInEntrance(
            delayMs: 40,
            child: ShimmerSweep(
              borderRadius: 14,
              intensity: 0.28,
              child: ElevatedButton(
                onPressed: () => _hostGame(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: ShadowTheme.signalRed,
                  foregroundColor: ShadowTheme.onAccent,
                  padding: const EdgeInsets.symmetric(vertical: 17),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text(
                  'Host a game',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          PopInEntrance(
            delayMs: 110,
            child: OutlinedButton(
              onPressed: _showJoinSheet,
              style: OutlinedButton.styleFrom(
                backgroundColor: ShadowTheme.surface,
                foregroundColor: ShadowTheme.textPrimary,
                side: BorderSide(color: ShadowTheme.borderBright),
                padding: const EdgeInsets.symmetric(vertical: 17),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text(
                'Join with a code',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
          ),
          const SizedBox(height: 28),

          Text(
            'Game modes',
            style: ShadowTheme.heroFont(
              size: 22,
              color: ShadowTheme.textPrimary,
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
              ]),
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
      child: CustomScrollView(
        slivers: [
          SliverAppBar(
            pinned: true,
            automaticallyImplyLeading: false,
            elevation: 0,
            scrolledUnderElevation: 0,
            backgroundColor: ShadowTheme.isGlass
                ? Colors.transparent
                : ShadowTheme.bg.withValues(alpha: 0.94),
            expandedHeight: 112,
            toolbarHeight: 56,
            titleSpacing: 20,
            title: Text(
              _effectiveNickname,
              style: ShadowTheme.modeTitleFont(
                size: 18,
                color: ShadowTheme.textPrimary,
              ),
            ),
            actions: [
              Padding(
                padding: const EdgeInsets.only(right: 12),
                child: IconButton(
                  onPressed: _openSettings,
                  icon: const Icon(Icons.settings_outlined),
                  style: IconButton.styleFrom(
                    backgroundColor: ShadowTheme.surfaceElevated,
                  ),
                ),
              ),
            ],
            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.parallax,
              background: Padding(
                padding: const EdgeInsets.fromLTRB(20, 58, 20, 6),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    'You.',
                    style: ShadowTheme.heroFont(size: 38, letterSpacing: -1.2),
                  ),
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 120),
            sliver: SliverList(
              delegate: SliverChildListDelegate([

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
                            style: TextStyle(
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
                Divider(color: ShadowTheme.border, height: 1),
                Row(
                  children: [
                    Expanded(
                      child: _GridCell('${_stats.matchesPlayed}', 'ROUNDS'),
                    ),
                    Container(width: 1, height: 64, color: ShadowTheme.border),
                    Expanded(child: _GridCell('${_stats.wins}', 'WON')),
                  ],
                ),
                Divider(color: ShadowTheme.border, height: 1),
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
                Divider(color: ShadowTheme.border, height: 1),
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
                child: Stack(
                  children: [
                    const Positioned.fill(
                      child: CustomPaint(painter: RadarRingPainter()),
                    ),
                    Padding(
                      padding: const EdgeInsets.all(20),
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
                              color: ShadowTheme.onAccent.withValues(alpha: 0.78),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Go on.\nTag.',
                            style: TextStyle(
                              fontSize: 34,
                              fontWeight: FontWeight.w900,
                              height: 0.98,
                              color: ShadowTheme.onAccent,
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
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

class _DockItem extends StatelessWidget {
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final bool compact;
  final String? initial;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _DockItem({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.compact,
    this.initial,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? ShadowTheme.signalRed : ShadowTheme.textSecondary;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onLongPress: onLongPress,
        child: TactilePress(
          onTap: onTap,
          scaleDown: 0.92,
          child: Center(
            child: AnimatedScale(
              scale: selected ? 1.06 : 0.94,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (initial != null)
                    CircleAvatar(
                      radius: compact ? 11 : 10,
                      backgroundColor: selected
                          ? ShadowTheme.signalRed
                          : ShadowTheme.borderBright,
                      child: Text(
                        initial!,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w900,
                          color: selected
                              ? ShadowTheme.onAccent
                              : ShadowTheme.textPrimary,
                        ),
                      ),
                    )
                  else
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      transitionBuilder: (child, anim) => ScaleTransition(
                        scale: Tween<double>(begin: 0.72, end: 1.0).animate(
                          CurvedAnimation(
                            parent: anim,
                            curve: Curves.easeOutBack,
                          ),
                        ),
                        child: FadeTransition(opacity: anim, child: child),
                      ),
                      child: Icon(
                        selected ? activeIcon : icon,
                        key: ValueKey(selected),
                        size: compact ? 22 : 20,
                        color: color,
                      ),
                    ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    child: compact
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: selected
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: color,
                              ),
                            ),
                          ),
                  ),
                ],
              ),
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
        child: ShadowTheme.isGlass
            ? GlassSurface(
                borderRadius: 18,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 15,
                ),
                child: Row(
                  children: [
                    Icon(widget.icon, color: ShadowTheme.signalRed, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: ShadowTheme.textPrimary,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded,
                        color: ShadowTheme.textSecondary),
                  ],
                ),
              )
            : Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 15,
                ),
                decoration: BoxDecoration(
                  color: ShadowTheme.surface,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: ShadowTheme.border),
                ),
                child: Row(
                  children: [
                    Icon(widget.icon, color: ShadowTheme.signalRed, size: 22),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        widget.label,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: ShadowTheme.textPrimary,
                        ),
                      ),
                    ),
                    Icon(Icons.chevron_right_rounded,
                        color: ShadowTheme.textSecondary),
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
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
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _spin;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _spin = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3600),
    )..repeat();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_spin.isAnimating) _spin.repeat();
    } else {
      if (_spin.isAnimating) _spin.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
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

class _JoinCodeSheet extends StatefulWidget {
  const _JoinCodeSheet();

  @override
  State<_JoinCodeSheet> createState() => _JoinCodeSheetState();
}

class _JoinCodeSheetState extends State<_JoinCodeSheet> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
        22,
        22,
        22,
        22 + MediaQuery.of(context).viewInsets.bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Join with a code',
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _ctrl,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            maxLength: 6,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w900,
              letterSpacing: 8,
            ),
            decoration: const InputDecoration(
              hintText: '000000',
              counterText: '',
            ),
          ),
          const SizedBox(height: 14),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(_ctrl.text.trim()),
            child: const Text('Join lobby'),
          ),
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
        side: BorderSide(color: ShadowTheme.border),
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

class _PlayThemeBackdropPainter extends CustomPainter {
  final Color accent;
  final bool isLight;

  const _PlayThemeBackdropPainter({
    required this.accent,
    required this.isLight,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = accent.withValues(alpha: isLight ? 0.065 : 0.055)
      ..strokeWidth = 1;
    const step = 36.0;
    for (double x = 0; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (double y = 0; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final center = Offset(size.width * 0.5, size.height * 0.44);
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    for (var i = 1; i <= 4; i++) {
      ringPaint.color = accent.withValues(
        alpha: (isLight ? 0.14 : 0.12) * (1 - i * 0.18),
      );
      canvas.drawCircle(center, i * 68.0, ringPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _PlayThemeBackdropPainter oldDelegate) {
    return oldDelegate.accent != accent || oldDelegate.isLight != isLight;
  }
}
