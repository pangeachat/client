import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'get_test_client.dart';
import 'sentry_capture_harness.dart';

/// #8636 — call speech anchors its construct uses to non-message events (the
/// pangea.call card, or on the answering side the ring notification), and the
/// example-message displays were wrapping those in PangeaMessageEvent, which
/// only holds m.room.message. The lookup now returns null for any non-message
/// anchor instead of building a wrapper the constructor itself reports as
/// invalid.
void main() {
  sqfliteFfiInit();

  late Client client;

  // sqflite's ':memory:' database is shared process-wide, so rows outlive a
  // client. Fresh room/event ids per test keep handleSync from deduping
  // against a previous test's rows.
  var testCounter = 0;

  setUp(() async {
    testCounter++;
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  /// Builds a joined room through a sync so its events are readable, then
  /// looks up a use anchored to [eventId]. The lookup waits for a sync when
  /// the client has never completed one, and only the real sync loop records
  /// that — so the no-op handleSync below releases the wait either way.
  Future<PangeaMessageEvent?> lookUp(
    String roomId,
    String eventId,
    List<MatrixEvent> events, {
    bool savedOnly = false,
    bool activitySession = false,
  }) async {
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'batch$testCounter',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              state: [
                if (activitySession)
                  MatrixEvent(
                    eventId: '\$create$testCounter:example.com',
                    type: EventTypes.RoomCreate,
                    stateKey: '',
                    senderId: '@caller:example.com',
                    originServerTs: DateTime.utc(2026, 1, 1),
                    content: {'type': PangeaRoomTypes.activitySession},
                  ),
              ],
              timeline: TimelineUpdate(prevBatch: 'prev1', events: events),
            ),
          },
        ),
      ),
    );

    final use = OneConstructUse(
      useType: ConstructUseTypeEnum.pvc,
      lemma: 'hola',
      form: 'hola',
      constructType: ConstructTypeEnum.vocab,
      category: 'INTJ',
      xp: ConstructUseTypeEnum.pvc.pointValue,
      metadata: ConstructUseMetaData(
        roomId: roomId,
        eventId: eventId,
        timeStamp: DateTime.utc(2026, 1, 2),
      ),
    );

    final future = client.getEventByConstructUse(use, savedOnly: savedOnly);
    await client.handleSync(SyncUpdate(nextBatch: 'nudge$testCounter'));
    return future;
  }

  test('a use anchored to a pangea.call card resolves to no message', () async {
    final eventId = '\$call$testCounter:example.com';
    final result = await lookUp('!room$testCounter:example.com', eventId, [
      MatrixEvent(
        eventId: eventId,
        type: PangeaEventTypes.call,
        senderId: '@caller:example.com',
        originServerTs: DateTime.utc(2026, 1, 2),
        content: {
          'msgtype': PangeaEventTypes.call,
          'body': 'Voice call (2:34)',
          'duration_ms': 154000,
          'video': false,
          'answered': true,
          'declined': false,
        },
      ),
    ]);
    expect(result, isNull);
  });

  test(
    'a use anchored to a ring notification resolves to no message',
    () async {
      final eventId = '\$ring$testCounter:example.com';
      final result = await lookUp('!room$testCounter:example.com', eventId, [
        MatrixEvent(
          eventId: eventId,
          type: PangeaEventTypes.callNotification,
          senderId: '@caller:example.com',
          originServerTs: DateTime.utc(2026, 1, 2),
          content: {
            'application': {'type': 'm.call', 'notification_type': 'ring'},
            'm.text': [
              {'body': 'Incoming call'},
            ],
          },
        ),
      ]);
      expect(result, isNull);
    },
  );

  MatrixEvent message(String eventId) => MatrixEvent(
    eventId: eventId,
    type: EventTypes.Message,
    senderId: '@caller:example.com',
    originServerTs: DateTime.utc(2026, 1, 2),
    content: {'msgtype': MessageTypes.Text, 'body': 'hola'},
  );

  Iterable<String> eventRequests() => FakeMatrixApi.calledEndpoints.keys.where(
    (endpoint) => endpoint.contains('/event/'),
  );

  // #9541 — an offline practice session reads only the messages saved on the
  // device: asking the server for a missing one can wait 35 seconds.
  test('a saved-only lookup finds a message saved on the device', () async {
    final eventId = '\$saved$testCounter:example.com';
    final result = await lookUp('!room$testCounter:example.com', eventId, [
      message(eventId),
    ], savedOnly: true);
    expect(result?.eventId, eventId);
  });

  test(
    'a saved-only lookup never asks the server for a missing message',
    () async {
      final roomId = '!room$testCounter:example.com';
      final saved = message('\$saved$testCounter:example.com');
      final missing = '\$missing$testCounter:example.com';

      FakeMatrixApi.calledEndpoints.clear();
      expect(await lookUp(roomId, missing, [saved], savedOnly: true), isNull);
      expect(eventRequests(), isEmpty);

      // Control: the default lookup does ask, so the check above can fail.
      await lookUp(roomId, missing, [saved]);
      expect(eventRequests(), isNotEmpty);
    },
  );

  test('a use anchored to a message still resolves to it', () async {
    final eventId = '\$msg$testCounter:example.com';
    final result = await lookUp('!room$testCounter:example.com', eventId, [
      MatrixEvent(
        eventId: eventId,
        type: EventTypes.Message,
        senderId: '@caller:example.com',
        originServerTs: DateTime.utc(2026, 1, 2),
        content: {'msgtype': MessageTypes.Text, 'body': 'hola'},
      ),
    ]);
    expect(result?.eventId, eventId);
  });

  // CLIENT-FAQ: a friend call played as an activity credits its speech to the
  // session room, but its anchor (the call card or ring) is in the learners'
  // direct chat, so the session never has it and the server answers 404.
  group('a call anchor the room does not hold', () {
    late SentryCaptureHarness sentry;

    /// The server's answer for an event the room does not hold: 404.
    void serverHasNoEvent(String roomId, String eventId) {
      FakeMatrixApi.currentApi!.api['GET']!['/client/v3/rooms/'
          '${Uri.encodeComponent(roomId)}/event/'
          '${Uri.encodeComponent(eventId)}'] = (_) => {
        'errcode': 'M_NOT_FOUND',
        'error': 'Event not found.',
      };
    }

    setUp(() async {
      sentry = SentryCaptureHarness();
      await sentry.init();
    });

    tearDown(() => sentry.close());

    test('is not reported for call speech credited to a session', () async {
      final roomId = '!session$testCounter:example.com';
      final anchor = '\$elsewhere$testCounter:example.com';
      serverHasNoEvent(roomId, anchor);
      await sentry.expectNoReport(() async {
        final result = await lookUp(roomId, anchor, [
          message('\$saved$testCounter:example.com'),
        ], activitySession: true);
        expect(result, isNull);
      });
      expect(client.getRoomById(roomId)?.isActivitySession, isTrue);
    });

    test('is still reported outside an activity session', () async {
      final roomId = '!room$testCounter:example.com';
      final anchor = '\$elsewhere$testCounter:example.com';
      serverHasNoEvent(roomId, anchor);
      final event = await sentry.capture(() {
        unawaited(
          lookUp(roomId, anchor, [message('\$saved$testCounter:example.com')]),
        );
      });
      expect(event.throwable.toString(), 'Event not found for construct use');
      expect(event.level, SentryLevel.warning);
    });
  });
}
