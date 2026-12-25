import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../config.dart';
import '../models/game_models.dart';

abstract class GameSessionController extends ChangeNotifier {
  RoomState? get state;
  String? get errorMessage;
  String? get lastEvent;
  bool get isConnected;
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
  final bool isOfflineLan;
  final String? lanEndpointLabel;
  final String? lanJoinUri;
  final VoidCallback? onDispose;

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
    this.isOfflineLan = false,
    this.lanEndpointLabel,
    this.lanJoinUri,
    this.onDispose,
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
    onDispose?.call();
    super.dispose();
  }
}
