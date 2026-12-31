import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

import '../models/game_models.dart';
import '../services/ble_proximity_service.dart';
import '../services/game_engine.dart';
import '../services/geo_math.dart';
import '../services/haptics_service.dart';
import '../services/lock_screen_service.dart';
import '../services/rust_core.dart';
import '../services/stats_service.dart';
import '../services/walkie_talkie_service.dart';
import '../theme/shadow_theme.dart';
import '../widgets/role_reveal_overlay.dart';
import '../widgets/runner_caught_overlay.dart';
import '../widgets/vfx_effects.dart';
import 'match_over_screen.dart';
import 'tag_qr_screen.dart';

class MatchMapScreen extends StatefulWidget {
  final GameSessionController controller;
  final bool revealModeBanner;
  final bool showRoleReveal;

  const MatchMapScreen({
    super.key,
    required this.controller,
    this.revealModeBanner = false,
    this.showRoleReveal = false,
  });

  @override
  State<MatchMapScreen> createState() => _MatchMapScreenState();
}

class _MatchMapScreenState extends State<MatchMapScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final MapController _mapController = MapController();
  final WalkieTalkieService _walkieTalkie = WalkieTalkieService();
  late final AnimationController _pulseController;
  final ValueNotifier<int> _clockTick = ValueNotifier<int>(0);
  StreamSubscription<Position>? _gpsSub;
  Timer? _countdownTimer;
  Timer? _toastTimer;
  Timer? _radioHoldTimer;
  bool _radioHoldTriggered = false;
  LatLng? _localGps;
  LatLng? _lastTrackPoint;
  LatLng? _lastSentPoint;
  int _lastSentLocationMs = 0;
  double _distanceMeters = 0;
  double _currentSpeedMps = 0;
  bool _fitnessEnabled = false;
  bool _satellite = false;
  bool _locating = false;
  bool _isTransmitting = false;
  bool _pttPressed = false;
  int? _pttPointer;
  int? _radioPointer;
  bool _radioMuted = false;
  final Set<String> _mutedSenderIds = <String>{};
  String? _lastAutoPlayedRadioId;
  int? _oobStartedAtMs;
  String? _shownLockTagKey;
  int _lastHandledEventSeq = -1;
  String? _lastShownError;
  String? _eventToast;
  bool _navigatedToOver = false;
  bool _roleRevealVisible = false;
  final Map<String, PlayerRole> _prevPlayerRoles = <String, PlayerRole>{};
  bool _hasSeededRoles = false;
  final List<RunnerCatchEvent> _catchQueue = <RunnerCatchEvent>[];
  RunnerCatchEvent? _activeCatchEvent;

  void _seedPlayerRoles(RoomState state) {
    _prevPlayerRoles
      ..clear()
      ..addEntries(state.players.map((p) => MapEntry(p.id, p.role)));
    _hasSeededRoles = true;
  }

  void _pumpCatchQueue() {
    if (!mounted ||
        _roleRevealVisible ||
        _activeCatchEvent != null ||
        _catchQueue.isEmpty) {
      return;
    }
    setState(() {
      _activeCatchEvent = _catchQueue.removeAt(0);
    });
  }

  void _startCountdownTimer() {
    _countdownTimer?.cancel();
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final next = _clockTick.value + 1;
      _clockTick.value = next;
      // Only rebuild the map/zone geometry every 5s during active shrink
      // (the HUD clocks update every 1s via ValueListenableBuilder).
      final phase = widget.controller.state?.phase;
      if (phase == RoomPhase.active && next % 5 == 0) {
        setState(() {});
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      if (!_pulseController.isAnimating) _pulseController.repeat();
      if (_countdownTimer == null || !_countdownTimer!.isActive) {
        _clockTick.value++;
        _startCountdownTimer();
      }
    } else {
      if (_pulseController.isAnimating) _pulseController.stop();
      _countdownTimer?.cancel();
      _countdownTimer = null;
    }
  }

  @override
  void initState() {
    super.initState();
    _roleRevealVisible = widget.showRoleReveal;
    final initialState = widget.controller.state;
    if (initialState != null) {
      _seedPlayerRoles(initialState);
    }
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
    _loadPrefs();
    if (widget.controller is WorkerGameController) {
      final c = widget.controller as WorkerGameController;
      StatsService.saveActiveSession(
        roomCode: c.roomCode,
        playerId: c.playerId,
        nickname: c.nickname,
      );
    }
    widget.controller.addListener(_onStateChanged);
    _syncLockScreenTag();
    _startGpsStream();
    _startCountdownTimer();
    if (widget.revealModeBanner && !_roleRevealVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final modeLabel =
            widget.controller.state?.config.mode.label.toUpperCase();
        if (mounted && modeLabel != null) {
          _showToast('MODE REVEALED: $modeLabel');
        }
      });
    }
  }

  Future<void> _loadPrefs() async {
    final enabled = await StatsService.isFitnessEnabled();
    final sat = await StatsService.isSatelliteMap();
    if (mounted) {
      setState(() {
        _fitnessEnabled = enabled;
        _satellite = sat;
      });
    }
  }

  Future<void> _toggleSatellite() async {
    final next = !_satellite;
    setState(() => _satellite = next);
    await StatsService.setSatelliteMap(next);
  }

  Future<void> _recenterToMyLocation(LatLng fallback) async {
    if (_locating) return;
    if (_localGps != null) {
      _mapController.move(_localGps!, 16.5);
      return;
    }
    setState(() => _locating = true);
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!mounted) return;
      if (!enabled) {
        _mapController.move(fallback, 16);
        _showToast('TURN ON GPS');
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (!mounted) return;
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
        if (!mounted) return;
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        _mapController.move(fallback, 16);
        return;
      }
      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 8),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }
      if (!mounted) return;
      if (pos != null) {
        final here = LatLng(pos.latitude, pos.longitude);
        setState(() {
          _localGps = here;
          _recordMovement(pos!.latitude, pos.longitude, speedMps: pos.speed);
        });
        _mapController.move(here, 16.5);
        await widget.controller.sendLocation(
          pos.latitude,
          pos.longitude,
          health: _currentHealth(),
        );
      } else {
        _mapController.move(fallback, 16);
      }
    } catch (_) {
      if (mounted) _mapController.move(fallback, 16);
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _syncLockScreenTag() {
    final state = widget.controller.state;
    if (state == null) return;
    final self = state.self;
    final isActiveRunner = self.role == PlayerRole.runner &&
        self.tagCode != null &&
        self.tagCode!.isNotEmpty &&
        (state.phase == RoomPhase.headStart || state.phase == RoomPhase.active);

    if (isActiveRunner) {
      final key = '${state.roomCode}:${self.tagCode}';
      if (_shownLockTagKey != key) {
        _shownLockTagKey = key;
        BleProximityService.startAdvertising(state.roomCode);
        LockScreenService.setShowWhenLocked(true);
        LockScreenService.showTagCode(
          code: self.tagCode!,
          roomCode: state.roomCode,
          playerId: self.id,
        );
      }
    } else if (_shownLockTagKey != null) {
      _shownLockTagKey = null;
      BleProximityService.stopAdvertising();
      LockScreenService.clearTagCode();
      LockScreenService.setShowWhenLocked(false);
    }
  }

  void _openRunnerTagQr(RoomState state) {
    final code = state.self.tagCode;
    if (code == null || code.isEmpty) {
      _showToast('TAG CODE UNAVAILABLE');
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => RunnerTagQrScreen(
          roomCode: state.roomCode,
          playerId: state.self.id,
          nickname: state.self.nickname,
          tagCode: code,
        ),
      ),
    );
  }

  bool _claimingTag = false;

  Future<void> _claimTagProximity(RoomState state) async {
    if (_claimingTag) return;
    setState(() => _claimingTag = true);
    try {
      HapticFeedback.mediumImpact();
      _showToast('CHECKING NEARBY BLUETOOTH…');
      final ble = await BleProximityService.scanNearby(state.roomCode);
      if (!mounted) return;
      await widget.controller.claimTag(bleVerified: ble.found);
      if (mounted) {
        _showToast(
          ble.found
              ? 'BLE ARM\'S-REACH LOCK — CLAIM SENT!'
              : 'GPS CLAIM SENT (15s COUNTDOWN)',
        );
      }
    } finally {
      if (mounted) setState(() => _claimingTag = false);
    }
  }

  Future<void> _openHunterScanner() async {
    final roomCode = widget.controller.state?.roomCode;
    final code = await Navigator.of(context).push<String>(
      MaterialPageRoute<String>(
        builder: (_) => HunterQrScannerScreen(roomCode: roomCode),
      ),
    );
    if (!mounted || code == null || code.isEmpty) return;
    await widget.controller.tagByCode(code);
  }

  void _recordMovement(double lat, double lng, {double? speedMps}) {
    final next = LatLng(lat, lng);
    if (_lastTrackPoint != null) {
      final delta = haversineMeters(
        _lastTrackPoint!.latitude,
        _lastTrackPoint!.longitude,
        next.latitude,
        next.longitude,
      );
      if (delta >= 2.0 && delta <= 150.0) {
        _distanceMeters += delta;
      }
    }
    _lastTrackPoint = next;
    if (speedMps != null && speedMps >= 0) {
      _currentSpeedMps = speedMps;
    }
  }

  HealthDetails _currentHealth() {
    final cal = (_distanceMeters / 1000.0) * 65.0;
    final kmh = _currentSpeedMps * 3.6;
    final stamina =
        (100 - (_distanceMeters / 25).round()).clamp(20, 100).toInt();
    return HealthDetails(
      distanceMeters: _distanceMeters,
      calories: cal,
      paceKmh: kmh,
      staminaPercent: stamina,
    );
  }

  Future<void> _startGpsStream() async {
    try {
      var perm = await Geolocator.checkPermission();
      if (!mounted) return;
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
        if (!mounted) return;
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }

      _gpsSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          distanceFilter: 5,
        ),
      ).listen((pos) {
        if (!mounted) return;
        final next = LatLng(pos.latitude, pos.longitude);
        setState(() {
          _localGps = next;
          _recordMovement(pos.latitude, pos.longitude, speedMps: pos.speed);
        });
        // Low-network adaptive throttle: update UI locally every 3m, but send
        // over the network at most every 3.5s or >=10m moved (15s keep-alive).
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final elapsedMs = nowMs - _lastSentLocationMs;
        final movedM = _lastSentPoint == null
            ? 999.0
            : Geolocator.distanceBetween(
                _lastSentPoint!.latitude,
                _lastSentPoint!.longitude,
                pos.latitude,
                pos.longitude,
              );
        final shouldSend = _lastSentPoint == null ||
            (movedM >= 10.0 && elapsedMs >= 2000) ||
            elapsedMs >= 3500 && movedM >= 3.0 ||
            elapsedMs >= 15000;
        if (shouldSend) {
          _lastSentPoint = next;
          _lastSentLocationMs = nowMs;
          widget.controller.sendLocation(
            pos.latitude,
            pos.longitude,
            health: _currentHealth(),
          );
        }
      }, onError: (_) {
        if (mounted) _showToast('GPS SIGNAL LOST');
      });
    } catch (_) {
      // Fallback for simulators/indoor devices.
    }
  }

  void _showToast(String text) {
    _toastTimer?.cancel();
    setState(() => _eventToast = text);
    _toastTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) setState(() => _eventToast = null);
    });
  }

  void _onStateChanged() {
    final state = widget.controller.state;
    if (!mounted || state == null) return;

    var queuedCatchThisTick = false;
    if (!_hasSeededRoles) {
      _seedPlayerRoles(state);
    } else if (state.phase == RoomPhase.active) {
      final huntersCount =
          state.players.where((p) => p.role == PlayerRole.hunter).length;
      final runnersLeft =
          state.players.where((p) => p.role == PlayerRole.runner).length;
      for (final p in state.players) {
        final prevRole = _prevPlayerRoles[p.id];
        final caughtNow = prevRole == PlayerRole.runner &&
            (p.role == PlayerRole.spectator || p.role == PlayerRole.hunter);
        if (caughtNow) {
          final isInfection = state.config.mode == GameMode.outbreak &&
              p.role == PlayerRole.hunter;
          _catchQueue.add(
            RunnerCatchEvent(
              nickname: p.nickname,
              isSelf: p.id == state.self.id,
              isInfection: isInfection,
              showRunnersLeft: state.config.mode != GameMode.imposter,
              huntersCount: huntersCount,
              runnersLeft: runnersLeft,
            ),
          );
          queuedCatchThisTick = true;
        }
      }
      _seedPlayerRoles(state);
    } else {
      _seedPlayerRoles(state);
    }

    final ev = widget.controller.lastEvent;
    final seq = widget.controller.lastEventSeq;
    if (ev != null && seq != _lastHandledEventSeq) {
      _lastHandledEventSeq = seq;
      if (ev == 'ping_drop') {
        HapticsService.pingDrop();
        _showToast('PING DROPPED');
      } else if (ev == 'zone_shrink') {
        HapticsService.zoneShrink();
        _showToast('FINAL ZONE REACHED');
      } else if (ev == 'oob_exposed') {
        HapticsService.outOfBoundsWarning();
        _showToast('GPS EXPOSED');
      } else if (ev == 'hunt_started') {
        HapticsService.zoneShrink();
        _showToast('HUNT BEGINS');
      } else if (ev == 'item_used') {
        _showToast('ITEM ACTIVE');
      } else if (ev == 'player_tagged' || ev == 'tag_claim_auto_tagged') {
        if (!queuedCatchThisTick && _activeCatchEvent == null) {
          _showToast(
            state.config.mode == GameMode.outbreak
                ? 'RUNNER INFECTED · +1 HUNTER'
                : 'RUNNER OUT',
          );
        }
      } else if (ev == 'tag_code_invalid') {
        _showToast('INVALID TAG CODE');
      }
    }

    if (queuedCatchThisTick) {
      _pumpCatchQueue();
    }

    final err = widget.controller.errorMessage;
    if (err != null && err != _lastShownError) {
      _lastShownError = err;
      _showToast(err.toUpperCase());
    } else if (err == null) {
      _lastShownError = null;
    }

    final radioList = widget.controller.radioMessages;
    if (radioList.isNotEmpty) {
      final latest = radioList.last;
      if (latest.id != _lastAutoPlayedRadioId &&
          latest.senderId != state.self.id &&
          latest.hasAudio &&
          !_radioMuted &&
          !_mutedSenderIds.contains(latest.senderId)) {
        _lastAutoPlayedRadioId = latest.id;
        _walkieTalkie.playBase64(latest.audioBase64!);
      }
    }

    _syncLockScreenTag();

    if (!_navigatedToOver && state.phase == RoomPhase.ended) {
      _navigatedToOver = true;
      StatsService.clearActiveSession();
      LockScreenService.clearTagCode();
      LockScreenService.setShowWhenLocked(false);
      final calories = (_distanceMeters / 1000.0) * 65.0;
      final selfRoute = ModalRoute.of(context);
      final isRootRoute = selfRoute?.isFirst ?? !Navigator.of(context).canPop();
      if (isRootRoute) {
        // Entered directly from SplashScreen auto-reconnect: replace root so
        // MatchMapScreen is disposed and MatchOverScreen can route back to Home.
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) => MatchOverScreen(
              controller: widget.controller,
              distanceMeters: _distanceMeters,
              calories: calories,
            ),
          ),
          (_) => false,
        );
      } else {
        // Dismiss any pushed QR / scanner route above MatchMapScreen cleanly.
        Navigator.of(context).popUntil((r) => r == selfRoute || r.isFirst);
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute<void>(
            builder: (_) => MatchOverScreen(
              controller: widget.controller,
              distanceMeters: _distanceMeters,
              calories: calories,
            ),
          ),
          (route) => route.isFirst,
        );
      }
    }
  }

  Future<void> _startPtt(PlayerRole role, int pointer) async {
    if (role != PlayerRole.hunter && role != PlayerRole.runner) return;
    if (_pttPointer != null || _isTransmitting) return;
    _pttPointer = pointer;
    _pttPressed = true;
    final ok = await _walkieTalkie.startRecording();
    if (!ok) {
      _pttPressed = false;
      _pttPointer = null;
      if (mounted) _showToast('MIC PERMISSION NEEDED');
      return;
    }
    if (!_pttPressed || !mounted) {
      await _walkieTalkie.cancelRecording();
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _isTransmitting = true);
  }

  Future<void> _stopPtt(int pointer) async {
    if (_pttPointer != null && pointer != _pttPointer) return;
    _pttPressed = false;
    _pttPointer = null;
    if (!_isTransmitting) return;
    if (mounted) setState(() => _isTransmitting = false);
    final recorded = await _walkieTalkie.stopAndEncode();
    if (recorded == null) {
      if (mounted) _showToast('HOLD MIC TO TALK');
      return;
    }
    HapticFeedback.lightImpact();
    await widget.controller.sendRadioMessage(
      audioBase64: recorded.base64,
      durationMs: recorded.durationMs,
    );
  }

  void _onRadioPointerDown(int pointer) {
    if (_radioPointer != null) return;
    _radioPointer = pointer;
    _radioHoldTriggered = false;
    _radioHoldTimer?.cancel();
    _radioHoldTimer = Timer(const Duration(seconds: 20), () {
      _radioHoldTriggered = true;
      HapticFeedback.heavyImpact();
      if (mounted) _openDevPasscodeDialog();
    });
  }

  void _onRadioPointerUp(int pointer) {
    if (_radioPointer != null && pointer != _radioPointer) return;
    _radioPointer = null;
    _radioHoldTimer?.cancel();
  }

  Future<void> _openDevPasscodeDialog() async {
    final code = await showDialog<String>(
      context: context,
      builder: (_) => const _DevPasscodeDialog(),
    );
    if (code != null && code.trim() == '0811') {
      await widget.controller.triggerDevReveal('0811');
    }
  }

  void _showSquadAndRadioSheet(RoomState state, {int initialTab = 0}) {
    widget.controller.markRadioRead();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: ShadowTheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (_) => _SquadAndRadioSheet(
        controller: widget.controller,
        walkieTalkie: _walkieTalkie,
        fitnessEnabled: _fitnessEnabled,
        initialTab: initialTab,
        mutedSenderIds: _mutedSenderIds,
        onToggleMute: (senderId, nickname, _) {
          setState(() {
            if (_mutedSenderIds.contains(senderId)) {
              _mutedSenderIds.remove(senderId);
              _showToast('UNMUTED ${nickname.toUpperCase()}');
            } else {
              _mutedSenderIds.add(senderId);
              _showToast('MUTED ${nickname.toUpperCase()}');
            }
          });
        },
      ),
    );
  }

  String _elapsedClock(int? startedAtMs) {
    if (startedAtMs == null) return '00:00';
    final total = ((DateTime.now().millisecondsSinceEpoch - startedAtMs) / 1000)
        .floor()
        .clamp(0, 359999);
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _clockUntil(int? targetMs) {
    if (targetMs == null) return '--:--';
    final total = ((targetMs - DateTime.now().millisecondsSinceEpoch) / 1000)
        .ceil()
        .clamp(0, 9999);
    final m = (total ~/ 60).toString().padLeft(2, '0');
    final s = (total % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  double _pingProgress(RoomState state) {
    final next = state.nextPingAt;
    if (next == null) return 0;
    final total = state.config.pingIntervalSeconds * 1000;
    final left = (next - DateTime.now().millisecondsSinceEpoch).clamp(0, total);
    return 1.0 - (left / total);
  }

  double _shrinkProgress(RoomState state) {
    if (state.phase != RoomPhase.active) return 0;
    final startMs = state.headStartEndsAt;
    final endMs = _shrinkEndsAtMs(state);
    if (startMs == null || endMs == null) return 0;
    final total = (endMs - startMs).clamp(1000, 36000000);
    final elapsed =
        (DateTime.now().millisecondsSinceEpoch - startMs).clamp(0, total);
    return elapsed / total;
  }

  int? _shrinkEndsAtMs(RoomState state) {
    if (state.nextZoneShrinkAt != null) return state.nextZoneShrinkAt;
    final startMs = state.headStartEndsAt;
    final roundEndMs = state.roundEndsAt;
    if (startMs != null && roundEndMs != null) {
      final activeMs = (roundEndMs - startMs).clamp(60000, 36000000);
      final reserveMs = (activeMs * 0.15).floor().clamp(0, 300000);
      final shrinkMs = (activeMs - reserveMs).clamp(30000, activeMs);
      return startMs + shrinkMs;
    }
    return null;
  }

  String _formatAcross(double radiusMeters) {
    final diam = radiusMeters * 2;
    if (diam >= 1000) return '${(diam / 1000).toStringAsFixed(1)} km across';
    return '${diam.round()}m across';
  }

  String _oobCountdownLabel() {
    if (_oobStartedAtMs == null) return 'RETURN IN 30s';
    final elapsed =
        ((DateTime.now().millisecondsSinceEpoch - _oobStartedAtMs!) / 1000)
            .floor();
    final left = 30 - elapsed;
    if (left <= 0) return 'GPS EXPOSED TO HUNTERS';
    return 'RETURN IN ${left}s';
  }

  Widget _buildRunnerClaimBanner(RoomState state, PendingTagClaim claim) {
    final leftSec = ((claim.expiresAt - DateTime.now().millisecondsSinceEpoch) /
            1000)
        .ceil()
        .clamp(0, 30);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShadowTheme.modalSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: claim.bleVerified
              ? ShadowTheme.signalRed
              : ShadowTheme.warningAmber,
          width: 1.6,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                claim.bleVerified
                    ? Icons.bluetooth_connected_rounded
                    : Icons.my_location_rounded,
                size: 18,
                color: claim.bleVerified
                    ? ShadowTheme.signalRed
                    : ShadowTheme.warningAmber,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  claim.bleVerified
                      ? '${claim.hunterNickname} caught you (BLE Verified)!'
                      : '${claim.hunterNickname} claims a tag (${claim.distanceMeters.toStringAsFixed(0)}m)',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 13.5,
                    color: ShadowTheme.textPrimary,
                  ),
                ),
              ),
              Text(
                '${leftSec}s',
                style: ShadowTheme.monoFont(
                  size: 14,
                  color: ShadowTheme.signalRed,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            claim.disputed
                ? 'Disputed — live ping visible to Hunters for ${leftSec}s.'
                : 'Ignore or disconnect = auto-tagged in ${leftSec}s.',
            style: ShadowTheme.bodyFont(size: 11.5),
          ),
          if (!claim.disputed) ...[
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: _SmallActionChip(
                    label: 'Show QR',
                    color: ShadowTheme.runnerDeep,
                    onTap: () => _openRunnerTagQr(state),
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _SmallActionChip(
                    label: 'I\'m Caught',
                    color: ShadowTheme.signalRed,
                    onTap: () => widget.controller.respondTagClaim(
                      claimId: claim.claimId,
                      action: 'confirm',
                    ),
                  ),
                ),
                if (!claim.bleVerified) ...[
                  const SizedBox(width: 6),
                  Expanded(
                    child: _SmallActionChip(
                      label: claim.runnerDisputesUsed >= 1
                          ? 'Out (1/1)'
                          : 'Dispute',
                      color: ShadowTheme.warningAmber,
                      onTap: () => widget.controller.respondTagClaim(
                        claimId: claim.claimId,
                        action: 'dispute',
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHostClaimCard(PendingTagClaim claim) {
    final leftSec = ((claim.expiresAt - DateTime.now().millisecondsSinceEpoch) /
            1000)
        .ceil()
        .clamp(0, 30);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: ShadowTheme.modalSurface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ShadowTheme.warningAmber, width: 1.4),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            claim.disputed
                ? 'HOST REFEREE · DISPUTED (${leftSec}s)'
                : 'TAG CLAIM · ${leftSec}s',
            style: ShadowTheme.badgeFont(
              size: 10.5,
              color: ShadowTheme.warningAmber,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${claim.hunterNickname} → ${claim.runnerNickname} · ${claim.distanceMeters.toStringAsFixed(1)}m · ${claim.bleVerified ? "BLE Locked" : "GPS only"} · Disputes ${claim.runnerDisputesUsed}/1',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: ShadowTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _SmallActionChip(
                  label: 'Confirm Tag',
                  color: ShadowTheme.signalRed,
                  onTap: () => widget.controller.resolveTagClaim(
                    claimId: claim.claimId,
                    decision: 'confirm',
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _SmallActionChip(
                  label: 'Dismiss',
                  color: ShadowTheme.borderBright,
                  onTap: () => widget.controller.resolveTagClaim(
                    claimId: claim.claimId,
                    decision: 'dismiss',
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHunterClaimPill(PendingTagClaim claim) {
    final leftSec = ((claim.expiresAt - DateTime.now().millisecondsSinceEpoch) /
            1000)
        .ceil()
        .clamp(0, 30);
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: ShadowTheme.modalSurface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: claim.disputed
              ? ShadowTheme.warningAmber
              : ShadowTheme.signalRed,
        ),
      ),
      child: Text(
        claim.disputed
            ? '${claim.runnerNickname} disputed — live ping active (${leftSec}s)'
            : 'Claim sent to ${claim.runnerNickname} (${claim.bleVerified ? "BLE" : "GPS"}) · ${leftSec}s',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w800,
          color: ShadowTheme.textPrimary,
        ),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    BleProximityService.stopAdvertising();
    _gpsSub?.cancel();
    _countdownTimer?.cancel();
    _toastTimer?.cancel();
    _radioHoldTimer?.cancel();
    _pulseController.dispose();
    _clockTick.dispose();
    _mapController.dispose();
    _walkieTalkie.dispose();
    LockScreenService.clearTagCode();
    LockScreenService.setShowWhenLocked(false);
    widget.controller.removeListener(_onStateChanged);
    if (!_navigatedToOver) {
      widget.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        if (state == null) {
          return Scaffold(
            body: Center(
              child: CircularProgressIndicator(color: ShadowTheme.signalRed),
            ),
          );
        }

        final self = state.self;
        final zoneCenter = LatLng(
          state.config.zoneCenter.lat,
          state.config.zoneCenter.lng,
        );
        final selfLatLng = _localGps ??
            (self.lastPosition != null
                ? LatLng(self.lastPosition!.lat, self.lastPosition!.lng)
                : zoneCenter);

        final distFromCenter = haversineMeters(
          selfLatLng.latitude,
          selfLatLng.longitude,
          zoneCenter.latitude,
          zoneCenter.longitude,
        );
        final customPoly = state.config.customPolygon;
        final hasCustomShape = customPoly.length >= 3;
        final initRadius = state.config.initialZoneRadiusMeters <= 0
            ? 1.0
            : state.config.initialZoneRadiusMeters;
        final minRadius = state.config.minZoneRadiusMeters;
        final shrinkProgress = _shrinkProgress(state);
        final shrinkEndsAtMs = _shrinkEndsAtMs(state);
        final isShrinkingDone =
            state.phase == RoomPhase.active && shrinkProgress >= 1.0;
        final canShrinkMore = !isShrinkingDone && initRadius > minRadius + 0.5;
        // Smooth continuous shrink across the full timer duration!
        final currentRadius = state.phase == RoomPhase.active
            ? (initRadius - (initRadius - minRadius) * shrinkProgress)
                .clamp(minRadius, initRadius)
            : initRadius;
        final currentScale = (currentRadius / initRadius).clamp(0.05, 1.0);
        final finalScale = (minRadius / initRadius).clamp(0.05, 1.0);
        final rawPolyTuples = customPoly.map((p) => (p.lat, p.lng)).toList();
        final activePolyTuples = hasCustomShape
            ? scalePolygon(rawPolyTuples, currentScale)
            : const <(double, double)>[];
        final nextPolyTuples = hasCustomShape && canShrinkMore
            ? scalePolygon(rawPolyTuples, finalScale)
            : const <(double, double)>[];

        final isOutOfBounds = self.role == PlayerRole.runner &&
            (hasCustomShape
                ? !isPointInPolygon(
                    selfLatLng.latitude,
                    selfLatLng.longitude,
                    activePolyTuples,
                  )
                : distFromCenter > currentRadius);
        if (isOutOfBounds) {
          _oobStartedAtMs ??= DateTime.now().millisecondsSinceEpoch;
        } else {
          _oobStartedAtMs = null;
        }

        final runnersLeft =
            state.players.where((p) => p.role == PlayerRole.runner).length;
        final fallbackTotal = state.players
            .where((p) =>
                p.role == PlayerRole.runner || p.role == PlayerRole.spectator)
            .length;
        final totalRunners = state.initialRunnerCount ?? fallbackTotal;
        final safeTotalRunners = totalRunners == 0 ? 1 : totalRunners;
        final isImposter = state.config.mode == GameMode.imposter;
        final km = (_distanceMeters / 1000.0).toStringAsFixed(2);
        final kcal = ((_distanceMeters / 1000.0) * 65.0).round();

        return Scaffold(
          body: Stack(
            children: [
              const Positioned.fill(child: OfflineMapBackdrop()),
              FlutterMap(
                mapController: _mapController,
                options: MapOptions(
                  backgroundColor: Colors.transparent,
                  initialCenter: selfLatLng,
                  initialZoom: 15.5,
                ),
                children: [
                  buildDarkOsmTileLayer(satellite: _satellite),
                  if (hasCustomShape)
                    PolygonLayer(
                      polygons: [
                        Polygon(
                          points: activePolyTuples
                              .map((p) => LatLng(p.$1, p.$2))
                              .toList(),
                          color: ShadowTheme.signalRed.withValues(alpha: 0.08),
                          borderColor: ShadowTheme.signalRed,
                          borderStrokeWidth: 2.5,
                        ),
                        if (nextPolyTuples.length >= 3)
                          Polygon(
                            points: nextPolyTuples
                                .map((p) => LatLng(p.$1, p.$2))
                                .toList(),
                            color: Colors.transparent,
                            borderColor:
                                ShadowTheme.warningAmber.withValues(alpha: 0.75),
                            borderStrokeWidth: 1.8,
                          ),
                      ],
                    )
                  else
                    CircleLayer(
                      circles: [
                        CircleMarker(
                          point: zoneCenter,
                          radius: currentRadius,
                          useRadiusInMeter: true,
                          color: ShadowTheme.signalRed.withValues(alpha: 0.06),
                          borderColor: ShadowTheme.signalRed,
                          borderStrokeWidth: 2.5,
                        ),
                        if (canShrinkMore)
                          CircleMarker(
                            point: zoneCenter,
                            radius: minRadius,
                            useRadiusInMeter: true,
                            color: Colors.transparent,
                            borderColor: ShadowTheme.warningAmber
                                .withValues(alpha: 0.75),
                            borderStrokeWidth: 1.8,
                          ),
                      ],
                    ),
                  MarkerLayer(
                    markers: [
                      for (final ping in state.pings)
                        Marker(
                          point: LatLng(ping.lat, ping.lng),
                          width: 96,
                          height: 54,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: ShadowTheme.bg.withValues(alpha: 0.92),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: ShadowTheme.warningAmber,
                                  ),
                                ),
                                child: ValueListenableBuilder<int>(
                                  valueListenable: _clockTick,
                                  builder: (_, __, ___) => Text(
                                    '${ping.nickname} · ${ping.ageLabelAt(DateTime.now().millisecondsSinceEpoch)}',
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      color: ShadowTheme.warningAmber,
                                    ),
                                  ),
                                ),
                              ),
                              const Icon(
                                Icons.location_searching,
                                color: ShadowTheme.warningAmber,
                                size: 22,
                              ),
                            ],
                          ),
                        ),
                      for (final player in state.players)
                        if (player.id != self.id && player.lastPosition != null)
                          Marker(
                            point: LatLng(
                              player.lastPosition!.lat,
                              player.lastPosition!.lng,
                            ),
                            width: 78,
                            height: 44,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 1,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.78),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    player.nickname,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.circle,
                                  size: 14,
                                  color: player.role == PlayerRole.hunter
                                      ? ShadowTheme.signalRed
                                      : ShadowTheme.runnerAccent,
                                ),
                              ],
                            ),
                          ),
                      // YOU marker (Scram-style pill + pulsing dot)
                      Marker(
                        point: selfLatLng,
                        width: 110,
                        height: 48,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            RepaintBoundary(
                              child: SizedBox(
                                width: 32,
                                height: 32,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    AnimatedBuilder(
                                      animation: _pulseController,
                                      builder: (_, __) {
                                        final t = _pulseController.value;
                                        final color =
                                            self.role == PlayerRole.hunter
                                                ? ShadowTheme.signalRed
                                                : ShadowTheme.runnerAccent;
                                        return Opacity(
                                          opacity: (1.0 - t) * 0.55,
                                          child: Transform.scale(
                                            scale: 0.65 + (t * 0.95),
                                            child: Container(
                                              width: 24,
                                              height: 24,
                                              decoration: BoxDecoration(
                                                shape: BoxShape.circle,
                                                color: color,
                                              ),
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                    Container(
                                      width: 18,
                                      height: 18,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: self.role == PlayerRole.hunter
                                            ? ShadowTheme.signalRed
                                            : ShadowTheme.runnerAccent,
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 2.5,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Text(
                                'YOU',
                                style: TextStyle(
                                  color: Colors.black,
                                  fontWeight: FontWeight.w900,
                                  fontSize: 10,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ],
              ),

              // Scram-Style Split Top HUD
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        decoration: BoxDecoration(
                          color: ShadowTheme.glass,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: isOutOfBounds
                                ? ShadowTheme.signalRed
                                : Colors.white.withValues(alpha: 0.1),
                          ),
                        ),
                        child: Column(
                          children: [
                            IntrinsicHeight(
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            state.phase == RoomPhase.headStart
                                                ? 'Head start'
                                                : 'Time left',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: ShadowTheme.textSecondary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          ValueListenableBuilder<int>(
                                            valueListenable: _clockTick,
                                            builder: (_, __, ___) => Text(
                                              state.phase == RoomPhase.headStart
                                                  ? _clockUntil(
                                                      state.headStartEndsAt)
                                                  : (state.roundEndsAt != null
                                                      ? _clockUntil(
                                                          state.roundEndsAt)
                                                      : _elapsedClock(
                                                          state.startedAt)),
                                              style: ShadowTheme.monoFont(
                                                size: 28,
                                                letterSpacing: -0.5,
                                                color: state.phase ==
                                                            RoomPhase.active &&
                                                        state.roundEndsAt !=
                                                            null &&
                                                        (state.roundEndsAt! -
                                                                DateTime.now()
                                                                    .millisecondsSinceEpoch) <
                                                            120000
                                                    ? ShadowTheme.signalRed
                                                    : Colors.white,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 1,
                                    color: ShadowTheme.border,
                                  ),
                                  Expanded(
                                    child: Padding(
                                      padding: const EdgeInsets.all(14),
                                      child: ValueListenableBuilder<int>(
                                        valueListenable: _clockTick,
                                        builder: (_, __, ___) => Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              mainAxisAlignment:
                                                  MainAxisAlignment
                                                      .spaceBetween,
                                              children: [
                                                Text(
                                                  'Next ping',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: ShadowTheme
                                                        .textSecondary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                                Text(
                                                  state.phase ==
                                                          RoomPhase.headStart
                                                      ? _clockUntil(
                                                          state.headStartEndsAt)
                                                      : _clockUntil(
                                                          state.nextPingAt),
                                                  style: ShadowTheme.monoFont(
                                                    size: 12,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 8),
                                            ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                              child: LinearProgressIndicator(
                                                value: _pingProgress(state),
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
                                            const SizedBox(height: 8),
                                            Text(
                                              canShrinkMore
                                                  ? '${_formatAcross(currentRadius)} · shrinks in ${_clockUntil(shrinkEndsAtMs)}'
                                                  : '${_formatAcross(currentRadius)} · Final zone',
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                color:
                                                    ShadowTheme.textSecondary,
                                                fontWeight: FontWeight.w600,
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
                            Divider(color: ShadowTheme.border, height: 1),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              child: Row(
                                children: [
                                  Text(
                                    'Runners left',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: ShadowTheme.textSecondary,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: isImposter
                                            ? 1.0
                                            : runnersLeft / safeTotalRunners,
                                        minHeight: 6,
                                        backgroundColor:
                                            ShadowTheme.surfaceElevated,
                                        valueColor:
                                            const AlwaysStoppedAnimation<Color>(
                                          Colors.white,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    isImposter
                                        ? 'Hidden'
                                        : '$runnersLeft of $safeTotalRunners',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  PingBadge(
                                    latencyMs: widget.controller.lastLatencyMs,
                                    connected: widget.controller.isConnected,
                                    onTap: widget.controller.pingNow,
                                  ),
                                ],
                              ),
                            ),
                            if (_fitnessEnabled) ...[
                              Divider(
                                  color: ShadowTheme.border, height: 1),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 7,
                                ),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      'DIST $km km',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                        color: ShadowTheme.fitnessLime,
                                      ),
                                    ),
                                    Text(
                                      '$kcal kcal',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                        color: ShadowTheme.warningAmber,
                                      ),
                                    ),
                                    Text(
                                      'STAMINA ${_currentHealth().staminaPercent}%',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      AnimatedSwitcher(
                        duration: const Duration(milliseconds: 280),
                        switchInCurve: Curves.easeOutBack,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, anim) => FadeTransition(
                          opacity: anim,
                          child: SlideTransition(
                            position: Tween<Offset>(
                              begin: const Offset(0, -0.35),
                              end: Offset.zero,
                            ).animate(anim),
                            child: ScaleTransition(
                              scale: Tween<double>(begin: 0.90, end: 1.0)
                                  .animate(anim),
                              child: child,
                            ),
                          ),
                        ),
                        child: _eventToast == null
                            ? const SizedBox.shrink(key: ValueKey('no_toast'))
                            : Padding(
                                key: ValueKey(_eventToast),
                                padding: const EdgeInsets.only(top: 8),
                                child: ShimmerSweep(
                                  borderRadius: 14,
                                  period: const Duration(milliseconds: 2200),
                                  intensity: 0.30,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: ShadowTheme.signalRed,
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: Text(
                                      _eventToast!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 12,
                                        letterSpacing: 1,
                                        color: Colors.white,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                      ),
                      if (isOutOfBounds) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: ShadowTheme.signalRed,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: ValueListenableBuilder<int>(
                            valueListenable: _clockTick,
                            builder: (_, __, ___) => Text(
                              'OUT OF BOUNDS · ${_oobCountdownLabel()}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 12,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              if (self.role == PlayerRole.hunter ||
                  self.role == PlayerRole.runner) ...[
                Positioned(
                  right: 12,
                  bottom: 368,
                  child: FloatingActionButton.small(
                    heroTag: 'radio_mute_btn',
                    backgroundColor: _radioMuted
                        ? ShadowTheme.surfaceElevated
                        : ShadowTheme.glass,
                    foregroundColor: _radioMuted
                        ? ShadowTheme.textSecondary
                        : Colors.white,
                    tooltip: _radioMuted ? 'Unmute radio' : 'Mute radio',
                    onPressed: () =>
                        setState(() => _radioMuted = !_radioMuted),
                    child: Icon(
                      _radioMuted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                    ),
                  ),
                ),
                Positioned(
                  right: -3,
                  bottom: 289,
                  child: ActiveHaloPulse(
                    color: self.role == PlayerRole.hunter
                        ? ShadowTheme.signalRed
                        : ShadowTheme.runnerAccent,
                    size: 56,
                    active: _isTransmitting,
                    child: Listener(
                      onPointerDown: (e) => _startPtt(self.role, e.pointer),
                      onPointerUp: (e) => _stopPtt(e.pointer),
                      onPointerCancel: (e) => _stopPtt(e.pointer),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 120),
                        width: _isTransmitting ? 56 : 50,
                        height: _isTransmitting ? 56 : 50,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _isTransmitting
                              ? ShadowTheme.signalRed
                              : ShadowTheme.surfaceElevated,
                          border: Border.all(
                            color: _isTransmitting
                                ? Colors.white
                                : (self.role == PlayerRole.hunter
                                    ? ShadowTheme.signalRed
                                    : ShadowTheme.runnerAccent),
                            width: 2,
                          ),
                        ),
                        child: Icon(
                          Icons.mic_rounded,
                          color: _isTransmitting
                              ? Colors.white
                              : (self.role == PlayerRole.hunter
                                  ? ShadowTheme.signalRed
                                  : ShadowTheme.runnerAccent),
                        ),
                      ),
                    ),
                  ),
                ),
              ],

              Positioned(
                right: 12,
                bottom: 244,
                child: FloatingActionButton.small(
                  heroTag: 'my_location_btn',
                  backgroundColor: ShadowTheme.surfaceElevated,
                  foregroundColor: const Color(0xFF4285F4),
                  tooltip: 'My location',
                  onPressed: _locating
                      ? null
                      : () => _recenterToMyLocation(selfLatLng),
                  child: _locating
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Color(0xFF4285F4),
                          ),
                        )
                      : const Icon(Icons.my_location_rounded),
                ),
              ),

              Positioned(
                right: 12,
                bottom: 190,
                child: FloatingActionButton.small(
                  heroTag: 'map_style_btn',
                  backgroundColor: _satellite
                      ? ShadowTheme.signalRed
                      : ShadowTheme.surfaceElevated,
                  foregroundColor: Colors.white,
                  tooltip: _satellite ? 'Dark map' : 'Satellite map',
                  onPressed: _toggleSatellite,
                  child: Icon(
                    _satellite
                        ? Icons.dark_mode_rounded
                        : Icons.satellite_alt_rounded,
                  ),
                ),
              ),

              // Bottom Scram-style Status + Floating Dock
              Positioned(
                left: 14,
                right: 14,
                bottom: 14,
                child: SafeArea(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!widget.controller.isConnected)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xEB1A1514),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: ShadowTheme.warningAmber,
                              width: 1.2,
                            ),
                          ),
                          child: const Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(
                                Icons.wifi_off_rounded,
                                size: 15,
                                color: ShadowTheme.warningAmber,
                              ),
                              SizedBox(width: 8),
                              Text(
                                'OFFLINE — RECONNECTING…',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.9,
                                  color: ShadowTheme.warningAmber,
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (widget.controller.isLowNetwork)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xDC1A1514),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: ShadowTheme.warningAmber
                                  .withValues(alpha: 0.65),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.signal_cellular_alt_1_bar_rounded,
                                size: 14,
                                color: ShadowTheme.warningAmber,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'LOW SIGNAL · ${widget.controller.lastLatencyMs}ms',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.7,
                                  color: ShadowTheme.warningAmber,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_isTransmitting)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: ShadowTheme.signalRed,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            'TRANSMITTING TO ${self.role == PlayerRole.hunter ? "HUNTERS" : "RUNNERS"}…',
                            textAlign: TextAlign.center,
                            style: ShadowTheme.badgeFont(
                              size: 11.5,
                              letterSpacing: 1.0,
                            ),
                          ),
                        )
                      else if (widget.controller.radioMessages.isNotEmpty)
                        InkWell(
                          onTap: () =>
                              _showSquadAndRadioSheet(state, initialTab: 0),
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            width: double.infinity,
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: ShadowTheme.glass,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.1),
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  widget.controller.radioMessages.last.hasAudio
                                      ? Icons.graphic_eq_rounded
                                      : Icons.radio_rounded,
                                  size: 16,
                                  color: self.role == PlayerRole.hunter
                                      ? ShadowTheme.signalRed
                                      : ShadowTheme.runnerAccent,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    () {
                                      final last =
                                          widget.controller.radioMessages.last;
                                      final msgText = last.hasAudio
                                          ? 'Voice (${((last.durationMs ?? 1000) / 1000).ceil()}s)'
                                          : (last.text ?? '');
                                      return '${last.senderNickname}: $msgText';
                                    }(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ShadowTheme.bodyFont(
                                      size: 12.5,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                                Icon(
                                  Icons.chevron_right_rounded,
                                  size: 18,
                                  color: ShadowTheme.textSecondary,
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (state.phase == RoomPhase.headStart &&
                          self.role == PlayerRole.hunter)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                          decoration: BoxDecoration(
                            color: ShadowTheme.glass,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.1),
                            ),
                          ),
                          child: Column(
                            children: [
                              const Text(
                                'Runners are hiding',
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                "You're out in ${_clockUntil(state.headStartEndsAt)}",
                                style: ShadowTheme.bodyFont(
                                  size: 12.5,
                                  color: ShadowTheme.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (state.pendingClaims.isNotEmpty) ...[
                        for (final claim in state.pendingClaims) ...[
                          if (claim.runnerId == self.id)
                            _buildRunnerClaimBanner(state, claim)
                          else if (self.isHost)
                            _buildHostClaimCard(claim)
                          else if (claim.hunterId == self.id)
                            _buildHunterClaimPill(claim),
                        ],
                      ],
                      if (self.role == PlayerRole.runner ||
                          self.role == PlayerRole.hunter)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: ShadowTheme.glass,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                          child: Row(
                            children: [
                              if (state.config.itemsEnabled &&
                                  self.role == PlayerRole.runner) ...[
                                Expanded(
                                  child: _SmallActionChip(
                                    label: self.ghostCloakActive
                                        ? 'Cloak ON'
                                        : 'Cloak (${self.itemsRemaining['ghost_cloak'] ?? 0})',
                                    color: ShadowTheme.tacticalViolet,
                                    onTap: (self.itemsRemaining['ghost_cloak'] ??
                                                0) >
                                            0
                                        ? () => widget.controller.useItem(
                                              TacticalItemType.ghostCloak,
                                            )
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: _SmallActionChip(
                                    label:
                                        'Decoy (${self.itemsRemaining['decoy'] ?? 0})',
                                    color: ShadowTheme.warningAmber,
                                    onTap:
                                        (self.itemsRemaining['decoy'] ?? 0) > 0
                                            ? () => widget.controller.useItem(
                                                  TacticalItemType.decoy,
                                                )
                                            : null,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              if (state.config.itemsEnabled &&
                                  self.role == PlayerRole.hunter) ...[
                                Expanded(
                                  child: _SmallActionChip(
                                    label:
                                        'Pulse (${self.itemsRemaining['pulse_scan'] ?? 0})',
                                    color: ShadowTheme.tacticalViolet,
                                    onTap: (self.itemsRemaining['pulse_scan'] ??
                                                0) >
                                            0
                                        ? () => widget.controller.useItem(
                                              TacticalItemType.pulseScan,
                                            )
                                        : null,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              if (self.role == PlayerRole.hunter) ...[
                                Expanded(
                                  child: _SmallActionChip(
                                    label: 'Scan Tag QR',
                                    color: ShadowTheme.signalRed,
                                    onTap: _openHunterScanner,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: _SmallActionChip(
                                    label: _claimingTag
                                        ? 'Scanning…'
                                        : 'Claim Tag',
                                    color: ShadowTheme.warningAmber,
                                    onTap: (_claimingTag ||
                                            state.phase != RoomPhase.active)
                                        ? null
                                        : () => _claimTagProximity(state),
                                  ),
                                ),
                              ],
                              if (self.role == PlayerRole.runner)
                                Expanded(
                                  child: _SmallActionChip(
                                    label: 'My Tag QR',
                                    color: ShadowTheme.runnerDeep,
                                    onTap: () => _openRunnerTagQr(state),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      Row(
                        children: [
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: const Color(0xF014100F),
                                borderRadius: BorderRadius.circular(36),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.08),
                                ),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                      decoration: BoxDecoration(
                                        color: ShadowTheme.signalRedSoft,
                                        borderRadius: BorderRadius.circular(28),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Icon(
                                            Icons.map_rounded,
                                            size: 18,
                                            color: ShadowTheme.signalRed,
                                          ),
                                          SizedBox(width: 6),
                                          Text(
                                            'Map',
                                            style: TextStyle(
                                              color: ShadowTheme.signalRed,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Listener(
                                      onPointerDown: (e) =>
                                          _onRadioPointerDown(e.pointer),
                                      onPointerUp: (e) =>
                                          _onRadioPointerUp(e.pointer),
                                      onPointerCancel: (e) =>
                                          _onRadioPointerUp(e.pointer),
                                      child: InkWell(
                                        onTap: () {
                                          if (_radioHoldTriggered) {
                                            _radioHoldTriggered = false;
                                            return;
                                          }
                                          _showSquadAndRadioSheet(
                                            state,
                                            initialTab: 0,
                                          );
                                        },
                                        borderRadius: BorderRadius.circular(28),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            vertical: 10,
                                          ),
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            children: [
                                              Icon(
                                                Icons.sensors_rounded,
                                                size: 18,
                                                color:
                                                    ShadowTheme.textSecondary,
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                'Radio',
                                                style: TextStyle(
                                                  color:
                                                      ShadowTheme.textSecondary,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                              if (widget.controller
                                                      .unreadRadioCount >
                                                  0) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        ShadowTheme.signalRed,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            10),
                                                  ),
                                                  child: Text(
                                                    '${widget.controller.unreadRadioCount}',
                                                    style: const TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w900,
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
                                ],
                              ),
                            ),
                          ),
                          if (self.isHost) ...[
                            const SizedBox(width: 10),
                            FloatingActionButton(
                              heroTag: 'more_btn',
                              backgroundColor: const Color(0xF014100F),
                              foregroundColor: Colors.white,
                              onPressed: () async {
                                final confirm = await showDialog<bool>(
                                  context: context,
                                  builder: (ctx) => AlertDialog(
                                    backgroundColor: ShadowTheme.surface,
                                    title: const Text('End match?'),
                                    content: const Text(
                                      'This ends the current match for all players.',
                                    ),
                                    actions: [
                                      TextButton(
                                        onPressed: () =>
                                            Navigator.of(ctx).pop(false),
                                        child: const Text('Cancel'),
                                      ),
                                      ElevatedButton(
                                        onPressed: () =>
                                            Navigator.of(ctx).pop(true),
                                        child: const Text('End match'),
                                      ),
                                    ],
                                  ),
                                );
                                if (confirm == true && mounted) {
                                  await widget.controller.endMatch();
                                }
                              },
                              child: const Icon(Icons.stop_rounded),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              if (_roleRevealVisible)
                Positioned.fill(
                  child: RoleRevealOverlay(
                    role: self.role,
                    mode: state.config.mode,
                    isHeadStart: state.phase == RoomPhase.headStart,
                    isRandomMode:
                        widget.revealModeBanner || state.config.isRandomMode,
                    onComplete: () {
                      if (!mounted) return;
                      setState(() => _roleRevealVisible = false);
                      if (widget.revealModeBanner) {
                        _showToast(
                          'MODE REVEALED: ${state.config.mode.label.toUpperCase()}',
                        );
                      }
                      _pumpCatchQueue();
                    },
                  ),
                ),
              if (!_roleRevealVisible && _activeCatchEvent != null)
                Positioned.fill(
                  child: RunnerCaughtOverlay(
                    key: ObjectKey(_activeCatchEvent!),
                    event: _activeCatchEvent!,
                    onComplete: () {
                      if (!mounted) return;
                      setState(() {
                        _activeCatchEvent = _catchQueue.isNotEmpty
                            ? _catchQueue.removeAt(0)
                            : null;
                      });
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SmallActionChip extends StatelessWidget {
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _SmallActionChip({
    required this.label,
    required this.color,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
        decoration: BoxDecoration(
          color: enabled ? color : ShadowTheme.surfaceElevated,
          borderRadius: BorderRadius.circular(14),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w900,
            color: enabled
                ? (color == ShadowTheme.warningAmber
                    ? Colors.black
                    : Colors.white)
                : ShadowTheme.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _SquadAndRadioSheet extends StatefulWidget {
  final GameSessionController controller;
  final WalkieTalkieService walkieTalkie;
  final bool fitnessEnabled;
  final int initialTab;
  final Set<String> mutedSenderIds;
  final void Function(String senderId, String nickname, bool reported)
      onToggleMute;

  const _SquadAndRadioSheet({
    required this.controller,
    required this.walkieTalkie,
    required this.fitnessEnabled,
    required this.mutedSenderIds,
    required this.onToggleMute,
    this.initialTab = 0,
  });

  @override
  State<_SquadAndRadioSheet> createState() => _SquadAndRadioSheetState();
}

class _SquadAndRadioSheetState extends State<_SquadAndRadioSheet> {
  final TextEditingController _textCtrl = TextEditingController();
  bool _holdingPtt = false;
  bool _pttPressed = false;
  int? _pttPointer;

  @override
  void initState() {
    super.initState();
    WalkieTalkieService.loadSavedVoiceEffect();
  }

  @override
  void dispose() {
    widget.walkieTalkie.cancelRecording();
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _sendText(String text) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    _textCtrl.clear();
    await widget.controller.sendRadioMessage(text: cleaned);
  }

  Future<void> _startHold(int pointer) async {
    if (_pttPointer != null || _holdingPtt) return;
    _pttPointer = pointer;
    _pttPressed = true;
    final ok = await widget.walkieTalkie.startRecording();
    if (!ok) {
      _pttPressed = false;
      _pttPointer = null;
      return;
    }
    if (!_pttPressed || !mounted) {
      await widget.walkieTalkie.cancelRecording();
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() => _holdingPtt = true);
  }

  Future<void> _stopHold(int pointer) async {
    if (_pttPointer != null && pointer != _pttPointer) return;
    _pttPressed = false;
    _pttPointer = null;
    if (!_holdingPtt) return;
    if (mounted) setState(() => _holdingPtt = false);
    final res = await widget.walkieTalkie.stopAndEncode();
    if (res == null) return;
    HapticFeedback.lightImpact();
    await widget.controller.sendRadioMessage(
      audioBase64: res.base64,
      durationMs: res.durationMs,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final state = widget.controller.state;
        if (state == null) return const SizedBox.shrink();
        final self = state.self;
        final canTransmit =
            self.role == PlayerRole.hunter || self.role == PlayerRole.runner;
        final isHunter = self.role == PlayerRole.hunter;
        final teamColor =
            isHunter ? ShadowTheme.signalRed : ShadowTheme.runnerAccent;

        return Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            16,
            18,
            16 + MediaQuery.of(context).viewInsets.bottom,
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: (MediaQuery.of(context).size.height -
                      MediaQuery.of(context).viewInsets.bottom) *
                  0.78,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Walkie-Talkie',
                  style: ShadowTheme.heroFont(size: 22),
                ),
                const SizedBox(height: 10),
                Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: teamColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: teamColor.withValues(alpha: 0.5)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.lock_rounded, size: 14, color: teamColor),
                        const SizedBox(width: 6),
                        Text(
                          canTransmit
                              ? '${isHunter ? "HUNTER" : "RUNNER"} CHANNEL · TEAM ONLY'
                              : 'SPECTATOR · RADIO DISABLED',
                          style: ShadowTheme.badgeFont(
                            size: 11,
                            color: teamColor,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (canTransmit) ...[
                    const SizedBox(height: 10),
                    ValueListenableBuilder<VoiceEffect>(
                      valueListenable: WalkieTalkieService.voiceEffectNotifier,
                      builder: (_, activeEffect, __) {
                        return SizedBox(
                          height: 34,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            itemCount: VoiceEffect.values.length,
                            separatorBuilder: (_, __) => const SizedBox(width: 6),
                            itemBuilder: (_, idx) {
                              final eff = VoiceEffect.values[idx];
                              final selected = eff == activeEffect;
                              return ChoiceChip(
                                label: Text(
                                  eff.label,
                                  style: ShadowTheme.badgeFont(
                                    size: 10.5,
                                    letterSpacing: 0.6,
                                    color: selected
                                        ? ShadowTheme.onAccent
                                        : ShadowTheme.textPrimary,
                                  ),
                                ),
                                selected: selected,
                                showCheckmark: false,
                                selectedColor: teamColor,
                                backgroundColor: ShadowTheme.surfaceElevated,
                                side: BorderSide(
                                  color: selected ? teamColor : ShadowTheme.border,
                                ),
                                onSelected: (_) {
                                  HapticFeedback.selectionClick();
                                  WalkieTalkieService.setVoiceEffect(eff);
                                },
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ],
                  const SizedBox(height: 10),
                  Expanded(
                    child: widget.controller.radioMessages.isEmpty
                        ? Center(
                            child: Text(
                              canTransmit
                                  ? 'Hold Mic to talk to your ${isHunter ? "Hunter" : "Runner"} squad.'
                                  : 'Spectators cannot access team radio.',
                              textAlign: TextAlign.center,
                              style: ShadowTheme.bodyFont(size: 13),
                            ),
                          )
                        : ListView.builder(
                            itemCount: widget.controller.radioMessages.length,
                            itemBuilder: (_, i) {
                              final msg = widget.controller.radioMessages[i];
                              final isMe = msg.senderId == self.id;
                              final isMuted = !isMe &&
                                  widget.mutedSenderIds.contains(msg.senderId);
                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isMe
                                      ? teamColor.withValues(alpha: 0.16)
                                      : ShadowTheme.surfaceElevated,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            isMe
                                                ? 'You'
                                                : isMuted
                                                    ? '${msg.senderNickname} (Muted)'
                                                    : msg.senderNickname,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w800,
                                              color: isMuted
                                                  ? ShadowTheme.textSecondary
                                                  : teamColor,
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            isMuted
                                                ? 'Message hidden (player muted)'
                                                : msg.hasAudio
                                                    ? 'Voice message (${((msg.durationMs ?? 1000) / 1000).ceil()}s)'
                                                    : (msg.text ?? ''),
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                              color: isMuted
                                                  ? ShadowTheme.textSecondary
                                                  : null,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (msg.hasAudio && !isMuted)
                                      IconButton(
                                        icon: Icon(
                                          Icons.play_circle_fill_rounded,
                                          color: teamColor,
                                          size: 32,
                                        ),
                                        onPressed: () => widget.walkieTalkie
                                            .playBase64(msg.audioBase64!),
                                      ),
                                    if (!isMe)
                                      PopupMenuButton<String>(
                                        icon: Icon(
                                          Icons.more_vert_rounded,
                                          size: 18,
                                          color: ShadowTheme.textSecondary,
                                        ),
                                        color: ShadowTheme.surface,
                                        onSelected: (action) {
                                          widget.onToggleMute(
                                            msg.senderId,
                                            msg.senderNickname,
                                            action == 'report',
                                          );
                                          setState(() {});
                                        },
                                        itemBuilder: (_) => [
                                          PopupMenuItem(
                                            value: 'mute',
                                            child: Text(
                                              isMuted
                                                  ? 'Unmute ${msg.senderNickname}'
                                                  : 'Mute ${msg.senderNickname}',
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  if (canTransmit) ...[
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final quick in const [
                            'Spotted!',
                            'Moving',
                            'Need backup',
                            'All clear',
                          ])
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ActionChip(
                                label: Text(quick),
                                backgroundColor: ShadowTheme.surfaceElevated,
                                labelStyle: const TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                                onPressed: () => _sendText(quick),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Listener(
                          onPointerDown: (e) => _startHold(e.pointer),
                          onPointerUp: (e) => _stopHold(e.pointer),
                          onPointerCancel: (e) => _stopHold(e.pointer),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: _holdingPtt
                                  ? ShadowTheme.signalRed
                                  : ShadowTheme.surfaceElevated,
                              border: Border.all(color: teamColor, width: 1.8),
                            ),
                            child: Icon(
                              Icons.mic_rounded,
                              color: _holdingPtt ? Colors.white : teamColor,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _textCtrl,
                            textInputAction: TextInputAction.send,
                            onSubmitted: _sendText,
                            decoration: const InputDecoration(
                              hintText: 'Message squad…',
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          style: IconButton.styleFrom(
                            backgroundColor: teamColor,
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.send_rounded),
                          onPressed: () => _sendText(_textCtrl.text),
                        ),
                      ],
                    ),
                  ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _DevPasscodeDialog extends StatefulWidget {
  const _DevPasscodeDialog();

  @override
  State<_DevPasscodeDialog> createState() => _DevPasscodeDialogState();
}

class _DevPasscodeDialogState extends State<_DevPasscodeDialog> {
  final TextEditingController _ctrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    WalkieTalkieService.loadSavedVoiceEffect();
  }

  @override
  void dispose() {
    _ctrl.dispose();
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
      title: const Text('Access'),
      content: TextField(
        controller: _ctrl,
        obscureText: true,
        keyboardType: TextInputType.number,
        maxLength: 6,
        textAlign: TextAlign.center,
        style: ShadowTheme.monoFont(size: 22, letterSpacing: 6),
        decoration: const InputDecoration(
          hintText: '••••',
          counterText: '',
        ),
        onSubmitted: (v) => Navigator.of(context).pop(v),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(_ctrl.text),
          child: const Text('OK'),
        ),
      ],
    );
  }
}
