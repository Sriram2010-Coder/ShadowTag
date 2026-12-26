import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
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
  static const _kLocalAccounts = 'shadowtag_local_accounts_v1';
  static const _recoveryAlphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String _randomHex(int bytesLen) {
    final r = Random.secure();
    final bytes = List<int>.generate(bytesLen, (_) => r.nextInt(256));
    return bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  }

  static String _generateRecoveryCode() {
    final r = Random.secure();
    final chars = List<String>.generate(
      8,
      (_) => _recoveryAlphabet[r.nextInt(_recoveryAlphabet.length)],
    ).join();
    return '${chars.substring(0, 4)}-${chars.substring(4, 8)}';
  }

  static String _normalizeCode(String raw) =>
      raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');

  static String _hashSecret(String secret, String salt) {
    return sha256.convert(utf8.encode('$salt::$secret')).toString();
  }

  static Future<Map<String, dynamic>> _loadLocalAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kLocalAccounts);
    if (raw == null || raw.isEmpty) return <String, dynamic>{};
    try {
      return jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  static Future<void> _saveLocalAccounts(Map<String, dynamic> map) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLocalAccounts, jsonEncode(map));
  }

  static Future<void> _cacheLocalCredentials({
    required String id,
    required String email,
    required String nickname,
    required String password,
    String? recoveryCode,
  }) async {
    final accounts = await _loadLocalAccounts();
    final key = email.trim().toLowerCase();
    final existing = accounts[key] is Map<String, dynamic>
        ? accounts[key] as Map<String, dynamic>
        : <String, dynamic>{};
    final salt = _randomHex(16);
    final updated = <String, dynamic>{
      ...existing,
      'id': id,
      'email': key,
      'nickname': nickname.trim().isEmpty ? 'Shadow' : nickname.trim(),
      'passSalt': salt,
      'passHash': _hashSecret(password, salt),
    };
    if (recoveryCode != null && recoveryCode.isNotEmpty) {
      final recSalt = _randomHex(16);
      updated['recSalt'] = recSalt;
      updated['recHash'] = _hashSecret(_normalizeCode(recoveryCode), recSalt);
    }
    accounts[key] = updated;
    await _saveLocalAccounts(accounts);
  }

  static Future<void> _cacheLocalRecoveryCode({
    required String id,
    required String email,
    required String nickname,
    required String recoveryCode,
  }) async {
    final accounts = await _loadLocalAccounts();
    final key = email.trim().toLowerCase();
    final existing = accounts[key] is Map<String, dynamic>
        ? accounts[key] as Map<String, dynamic>
        : <String, dynamic>{};
    final recSalt = _randomHex(16);
    existing['id'] = id;
    existing['email'] = key;
    existing['nickname'] = nickname;
    existing['recSalt'] = recSalt;
    existing['recHash'] = _hashSecret(_normalizeCode(recoveryCode), recSalt);
    accounts[key] = existing;
    await _saveLocalAccounts(accounts);
  }

  static Future<AuthAccount?> loadSession() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString(_kToken);
    final email = prefs.getString(_kEmail);
    final id = prefs.getString(_kUserId);
    final nickname = prefs.getString(_kNickname) ?? 'Shadow';
    if (token == null ||
        token.isEmpty ||
        email == null ||
        email.isEmpty ||
        id == null ||
        id.isEmpty) {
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
    final nick = (user['nickname'] as String? ?? '').trim();
    final localNick = (prefs.getString(_kNickname) ?? '').trim();
    final keepCustomLocal = localNick.isNotEmpty &&
        localNick != 'Shadow' &&
        (nick.isEmpty || nick == 'Shadow');
    if (keepCustomLocal && !token.startsWith('offline_')) {
      unawaited(syncNow());
    } else if (!keepCustomLocal && nick.isNotEmpty) {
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
    final cleanEmail = email.trim().toLowerCase();
    final cleanNick = nickname.trim().isEmpty ? 'Shadow' : nickname.trim();
    if (!cleanEmail.contains('@')) {
      return const AuthResult(ok: false, error: 'Enter a valid email address.');
    }
    if (password.length < 6) {
      return const AuthResult(
        ok: false,
        error: 'Password must be at least 6 characters.',
      );
    }

    final online = await _authPost('/auth/signup', {
      'email': cleanEmail,
      'password': password,
      'nickname': cleanNick,
    });
    if (online.ok && online.account != null) {
      await _cacheLocalCredentials(
        id: online.account!.id,
        email: cleanEmail,
        nickname: online.account!.nickname,
        password: password,
        recoveryCode: online.recoveryCode,
      );
      return online;
    }
    if (online.error != 'Network unreachable') {
      return online;
    }

    // Offline local account creation
    final accounts = await _loadLocalAccounts();
    if (accounts.containsKey(cleanEmail)) {
      return const AuthResult(
        ok: false,
        error: 'Email already exists on this device.',
      );
    }
    final id = 'local_${_randomHex(8)}';
    final recoveryCode = _generateRecoveryCode();
    await _cacheLocalCredentials(
      id: id,
      email: cleanEmail,
      nickname: cleanNick,
      password: password,
      recoveryCode: recoveryCode,
    );
    final token = 'offline_${_randomHex(16)}';
    await _saveSession(
      token,
      {'id': id, 'email': cleanEmail, 'nickname': cleanNick},
      null,
    );
    return AuthResult(
      ok: true,
      recoveryCode: recoveryCode,
      account: AuthAccount(
        id: id,
        email: cleanEmail,
        nickname: cleanNick,
        token: token,
      ),
    );
  }

  static Future<AuthResult> login({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final online = await _authPost('/auth/login', {
      'email': cleanEmail,
      'password': password,
    });
    if (online.ok && online.account != null) {
      await _cacheLocalCredentials(
        id: online.account!.id,
        email: cleanEmail,
        nickname: online.account!.nickname,
        password: password,
      );
      return online;
    }
    if (online.error != 'Network unreachable') {
      return online;
    }

    // Offline local login
    final accounts = await _loadLocalAccounts();
    final entry = accounts[cleanEmail] as Map<String, dynamic>?;
    if (entry == null) {
      return const AuthResult(ok: false, error: 'Invalid email or password.');
    }
    final hash = _hashSecret(password, entry['passSalt'] as String? ?? '');
    if (hash != entry['passHash']) {
      return const AuthResult(ok: false, error: 'Invalid email or password.');
    }
    final id = entry['id'] as String;
    final nick = entry['nickname'] as String? ?? 'Shadow';
    final token = 'offline_${_randomHex(16)}';
    await _saveSession(token, {'id': id, 'email': cleanEmail, 'nickname': nick}, null);
    return AuthResult(
      ok: true,
      account: AuthAccount(id: id, email: cleanEmail, nickname: nick, token: token),
    );
  }

  static Future<AuthResult> resetPassword({
    required String email,
    required String recoveryCode,
    required String newPassword,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final normCode = _normalizeCode(recoveryCode);
    if (normCode.length != 8) {
      return const AuthResult(
        ok: false,
        error: 'Enter your 8-character recovery key (XXXX-XXXX).',
      );
    }
    if (newPassword.length < 6) {
      return const AuthResult(
        ok: false,
        error: 'New password must be at least 6 characters.',
      );
    }

    final online = await _authPost('/auth/reset-password', {
      'email': cleanEmail,
      'recoveryCode': recoveryCode.trim(),
      'newPassword': newPassword,
    });
    if (online.ok && online.account != null) {
      await _cacheLocalCredentials(
        id: online.account!.id,
        email: cleanEmail,
        nickname: online.account!.nickname,
        password: newPassword,
        recoveryCode: online.recoveryCode,
      );
      return online;
    }
    if (online.error != 'Network unreachable') {
      return online;
    }

    // Offline local password reset
    final accounts = await _loadLocalAccounts();
    final entry = accounts[cleanEmail] as Map<String, dynamic>?;
    if (entry == null) {
      return const AuthResult(ok: false, error: 'Invalid email or recovery key.');
    }
    final expected = entry['recHash'] as String? ?? '';
    final recSalt = entry['recSalt'] as String? ?? '';
    if (_hashSecret(normCode, recSalt) != expected) {
      return const AuthResult(ok: false, error: 'Invalid email or recovery key.');
    }
    final id = entry['id'] as String;
    final nick = entry['nickname'] as String? ?? 'Shadow';
    final nextCode = _generateRecoveryCode();
    await _cacheLocalCredentials(
      id: id,
      email: cleanEmail,
      nickname: nick,
      password: newPassword,
      recoveryCode: nextCode,
    );
    final token = 'offline_${_randomHex(16)}';
    await _saveSession(token, {'id': id, 'email': cleanEmail, 'nickname': nick}, null);
    return AuthResult(
      ok: true,
      recoveryCode: nextCode,
      account: AuthAccount(id: id, email: cleanEmail, nickname: nick, token: token),
    );
  }

  static Future<(bool ok, String? error)> requestPasswordOtp({
    required String email,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    if (!cleanEmail.contains('@')) {
      return (false, 'Enter a valid email address.');
    }
    try {
      final res = await _sendJson(
        'POST',
        '/auth/forgot-password',
        body: {'email': cleanEmail},
      );
      if (res.$1 >= 200 && res.$1 < 300) {
        return (true, null);
      }
      return (
        false,
        res.$2['error'] as String? ?? 'Could not send verification code.',
      );
    } on SocketException {
      return (false, 'Connect to the internet to receive an email code.');
    } on TimeoutException {
      return (false, 'Server timed out. Please try again.');
    } catch (_) {
      return (false, 'Could not reach server to send code.');
    }
  }

  static Future<AuthResult> resetPasswordWithOtp({
    required String email,
    required String otp,
    required String newPassword,
  }) async {
    final cleanEmail = email.trim().toLowerCase();
    final digits = otp.trim().replaceAll(RegExp(r'[^0-9]'), '');
    if (!cleanEmail.contains('@')) {
      return const AuthResult(ok: false, error: 'Enter a valid email address.');
    }
    if (digits.length != 6) {
      return const AuthResult(
        ok: false,
        error: 'Enter the 6-digit code sent to your email.',
      );
    }
    if (newPassword.length < 6) {
      return const AuthResult(
        ok: false,
        error: 'New password must be at least 6 characters.',
      );
    }

    final online = await _authPost('/auth/reset-with-otp', {
      'email': cleanEmail,
      'otp': digits,
      'newPassword': newPassword,
    });
    if (online.ok && online.account != null) {
      await _cacheLocalCredentials(
        id: online.account!.id,
        email: cleanEmail,
        nickname: online.account!.nickname,
        password: newPassword,
        recoveryCode: online.recoveryCode,
      );
      return online;
    }
    if (online.error == 'Network unreachable') {
      return const AuthResult(
        ok: false,
        error: 'Connect to the internet to verify your email code.',
      );
    }
    return online;
  }

  static Future<AuthResult> changePassword({
    required String currentPassword,
    required String newPassword,
  }) async {
    final session = await loadSession();
    if (session == null) {
      return const AuthResult(ok: false, error: 'Not signed in.');
    }
    if (currentPassword.isEmpty) {
      return const AuthResult(ok: false, error: 'Enter your current password.');
    }
    if (newPassword.length < 6) {
      return const AuthResult(
        ok: false,
        error: 'New password must be at least 6 characters.',
      );
    }

    if (!session.token.startsWith('offline_')) {
      try {
        final res = await _sendJson(
          'POST',
          '/auth/change-password',
          token: session.token,
          body: {
            'currentPassword': currentPassword,
            'newPassword': newPassword,
          },
        );
        if (res.$1 >= 200 && res.$1 < 300) {
          final data = res.$2;
          final token = data['token'] as String;
          final user = data['user'] as Map<String, dynamic>;
          final stats = data['stats'] as Map<String, dynamic>?;
          final recCode = data['recoveryCode'] as String?;
          await _saveSession(token, user, stats);
          await _cacheLocalCredentials(
            id: user['id'] as String,
            email: user['email'] as String,
            nickname: user['nickname'] as String? ?? session.nickname,
            password: newPassword,
            recoveryCode: recCode,
          );
          return AuthResult(
            ok: true,
            recoveryCode: recCode,
            account: AuthAccount(
              id: user['id'] as String,
              email: user['email'] as String,
              nickname: user['nickname'] as String? ?? session.nickname,
              token: token,
            ),
          );
        }
        return AuthResult(
          ok: false,
          error: res.$2['error'] as String? ?? 'Could not update password.',
        );
      } on SocketException {
        return const AuthResult(
          ok: false,
          error: 'Connect to the internet to update your password.',
        );
      } on TimeoutException {
        return const AuthResult(
          ok: false,
          error: 'Server timed out. Please retry.',
        );
      } catch (_) {
        return const AuthResult(
          ok: false,
          error: 'Unexpected response while changing password.',
        );
      }
    }

    final accounts = await _loadLocalAccounts();
    final key = session.email.trim().toLowerCase();
    final entry = accounts[key] as Map<String, dynamic>?;
    if (entry == null) {
      return const AuthResult(ok: false, error: 'Account not found locally.');
    }
    final hash = _hashSecret(currentPassword, entry['passSalt'] as String? ?? '');
    if (hash != entry['passHash']) {
      return const AuthResult(
        ok: false,
        error: 'Current password is incorrect.',
      );
    }
    final nextCode = _generateRecoveryCode();
    await _cacheLocalCredentials(
      id: session.id,
      email: key,
      nickname: session.nickname,
      password: newPassword,
      recoveryCode: nextCode,
    );
    return AuthResult(ok: true, recoveryCode: nextCode, account: session);
  }

  static Future<(bool ok, String? code, String? error)>
      regenerateRecoveryCode() async {
    final session = await loadSession();
    if (session == null) return (false, null, 'Not signed in.');
    if (!session.token.startsWith('offline_')) {
      try {
        final res = await _sendJson(
          'POST',
          '/auth/recovery-code',
          token: session.token,
        );
        if (res.$1 >= 200 && res.$1 < 300) {
          final code = res.$2['recoveryCode'] as String?;
          if (code != null && code.isNotEmpty) {
            await _cacheLocalRecoveryCode(
              id: session.id,
              email: session.email,
              nickname: session.nickname,
              recoveryCode: code,
            );
            return (true, code, null);
          }
          return (false, null, 'Server returned an empty recovery key.');
        }
        return (
          false,
          null,
          res.$2['error'] as String? ?? 'Could not rotate recovery key (HTTP ${res.$1}).',
        );
      } catch (_) {
        return (false, null, 'Could not reach server to rotate recovery key.');
      }
    }

    // Offline-only account local recovery key rotation.
    final code = _generateRecoveryCode();
    await _cacheLocalRecoveryCode(
      id: session.id,
      email: session.email,
      nickname: session.nickname,
      recoveryCode: code,
    );
    return (true, code, null);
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
    } on SocketException {
      return const AuthResult(ok: false, error: 'Network unreachable');
    } on TimeoutException {
      return const AuthResult(ok: false, error: 'Network unreachable');
    } on HttpException {
      return const AuthResult(ok: false, error: 'Network unreachable');
    } catch (_) {
      return const AuthResult(ok: false, error: 'Unexpected server response.');
    }
  }

  static Future<void> logout() async {
    final session = await loadSession();
    if (session != null && !session.token.startsWith('offline_')) {
      try {
        await _sendJson('POST', '/auth/logout', token: session.token);
      } catch (_) {}
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kEmail);
    await prefs.remove(_kUserId);
    // Reset account-scoped stats/fitness so a subsequent sign-in never inherits them.
    await StatsService.resetStats();
    await prefs.remove('shadowtag_fitness_unlocked');
    await prefs.remove('shadowtag_fitness_enabled');
  }

  /// Permanently deletes the user's account and synced stats from the server
  /// and removes local credentials/stats from this device.
  static Future<(bool ok, String? error)> deleteAccount() async {
    final session = await loadSession();
    if (session == null) {
      return (false, 'No active signed-in account.');
    }
    if (!session.token.startsWith('offline_')) {
      try {
        final res = await _sendJson(
          'DELETE',
          '/auth/account',
          token: session.token,
        );
        if (res.$1 < 200 || res.$1 >= 300) {
          return (
            false,
            res.$2['error'] as String? ??
                'Could not delete cloud account (HTTP ${res.$1}).',
          );
        }
      } on SocketException {
        return (
          false,
          'Connect to the internet to delete your cloud account and stats.',
        );
      } on TimeoutException {
        return (
          false,
          'Timed out reaching server. Please retry when online.',
        );
      } catch (_) {
        return (false, 'Could not reach server to delete account.');
      }
    }

    final accounts = await _loadLocalAccounts();
    accounts.remove(session.email.trim().toLowerCase());
    await _saveLocalAccounts(accounts);

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kToken);
    await prefs.remove(_kEmail);
    await prefs.remove(_kUserId);
    await StatsService.resetStats();
    await prefs.remove('shadowtag_fitness_unlocked');
    await prefs.remove('shadowtag_fitness_enabled');
    return (true, null);
  }

  /// Syncs local stats & nickname with the user's account when online.
  static Future<bool> syncNow() async {
    final session = await loadSession();
    if (session == null || session.token.startsWith('offline_')) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final stats = await StatsService.load();
      final unlocked = await StatsService.isFitnessUnlocked();
      final enabled = await StatsService.isFitnessEnabled();
      final storedNick = (prefs.getString(_kNickname) ?? '').trim();
      final nick = storedNick.isNotEmpty ? storedNick : session.nickname;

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
      if (res.$1 == 401) {
        await prefs.remove(_kToken);
        await prefs.remove(_kEmail);
        await prefs.remove(_kUserId);
      }
      return false;
    } catch (_) {
      return false;
    }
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
      final req = await client
          .openUrl(method, uri)
          .timeout(const Duration(seconds: 10));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      if (token != null && token.isNotEmpty) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      }
      if (body != null) {
        req.write(jsonEncode(body));
      }
      final resp = await req.close().timeout(const Duration(seconds: 10));
      final text = await resp
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 10));
      final map = text.isNotEmpty
          ? jsonDecode(text) as Map<String, dynamic>
          : <String, dynamic>{};
      return (resp.statusCode, map);
    } finally {
      client.close(force: true);
    }
  }
}
