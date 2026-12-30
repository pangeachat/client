import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_response_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_chat_controller.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_finished_status_message.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_participant_indicator.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_summary_goals.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_user_summaries_widget.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/goal_diamond.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../activity_session_fixtures.dart';
import '../fake_activity_chat_pangea_controller.dart';
import '../get_test_client.dart';

/// A discussion student's summary (#9896): the bot writes their card when
/// they tap "I'm done", and they alone see it, with the questions they
/// earned. The room never ends as a whole, so nothing in it is room-wide
/// (org doc activity-summary.instructions.md, "Room state").
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bot = testDiscussionBotId;
  const me = testSessionUserId;
  const classmate = '@classmate:fakeServer.notExisting';
  const stillTalking = '@talker:fakeServer.notExisting';

  late Client client;
  var eventCount = 0;

  setUpAll(() async {
    dotenv.testLoad(fileInput: 'BOT_NAME=$bot');
    final tempDir = await Directory.systemTemp.createTemp('discussion_summary');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    // Avatar reads the bot's name through a GetStorage box.
    await GetStorage.init('env_override');
    MatrixState.pangeaController = ActivityChatTestPangeaController();
  });

  setUp(() async => client = await getTestClient());
  tearDown(() => client.dispose());

  void setSummarySlot(
    Room room,
    String stateKey,
    Map<String, dynamic> content, {
    String sender = bot,
    DateTime? at,
  }) => room.setState(
    Event(
      type: PangeaEventTypes.activitySummary,
      stateKey: stateKey,
      content: content,
      senderId: sender,
      eventId: '\$summary${eventCount++}',
      originServerTs: at ?? DateTime.now(),
      room: room,
    ),
  );

  ActivitySummaryResponseModel feedback(String userId, String text) =>
      ActivitySummaryResponseModel(
        participants: [
          ParticipantSummaryModel(
            participantId: userId,
            feedback: text,
            cefrLevel: 'A2',
            superlatives: const [],
          ),
        ],
        summary: '',
      );

  /// [userId]'s card as the bot writes it, made for their finish at
  /// [finishedAt].
  void setCard(Room room, String userId, String text, {DateTime? finishedAt}) =>
      setSummarySlot(
        room,
        ActivitySummaryStateKeys.card(userId),
        ActivitySummaryModel(
          summary: feedback(userId, text),
          finishedAt: finishedAt,
        ).toJson(),
      );

  /// A discussion the learner ended at [myFinish] (still talking when null),
  /// beside a classmate who has ended and one who has not.
  Room discussion({
    required DateTime? myFinish,
    Map<String, List<String>> awarded = const {},
  }) {
    final room = discussionRoom(
      client,
      seats: [
        discussionSeat(me, finishedAt: myFinish, archivedAt: myFinish),
        discussionSeat(
          classmate,
          finishedAt: DateTime.utc(2026, 11, 3),
          archivedAt: DateTime.utc(2026, 11, 3),
        ),
        discussionSeat(stillTalking),
      ],
      awarded: awarded,
    );
    for (final userId in [me, classmate, stillTalking, bot]) {
      room.setState(
        Event(
          type: EventTypes.RoomMember,
          stateKey: userId,
          content: {'membership': 'join'},
          senderId: userId,
          eventId: '\$member${eventCount++}',
          originServerTs: DateTime.utc(2026),
          room: room,
        ),
      );
    }
    return room;
  }

  /// A finish recent enough that the bot still serves its card.
  DateTime justNow() => DateTime.now().subtract(const Duration(minutes: 5));

  group('whose card', () {
    test('a student who ended sees their own card and nobody else\'s', () {
      final finish = justNow();
      final room = discussion(myFinish: finish);
      setCard(room, me, 'Mine.', finishedAt: finish);
      setCard(room, classmate, 'Theirs.');

      final view = room.activitySummaryView();
      expect(view.cards.map((card) => card.userId), [me]);
      expect(view.cardFor(me)?.participant?.feedback, 'Mine.');
      expect(view.groupSummary, isNull);
      expect(room.finishedLearnerRoles.map((role) => role.userId), [me]);
    });

    test('a student still talking sees no card, a classmate\'s included', () {
      final room = discussion(myFinish: null);
      setCard(room, classmate, 'Theirs.');

      expect(room.activitySummaryView().cards, isEmpty);
      expect(room.finishedLearnerRoles, isEmpty);
    });

    test('"Wait, I\'m not done" takes the card away', () {
      final room = discussion(myFinish: null);
      // The card the bot made for the finish they undid is still in state.
      setCard(room, me, 'From before.', finishedAt: justNow());

      expect(room.activitySummaryView().cards, isEmpty);
    });

    test('ending again waits for a new card, not the one from before', () {
      final firstFinish = justNow();
      final secondFinish = firstFinish.add(const Duration(minutes: 2));
      final room = discussion(myFinish: secondFinish);
      setCard(room, me, 'From before.', finishedAt: firstFinish);

      expect(room.hasActivitySummaryCardFor(me), isFalse);
      final waiting = room.activitySummaryView(
        waits: {
          me: ActivitySummaryWait(
            since: DateTime.now(),
            finishedAt: secondFinish,
          ),
        },
      );
      expect(waiting.cardFor(me)?.isLoading, isTrue);
      expect(waiting.cardFor(me)?.participant, isNull);
    });
  });

  group('never room-wide', () {
    test('every seat ended does not finish the room', () {
      final room = discussionRoom(
        client,
        seats: [
          for (final userId in [me, classmate])
            discussionSeat(
              userId,
              finishedAt: DateTime.utc(2026, 11, 3),
              archivedAt: DateTime.utc(2026, 11, 3),
            ),
        ],
      );
      setCard(room, me, 'Mine.');

      expect(room.isActivityFinished, isFalse);
      expect(room.hasGeneratedActivitySummary, isFalse);
    });

    test('a canonical slot is not a discussion\'s summary', () {
      final room = discussion(myFinish: justNow());
      setSummarySlot(
        room,
        ActivitySummaryStateKeys.canonical,
        ActivitySummaryModel(
          summary: ActivitySummaryResponseModel(
            participants: feedback(me, 'Copied.').participants,
            summary: 'The whole room.',
          ),
        ).toJson(),
      );

      expect(room.activitySummary, isNull);
      expect(room.hasActivitySummaryCardFor(me), isFalse);
      final own = room.activitySummaryView().cardFor(me);
      expect(own?.participant, isNull);
      expect(room.activitySummaryView().groupSummary, isNull);
    });
  });

  group('the request window', () {
    test('runs from the student\'s own finish', () {
      final finish = justNow();
      final room = discussion(myFinish: finish);
      setCard(room, me, 'Mine.', finishedAt: finish);

      expect(room.activitySummaryView().cardFor(me)?.canRequest, isTrue);
    });

    test('closes a day after their finish, whatever the bot wrote since', () {
      final finish = DateTime.now().subtract(
        activitySummaryServiceWindow + const Duration(minutes: 1),
      );
      final room = discussion(myFinish: finish);
      // A classmate's card, and their own, written moments ago.
      setCard(room, classmate, 'Theirs.');
      setCard(room, me, 'Mine.', finishedAt: finish);

      final own = room.activitySummaryView().cardFor(me)!;
      expect(own.participant?.feedback, 'Mine.');
      expect(own.canRequest, isFalse);
    });

    test('a finish past the window with no card shows no card', () {
      // A student who ended before discussion cards existed: the bot makes
      // none for them, so a failed card would only be noise.
      final finish = DateTime.now().subtract(
        activitySummaryServiceWindow + const Duration(minutes: 1),
      );
      final room = discussion(myFinish: finish);

      expect(room.activitySummaryView().cardFor(me), isNull);
    });

    test('a failed card past the window offers no retry', () {
      final finish = DateTime.now().subtract(
        activitySummaryServiceWindow + const Duration(minutes: 1),
      );
      final room = discussion(myFinish: finish);
      setSummarySlot(
        room,
        ActivitySummaryStateKeys.card(me),
        ActivitySummaryModel(errorAt: DateTime.now()).toJson(),
      );

      final own = room.activitySummaryView().cardFor(me)!;
      expect(own.hasFailed, isTrue);
      expect(own.canRequest, isFalse);
    });
  });

  group('own analytics', () {
    test('are due when the student ends, until they have written them', () {
      final finish = justNow();
      final room = discussion(myFinish: null);
      expect(room.needsOwnActivityAnalytics, isFalse);

      final ended = discussion(myFinish: finish);
      expect(ended.needsOwnActivityAnalytics, isTrue);

      setSummarySlot(
        ended,
        ActivitySummaryStateKeys.learnerAnalytics(me),
        ActivitySummaryAnalyticsModel().toJson(),
        sender: me,
        at: finish.add(const Duration(seconds: 1)),
      );
      expect(ended.needsOwnActivityAnalytics, isFalse);
    });
  });

  group('on screen', () {
    Future<void> pumpApp(WidgetTester tester, Widget child) =>
        tester.pumpWidget(
          MaterialApp(
            locale: const Locale('en'),
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Scaffold(body: SingleChildScrollView(child: child)),
          ),
        );

    testWidgets('the card marks the questions this student earned, by seat', (
      tester,
    ) async {
      final room = discussion(
        myFinish: justNow(),
        awarded: {
          discussionSeatKey(me): ['slug-1'],
          discussionSeatKey(classmate): ['slug-2'],
        },
      );
      await pumpApp(
        tester,
        ActivitySummaryGoals(
          room: room,
          role: room.activityPlan!.roles[ActivityMode.discussionRoleId]!,
          participantId: me,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('goal 1'), findsOneWidget);
      expect(
        tester
            .widgetList<GoalDiamond>(find.byType(GoalDiamond))
            .map((diamond) => diamond.earned),
        [true, false, false],
      );
    });

    testWidgets('a student who ended sees only their own card, above "Wait, '
        'I\'m not done"', (tester) async {
      final finish = justNow();
      final room = discussion(myFinish: finish);
      setCard(room, me, 'You asked good questions.', finishedAt: finish);
      setCard(room, classmate, 'You listened well.');
      // Already written, so opening the chat writes nothing.
      setSummarySlot(
        room,
        ActivitySummaryStateKeys.learnerAnalytics(me),
        ActivitySummaryAnalyticsModel().toJson(),
        sender: me,
      );

      // A room with a plan also scans its timeline for used vocabulary; let
      // that finish before the test closes the client's database.
      late ActivityChatController controller;
      await tester.runAsync(() async {
        var vocabScanned = false;
        controller = ActivityChatController(
          userID: me,
          room: room,
          inputFocus: FocusNode(),
        );
        controller.usedVocab.addListener(() => vocabScanned = true);
        for (var i = 0; i < 100 && !vocabScanned; i++) {
          await Future.delayed(const Duration(milliseconds: 10));
        }
      });
      addTearDown(() => tester.runAsync(controller.dispose));
      await pumpApp(
        tester,
        Column(
          children: [
            ActivitySummaryCards(activityController: controller),
            ActivityFinishedStatusMessage(activityController: controller),
          ],
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      final l10n = L10n.of(tester.element(find.byType(ActivitySummaryCards)));

      expect(find.text('You asked good questions.'), findsOneWidget);
      expect(find.text('You listened well.'), findsNothing);
      // No picker of other students, and no shared role in the card's name.
      expect(find.byType(ActivityParticipantIndicator), findsNothing);
      expect(find.textContaining('|'), findsNothing);
      // The questions stand where a roleplay's goals do.
      expect(find.text('goal 1'), findsOneWidget);
      expect(find.byIcon(Icons.flag_outlined), findsOneWidget);
      // Nobody waits on anybody, and the room is never "all finished".
      expect(find.text(l10n.waitNotDone), findsOneWidget);
      expect(find.text(l10n.waitingForOthersToFinish), findsNothing);
      expect(find.text(l10n.activityFinishedMessage), findsNothing);
    });
  });
}
