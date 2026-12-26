import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shadowtag/config.dart';
import 'package:shadowtag/services/game_engine.dart';
import 'package:shadowtag/services/geo_math.dart';
import 'package:shadowtag/services/update_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    UpdateService.setPlayStoreOverrideForTest(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('com.shadowtag.app/updater'),
      null,
    );
  });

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

    test('Play Store in-app update flow checks, tracks download, and completes',
        () async {
      const channel = MethodChannel('com.shadowtag.app/updater');
      var startedImmediateArg = true;
      var completedCalled = false;

      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'checkPlayUpdate':
            return <String, dynamic>{
              'available': true,
              'downloaded': false,
              'availableVersionCode': 46,
            };
          case 'startPlayUpdate':
            final args = (call.arguments as Map?)?.cast<String, dynamic>();
            startedImmediateArg = args?['immediate'] == true;
            return true;
          case 'completePlayUpdate':
            completedCalled = true;
            return true;
          default:
            return null;
        }
      });

      UpdateService.setPlayStoreOverrideForTest(true);
      final release = await UpdateService.checkForUpdate();
      expect(release, isNotNull);
      expect(release!.isPlayStoreUpdate, isTrue);
      expect(release.tagName, 'Build 46');

      await UpdateService.startBackgroundDownload(release);
      expect(startedImmediateArg, isFalse);
      expect(UpdateService.downloadState.value.isDownloading, isTrue);

      final codec = const StandardMethodCodec();
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.shadowtag.app/updater',
        codec.encodeMethodCall(
          const MethodCall('onPlayUpdateState', <String, dynamic>{
            'status': 'downloading',
            'bytesDownloaded': 50,
            'totalBytesToDownload': 100,
          }),
        ),
        (_) {},
      );
      expect(UpdateService.downloadState.value.progress, closeTo(0.5, 1e-6));

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        'com.shadowtag.app/updater',
        codec.encodeMethodCall(
          const MethodCall('onPlayUpdateState', <String, dynamic>{
            'status': 'downloaded',
            'bytesDownloaded': 100,
            'totalBytesToDownload': 100,
          }),
        ),
        (_) {},
      );
      expect(UpdateService.downloadState.value.isDownloading, isFalse);
      expect(UpdateService.downloadState.value.readyToRestart, isTrue);
      expect(completedCalled, isTrue);
    });
  });
}
