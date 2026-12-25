import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shadowtag/services/storage_manager.dart';

void main() {
  test('resets stats when storage version increases under resetStats policy',
      () async {
    SharedPreferences.setMockInitialValues({
      'shadowtag_storage_version': 1,
      'shadowtag_update_policy': 'reset_stats',
      'shadowtag_stats_matches': 12,
      'shadowtag_stats_wins': 5,
      'shadowtag_nickname': 'Shadow',
    });

    final summary = await StorageManager.checkAndHandleUpdate(currentVersion: 2);
    expect(summary, contains('Stats reset'));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('shadowtag_storage_version'), 2);
    expect(prefs.getInt('shadowtag_stats_matches'), isNull);
    expect(prefs.getString('shadowtag_nickname'), 'Shadow');
  });

  test('wipes all data when storage version increases under wipeAll policy',
      () async {
    SharedPreferences.setMockInitialValues({
      'shadowtag_storage_version': 1,
      'shadowtag_update_policy': 'wipe_all',
      'shadowtag_stats_matches': 12,
      'shadowtag_nickname': 'Shadow',
    });

    final summary = await StorageManager.checkAndHandleUpdate(currentVersion: 2);
    expect(summary, contains('Data wiped'));

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('shadowtag_storage_version'), 2);
    expect(prefs.getString('shadowtag_nickname'), isNull);
    expect(prefs.getString('shadowtag_update_policy'), 'wipe_all');
  });
}
