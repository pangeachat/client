@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/bot_activty_role_room_extension.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/saved_analytics_extension.dart';
import 'package:fluffychat/features/analytics_access/course_settings_extension.dart';
import 'package:fluffychat/features/analytics_data/analytics_settings_extension.dart';
import 'package:fluffychat/features/analytics_data/analytics_settings_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_status_room_extension.dart';
import 'package:fluffychat/features/analytics_data/server_event_arrivals.dart';
import 'package:fluffychat/features/bot/bot_options_model.dart';
import 'package:fluffychat/features/bot/bot_room_extension.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/can_do_progress.dart';
import 'package:fluffychat/features/quests/course_progress_event.dart';
import 'package:fluffychat/features/quests/course_progress_room_extension.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/quest_progression_resolver.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/extensions/create_room_extension.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/lemmas/user_lemma_info_extension.dart';
import 'package:fluffychat/pangea/lemmas/user_set_lemma_info.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/chat/chat_details/teacher_mode_model.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/text_to_speech_response_model.dart';
import 'package:fluffychat/routes/chat_list/course_chats_settings_model.dart';
import 'package:fluffychat/routes/chat_list/default_chats_room_extension.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../endpoint_test_env.dart';
import 'contract_harness.dart';

/// Phase 2, part 1 — custom state-event and timeline-event contracts
/// (client#8574). Every write goes through the client's real extension
/// methods; every assertion reads the SERVER's state.
void main() {
  if (!EndpointTestEnv.available) {
    test(
      'synapse contract suite is local-only',
      () {},
      skip: 'requires client/.env',
    );
    return;
  }

  late Client client;

  setUpAll(() async {
    await ContractHarness.initTestEnvironment();
    client = await ContractHarness.loggedIn('contract-p2-state-a');
  });

  tearDownAll(() async {
    await ContractHarness.dispose(client);
  });

  Future<Room> makeSessionRoom({String? activityId}) async {
    final roomId = await client.launchActivitySession(
      ActivityPlanModel(
        req: ActivityPlanRequest(
          topic: 'phase2',
          mode: 'discussion',
          objective: 'state-event contracts',
          media: MediaEnum.nan,
          cefrLevel: LanguageLevelTypeEnum.a1,
          languageOfInstructions: 'en',
          targetLanguage: 'es',
          numberOfParticipants: 2,
        ),
        title: 'P2 Activity',
        learningObjective: 'state-event contracts',
        instructions: 'talk',
        vocab: [],
        activityId: activityId ?? 'p2-activity',
      ),
      ActivityRole(id: 'role-1', name: 'speaker', goal: null, goals: []),
      primarySpace: null,
    );
    ContractHarness.trackRoom(client, roomId);
    await ContractHarness.waitUntil(client, () {
      final room = client.getRoomById(roomId);
      // Power levels too: setBotOptions gates on canChangeStateEvent, which
      // reads the LOCAL m.room.power_levels and silently no-ops without it.
      return room?.getState(PangeaEventTypes.activityRole) != null &&
          room?.getState(EventTypes.RoomPowerLevels) != null;
    });
    return client.getRoomById(roomId)!;
  }

  group('pangea.activity_roles lifecycle', () {
    test('finish, continue, finish-all, and archive-with-replay', () async {
      final room = await makeSessionRoom(activityId: 'p2-lifecycle');

      Future<Map<String, Object?>?> ownRole() async {
        final state = await ContractHarness.serverState(client, room.id);
        final roles =
            state[PangeaEventTypes.activityRole]?['']?['roles'] as Map?;
        return (roles?['role-1'] as Map?)?.cast<String, Object?>();
      }

      // The claim landed at creation.
      expect((await ownRole())?['user_id'], client.userID);

      await room.finishActivity();
      await ContractHarness.waitUntil(
        client,
        () => room.ownRoleState?.isFinished == true,
      );
      expect((await ownRole())?['finished_at'], isNotNull);

      await room.continueActivity();
      await ContractHarness.waitUntil(
        client,
        () => room.ownRoleState?.isFinished == false,
      );
      // Positive first: a bare isNull is satisfied by the role (or the whole
      // roles event) being absent. The serializer always emits the key.
      final continued = await ownRole();
      expect(continued, isNotNull);
      expect(continued!.containsKey('finished_at'), true);
      expect(
        continued['finished_at'],
        isNull,
        reason: 'continue must clear the finished stamp',
      );

      await room.finishActivityForAll();
      await ContractHarness.waitUntil(
        client,
        () => room.ownRoleState?.isFinished == true,
      );
      expect((await ownRole())?['finished_at'], isNotNull);

      // Archive with the at: override — the #8258 repair contract: a
      // re-write replays the ORIGINAL instant instead of stamping a new
      // one, and it is serialized as UTC.
      // A LOCAL wall-clock instant pins the serializer's toUtc()
      // normalization too (a UTC input would make that a no-op).
      final replayInstant = DateTime(2026, 1, 2, 3, 4, 5);
      await room.archiveActivity(at: replayInstant);
      final archivedAt = (await ownRole())?['archived_at'] as String?;
      expect(
        archivedAt,
        replayInstant.toUtc().toIso8601String(),
        reason: 'archive must persist the replayed instant, normalized to UTC',
      );
    });
  });

  group('pangea.bot_options / pangea.bot_participant', () {
    test('setBotOptions writes the full serializer shape', () async {
      final room = await makeSessionRoom(activityId: 'p2-bot-options');
      final options = BotOptionsModel(
        mode: 'discussion',
        targetLanguage: 'es',
        languageLevel: LanguageLevelTypeEnum.b1,
        topic: 'contract suite',
      );

      await room.setBotOptions(options);

      final state = await ContractHarness.serverState(client, room.id);
      expect(state[PangeaEventTypes.botOptions]?[''], options.toJson());
    });

    test('addBotToActivity writes the empty-content marker', () async {
      final room = await makeSessionRoom(activityId: 'p2-bot-marker');

      await room.addBotToActivity();

      final state = await ContractHarness.serverState(client, room.id);
      expect(
        state[PangeaEventTypes.botParticipant]?[''],
        {},
        reason:
            'the marker is a pure presence gate — empty content IS the '
            'contract (#7027)',
      );
    });
  });

  group('course-space state writes', () {
    test('addCourseToSpace writes the plan and opens space-child PL', () async {
      // A space created WITHOUT a course plan (the add-to-existing flow).
      final spaceId = await client.createPangeaSpace(
        name: 'P2 Attach ${DateTime.now().millisecondsSinceEpoch}',
        visibility: Visibility.private,
        joinRules: JoinRules.knock,
      );
      ContractHarness.trackRoom(client, spaceId);
      await ContractHarness.waitUntil(
        client,
        () =>
            client.getRoomById(spaceId)?.getState(EventTypes.RoomPowerLevels) !=
            null,
      );
      final space = client.getRoomById(spaceId)!;
      // The quest's list is read before anything is written. It comes from
      // choreo, which this suite does not exercise, so answer it here.
      QuestRepo.debugDisplayL1 = 'en';
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) async => Result.value(
        QuestOutline(
          quest: const QuestPlan(
            id: 'p2-attached-course',
            name: '',
            description: '',
            targetLanguage: 'es',
            sequence: [],
          ),
          groups: const [
            QuestObjectiveGroup(
              objective: LearningObjective(id: 'p2-lo', objective: ''),
              activities: [],
            ),
          ],
        ),
      );
      addTearDown(() {
        QuestRepo.debugBuildOutline = null;
        QuestRepo.debugDisplayL1 = null;
        QuestRepo.resetOutlineCacheForTest();
      });

      await space.addCourseToSpace('p2-attached-course', targetLanguage: 'es');

      final state = await ContractHarness.serverState(client, spaceId);
      expect(
        state[PangeaEventTypes.coursePlan]?['']?['uuid'],
        'p2-attached-course',
      );
      expect(state[PangeaEventTypes.coursePlan]?['']?['l2'], 'es');
      expect(state[PangeaEventTypes.courseMissions]?[''], {
        'version': 1,
        'revision': 1,
        'missions': [
          {'lo_id': 'p2-lo', 'activity_ids': <String>[]},
        ],
      }, reason: 'a course admin attaching a quest saves its own Can-Do list');
      final powerLevels = state['m.room.power_levels']?[''];
      expect(
        (powerLevels?['events'] as Map?)?['m.space.child'],
        0,
        reason:
            'attaching a course must let students add activity sessions '
            '(read-modify-write of the PL event)',
      );
      // The RMW rebuilds the WHOLE event from local state — a stale/empty
      // read would clobber everything else, so preservation is the contract.
      expect(
        (powerLevels?['users'] as Map?)?[client.userID],
        SpaceConstants.powerLevelOfOwner,
      );
      expect(powerLevels?['state_default'], 50);
    });

    test('teacher mode, capacity, chat-list settings, and the analytics '
        'toggle round-trip', () async {
      final spaceId = await client.createPangeaSpace(
        name: 'P2 Settings ${DateTime.now().millisecondsSinceEpoch}',
        visibility: Visibility.private,
        joinRules: JoinRules.knock,
      );
      ContractHarness.trackRoom(client, spaceId);
      await ContractHarness.waitUntil(
        client,
        () => client.getRoomById(spaceId) != null,
      );
      final space = client.getRoomById(spaceId)!;

      final teacherMode = TeacherModeModel(
        enabled: true,
        starsToUnlockObjective: 3,
      );
      await space.setTeacherMode(teacherMode);
      await space.updateRoomCapacity(12);
      await space.setCourseChatsSettings(
        const CourseChatsSettingsModel(dismissedIntroChat: true),
      );
      // The toggle RMWs from LOCAL pangea.course_settings state; wait for
      // the preceding write's echo so it flips from real state, not a
      // stale read.
      await ContractHarness.waitUntil(
        client,
        () => space.getState(PangeaEventTypes.courseChatList) != null,
      );
      await space.toggleRequireAnalyticsAccess();

      final state = await ContractHarness.serverState(client, spaceId);
      expect(state[PangeaEventTypes.teacherMode]?[''], teacherMode.toJson());
      expect(state[PangeaEventTypes.capacity]?['']?['capacity'], 12);
      expect(
        state[PangeaEventTypes.courseChatList]?[''],
        const CourseChatsSettingsModel(dismissedIntroChat: true).toJson(),
        reason: 'course chat-list settings must persist byte-equal',
      );
      expect(
        state[PangeaEventTypes
            .courseSettings]?['']?['require_analytics_access'],
        true,
        reason: 'the toggle RMW must land server-side',
      );
    });
  });

  group('analytics room state family', () {
    test(
      'settings, room-ids, merge tombstone, and escaped lemma keys',
      () async {
        // Fresh persona so getMyAnalyticsRoom creates its room.
        final learner = await ContractHarness.loggedIn(
          'contract-p2-lemma-${DateTime.now().millisecondsSinceEpoch}',
        );
        addTearDown(() => ContractHarness.dispose(learner));
        final room = (await learner.getMyAnalyticsRoom(
          LanguageModel(langCode: 'es', displayName: 'Spanish'),
        ))!;
        ContractHarness.trackRoom(learner, room.id);

        final blocked = ConstructIdentifier(
          lemma: 'correr',
          type: ConstructTypeEnum.vocab,
          category: 'verbs',
        );
        await room.setAnalyticsSettings(
          AnalyticsSettingsModel(blockedConstructs: {blocked}),
        );
        await room.addActivityRoomIds({'!p2-activity-room:example.test'});

        // The escaped-construct-id state key: raw construct ids contain
        // characters illegal in a state key, so the write must use the
        // escaped form, and the call returns once that write has synced back.
        final lemmaId = ConstructIdentifier(
          lemma: 'hablar',
          type: ConstructTypeEnum.vocab,
          category: 'verbs',
        );
        await room.setUserSetLemmaInfo(
          lemmaId,
          UserSetLemmaInfo(meaning: 'to speak', emojis: ['🗣️']),
        );

        await room.markAnalyticsRoomMerged();

        final state = await ContractHarness.serverState(learner, room.id);
        expect(
          state[PangeaEventTypes.analyticsSettings]?[''],
          AnalyticsSettingsModel(blockedConstructs: {blocked}).toJson(),
        );
        expect(
          (state[PangeaEventTypes.activityRoomIds]?['']?['room_ids'] as List?),
          contains('!p2-activity-room:example.test'),
        );
        expect(
          state[PangeaEventTypes.analyticsStatus]?['']?['status'],
          'merged',
          reason: 'the merge tombstone gates isCanonical',
        );
        final lemmaEvent =
            state[PangeaEventTypes.userSetLemmaInfo]?[lemmaId.escapedString];
        expect(
          lemmaEvent,
          UserSetLemmaInfo(meaning: 'to speak', emojis: ['🗣️']).toJson(),
          reason:
              'the write must land under the ESCAPED construct-id state key',
        );
      },
    );

    test(
      'pangea.course_progress: one record per course, dates intact',
      () async {
        final learner = await ContractHarness.loggedIn(
          'contract-p2-progress-${DateTime.now().millisecondsSinceEpoch}',
        );
        addTearDown(() => ContractHarness.dispose(learner));
        final room = (await learner.getMyAnalyticsRoom(
          LanguageModel(langCode: 'es', displayName: 'Spanish'),
        ))!;
        ContractHarness.trackRoom(learner, room.id);

        const courseA = '!p2-course-a:example.test';
        const courseB = '!p2-course-b:example.test';
        final seenAt = DateTime.utc(2026, 10, 20, 15, 41, 2);
        final replayedAt = DateTime.utc(2026, 9, 3, 9);
        final record = CourseProgressEvent(
          computedAt: DateTime.utc(2026, 10, 26, 14, 3, 11),
          appVersion: '5.0.14+1',
          xpToComplete: 1000,
          canDos: {
            'lo-seen': CanDoProgress(
              xp: 1240,
              breakdown: const MissionXpBreakdown(
                chat: 610,
                speaking: 120,
                goals: 300,
                practice: 210,
              ),
              completed: true,
              firstCompletedAt: seenAt,
            ),
            'lo-replayed': CanDoProgress(
              xp: 1100,
              breakdown: const MissionXpBreakdown(chat: 1100),
              completed: true,
              firstCompletedAt: replayedAt,
              completedBeforeTracking: true,
            ),
            'lo-open': const CanDoProgress(
              xp: 300,
              breakdown: MissionXpBreakdown(practice: 300),
              completed: false,
            ),
          },
        );
        await room.setCourseProgress(courseA, record);
        await room.setCourseProgress(
          courseB,
          CourseProgressEvent(
            computedAt: DateTime.utc(2026, 10, 26, 14, 3, 11),
            appVersion: '5.0.14+1',
            xpToComplete: 500,
            canDos: const {},
          ),
        );

        final state = await ContractHarness.serverState(learner, room.id);
        final records = state[PangeaEventTypes.courseProgress] ?? const {};
        expect(
          records.keys,
          unorderedEquals([courseA, courseB]),
          reason: 'one record per course, keyed by its room id',
        );
        final read = CourseProgressEvent.fromJson(records[courseA]!)!;
        expect(read.changedSince(record), isFalse);
        expect(read.canDos['lo-seen']!.firstCompletedAt, seenAt);
        expect(read.canDos['lo-replayed']!.firstCompletedAt, replayedAt);
        expect(read.canDos['lo-replayed']!.completedBeforeTracking, isTrue);
        expect(read.canDos['lo-open']!.firstCompletedAt, isNull);
        expect(read.canDos['lo-open']!.completedBeforeTracking, isFalse);

        // The writer's own read, with the room loaded in full first: the
        // records aren't loaded with the room at startup.
        await room.postLoad();
        if (room.courseProgress(courseA) == null) {
          await learner.onSync.stream
              .firstWhere((_) => room.courseProgress(courseA) != null)
              .timeout(const Duration(seconds: 30));
        }
        expect(room.courseProgress(courseA)!.changedSince(record), isFalse);
      },
    );

    test('pangea.construct batches chunk and are server-filterable', () async {
      final learner = await ContractHarness.loggedIn(
        'contract-p2-constructs-${DateTime.now().millisecondsSinceEpoch}',
      );
      addTearDown(() => ContractHarness.dispose(learner));
      final room = (await learner.getMyAnalyticsRoom(
        LanguageModel(langCode: 'es', displayName: 'Spanish'),
      ))!;
      ContractHarness.trackRoom(learner, room.id);

      // Enough uses to exceed the maxPDUSize-10000 packing threshold and
      // force MULTIPLE pangea.construct events — the size-cap contract. They
      // go as batches, as local uses do, and each event must carry whole
      // batches so its acceptance settles them (#9511).
      const batchSize = 50;
      final uses = List.generate(
        1200,
        (i) => OneConstructUse(
          useType: ConstructUseTypeEnum.wa,
          lemma: 'lemma-$i-${'x' * 30}',
          constructType: ConstructTypeEnum.vocab,
          metadata: ConstructUseMetaData(
            roomId: room.id,
            eventId: '\$p2-fake-event-$i',
            timeStamp: DateTime.now(),
          ),
          category: 'verbs',
          form: 'form-$i',
          xp: 1,
        ),
      );
      final batches = [
        for (var i = 0; i < uses.length; i += batchSize)
          uses.sublist(i, i + batchSize),
      ];
      // The flush clears its batches only once the server's copy syncs back,
      // so the copy has to be recognisable on the real sync loop.
      final arrivals = ServerEventArrivals(room);
      addTearDown(arrivals.cancel);
      final upload = await room.sendConstructsEvent(batches);
      expect(upload.allAccepted, isTrue);
      expect(
        await arrivals.waitFor(
          upload.acceptedEventIds.last,
          const Duration(seconds: 30),
        ),
        isTrue,
        reason: "the last event's server copy reaches the device by sync",
      );

      // SERVER read-back with the same type/sender filter the analytics sync
      // uses: only the server can show what it stored.
      final resp = await learner.getRoomEvents(
        room.id,
        Direction.b,
        limit: 50,
        filter: jsonEncode({
          'types': [PangeaEventTypes.construct],
          'senders': [learner.userID],
        }),
      );
      final serverEvents = resp.chunk
          .where((e) => e.type == PangeaEventTypes.construct)
          .toList();
      expect(
        serverEvents.length,
        greaterThan(1),
        reason:
            'a batch this large must be chunked into multiple '
            'pangea.construct events (size cap)',
      );
      expect(
        serverEvents.map((e) => e.eventId).toSet(),
        upload.acceptedEventIds.toSet(),
        reason: 'the upload reports exactly the events the server stored',
      );
      for (final event in serverEvents) {
        expect(
          (event.content['uses'] as List).length % batchSize,
          0,
          reason: 'an event carries whole batches',
        );
      }
      // An upload the app never finished is recognised by comparing the
      // pending uses with these, so they must come back exactly as sent.
      expect(
        (await room.getServerConstructUses(
          since: DateTime(2026),
        )).values.expand((uses) => uses),
        unorderedEquals(uses.map((use) => use.toJson())),
      );
      final totalUses = serverEvents.fold<int>(
        0,
        (sum, e) => sum + ((e.content['uses'] as List?)?.length ?? 0),
      );
      expect(totalUses, uses.length, reason: 'no uses lost to chunking');
    });
  });

  group('custom timeline events', () {
    // One shared plain group chat: these are message-send contracts, not
    // room-creation ones, and launchActivitySession costs a CMS resolution
    // per call. ALL reads go through ContractHarness.serverEvent — the SDK's
    // getEventById serves the client's own authored bytes back from the
    // local database, which can never detect server-side normalization.
    Room? timelineRoomCache;
    Future<Room> timelineRoom() async {
      if (timelineRoomCache != null) return timelineRoomCache!;
      final roomId = await client.createPangeaGroupChat('P2 timeline');
      ContractHarness.trackRoom(client, roomId);
      await ContractHarness.waitUntil(
        client,
        () => client.getRoomById(roomId) != null,
      );
      return timelineRoomCache = client.getRoomById(roomId)!;
    }

    test(
      'sendPangeaEvent: non-spec rel_type accepted and retrievable',
      () async {
        final room = await timelineRoom();
        final parentId = await room.sendTextEvent('parent message');
        expect(parentId, isNotNull);

        final eventId = await room.sendPangeaEvent(
          content: {'lang_code': 'es', 'text': 'hola'},
          parentEventId: parentId!,
          type: PangeaEventTypes.representation,
        );
        expect(eventId, isNotNull);

        final event = await ContractHarness.serverEvent(
          client,
          room.id,
          eventId!.eventId,
        );
        expect(event.type, PangeaEventTypes.representation);
        expect(
          event.content['m.relates_to'],
          {'rel_type': PangeaEventTypes.representation, 'event_id': parentId},
          reason:
              'the NON-SPEC rel_type (a pangea event type, not m.reference) '
              'must survive — the shape most exposed if Synapse ever '
              'validates relation types',
        );
        expect(event.content[PangeaEventTypes.representation], {
          'lang_code': 'es',
          'text': 'hola',
        });
      },
    );

    test('pangeaSendTextEvent sidecar keys round-trip', () async {
      final room = await timelineRoom();

      final eventId = await room.pangeaSendTextEvent(
        'hola mundo',
        messageTag: contractMessageTag,
      );
      expect(eventId, isNotNull);

      final event = await ContractHarness.serverEvent(
        client,
        room.id,
        eventId!,
      );
      expect(event.content['body'], 'hola mundo');
      expect(
        event.content[MessageConstants.messageTags],
        contractMessageTag,
        reason: 'the Pangea sidecar keys must ride the m.room.message',
      );
    });

    test('a large guard-permitted message body is accepted', () async {
      final room = await timelineRoom();
      // The 60_000-byte guard measures the encoded event WITH the markdown
      // formatted_body (it runs markdown unconditionally in its size probe),
      // so the effective body budget is roughly half the cap. Pin that a
      // body the guard permits is stored intact by the server.
      final body = 'palabra ' * 3000; // ~24KB body, ~49KB probed event
      final eventId = await room.pangeaSendTextEvent(body);
      expect(eventId, isNotNull);
      final event = await ContractHarness.serverEvent(
        client,
        room.id,
        eventId!,
      );
      expect((event.content['body'] as String?)?.length, body.length);
    });

    test('TTS audio: the production payload survives upload+send', () async {
      final room = await timelineRoom();
      // The exact extraContent pangea_message_event builds: the full
      // PangeaAudioEventData (tokens included), the msc1767/msc3245 blocks,
      // and the non-spec rel_type on a FILE event.
      final audioData = PangeaAudioEventData(
        text: 'hola',
        langCode: 'es',
        tokens: [
          TTSToken(
            startMS: 0,
            endMS: 850,
            text: PangeaTokenText(offset: 0, content: 'hola', length: 4),
          ),
        ],
      );
      final parentId = await room.sendTextEvent('read this aloud');

      final eventId = await room.sendFileEvent(
        MatrixFile(
          bytes: Uint8List.fromList(utf8.encode('p2-fake-audio-bytes')),
          name: 'p2-contract.ogg',
          mimeType: 'audio/ogg',
        ),
        extraContent: {
          'info': {MessageConstants.duration: 850},
          'org.matrix.msc3245.voice': {},
          'org.matrix.msc1767.audio': {
            MessageConstants.duration: 850,
            'waveform': [0, 12, 48, 12, 0],
          },
          MessageConstants.transcription: audioData.toJson(),
          'm.relates_to': {
            'rel_type': PangeaEventTypes.textToSpeech,
            'event_id': parentId,
          },
        },
      );
      expect(eventId, isNotNull);
      final event = await ContractHarness.serverEvent(
        client,
        room.id,
        eventId!,
      );
      expect(
        event.content[MessageConstants.transcription],
        audioData.toJson(),
        reason:
            'the full transcription payload (tokens included — what the TTS '
            'push rule and read-aloud key off) must survive the media send',
      );
      expect(event.content['m.relates_to'], {
        'rel_type': PangeaEventTypes.textToSpeech,
        'event_id': parentId,
      }, reason: 'the non-spec rel_type on a FILE event must survive');
      expect((event.content['org.matrix.msc1767.audio'] as Map?)?['waveform'], [
        0,
        12,
        48,
        12,
        0,
      ]);
    });
  });
}

/// A recognizable literal for the messageTag sidecar assertion.
const contractMessageTag = 'p2-contract-tag';
