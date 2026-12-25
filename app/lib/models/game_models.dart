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
    return GeoPoint(
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      updatedAt: (json['updatedAt'] as num?)?.toInt(),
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
      zoneCenter: json['zoneCenter'] != null
          ? GeoPoint.fromJson(json['zoneCenter'] as Map<String, dynamic>)
          : const GeoPoint(lat: 37.7749, lng: -122.4194),
      initialZoneRadiusMeters:
          (json['initialZoneRadiusMeters'] as num?)?.toDouble() ?? 500,
      minZoneRadiusMeters:
          (json['minZoneRadiusMeters'] as num?)?.toDouble() ?? 60,
      customPolygon: (json['customPolygon'] as List<dynamic>? ?? const [])
          .map((e) => GeoPoint.fromJson(e as Map<String, dynamic>))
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
        if (customPolygon.isNotEmpty)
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
    final rawItems = json['itemsRemaining'] as Map<String, dynamic>?;
    return PlayerView(
      id: json['id'] as String,
      nickname: json['nickname'] as String? ?? 'Player',
      role: PlayerRole.fromWire(json['role'] as String?),
      isHost: json['isHost'] as bool? ?? false,
      lastPosition: json['lastPosition'] != null
          ? GeoPoint.fromJson(json['lastPosition'] as Map<String, dynamic>)
          : null,
      isOutOfBoundsExposed: json['isOutOfBoundsExposed'] as bool? ?? false,
      ghostCloakActive: json['ghostCloakActive'] as bool? ?? false,
      tagCode: json['tagCode'] as String?,
      healthDetails: json['healthDetails'] != null
          ? HealthDetails.fromJson(
              json['healthDetails'] as Map<String, dynamic>)
          : const HealthDetails(),
      itemsRemaining: rawItems != null
          ? rawItems.map((k, v) => MapEntry(k, (v as num).toInt()))
          : const {},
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
      id: json['id'] as String,
      playerId: json['playerId'] as String,
      nickname: json['nickname'] as String? ?? 'Runner',
      lat: (json['lat'] as num).toDouble(),
      lng: (json['lng'] as num).toDouble(),
      timestamp: (json['timestamp'] as num).toInt(),
      ageSeconds: (json['ageSeconds'] as num?)?.toInt() ?? 0,
    );
  }

  String get ageLabel {
    if (ageSeconds < 60) return '${ageSeconds}s ago';
    final mins = ageSeconds ~/ 60;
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

class RoomState {
  final String roomCode;
  final RoomPhase phase;
  final MatchConfig config;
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

  const RoomState({
    required this.roomCode,
    required this.phase,
    required this.config,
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
  });

  factory RoomState.fromJson(Map<String, dynamic> json) {
    return RoomState(
      roomCode: json['roomCode'] as String? ?? 'SHADOW',
      phase: RoomPhase.fromWire(json['phase'] as String?),
      config: MatchConfig.fromJson(json['config'] as Map<String, dynamic>),
      startedAt: (json['startedAt'] as num?)?.toInt(),
      headStartEndsAt: (json['headStartEndsAt'] as num?)?.toInt(),
      roundEndsAt: (json['roundEndsAt'] as num?)?.toInt(),
      nextPingAt: (json['nextPingAt'] as num?)?.toInt(),
      nextZoneShrinkAt: (json['nextZoneShrinkAt'] as num?)?.toInt(),
      currentZoneRadiusMeters:
          (json['currentZoneRadiusMeters'] as num?)?.toDouble() ?? 500,
      self: PlayerView.fromJson(json['self'] as Map<String, dynamic>),
      players: (json['players'] as List<dynamic>? ?? const [])
          .map((e) => PlayerView.fromJson(e as Map<String, dynamic>))
          .toList(),
      pings: (json['pings'] as List<dynamic>? ?? const [])
          .map((e) => PingSnapshot.fromJson(e as Map<String, dynamic>))
          .toList(),
      winner: json['winner'] as String?,
      endedReason: json['endedReason'] as String?,
      matchDurationSeconds: (json['matchDurationSeconds'] as num?)?.toInt(),
    );
  }
}
