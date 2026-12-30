import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_seats.dart';
import 'package:fluffychat/routes/chat/calls/call_notification.dart';

/// The activity tag rides an ordinary DM call (activities-by-call contract,
/// section 2), and a tagged ring is answered by taking the activity's seat
/// first, never by opening the DM.
void main() {
  group('the tag', () {
    MatrixEvent ringEvent(Map<String, Object?> content) => MatrixEvent(
      type: 'org.matrix.msc4075.rtc.notification',
      content: content,
      senderId: '@caller:x',
      eventId: r'$ring',
      originServerTs: DateTime(2026, 12, 2),
    );

    test('survives on the ring and is read back by the callee', () {
      final content = const CallNotification(
        membershipEventId: r'$member',
        senderDeviceId: 'DEV',
        video: false,
        activityRoomId: '!session:x',
      ).toContent(DateTime(2026, 12, 2));
      expect(content['activity_room_id'], '!session:x');
      final ring = IncomingRing(
        event: ringEvent(content),
        myUserId: '@callee:x',
        alreadyJoined: false,
      );
      expect(ring.activityRoomId, '!session:x');
    });

    test('an ordinary ring carries no tag and is otherwise the same', () {
      final now = DateTime(2026, 12, 2);
      final plain = const CallNotification(
        membershipEventId: r'$member',
        senderDeviceId: 'DEV',
        video: true,
      ).toContent(now);
      final tagged = const CallNotification(
        membershipEventId: r'$member',
        senderDeviceId: 'DEV',
        video: true,
        activityRoomId: '!session:x',
      ).toContent(now);
      expect(plain.containsKey('activity_room_id'), isFalse);
      expect(Map.of(tagged)..remove('activity_room_id'), plain);
      final ring = IncomingRing(
        event: ringEvent(plain),
        myUserId: '@callee:x',
        alreadyJoined: false,
      );
      expect(ring.activityRoomId, isNull);
    });

    test('survives on the call card; an ordinary card is untouched', () {
      final card = <String, dynamic>{
        'msgtype': 'pangea.call',
        'body': 'Call',
        'duration_ms': 1000,
      };
      expect(identical(CallNotification.tagged(card, null), card), isTrue);
      expect(CallNotification.tagged(card, '!session:x'), {
        ...card,
        'activity_room_id': '!session:x',
      });
    });
  });

  group('answering a tagged ring', () {
    late List<String> did;

    Future<void> answer(
      ActivityCallSeat seat, {
      bool answers = true,
      bool busy = false,
      bool wanted = true,
    }) => answerActivityRing(
      busy: () => busy,
      turnDownBusy: () async => did.add('turn down busy'),
      stillWanted: () => wanted,
      takeSeat: (_) async {
        did.add('seat');
        return seat;
      },
      answer: () {
        did.add('answer');
        return answers;
      },
      openSession: () => did.add('open session'),
      turnDown: () async => did.add('turn down'),
      tellFull: () => did.add('tell full'),
      tellFailed: () => did.add('tell failed'),
    );

    setUp(() => did = []);

    test('takes the seat before answering and opens the activity, not the '
        'DM', () async {
      await answer(ActivityCallSeat.seated);
      expect(did, ['seat', 'answer', 'open session']);
    });

    test('a full activity is refused: the call is turned down and never '
        'answered', () async {
      await answer(ActivityCallSeat.full);
      expect(did, ['seat', 'tell full', 'turn down']);
    });

    test('an answer withdrawn before the claim takes no seat and is turned '
        'down', () async {
      await answer(ActivityCallSeat.withdrawn);
      expect(did, ['seat', 'turn down']);
    });

    test('a learner already on another call is turned down as busy before '
        'any seat is taken', () async {
      await answer(ActivityCallSeat.seated, busy: true);
      expect(did, ['turn down busy']);
    });

    test('a tag naming no Hard session this account was invited to is '
        'turned down, never answered in the DM', () async {
      await answer(ActivityCallSeat.notAnActivity);
      expect(did, ['seat', 'tell failed', 'turn down']);
    });
  });
}
