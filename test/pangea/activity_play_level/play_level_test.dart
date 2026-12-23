import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/room_summaries/room_summaries_model.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/chat/activity_sessions/not_started_session_controller.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../launch_activity_session_harness.dart';

/// The stored play choice (`play_level` on the session's
/// `pangea.activity_plan` content): its values, creation, read-back, the
/// preview that carries it to the open-session list, and the matching rule.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bot = '@bot:test.pangea.chat';
  const ana = '@ana:pangea.chat';

  group('PlayLevel values', () {
    test('every stored string reads back as its level', () {
      for (final level in PlayLevel.values) {
        expect(PlayLevel.fromValue(level.value), level);
      }
    });

    test('absent and unknown values read as easy', () {
      expect(PlayLevel.fromValue(null), PlayLevel.easy);
      expect(PlayLevel.fromValue('nightmare'), PlayLevel.easy);
      expect(PlayLevel.fromValue(''), PlayLevel.easy);
      expect(PlayLevel.fromValue(2), PlayLevel.easy);
      expect(PlayLevel.fromValue(<String>['medium']), PlayLevel.easy);
    });

    test('Hard is offered to two seats while hardAvailable is true', () {
      expect(hardAvailable, isTrue);
      expect(PlayLevel.offeredFor(2), [
        PlayLevel.easy,
        PlayLevel.medium,
        PlayLevel.hard,
      ]);
      expect(PlayLevel.offeredFor(3), [PlayLevel.easy, PlayLevel.medium]);
    });

    test('Hard is not offered when it is not available', () {
      expect(PlayLevel.offeredFor(2, available: false), [
        PlayLevel.easy,
        PlayLevel.medium,
      ]);
    });

    test('Hard cannot be stored while it is not offered', () {
      expect(
        PlayLevel.storedFor(PlayLevel.hard, seats: 2, hardAvailableNow: false),
        PlayLevel.easy,
      );
      expect(PlayLevel.storedFor(PlayLevel.medium, seats: 2), PlayLevel.medium);
      expect(PlayLevel.storedFor(PlayLevel.medium, seats: 3), PlayLevel.medium);
      expect(PlayLevel.storedFor(PlayLevel.easy, seats: 3), PlayLevel.easy);
    });

    test('Hard is offered and stored only for exactly two seats, and only '
        'once it is available', () {
      expect(PlayLevel.hardOffered(2, available: true), isTrue);
      expect(PlayLevel.hardOffered(3, available: true), isFalse);
      expect(PlayLevel.hardOffered(4, available: true), isFalse);
      expect(PlayLevel.hardOffered(2, available: false), isFalse);
      expect(
        PlayLevel.storedFor(PlayLevel.hard, seats: 2, hardAvailableNow: true),
        PlayLevel.hard,
      );
      expect(
        PlayLevel.storedFor(PlayLevel.hard, seats: 3, hardAvailableNow: true),
        PlayLevel.easy,
      );
    });

    test('only Easy has writing assistance', () {
      expect(PlayLevel.easy.writingAssistanceOn, isTrue);
      expect(PlayLevel.medium.writingAssistanceOn, isFalse);
      expect(PlayLevel.hard.writingAssistanceOn, isFalse);
    });
  });

  group('PlayLevelIntent', () {
    tearDown(PlayLevelIntent.clear);

    test('is remembered per activity until it is consumed', () {
      PlayLevelIntent.set('act-1', PlayLevel.medium);
      expect(PlayLevelIntent.peek('act-1'), PlayLevel.medium);
      // A failed launch peeks and tries again with the same choice.
      expect(PlayLevelIntent.peek('act-1'), PlayLevel.medium);
      expect(PlayLevelIntent.peek('act-2'), PlayLevel.easy);

      PlayLevelIntent.consume('act-1');
      expect(PlayLevelIntent.peek('act-1'), PlayLevel.easy);
    });

    test('the next start replaces an abandoned one', () {
      PlayLevelIntent.set('act-1', PlayLevel.medium);
      PlayLevelIntent.set('act-1', PlayLevel.easy);
      expect(PlayLevelIntent.peek('act-1'), PlayLevel.easy);
    });

    test('clear forgets every activity', () {
      PlayLevelIntent.set('act-1', PlayLevel.medium);
      PlayLevelIntent.set('act-2', PlayLevel.medium);
      PlayLevelIntent.clear();
      expect(PlayLevelIntent.peek('act-1'), PlayLevel.easy);
      expect(PlayLevelIntent.peek('act-2'), PlayLevel.easy);
    });
  });

  group('creation and read-back', () {
    late Client client;

    ActivityPlanModel plan() => ActivityPlanModel(
      req: ActivityPlanRequest(
        topic: 'jobs',
        mode: 'Roleplay',
        objective: 'introduce yourself',
        media: MediaEnum.nan,
        cefrLevel: LanguageLevelTypeEnum.a1,
        languageOfInstructions: 'en',
        targetLanguage: 'de',
        numberOfParticipants: 2,
      ),
      title: 'Speed-Dating Interview',
      description: 'Meet someone new.',
      learningObjective: 'lo',
      instructions: 'i',
      vocab: const [],
      activityId: 'act-1',
      roles: const {},
    );

    setUp(() async {
      client = await LaunchActivitySessionHarness.readyClient();
    });

    tearDown(() => client.dispose());

    /// The plan reference event the launch sent as initial state.
    Map<String, dynamic> planEventSent() =>
        LaunchActivitySessionHarness.initialState().singleWhere(
          (e) => e['type'] == PangeaEventTypes.activityPlan,
        );

    Map<String, dynamic> planContentSent() =>
        Map<String, dynamic>.from(planEventSent()['content'] as Map);

    /// A joined room whose plan reference holds [content], as the room syncs.
    Future<Room> roomWithPlan(Map<String, dynamic> content) async {
      const roomId = '!read:fakeServer.notExisting';
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'read-${content.hashCode}',
          rooms: RoomsUpdate(
            join: {
              roomId: JoinedRoomUpdate(
                state: [
                  MatrixEvent(
                    type: PangeaEventTypes.activityPlan,
                    content: content,
                    stateKey: '',
                    senderId: client.userID!,
                    eventId: '\$plan-${content.hashCode}',
                    originServerTs: DateTime.now(),
                  ),
                ],
              ),
            },
          ),
        ),
      );
      return client.getRoomById(roomId)!;
    }

    for (final level in [PlayLevel.easy, PlayLevel.medium]) {
      test('${level.name} is written into the plan reference at creation and '
          'reads back from the room', () async {
        await client.launchActivitySession(plan(), null, playLevel: level);

        // Written under the empty state key readers look it up by.
        expect(planEventSent()['state_key'] ?? '', '');
        final content = planContentSent();
        expect(content['play_level'], level.value);
        // The other keys of the reference are as they were.
        expect(content['activity_id'], 'act-1');

        final room = await roomWithPlan(content);
        expect(room.playLevel, level);
      });
    }

    for (final (level, xp) in [
      (PlayLevel.easy, 50),
      (PlayLevel.medium, 100),
      (PlayLevel.hard, 150),
    ]) {
      test('a goal pays $xp in a session started on ${level.name}, saved on '
          'the session', () async {
        await client.launchActivitySession(plan(), null, playLevel: level);
        expect(planContentSent()['goal_xp'], xp);
        expect((await roomWithPlan(planContentSent())).goalXp, xp);
      });
    }

    test('a goal pays what the session saved, never what its level says, and '
        '50 where nothing readable was saved', () async {
      for (final (saved, xp) in [
        (null, 50),
        (75, 50),
        ('150', 50),
        (150, 150),
      ]) {
        final room = await roomWithPlan({
          'activity_id': 'act-1',
          'play_level': 'medium',
          'goal_xp': ?saved,
        });
        expect(room.goalXp, xp, reason: 'saved $saved');
      }
    });

    test('a launch with no choice writes easy', () async {
      await client.launchActivitySession(plan(), null);
      expect(planContentSent()['play_level'], 'easy');
    });

    test('a Hard for a two-seat plan is written as hard', () async {
      await client.launchActivitySession(
        plan(),
        null,
        playLevel: PlayLevel.hard,
      );
      expect(planContentSent()['play_level'], 'hard');
    });

    test('a plan reference with no play_level reads as easy', () async {
      final room = await roomWithPlan({'activity_id': 'act-1'});
      expect(room.playLevel, PlayLevel.easy);
    });

    test('an unknown play_level reads as easy', () async {
      final room = await roomWithPlan({
        'activity_id': 'act-1',
        'play_level': 'nightmare',
      });
      expect(room.playLevel, PlayLevel.easy);
    });

    test('a hard session written by a later client reads as hard', () async {
      final room = await roomWithPlan({
        'activity_id': 'act-1',
        'play_level': 'hard',
      });
      expect(room.playLevel, PlayLevel.hard);
    });

    test('a room that is not an activity session reads as easy', () async {
      final room = Room(
        id: '!plain:fakeServer.notExisting',
        client: client,
        membership: Membership.join,
      );
      expect(room.playLevel, PlayLevel.easy);
    });
  });

  group('the room preview', () {
    Map<String, dynamic> previewJson(Map<String, dynamic> planContent) => {
      PangeaEventTypes.activityPlan: {
        'default': {'content': planContent},
      },
      'membership_summary': {ana: 'join'},
    };

    test('carries play_level from the projected plan keys', () {
      final summary = RoomSummaryResponse.fromJson(
        previewJson({
          'activity_id': 'act-1',
          'play_level': 'medium',
          'goal_xp': 100,
        }),
        l1Code: 'en',
      );
      expect(summary.activityId, 'act-1');
      expect(summary.playLevel, PlayLevel.medium);
      expect(summary.goalXp, 100);
    });

    test('absent and unknown read as easy', () {
      expect(
        RoomSummaryResponse.fromJson(
          previewJson({'activity_id': 'act-1'}),
          l1Code: 'en',
        ).playLevel,
        PlayLevel.easy,
      );
      expect(
        RoomSummaryResponse.fromJson(
          previewJson({'activity_id': 'act-1', 'play_level': 'x'}),
          l1Code: 'en',
        ).playLevel,
        PlayLevel.easy,
      );
    });

    test('a preview with no plan at all reads as easy', () {
      final summary = RoomSummaryResponse.fromJson({
        'membership_summary': {ana: 'join'},
      }, l1Code: 'en');
      expect(summary.playLevel, PlayLevel.easy);
    });
  });

  group('matching by play choice', () {
    setUpAll(() async {
      final tempDir = await Directory.systemTemp.createTemp('play_level_match');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (methodCall) async => tempDir.path,
          );
      await GetStorage.init('env_override');
    });

    setUp(() {
      dotenv.testLoad(mergeWith: {'BOT_NAME': bot});
      RoomSummaryResponse.referencePlanResolver = (_) => null;
    });

    tearDown(() {
      RoomSummaryResponse.referencePlanResolver =
          RoomSummaryResponse.defaultReferencePlanResolver;
    });

    /// An open session: one learner seated, a seat free, the plan unhydrated
    /// so seats read as unknown and the session stays open.
    RoomSummaryResponse open(PlayLevel? level) => RoomSummaryResponse(
      membershipSummary: {ana: 'join'},
      activityId: 'act-1',
      playLevel: level ?? PlayLevel.easy,
      activityRoles: ActivityRolesModel({
        'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
      }),
    );

    ActivitySessionSummariesModel summaries(
      Map<String, RoomSummaryResponse> byRoom,
    ) => ActivitySessionSummariesModel(byRoom, activityId: 'act-1');

    test('skips a session with a different choice and takes one with the '
        'same', () {
      final all = summaries({
        '!easy:s': open(PlayLevel.easy),
        '!medium:s': open(PlayLevel.medium),
      });

      expect(
        NotStartedSessionController.openSessionsPlayedAt(
          all,
          PlayLevel.medium,
        ).keys,
        ['!medium:s'],
      );
      expect(
        NotStartedSessionController.openSessionsPlayedAt(
          all,
          PlayLevel.easy,
        ).keys,
        ['!easy:s'],
      );
    });

    test('a learner whose choice no open session shares joins none', () {
      final all = summaries({'!medium:s': open(PlayLevel.medium)});

      expect(
        NotStartedSessionController.openSessionsPlayedAt(all, PlayLevel.easy),
        isEmpty,
      );
    });

    test('a session whose preview carries no choice counts as easy', () {
      final fromPreview = RoomSummaryResponse.fromJson({
        PangeaEventTypes.activityPlan: {
          'default': {
            'content': {'activity_id': 'act-1'},
          },
        },
        PangeaEventTypes.activityRole: {
          'default': {
            'content': ActivityRolesModel({
              'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
            }).toJson(),
          },
        },
        'membership_summary': {ana: 'join'},
      }, l1Code: 'en');
      final all = summaries({'!old:s': fromPreview});

      expect(
        NotStartedSessionController.openSessionsPlayedAt(
          all,
          PlayLevel.easy,
        ).keys,
        ['!old:s'],
      );
      expect(
        NotStartedSessionController.openSessionsPlayedAt(all, PlayLevel.medium),
        isEmpty,
      );
    });

    test('the sessions already tried are still skipped', () {
      final all = summaries({
        '!a:s': open(PlayLevel.medium),
        '!b:s': open(PlayLevel.medium),
      });

      expect(
        NotStartedSessionController.openSessionsPlayedAt(
          all,
          PlayLevel.medium,
          exclude: {'!a:s'},
        ).keys,
        ['!b:s'],
      );
    });
  });

  test('only Medium turns message translation off', () {
    expect(
      {for (final l in PlayLevel.values) l: l.readingTranslationOn},
      {PlayLevel.easy: true, PlayLevel.medium: false, PlayLevel.hard: true},
    );
  });
}
