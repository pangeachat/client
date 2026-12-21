import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/course_not_in_room_exception.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import '../get_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const roomId = '!claimed:fakeServer.notExisting';
  const courseId = 'quest-uuid';

  late Client client;

  setUp(() async {
    // Mirrors the app client (client_manager.dart), which keeps the course
    // plan for a room that arrives by sync.
    client = await getTestClient(
      importantStateEvents: {PangeaEventTypes.coursePlan},
    );
  });

  tearDown(() async {
    await client.dispose();
  });

  Future<void> sync(String batch, List<MatrixEvent> state) => client.handleSync(
    SyncUpdate(
      nextBatch: batch,
      rooms: RoomsUpdate(join: {roomId: JoinedRoomUpdate(state: state)}),
    ),
  );

  MatrixEvent member() => MatrixEvent(
    type: EventTypes.RoomMember,
    content: {'membership': 'join'},
    stateKey: client.userID,
    senderId: client.userID!,
    eventId: '\$member',
    originServerTs: DateTime.now(),
  );

  MatrixEvent coursePlan() => MatrixEvent(
    type: PangeaEventTypes.coursePlan,
    content: {'uuid': courseId, 'l2': 'es'},
    stateKey: '',
    senderId: client.userID!,
    eventId: '\$coursePlan',
    originServerTs: DateTime.now(),
  );

  // #9368: a claimed course's join synced before its course plan, and the
  // lookup read the plan straight away because the user was already joined.
  test('waits for a course plan that syncs after the join', () async {
    await sync('b1', [member()]);
    expect(client.getRoomById(roomId)?.membership, Membership.join);

    final lookup = client.getCourseIdByRoomId(roomId);
    await sync('b2', [coursePlan()]);

    expect(await lookup, courseId);
  });

  test('returns at once when the course plan is already there', () async {
    await sync('b1', [member(), coursePlan()]);

    expect(await client.getCourseIdByRoomId(roomId), courseId);
  });

  // CLIENT-F9K: the lookup gave up with no word on what was missing. The
  // report now names it, so the next event tells a join that never synced
  // from a room that synced without its course plan.
  group('what a failed lookup reports', () {
    const wait = Duration(milliseconds: 50);

    Future<CourseNotInRoomException> failedLookup() async {
      try {
        await client.getCourseIdByRoomId(roomId, wait: wait);
      } on CourseNotInRoomException catch (e) {
        return e;
      }
      fail('expected CourseNotInRoomException');
    }

    test('a room that never reached sync', () async {
      final e = await failedLookup();
      expect(e.reason, CourseNotInRoomReason.roomNotSynced);
      expect(e.toString(), 'CourseNotInRoomException: roomNotSynced');
      expect(e.reportData, {
        'roomId': roomId,
        'reason': 'roomNotSynced',
        'membership': null,
        'isSpace': null,
        'hasCoursePlanState': false,
        'coursePlanParses': false,
        'waited': true,
      });
    });

    test('a joined room without its course plan', () async {
      await sync('b1', [member()]);
      final e = await failedLookup();
      expect(e.reason, CourseNotInRoomReason.noCoursePlan);
      expect(e.reportData['membership'], 'join');
      expect(e.reportData['hasCoursePlanState'], false);
    });

    test('a course plan that does not parse', () async {
      await sync('b1', [
        member(),
        MatrixEvent(
          type: PangeaEventTypes.coursePlan,
          content: {'l2': 'es'},
          stateKey: '',
          senderId: client.userID!,
          eventId: '\$badPlan',
          originServerTs: DateTime.now(),
        ),
      ]);
      final e = await failedLookup();
      expect(e.reason, CourseNotInRoomReason.coursePlanUnreadable);
      expect(e.reportData['hasCoursePlanState'], true);
      expect(e.reportData['coursePlanParses'], false);
    });

    test('a room this account has not joined', () async {
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'b1',
          rooms: RoomsUpdate(
            invite: {
              roomId: InvitedRoomUpdate(
                inviteState: [
                  StrippedStateEvent(
                    type: EventTypes.RoomMember,
                    content: {'membership': 'invite'},
                    stateKey: client.userID,
                    senderId: '@admin:fakeServer.notExisting',
                  ),
                ],
              ),
            },
          ),
        ),
      );
      final e = await failedLookup();
      expect(e.reason, CourseNotInRoomReason.notJoined);
      expect(e.reportData['membership'], 'invite');
    });

    test('is reported at error with its data', () {
      final e = CourseNotInRoomException(
        roomId: roomId,
        room: null,
        waited: false,
      );
      expect(e.reportLevel, SentryLevel.error);
      expect(e.reportData['waited'], false);
    });
  });
}
