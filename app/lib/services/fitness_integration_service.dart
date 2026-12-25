import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'stats_service.dart';

enum FitnessAppProvider {
  healthConnect(
    id: 'health_connect',
    name: 'Health Connect',
    subtitle: 'Saves runs, km & calories automatically after matches',
    packageName: 'com.google.android.apps.healthdata',
  ),
  adidasRunning(
    id: 'adidas_running',
    name: 'Adidas Running',
    subtitle: 'Syncs via Health Connect (link in Adidas Partner Accounts)',
    packageName: 'com.runtastic.android',
  );

  final String id;
  final String name;
  final String subtitle;
  final String packageName;

  const FitnessAppProvider({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.packageName,
  });
}

class FitnessIntegrationService {
  static const _channel = MethodChannel('com.shadowtag.app/fitness');
  static const _kConnectedApps = 'shadowtag_connected_fitness_apps';

  static Future<Set<String>> getConnectedIds() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getStringList(_kConnectedApps) ?? const []).toSet();
  }

  static Future<bool> setConnected(
    FitnessAppProvider provider,
    bool connect,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final current = (prefs.getStringList(_kConnectedApps) ?? const []).toSet();
    if (connect) {
      if (provider == FitnessAppProvider.healthConnect ||
          provider == FitnessAppProvider.adidasRunning) {
        final ok = await requestHealthConnectPermissions();
        if (!ok) return false;
      }
      current.add(provider.id);
      await StatsService.unlockFitness();
      await StatsService.setFitnessEnabled(true);
      // Enabling Adidas Running also enables Health Connect so runs bridge automatically.
      if (provider == FitnessAppProvider.adidasRunning) {
        current.add(FitnessAppProvider.healthConnect.id);
      }
    } else {
      current.remove(provider.id);
      if (provider == FitnessAppProvider.healthConnect) {
        current.remove(FitnessAppProvider.adidasRunning.id);
      }
    }
    await prefs.setStringList(_kConnectedApps, current.toList());
    return true;
  }

  static Future<bool> isInstalled(FitnessAppProvider provider) async {
    try {
      final res = await _channel.invokeMethod<bool>('isAppInstalled', {
        'packageName': provider.packageName,
      });
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> openApp(FitnessAppProvider provider) async {
    try {
      await _channel.invokeMethod<bool>('openFitnessApp', {
        'packageName': provider.packageName,
      });
    } catch (_) {
      // Unsupported platform or headless test.
    }
  }

  static Future<bool> hasHealthConnectPermissions() async {
    try {
      final res =
          await _channel.invokeMethod<bool>('hasHealthConnectPermissions');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestHealthConnectPermissions() async {
    try {
      final res = await _channel
          .invokeMethod<bool>('requestHealthConnectPermissions');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> recordHealthConnectWorkout({
    required int startMs,
    required int endMs,
    required double distanceMeters,
    required double calories,
  }) async {
    if (!await StatsService.isFitnessEnabled()) return false;
    final connected = await getConnectedIds();
    if (!connected.contains(FitnessAppProvider.healthConnect.id) &&
        !connected.contains(FitnessAppProvider.adidasRunning.id)) {
      return false;
    }
    try {
      final res = await _channel.invokeMethod<bool>(
        'recordHealthConnectWorkout',
        {
          'startMs': startMs,
          'endMs': endMs,
          'distanceMeters': distanceMeters.isFinite && distanceMeters > 0
              ? distanceMeters
              : 0.0,
          'calories': calories.isFinite && calories > 0 ? calories : 0.0,
        },
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> shareWorkout({
    required int durationSeconds,
    required double distanceMeters,
    required double calories,
  }) async {
    final safeSecs = durationSeconds < 0 ? 0 : durationSeconds;
    final safeDist = distanceMeters.isFinite && distanceMeters > 0
        ? distanceMeters
        : 0.0;
    final safeCal = calories.isFinite && calories > 0 ? calories : 0.0;
    final mins = safeSecs ~/ 60;
    final secs = (safeSecs % 60).toString().padLeft(2, '0');
    final km = (safeDist / 1000).toStringAsFixed(2);
    final kcal = safeCal.round();
    final summary = 'ShadowTag Run · $km km · $kcal kcal · $mins:$secs';
    try {
      await _channel.invokeMethod<bool>('shareWorkout', {'text': summary});
    } catch (_) {
      // Unsupported platform or headless test.
    }
  }
}
