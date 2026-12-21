import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/features/navigation/room_id_url.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_start_page.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat_list/chat_list.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'activity_play_level/start_page_harness.dart';
import 'activity_session_fixtures.dart';

/// #10223 — leaving a live session from its chat's "…" menu closes the
/// session's panel, back to the course card the session was started from.
///
/// The chat turns back into the session's start page as soon as the leave,
/// or the kick a delete sends first, lands in sync: the learner's seat is
/// empty, so the session reads as not started. A close that navigated from
/// the chat's own header never ran once that happened before the leave
/// settled, and the panel stayed on role selection for a room the learner
/// had already left.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  const courseId = '!course:fakeServer.notExisting';

  /// A session started from the course card: the only left panel, over the
  /// course's map, marked as the card's, so its close reopens the card.
  final startedFromCard = WorkspaceNav.openCourseSession(
    Uri.parse('/?c=${shortRoomId(courseId)}'),
    testSessionRoomId,
  );

  List<PanelTypesEnum> leftPanels() =>
      parseOpenPanels(h.location).left.map((t) => t.type).toList();

  L10n l10n(WidgetTester tester) => L10n.of(
    tester.element(find.byType(ChatPageWithRoom, skipOffstage: false)),
  );

  /// Opens the chat header's "…" menu, picks [item], and confirms with
  /// [confirm], the label of the confirming button.
  Future<void> chooseFromMenu(
    WidgetTester tester,
    String item,
    String confirm,
  ) async {
    await tester.tap(find.byType(PopupMenuButton<ChatContextAction>));
    await h.settle(tester);
    await tester.tap(find.text(item));
    await h.settle(tester);
    await tester.tap(find.widgetWithText(TextButton, confirm));
    await tester.pump();
  }

  /// The learner's own membership turning to leave: what a leave, or the
  /// kick a delete sends first, looks like in sync.
  Future<void> syncLeave(WidgetTester tester, {required String sender}) =>
      tester.runAsync(
        () => h.client.handleSync(
          SyncUpdate(
            nextBatch: 'after_exit',
            rooms: RoomsUpdate(
              leave: {
                testSessionRoomId: LeftRoomUpdate(
                  timeline: TimelineUpdate(
                    events: [
                      MatrixEvent(
                        type: EventTypes.RoomMember,
                        content: {'membership': 'leave'},
                        senderId: sender,
                        stateKey: testSessionUserId,
                        eventId: '\$exit',
                        originServerTs: DateTime.utc(2026, 1, 1, 13),
                      ),
                    ],
                  ),
                ),
              },
            ),
          ),
        ),
      );

  /// Waits for the server's answer, which the client reads on the real
  /// clock (it was built outside the test's fake one), and so for the
  /// loading dialog to close.
  Future<void> untilAnswered(WidgetTester tester) async {
    final loading = find.byWidgetPredicate((w) => w is LoadingDialog);
    await tester.pump(const Duration(milliseconds: 400));
    for (var i = 0; i < 100 && loading.evaluate().isNotEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(loading, findsNothing);
  }

  /// Unmounts the chat and lets the reads it started time out.
  Future<void> closeChat(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The profile reads the chat started carry 30 s timeouts.
    await tester.pump(const Duration(seconds: 61));
  }

  Future<void> withNetwork(Future<void> Function() body) => http.runWithClient(
    body,
    () => MockClient((_) async => http.Response('{}', 400)),
  );

  testWidgets('Delete reopens the course card when the kick syncs before '
      'the delete returns', (tester) async {
    await withNetwork(() async {
      await h.mountSession(
        tester,
        PlayLevel.medium,
        location: startedFromCard,
        textScale: 0.5,
      );
      expect(leftPanels(), [PanelTypesEnum.room]);
      // Made here, not in setUp: completing a future from outside the test's
      // fake clock would never wake the request waiting on it.
      final deleteReturns = Completer<void>();
      h.api.exitHeldUntil = deleteReturns.future;

      final delete = l10n(tester).delete;
      await chooseFromMenu(tester, delete, delete);
      // Past the loading dialog's short delay, so it is up.
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.api.exits, ['delete']);

      // Deleting a room kicks everyone before the request returns. The chat
      // re-reads the room: the learner's seat is empty, so it shows the
      // session's start page.
      await syncLeave(tester, sender: '@admin:fakeServer.notExisting');
      h.client.onSyncStatus.add(SyncStatusUpdate(SyncStatus.finished));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(ActivitySessionStartPage), findsOneWidget);
      expect(leftPanels(), [PanelTypesEnum.room]);

      deleteReturns.complete();
      await untilAnswered(tester);
      await h.settle(tester);

      expect(leftPanels(), [PanelTypesEnum.course]);
      expect(
        activeSpaceIdFor(h.location),
        activeSpaceIdFor(Uri.parse(startedFromCard)),
      );
      await closeChat(tester);
    });
  });

  testWidgets('Leaving a Hard session with Pangea Bot before its first call '
      'reopens the course card when the kick syncs before the delete '
      'returns', (tester) async {
    await withNetwork(() async {
      await h.mountSession(
        tester,
        PlayLevel.hard,
        partner: BotName.byEnvironment,
        location: startedFromCard,
        textScale: 0.5,
      );
      // Made here, not in setUp: completing a future from outside the test's
      // fake clock would never wake the request waiting on it.
      final deleteReturns = Completer<void>();
      h.api.exitHeldUntil = deleteReturns.future;

      // Leave is the menu's only action in a session nobody has called in
      // yet, and it deletes the session.
      await chooseFromMenu(tester, l10n(tester).leave, l10n(tester).confirm);
      // Past the loading dialog's short delay, so it is up.
      await tester.pump(const Duration(milliseconds: 400));
      expect(h.api.exits, ['delete']);

      // Deleting a room kicks everyone before the request returns.
      await syncLeave(tester, sender: '@admin:fakeServer.notExisting');
      h.client.onSyncStatus.add(SyncStatusUpdate(SyncStatus.finished));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(ActivitySessionStartPage), findsOneWidget);
      expect(leftPanels(), [PanelTypesEnum.room]);

      deleteReturns.complete();
      await untilAnswered(tester);
      await h.settle(tester);

      expect(leftPanels(), [PanelTypesEnum.course]);
      await closeChat(tester);
    });
  });
}
