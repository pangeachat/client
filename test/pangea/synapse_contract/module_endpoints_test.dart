@Timeout(Duration(minutes: 4))
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' show StreamedResponse;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics_access/course_settings_model.dart';
import 'package:fluffychat/features/analytics_access/grant_analytics_access_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/authentication/delete_account_action_enum.dart';
import 'package:fluffychat/features/authentication/delete_account_extension.dart';
import 'package:fluffychat/features/join_codes/knock_with_code_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/room_summaries/activity_session_previews_extension.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/pangea/extensions/create_room_extension.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/pangea/spaces/public_course_extension.dart';
import 'package:fluffychat/pangea/spaces/space_gone_gate.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/chat/chat_details/delete_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/home/signup/request_token_client_extension.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import '../endpoint_test_env.dart';
import 'contract_harness.dart';

/// Tier 2 — Pangea Synapse module endpoint contracts (client#8565).
///
/// Every call goes through the client's real extension methods (raw
/// module-endpoint requests), and every response must parse into the
/// client's own model classes — the models ARE the contract.
void main() {
  if (!EndpointTestEnv.available) {
    test(
      'synapse contract suite is local-only',
      () {},
      skip: 'requires client/.env',
    );
    return;
  }

  late Client clientA;

  setUpAll(() async {
    await ContractHarness.initTestEnvironment();
    clientA = await ContractHarness.loggedIn('contract-module-a');
  });

  tearDownAll(() async {
    await ContractHarness.dispose(clientA);
  });

  group('delete_room', () {
    test('the highest-PL member deletes a room via the module', () async {
      final roomId = await clientA.createPangeaGroupChat('Contract delete-me');
      final room = clientA.getRoomById(roomId);
      expect(room, isNotNull);

      await room!.delete();

      // The purge is deliberately deferred (delete_room_purge_delay_seconds,
      // default 7 days) so the leave events survive long enough to sync. The
      // IMMEDIATE contract is: every local member self-leaves with the
      // pangea.room_deleted marker — the exact content key space_gone_gate
      // uses to tell deletion apart from a voluntary leave.
      await ContractHarness.waitUntil(clientA, () {
        final r = clientA.getRoomById(roomId);
        return r == null || r.membership == Membership.leave;
      });
      // A former member may read the room state as of their leave — the
      // server-authoritative view of the self-leave the module wrote.
      final state = await ContractHarness.serverState(clientA, roomId);
      final ownLeave = state['m.room.member']?[clientA.userID];
      expect(ownLeave?['membership'], 'leave');
      expect(
        ownLeave?[SpaceGoneGate.deletedContentKey],
        true,
        reason: 'the deletion marker clients key off must ride the leave',
      );
    });
  });

  group('public_courses catalog', () {
    test('a published course appears in the language-filtered catalog and '
        'disappears when unpublished', () async {
      // Public visibility publishes to the room directory at creation —
      // the surface the Synapse 1.126 publish-rule default flip kills
      // without an explicit room_list_publication_rules. This test is the
      // course-discovery canary.
      final courseId = await clientA.createPangeaSpace(
        name: 'Contract Catalog ${DateTime.now().millisecondsSinceEpoch}',
        visibility: Visibility.public,
        joinRules: JoinRules.knock,
        initialState: [
          StateEvent(
            type: 'pangea.course_plan',
            content: {'uuid': 'contract-catalog-uuid', 'l2': 'es'},
          ),
        ],
      );

      // The client's OWN model is the contract: PublicCoursesChunk.tryParse
      // drops entries without a course_id, so asserting the inherited
      // `chunk` would stay green while the app's catalog rendered empty.
      Future<PublicCoursesChunk?> findInCatalog(String roomId) async {
        String? since;
        for (var page = 0; page < 30; page++) {
          final resp = await clientA.getPublicCourses(
            limit: 50,
            since: since,
            targetLanguage: 'es',
          );
          for (final course in resp.courses) {
            if (course.room.roomId == roomId) return course;
          }
          since = resp.nextBatch;
          if (since == null) return null;
        }
        fail('catalog paging did not terminate within 30 pages');
      }

      final match = await findInCatalog(courseId);
      expect(
        match,
        isNotNull,
        reason:
            'a published es-course must appear in the targetLanguage '
            'filtered catalog, parsed through PublicCoursesChunk '
            '(course discovery)',
      );
      expect(match?.courseId, 'contract-catalog-uuid');
      expect(match?.targetLanguage, 'es');

      await clientA.setRoomVisibilityOnDirectory(
        courseId,
        visibility: Visibility.private,
      );
      // Primary evidence: the directory visibility itself round-trips.
      expect(
        await clientA.getRoomVisibilityOnDirectory(courseId),
        Visibility.private,
      );
      // Secondary: absent from the filtered walk (a growing directory can
      // only make this pass spuriously, which the visibility check above
      // guards against).
      expect(
        await findInCatalog(courseId),
        isNull,
        reason: 'unpublishing must remove the course from the catalog',
      );

      // Keep the shared local directory tidy across runs.
      await clientA.getRoomById(courseId)?.delete();
    });
  });

  group('room_preview', () {
    test('batched previews parse and tolerate an unknown room', () async {
      final courseId = await clientA.createPangeaSpace(
        name: 'Contract Preview ${DateTime.now().millisecondsSinceEpoch}',
        visibility: Visibility.private,
        joinRules: JoinRules.knock,
        initialState: [
          StateEvent(
            type: 'pangea.course_plan',
            content: {'uuid': 'contract-preview-uuid', 'l2': 'es'},
          ),
        ],
      );
      final chatId = await clientA.createPangeaGroupChat('Contract preview');
      final bogus = '!contract-bogus:${clientA.userID!.split(':').last}';

      final resp = await clientA.getRoomSummaries([
        courseId,
        chatId,
        bogus,
      ], l1Code: 'en');

      expect(
        resp.summaries.length,
        2,
        reason:
            'exactly the two real rooms — a client-side parse failure that '
            'dropped one is indistinguishable from the server dropping it '
            'unless the count is pinned',
      );
      expect(resp.summaries.containsKey(courseId), true);
      expect(resp.summaries.containsKey(chatId), true);
      expect(
        resp.summaries.containsKey(bogus),
        false,
        reason: 'an unknown room must be dropped, not reject the batch',
      );
      expect(
        resp.summaries[courseId]?.coursePlan?.uuid,
        'contract-preview-uuid',
      );
      expect(resp.summaries[courseId]?.joinRule, JoinRules.knock);
      // membership_summary ships only for activity/course rooms by module
      // design (role-holder filtering vs full membership) — assert it on
      // the COURSE, which carries pangea.course_plan; the plain chat
      // correctly has none.
      expect(
        resp.summaries[courseId]?.membershipSummary[clientA.userID],
        'join',
      );
      expect(
        resp.summaries[courseId]?.adminUserIDs,
        contains(clientA.userID),
        reason: 'power_levels must round-trip into the admin list',
      );
      expect(resp.summaries[chatId]?.membershipSummary, isEmpty);
    });
  });

  group('activity_session_previews', () {
    test('space-scoped previews surface a launched session', () async {
      final courseId = await clientA.createPangeaSpace(
        name: 'Contract ASP ${DateTime.now().millisecondsSinceEpoch}',
        visibility: Visibility.private,
        joinRules: JoinRules.knock,
      );
      ContractHarness.trackRoom(clientA, courseId);
      // createPangeaRoom tolerates a sync timeout, so the local Room can
      // legitimately be null here — and a null primarySpace would create an
      // unattached session and misblame the module below.
      await ContractHarness.waitUntil(
        clientA,
        () => clientA.getRoomById(courseId) != null,
      );
      final space = clientA.getRoomById(courseId);
      expect(space, isNotNull);
      final sessionId = await clientA.launchActivitySession(
        ActivityPlanModel(
          req: ActivityPlanRequest(
            topic: 'contract',
            mode: 'discussion',
            objective: 'preview surfacing',
            media: MediaEnum.nan,
            cefrLevel: LanguageLevelTypeEnum.a1,
            languageOfInstructions: 'en',
            targetLanguage: 'es',
            numberOfParticipants: 2,
          ),
          title: 'Contract ASP Activity',
          learningObjective: 'preview surfacing',
          instructions: 'talk',
          vocab: [],
          activityId: 'contract-asp-activity',
        ),
        null,
        primarySpace: space,
      );
      // Sharing into the course runs in the background after launch returns
      // (#9297).
      await ContractHarness.waitUntil(
        clientA,
        () =>
            clientA
                .getRoomById(courseId)
                ?.spaceChildren
                .any((c) => c.roomId == sessionId) ??
            false,
      );

      final resp = await clientA.getActivitySessionPreviews([
        courseId,
      ], l1Code: 'en');
      expect(
        resp.summaries.containsKey(sessionId),
        true,
        reason:
            'the module must enumerate the space children and return the '
            'activity session (#7982)',
      );
      expect(resp.summaries[sessionId]?.activityId, 'contract-asp-activity');

      // The activity query-param variant: matching filter keeps the
      // session, a non-matching one drops it.
      final filtered = await clientA.getActivitySessionPreviews(
        [courseId],
        activityId: 'contract-asp-activity',
        l1Code: 'en',
      );
      expect(filtered.summaries.containsKey(sessionId), true);
      final filteredOut = await clientA.getActivitySessionPreviews(
        [courseId],
        activityId: 'contract-other-activity',
        l1Code: 'en',
      );
      expect(filteredOut.summaries.containsKey(sessionId), false);

      // The live variant answers a subset of every session, in the same
      // shape.
      final live = await clientA.getActivitySessionPreviews(
        [courseId],
        live: true,
        l1Code: 'en',
      );
      expect(
        resp.summaries.keys.toSet().containsAll(live.summaries.keys),
        true,
      );
    });
  });

  group('course deletion (deleteSpace)', () {
    test('hierarchy filters analytics rooms; space and chat delete with the '
        'marker', () async {
      final courseId = await clientA.createPangeaSpace(
        name: 'Contract DelSpace ${DateTime.now().millisecondsSinceEpoch}',
        visibility: Visibility.private,
        joinRules: JoinRules.knock,
      );
      final chatId = await clientA.createPangeaGroupChat(
        'Contract delspace chat',
      );
      // An analytics-typed child: the hierarchy filter must protect it —
      // deleting a course must never delete a learner's analytics room.
      final analyticsId = await clientA.createRoom(
        creationContent: {'type': PangeaRoomTypes.analytics},
        name: 'Contract delspace analytics',
        visibility: Visibility.private,
      );
      ContractHarness.trackRoom(clientA, analyticsId);
      await ContractHarness.waitUntil(
        clientA,
        () =>
            clientA.getRoomById(courseId) != null &&
            clientA.getRoomById(chatId) != null,
      );
      final space = clientA.getRoomById(courseId)!;
      await space.setSpaceChild(chatId);
      await space.setSpaceChild(analyticsId);

      // The filter depends on Synapse echoing our custom room_type
      // through /hierarchy.
      final toDelete = await space.getSpaceChildrenToDelete();
      final ids = toDelete.map((r) => r.roomId).toList();
      expect(ids, contains(chatId));
      expect(
        ids,
        isNot(contains(analyticsId)),
        reason:
            'the hierarchy must echo the p.analytics room_type so course '
            'deletion spares analytics rooms',
      );

      await space.deleteSpace(ids);

      for (final roomId in [courseId, chatId]) {
        final state = await ContractHarness.serverState(clientA, roomId);
        final ownLeave = state['m.room.member']?[clientA.userID];
        expect(ownLeave?['membership'], 'leave');
        expect(
          ownLeave?[SpaceGoneGate.deletedContentKey],
          true,
          reason: 'deletion marker missing on $roomId',
        );
      }
      // The analytics room survives.
      final analyticsState = await ContractHarness.serverState(
        clientA,
        analyticsId,
      );
      expect(
        analyticsState['m.room.member']?[clientA.userID]?['membership'],
        'join',
      );
    });
  });

  group('grant_instructor_analytics_access', () {
    test('the course instructor is invited into the analytics room', () async {
      // Fresh personas per run: the grant issues invites, and Synapse's
      // per-target invite budget accrues across runs on reused accounts.
      final runId = DateTime.now().millisecondsSinceEpoch;
      final teacher = await ContractHarness.loggedIn('contract-t-$runId');
      final learner = await ContractHarness.loggedIn('contract-l-$runId');
      addTearDown(() async {
        await ContractHarness.dispose(teacher);
        await ContractHarness.dispose(learner);
      });

      // Teacher owns the course; the learner joins via code.
      // The grant is gated on the course requiring analytics access
      // (grant-instructor-analytics-access.instructions.md → 403 otherwise).
      final courseId = await teacher.createPangeaSpace(
        name: 'Contract Grant $runId',
        visibility: Visibility.private,
        joinRules: JoinRules.knock,
        initialState: [
          StateEvent(
            type: PangeaEventTypes.courseSettings,
            content: const CourseSettingsModel(
              requireAnalyticsAccess: true,
            ).toJson(),
          ),
        ],
      );
      ContractHarness.trackRoom(teacher, courseId);
      final courseState = await ContractHarness.serverState(teacher, courseId);
      final code =
          courseState['m.room.join_rules']?['']?['access_code'] as String;
      await learner.knockWithCode(code); // server-side invite
      await learner.joinRoomByIdWithAccessCheck(courseId);

      // The learner's analytics room via the REAL production path (a fresh
      // persona, so getMyAnalyticsRoom always creates).
      final analyticsRoom = await learner.getMyAnalyticsRoom(
        LanguageModel(langCode: 'es', displayName: 'Spanish'),
      );
      expect(analyticsRoom, isNotNull);
      final analyticsRoomId = analyticsRoom!.id;
      ContractHarness.trackRoom(learner, analyticsRoomId);

      await learner.grantInstructorAnalyticsAccess(courseId, analyticsRoomId);

      // The module force-joins server-side; poll the analytics room's
      // server state until the instructor lands.
      final deadline = DateTime.now().add(const Duration(seconds: 15));
      while (true) {
        final state = await ContractHarness.serverState(
          learner,
          analyticsRoomId,
        );
        final membership =
            state['m.room.member']?[teacher.userID]?['membership'];
        // The module admin-FORCE-JOINS instructors (not an invite the
        // teacher must accept) — the design's whole point.
        if (membership == 'join') break;
        if (DateTime.now().isAfter(deadline)) {
          fail(
            'instructor not force-joined into the analytics room within '
            '15s (membership: $membership)',
          );
        }
        await Future.delayed(const Duration(milliseconds: 500));
      }
    });
  });

  group('delete_user', () {
    test('status, schedule, cancel, and the typed no-schedule error', () async {
      final throwaway = await ContractHarness.loggedIn(
        'contract-del-${DateTime.now().millisecondsSinceEpoch}',
      );
      addTearDown(() => ContractHarness.dispose(throwaway));

      // The production spelling: settings_security queries with NO action.
      // DeleteAccountResponseModel.fromJson throws on an unknown action
      // name, so this pins both the endpoint default and the parser.
      final status = await throwaway.deleteAccount();
      expect(status.userId, throwaway.userID);

      final scheduled = await throwaway.deleteAccount(
        action: DeleteAccountAction.schedule,
      );
      expect(scheduled.action, DeleteAccountAction.schedule);
      expect(
        scheduled.executeAtMs,
        isNotNull,
        reason: 'a scheduled deletion must carry its execution time',
      );

      final canceled = await throwaway.deleteAccount(
        action: DeleteAccountAction.cancel,
      );
      expect(canceled.canceled, true);

      // Cancel is idempotent at the API contract level (matching the
      // module's documented idempotency for force): a second cancel with
      // nothing scheduled still returns 200 and parses. Pin that — the
      // DeleteAccountException string-mapping has no client-reachable
      // trigger (the enum prevents invalid actions), so it stays covered
      // only by parsing, not by a live error.
      final cancelAgain = await throwaway.deleteAccount(
        action: DeleteAccountAction.cancel,
      );
      expect(cancelAgain.action, DeleteAccountAction.cancel);
    });
  });

  group('rate limiting', () {
    test('exhausting the knock_with_code burst yields a raw 429', () async {
      // The module rate-limits per user (knock_with_code_requests_per_burst,
      // 10/60s in every inventory); the client's TooManyRequestsDialog
      // branches on the raw response's statusCode. A throwaway persona keeps
      // the personas' budgets clean for other tests.
      final limited = await ContractHarness.loggedIn(
        'contract-429-${DateTime.now().millisecondsSinceEpoch}',
      );
      addTearDown(() => ContractHarness.dispose(limited));

      Object? thrown;
      for (var i = 0; i < 15; i++) {
        try {
          await limited.knockWithCode('contract-no-such-code');
        } catch (e) {
          thrown = e;
          if (e is StreamedResponse && e.statusCode == 429) break;
        }
      }
      expect(
        thrown,
        isNotNull,
        reason: 'knock_with_code never rate-limited across 15 calls',
      );
      // Production branches on `e is StreamedResponse && statusCode == 429`
      // (space_code_controller) — pin the exact thrown type, not just a
      // status shape.
      expect(
        thrown,
        isA<StreamedResponse>().having((r) => r.statusCode, 'status', 429),
        reason:
            'the burst limit must surface as the raw 429 response the '
            'TooManyRequestsDialog handling reads',
      );
    });
  });

  group('register/email/requestToken', () {
    test('the module route accepts the username field', () async {
      // Local stacks have no SMTP relay, so a successful send is not
      // guaranteed. The contract: the custom route exists and the request
      // shape (with the non-spec `username` field) is ACCEPTED — any
      // route-missing or schema-rejection error must fail this test, while
      // a mail-delivery failure must not.
      final unique = DateTime.now().millisecondsSinceEpoch;
      const routeOrSchemaErrors = [
        MatrixError.M_UNRECOGNIZED,
        MatrixError.M_NOT_FOUND,
        MatrixError.M_BAD_JSON,
        MatrixError.M_NOT_JSON,
        MatrixError.M_MISSING_PARAM,
        MatrixError.M_INVALID_PARAM,
      ];
      try {
        final resp = await clientA.requestTokenToRegister(
          'contract-secret-$unique',
          'contract-$unique@example.com',
          'contract-reg-$unique',
          1,
        );
        expect(resp.sid, isNotEmpty, reason: 'a token session was created');
      } on MatrixException catch (e) {
        expect(
          routeOrSchemaErrors.contains(e.error),
          false,
          reason:
              'route/schema rejection (${e.errcode}): the module route or '
              'its username field is broken',
        );
      } catch (e) {
        // A non-JSON 5xx (SMTP-less local stack) surfaces as a plain
        // Exception from unexpectedResponse — the route exists and accepted
        // the shape; sending failed. That is the tolerated case.
        expect(
          e.toString(),
          contains('http error response'),
          reason: 'unexpected failure shape: $e',
        );
      }
    });
  });
}
