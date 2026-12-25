import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'stats_service.dart';

class AuthAccount {
  final String id;
  final String email;
  final String nickname;
  final String token;

  const AuthAccount({
    required this.id,
    required this.email,
    required this.nickname,
    required this.token,
  });
}

class AuthResult {
  final bool ok;
  final String? error;
  final AuthAccount? account;
  final String? recoveryCode;

  const AuthResult({
    required this.ok,
    this.error,
    this.account,
    this.recoveryCode,
  });
}

class AuthService {
  static const _kToken = 'shadowtag_auth_token';
  static const _kEmail = 'shadowtag_auth_email';
  static const _kUserId = 'shadowtag_auth_user_id';
  static const _kNickname = 'shadowtag_nickname';

  static Future<AuthAccount?> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_kToken);
    final email = prefs.getString(_kEmail);
    final id = prefs.getString(_kUserId);
    final nickname = prefs.getString(_kNickname) ?? 'Shadow';
    if (token == null || token.isEmpty || email == null || id == null) {
      return null;
    }
    return AuthAccount(id: id, email: email, nickname: nickname, token: token);
  }

  static Future<void> _saveSession(
    String token,
    Map<String, dynamic> user,
    Map<String, dynamic>? stats,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kToken, token);
    await prefs.setString(_kEmail, user['email'] as String);
    await prefs.setString(_kUserId, user['id'] as String);
    final nick = user['nickname'] as String?;
    if (nick != null && nick.isNotEmpty) {
      await prefs.setString(_kNickname, nick);
    }
    if (stats != null) {
      await StatsService.applyRemoteStats(stats);
    }
  }

  static Future<AuthResult> signUp({
    required String email,
    required String password,
    required String nickname,
  }) async {
    return _authPost('/auth/signup', {
      'email': email.trim(),
      'password': password,
      'nickname': nickname.trim(),
    });
  }

  static Future<AuthResult> login({
    required String email,
    required String password,
  }) async {
    return _authPost('/auth/login', {
      'email': email.trim(),
      'password': password,
    });
  }

  static Future<AuthResult> resetPassword({
    required String email,
    required String recoveryCode,
    required String newPassword,
  }) async {
    return _authPost('/auth/reset-password', {
      'email': email.trim(),
      'recoveryCode': recoveryCode.trim(),
      'newPassword': newPassword,
    });
  }

  static Future<(bool ok, String? code, String? error)>
      regenerateRecoveryCode() async {
    final session = await loadSession();
    if (session == null) return (false, null, 'Not signed in.');
    try {
      final res = await _sendJson(
        'POST',
        '/auth/recovery-code',
        token: session.token,
      );
      if (res.$1 >= 200 && res.$1 < 300) {
        final code = res.$2['recoveryCode'] as String?;
        return (code != null && code.isNotEmpty, code, null);
      }
      return (false, null, res.$2['error'] as String? ?? 'Request failed');
    } catch (_) {
      return (false, null, 'Connection error');
    }
  }

  static Future<AuthResult> _authPost(
    String path,
    Map<String, dynamic> body,
  ) async {
    try {
      final res = await _sendJson('POST', path, body: body);
      if (res.$1 >= 200 && res.$1 < 300) {
        final data = res.$2;
        final token = data['token'] as String;
        final user = data['user'] as Map<String, dynamic>;
        final stats = data['stats'] as Map<String, dynamic>?;
        await _saveSession(token, user, stats);
        return AuthResult(
          ok: true,
          recoveryCode: data['recoveryCode'] as String?,
          account: AuthAccount(
            id: user['id'] as String,
            email: user['email'] as String,
            nickname: user['nickname'] as String? ?? 'Shadow',
            token: token,
          ),
        );
      }
      return AuthResult(
        ok: false,
        error: res.$2['error'] as String? ?? 'Request failed',
      );
    } catch (e) {
      return AuthResult(ok: false, error: 'Connection error');
    }
  }

  static Future<void> logout() async {
    final session = await loadSession();
    if (session != null) {
      try {
        await _sendJson('POST', '/auth/logout', token: session.token);
      } catch (_) {
        // Clear local session even if offline.
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kEmail);
    await prefs.remove(_kUserId);
  }

  /// Syncs local stats & nickname with the user's account and pulls merged totals.
  static Future<bool> syncNow() async {
    final session = await loadSession();
    if (session == null) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stats = await StatsService.load();
      final unlocked = await StatsService.isFitnessUnlocked();
      final enabled = await StatsService.isFitnessEnabled();
      final nick = prefs.getString(_kNickname) ?? session.nickname;

      final res = await _sendJson(
        'PUT',
        '/profile/sync',
        token: session.token,
        body: {
          'nickname': nick,
          'matchesPlayed': stats.matchesPlayed,
          'wins': stats.wins,
          'bestSurvivalSeconds': stats.bestSurvivalSeconds,
          'totalDistanceMeters': stats.totalDistanceMeters,
          'totalCalories': stats.totalCalories,
          'fitnessUnlocked': unlocked,
          'fitnessEnabled': enabled,
        },
      );
      if (res.$1 >= 200 && res.$1 < 300) {
        final remoteStats = res.$2['stats'] as Map<String, dynamic>?;
        final remoteUser = res.$2['user'] as Map<String, dynamic>?;
        if (remoteStats != null) {
          await StatsService.applyRemoteStats(remoteStats);
        }
        final remoteNick = remoteUser?['nickname'] as String?;
        if (remoteNick != null && remoteNick.isNotEmpty) {
          await prefs.setString(_kNickname, remoteNick);
        }
        return true;
      }
    } catch (_) {
      // Offline fallback: stats remain saved locally.
    }
    return false;
  }

  static Future<(int, Map<String, dynamic>)> _sendJson(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final uri = Uri.parse('$workerHttpBaseUrl$path');
      final req = await client.openUrl(method, uri);
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (token != null && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        req.write(jsonEncode(body));
      }
      final resp = await req.close();
      final text = await resp.transform(utf8.decoder).join();
      final map = text.isNotEmpty
          ? jsonDecode(text) as Map<String, dynamic>
          : <String, dynamic>{};
      return (resp.statusCode, map);
    } finally {
      client.close(force: true);
    }
  }
}
