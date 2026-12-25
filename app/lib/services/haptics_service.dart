import 'package:vibration/vibration.dart';

import 'stats_service.dart';

class HapticsService {
  static Future<void> pingDrop() async {
    await _vibratePattern([0, 120, 80, 120]);
  }

  static Future<void> zoneShrink() async {
    await _vibratePattern([0, 300]);
  }

  static Future<void> outOfBoundsWarning() async {
    await _vibratePattern([0, 140, 70, 140, 70, 220]);
  }

  static Future<void> _vibratePattern(List<int> pattern) async {
    try {
      final enabled = await StatsService.isHapticsEnabled();
      if (!enabled) return;
      final hasVibrator = await Vibration.hasVibrator();
      if (!hasVibrator) return;
      await Vibration.vibrate(pattern: pattern);
    } catch (_) {
      // Ignore on unsupported platforms or headless tests.
    }
  }
}
