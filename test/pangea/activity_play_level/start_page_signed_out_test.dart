import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/discovered_sessions_cache.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../sentry_capture_harness.dart';
import 'start_page_harness.dart';

/// Sign-out clears the map's session previews while the start page may still
/// be open. The page takes a session gone from them as one to read again, and
/// that read had no access token (CLIENT-FD1).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const courseId = '!course:fakeServer.notExisting';
  const sessionId = '!session:fakeServer.notExisting';

  final h = StartPageHarness();
  late SentryCaptureHarness sentry;
  setUpAll(h.setUpAll);
  setUp(() async {
    await h.setUp();
    sentry = SentryCaptureHarness();
    await sentry.init();
  });
  tearDown(() async {
    await sentry.close();
    await h.tearDown();
  });

  void addCourse() {
    final room = Room(
      id: courseId,
      client: h.client,
      membership: Membership.join,
    );
    final states = <(String, String, Map<String, Object?>)>[
      (EventTypes.RoomCreate, '', {'type': RoomCreationTypes.mSpace}),
      (PangeaEventTypes.coursePlan, '', {'uuid': 'plan-course'}),
      (
        EventTypes.SpaceChild,
        sessionId,
        {
          'via': ['fakeServer.notExisting'],
        },
      ),
    ];
    for (final (i, (type, stateKey, content)) in states.indexed) {
      room.setState(
        Event(
          type: type,
          content: content,
          stateKey: stateKey,
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$course$i',
          originServerTs: DateTime.utc(2026, 1, 1),
          room: room,
        ),
      );
    }
    h.client.rooms.add(room);
  }

  /// The page open on an activity with one open session in the course.
  Future<void> openWithSession(WidgetTester tester) async {
    addCourse();
    h.api.sessionPreviews = {
      sessionId: StartPageHarness.openSessionJson(twoSeatId, PlayLevel.easy),
    };
    await h.openStartPage(tester, twoSeatId, parentId: courseId);
    // The read finishes only on the real clock.
    for (
      var i = 0;
      i < 100 &&
          DiscoveredSessionsCache.instance.forActivity(twoSeatId) == null;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(DiscoveredSessionsCache.instance.forActivity(twoSeatId)?.keys, [
      sessionId,
    ], reason: 'the page has read the session');
    expect(find.byType(ActivitySessionStartPage), findsOneWidget);
  }

  /// Empties the previews and lets the read that starts end.
  Future<void> clearPreviews() async {
    DiscoveredSessionsCache.instance.clear();
    await pumpEventQueue();
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The page's reads carry 30 s timeouts.
    await tester.pump(const Duration(seconds: 31));
  }

  testWidgets('the read that sign-out starts is not reported (CLIENT-FD1)', (
    tester,
  ) async {
    await openWithSession(tester);
    h.client.bearerToken = null;

    await tester.runAsync(() => sentry.expectNoReport(clearPreviews));

    await leave(tester);
  });

  testWidgets('the same read failing while signed in is reported', (
    tester,
  ) async {
    await openWithSession(tester);
    // The server refuses the read.
    h.api.sessionPreviews = null;

    final event = await tester.runAsync(() => sentry.capture(clearPreviews));

    expect(event?.throwable, isA<PangeaHttpException>());
    await leave(tester);
  });
}
