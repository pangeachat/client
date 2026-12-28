import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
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

  group('a goal earned in part (.github#1098)', () {
    /// The awards state as the bot writes it: [awarded] goals, and goal
    /// [progress] out of 100.
    Room filling(List<String> awarded, Map<String, int> progress) {
      final room = session({'goal_xp': 150}, ['placeholder']);
      room.setState(
        activitySessionStateEvent(
          room,
          type: PangeaEventTypes.orchestratorAwardedGoals,
          content: {
            'awards': {'r1': awarded},
            'progress': {
              'r1': {
                for (final entry in progress.entries)
                  entry.key: {'done': entry.value, 'total': 100},
              },
            },
          },
        ),
      );
      return room;
    }

    Map<String, int> paidAfter(Room room, Map<String, int> paid) {
      final records = room.ownGoalRecords(seenAt: seenAt, paid: paid);
      return GoalRecord.paidByGoal([
        for (final entry in paid.entries)
          GoalRecord(
            roomId: room.id,
            goalId: entry.key,
            seenAt: seenAt,
            xp: entry.value,
            part: 1,
          ),
        ...records,
      ], room.id);
    }

    test('pays its part as it fills, and the rest when earned', () {
      // 12% of 150 is 18.
      var room = filling([], {'slug-1': 12});
      expect(room.goalXpOf(testSessionUserId), 18);
      final first = room.ownGoalRecords(seenAt: seenAt).single;
      expect(first.toJson(), {
        'useType': 'goal',
        'constructType': 'g',
        'id': 'goal:$testSessionRoomId:slug-1:part:12',
        'lemma': 'slug-1:part:12',
        'categories': 'goal',
        'chatId': testSessionRoomId,
        'timeStamp': '2026-12-22T13:30:00.000Z',
        'xp': 18,
        'activityId': testSessionActivityId,
        'part': 12,
      });
      final read = GoalRecord.fromJson(first.toJson());
      expect((read.goalId, read.part, read.id), ('slug-1', 12, first.id));

      // 47% is 70: 52 more, and nothing when asked again.
      room = filling([], {'slug-1': 47});
      expect(room.goalXpOf(testSessionUserId), 70);
      var paid = paidAfter(room, {'slug-1': 18});
      expect(paid, {'slug-1': 70});
      expect(room.ownGoalRecords(seenAt: seenAt, paid: paid), isEmpty);

      // Earned: the rest, under the goal's own id, to its full value.
      room = filling(['slug-1'], {});
      expect(room.goalXpOf(testSessionUserId), 150);
      final rest = room.ownGoalRecords(seenAt: seenAt, paid: paid).single;
      expect(
        (rest.id, rest.xp, rest.part),
        ('goal:$testSessionRoomId:slug-1', 80, null),
      );
      paid = paidAfter(room, paid);
      expect(paid, {'slug-1': 150});
      expect(room.ownGoalRecords(seenAt: seenAt, paid: paid), isEmpty);
    });

    test('never pays the last tenth before the goal is earned, nothing for a '
        'goal with no bar, and each goal its own', () {
      final room = filling(['slug-3'], {'slug-1': 100, 'slug-2': 40});
      // 90% of 150, 40% of 150, and one earned.
      expect(room.goalXpOf(testSessionUserId), 135 + 60 + 150);
      expect(
        {
          for (final record in room.ownGoalRecords(seenAt: seenAt))
            record.id: record.xp,
        },
        {
          // Recorded as full as its diamond shows, not as stored.
          'goal:$testSessionRoomId:slug-1:part:90': 135,
          'goal:$testSessionRoomId:slug-2:part:40': 60,
          'goal:$testSessionRoomId:slug-3': 150,
        },
      );
      final quick = filling([], {});
      quick.setState(
        activitySessionStateEvent(
          quick,
          type: PangeaEventTypes.orchestratorAwardedGoals,
          content: {
            'awards': {'r1': <String>[]},
            'progress': {
              'r1': {
                'slug-1': {'done': 0, 'total': 1},
              },
            },
          },
        ),
      );
      expect(quick.goalXpOf(testSessionUserId), 0);
      expect(quick.ownGoalRecords(seenAt: seenAt), isEmpty);
    });
  });

  test('is not made in a session from before goal XP was saved', () {
    expect(recordsOf(session({'play_level': 'hard'}, ['slug-1'])), isEmpty);
  });

  test(
    'a part record keeps how full its diamond was; an earned one is full',
    () {
      GoalRecord record(int? part) => GoalRecord(
        roomId: '!r:x',
        goalId: 'g1',
        seenAt: DateTime.utc(2026, 12, 28),
        xp: 10,
        part: part,
      );
      expect(GoalRecord.partOf(0.4), 40);
      expect(record(GoalRecord.partOf(0.4)).fill, 0.4);
      expect(record(null).fill, 1.0);
    },
  );
}
