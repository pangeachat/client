import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_response_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_finished_status_message.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_goal_band.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/chat_event_list.dart';
import 'package:fluffychat/routes/chat/chat_input_bar.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'activity_play_level/start_page_harness.dart';
import 'activity_session_fixtures.dart';
import 'audio_players_stub.dart';

/// The last learner to finish a roleplay, after a partner whose summary card is
/// already in the room, loses the goal band above the message list and the
/// input bar below it in one frame. The list must live through that frame: a
/// list built again beside the old one left the chat blank.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const scrolledTo = 300.0;
  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  /// Hands [event] to the app as a sync does once it has stored it: the room's
  /// state first, then the open timeline.
  void receive(Event event) {
    if (event.stateKey != null) event.room.setState(event);
    event.room.client.onTimelineEvent.add(event);
  }

  Event roles(Room room, {required bool iFinished}) =>
      activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityRole,
        content: ActivityRolesModel({
          'r1': ActivityRoleModel(
            id: 'r1',
            userId: room.client.userID!,
            role: 'Fan',
            finishedAt: iFinished ? DateTime.now() : null,
          ),
          'r2': ActivityRoleModel(
            id: 'r2',
            userId: ana,
            role: 'Visitor',
            finishedAt: DateTime.utc(2026),
          ),
        }).toJson(),
      );

  testWidgets('a scrolled-up message list lives through the last finish', (
    tester,
  ) async {
    AudioPlayersStub.install();
    await http.runWithClient(() async {
      final room = await h.mountSession(tester, PlayLevel.medium);
      for (var i = 0; i < 40; i++) {
        receive(
          Event(
            room: room,
            type: EventTypes.Message,
            eventId: '\$message$i',
            senderId: ana,
            originServerTs: DateTime.utc(2026, 1, 1, 12, i),
            content: {'msgtype': 'm.text', 'body': 'hola $i'},
          ),
        );
      }
      receive(roles(room, iFinished: false));
      receive(
        activitySessionStateEvent(
          room,
          type: PangeaEventTypes.activitySummary,
          stateKey: ActivitySummaryStateKeys.card(ana),
          senderId: testDiscussionBotId,
          content: ActivitySummaryModel(
            summary: ActivitySummaryResponseModel(
              participants: [
                ParticipantSummaryModel(
                  participantId: ana,
                  feedback: 'Bien',
                  cefrLevel: 'A2',
                  superlatives: const [],
                ),
              ],
              summary: '',
            ),
          ).toJson(),
        ),
      );
      // Past the one-second limit on room-state rebuilds, so the finish
      // below is drawn by the very next frame.
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      final list = find.byType(ChatEventList);
      final scroll = tester
          .state<ChatController>(find.byType(ChatPageWithRoom))
          .scrollController;
      expect(find.byType(ActivityGoalBand), findsOneWidget);
      expect(find.byType(ChatInputBar), findsOneWidget);
      expect(scroll.position.maxScrollExtent, greaterThan(scrolledTo));
      scroll.jumpTo(scrolledTo);
      await tester.pump();
      final listElement = tester.element(list);
      expect(tester.takeException(), isNull);

      receive(roles(room, iFinished: true));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.byType(ActivityGoalBand), findsNothing);
      expect(find.byType(ChatInputBar), findsNothing);
      expect(find.byType(ActivityFinishedStatusMessage), findsOneWidget);
      expect(find.byType(ErrorWidget), findsNothing);
      expect(tester.element(list), same(listElement));
      expect(tester.getSize(list).height, greaterThan(100));
      expect(scroll.position.pixels, scrolledTo);

      // The chat never finishes closing while the stub answers its players.
      AudioPlayersStub.uninstall();
      await tester.pumpWidget(const SizedBox());
      // The profile reads the chat started carry 30 s timeouts.
      await tester.pump(const Duration(seconds: 61));
    }, () => MockClient((_) async => http.Response('{}', 400)));
  });
}
