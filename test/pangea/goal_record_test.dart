import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'activity_session_fixtures.dart';
import 'get_test_client.dart';

/// The record of a goal the learner met (client#10088). The dashboard's server
/// reads the same keys from the learner's `pangea.construct` events.
void main() {
  late Client client;

  setUp(() async => client = await getTestClient());
  tearDown(() => client.dispose());

  final seenAt = DateTime.utc(2026, 12, 22, 13, 30);

  Room session(Map<String, Object?> saved, List<String> awarded) =>
      activitySessionRoom(
        client,
        roles: {
          'r1': ActivityRoleModel(
            id: 'r1',
            userId: testSessionUserId,
            role: 'Fan',
          ),
          'r2': ActivityRoleModel(
            id: 'r2',
            userId: '@other:fakeServer.notExisting',
            role: 'Visitor',
          ),
        },
        awarded: {
          'r1': awarded,
          // The partner's goal, which only their own app records.
          'r2': ['slug-4'],
        },
        saved: saved,
      );

  List<Map<String, dynamic>> recordsOf(Room room) => [
    for (final record in room.ownGoalRecords(seenAt: seenAt)) record.toJson(),
  ];

  test('says what the goal paid, where, and what its session saved', () {
    final room = session(
      {
        'version_id': 'v7',
        'play_level': 'medium',
        'goal_xp': 100,
        'can_do_id': 'cando-1',
      },
      ['slug-1'],
    );
    final json = {
      'useType': 'goal',
      'constructType': 'g',
      'id': 'goal:$testSessionRoomId:slug-1',
      'lemma': 'slug-1',
      'categories': 'goal',
      'chatId': testSessionRoomId,
      'timeStamp': '2026-12-22T13:30:00.000Z',
      'xp': 100,
      'activityId': testSessionActivityId,
      'versionId': 'v7',
      'playLevel': 'medium',
      'canDoId': 'cando-1',
    };
    expect(recordsOf(room), [json]);

    // Read back whole, and never as a use of a word. A broken row costs only
    // itself.
    final read = ConstructAnalyticsModel.fromJson({
      'uses': [
        'not a row',
        {...json, 'xp': 1000},
        json,
      ],
    });
    expect(read.uses, isEmpty);
    expect([for (final record in read.goalRecords) record.toJson()], [json]);
  });

  test('leaves out what the session did not save, and names the goal as an '
      'award from before slugs does', () {
    expect(recordsOf(session({'goal_xp': 'lots', 'can_do_id': null}, ['g2'])), [
      {
        'useType': 'goal',
        'constructType': 'g',
        'id': 'goal:$testSessionRoomId:g2',
        'lemma': 'g2',
        'categories': 'goal',
        'chatId': testSessionRoomId,
        'timeStamp': '2026-12-22T13:30:00.000Z',
        'xp': 50,
        'activityId': testSessionActivityId,
      },
    ]);
  });

  test('is not made in a session from before goal XP was saved', () {
    expect(recordsOf(session({'play_level': 'hard'}, ['slug-1'])), isEmpty);
  });
}
