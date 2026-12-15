import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_access/course_access.dart';
import 'package:fluffychat/features/course_access/course_access_room_extension.dart';
import '../get_test_client.dart';

/// Applying a course access setting writes the join rule before the directory
/// listing, so a failed second write never leaves a course listed in search
/// with a join rule nobody chose (joining-courses.instructions.md § Course
/// access).
void main() {
  const roomId = '!course:fakeServer.notExisting';

  late _AccessServer server;
  late Client client;
  late Room room;

  setUp(() async {
    server = _AccessServer();
    client = await getTestClient(httpClient: server);
    room = Room(id: roomId, client: client);
    room.setState(
      Event(
        type: EventTypes.RoomJoinRules,
        content: {'join_rule': 'knock', 'access_code': 'abc1234'},
        senderId: '@test:fakeServer.notExisting',
        eventId: '\$rules',
        originServerTs: DateTime.utc(2026, 1, 1),
        stateKey: '',
        room: room,
      ),
    );
  });

  tearDown(() => client.dispose());

  test('the join rule is written before the directory listing', () async {
    await room.setCourseAccess(CourseAccess.public);

    expect(server.writes, ['join_rules', 'directory']);
    expect(server.joinRuleBody?['join_rule'], 'public');
    expect(
      server.joinRuleBody?['access_code'],
      'abc1234',
      reason: 'the course keeps its code',
    );
  });

  test('a failed join rule write leaves the listing unchanged', () async {
    server.failJoinRules = true;

    await expectLater(
      room.setCourseAccess(CourseAccess.public),
      throwsA(isA<Exception>()),
    );
    expect(server.writes, ['join_rules']);
  });

  test('a setting with the same join rule writes only the listing', () async {
    await room.setCourseAccess(CourseAccess.approvalRequired);

    expect(server.writes, ['directory']);
  });

  test(
    'the join rule is compared with the server, not the synced state',
    () async {
      // Another admin opened the course; this client still has knock synced.
      server.joinRule = 'public';

      await room.setCourseAccess(CourseAccess.approvalRequired);

      expect(server.writes, ['join_rules', 'directory']);
      expect(server.joinRuleBody?['join_rule'], 'knock');
      expect(server.joinRuleBody?['access_code'], 'abc1234');
    },
  );

  // Callers recognize a lost connection by its ClientException, so the read
  // must throw that error itself and not a wrapper around it (#10101). An
  // error left unhandled by the other read fails the test too.
  for (final (name, listing, joinRule) in [
    ('listing', true, false),
    ('join rule', false, true),
    ('listing and join rule', true, true),
  ]) {
    test('a lost connection on the $name read is thrown as itself', () async {
      server.dropListingRead = listing;
      server.dropJoinRuleRead = joinRule;

      await expectLater(
        room.fetchCourseAccess(),
        throwsA(isA<http.ClientException>()),
      );
      await pumpEventQueue();
      expect(server.reads, unorderedEquals(['directory', 'join_rules']));
    });
  }

  test('the setting is read from the server', () async {
    server.joinRule = 'public';

    expect(await room.fetchCourseAccess(), CourseAccess.public);
  });
}

/// Answers the access reads and writes itself and records them in order;
/// everything else goes to [FakeMatrixApi].
class _AccessServer extends http.BaseClient {
  final FakeMatrixApi _fallback = FakeMatrixApi();
  final List<String> writes = [];
  final List<String> reads = [];
  Map<String, dynamic>? joinRuleBody;
  bool failJoinRules = false;

  /// Reads that never reach the server, as when the connection has dropped.
  bool dropListingRead = false;
  bool dropJoinRuleRead = false;

  /// The join rule the server holds, which the synced state can lag.
  String joinRule = 'knock';

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = Uri.decodeFull(request.url.path);
    if (request.method == 'PUT' && path.contains('/state/m.room.join_rules')) {
      writes.add('join_rules');
      if (failJoinRules) {
        return _json({'errcode': 'M_UNKNOWN', 'error': 'down'}, 500);
      }
      joinRuleBody = jsonDecode((request as http.Request).body);
      return _json({'event_id': '\$new'});
    }
    if (request.method == 'GET' && path.contains('/state/m.room.join_rules')) {
      reads.add('join_rules');
      if (dropJoinRuleRead) throw _noConnection(request);
      return _json({'join_rule': joinRule, 'access_code': 'abc1234'});
    }
    if (request.method == 'GET' && path.contains('/directory/list/room/')) {
      reads.add('directory');
      if (dropListingRead) throw _noConnection(request);
      return _json({'visibility': 'public'});
    }
    if (request.method == 'PUT' && path.contains('/directory/list/room/')) {
      writes.add('directory');
      return _json({});
    }
    return _fallback.send(request);
  }

  http.ClientException _noConnection(http.BaseRequest request) =>
      http.ClientException('Failed to fetch', request.url);

  http.StreamedResponse _json(Map<String, dynamic> body, [int status = 200]) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}
