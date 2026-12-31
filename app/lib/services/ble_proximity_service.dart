import 'package:flutter/services.dart';

/// On-demand, low-battery BLE proximity helper for ShadowTag's Hybrid 3-Tier
/// Tag System. Advertising runs only for active Runners; scanning runs only
/// for ~3s when a Hunter taps "CLAIM TAG".
class BleProximityService {
  static const _channel = MethodChannel('com.shadowtag.app/ble');

  static Future<bool> startAdvertising(String roomCode) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'startAdvertising',
        {'roomCode': roomCode},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> stopAdvertising() async {
    try {
      await _channel.invokeMethod<bool>('stopAdvertising');
    } catch (_) {}
  }

  /// Scans for an arm's-reach (~2–4 m) ShadowTag Runner beacon in [roomCode].
  /// Returns `available: false` gracefully if Bluetooth is OFF or denied.
  static Future<({bool available, bool found, int rssi})> scanNearby(
    String roomCode, {
    int timeoutMs = 3000,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'scanNearby',
        {'roomCode': roomCode, 'timeoutMs': timeoutMs},
      );
      if (res == null) return (available: false, found: false, rssi: -999);
      return (
        available: res['available'] == true,
        found: res['found'] == true,
        rssi: (res['rssi'] as num?)?.toInt() ?? -999,
      );
    } catch (_) {
      return (available: false, found: false, rssi: -999);
    }
  }
}
