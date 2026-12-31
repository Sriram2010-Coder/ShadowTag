enum PlayerRole {
  runner,
  hunter,
  spectator;

  static PlayerRole fromWire(String? value) {
    switch (value) {
      case 'hunter':
        return PlayerRole.hunter;
      case 'spectator':
        return PlayerRole.spectator;
      case 'runner':
      default:
        return PlayerRole.runner;
    }
  }

  String get wire => name;
}

enum GameMode {
  classic,
  outbreak,
  imposter,
  mrx,
  curfew;

  static GameMode fromWire(String? value) {
    switch (value) {
      case 'outbreak':
        return GameMode.outbreak;
      case 'imposter':
        return GameMode.imposter;
      case 'mrx':
        return GameMode.mrx;
      case 'curfew':
        return GameMode.curfew;
      case 'classic':
      default:
        return GameMode.classic;
    }
  }

  String get wire => name;

  String get label {
    switch (this) {
      case GameMode.classic:
        return 'Classic';
      case GameMode.outbreak:
        return 'Infection';
      case GameMode.imposter:
        return 'Imposter';
      case GameMode.mrx:
        return 'Mr. X';
      case GameMode.curfew:
        return 'Curfew';
    }
  }

  String get tagline {
    switch (this) {
      case GameMode.classic:
        return "Tagged? You're out. Watch live.";
      case GameMode.outbreak:
        return 'Tagged? Join the hunters.';
      case GameMode.imposter:
        return "Tagged? Nobody's told.";
      case GameMode.mrx:
        return 'Runners see hunters live.';
      case GameMode.curfew:
        return 'Shifting random safe zones.';
    }
  }
}

enum TacticalItemType {
  ghostCloak('ghost_cloak', 'Ghost Cloak'),
  decoy('decoy', 'Decoy Ping'),
  pulseScan('pulse_scan', 'Pulse Scan');

  final String wire;
  final String label;
  const TacticalItemType(this.wire, this.label);
}

enum RoomPhase {
  lobby,
  headStart,
  active,
  ended;

  static RoomPhase fromWire(String? value) {
    switch (value) {
      case 'head_start':
        return RoomPhase.headStart;
      case 'active':
        return RoomPhase.active;
      case 'ended':
        return RoomPhase.ended;
      case 'lobby':
      default:
        return RoomPhase.lobby;
    }
  }
}

class GeoPoint {
  final double lat;
  final double lng;
  final int? updatedAt;

  const GeoPoint({required this.lat, required this.lng, this.updatedAt});

  factory GeoPoint.fromJson(Map<String, dynamic> json) {
    final rawLat = json['lat'];
    final rawLng = json['lng'];
    final lat = rawLat is num && rawLat.isFinite ? rawLat.toDouble() : 37.7749;
    final lng = rawLng is num && rawLng.isFinite ? rawLng.toDouble() : -122.4194;
    return GeoPoint(
      lat: lat,
      lng: lng,
      updatedAt: json['updatedAt'] is num ? (json['updatedAt'] as num).toInt() : null,
    );
  }

  Map<String, dynamic> toJson() => {
        'lat': lat,
        'lng': lng,
      };
}

class MatchConfig {
  final GameMode mode;
  final bool isRandomMode;
  final int matchDurationLimitSeconds;
  final int headStartSeconds;
  final int pingIntervalSeconds;
  final int zoneShrinkIntervalSeconds;
  final int zoneShrinkAmountMeters;
  final bool itemsEnabled;
  final GeoPoint zoneCenter;
  final double initialZoneRadiusMeters;
  final double minZoneRadiusMeters;
  final List<GeoPoint> customPolygon;

  const MatchConfig({
    this.mode = GameMode.classic,
    this.isRandomMode = false,
    this.matchDurationLimitSeconds = 1800,
    this.headStartSeconds = 120,
    this.pingIntervalSeconds = 60,
    this.zoneShrinkIntervalSeconds = 120,
    this.zoneShrinkAmountMeters = 75,
    this.itemsEnabled = true,
    this.zoneCenter = const GeoPoint(lat: 37.7749, lng: -122.4194),
    this.initialZoneRadiusMeters = 500,
    this.minZoneRadiusMeters = 60,
    this.customPolygon = const [],
  });

  MatchConfig copyWith({
    GameMode? mode,
    bool? isRandomMode,
    int? matchDurationLimitSeconds,
    int? headStartSeconds,
    int? pingIntervalSeconds,
    int? zoneShrinkIntervalSeconds,
    int? zoneShrinkAmountMeters,
    bool? itemsEnabled,
    GeoPoint? zoneCenter,
    double? initialZoneRadiusMeters,
    double? minZoneRadiusMeters,
    List<GeoPoint>? customPolygon,
  }) {
    return MatchConfig(
      mode: mode ?? this.mode,
      isRandomMode: isRandomMode ?? this.isRandomMode,
      matchDurationLimitSeconds:
          matchDurationLimitSeconds ?? this.matchDurationLimitSeconds,
      headStartSeconds: headStartSeconds ?? this.headStartSeconds,
      pingIntervalSeconds: pingIntervalSeconds ?? this.pingIntervalSeconds,
      zoneShrinkIntervalSeconds:
          zoneShrinkIntervalSeconds ?? this.zoneShrinkIntervalSeconds,
      zoneShrinkAmountMeters:
          zoneShrinkAmountMeters ?? this.zoneShrinkAmountMeters,
      itemsEnabled: itemsEnabled ?? this.itemsEnabled,
      zoneCenter: zoneCenter ?? this.zoneCenter,
      initialZoneRadiusMeters:
          initialZoneRadiusMeters ?? this.initialZoneRadiusMeters,
      minZoneRadiusMeters: minZoneRadiusMeters ?? this.minZoneRadiusMeters,
      customPolygon: customPolygon ?? this.customPolygon,
    );
  }

  factory MatchConfig.fromJson(Map<String, dynamic> json) {
    return MatchConfig(
      mode: GameMode.fromWire(json['mode'] as String?),
      isRandomMode: json['isRandomMode'] as bool? ?? false,
      matchDurationLimitSeconds:
          (json['matchDurationLimitSeconds'] as num?)?.toInt() ?? 1800,
      headStartSeconds: (json['headStartSeconds'] as num?)?.toInt() ?? 120,
      pingIntervalSeconds:
          (json['pingIntervalSeconds'] as num?)?.toInt() ?? 60,
      zoneShrinkIntervalSeconds:
          (json['zoneShrinkIntervalSeconds'] as num?)?.toInt() ?? 120,
      zoneShrinkAmountMeters:
          (json['zoneShrinkAmountMeters'] as num?)?.toInt() ?? 75,
      itemsEnabled: json['itemsEnabled'] as bool? ?? true,
      zoneCenter: json['zoneCenter'] is Map<String, dynamic>
          ? GeoPoint.fromJson(json['zoneCenter'] as Map<String, dynamic>)
          : const GeoPoint(lat: 37.7749, lng: -122.4194),
      initialZoneRadiusMeters:
          json['initialZoneRadiusMeters'] is num
              ? (json['initialZoneRadiusMeters'] as num).toDouble()
              : 500,
      minZoneRadiusMeters:
          json['minZoneRadiusMeters'] is num
              ? (json['minZoneRadiusMeters'] as num).toDouble()
              : 60,
      customPolygon: (json['customPolygon'] is List
              ? json['customPolygon'] as List<dynamic>
              : const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(GeoPoint.fromJson)
          .toList(),
    );
  }

  Map<String, dynamic> toJson() => {
        'mode': mode.wire,
        'isRandomMode': isRandomMode,
        'matchDurationLimitSeconds': matchDurationLimitSeconds,
        'headStartSeconds': headStartSeconds,
        'pingIntervalSeconds': pingIntervalSeconds,
        'zoneShrinkIntervalSeconds': zoneShrinkIntervalSeconds,
        'zoneShrinkAmountMeters': zoneShrinkAmountMeters,
        'itemsEnabled': itemsEnabled,
        'zoneCenter': zoneCenter.toJson(),
        'initialZoneRadiusMeters': initialZoneRadiusMeters,
        'minZoneRadiusMeters': minZoneRadiusMeters,
        // Always emit customPolygon so clearing it to [] reverts back to a circle server-side.
        'customPolygon': customPolygon.map((p) => p.toJson()).toList(),
      };
}

class HealthDetails {
  final double distanceMeters;
  final double calories;
  final double paceKmh;
  final int staminaPercent;

  const HealthDetails({
    this.distanceMeters = 0,
    this.calories = 0,
    this.paceKmh = 0,
    this.staminaPercent = 100,
  });

  factory HealthDetails.fromJson(Map<String, dynamic> json) {
    return HealthDetails(
      distanceMeters: (json['distanceMeters'] as num?)?.toDouble() ?? 0,
      calories: (json['calories'] as num?)?.toDouble() ?? 0,
      paceKmh: (json['paceKmh'] as num?)?.toDouble() ?? 0,
      staminaPercent: (json['staminaPercent'] as num?)?.toInt() ?? 100,
    );
  }

  Map<String, dynamic> toJson() => {
        'distanceMeters': distanceMeters,
        'calories': calories,
        'paceKmh': paceKmh,
        'staminaPercent': staminaPercent,
      };
}

class PlayerView {
  final String id;
  final String nickname;
  final PlayerRole role;
  final bool isHost;
  final GeoPoint? lastPosition;
  final bool isOutOfBoundsExposed;
  final bool ghostCloakActive;
  final String? tagCode;
  final HealthDetails healthDetails;
  final Map<String, int> itemsRemaining;

  const PlayerView({
    required this.id,
    required this.nickname,
    required this.role,
    required this.isHost,
    this.lastPosition,
    this.isOutOfBoundsExposed = false,
    this.ghostCloakActive = false,
    this.tagCode,
    this.healthDetails = const HealthDetails(),
    this.itemsRemaining = const {},
  });

  factory PlayerView.fromJson(Map<String, dynamic> json) {
    final rawItems = json['itemsRemaining'];
    final itemsMap = <String, int>{};
    if (rawItems is Map) {
      rawItems.forEach((k, v) {
        if (k is String && v is num) {
          itemsMap[k] = v.toInt();
        }
      });
    }
    return PlayerView(
      id: json['id'] is String ? json['id'] as String : '',
      nickname: json['nickname'] is String ? json['nickname'] as String : 'Player',
      role: PlayerRole.fromWire(json['role'] as String?),
      isHost: json['isHost'] as bool? ?? false,
      lastPosition: json['lastPosition'] is Map<String, dynamic>
          ? GeoPoint.fromJson(json['lastPosition'] as Map<String, dynamic>)
          : null,
      isOutOfBoundsExposed: json['isOutOfBoundsExposed'] as bool? ?? false,
      ghostCloakActive: json['ghostCloakActive'] as bool? ?? false,
      tagCode: json['tagCode'] is String ? json['tagCode'] as String : null,
      healthDetails: json['healthDetails'] is Map<String, dynamic>
          ? HealthDetails.fromJson(
              json['healthDetails'] as Map<String, dynamic>)
          : const HealthDetails(),
      itemsRemaining: itemsMap,
    );
  }
}

class PingSnapshot {
  final String id;
  final String playerId;
  final String nickname;
  final double lat;
  final double lng;
  final int timestamp;
  final int ageSeconds;

  const PingSnapshot({
    required this.id,
    required this.playerId,
    required this.nickname,
    required this.lat,
    required this.lng,
    required this.timestamp,
    required this.ageSeconds,
  });

  factory PingSnapshot.fromJson(Map<String, dynamic> json) {
    return PingSnapshot(
      id: json['id'] is String ? json['id'] as String : '',
      playerId: json['playerId'] is String ? json['playerId'] as String : '',
      nickname: json['nickname'] is String ? json['nickname'] as String : 'Runner',
      lat: json['lat'] is num ? (json['lat'] as num).toDouble() : 0,
      lng: json['lng'] is num ? (json['lng'] as num).toDouble() : 0,
      timestamp: json['timestamp'] is num ? (json['timestamp'] as num).toInt() : 0,
      ageSeconds: json['ageSeconds'] is num ? (json['ageSeconds'] as num).toInt() : 0,
    );
  }

  String ageLabelAt(int nowMs) {
    final sec = ((nowMs - timestamp) / 1000).floor().clamp(0, 86400);
    if (sec < 60) return '${sec}s ago';
    final mins = sec ~/ 60;
    return '${mins}m ago';
  }

  String get ageLabel {
    final sec = ageSeconds < 0 ? 0 : ageSeconds;
    if (sec < 60) return '${sec}s ago';
    final mins = sec ~/ 60;
    return '${mins}m ago';
  }
}

class RadioMessage {
  final String id;
  final String senderId;
  final String senderNickname;
  final PlayerRole channel;
  final String? text;
  final String? audioBase64;
  final int? durationMs;
  final int timestamp;

  const RadioMessage({
    required this.id,
    required this.senderId,
    required this.senderNickname,
    required this.channel,
    this.text,
    this.audioBase64,
    this.durationMs,
    required this.timestamp,
  });

  bool get hasAudio => audioBase64 != null && audioBase64!.isNotEmpty;

  factory RadioMessage.fromJson(Map<String, dynamic> json) {
    return RadioMessage(
      id: json['id'] as String? ?? '',
      senderId: json['senderId'] as String? ?? '',
      senderNickname: json['senderNickname'] as String? ?? 'Teammate',
      channel: PlayerRole.fromWire(json['channel'] as String?),
      text: json['text'] as String?,
      audioBase64: json['audioBase64'] as String?,
      durationMs: (json['durationMs'] as num?)?.toInt(),
      timestamp: (json['timestamp'] as num?)?.toInt() ?? 0,
    );
  }
}

class PendingTagClaim {
  final String claimId;
  final String hunterId;
  final String hunterNickname;
  final String runnerId;
  final String runnerNickname;
  final double distanceMeters;
  final bool bleVerified;
  final int createdAt;
  final int expiresAt;
  final bool disputed;
  final int runnerDisputesUsed;

  const PendingTagClaim({
    required this.claimId,
    required this.hunterId,
    required this.hunterNickname,
    required this.runnerId,
    required this.runnerNickname,
    required this.distanceMeters,
    required this.bleVerified,
    required this.createdAt,
    required this.expiresAt,
    required this.disputed,
    required this.runnerDisputesUsed,
  });

  factory PendingTagClaim.fromJson(Map<String, dynamic> json) {
    return PendingTagClaim(
      claimId: json['claimId'] as String? ?? '',
      hunterId: json['hunterId'] as String? ?? '',
      hunterNickname: json['hunterNickname'] as String? ?? 'Hunter',
      runnerId: json['runnerId'] as String? ?? '',
      runnerNickname: json['runnerNickname'] as String? ?? 'Runner',
      distanceMeters: json['distanceMeters'] is num
          ? (json['distanceMeters'] as num).toDouble()
          : 0.0,
      bleVerified: json['bleVerified'] == true,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      expiresAt: (json['expiresAt'] as num?)?.toInt() ?? 0,
      disputed: json['disputed'] == true,
      runnerDisputesUsed: (json['runnerDisputesUsed'] as num?)?.toInt() ?? 0,
    );
  }
}

class RoomState {
  final String roomCode;
  final RoomPhase phase;
  final MatchConfig config;
  final int? initialRunnerCount;
  final int? startedAt;
  final int? headStartEndsAt;
  final int? roundEndsAt;
  final int? nextPingAt;
  final int? nextZoneShrinkAt;
  final double currentZoneRadiusMeters;
  final PlayerView self;
  final List<PlayerView> players;
  final List<PingSnapshot> pings;
  final String? winner;
  final String? endedReason;
  final int? matchDurationSeconds;
  final List<PendingTagClaim> pendingClaims;

  const RoomState({
    required this.roomCode,
    required this.phase,
    required this.config,
    this.initialRunnerCount,
    this.startedAt,
    this.headStartEndsAt,
    this.roundEndsAt,
    this.nextPingAt,
    this.nextZoneShrinkAt,
    required this.currentZoneRadiusMeters,
    required this.self,
    required this.players,
    required this.pings,
    this.winner,
    this.endedReason,
    this.matchDurationSeconds,
    this.pendingClaims = const [],
  });

  factory RoomState.fromJson(Map<String, dynamic> json) {
    return RoomState(
      roomCode: json['roomCode'] as String? ?? 'SHADOW',
      phase: RoomPhase.fromWire(json['phase'] as String?),
      config: json['config'] is Map<String, dynamic>
          ? MatchConfig.fromJson(json['config'] as Map<String, dynamic>)
          : const MatchConfig(),
      initialRunnerCount: json['initialRunnerCount'] is num
          ? (json['initialRunnerCount'] as num).toInt()
          : null,
      startedAt: (json['startedAt'] as num?)?.toInt(),
      headStartEndsAt: (json['headStartEndsAt'] as num?)?.toInt(),
      roundEndsAt: (json['roundEndsAt'] as num?)?.toInt(),
      nextPingAt: (json['nextPingAt'] as num?)?.toInt(),
      nextZoneShrinkAt: (json['nextZoneShrinkAt'] as num?)?.toInt(),
      currentZoneRadiusMeters:
          json['currentZoneRadiusMeters'] is num
              ? (json['currentZoneRadiusMeters'] as num).toDouble()
              : 500,
      self: json['self'] is Map<String, dynamic>
          ? PlayerView.fromJson(json['self'] as Map<String, dynamic>)
          : const PlayerView(
              id: '',
              nickname: 'Player',
              role: PlayerRole.runner,
              isHost: false,
            ),
      players: (json['players'] is List
              ? json['players'] as List<dynamic>
              : const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(PlayerView.fromJson)
          .toList(),
      pings: (json['pings'] is List
              ? json['pings'] as List<dynamic>
              : const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(PingSnapshot.fromJson)
          .toList(),
      winner: json['winner'] as String?,
      endedReason: json['endedReason'] as String?,
      matchDurationSeconds: (json['matchDurationSeconds'] as num?)?.toInt(),
      pendingClaims: (json['pendingClaims'] is List
              ? json['pendingClaims'] as List<dynamic>
              : const <dynamic>[])
          .whereType<Map<String, dynamic>>()
          .map(PendingTagClaim.fromJson)
          .toList(),
    );
  }
}
