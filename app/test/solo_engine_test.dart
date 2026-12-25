import 'package:flutter_test/flutter_test.dart';
import 'package:shadowtag/config.dart';
import 'package:shadowtag/services/geo_math.dart';
import 'package:shadowtag/services/update_service.dart';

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
    });
  });
}
