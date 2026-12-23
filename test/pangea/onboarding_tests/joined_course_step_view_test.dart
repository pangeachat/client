import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/avatar_provider.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_state_controller.dart';
import 'package:fluffychat/routes/onboarding/onboarding_step_views/joined_course_step_view.dart';
import 'package:fluffychat/routes/onboarding/onboarding_steps/joined_course_onboarding_step.dart';
import 'package:fluffychat/routes/onboarding/trial_info_provider.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

import 'package:matrix/matrix.dart'
    show Client, Event, EventTypes, Membership, Room;

/// Skips `initMatrix()` — the course card only wants a client on the subtree
/// for its info chips to resolve the course room off.
class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  Client get client => _client;
}

/// #8593 — the joined-course page is where a link join now finishes even when
/// the course's quest doesn't resolve, so it has to say what was joined from
/// the space alone. See `onboarding.instructions.md`.
///
/// #8949 — the card's language / level / count chips are now the shared
/// [CourseInfoChips], so the count is the course's activities (from the quest
/// outline) rather than its Mission count, and every course surface reads the
/// same three chips.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const spaceId = '!course:fakeServer.notExisting';
  const spaceName = 'Intro to German';

  late Client client;

  setUpAll(() async {
    // A warm language cache — the info chips' language chip resolves through
    // PLanguageStore, and an unseeded store fetches over the network.
    SharedPreferences.setMockInitialValues({
      PrefKey.lastFetched: DateTime.now().toIso8601String(),
      PrefKey.languagesKey: jsonEncode({
        PrefKey.languagesKey: [
          {
            'language_code': 'de',
            'language_name': 'German',
            'l2_support': 'full',
          },
          {'language_code': 'en', 'language_name': 'English'},
        ],
      }),
    });
    await PLanguageStore.initialize();
    // The course avatar reads the bot name out of the environment.
    dotenv.testLoad(mergeWith: <String, String>{});
    // Localizations are deferred-loaded, so a subtree built before the locale
    // resolves pumps empty. Preload the one locale this file renders in.
    await lookupL10n(const Locale('en'));
    client = await getTestClient();

    final space = Room(
      id: spaceId,
      client: client,
      membership: Membership.join,
    );
    space.setState(
      Event(
        type: 'm.room.name',
        content: {'name': spaceName},
        stateKey: '',
        senderId: '@test:fakeServer.notExisting',
        eventId: '\$name',
        originServerTs: DateTime.utc(2026, 1, 1),
        room: space,
      ),
    );
    client.rooms.add(space);
    // The info chips' language chip reads the learner's languages off the
    // controller.
    MatrixState.pangeaController = PangeaController(
      matrixState: _FakeMatrixState(client),
    );
  });

  tearDownAll(() => client.dispose());

  setUp(QuestRepo.resetOutlineCacheForTest);

  tearDown(() {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.resetOutlineCacheForTest();
  });

  /// The quest behind [quest], as the info chips read it: two Missions holding
  /// three activities between them.
  void seedOutline() {
    ActivityPlanModel plan(String id) => ActivityPlanModel(
      req: ActivityPlanRequest(
        topic: '',
        mode: '',
        objective: '',
        media: MediaEnum.nan,
        cefrLevel: LanguageLevelTypeEnum.a1,
        languageOfInstructions: 'en',
        targetLanguage: 'de',
        numberOfParticipants: 2,
      ),
      title: '',
      learningObjective: '',
      instructions: '',
      vocab: const [],
      activityId: id,
    );

    QuestObjectiveGroup group(String id, List<String> activityIds) =>
        QuestObjectiveGroup(
          objective: LearningObjective(id: id, objective: 'obj-$id'),
          activities: [
            for (final a in activityIds)
              QuestActivity(activityId: a, plan: plan(a)),
          ],
        );

    QuestRepo.debugBuildOutline = (_, {String? courseRoomId}) async =>
        Result.value(
          QuestOutline(
            quest: QuestPlan(
              id: 'quest-1',
              name: 'German A1: Your Journey',
              description: '',
              targetLanguage: 'de',
              targetCefr: 'A1',
              sequence: const [],
            ),
            groups: [
              group('lo-a', ['a', 'b']),
              group('lo-b', ['c']),
            ],
          ),
        );
  }

  CoursePlanModel quest() => CoursePlanModel(
    uuid: 'quest-1',
    title: 'German A1: Your Journey',
    description: 'Travel the German-speaking world.',
    targetLanguage: 'de',
    languageOfInstructions: 'en',
    cefrLevel: LanguageLevelTypeEnum.a1,
    topicIds: const ['a', 'b'],
    mediaIds: const [],
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
  );

  Future<void> pumpPage(WidgetTester tester, {CoursePlanModel? course}) async {
    final state = OnboardingStateController(
      accountUpdater: MockAccountUpdater(),
      courseProvider: MockCourseProvider(),
      avatarProvider: MockAvatarProvider(),
      trialInfoProvider: MockTrialInfoProvider(),
    )..setJoinedRoomId(spaceId);
    if (course != null) state.setJoinedCoursePlan(course);

    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(client),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: JoinedCourseStepView(
              step: JoinedCourseOnboardingStep(
                client: client,
                state: state,
                maxRemainingSteps: 0,
              ),
              loading: false,
              hasNextStep: false,
              forward: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('without a quest the space still names what was joined', (
    tester,
  ) async {
    seedOutline();
    await pumpPage(tester);
    expect(find.text(spaceName), findsOneWidget);
    // The chips and description describe the quest, so they stay away.
    expect(find.text('DE'), findsNothing);
    expect(find.textContaining('activit'), findsNothing);
  });

  testWidgets('with a quest the full course card is shown', (tester) async {
    seedOutline();
    // The card counts the activities of the course's own Can-Do list; a
    // course without one shows none (client#9828).
    final space = client.getRoomById(spaceId)!;
    giveCourseItsList(space, {'lo-a': [], 'lo-b': []});
    addTearDown(() {
      space.states.remove(PangeaEventTypes.courseMissions);
      space.states.remove(EventTypes.RoomPowerLevels);
    });
    await pumpPage(tester, course: quest());

    expect(find.text('German A1: Your Journey'), findsOneWidget);
    expect(find.text('Travel the German-speaking world.'), findsOneWidget);
    // The shared course info chips (#8949): the course's language, its level,
    // and how many activities it holds — never its Mission count.
    expect(find.text('DE'), findsOneWidget);
    expect(find.text('3 activities'), findsOneWidget);
    expect(find.textContaining('module'), findsNothing);
  });

  // Owner decision 2026-10-28 (hand test): the page names no inviter. It
  // picked an arbitrary course admin, so a student invited by one teacher
  // was greeted with another's name. It now just says "Your teacher".
  testWidgets('a course teacher is shown as "Your teacher", not by name', (
    tester,
  ) async {
    seedOutline();
    final space = client.getRoomById(spaceId)!;
    Event state(String type, String stateKey, Map<String, Object?> content) =>
        Event(
          type: type,
          content: content,
          stateKey: stateKey,
          senderId: '@coteacher:fakeServer.notExisting',
          eventId: '\$$type$stateKey',
          originServerTs: DateTime.utc(2026, 1, 1),
          room: space,
        );
    space.setState(
      state('m.room.member', '@coteacher:fakeServer.notExisting', {
        'membership': 'join',
        'displayname': 'Coteacher Chen',
      }),
    );
    space.setState(
      state('m.room.power_levels', '', {
        'users': {'@coteacher:fakeServer.notExisting': 100},
      }),
    );
    addTearDown(() {
      space.states.remove('m.room.power_levels');
      space.states['m.room.member']?.remove(
        '@coteacher:fakeServer.notExisting',
      );
    });

    await pumpPage(tester, course: quest());

    expect(find.text('Your teacher'), findsOneWidget);
    expect(find.text('Coteacher Chen'), findsNothing);
  });

  // A student's other joins say this in a snackbar; sign-up never did, so the
  // welcome page says it (course-analytics-access.instructions.md).
  group('told that teachers can see their progress', () {
    const notice =
        'Your teachers in $spaceName can now see your learning progress.';

    void seedCourse({required bool requireAccess, bool admin = false}) {
      final space = client.getRoomById(spaceId)!;
      Event state(String type, Map<String, Object?> content) => Event(
        type: type,
        content: content,
        stateKey: '',
        senderId: '@coteacher:fakeServer.notExisting',
        eventId: '\$$type',
        originServerTs: DateTime.utc(2026, 1, 1),
        room: space,
      );
      space.setState(
        state('pangea.course_settings', {
          'require_analytics_access': requireAccess,
        }),
      );
      space.setState(
        state('m.room.power_levels', {
          'users': {if (admin) client.userID!: 100},
        }),
      );
      addTearDown(() {
        space.states.remove('pangea.course_settings');
        space.states.remove('m.room.power_levels');
      });
    }

    testWidgets('when the course requires sharing', (tester) async {
      seedOutline();
      seedCourse(requireAccess: true);
      await pumpPage(tester, course: quest());
      expect(find.text(notice), findsOneWidget);
    });

    testWidgets('even when the course content fails to load', (tester) async {
      seedCourse(requireAccess: true);
      await pumpPage(tester);
      expect(find.text(notice), findsOneWidget);
    });

    testWidgets('not when the course does not require it', (tester) async {
      seedOutline();
      seedCourse(requireAccess: false);
      await pumpPage(tester, course: quest());
      expect(find.text(notice), findsNothing);
    });

    testWidgets('not when they teach the course themselves', (tester) async {
      seedOutline();
      seedCourse(requireAccess: true, admin: true);
      await pumpPage(tester, course: quest());
      expect(find.text(notice), findsNothing);
    });

    // Without the course's details: the card that holds them has a fixed height
    // and overflows at this text size whether or not the notice is there.
    testWidgets('on a small phone with large text, by scrolling', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.5;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      seedCourse(requireAccess: true);
      await pumpPage(tester);
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text(notice));
      await tester.pumpAndSettle();
      expect(find.text(notice).hitTestable(), findsOneWidget);
    });

    testWidgets('in a short window, where the keyboard scrolls the page', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(667, 220);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      seedCourse(requireAccess: true);
      await pumpPage(tester);
      final top = tester.getTopLeft(find.text(notice)).dy;

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(notice)).dy, lessThan(top));
    });
  });
}
