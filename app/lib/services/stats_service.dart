import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import 'auth_service.dart';

class AgentStats {
  final int matchesPlayed;
  final int wins;
  final int bestSurvivalSeconds;
  final double totalDistanceMeters;
  final double totalCalories;

  const AgentStats({
    this.matchesPlayed = 0,
    this.wins = 0,
    this.bestSurvivalSeconds = 0,
    this.totalDistanceMeters = 0,
    this.totalCalories = 0,
  });
}

class StatsService {
  static const _kMatches = 'shadowtag_stats_matches';
  static const _kWins = 'shadowtag_stats_wins';
  static const _kBestSurvival = 'shadowtag_stats_best_survival';
  static const _kTotalDistance = 'shadowtag_stats_distance_m';
  static const _kTotalCalories = 'shadowtag_stats_calories';
  static const _kFitnessUnlocked = 'shadowtag_fitness_unlocked';
  static const _kFitnessEnabled = 'shadowtag_fitness_enabled';
  static const _kHapticsEnabled = 'shadowtag_haptics_enabled';
  static const _kSatelliteMap = 'shadowtag_satellite_map';
  static const _kRefreshRateHz = 'shadowtag_refresh_rate_hz';
  static const _kThemeId = 'shadowtag_theme_id';
  static const _kLogoId = 'shadowtag_logo_id';
  static const _kActiveRoomCode = 'shadowtag_active_room_code';
  static const _kActivePlayerId = 'shadowtag_active_player_id';
  static const _kActivePlayerName = 'shadowtag_active_player_name';
  static const _kOnboardingComplete = 'shadowtag_onboarding_complete';
  static const _kBirthDateIso = 'shadowtag_birth_date';
  static const _kAge = 'shadowtag_age';
  static const _kNickname = 'shadowtag_nickname';

  static Future<AgentStats> load() async {
    final prefs = await SharedPreferences.getInstance();
    return AgentStats(
      matchesPlayed: prefs.getInt(_kMatches) ?? 0,
      wins: prefs.getInt(_kWins) ?? 0,
      bestSurvivalSeconds: prefs.getInt(_kBestSurvival) ?? 0,
      totalDistanceMeters: prefs.getDouble(_kTotalDistance) ?? 0,
      totalCalories: prefs.getDouble(_kTotalCalories) ?? 0,
    );
  }

  static Future<void> _statsLock = Future<void>.value();

  static Future<T> _synchronized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _statsLock = _statsLock.catchError((_) {}).then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  static Future<void> recordMatch({
    required bool won,
    required int survivalSeconds,
    double distanceMeters = 0,
    double calories = 0,
  }) => _synchronized(() async {
    final prefs = await SharedPreferences.getInstance();
    final currentMatches = prefs.getInt(_kMatches) ?? 0;
    final currentWins = prefs.getInt(_kWins) ?? 0;
    final currentBest = prefs.getInt(_kBestSurvival) ?? 0;
    final currentDist = prefs.getDouble(_kTotalDistance) ?? 0;
    final currentCal = prefs.getDouble(_kTotalCalories) ?? 0;
    final safeSurvival = survivalSeconds < 0 ? 0 : survivalSeconds;
    final safeDist = distanceMeters.isFinite && distanceMeters > 0
        ? distanceMeters
        : 0.0;
    final safeCal = calories.isFinite && calories > 0 ? calories : 0.0;

    await prefs.setInt(_kMatches, currentMatches + 1);
    if (won) {
      await prefs.setInt(_kWins, currentWins + 1);
    }
    if (safeSurvival > currentBest) {
      await prefs.setInt(_kBestSurvival, safeSurvival);
    }
    await prefs.setDouble(
      _kTotalDistance,
      (currentDist.isFinite ? currentDist : 0.0) + safeDist,
    );
    await prefs.setDouble(
      _kTotalCalories,
      (currentCal.isFinite ? currentCal : 0.0) + safeCal,
    );
    // Best-effort background sync without blocking MatchOverScreen.
    unawaited(AuthService.syncNow());
  });

  static Future<void> applyRemoteStats(Map<String, dynamic> remote) =>
      _synchronized(() async {
    final prefs = await SharedPreferences.getInstance();
    final curMatches = prefs.getInt(_kMatches) ?? 0;
    final curWins = prefs.getInt(_kWins) ?? 0;
    final curBest = prefs.getInt(_kBestSurvival) ?? 0;
    final curDistRaw = prefs.getDouble(_kTotalDistance) ?? 0;
    final curCalRaw = prefs.getDouble(_kTotalCalories) ?? 0;
    final curDist = curDistRaw.isFinite ? curDistRaw : 0.0;
    final curCal = curCalRaw.isFinite ? curCalRaw : 0.0;
    final curUnlocked = prefs.getBool(_kFitnessUnlocked) ?? false;

    final rMatches = remote['matchesPlayed'] is num
        ? (remote['matchesPlayed'] as num).toInt()
        : 0;
    final rWins = remote['wins'] is num ? (remote['wins'] as num).toInt() : 0;
    final rBest = remote['bestSurvivalSeconds'] is num
        ? (remote['bestSurvivalSeconds'] as num).toInt()
        : 0;
    final rDistRaw = remote['totalDistanceMeters'];
    final rDist = rDistRaw is num && rDistRaw.isFinite && rDistRaw >= 0
        ? rDistRaw.toDouble()
        : 0.0;
    final rCalRaw = remote['totalCalories'];
    final rCal = rCalRaw is num && rCalRaw.isFinite && rCalRaw >= 0
        ? rCalRaw.toDouble()
        : 0.0;
    final rUnlocked = remote['fitnessUnlocked'] == true;
    final rEnabled =
        remote['fitnessEnabled'] is bool ? remote['fitnessEnabled'] as bool : null;

    await prefs.setInt(_kMatches, rMatches > curMatches ? rMatches : curMatches);
    await prefs.setInt(_kWins, rWins > curWins ? rWins : curWins);
    await prefs.setInt(_kBestSurvival, rBest > curBest ? rBest : curBest);
    await prefs.setDouble(_kTotalDistance, rDist > curDist ? rDist : curDist);
    await prefs.setDouble(_kTotalCalories, rCal > curCal ? rCal : curCal);
    if (rUnlocked || curUnlocked) {
      await prefs.setBool(_kFitnessUnlocked, true);
    }
    if (rEnabled != null && (rUnlocked || curUnlocked)) {
      await prefs.setBool(_kFitnessEnabled, rEnabled);
    }
  });

  static Future<void> resetStats() => _synchronized(() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kMatches);
    await prefs.remove(_kWins);
    await prefs.remove(_kBestSurvival);
    await prefs.remove(_kTotalDistance);
    await prefs.remove(_kTotalCalories);
  });

  static Future<bool> isFitnessUnlocked() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kFitnessUnlocked) ?? false;
  }

  static Future<void> unlockFitness() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFitnessUnlocked, true);
    await prefs.setBool(_kFitnessEnabled, true);
  }

  static Future<bool> isFitnessEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kFitnessEnabled) ?? false;
  }

  static Future<void> setFitnessEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFitnessEnabled, enabled);
  }

  static Future<bool> isHapticsEnabled() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kHapticsEnabled) ?? true;
  }

  static Future<void> setHapticsEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHapticsEnabled, enabled);
  }

  static Future<bool> isSatelliteMap() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kSatelliteMap) ?? false;
  }

  static Future<void> setSatelliteMap(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kSatelliteMap, enabled);
  }

  static Future<int> getRefreshRateHz() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kRefreshRateHz) ?? 120;
  }

  static Future<void> setRefreshRateHz(int hz) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kRefreshRateHz, hz);
  }

  static Future<String?> getThemeId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kThemeId);
  }

  static Future<void> setThemeId(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeId, id);
  }

  static Future<String> getLogoId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kLogoId) ?? '13';
  }

  static Future<void> setLogoId(String id) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLogoId, id);
  }

  static Future<void> saveActiveSession({
    required String roomCode,
    required String playerId,
    required String nickname,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kActiveRoomCode, roomCode);
    await prefs.setString(_kActivePlayerId, playerId);
    await prefs.setString(_kActivePlayerName, nickname);
  }

  static Future<({String roomCode, String playerId, String nickname})?>
      getActiveSession() async {
    final prefs = await SharedPreferences.getInstance();
    final roomCode = prefs.getString(_kActiveRoomCode);
    final playerId = prefs.getString(_kActivePlayerId);
    final nickname = prefs.getString(_kActivePlayerName);
    if (roomCode == null ||
        roomCode.isEmpty ||
        playerId == null ||
        playerId.isEmpty ||
        nickname == null ||
        nickname.isEmpty) {
      return null;
    }
    return (roomCode: roomCode, playerId: playerId, nickname: nickname);
  }

  static Future<void> clearActiveSession() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kActiveRoomCode);
    await prefs.remove(_kActivePlayerId);
    await prefs.remove(_kActivePlayerName);
  }

  static Future<bool> isOnboardingComplete() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_kOnboardingComplete) ?? false;
  }

  static Future<void> setOnboardingComplete(bool done) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kOnboardingComplete, done);
  }

  static Future<void> saveOnboardingProfile({
    required String nickname,
    required DateTime birthDate,
    required int age,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = nickname.trim().isEmpty ? 'Shadow' : nickname.trim();
    await prefs.setString(_kNickname, clean);
    await prefs.setString(_kBirthDateIso, birthDate.toIso8601String());
    await prefs.setInt(_kAge, age);
  }

  static Future<String> saveNickname(String nickname) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = nickname.trim().isEmpty ? 'Shadow' : nickname.trim();
    await prefs.setString(_kNickname, clean);
    unawaited(AuthService.syncNow());
    return clean;
  }
}
