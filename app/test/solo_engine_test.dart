import 'package:flutter_test/flutter_test.dart';
import 'package:shadowtag/config.dart';
import 'package:shadowtag/models/game_models.dart';
import 'package:shadowtag/services/game_engine.dart';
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

  group('SoloBotGameController', () {
    test('transitions from headStart to active, emits pings, and supports ghostCloak', () async {
      final controller = SoloBotGameController(
        playerId: 'human-1',
        nickname: 'Tester',
        seed: 42,
      );

      await controller.updateConfig(
        const MatchConfig(
          mode: GameMode.classic,
          headStartSeconds: 10,
          pingIntervalSeconds: 20,
          zoneShrinkIntervalSeconds: 30,
          itemsEnabled: true,
        ),
      );

      await controller.startMatch();
      expect(controller.state?.phase, RoomPhase.headStart);
      expect(controller.state?.players.length, 3);
      expect(controller.state?.self.tagCode, matches(RegExp(r'^\d{6}$')));

      final startMs = controller.state!.startedAt!;
      controller.tick(startMs + 10000);
      expect(controller.state?.phase, RoomPhase.active);

      // Advance 20s -> first ping drops
      controller.tick(startMs + 30000);
      expect(controller.state?.pings.length, 1);

      // Use ghost cloak -> next ping skips human runner
      await controller.useItem(TacticalItemType.ghostCloak);
      expect(controller.state?.self.ghostCloakActive, isTrue);

      controller.tick(startMs + 50000);
      expect(controller.state?.pings.length, 1);
      expect(controller.state?.self.ghostCloakActive, isFalse);

      // Tag self -> ends match in solo runner mode
      await controller.tagSelf();
      expect(controller.state?.phase, RoomPhase.ended);
      expect(controller.state?.winner, 'hunters');

      controller.dispose();
    });

    test('Hunter tagByCode rejects invalid codes', () async {
      final controller = SoloBotGameController(
        playerId: 'human-2',
        nickname: 'Hunter',
        seed: 7,
      );

      await controller.setRole('human-2', PlayerRole.hunter);
      await controller.startMatch();
      expect(controller.state?.self.tagCode, isNull);

      await controller.tagByCode('000000');
      expect(controller.lastEvent, 'tag_code_invalid');
      expect(controller.state?.phase, RoomPhase.headStart);

      controller.dispose();
    });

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

    test('Full match timer expires and Runners win', () async {
      final controller = SoloBotGameController(
        playerId: 'human-3',
        nickname: 'Runner',
        seed: 9,
      );

      await controller.updateConfig(
        const MatchConfig(
          mode: GameMode.classic,
          matchDurationLimitSeconds: 300,
          headStartSeconds: 30,
          pingIntervalSeconds: 60,
        ),
      );

      await controller.startMatch();
      final roundEnd = controller.state!.roundEndsAt!;
      expect(roundEnd, greaterThan(controller.state!.headStartEndsAt!));

      controller.tick(roundEnd + 1000);
      expect(controller.state?.phase, RoomPhase.ended);
      expect(controller.state?.winner, 'runners');

      controller.dispose();
    });

    test('UpdateService.isNewerVersion compares semver tags cleanly', () {
      expect(UpdateService.isNewerVersion('v1.0.1', 'v1.0.0'), isTrue);
      expect(UpdateService.isNewerVersion('v1.1.0', 'v1.0.9'), isTrue);
      expect(UpdateService.isNewerVersion('v1.0.0', 'v1.0.0'), isFalse);
      expect(UpdateService.isNewerVersion('v0.9.9', 'v1.0.0'), isFalse);
    });
  });
}
