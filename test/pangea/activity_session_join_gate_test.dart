import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/room_summaries/activity_sessions_status_model.dart';
import 'package:fluffychat/features/room_summaries/activity_summary_status_enum.dart';
import 'package:fluffychat/features/room_summaries/room_summaries_model.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// The single gate that decides whether a discovered session is "joinable".
///
/// Both surfaces read the *same* predicate so a pin the map shows joinable is
/// one the start page will actually offer a Join for (never a green pin that
/// dead-ends at "Start"): the world map's coursemate discovery skips
/// `isStarted` sessions, and the start page's open-session list keeps only
/// `isActivityOpenToJoin` (= `!isStarted`, given members + an activity id). See
/// world-map.instructions.md ("Open sessions").
///
/// Thin v3 refs resolve their plan through hydration (#7645), injected here
/// via [RoomSummaryResponse.referencePlanResolver]; only while hydration is
/// pending are seats unknown and the gate permissive.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const bot = '@bot:test.pangea.chat';
  const ana = '@ana:pangea.chat';

  setUpAll(() async {
    // isFinished → BotName.byEnvironment → Environment.botName touches the
    // GetStorage('env_override') box, which needs path_provider. Stub the
    // channel to a temp dir so the box initializes silently (its read returns
    // null and botName falls back to dotenv) — same pattern as
    // analytics_events_repo_test.dart.
    final tempDir = await Directory.systemTemp.createTemp('join_gate_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
  });

  setUp(() {
    // isFinished filters bot roles by BotName.byEnvironment (dotenv-backed).
    dotenv.testLoad(mergeWith: {'BOT_NAME': bot});
    // Hydration pending unless a test injects a resolved plan.
    RoomSummaryResponse.referencePlanResolver = (_) => null;
  });

  tearDown(() {
    RoomSummaryResponse.referencePlanResolver =
        RoomSummaryResponse.defaultReferencePlanResolver;
  });

  ActivityPlanModel plan(int roleCount) => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: 'jobs',
      mode: 'Roleplay',
      objective: 'introduce yourself',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a1,
      languageOfInstructions: 'en',
      targetLanguage: 'de',
      numberOfParticipants: roleCount,
    ),
    title: 'Retratos en El Morro',
    learningObjective: 'lo',
    instructions: 'i',
    vocab: const [],
    activityId: 'act-1',
    roles: {
      for (var i = 0; i < roleCount; i++)
        'role_$i': ActivityRole(
          id: 'role_$i',
          name: 'Role $i',
          goal: null,
          goals: const [],
        ),
    },
  );

  ActivityRolesModel fullRoles() => ActivityRolesModel({
    'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
    'role_1': ActivityRoleModel(id: 'role_1', userId: bot),
  });

  group('RoomSummaryResponse — the joinable / open-to-join gate', () {
    test('a full session (every role held by a joined member, bot included) '
        'is started and NOT open to join — the #7645 case', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join', bot: 'join'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: fullRoles(),
      );

      expect(summary.isStarted, isTrue);
      expect(summary.isActivityOpenToJoin, isFalse);
    });

    test('a full thin-ref session closes once its referenced plan hydrates — '
        'the v3 shape of the #7645 repro', () {
      RoomSummaryResponse.referencePlanResolver = (id) =>
          id == 'act-1' ? plan(2) : null;

      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join', bot: 'join'},
        activityId: 'act-1',
        activityPlan: null,
        activityRoles: fullRoles(),
      );

      expect(summary.isStarted, isTrue);
      expect(summary.isActivityOpenToJoin, isFalse);
    });

    test('a session with a genuinely free seat stays open to join', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: ActivityRolesModel({
          'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
        }),
      );

      expect(summary.isStarted, isFalse);
      expect(summary.isActivityOpenToJoin, isTrue);
    });

    test('a session the server marks closed to new members is not open to '
        'join and is offered in no list, free seat or not (#10330)', () {
      final json = {
        'pangea.activity_plan': {
          'default': {
            'content': {'activity_id': 'act-1'},
          },
        },
        'membership_summary': {ana: 'join'},
      };
      final open = RoomSummaryResponse.fromJson(json, l1Code: 'en');
      final closed = RoomSummaryResponse.fromJson({
        ...json,
        'closed_to_new_members': true,
      }, l1Code: 'en');

      expect(open.closedToNewMembers, isFalse);
      expect(open.isActivityOpenToJoin, isTrue);
      expect(closed.closedToNewMembers, isTrue);
      expect(closed.isActivityOpenToJoin, isFalse);
      expect(
        ActivitySessionsStatusModel({
          'open': open,
          'closed': closed,
        }).getSessionsByStatus(ActivitySummaryStatus.notStarted).keys,
        ['open'],
      );
    });

    test('a discussion\'s room is never open to join, known from its seats '
        'before its plan hydrates', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join', bot: 'join'},
        activityId: 'act-1',
        activityPlan: null,
        activityRoles: ActivityRolesModel({
          // Synapse keys a discussion seat by student.
          'participant:$ana': ActivityRoleModel(id: 'participant', userId: ana),
        }),
      );

      expect(summary.isDiscussionRoom, isTrue);
      expect(summary.isActivityOpenToJoin, isFalse);
    });

    test('a thin-ref session whose plan has not hydrated stays open: seats '
        'unknown → permissive, so the seat check never hides a possibly-'
        'joinable v3 session before its plan lands', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join'},
        activityId: 'act-1',
        activityPlan: null,
        activityRoles: null,
      );

      expect(summary.isStarted, isFalse);
      expect(summary.isActivityOpenToJoin, isTrue);
    });

    test(
      'a session with no members is not open to join (joining would error)',
      () {
        final summary = RoomSummaryResponse(
          membershipSummary: {},
          activityId: 'act-1',
        );

        expect(summary.isActivityOpenToJoin, isFalse);
      },
    );

    test('a room without an activity id is not an open activity session', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join'},
        activityId: null,
      );

      expect(summary.isActivityOpenToJoin, isFalse);
    });

    test('an abandoned session (its only member left while waiting) is NOT '
        'open to join — the #8150 case: the preview keeps the leaver in the '
        'membership summary as "leave", and with no joined member left to '
        'authorize the knock_restricted join, joining errors', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'leave'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: ActivityRolesModel({
          'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
        }),
      );

      expect(summary.hasPresentNonBotMember, isFalse);
      expect(summary.isFinished, isFalse);
      expect(summary.isStarted, isFalse);
      expect(summary.isActivityOpenToJoin, isFalse);
    });

    test('a session where only the bot remains joined is not open to join — '
        'presence means a non-bot member, matching the map\'s gate', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'leave', bot: 'join'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: fullRoles(),
      );

      expect(summary.hasPresentNonBotMember, isFalse);
      expect(summary.isActivityOpenToJoin, isFalse);
    });
  });

  group('ActivitySessionsStatusModel — status bucketing', () {
    test('an abandoned session lands in NO bucket — not offered as an open '
        'session on the start page (#8150)', () {
      final abandoned = RoomSummaryResponse(
        membershipSummary: {ana: 'leave'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: ActivityRolesModel({
          'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
        }),
      );

      final model = ActivitySessionsStatusModel({'!room:server': abandoned});

      for (final status in ActivitySummaryStatus.values) {
        expect(model.getSessionsByStatus(status), isEmpty);
      }
    });

    test('a waiting session with its host still present buckets as '
        'notStarted', () {
      final waiting = RoomSummaryResponse(
        membershipSummary: {ana: 'join'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: ActivityRolesModel({
          'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
        }),
      );

      final model = ActivitySessionsStatusModel({'!room:server': waiting});

      expect(
        model.getSessionsByStatus(ActivitySummaryStatus.notStarted),
        hasLength(1),
      );
    });
  });

  group('ActivitySessionSummariesModel.withPreviews — the start page\'s live '
      'join list (#9134)', () {
    RoomSummaryResponse waiting() => RoomSummaryResponse(
      membershipSummary: {ana: 'join'},
      activityId: 'act-1',
      activityPlan: plan(2),
      activityRoles: ActivityRolesModel({
        'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
      }),
    );

    RoomSummaryResponse filled() => RoomSummaryResponse(
      membershipSummary: {ana: 'join', bot: 'join'},
      activityId: 'act-1',
      activityPlan: plan(2),
      activityRoles: fullRoles(),
    );

    test('a fresher read showing the bot took the last seat stops offering '
        'the session', () {
      final model = ActivitySessionSummariesModel({
        '!session:x': waiting(),
      }, activityId: 'act-1');
      expect(model.openSessions, {'!session:x'});

      final updated = model.withPreviews({'!session:x': filled()});

      expect(updated.openSessions, isEmpty);
    });

    test('a session the fresher read leaves out keeps its last read — '
        'discovery never carries the rooms the learner has joined', () {
      final model = ActivitySessionSummariesModel({
        '!left-out:x': waiting(),
        '!session:x': waiting(),
      }, activityId: 'act-1');

      final updated = model.withPreviews({'!session:x': filled()});

      expect(updated.getRoomSummary('!left-out:x'), isNotNull);
      expect(updated.openSessions, {'!left-out:x'});
    });
  });

  group('RoomSummaryResponse.openRoleIds — the seats a joiner can take', () {
    test("the plan's roles minus those held by joined members", () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join'},
        activityId: 'act-1',
        activityPlan: plan(3),
        activityRoles: ActivityRolesModel({
          'role_1': ActivityRoleModel(id: 'role_1', userId: ana),
        }),
      );

      expect(summary.openRoleIds, ['role_0', 'role_2']);
    });

    test('a role held by someone who left counts as open', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join', bot: 'leave'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: fullRoles(),
      );

      expect(summary.openRoleIds, ['role_1']);
    });

    test('a full session has no open roles', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join', bot: 'join'},
        activityId: 'act-1',
        activityPlan: plan(2),
        activityRoles: fullRoles(),
      );

      expect(summary.openRoleIds, isEmpty);
    });

    test('a thin ref reads its roles from the hydrated plan', () {
      RoomSummaryResponse.referencePlanResolver = (id) =>
          id == 'act-1' ? plan(2) : null;
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join'},
        activityId: 'act-1',
        activityRoles: ActivityRolesModel({
          'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
        }),
      );

      expect(summary.openRoleIds, ['role_1']);
    });

    test('empty while the plan has not resolved', () {
      final summary = RoomSummaryResponse(
        membershipSummary: {ana: 'join'},
        activityId: 'act-1',
      );

      expect(summary.openRoleIds, isEmpty);
    });
  });

  group('liveSessionsMissingFrom — a session the live map read dropped', () {
    const ben = '@ben:pangea.chat';

    RoomSummaryResponse session({
      Map<String, String> members = const {ana: 'join'},
      DateTime? finishedAt,
    }) => RoomSummaryResponse(
      membershipSummary: members,
      activityId: 'act-1',
      activityPlan: plan(2),
      activityRoles: ActivityRolesModel({
        'role_0': ActivityRoleModel(
          id: 'role_0',
          userId: ana,
          finishedAt: finishedAt,
        ),
      }),
    );

    test('a live session the read no longer carries is missing', () {
      final model = ActivitySessionSummariesModel({
        '!open': session(),
      }, activityId: 'act-1');
      expect(model.liveSessionsMissingFrom({}), {'!open'});
    });

    test('a session the read still carries is not missing', () {
      final model = ActivitySessionSummariesModel({
        '!open': session(),
      }, activityId: 'act-1');
      expect(model.liveSessionsMissingFrom({'!open': session()}), isEmpty);
    });

    test('finished and abandoned sessions are expected to be left out', () {
      final model = ActivitySessionSummariesModel({
        '!done': session(finishedAt: DateTime(2026, 12, 1)),
        '!empty': session(members: const {ana: 'leave'}),
        '!bot-only': session(members: const {bot: 'join'}),
      }, activityId: 'act-1');
      expect(model.liveSessionsMissingFrom({}), isEmpty);
    });

    test('kept rooms (joined, invited, linked) are never missing', () {
      final model = ActivitySessionSummariesModel({
        '!mine': session(members: const {ben: 'join', ana: 'join'}),
        '!open': session(),
      }, activityId: 'act-1');
      expect(model.liveSessionsMissingFrom({}, keep: (id) => id == '!mine'), {
        '!open',
      });
    });

    test("another activity's sessions are not this page's", () {
      final other = RoomSummaryResponse(
        membershipSummary: const {ana: 'join'},
        activityId: 'act-2',
        activityPlan: plan(2),
        activityRoles: ActivityRolesModel({
          'role_0': ActivityRoleModel(id: 'role_0', userId: ana),
        }),
      );
      final model = ActivitySessionSummariesModel({
        '!other': other,
      }, activityId: 'act-1');
      expect(model.liveSessionsMissingFrom({}), isEmpty);
    });
  });
}
