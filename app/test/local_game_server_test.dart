import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shadowtag/services/local_game_server.dart';

class _TestWsClient {
  final WebSocket ws;
  final List<Map<String, dynamic>> messages = [];
  late final StreamSubscription<dynamic> _sub;

  _TestWsClient(this.ws) {
    _sub = ws.listen((raw) {
      if (raw is String) {
        messages.add(jsonDecode(raw) as Map<String, dynamic>);
      }
    });
  }

  void send(Map<String, dynamic> payload) => ws.add(jsonEncode(payload));

  Map<String, dynamic>? get latestRoomState {
    for (final m in messages.reversed) {
      if (m['type'] == 'room_state') return m['data'] as Map<String, dynamic>;
    }
    return null;
  }

  Future<void> waitFor(
    bool Function(Map<String, dynamic> msg) pred, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (messages.any(pred)) return;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    throw TimeoutException('Timed out waiting for matching message');
  }

  Future<void> close() async {
    await _sub.cancel();
    await ws.close();
  }
}

void main() {
  test('DiscoveredLanGame.parseJoinUri parses valid QR URI and rejects invalid', () {
    final parsed = DiscoveredLanGame.parseJoinUri(
      'shadowtag://lan?ip=192.168.43.1&port=8787&code=123456',
    );
    expect(parsed, isNotNull);
    expect(parsed!.ip, '192.168.43.1');
    expect(parsed.port, 8787);
    expect(parsed.code, '123456');

    expect(DiscoveredLanGame.parseJoinUri('https://example.com'), isNull);
    expect(
      DiscoveredLanGame.parseJoinUri('shadowtag://lan?ip=192.168.1.2&code=12'),
      isNull,
    );
  });

  test('LocalGameServer runs full 3-player offline multiplayer match with stealth', () async {
    final server = await LocalGameServer.start(
      roomCode: '654321',
      hostName: 'Alice',
      bindAddress: '127.0.0.1',
      preferredPort: 0,
      enableBeacon: false,
    );

    final url = '${server.wsBaseUrl}/room/654321/ws';
    final c1 = _TestWsClient(await WebSocket.connect(url));
    final c2 = _TestWsClient(await WebSocket.connect(url));
    final c3 = _TestWsClient(await WebSocket.connect(url));

    try {
      // Join 2 players first and confirm min-3 enforcement
      c1.send({'type': 'join', 'playerId': 'p1', 'nickname': 'Alice'});
      c2.send({'type': 'join', 'playerId': 'p2', 'nickname': 'Bob'});
      await c1.waitFor((m) =>
          m['type'] == 'room_state' &&
          ((m['data'] as Map)['players'] as List).length == 2);

      c1.send({'type': 'start_match'});
      await c1.waitFor((m) =>
          m['type'] == 'error' &&
          (m['message'] as String).contains('at least 3 players'));

      // Join 3rd player -> match starts cleanly with 1 Hunter : 2 Runners
      c3.send({'type': 'join', 'playerId': 'p3', 'nickname': 'Cara'});
      await c1.waitFor((m) =>
          m['type'] == 'room_state' &&
          ((m['data'] as Map)['players'] as List).length == 3);

      c1.send({
        'type': 'update_config',
        'config': {'headStartSeconds': 10, 'matchDurationLimitSeconds': 300},
      });
      await c1.waitFor((m) =>
          m['type'] == 'room_state' &&
          ((m['data'] as Map)['config'] as Map)['headStartSeconds'] == 10);

      c1.send({'type': 'start_match'});
      await Future.wait([
        c1.waitFor((m) => m['type'] == 'room_state' && m['event'] == 'match_started'),
        c2.waitFor((m) => m['type'] == 'room_state' && m['event'] == 'match_started'),
        c3.waitFor((m) => m['type'] == 'room_state' && m['event'] == 'match_started'),
      ]);

      final clients = [c1, c2, c3];
      final hunters = clients
          .where((c) => (c.latestRoomState!['self'] as Map)['role'] == 'hunter')
          .toList();
      final runners = clients
          .where((c) => (c.latestRoomState!['self'] as Map)['role'] == 'runner')
          .toList();
      expect(hunters.length, 1);
      expect(runners.length, 2);

      // Stealth check: Runner moves inside safe zone -> Hunter MUST NOT see Runner coords
      final runner = runners.first;
      final hunter = hunters.first;
      final runnerId = (runner.latestRoomState!['self'] as Map)['id'] as String;
      runner.send({
        'type': 'location_update',
        'lat': 37.7749,
        'lng': -122.4194,
      });
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final hunterView = hunter.latestRoomState!;
      final hunterSeesRunner = (hunterView['players'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((p) => p['id'] == runnerId);
      expect(hunterSeesRunner['lastPosition'], isNull);

      // Dev reveal '0811' exposes all live coords ONLY to requesting client
      hunter.messages.clear();
      hunter.send({'type': 'dev_reveal', 'passcode': '0811'});
      await hunter.waitFor((m) => m['type'] == 'room_state');
      final revealedRunner = (hunter.latestRoomState!['players'] as List)
          .cast<Map<String, dynamic>>()
          .firstWhere((p) => p['id'] == runnerId);
      expect(revealedRunner['lastPosition'], isNotNull);

      // Radio channel isolation: Runner radio MUST NOT reach Hunter
      hunter.messages.clear();
      runner.send({'type': 'radio_message', 'text': 'Hide north'});
      await runners.last.waitFor((m) => m['type'] == 'radio_message');
      expect(hunter.messages.any((m) => m['type'] == 'radio_message'), isFalse);

      // Tag both runners by 6-digit Tag Code -> Hunters win!
      for (final r in runners) {
        final code = (r.latestRoomState!['self'] as Map)['tagCode'] as String;
        hunter.send({'type': 'tag_by_code', 'tagCode': code});
      }
      await hunter.waitFor((m) =>
          m['type'] == 'room_state' &&
          (m['data'] as Map)['phase'] == 'ended' &&
          (m['data'] as Map)['winner'] == 'hunters');
    } finally {
      await c1.close();
      await c2.close();
      await c3.close();
      await server.dispose();
    }
  });
}
