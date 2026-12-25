import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';
import '../models/game_models.dart';
import 'geo_math.dart';

abstract class GameSessionController extends ChangeNotifier {
  RoomState? get state;
  String? get errorMessage;
  String? get lastEvent;
  bool get isConnected;
  bool get isSoloMode;
  List<RadioMessage> get radioMessages;
  int get unreadRadioCount;

  void markRadioRead();
  Future<void> sendRadioMessage({
    String? text,
    String? audioBase64,
    int? durationMs,
  });
  Future<void> triggerDevReveal(String passcode);
  Future<void> updateConfig(MatchConfig config);
  Future<void> setRole(String playerId, PlayerRole role);
  Future<void> startMatch();
  Future<void> sendLocation(double lat, double lng, {HealthDetails? health});
  Future<void> tagSelf();
  Future<void> tagByCode(String code);
  Future<void> useItem(TacticalItemType item);
  Future<void> endMatch();
  Future<void> playAgain();
}

/// Connects to the Cloudflare Worker Durable Object over WebSockets.
class WorkerGameController extends GameSessionController {
  final String workerBaseUrl;
  final String roomCode;
  final String playerId;
  final String nickname;
  final PlayerRole initialRole;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _reconnectTimer;
  bool _disposed = false;
  RoomState? _state;
  String? _errorMessage;
  String? _lastEvent;
  bool _connected = false;
  final List<RadioMessage> _radioMessages = [];
  int _unreadRadioCount = 0;

  WorkerGameController({
    required this.workerBaseUrl,
    required this.roomCode,
    required this.playerId,
    required this.nickname,
    this.initialRole = PlayerRole.runner,
  }) {
    _connect();
  }

  @override
  RoomState? get state => _state;
  @override
  String? get errorMessage => _errorMessage;
  @override
  String? get lastEvent => _lastEvent;
  @override
  bool get isConnected => _connected;
  @override
  bool get isSoloMode => false;
  @override
  List<RadioMessage> get radioMessages => List.unmodifiable(_radioMessages);
  @override
  int get unreadRadioCount => _unreadRadioCount;

  @override
  void markRadioRead() {
    if (_unreadRadioCount != 0) {
      _unreadRadioCount = 0;
      notifyListeners();
    }
  }

  void _connect() {
    if (_disposed) return;
    _sub?.cancel();
    try {
      final uri = buildRoomWebSocketUri(workerBaseUrl, roomCode);
      _channel = WebSocketChannel.connect(uri);
      _connected = true;
      _send({
        'type': 'join',
        'playerId': playerId,
        'nickname': nickname,
        'role': initialRole.wire,
      });

      _sub = _channel!.stream.listen(
        (raw) {
          if (raw is! String) return;
          final msg = jsonDecode(raw) as Map<String, dynamic>;
          final type = msg['type'] as String?;
          if (type == 'room_state') {
            _lastEvent = msg['event'] as String?;
            _state = RoomState.fromJson(msg['data'] as Map<String, dynamic>);
            _errorMessage = null;
            notifyListeners();
          } else if (type == 'radio_message') {
            final radio =
                RadioMessage.fromJson(msg['data'] as Map<String, dynamic>);
            _radioMessages.add(radio);
            if (_radioMessages.length > 40) {
              _radioMessages.removeAt(0);
            }
            if (radio.senderId != playerId) {
              _unreadRadioCount++;
            }
            _lastEvent = 'radio_message';
            notifyListeners();
          } else if (type == 'error') {
            _errorMessage = msg['message'] as String? ?? 'Unknown error';
            notifyListeners();
          }
        },
        onError: (err) {
          _connected = false;
          _errorMessage = 'Connection error: $err';
          notifyListeners();
          _scheduleReconnect();
        },
        onDone: () {
          _connected = false;
          notifyListeners();
          _scheduleReconnect();
        },
      );
    } catch (e) {
      _connected = false;
      _errorMessage = 'Failed to connect: $e';
      notifyListeners();
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_disposed || _reconnectTimer?.isActive == true) return;
    _reconnectTimer = Timer(const Duration(seconds: 2), () {
      if (!_disposed && !_connected) {
        _connect();
      }
    });
  }

  void _send(Map<String, dynamic> payload) {
    if (!_connected) _connect();
    _channel?.sink.add(jsonEncode(payload));
  }

  @override
  Future<void> updateConfig(MatchConfig config) async {
    _send({'type': 'update_config', 'config': config.toJson()});
  }

  @override
  Future<void> setRole(String playerId, PlayerRole role) async {
    _send({
      'type': 'set_role',
      'targetPlayerId': playerId,
      'role': role.wire,
    });
  }

  @override
  Future<void> startMatch() async => _send({'type': 'start_match'});

  @override
  Future<void> sendLocation(
    double lat,
    double lng, {
    HealthDetails? health,
  }) async {
    _send({
      'type': 'location_update',
      'lat': lat,
      'lng': lng,
      if (health != null) 'health': health.toJson(),
    });
  }

  @override
  Future<void> tagSelf() async => _send({'type': 'tag_self'});

  @override
  Future<void> tagByCode(String code) async {
    _send({'type': 'tag_by_code', 'tagCode': code.trim()});
  }

  @override
  Future<void> sendRadioMessage({
    String? text,
    String? audioBase64,
    int? durationMs,
  }) async {
    _send({
      'type': 'radio_message',
      if (text != null && text.trim().isNotEmpty) 'text': text.trim(),
      if (audioBase64 != null) 'audioBase64': audioBase64,
      if (durationMs != null) 'durationMs': durationMs,
    });
  }

  @override
  Future<void> triggerDevReveal(String passcode) async {
    _send({'type': 'dev_reveal', 'passcode': passcode.trim()});
  }

  @override
  Future<void> useItem(TacticalItemType item) async {
    _send({'type': 'use_item', 'item': item.wire});
  }

  @override
  Future<void> endMatch() async => _send({'type': 'end_match'});

  @override
  Future<void> playAgain() async => _send({'type': 'play_again'});

  @override
  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _sub?.cancel();
    _channel?.sink.close();
    super.dispose();
  }
}

/// 100% local Solo Practice (vs Bots) engine that simulates the full
/// ShadowTag ruleset, shrinking zone, pings, OOB rule, and tactical items.
class SoloBotGameController extends GameSessionController {
  final String playerId;
  final String nickname;
  final math.Random _rng;
  int _botCount = 2;
  double _botStepMeters = 4.0;

  Timer? _tickTimer;
  MatchConfig _config = const MatchConfig(
    headStartSeconds: 15,
    pingIntervalSeconds: 20,
    zoneShrinkIntervalSeconds: 120,
    zoneShrinkAmountMeters: 0,
  );
  RoomPhase _phase = RoomPhase.lobby;
  PlayerRole _humanRole = PlayerRole.runner;
  bool _roleExplicitlySet = false;
  GeoPoint _humanPos = const GeoPoint(lat: 37.7749, lng: -122.4194);
  HealthDetails _humanHealth = const HealthDetails();
  bool _ghostCloakActive = false;
  String? _humanTagCode;
  Map<String, int> _itemsRemaining = {
    'ghost_cloak': 1,
    'decoy': 1,
    'pulse_scan': 1,
  };

  int? _startedAtMs;
  int? _headStartEndsAtMs;
  int? _roundEndsAtMs;
  int? _nextPingAtMs;
  int? _nextZoneShrinkAtMs;
  int? _oobSinceMs;
  bool _oobExposed = false;
  int? _devRevealUntilMs;
  double _currentZoneRadius = 500;
  String? _winner;
  String? _endedReason;
  int? _matchDurationSeconds;
  String? _lastEvent;

  final List<_BotAgent> _bots = [];
  final List<PingSnapshot> _pings = [];
  final List<RadioMessage> _radioMessages = [];
  int _unreadRadioCount = 0;
  late RoomState _cachedState;

  SoloBotGameController({
    required this.playerId,
    required this.nickname,
    int? seed,
  }) : _rng = math.Random(seed) {
    _rebuildState();
  }

  @override
  RoomState? get state => _cachedState;
  @override
  String? get errorMessage => null;
  @override
  String? get lastEvent => _lastEvent;
  @override
  bool get isConnected => true;
  @override
  bool get isSoloMode => true;
  @override
  List<RadioMessage> get radioMessages => List.unmodifiable(_radioMessages);
  @override
  int get unreadRadioCount => _unreadRadioCount;

  @override
  void markRadioRead() {
    if (_unreadRadioCount != 0) {
      _unreadRadioCount = 0;
      notifyListeners();
    }
  }

  @override
  Future<void> triggerDevReveal(String passcode) async {
    if (passcode.trim() != '0811') return;
    final now = DateTime.now().millisecondsSinceEpoch;
    _devRevealUntilMs = now + 10000;
    _rebuildState(now: now);
    notifyListeners();
  }

  @override
  Future<void> sendRadioMessage({
    String? text,
    String? audioBase64,
    int? durationMs,
  }) async {
    if (_humanRole != PlayerRole.hunter && _humanRole != PlayerRole.runner) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    _radioMessages.add(
      RadioMessage(
        id: '$playerId-$now',
        senderId: playerId,
        senderNickname: nickname,
        channel: _humanRole,
        text: text?.trim(),
        audioBase64: audioBase64,
        durationMs: durationMs,
        timestamp: now,
      ),
    );
    if (_radioMessages.length > 40) _radioMessages.removeAt(0);
    _lastEvent = 'radio_message';
    notifyListeners();
  }

  @override
  Future<void> updateConfig(MatchConfig config) async {
    if (_phase != RoomPhase.lobby) return;
    _config = config;
    _currentZoneRadius = config.initialZoneRadiusMeters;
    _humanPos = config.zoneCenter;
    _rebuildState();
    notifyListeners();
  }

  @override
  Future<void> setRole(String playerId, PlayerRole role) async {
    if (_phase != RoomPhase.lobby) return;
    if (playerId == this.playerId) {
      _humanRole = role == PlayerRole.spectator ? PlayerRole.runner : role;
      _roleExplicitlySet = true;
      _rebuildState();
      notifyListeners();
    }
  }

  @override
  Future<void> startMatch() async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _phase = RoomPhase.headStart;
    if (!_roleExplicitlySet) {
      _humanRole =
          _rng.nextInt(_botCount + 1) == 0 ? PlayerRole.hunter : PlayerRole.runner;
    }
    _startedAtMs = now;
    _headStartEndsAtMs = now + _config.headStartSeconds * 1000;
    final totalMs = math.max(
          _config.headStartSeconds + 60,
          _config.matchDurationLimitSeconds,
        ) *
        1000;
    _roundEndsAtMs = now + totalMs;
    _nextPingAtMs = null;
    _nextZoneShrinkAtMs = null;
    _currentZoneRadius = _config.initialZoneRadiusMeters;
    _oobSinceMs = null;
    _oobExposed = false;
    _devRevealUntilMs = null;
    _ghostCloakActive = false;
    _humanTagCode = _randomTagCode();
    _humanHealth = const HealthDetails();
    _winner = null;
    _endedReason = null;
    _matchDurationSeconds = null;
    _pings.clear();
    _itemsRemaining = {'ghost_cloak': 1, 'decoy': 1, 'pulse_scan': 1};

    _spawnBots();
    _lastEvent = 'match_started';
    _rebuildState(now: now);
    notifyListeners();

    _tickTimer?.cancel();
    _tickTimer = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  int get botCount => _botCount;
  double get botStepMeters => _botStepMeters;

  void setBotSettings({int? count, double? stepMeters}) {
    if (_phase != RoomPhase.lobby) return;
    if (count != null) _botCount = count.clamp(1, 5);
    if (stepMeters != null) _botStepMeters = stepMeters;
    notifyListeners();
  }

  /// Moves the human player locally in Solo Practice (useful for couch testing).
  Future<void> nudgeHuman(double northMeters, double eastMeters) async {
    final (nLat, nLng) = offsetLatLng(
      _humanPos.lat,
      _humanPos.lng,
      northMeters,
      eastMeters,
    );
    await sendLocation(nLat, nLng);
  }

  String _randomTagCode() {
    return (100000 + _rng.nextInt(900000)).toString();
  }

  void _spawnBots() {
    _bots.clear();
    final botRole =
        _humanRole == PlayerRole.runner ? PlayerRole.hunter : PlayerRole.runner;
    for (var i = 1; i <= _botCount; i++) {
      final angle = _rng.nextDouble() * 2 * math.pi;
      final dist = (_currentZoneRadius * 0.45) * (0.4 + _rng.nextDouble() * 0.5);
      final (lat, lng) = offsetLatLng(
        _config.zoneCenter.lat,
        _config.zoneCenter.lng,
        math.cos(angle) * dist,
        math.sin(angle) * dist,
      );
      _bots.add(
        _BotAgent(
          id: 'bot-$i',
          nickname: botRole == PlayerRole.hunter
              ? 'Bot Hunter $i'
              : 'Bot Runner $i',
          role: botRole,
          pos: GeoPoint(lat: lat, lng: lng),
          tagCode: _randomTagCode(),
        ),
      );
    }
  }

  /// Exposed for deterministic unit testing as well as the 1s timer.
  void tick([int? overrideNowMs]) {
    if (_phase != RoomPhase.headStart && _phase != RoomPhase.active) return;
    final now = overrideNowMs ?? DateTime.now().millisecondsSinceEpoch;
    _lastEvent = null;

    // 0. Full round timer expired -> Runners survive!
    if (_roundEndsAtMs != null && now >= _roundEndsAtMs!) {
      _finishMatch('runners', 'Time expired — Runners survived!', now);
      return;
    }

    if (_phase == RoomPhase.headStart &&
        _headStartEndsAtMs != null &&
        now >= _headStartEndsAtMs!) {
      _phase = RoomPhase.active;
      _nextPingAtMs = now + _config.pingIntervalSeconds * 1000;
      final activeMs =
          math.max(60000, (_roundEndsAtMs ?? now + 600000) - now);
      final reserveMs = math.min(300000, (activeMs * 0.15).floor());
      final shrinkWindowMs = math.max(30000, activeMs - reserveMs);
      _nextZoneShrinkAtMs = now + shrinkWindowMs;
      _lastEvent = 'hunt_started';
    }

    if (_phase == RoomPhase.active &&
        _nextPingAtMs != null &&
        now >= _nextPingAtMs!) {
      _emitPings(now, consumeCloak: true);
      _nextPingAtMs = now + _config.pingIntervalSeconds * 1000;
      _lastEvent = 'ping_drop';
    }

    // Continuous Safe Zone shrink over the full timer down to minZoneRadiusMeters
    if (
      _phase == RoomPhase.active &&
      _headStartEndsAtMs != null &&
      _nextZoneShrinkAtMs != null
    ) {
      final totalMs = math.max(1000, _nextZoneShrinkAtMs! - _headStartEndsAtMs!);
      final elapsedMs = (now - _headStartEndsAtMs!).clamp(0, totalMs);
      final fraction = elapsedMs / totalMs;
      final startR = _config.initialZoneRadiusMeters;
      final minR = _config.minZoneRadiusMeters;
      _currentZoneRadius = startR - (startR - minR) * fraction;

      if (now >= _nextZoneShrinkAtMs!) {
        _currentZoneRadius = minR;
        _nextZoneShrinkAtMs = null;
        if (_config.mode == GameMode.curfew) {
          final shiftMeters = math.min(80.0, _currentZoneRadius * 0.25);
          final angle = _rng.nextDouble() * 2 * math.pi;
          final (nLat, nLng) = offsetLatLng(
            _config.zoneCenter.lat,
            _config.zoneCenter.lng,
            math.cos(angle) * shiftMeters,
            math.sin(angle) * shiftMeters,
          );
          _config = _config.copyWith(zoneCenter: GeoPoint(lat: nLat, lng: nLng));
        }
        _lastEvent ??= 'zone_shrink';
      }
    }

    // Check human out-of-bounds 30s rule
    if (_humanRole == PlayerRole.runner) {
      final dist = haversineMeters(
        _humanPos.lat,
        _humanPos.lng,
        _config.zoneCenter.lat,
        _config.zoneCenter.lng,
      );
      if (dist > _currentZoneRadius) {
        _oobSinceMs ??= now;
        if (!_oobExposed && now - _oobSinceMs! >= 30000) {
          _oobExposed = true;
          _lastEvent ??= 'oob_exposed';
        }
      } else {
        _oobSinceMs = null;
        _oobExposed = false;
      }
    }

    // Move bots
    if (_phase == RoomPhase.active) {
      _stepBots(now);
    }

    _rebuildState(now: now);
    notifyListeners();
  }

  void _stepBots(int now) {
    for (final bot in _bots) {
      if (bot.role == PlayerRole.hunter) {
        // Move toward latest ping or exposed human runner
        double? targetLat;
        double? targetLng;
        if (_oobExposed && _humanRole == PlayerRole.runner) {
          targetLat = _humanPos.lat;
          targetLng = _humanPos.lng;
        } else if (_pings.isNotEmpty) {
          targetLat = _pings.last.lat;
          targetLng = _pings.last.lng;
        }
        if (targetLat != null && targetLng != null) {
          final d = haversineMeters(bot.pos.lat, bot.pos.lng, targetLat, targetLng);
          if (d > 2) {
            final step = math.min(_botStepMeters, d);
            final ratio = step / d;
            bot.pos = GeoPoint(
              lat: bot.pos.lat + (targetLat - bot.pos.lat) * ratio,
              lng: bot.pos.lng + (targetLng - bot.pos.lng) * ratio,
              updatedAt: now,
            );
            bot.distanceMeters += step;
          }
        }
      } else if (bot.role == PlayerRole.runner) {
        // Wander inside the zone
        final angle = _rng.nextDouble() * 2 * math.pi;
        final (nLat, nLng) = offsetLatLng(
          bot.pos.lat,
          bot.pos.lng,
          math.cos(angle) * 3.0,
          math.sin(angle) * 3.0,
        );
        final distFromCenter = haversineMeters(
          nLat,
          nLng,
          _config.zoneCenter.lat,
          _config.zoneCenter.lng,
        );
        if (distFromCenter <= _currentZoneRadius * 0.9) {
          bot.pos = GeoPoint(lat: nLat, lng: nLng, updatedAt: now);
          bot.distanceMeters += 3.0;
        } else {
          // Nudge back toward center
          bot.pos = GeoPoint(
            lat: bot.pos.lat + (_config.zoneCenter.lat - bot.pos.lat) * 0.1,
            lng: bot.pos.lng + (_config.zoneCenter.lng - bot.pos.lng) * 0.1,
            updatedAt: now,
          );
          bot.distanceMeters += 2.0;
        }
      }
      bot.health = HealthDetails(
        distanceMeters: bot.distanceMeters,
        calories: (bot.distanceMeters / 1000.0) * 65.0,
        paceKmh: bot.role == PlayerRole.hunter ? _botStepMeters * 3.6 : 10.8,
        staminaPercent:
            (100 - (bot.distanceMeters / 25).round()).clamp(20, 100),
      );
    }
  }

  void _emitPings(int now, {required bool consumeCloak}) {
    if (_humanRole == PlayerRole.runner) {
      if (_ghostCloakActive) {
        if (consumeCloak) _ghostCloakActive = false;
      } else {
        _pings.add(
          PingSnapshot(
            id: '$playerId-$now',
            playerId: playerId,
            nickname: nickname,
            lat: _humanPos.lat,
            lng: _humanPos.lng,
            timestamp: now,
            ageSeconds: 0,
          ),
        );
      }
    }

    for (final bot in _bots) {
      if (bot.role == PlayerRole.runner) {
        _pings.add(
          PingSnapshot(
            id: '${bot.id}-$now',
            playerId: bot.id,
            nickname: bot.nickname,
            lat: bot.pos.lat,
            lng: bot.pos.lng,
            timestamp: now,
            ageSeconds: 0,
          ),
        );
      }
    }

    if (_pings.length > 30) {
      _pings.removeRange(0, _pings.length - 30);
    }
  }

  @override
  Future<void> sendLocation(
    double lat,
    double lng, {
    HealthDetails? health,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    _humanPos = GeoPoint(lat: lat, lng: lng, updatedAt: now);
    if (health != null) _humanHealth = health;
    _rebuildState(now: now);
    notifyListeners();
  }

  @override
  Future<void> tagSelf() async {
    if (_phase != RoomPhase.headStart && _phase != RoomPhase.active) return;
    if (_humanRole != PlayerRole.runner) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    _humanRole =
        _config.mode == GameMode.outbreak ? PlayerRole.hunter : PlayerRole.spectator;
    _oobSinceMs = null;
    _oobExposed = false;
    _devRevealUntilMs = null;
    _ghostCloakActive = false;
    _humanHealth = const HealthDetails();

    final anyRunnersLeft = _bots.any((b) => b.role == PlayerRole.runner);
    if (!anyRunnersLeft) {
      _finishMatch('hunters', 'All runners have been tagged!', now);
      return;
    }

    _lastEvent = 'player_tagged';
    _rebuildState(now: now);
    notifyListeners();
  }

  @override
  Future<void> tagByCode(String code) async {
    if (_phase != RoomPhase.headStart && _phase != RoomPhase.active) return;
    if (_humanRole != PlayerRole.hunter) return;

    final cleaned = code.trim();
    if (cleaned.isEmpty) return;

    final idx = _bots.indexWhere(
      (b) => b.role == PlayerRole.runner && b.tagCode == cleaned,
    );
    if (idx < 0) {
      _lastEvent = 'tag_code_invalid';
      notifyListeners();
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final target = _bots[idx];
    target.role = _config.mode == GameMode.outbreak
        ? PlayerRole.hunter
        : PlayerRole.spectator;

    final anyRunnersLeft = _bots.any((b) => b.role == PlayerRole.runner);
    if (!anyRunnersLeft) {
      _finishMatch('hunters', 'All runners have been tagged!', now);
      return;
    }

    _lastEvent = 'player_tagged';
    _rebuildState(now: now);
    notifyListeners();
  }

  @override
  Future<void> useItem(TacticalItemType item) async {
    if (!_config.itemsEnabled) return;
    if (_phase != RoomPhase.active && _phase != RoomPhase.headStart) return;
    final remaining = _itemsRemaining[item.wire] ?? 0;
    if (remaining <= 0) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (item == TacticalItemType.ghostCloak && _humanRole == PlayerRole.runner) {
      _itemsRemaining[item.wire] = remaining - 1;
      _ghostCloakActive = true;
      _lastEvent = 'item_used';
    } else if (item == TacticalItemType.decoy && _humanRole == PlayerRole.runner) {
      _itemsRemaining[item.wire] = remaining - 1;
      _pings.add(
        PingSnapshot(
          id: 'decoy-$now',
          playerId: playerId,
          nickname: nickname,
          lat: _humanPos.lat,
          lng: _humanPos.lng,
          timestamp: now,
          ageSeconds: 0,
        ),
      );
      _lastEvent = 'ping_drop';
    } else if (item == TacticalItemType.pulseScan &&
        _humanRole == PlayerRole.hunter) {
      _itemsRemaining[item.wire] = remaining - 1;
      _emitPings(now, consumeCloak: false);
      _lastEvent = 'ping_drop';
    }

    _rebuildState(now: now);
    notifyListeners();
  }

  @override
  Future<void> endMatch() async {
    _finishMatch(
      'runners',
      'Solo practice ended.',
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  void _finishMatch(String winner, String reason, int now) {
    _tickTimer?.cancel();
    _phase = RoomPhase.ended;
    _winner = winner;
    _endedReason = reason;
    _matchDurationSeconds =
        _startedAtMs != null ? math.max(0, (now - _startedAtMs!) ~/ 1000) : 0;
    _lastEvent = 'match_ended';
    _rebuildState(now: now);
    notifyListeners();
  }

  @override
  Future<void> playAgain() async {
    _tickTimer?.cancel();
    _phase = RoomPhase.lobby;
    _humanRole = PlayerRole.runner;
    _roleExplicitlySet = false;
    _currentZoneRadius = _config.initialZoneRadiusMeters;
    _pings.clear();
    _bots.clear();
    _winner = null;
    _endedReason = null;
    _matchDurationSeconds = null;
    _startedAtMs = null;
    _headStartEndsAtMs = null;
    _roundEndsAtMs = null;
    _nextPingAtMs = null;
    _nextZoneShrinkAtMs = null;
    _oobSinceMs = null;
    _oobExposed = false;
    _devRevealUntilMs = null;
    _ghostCloakActive = false;
    _humanTagCode = null;
    _humanHealth = const HealthDetails();
    _itemsRemaining = {'ghost_cloak': 1, 'decoy': 1, 'pulse_scan': 1};
    _lastEvent = null;
    _rebuildState();
    notifyListeners();
  }

  void _rebuildState({int? now}) {
    final ts = now ?? DateTime.now().millisecondsSinceEpoch;
    final selfView = PlayerView(
      id: playerId,
      nickname: nickname,
      role: _humanRole,
      isHost: true,
      lastPosition: _humanPos,
      isOutOfBoundsExposed: _oobExposed,
      ghostCloakActive: _ghostCloakActive,
      tagCode: _humanRole == PlayerRole.runner ? _humanTagCode : null,
      healthDetails: _humanHealth,
      itemsRemaining: Map.unmodifiable(_itemsRemaining),
    );

    final players = <PlayerView>[
      selfView,
      ..._bots.map((bot) {
        final devReveal = _devRevealUntilMs != null && ts < _devRevealUntilMs!;
        // Mirror server-side stealth rules locally (+ Mr. X mode!)
        final canSeePos = devReveal ||
            _humanRole == PlayerRole.spectator ||
            bot.role == _humanRole ||
            (_humanRole == PlayerRole.runner && _config.mode == GameMode.mrx);
        return PlayerView(
          id: bot.id,
          nickname: bot.nickname,
          role: bot.role,
          isHost: false,
          lastPosition: canSeePos ? bot.pos : null,
          healthDetails: bot.health,
        );
      }),
    ];

    final refreshedPings = _pings
        .map(
          (p) => PingSnapshot(
            id: p.id,
            playerId: p.playerId,
            nickname: p.nickname,
            lat: p.lat,
            lng: p.lng,
            timestamp: p.timestamp,
            ageSeconds: math.max(0, (ts - p.timestamp) ~/ 1000),
          ),
        )
        .toList();

    _cachedState = RoomState(
      roomCode: 'SOLO00',
      phase: _phase,
      config: _config,
      startedAt: _startedAtMs,
      headStartEndsAt: _headStartEndsAtMs,
      roundEndsAt: _roundEndsAtMs,
      nextPingAt: _nextPingAtMs,
      nextZoneShrinkAt: _nextZoneShrinkAtMs,
      currentZoneRadiusMeters: _currentZoneRadius,
      self: selfView,
      players: players,
      pings: refreshedPings,
      winner: _winner,
      endedReason: _endedReason,
      matchDurationSeconds: _matchDurationSeconds,
    );
  }

  @override
  void dispose() {
    _tickTimer?.cancel();
    super.dispose();
  }
}

class _BotAgent {
  final String id;
  final String nickname;
  PlayerRole role;
  GeoPoint pos;
  final String tagCode;
  double distanceMeters = 0;
  HealthDetails health = const HealthDetails();

  _BotAgent({
    required this.id,
    required this.nickname,
    required this.role,
    required this.pos,
    required this.tagCode,
  });
}
