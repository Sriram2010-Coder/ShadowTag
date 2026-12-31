import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';
import '../models/game_models.dart';
import 'rust_core.dart';

abstract class GameSessionController extends ChangeNotifier {
  RoomState? get state;
  String? get errorMessage;
  String? get lastEvent;
  int get lastEventSeq;
  bool get isConnected;
  int? get lastLatencyMs;
  bool get isLowNetwork;
  void pingNow();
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
  Future<void> claimTag({String? targetRunnerId, bool bleVerified = false});
  Future<void> respondTagClaim({required String claimId, required String action});
  Future<void> resolveTagClaim({required String claimId, required String decision});
  Future<void> hostForceTag(String targetRunnerId);
  Future<void> useItem(TacticalItemType item);
  Future<void> endMatch();
  Future<void> playAgain();
}

/// Low-network resilient WebSocket controller for the ShadowTag Worker.
///
/// Features:
/// - Awaits `channel.ready` before flushing queued actions (no silent drops or uncaught errors)
/// - Outbound action queue with automatic flush on reconnect (protects critical actions)
/// - Coalesces `location_update` & `update_config` while offline (sends latest only)
/// - Validates finite GPS/health payloads (prevents `NaN` reconnect loops)
/// - Lightweight 4s heartbeat (`ping`/`pong`) + dead-socket detection (28s)
/// - Exponential backoff reconnect (1s..8s + jitter)
/// - Live RTT latency tracking (`isLowNetwork` when RTT >= 900ms)
class WorkerGameController extends GameSessionController {
  static const int _maxQueueSize = 25;
  static const Duration _heartbeatInterval = Duration(seconds: 10);
  static const Duration _staleTimeout = Duration(seconds: 32);

  final String workerBaseUrl;
  final String roomCode;
  final String playerId;
  final String nickname;
  final PlayerRole initialRole;

  WebSocketChannel? _channel;
  StreamSubscription<dynamic>? _sub;
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  bool _disposed = false;
  bool _connected = false;
  bool _connecting = false;
  int _connGen = 0;
  int _reconnectAttempt = 0;
  int _lastRxMs = 0;
  int? _lastLatencyMs;
  double? _lastSentLat;
  double? _lastSentLng;
  int _lastSentLocMs = 0;
  final Random _rng = Random();

  final List<Map<String, dynamic>> _pendingQueue = [];

  RoomState? _state;
  RoomPhase? _lastPhase;
  String? _errorMessage;
  String? _lastEvent;
  int _lastEventSeq = 0;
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
  int get lastEventSeq => _lastEventSeq;
  @override
  bool get isConnected => _connected;
  @override
  int? get lastLatencyMs => _lastLatencyMs;
  @override
  bool get isLowNetwork => _lastLatencyMs != null && _lastLatencyMs! >= 900;
  @override
  List<RadioMessage> get radioMessages => List.unmodifiable(_radioMessages);
  @override
  int get unreadRadioCount => _unreadRadioCount;

  @override
  void markRadioRead() {
    if (_disposed) return;
    if (_unreadRadioCount != 0) {
      _unreadRadioCount = 0;
      notifyListeners();
    }
  }

  static bool _isEphemeral(Map<String, dynamic> m) {
    final t = m['type'] as String?;
    return t == 'location_update' || t == 'update_config' || t == 'ping';
  }

  /// Coalesces replaceable payloads (`location_update`, `update_config`) and
  /// prefers evicting ephemeral payloads before critical actions.
  @visibleForTesting
  static void enqueueCoalesced(
    List<Map<String, dynamic>> queue,
    Map<String, dynamic> payload, {
    int maxSize = _maxQueueSize,
  }) {
    final type = payload['type'] as String?;
    if (type == 'location_update' || type == 'update_config') {
      queue.removeWhere((m) => m['type'] == type);
    }
    queue.add(payload);
    while (queue.length > maxSize) {
      final ephemeralIdx = queue.indexWhere(_isEphemeral);
      queue.removeAt(ephemeralIdx >= 0 ? ephemeralIdx : 0);
    }
  }

  void _safeCloseChannel(WebSocketChannel? ch) {
    if (ch == null) return;
    try {
      unawaited(ch.sink.close().catchError((_) {}));
    } catch (_) {}
  }

  Future<void> _connect() async {
    if (_disposed || _connecting) return;
    _connecting = true;
    _reconnectTimer?.cancel();
    _heartbeatTimer?.cancel();
    await _sub?.cancel();
    _sub = null;
    _safeCloseChannel(_channel);
    _channel = null;
    if (_disposed) {
      _connecting = false;
      return;
    }

    final gen = ++_connGen;
    try {
      final uri = buildRoomWebSocketUri(workerBaseUrl, roomCode);
      final channel = WebSocketChannel.connect(uri);
      _channel = channel;

      // Await handshake completion with a timeout so weak/half-open mobile
      // connections don't hang indefinitely while _connecting stays true.
      await channel.ready.timeout(const Duration(seconds: 10));

      if (_disposed || gen != _connGen) {
        _safeCloseChannel(channel);
        _connecting = false;
        return;
      }

      _connecting = false;
      _connected = true;
      _reconnectAttempt = 0;
      _lastRxMs = DateTime.now().millisecondsSinceEpoch;
      notifyListeners();

      // Re-join preserving current role if known (never downgrade on brief blip).
      _writeRaw({
        'type': 'join',
        'playerId': playerId,
        'nickname': nickname,
        'role': _state?.self.role.wire ?? initialRole.wire,
      });
      _flushQueue();
      pingNow();
      _startHeartbeat();

      _sub = channel.stream.listen(
        (raw) {
          if (_disposed || gen != _connGen) return;
          _lastRxMs = DateTime.now().millisecondsSinceEpoch;
          _reconnectAttempt = 0;
          if (!_connected) {
            _connected = true;
            _writeRaw({
              'type': 'join',
              'playerId': playerId,
              'nickname': nickname,
              'role': _state?.self.role.wire ?? initialRole.wire,
            });
            _flushQueue();
            _startHeartbeat();
          }
          if (raw is! String) return;

          Map<String, dynamic> msg;
          try {
            final decoded = jsonDecode(raw);
            if (decoded is! Map<String, dynamic>) return;
            msg = decoded;
          } catch (_) {
            return;
          }

          final type = msg['type'] as String?;

          if (type == 'pong') {
            final ts = (msg['ts'] as num?)?.toInt();
            if (ts != null) {
              final rtt = (_lastRxMs - ts).clamp(1, 30000);
              final prev = _lastLatencyMs;
              _lastLatencyMs = rtt;
              if (prev == null ||
                  (rtt - prev).abs() >= 5 ||
                  (prev < 150) != (rtt < 150) ||
                  (prev < 450) != (rtt < 450) ||
                  (prev < 900) != (rtt < 900)) {
                notifyListeners();
              }
            }
            return;
          }

          if (type == 'room_state') {
            final data = msg['data'];
            if (data is! Map<String, dynamic>) return;
            try {
              final nextState = RoomState.fromJson(data);
              final ev = msg['event'] as String?;
              if (ev != null) {
                _lastEvent = ev;
                _lastEventSeq++;
              } else {
                _lastEvent = null;
              }
              if (_lastPhase != null &&
                  _lastPhase != RoomPhase.lobby &&
                  nextState.phase == RoomPhase.lobby) {
                _radioMessages.clear();
                _unreadRadioCount = 0;
              }
              _lastPhase = nextState.phase;
              _state = nextState;
              _errorMessage = null;
              notifyListeners();
            } catch (_) {
              // Ignore malformed state frame without killing the socket.
            }
          } else if (type == 'radio_message') {
            final data = msg['data'];
            if (data is! Map<String, dynamic>) return;
            try {
              final radio = RadioMessage.fromJson(data);
              _radioMessages.add(radio);
              if (_radioMessages.length > 40) {
                _radioMessages.removeAt(0);
              }
              if (radio.senderId != playerId) {
                _unreadRadioCount++;
              }
              _lastEvent = 'radio_message';
              _lastEventSeq++;
              notifyListeners();
            } catch (_) {
              // Ignore malformed radio payload.
            }
          } else if (type == 'error') {
            _errorMessage = msg['message'] as String? ?? 'Unknown error';
            notifyListeners();
          }
        },
        onError: (err) {
          if (_disposed || gen != _connGen) return;
          _markDisconnected('Connection error: $err');
        },
        onDone: () {
          if (_disposed || gen != _connGen) return;
          _markDisconnected(null);
        },
      );
    } catch (e) {
      _connecting = false;
      if (_disposed || gen != _connGen) return;
      _markDisconnected('Failed to connect: $e');
    }
  }

  @override
  void pingNow() {
    if (_disposed || !_connected) return;
    _writeRaw({'type': 'ping', 'ts': DateTime.now().millisecondsSinceEpoch});
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(_heartbeatInterval, (_) {
      if (_disposed) return;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (_connected && now - _lastRxMs > _staleTimeout.inMilliseconds) {
        // Socket went silent (half-open mobile data drop); force clean reconnect.
        final sub = _sub;
        _sub = null;
        if (sub != null) unawaited(sub.cancel());
        final ch = _channel;
        _channel = null;
        _markDisconnected(null);
        _safeCloseChannel(ch);
        return;
      }
      if (_connected) {
        _writeRaw({'type': 'ping', 'ts': now});
      }
    });
  }

  void _markDisconnected(String? error) {
    if (_disposed) return;
    final changed = _connected || (error != null && _errorMessage != error);
    _connected = false;
    _heartbeatTimer?.cancel();
    if (error != null) _errorMessage = error;
    if (changed) notifyListeners();
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed || _connecting || _reconnectTimer?.isActive == true) return;
    // Exponential backoff: 1s, 2s, 4s, 6s, 8s (+ up to 500ms jitter)
    final baseSec = _reconnectAttempt == 0
        ? 1
        : (_reconnectAttempt == 1
            ? 2
            : (_reconnectAttempt == 2
                ? 4
                : (_reconnectAttempt == 3 ? 6 : 8)));
    final jitterMs = _rng.nextInt(500);
    _reconnectAttempt = (_reconnectAttempt + 1).clamp(0, 6);
    _reconnectTimer = Timer(
      Duration(seconds: baseSec, milliseconds: jitterMs),
      () {
        if (!_disposed && !_connected && !_connecting) {
          _connect();
        }
      },
    );
  }

  bool _writeRaw(Map<String, dynamic> payload) {
    final ch = _channel;
    if (ch == null || !_connected) return false;
    final String encoded;
    try {
      encoded = jsonEncode(payload);
    } on JsonUnsupportedObjectError {
      // Never poison-loop on non-finite doubles (NaN/Infinity).
      return true;
    } catch (_) {
      return true;
    }
    try {
      ch.sink.add(encoded);
      return true;
    } catch (_) {
      _markDisconnected(null);
      return false;
    }
  }

  void _flushQueue() {
    if (_pendingQueue.isEmpty || !_connected) return;
    final toSend = List<Map<String, dynamic>>.from(_pendingQueue);
    _pendingQueue.clear();
    for (final item in toSend) {
      if (!_writeRaw(item)) {
        enqueueCoalesced(_pendingQueue, item);
      }
    }
  }

  void _send(Map<String, dynamic> payload) {
    if (_disposed) return;
    if (!_connected) {
      enqueueCoalesced(_pendingQueue, payload);
      _scheduleReconnect();
      return;
    }
    if (!_writeRaw(payload)) {
      enqueueCoalesced(_pendingQueue, payload);
    }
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
    if (!lat.isFinite || !lng.isFinite) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final dtSec = _lastSentLocMs > 0 ? (nowMs - _lastSentLocMs) / 1000.0 : 0.0;
    final filtered = RustCore.filterGps(
      prevLat: _lastSentLat,
      prevLng: _lastSentLng,
      dtSeconds: dtSec,
      nextLat: lat,
      nextLng: lng,
    );
    if (!filtered.accepted) return;
    _lastSentLat = filtered.lat;
    _lastSentLng = filtered.lng;
    _lastSentLocMs = nowMs;

    final safeHealth = health == null
        ? null
        : HealthDetails(
            distanceMeters:
                health.distanceMeters.isFinite ? health.distanceMeters : 0,
            calories: health.calories.isFinite ? health.calories : 0,
            paceKmh: health.paceKmh.isFinite ? health.paceKmh : 0,
            staminaPercent: health.staminaPercent.clamp(0, 100),
          );
    _send({
      'type': 'location_update',
      'lat': filtered.lat,
      'lng': filtered.lng,
      if (safeHealth != null) 'health': safeHealth.toJson(),
    });
  }

  @override
  Future<void> tagSelf() async => _send({'type': 'tag_self'});

  @override
  Future<void> tagByCode(String code) async {
    _send({'type': 'tag_by_code', 'tagCode': code.trim()});
  }

  @override
  Future<void> claimTag({
    String? targetRunnerId,
    bool bleVerified = false,
  }) async {
    _send({
      'type': 'claim_tag',
      if (targetRunnerId != null) 'targetRunnerId': targetRunnerId,
      'bleVerified': bleVerified,
    });
  }

  @override
  Future<void> respondTagClaim({
    required String claimId,
    required String action,
  }) async {
    _send({
      'type': 'respond_tag_claim',
      'claimId': claimId,
      'action': action,
    });
  }

  @override
  Future<void> resolveTagClaim({
    required String claimId,
    required String decision,
  }) async {
    _send({
      'type': 'resolve_tag_claim',
      'claimId': claimId,
      'decision': decision,
    });
  }

  @override
  Future<void> hostForceTag(String targetRunnerId) async {
    _send({
      'type': 'host_force_tag',
      'targetRunnerId': targetRunnerId,
    });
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
    if (_disposed) return;
    _disposed = true;
    _connGen++;
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    final sub = _sub;
    _sub = null;
    if (sub != null) unawaited(sub.cancel());
    final ch = _channel;
    _channel = null;
    _safeCloseChannel(ch);
    super.dispose();
  }
}
