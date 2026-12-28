import 'package:shared_preferences/shared_preferences.dart';

import '../config.dart';
import 'update_service.dart';

enum UpdateStoragePolicy {
  migrate('migrate', 'Keep'),
  resetStats('reset_stats', 'Reset'),
  wipeAll('wipe_all', 'Wipe');

  final String wire;
  final String label;
  const UpdateStoragePolicy(this.wire, this.label);

  static UpdateStoragePolicy fromWire(String? value) {
    switch (value) {
      case 'reset_stats':
        return UpdateStoragePolicy.resetStats;
      case 'wipe_all':
        return UpdateStoragePolicy.wipeAll;
      case 'migrate':
      default:
        return UpdateStoragePolicy.migrate;
    }
  }
}

class StorageManager {
  static const _kStorageVersion = 'shadowtag_storage_version';
  static const _kUpdatePolicy = 'shadowtag_update_policy';
  static const _kLastMigration = 'shadowtag_last_migration';

  static const _statKeys = [
    'shadowtag_stats_matches',
    'shadowtag_stats_wins',
    'shadowtag_stats_best_survival',
    'shadowtag_stats_distance_m',
    'shadowtag_stats_calories',
  ];

  /// Runs automatically on app launch.
  /// If [appStorageVersion] changed since the last launch, applies the chosen
  /// [UpdateStoragePolicy] to migrate, reset, or wipe stored data.
  static Future<String?> checkAndHandleUpdate({
    int currentVersion = appStorageVersion,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final savedVersion = prefs.getInt(_kStorageVersion);
    final policy = UpdateStoragePolicy.fromWire(prefs.getString(_kUpdatePolicy));

    // First install: stamp the current version.
    if (savedVersion == null) {
      await prefs.setInt(_kStorageVersion, currentVersion);
      return null;
    }

    // No upgrade needed (including downgrades): keep existing data safe.
    if (currentVersion <= savedVersion) {
      return null;
    }

    // Clean up all leftover cached/temp files from previous versions while keeping stats & account.
    try {
      await UpdateService.clearAllCachedFiles();
    } catch (_) {}

    String summary;
    switch (policy) {
      case UpdateStoragePolicy.wipeAll:
        await prefs.clear();
        await prefs.setString(_kUpdatePolicy, policy.wire);
        summary = 'Data wiped (v$savedVersion → v$currentVersion)';
        break;
      case UpdateStoragePolicy.resetStats:
        for (final key in _statKeys) {
          await prefs.remove(key);
        }
        summary = 'Stats reset (v$savedVersion → v$currentVersion)';
        break;
      case UpdateStoragePolicy.migrate:
        summary = 'Data migrated (v$savedVersion → v$currentVersion)';
        break;
    }

    await prefs.setInt(_kStorageVersion, currentVersion);
    await prefs.setString(_kLastMigration, summary);
    return summary;
  }

  static Future<UpdateStoragePolicy> getPolicy() async {
    final prefs = await SharedPreferences.getInstance();
    return UpdateStoragePolicy.fromWire(prefs.getString(_kUpdatePolicy));
  }

  static Future<void> setPolicy(UpdateStoragePolicy policy) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUpdatePolicy, policy.wire);
  }

  static Future<int> getSavedVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_kStorageVersion) ?? appStorageVersion;
  }

  static Future<int> getKeyCount() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getKeys().length;
  }

  static Future<String?> getLastMigration() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kLastMigration);
  }

  static Future<void> wipeAllData() async {
    final prefs = await SharedPreferences.getInstance();
    // Read policy before clearing, then restore it after so the app remembers
    // the user's preferred storage policy (migrate/reset_stats/wipeAll) across wipes.
    final policy = prefs.getString(_kUpdatePolicy);
    await prefs.clear();
    await prefs.setInt(_kStorageVersion, appStorageVersion);
    // Always re-establish a default policy after a full wipe; if a policy existed
    // before, restore it so the app's migration behavior is consistent.
    if (policy != null) {
      await prefs.setString(_kUpdatePolicy, policy);
    } else {
      // No prior policy: default to migrate so stored data can be carried forward
      // if the user later enables migration.
      await prefs.setString(_kUpdatePolicy, UpdateStoragePolicy.migrate.wire);
    }
  }
}
