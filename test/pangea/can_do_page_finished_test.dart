import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' hide Result;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/routes/analytics/activities/objective_details_view.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/course_objectives/activity_carousel.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'activity_session_fixtures.dart';
import 'courses/course_missions_fixtures.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}

  @override
  final AnalyticsDataService analyticsDataService = _Analytics();
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

class _Analytics implements AnalyticsDataService {
  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A Can-Do's page lists the learner's finished activities of it from every
/// joined course, as the XP beside them counts them, whichever course the page
/// reads from.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const canDoId = 'lo-1';
  const roomA = '!a:fakeServer.notExisting';
  const roomB = '!b:fakeServer.notExisting';

  late Client client;
  late SharedPreferences store;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('can_do_finished');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
        'BOT_NAME': testDiscussionBotId,
      },
    );
    SharedPreferences.setMockInitialValues({});
    store = await AppSettings.init(loadWebConfigFile: false);
  });

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = FakePangeaController(
      client: client,
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
    QuestRepo.resetOutlineCacheForTest();
  });

  tearDown(() async {
    QuestRepo.debugBuildOutline = null;
    QuestRepo.resetOutlineCacheForTest();
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  /// A joined Spanish course listing [activityIds] under the one Can-Do.
  /// [copies] names each listed copy's original.
  void joinCourse(
    String roomId,
    List<String> activityIds, {
    Map<String, String> copies = const {},
  }) {
    final room = Room(id: roomId, client: client, membership: Membership.join);
    client.rooms.add(room);
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putPowerLevels(room);
    putState(
      room,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'quest-$roomId', l2: 'es').toJson(),
    );
    giveCourseItsList(room, {canDoId: activityIds});

    const canDo = LearningObjective(id: canDoId, objective: 'Can say hello.');
    final buildOthers = QuestRepo.debugBuildOutline;
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        courseRoomId != roomId
        ? buildOthers!(id, courseRoomId: courseRoomId)
        : Result.value(
            QuestOutline(
              quest: QuestPlan(
                id: id,
                name: '',
                description: '',
                targetLanguage: 'es',
                sequence: const [
                  QuestObjectiveStep(objective: canDo, wasMinted: false),
                ],
              ),
              groups: [
                QuestObjectiveGroup(
                  objective: canDo,
                  activities: [
                    for (final activityId in activityIds)
                      QuestActivity(
                        activityId: activityId,
                        plan: twoRoleActivityPlan(activityId: activityId),
                      ),
                  ],
                ),
              ],
              familyIdsByActivity: {
                for (final copy in copies.entries)
                  copy.key: [copy.value, copy.key],
              },
            ),
          );
  }

  /// The learner's saved sessions, one per activity named, each of 30 XP.
  void finish(List<String> activityIds) {
    for (final (i, activityId) in activityIds.indexed) {
      client.rooms.add(
        activitySessionRoom(
          client,
          roomId: '!session$i:fakeServer.notExisting',
          activityId: activityId,
          roles: {
            'r1': ActivityRoleModel(
              id: 'r1',
              userId: testSessionUserId,
              role: 'Fan',
              finishedAt: DateTime.utc(2026, 12),
              archivedAt: DateTime.utc(2026, 12),
            ),
          },
        ),
      );
    }
    MissionXpCache.instance.seed(
      xpByRoom: {
        for (final i in activityIds.indexed)
          '!session${i.$1}:fakeServer.notExisting': 30,
      },
    );
  }

  /// The page as the Can-Dos list opens it from [courseId], and its row of
  /// finished activities.
  Future<ActivityCarousel> finishedRow(
    WidgetTester tester, {
    required String courseId,
    String missionId = canDoId,
  }) async {
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: ObjectiveDetailsView(
            missionId: missionId,
            courseId: courseId,
            closeButton: const SizedBox(),
          ),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return tester.widget<ActivityCarousel>(find.byType(ActivityCarousel));
  }

  List<String> idsIn(ActivityCarousel row) => [
    for (final activity in row.activities) activity.activityId,
  ];

  group('a statement still the original', () {
    const otherId = 'lo-2';

    tearDown(() => RateLimitPause.now = DateTime.now);

    /// A course of two Can-Dos, each untranslated until read [translatedFrom].
    /// Returns how often it was read.
    int Function() joinUntranslated({required int translatedFrom}) {
      joinCourse(roomA, ['a1']);
      giveCourseItsList(client.getRoomById(roomA)!, {
        canDoId: ['a1'],
        otherId: ['a1'],
      });
      finish(['a1']);
      final build = QuestRepo.debugBuildOutline!;
      var reads = 0;
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
        final whole = (await build(
          id,
          courseRoomId: courseRoomId,
        )).asValue!.value;
        final pending = ++reads < translatedFrom;
        return Result.value(
          whole.withCourse(
            groups: [
              for (final (loId, original, translated) in [
                (canDoId, 'Puede saludar.', 'Can say hello.'),
                (otherId, 'Puede pedir.', 'Can order.'),
              ])
                QuestObjectiveGroup(
                  objective: LearningObjective(
                    id: loId,
                    objective: pending ? original : translated,
                    translationPending: pending,
                  ),
                  activities: whole.groups.single.activities,
                ),
            ],
          ),
        );
      };
      return () => reads;
    }

    Future<void> nextRead(WidgetTester tester) async {
      await tester.pump(const Duration(seconds: 15));
      await tester.pump(const Duration(milliseconds: 100));
    }

    testWidgets('fills in when its translation arrives', (tester) async {
      RateLimitPause.now = tester.binding.clock.now;
      final reads = joinUntranslated(translatedFrom: 2);
      await finishedRow(tester, courseId: roomA);
      expect(find.textContaining('Puede saludar.'), findsOneWidget);
      expect(find.byIcon(Icons.translate), findsOneWidget);

      await nextRead(tester);
      expect(find.text('Can say hello.'), findsOneWidget);
      expect(find.byIcon(Icons.translate), findsNothing);
      expect(reads(), 2);
    });

    testWidgets('fills in on a Can-Do the open page moved to', (tester) async {
      RateLimitPause.now = tester.binding.clock.now;
      joinUntranslated(translatedFrom: 2);
      await finishedRow(tester, courseId: roomA);
      await finishedRow(tester, courseId: roomA, missionId: otherId);
      expect(find.textContaining('Puede pedir.'), findsOneWidget);
      expect(find.byIcon(Icons.translate), findsOneWidget);

      await nextRead(tester);
      expect(find.text('Can order.'), findsOneWidget);
      expect(find.byIcon(Icons.translate), findsNothing);
    });
  });

  testWidgets('an activity only another joined course lists is there', (
    tester,
  ) async {
    joinCourse(roomB, ['b1', 'shared']);
    joinCourse(roomA, ['shared', 'a1', 'a2']);
    finish(['a1', 'a1', 'a1', 'shared']);

    final row = await finishedRow(tester, courseId: roomB);

    expect(find.text('Completed activities (2)'), findsOneWidget);
    expect(idsIn(row), ['shared', 'a1']);
    expect(row.timesCompletedByActivity!('a1'), 3);
    expect(row.xpByActivity('a1'), 90);
  });

  testWidgets('an activity and a course copy of it are one', (tester) async {
    joinCourse(roomB, ['a1-copy'], copies: {'a1-copy': 'a1'});
    joinCourse(roomA, ['a1']);
    finish(['a1', 'a1-copy']);

    final row = await finishedRow(tester, courseId: roomB);

    expect(find.text('Completed activities (1)'), findsOneWidget);
    expect(idsIn(row), ['a1-copy']);
    expect(row.timesCompletedByActivity!('a1-copy'), 2);
    expect(row.xpByActivity('a1-copy'), 60);
  });
}
