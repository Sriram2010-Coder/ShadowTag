import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'geo_math.dart';

const int defaultLanPort = 8787;
const int lanDiscoveryPort = 8788;
const int _oobGraceMs = 30000;
const int _maxStoredPings = 30;

/// Metadata broadcast by an offline LAN host so nearby players can join in 1 tap.
class DiscoveredLanGame {
  final String roomCode;
  final String hostName;
  final String hostIp;
  final int port;
  final int playerCount;
  final String mode;
  final bool isRandomMode;
  final DateTime lastSeen;

  const DiscoveredLanGame({
    required this.roomCode,
    required this.hostName,
    required this.hostIp,
    required this.port,
    required this.playerCount,
    required this.mode,
    required this.isRandomMode,
    required this.lastSeen,
  });

  String get wsBaseUrl => 'ws://$hostIp:$port';
  String get endpointLabel => '$hostIp:$port';
  String get joinUri =>
      'shadowtag://lan?ip=$hostIp&port=$port&code=${roomCode.toUpperCase()}';

  /// Parses `shadowtag://lan?ip=192.168.43.1&port=8787&code=123456`.
  static ({String ip, int port, String code})? parseJoinUri(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'shadowtag' || uri.host != 'lan') {
      return null;
    }
    final ip = uri.queryParameters['ip']?.trim() ?? '';
    final port = int.tryParse(uri.queryParameters['port'] ?? '') ??
        defaultLanPort;
    final code = (uri.queryParameters['code'] ?? '').trim().toUpperCase();
    if (ip.isEmpty || !RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)) {
      return null;
    }
    return (ip: ip, port: port, code: code);
  }
}

/// Listens on UDP [lanDiscoveryPort] for nearby offline ShadowTag LAN lobbies.
class LocalGameDiscovery extends ChangeNotifier {
  RawDatagramSocket? _socket;
  Timer? _pruneTimer;
  final Map<String, DiscoveredLanGame> _games = {};
  bool _disposed = false;

  List<DiscoveredLanGame> get games =>
      _games.values.toList()..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));

  Future<void> start() async {
    if (_disposed || _socket != null) return;
    try {
      final sock = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        lanDiscoveryPort,
        reuseAddress: true,
        reusePort: false,
      );
      sock.broadcastEnabled = true;
      _socket = sock;
      sock.listen((event) {
        if (event != RawSocketEvent.read) return;
        final dg = sock.receive();
        if (dg == null) return;
        try {
          final json = jsonDecode(utf8.decode(dg.data));
          if (json is! Map<String, dynamic> || json['app'] != 'shadowtag') {
            return;
          }
          final code = (json['roomCode'] as String? ?? '').toUpperCase();
          if (!RegExp(r'^[A-Z0-9]{6}$').hasMatch(code)) return;
          final reportedIp = (json['hostIp'] as String?)?.trim();
          final hostIp = (reportedIp != null &&
                  reportedIp.isNotEmpty &&
                  reportedIp != '127.0.0.1')
              ? reportedIp
              : dg.address.address;
          final port = (json['port'] as num?)?.toInt() ?? defaultLanPort;
          final key = '$hostIp:$port:$code';
          _games[key] = DiscoveredLanGame(
            roomCode: code,
            hostName: (json['hostName'] as String?)?.trim().isNotEmpty == true
                ? (json['hostName'] as String).trim()
                : 'Host',
            hostIp: hostIp,
            port: port,
            playerCount: (json['players'] as num?)?.toInt() ?? 1,
            mode: json['mode'] as String? ?? 'classic',
            isRandomMode: json['isRandomMode'] as bool? ?? false,
            lastSeen: DateTime.now(),
          );
          if (!_disposed) notifyListeners();
        } catch (_) {
          // Ignore malformed LAN packets.
        }
      });

      _pruneTimer = Timer.periodic(const Duration(seconds: 2), (_) {
        if (_disposed) return;
        final cutoff = DateTime.now().subtract(const Duration(seconds: 6));
        final before = _games.length;
        _games.removeWhere((_, g) => g.lastSeen.isBefore(cutoff));
        if (_games.length != before) notifyListeners();
      });
    } catch (_) {
      // Discovery socket unavailable (e.g., port busy or restricted); QR/IP still works.
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _pruneTimer?.cancel();
    _socket?.close();
    _socket = null;
    super.dispose();
  }
}

/// Embedded pure-Dart multiplayer game server for 100% offline Wi-Fi / Hotspot play.
///
/// Mirrors the authoritative Cloudflare Worker `GameRoom` rules:
/// - Multiplayer only (minimum 3 real players, zero bots)
/// - 1 Hunter per 5 players (`ceil(n / 5)`), randomly assigned at start
/// - Full server-side stealth filtering (Runners never see Hunters except Mr. X)
/// - Circle & freehand polygon shrinking safe zone, pings, OOB 30s exposure
/// - Tactical items, QR/6-digit Tag codes, team Walkie-Talkie, Dev Reveal `0811`
class LocalGameServer {
  final String roomCode;
  final String hostName;
  final Random _rng = Random.secure();

  HttpServer? _httpServer;
  RawDatagramSocket? _beaconSocket;
  Timer? _beaconTimer;
  Timer? _tickTimer;
  bool _disposed = false;

  String _hostIp = '127.0.0.1';
  int _port = defaultLanPort;
  String? _broadcastIp;

  final List<_ConnectedClient> _clients = [];
  final _LocalRoomState _state;

  LocalGameServer._({
    required this.roomCode,
    required this.hostName,
  }) : _state = _LocalRoomState(roomCode: roomCode.toUpperCase());

  String get hostIp => _hostIp;
  int get port => _port;
  String get wsBaseUrl => 'ws://$_hostIp:$_port';
  String get endpointLabel => '$_hostIp:$_port';
  String get joinUri =>
      'shadowtag://lan?ip=$_hostIp&port=$_port&code=${roomCode.toUpperCase()}';

  /// Starts an offline LAN multiplayer room server on the device's local network.
  static Future<LocalGameServer> start({
    required String roomCode,
    required String hostName,
    String bindAddress = '0.0.0.0',
    int preferredPort = defaultLanPort,
    bool enableBeacon = true,
  }) async {
    final server = LocalGameServer._(
      roomCode: roomCode.toUpperCase(),
      hostName: hostName,
    );

    final addr = InternetAddress(bindAddress);
    try {
      server._httpServer = await HttpServer.bind(
        addr,
        preferredPort,
        shared: true,
      );
    } catch (_) {
      server._httpServer = await HttpServer.bind(addr, 0);
    }
    server._port = server._httpServer!.port;

    final netInfo = await _detectLocalIpv4();
    server._hostIp = bindAddress == '127.0.0.1' ? '127.0.0.1' : netInfo.ip;
    server._broadcastIp = netInfo.broadcastIp;

    server._httpServer!.listen(server._handleHttpRequest);
    server._tickTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => server._onTick(),
    );

    if (enableBeacon) {
      await server._startBeacon();
    }

    return server;
  }

  /// Finds the best local IPv4 address for Wi-Fi / mobile hotspot play.
  static Future<({String ip, String? broadcastIp})> _detectLocalIpv4() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      final candidates = <(int score, String ip)>[];
      for (final iface in interfaces) {
        final name = iface.name.toLowerCase();
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (addr.isLoopback || ip.startsWith('169.254.')) continue;
          var score = 0;
          if (name.contains('ap') || name.contains('swlan')) {
            score += 40;
          } else if (name.contains('wlan') || name.contains('wifi') || name.startsWith('en')) {
            score += 30;
          } else if (name.contains('eth')) {
            score += 20;
          }
          if (ip.startsWith('192.168.43.') || ip.startsWith('192.168.137.')) {
            score += 50; // Android / Windows hotspot subnet
          } else if (ip.startsWith('192.168.')) {
            score += 25;
          } else if (ip.startsWith('10.')) {
            score += 15;
          } else if (ip.startsWith('172.')) {
            score += 10;
          }
          candidates.add((score, ip));
        }
      }
      if (candidates.isNotEmpty) {
        candidates.sort((a, b) => b.$1.compareTo(a.$1));
        final best = candidates.first.$2;
        final parts = best.split('.');
        final bcast = parts.length == 4
            ? '${parts[0]}.${parts[1]}.${parts[2]}.255'
            : null;
        return (ip: best, broadcastIp: bcast);
      }
    } catch (_) {
      // Fallback below.
    }
    return (ip: '127.0.0.1', broadcastIp: null);
  }

  Future<void> _startBeacon() async {
    try {
      final sock = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      sock.broadcastEnabled = true;
      _beaconSocket = sock;
      _sendBeacon();
      _beaconTimer = Timer.periodic(
        const Duration(milliseconds: 1500),
        (_) => _sendBeacon(),
      );
    } catch (_) {
      // Broadcast unavailable; QR code and manual IP still work.
    }
  }

  void _sendBeacon() {
    if (_disposed || _beaconSocket == null || _state.phase != 'lobby') return;
    final data = utf8.encode(jsonEncode({
      'app': 'shadowtag',
      'roomCode': _state.roomCode,
      'hostName': hostName,
      'hostIp': _hostIp,
      'port': _port,
      'players': _state.players.length,
      'mode': _state.config['mode'] ?? 'classic',
      'isRandomMode': _state.config['isRandomMode'] ?? false,
    }));
    try {
      _beaconSocket!.send(
        data,
        InternetAddress('255.255.255.255'),
        lanDiscoveryPort,
      );
    } catch (_) {}
    final bcast = _broadcastIp;
    if (bcast != null) {
      try {
        _beaconSocket!.send(data, InternetAddress(bcast), lanDiscoveryPort);
      } catch (_) {}
    }
  }

  Future<void> _handleHttpRequest(HttpRequest req) async {
    final path = req.uri.path;
    if (path == '/health') {
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode({
          'ok': true,
          'offline': true,
          'roomCode': _state.roomCode,
        }));
      await req.response.close();
      return;
    }

    final match = RegExp(r'^/room/([A-Za-z0-9]{6})/ws$').firstMatch(path);
    if (match == null || match.group(1)!.toUpperCase() != _state.roomCode) {
      req.response
        ..statusCode = HttpStatus.notFound
        ..write('Room not found');
      await req.response.close();
      return;
    }

    if (!WebSocketTransformer.isUpgradeRequest(req)) {
      req.response
        ..statusCode = HttpStatus.upgradeRequired
        ..write('Expected WebSocket upgrade');
      await req.response.close();
      return;
    }

    try {
      final ws = await WebSocketTransformer.upgrade(req);
      final client = _ConnectedClient(ws);
      _clients.add(client);
      ws.listen(
        (raw) => _handleMessage(client, raw),
        onDone: () => _handleDisconnect(client),
        onError: (_) => _handleDisconnect(client),
        cancelOnError: true,
      );
    } catch (_) {
      // Connection aborted before upgrade completed.
    }
  }

  void _handleMessage(_ConnectedClient client, dynamic raw) {
    if (raw is! String || _disposed) return;
    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (_) {
      _sendError(client.ws, 'Invalid JSON payload');
      return;
    }

    final now = DateTime.now().millisecondsSinceEpoch;
    final type = msg['type'] as String?;

    switch (type) {
      case 'join':
        _handleJoin(client, msg, now);
      case 'update_config':
        final actor = _state.players[client.playerId];
        if (actor == null || !actor.isHost || _state.phase != 'lobby') return;
        final patch = msg['config'];
        if (patch is Map<String, dynamic>) {
          _applyConfigUpdate(patch);
          _broadcastRoomState(now);
        }
      case 'set_role':
        final actor = _state.players[client.playerId];
        if (actor == null || _state.phase != 'lobby') return;
        final targetId = msg['targetPlayerId'] as String? ?? '';
        if (!actor.isHost && actor.id != targetId) return;
        final target = _state.players[targetId];
        final role = msg['role'] as String?;
        if (target == null ||
            (role != 'runner' && role != 'hunter' && role != 'spectator')) {
          return;
        }
        target.role = role!;
        _broadcastRoomState(now);
      case 'start_match':
        final actor = _state.players[client.playerId];
        if (actor == null || !actor.isHost || _state.phase != 'lobby') return;
        if (_state.players.length < 3) {
          _sendError(
            client.ws,
            'Need at least 3 players to start a match (${_state.players.length}/3 ready).',
          );
          return;
        }
        _startMatch(now);
      case 'location_update':
        final lat = (msg['lat'] as num?)?.toDouble();
        final lng = (msg['lng'] as num?)?.toDouble();
        if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
          return;
        }
        final health = msg['health'] is Map<String, dynamic>
            ? Map<String, dynamic>.from(msg['health'] as Map<String, dynamic>)
            : null;
        _handleLocationUpdate(client.playerId, lat, lng, now, health);
      case 'tag_self':
        _handleTagSelf(client.playerId, now);
      case 'tag_by_code':
        _handleTagByCode(
          client.ws,
          client.playerId,
          (msg['tagCode'] as String? ?? ''),
          now,
        );
      case 'use_item':
        final item = msg['item'] as String? ?? '';
        _handleUseItem(client.ws, client.playerId, item, now);
      case 'radio_message':
        _handleRadioMessage(client.ws, client.playerId, msg, now);
      case 'dev_reveal':
        _handleDevReveal(
          client.ws,
          client.playerId,
          msg['passcode'] as String? ?? '',
          now,
        );
      case 'end_match':
        final actor = _state.players[client.playerId];
        if (actor == null || !actor.isHost) return;
        _endMatch('runners', 'Host ended the match.', now);
      case 'play_again':
        final actor = _state.players[client.playerId];
        if (actor == null || !actor.isHost) return;
        _resetToLobby(now);
    }
  }

  void _handleJoin(
    _ConnectedClient client,
    Map<String, dynamic> msg,
    int now,
  ) {
    final cleanId = (msg['playerId'] as String? ?? '').trim();
    final rawName = (msg['nickname'] as String? ?? '').trim();
    final cleanName = rawName.isEmpty
        ? 'Player'
        : (rawName.length > 24 ? rawName.substring(0, 24) : rawName);
    if (cleanId.isEmpty) {
      _sendError(client.ws, 'Missing playerId');
      return;
    }

    final existing = _state.players[cleanId];
    final hasAnyHost = _state.players.values.any((p) => p.isHost);

    _LocalPlayer player;
    if (existing != null) {
      existing.nickname = cleanName;
      player = existing;
    } else {
      final requestedRole = msg['role'] as String?;
      final assignedRole = _state.phase == 'lobby'
          ? ((requestedRole == 'hunter' ||
                  requestedRole == 'runner' ||
                  requestedRole == 'spectator')
              ? requestedRole!
              : (hasAnyHost ? 'runner' : 'hunter'))
          : 'spectator';

      player = _LocalPlayer(
        id: cleanId,
        nickname: cleanName,
        role: assignedRole,
        isHost: !hasAnyHost,
      );
      _state.players[cleanId] = player;
    }

    client.playerId = player.id;
    _broadcastRoomState(now);
    _sendBeacon();
  }

  void _applyConfigUpdate(Map<String, dynamic> patch) {
    final cfg = _state.config;
    patch.forEach((k, v) {
      cfg[k] = v;
    });
    cfg['matchDurationLimitSeconds'] = _clampInt(
      (cfg['matchDurationLimitSeconds'] as num?)?.toInt() ?? 1800,
      300,
      3600,
    );
    cfg['headStartSeconds'] = _clampInt(
      (cfg['headStartSeconds'] as num?)?.toInt() ?? 120,
      10,
      600,
    );
    cfg['pingIntervalSeconds'] = _clampInt(
      (cfg['pingIntervalSeconds'] as num?)?.toInt() ?? 60,
      10,
      300,
    );
    cfg['zoneShrinkIntervalSeconds'] = _clampInt(
      (cfg['zoneShrinkIntervalSeconds'] as num?)?.toInt() ?? 120,
      15,
      1800,
    );
    cfg['initialZoneRadiusMeters'] = _clampDouble(
      (cfg['initialZoneRadiusMeters'] as num?)?.toDouble() ?? 500,
      100,
      2000,
    );
    cfg['minZoneRadiusMeters'] = _clampDouble(
      (cfg['minZoneRadiusMeters'] as num?)?.toDouble() ?? 60,
      20,
      (cfg['initialZoneRadiusMeters'] as num).toDouble(),
    );
    _state.currentZoneRadiusMeters =
        (cfg['initialZoneRadiusMeters'] as num).toDouble();
  }

  void _startMatch(int now) {
    final cfg = _state.config;
    final headStartSec = (cfg['headStartSeconds'] as num?)?.toInt() ?? 120;
    final matchLimitSec =
        (cfg['matchDurationLimitSeconds'] as num?)?.toInt() ?? 1800;

    _state.phase = 'head_start';
    _state.startedAt = now;
    _state.headStartEndsAt = now + headStartSec * 1000;
    final totalMs = max(headStartSec + 60, matchLimitSec) * 1000;
    _state.roundEndsAt = now + totalMs;
    _state.nextPingAt = null;
    _state.nextZoneShrinkAt = null;
    _state.currentZoneRadiusMeters =
        (cfg['initialZoneRadiusMeters'] as num?)?.toDouble() ?? 500;
    _state.pings.clear();
    _state.winner = null;
    _state.endedReason = null;
    _state.matchDurationSeconds = null;

    // Shuffle and auto-balance: 1 Hunter per 5 players (`ceil(n / 5)`).
    final list = _state.players.values.toList()..shuffle(_rng);
    final hunterCount = max(1, (list.length / 5).ceil());

    for (var i = 0; i < list.length; i++) {
      final p = list[i];
      p.role = i < hunterCount ? 'hunter' : 'runner';
      p.outOfBoundsSince = null;
      p.isOutOfBoundsExposed = false;
      p.ghostCloakActive = false;
      p.devRevealUntil = null;
      p.tagCode = (100000 + _rng.nextInt(900000)).toString();
      p.healthDetails = {
        'distanceMeters': 0.0,
        'calories': 0.0,
        'paceKmh': 0.0,
        'staminaPercent': 100,
      };
      p.resetItems();
    }

    _broadcastRoomState(now, event: 'match_started');
  }

  void _onTick() {
    if (_disposed) return;
    if (_state.phase != 'head_start' && _state.phase != 'active') return;
    final now = DateTime.now().millisecondsSinceEpoch;
    var changed = false;
    String? eventToBroadcast;

    if (_state.roundEndsAt != null && now >= _state.roundEndsAt!) {
      _endMatch('runners', 'Time expired — Runners survived!', now);
      return;
    }

    if (_state.phase == 'head_start' &&
        _state.headStartEndsAt != null &&
        now >= _state.headStartEndsAt!) {
      _state.phase = 'active';
      final pingSec =
          (_state.config['pingIntervalSeconds'] as num?)?.toInt() ?? 60;
      _state.nextPingAt = now + pingSec * 1000;
      final activeMs =
          max(60000, (_state.roundEndsAt ?? now + 600000) - now);
      final reserveMs = min(300000, (activeMs * 0.15).floor());
      final shrinkWindowMs = max(30000, activeMs - reserveMs);
      _state.nextZoneShrinkAt = now + shrinkWindowMs;
      changed = true;
      eventToBroadcast = 'hunt_started';
    }

    if (_state.phase == 'active' &&
        _state.nextPingAt != null &&
        now >= _state.nextPingAt!) {
      _generatePingSnapshot(now, consumeGhostCloak: true);
      final pingSec =
          (_state.config['pingIntervalSeconds'] as num?)?.toInt() ?? 60;
      _state.nextPingAt = now + pingSec * 1000;
      changed = true;
      eventToBroadcast = 'ping_drop';
    }

    if (_state.phase == 'active' &&
        _state.headStartEndsAt != null &&
        _state.nextZoneShrinkAt != null) {
      _updateContinuousZoneRadius(now);
      if (now >= _state.nextZoneShrinkAt!) {
        final minR =
            (_state.config['minZoneRadiusMeters'] as num?)?.toDouble() ?? 60;
        _state.currentZoneRadiusMeters = minR;
        _state.nextZoneShrinkAt = null;
        if (_state.config['mode'] == 'curfew') {
          final center =
              _state.config['zoneCenter'] as Map<String, dynamic>? ?? {};
          final cLat = (center['lat'] as num?)?.toDouble() ?? 37.7749;
          final cLng = (center['lng'] as num?)?.toDouble() ?? -122.4194;
          final shiftMeters = min(80.0, minR * 0.25);
          final angle = _rng.nextDouble() * 2 * pi;
          final (nLat, nLng) = offsetLatLng(
            cLat,
            cLng,
            cos(angle) * shiftMeters,
            sin(angle) * shiftMeters,
          );
          _state.config['zoneCenter'] = {'lat': nLat, 'lng': nLng};
        }
        eventToBroadcast ??= 'zone_shrink';
      }
      _reevaluateAllOutOfBounds(now);
      changed = true;
    }

    for (final p in _state.players.values) {
      if (p.role == 'runner' &&
          p.outOfBoundsSince != null &&
          !p.isOutOfBoundsExposed &&
          now - p.outOfBoundsSince! >= _oobGraceMs) {
        p.isOutOfBoundsExposed = true;
        changed = true;
        eventToBroadcast ??= 'oob_exposed';
      }
      if (p.devRevealUntil != null && now >= p.devRevealUntil!) {
        p.devRevealUntil = null;
        changed = true;
      }
    }

    if (changed) {
      _broadcastRoomState(now, event: eventToBroadcast);
    }
  }

  void _handleLocationUpdate(
    String? playerId,
    double lat,
    double lng,
    int now,
    Map<String, dynamic>? health,
  ) {
    final player = _state.players[playerId];
    if (player == null) return;
    if (health != null) {
      player.healthDetails = health;
    }
    player.lastPosition = {'lat': lat, 'lng': lng, 'updatedAt': now};

    final wasExposed = player.isOutOfBoundsExposed;
    if (player.role == 'runner' &&
        (_state.phase == 'head_start' || _state.phase == 'active')) {
      _updateContinuousZoneRadius(now);
      _updateRunnerBounds(player, now);
    }
    final isNowExposed = player.isOutOfBoundsExposed;
    final exposureChanged = wasExposed != isNowExposed;

    if (player.role == 'runner') {
      _broadcastRoomStateFiltered(now, (viewer) {
        if (viewer.devRevealUntil != null && now < viewer.devRevealUntil!) {
          return true;
        }
        if (viewer.role == 'hunter') {
          return isNowExposed || exposureChanged;
        }
        return true;
      });
    } else if (player.role == 'hunter') {
      _broadcastRoomStateFiltered(now, (viewer) {
        if (viewer.devRevealUntil != null && now < viewer.devRevealUntil!) {
          return true;
        }
        return _state.config['mode'] == 'mrx' || viewer.role != 'runner';
      });
    } else {
      _broadcastRoomStateFiltered(now, (viewer) {
        if (viewer.devRevealUntil != null && now < viewer.devRevealUntil!) {
          return true;
        }
        return viewer.role == 'spectator';
      });
    }
  }

  void _updateContinuousZoneRadius(int now) {
    if (_state.phase != 'active' ||
        _state.headStartEndsAt == null ||
        _state.nextZoneShrinkAt == null) {
      return;
    }
    final totalMs =
        max(1000, _state.nextZoneShrinkAt! - _state.headStartEndsAt!);
    final elapsed = (now - _state.headStartEndsAt!).clamp(0, totalMs);
    final fraction = elapsed / totalMs;
    final startR =
        (_state.config['initialZoneRadiusMeters'] as num?)?.toDouble() ?? 500;
    final minR =
        (_state.config['minZoneRadiusMeters'] as num?)?.toDouble() ?? 60;
    _state.currentZoneRadiusMeters = startR - (startR - minR) * fraction;
  }

  bool _isInsideSafeZone(double lat, double lng) {
    final rawPoly = _state.config['customPolygon'];
    if (rawPoly is List && rawPoly.length >= 3) {
      final startR =
          (_state.config['initialZoneRadiusMeters'] as num?)?.toDouble() ?? 500;
      final factor = startR <= 0
          ? 1.0
          : (_state.currentZoneRadiusMeters / startR).clamp(0.1, 1.0);
      final pts = rawPoly
          .whereType<Map<String, dynamic>>()
          .map((e) => (
                (e['lat'] as num).toDouble(),
                (e['lng'] as num).toDouble(),
              ))
          .toList();
      final scaled = scalePolygon(pts, factor);
      return isPointInPolygon(lat, lng, scaled);
    }

    final center =
        _state.config['zoneCenter'] as Map<String, dynamic>? ?? {};
    final cLat = (center['lat'] as num?)?.toDouble() ?? 37.7749;
    final cLng = (center['lng'] as num?)?.toDouble() ?? -122.4194;
    return haversineMeters(lat, lng, cLat, cLng) <=
        _state.currentZoneRadiusMeters;
  }

  void _updateRunnerBounds(_LocalPlayer player, int now) {
    final pos = player.lastPosition;
    if (pos == null) return;
    final inside = _isInsideSafeZone(
      (pos['lat'] as num).toDouble(),
      (pos['lng'] as num).toDouble(),
    );
    if (!inside) {
      player.outOfBoundsSince ??= now;
      if (now - player.outOfBoundsSince! >= _oobGraceMs) {
        player.isOutOfBoundsExposed = true;
      }
    } else {
      player.outOfBoundsSince = null;
      player.isOutOfBoundsExposed = false;
    }
  }

  void _reevaluateAllOutOfBounds(int now) {
    for (final p in _state.players.values) {
      if (p.role == 'runner') _updateRunnerBounds(p, now);
    }
  }

  void _generatePingSnapshot(int now, {required bool consumeGhostCloak}) {
    for (final p in _state.players.values) {
      if (p.role != 'runner' || p.lastPosition == null) continue;
      if (p.ghostCloakActive) {
        if (consumeGhostCloak) p.ghostCloakActive = false;
        continue;
      }
      _state.pings.add({
        'id': '${p.id}-$now',
        'playerId': p.id,
        'nickname': p.nickname,
        'lat': p.lastPosition!['lat'],
        'lng': p.lastPosition!['lng'],
        'timestamp': now,
      });
    }
    if (_state.pings.length > _maxStoredPings) {
      _state.pings
          .removeRange(0, _state.pings.length - _maxStoredPings);
    }
  }

  void _handleTagSelf(String? playerId, int now) {
    if (_state.phase != 'head_start' && _state.phase != 'active') return;
    final player = _state.players[playerId];
    if (player == null || player.role != 'runner') return;

    player.role = _state.config['mode'] == 'outbreak' ? 'hunter' : 'spectator';
    player.outOfBoundsSince = null;
    player.isOutOfBoundsExposed = false;
    player.ghostCloakActive = false;

    final remaining =
        _state.players.values.where((p) => p.role == 'runner').length;
    if (remaining == 0) {
      _endMatch('hunters', 'All runners have been tagged!', now);
      return;
    }

    _broadcastRoomState(
      now,
      event: _state.config['mode'] == 'imposter' ? null : 'player_tagged',
    );
  }

  void _handleTagByCode(
    WebSocket ws,
    String? hunterId,
    String rawCode,
    int now,
  ) {
    if (_state.phase != 'head_start' && _state.phase != 'active') return;
    final hunter = _state.players[hunterId];
    if (hunter == null || hunter.role != 'hunter') return;
    final cleanCode = rawCode.trim();
    _LocalPlayer? target;
    for (final p in _state.players.values) {
      if (p.role == 'runner' && p.tagCode == cleanCode) {
        target = p;
        break;
      }
    }
    if (target == null) {
      _sendError(ws, 'Invalid or inactive Runner Tag Code.');
      return;
    }
    _handleTagSelf(target.id, now);
  }

  void _handleDevReveal(
    WebSocket ws,
    String? playerId,
    String passcode,
    int now,
  ) {
    if (passcode.trim() != '0811') return;
    final player = _state.players[playerId];
    if (player == null) return;
    player.devRevealUntil = now + 10000;
    try {
      ws.add(jsonEncode({
        'type': 'room_state',
        'data': _buildClientView(player, now),
      }));
    } catch (_) {}
  }

  void _handleUseItem(
    WebSocket ws,
    String? playerId,
    String item,
    int now,
  ) {
    if (_state.config['itemsEnabled'] == false) {
      _sendError(ws, 'Tactical items are disabled in this match');
      return;
    }
    if (_state.phase != 'active' && _state.phase != 'head_start') return;
    final player = _state.players[playerId];
    if (player == null) return;
    if ((player.itemsRemaining[item] ?? 0) <= 0) {
      _sendError(ws, 'No $item remaining');
      return;
    }

    if (item == 'ghost_cloak') {
      if (player.role != 'runner') return;
      player.itemsRemaining['ghost_cloak'] =
          (player.itemsRemaining['ghost_cloak'] ?? 1) - 1;
      player.ghostCloakActive = true;
      _broadcastRoomStateFiltered(
        now,
        (v) => v.id == player.id,
        event: 'item_used',
      );
      return;
    }

    if (item == 'decoy') {
      if (player.role != 'runner' || player.lastPosition == null) return;
      player.itemsRemaining['decoy'] =
          (player.itemsRemaining['decoy'] ?? 1) - 1;
      _state.pings.add({
        'id': 'decoy-${player.id}-$now',
        'playerId': player.id,
        'nickname': player.nickname,
        'lat': player.lastPosition!['lat'],
        'lng': player.lastPosition!['lng'],
        'timestamp': now,
        'isDecoy': true,
      });
      if (_state.pings.length > _maxStoredPings) {
        _state.pings
            .removeRange(0, _state.pings.length - _maxStoredPings);
      }
      _broadcastRoomState(now, event: 'ping_drop');
      return;
    }

    if (item == 'pulse_scan') {
      if (player.role != 'hunter') return;
      player.itemsRemaining['pulse_scan'] =
          (player.itemsRemaining['pulse_scan'] ?? 1) - 1;
      _generatePingSnapshot(now, consumeGhostCloak: false);
      _broadcastRoomState(now, event: 'ping_drop');
    }
  }

  void _handleRadioMessage(
    WebSocket ws,
    String? senderId,
    Map<String, dynamic> msg,
    int now,
  ) {
    final sender = _state.players[senderId];
    if (sender == null) return;
    if (sender.role != 'hunter' && sender.role != 'runner') {
      _sendError(ws, 'Spectators cannot transmit on team radio.');
      return;
    }
    final rawText = (msg['text'] as String?)?.trim();
    final cleanText = (rawText != null && rawText.isNotEmpty)
        ? (rawText.length > 160 ? rawText.substring(0, 160) : rawText)
        : null;
    final rawAudio = msg['audioBase64'] as String?;
    final cleanAudio =
        (rawAudio != null && rawAudio.isNotEmpty && rawAudio.length <= 260000)
            ? rawAudio
            : null;
    if (cleanText == null && cleanAudio == null) return;

    final payload = jsonEncode({
      'type': 'radio_message',
      'data': {
        'id': '${sender.id}-$now',
        'senderId': sender.id,
        'senderNickname': sender.nickname,
        'channel': sender.role,
        if (cleanText != null) 'text': cleanText,
        if (cleanAudio != null) 'audioBase64': cleanAudio,
        if (msg['durationMs'] != null) 'durationMs': msg['durationMs'],
        'timestamp': now,
      },
    });

    for (final c in List<_ConnectedClient>.from(_clients)) {
      final viewer = _state.players[c.playerId];
      if (viewer == null || viewer.role != sender.role) continue;
      try {
        c.ws.add(payload);
      } catch (_) {}
    }
  }

  void _endMatch(String winner, String reason, int now) {
    _state.phase = 'ended';
    _state.winner = winner;
    _state.endedReason = reason;
    _state.matchDurationSeconds = _state.startedAt != null
        ? max(0, ((now - _state.startedAt!) / 1000).floor())
        : 0;
    _state.nextPingAt = null;
    _state.nextZoneShrinkAt = null;
    _state.headStartEndsAt = null;
    _state.roundEndsAt = null;
    _broadcastRoomState(now, event: 'match_ended');
  }

  void _resetToLobby(int now) {
    _state.phase = 'lobby';
    _state.startedAt = null;
    _state.headStartEndsAt = null;
    _state.roundEndsAt = null;
    _state.nextPingAt = null;
    _state.nextZoneShrinkAt = null;
    _state.currentZoneRadiusMeters =
        (_state.config['initialZoneRadiusMeters'] as num?)?.toDouble() ?? 500;
    _state.pings.clear();
    _state.winner = null;
    _state.endedReason = null;
    _state.matchDurationSeconds = null;

    for (final p in _state.players.values) {
      if (p.role == 'spectator') p.role = 'runner';
      p.outOfBoundsSince = null;
      p.isOutOfBoundsExposed = false;
      p.ghostCloakActive = false;
      p.devRevealUntil = null;
      p.resetItems();
    }

    _broadcastRoomState(now);
    _sendBeacon();
  }

  void _handleDisconnect(_ConnectedClient client) {
    _clients.remove(client);
    final pid = client.playerId;
    if (pid == null || _disposed) return;

    final stillConnected = _clients.any((c) => c.playerId == pid);
    if (!stillConnected && _state.players.containsKey(pid)) {
      final wasHost = _state.players[pid]!.isHost;
      _state.players.remove(pid);
      if (wasHost && _state.players.isNotEmpty) {
        _state.players.values.first.isHost = true;
      }
      _broadcastRoomState(DateTime.now().millisecondsSinceEpoch);
      _sendBeacon();
    }
  }

  Map<String, dynamic> _buildClientView(_LocalPlayer viewer, int now) {
    final devRevealActive =
        viewer.devRevealUntil != null && now < viewer.devRevealUntil!;
    final isImposter = _state.config['mode'] == 'imposter';
    final isMrx = _state.config['mode'] == 'mrx';

    final playersView = _state.players.values.map((p) {
      final base = <String, dynamic>{
        'id': p.id,
        'nickname': p.nickname,
        'role': p.role,
        'isHost': p.isHost,
        'isOutOfBoundsExposed': p.isOutOfBoundsExposed,
        'healthDetails': p.healthDetails,
      };
      if (p.id == viewer.id) {
        base['lastPosition'] = p.lastPosition;
        base['ghostCloakActive'] = p.ghostCloakActive;
        return base;
      }
      if (devRevealActive || viewer.role == 'spectator') {
        base['lastPosition'] = p.lastPosition;
        return base;
      }
      if (viewer.role == 'runner') {
        if (p.role == 'runner' || isMrx) {
          base['lastPosition'] = p.lastPosition;
        }
        if (isImposter && p.role == 'spectator') {
          base['role'] = 'runner';
        }
        return base;
      }
      // viewer is hunter
      if (p.role == 'hunter') {
        base['lastPosition'] = p.lastPosition;
        return base;
      }
      if (isImposter && p.role == 'spectator') {
        base['role'] = 'runner';
      }
      if (p.role == 'runner' && p.isOutOfBoundsExposed) {
        base['lastPosition'] = p.lastPosition;
      }
      return base;
    }).toList();

    final pingsView = _state.pings.map((ping) {
      final ts = (ping['timestamp'] as num).toInt();
      return {
        'id': ping['id'],
        'playerId': ping['playerId'],
        'nickname': ping['nickname'],
        'lat': ping['lat'],
        'lng': ping['lng'],
        'timestamp': ts,
        'ageSeconds': max(0, ((now - ts) / 1000).floor()),
      };
    }).toList();

    return {
      'roomCode': _state.roomCode,
      'phase': _state.phase,
      'config': _state.config,
      if (_state.startedAt != null) 'startedAt': _state.startedAt,
      if (_state.headStartEndsAt != null)
        'headStartEndsAt': _state.headStartEndsAt,
      if (_state.roundEndsAt != null) 'roundEndsAt': _state.roundEndsAt,
      if (_state.nextPingAt != null) 'nextPingAt': _state.nextPingAt,
      if (_state.nextZoneShrinkAt != null)
        'nextZoneShrinkAt': _state.nextZoneShrinkAt,
      'currentZoneRadiusMeters': _state.currentZoneRadiusMeters,
      'self': {
        'id': viewer.id,
        'nickname': viewer.nickname,
        'role': viewer.role,
        'isHost': viewer.isHost,
        'lastPosition': viewer.lastPosition,
        'isOutOfBoundsExposed': viewer.isOutOfBoundsExposed,
        'ghostCloakActive': viewer.ghostCloakActive,
        if (viewer.tagCode != null) 'tagCode': viewer.tagCode,
        'healthDetails': viewer.healthDetails,
        'itemsRemaining': viewer.itemsRemaining,
      },
      'players': playersView,
      'pings': pingsView,
      if (_state.winner != null) 'winner': _state.winner,
      if (_state.endedReason != null) 'endedReason': _state.endedReason,
      if (_state.matchDurationSeconds != null)
        'matchDurationSeconds': _state.matchDurationSeconds,
    };
  }

  void _broadcastRoomState(int now, {String? event}) {
    _broadcastRoomStateFiltered(now, (_) => true, event: event);
  }

  void _broadcastRoomStateFiltered(
    int now,
    bool Function(_LocalPlayer viewer) predicate, {
    String? event,
  }) {
    for (final c in List<_ConnectedClient>.from(_clients)) {
      final viewer = _state.players[c.playerId];
      if (viewer == null || !predicate(viewer)) continue;
      final payload = jsonEncode({
        'type': 'room_state',
        if (event != null) 'event': event,
        'data': _buildClientView(viewer, now),
      });
      try {
        c.ws.add(payload);
      } catch (_) {}
    }
  }

  void _sendError(WebSocket ws, String message) {
    try {
      ws.add(jsonEncode({'type': 'error', 'message': message}));
    } catch (_) {}
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _beaconTimer?.cancel();
    _tickTimer?.cancel();
    _beaconSocket?.close();
    _beaconSocket = null;
    for (final c in List<_ConnectedClient>.from(_clients)) {
      try {
        await c.ws.close();
      } catch (_) {}
    }
    _clients.clear();
    try {
      await _httpServer?.close(force: true);
    } catch (_) {}
    _httpServer = null;
  }
}

class _ConnectedClient {
  final WebSocket ws;
  String? playerId;
  _ConnectedClient(this.ws);
}

class _LocalPlayer {
  final String id;
  String nickname;
  String role;
  bool isHost;
  Map<String, dynamic>? lastPosition;
  int? outOfBoundsSince;
  bool isOutOfBoundsExposed = false;
  bool ghostCloakActive = false;
  int? devRevealUntil;
  String? tagCode;
  Map<String, dynamic> healthDetails = {
    'distanceMeters': 0.0,
    'calories': 0.0,
    'paceKmh': 0.0,
    'staminaPercent': 100,
  };
  Map<String, int> itemsRemaining = {};

  _LocalPlayer({
    required this.id,
    required this.nickname,
    required this.role,
    required this.isHost,
  }) {
    resetItems();
  }

  void resetItems() {
    itemsRemaining = {
      'ghost_cloak': 1,
      'decoy': 1,
      'pulse_scan': 1,
    };
  }
}

class _LocalRoomState {
  final String roomCode;
  String phase = 'lobby';
  Map<String, dynamic> config = {
    'mode': 'classic',
    'isRandomMode': false,
    'matchDurationLimitSeconds': 1800,
    'headStartSeconds': 120,
    'pingIntervalSeconds': 60,
    'zoneShrinkIntervalSeconds': 120,
    'zoneShrinkAmountMeters': 75,
    'itemsEnabled': true,
    'zoneCenter': {'lat': 37.7749, 'lng': -122.4194},
    'initialZoneRadiusMeters': 500.0,
    'minZoneRadiusMeters': 60.0,
  };
  int? startedAt;
  int? headStartEndsAt;
  int? roundEndsAt;
  int? nextPingAt;
  int? nextZoneShrinkAt;
  double currentZoneRadiusMeters = 500.0;
  final Map<String, _LocalPlayer> players = {};
  final List<Map<String, dynamic>> pings = [];
  String? winner;
  String? endedReason;
  int? matchDurationSeconds;

  _LocalRoomState({required this.roomCode});
}

int _clampInt(int v, int minV, int maxV) => v < minV ? minV : (v > maxV ? maxV : v);
double _clampDouble(double v, double minV, double maxV) =>
    v < minV ? minV : (v > maxV ? maxV : v);
