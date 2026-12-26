import 'package:flutter_test/flutter_test.dart';
import 'package:shadowtag/config.dart';
import 'package:shadowtag/services/auth_service.dart';
import 'package:shadowtag/services/game_engine.dart';
import 'package:shadowtag/services/geo_math.dart';
import 'package:shadowtag/services/stats_service.dart';
import 'package:shadowtag/services/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('Config & Models', () {
    test('buildRoomWebSocketUri normalizes https and trailing slashes', () {
      final uri = buildRoomWebSocketUri(
        'https://shadowtag-worker.demo.workers.dev/',
        'ab12cd',
      );
      expect(
        uri.toString(),
        'wss://shadowtag-worker.demo.workers.dev/room/AB12CD/ws',
      );
    });
  });

  group('Geo Math & Update Service', () {
    test('scalePolygon shrinks custom zone inward toward its centroid', () {
      const square = [
        (0.0, 0.0),
        (0.0, 10.0),
        (10.0, 10.0),
        (10.0, 0.0),
      ];
      final shrunk = scalePolygon(square, 0.5);
      expect(shrunk.length, 4);
      expect(shrunk[0].$1, closeTo(2.5, 1e-6));
      expect(shrunk[0].$2, closeTo(2.5, 1e-6));
      expect(shrunk[2].$1, closeTo(7.5, 1e-6));
      expect(shrunk[2].$2, closeTo(7.5, 1e-6));
    });

    test('UpdateService.isNewerVersion compares semver tags cleanly', () {
      expect(UpdateService.isNewerVersion('v1.0.1', 'v1.0.0'), isTrue);
      expect(UpdateService.isNewerVersion('v1.1.0', 'v1.0.9'), isTrue);
      expect(UpdateService.isNewerVersion('v1.0.0', 'v1.0.0'), isFalse);
      expect(UpdateService.isNewerVersion('v0.9.9', 'v1.0.0'), isFalse);
      expect(UpdateService.isNewerVersion('v2.0.0⚡', 'v2.0.0🧨'), isTrue);
      expect(UpdateService.isNewerVersion('v2.0.0🧨', 'v2.0.0🧨'), isFalse);
      expect(UpdateService.buildSafeUserAgent('v2.0.0🧨'), 'ShadowTag/v2.0.0');
      expect(UpdateService.buildSafeUserAgent('v3.0.0💎'), 'ShadowTag/v3.0.0');
    });

    test('enqueueCoalesced keeps latest location while preserving actions', () {
      final queue = <Map<String, dynamic>>[];
      WorkerGameController.enqueueCoalesced(queue, {'type': 'location_update', 'lat': 1, 'lng': 1});
      WorkerGameController.enqueueCoalesced(queue, {'type': 'use_item', 'item': 'ghost_cloak'});
      WorkerGameController.enqueueCoalesced(queue, {'type': 'location_update', 'lat': 2, 'lng': 2});
      WorkerGameController.enqueueCoalesced(queue, {'type': 'tag_by_code', 'tagCode': '123456'});

      expect(queue.length, 3);
      expect(queue.where((m) => m['type'] == 'location_update').length, 1);
      expect(queue.firstWhere((m) => m['type'] == 'location_update')['lat'], 2);
      expect(queue.any((m) => m['type'] == 'use_item'), isTrue);
      expect(queue.any((m) => m['type'] == 'tag_by_code'), isTrue);
    });

    test('AuthService OTP validation and local changePassword validation',
        () async {
      SharedPreferences.setMockInitialValues({});
      final badOtpReq = await AuthService.requestPasswordOtp(email: 'invalid');
      expect(badOtpReq.$1, isFalse);

      final shortOtpReset = await AuthService.resetPasswordWithOtp(
        email: 'player@gmail.com',
        otp: '123',
        newPassword: 'newpassword',
      );
      expect(shortOtpReset.ok, isFalse);

      final signedOutChange = await AuthService.changePassword(
        currentPassword: 'oldpass',
        newPassword: 'newpassword',
      );
      expect(signedOutChange.ok, isFalse);
    });

    test('First-launch username is saved and preserved across offline login',
        () async {
      SharedPreferences.setMockInitialValues({});
      await StatsService.saveOnboardingProfile(
        nickname: 'Sriram',
        birthDate: DateTime(2010, 5, 1),
        age: 16,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('shadowtag_nickname'), 'Sriram');

      final saved = await StatsService.saveNickname('  PhantomX  ');
      expect(saved, 'PhantomX');
      expect(prefs.getString('shadowtag_nickname'), 'PhantomX');
    });
  });
}
