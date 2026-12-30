import 'package:flutter/foundation.dart';

import 'package:collection/collection.dart';
import 'package:http/http.dart' hide Client;
import 'package:matrix/matrix.dart';
import 'package:matrix/matrix_api_lite/generated/api.dart';

import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_session_constants.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/analytics/xp_values.dart';
import 'package:fluffychat/features/bot/utils/bot_name.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/network/undecodable_response_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';

extension RoomSummaryExtension on Api {
  Future<RoomSummariesResponse> getRoomSummaries(
    List<String> roomIds, {
    required String? l1Code,
  }) async {
    final requestUri = Uri(
      path: '/_synapse/client/unstable/org.pangea/room_preview',
      queryParameters: {'rooms': roomIds.join(",")},
    );
    // Sign-out can land before a read the open page or the map starts
    // (CLIENT-FD1).
    final token = bearerToken;
    if (token == null) throw const NotLoggedInException();
    final request = Request('GET', baseUri!.resolveUri(requestUri));
    request.headers['content-type'] = 'application/json';
    request.headers['authorization'] = 'Bearer $token';
    final response = await httpClient.send(request);
    final responseBody = await response.stream.toBytes();
    if (response.statusCode != 200) {
      throw PangeaHttpException.fromStreamedResponse(
        request,
        response,
        responseBody,
      );
    }
    final json = UndecodableResponseException.decodeJson(
      request,
      response,
      responseBody,
    );
    return RoomSummariesResponse.fromJson(json, l1Code: l1Code);
  }
}

extension RoomSummaryRequest on Client {
  Future<Map<String, RoomSummaryResponse>> loadRoomSummaries(
    List<String> roomIds, {
    required String? l1Code,
  }) async {
    final batches = _batchRoomIdRequests(roomIds);
    final responses = await Future.wait(
      batches.map((b) => getRoomSummaries(b, l1Code: l1Code)),
    );
    return {for (final r in responses) ...r.summaries};
  }

  List<List<String>> _batchRoomIdRequests(List<String> roomIds) {
    const int batchSize = 50;
    return [
      for (var i = 0; i < roomIds.length; i += batchSize)
        roomIds.sublist(i, (i + batchSize).clamp(0, roomIds.length)),
    ];
  }
}

extension SessionInviteeExtension on Client {
  /// [summaries] as this learner can act on them: a session closed to new
  /// members is still theirs to join while they hold an invite to it. The
  /// server's mark does not depend on who asks.
  Map<String, RoomSummaryResponse> openToInvitees(
    Map<String, RoomSummaryResponse> summaries,
  ) {
    for (final entry in summaries.entries) {
      if (entry.value.closedToNewMembers &&
          getRoomById(entry.key)?.membership == Membership.invite) {
        entry.value.closedToNewMembers = false;
      }
    }
    return summaries;
  }
}

class RoomSummariesResponse {
  Map<String, RoomSummaryResponse> summaries;

  RoomSummariesResponse({required this.summaries});

  factory RoomSummariesResponse.fromJson(
    Map<String, dynamic> json, {
    required String? l1Code,
  }) {
    final summaries = <String, RoomSummaryResponse>{};
    json["rooms"].forEach((key, value) {
      // Parse each room independently. Room state is open-ended — a shape one
      // client version doesn't expect (a newer event schema, a hand-edited
      // state event) is a normal occurrence, and letting it throw out of here
      // would reject the whole batched request and drop every other room's
      // summary along with it. Skip the room we can't read, keep the rest.
      try {
        if (value.isNotEmpty) {
          summaries[key] = RoomSummaryResponse.fromJson(value, l1Code: l1Code);
        }
      } catch (e, s) {
        ErrorHandler.logError(
          e: e,
          s: s,
          data: {"message": "Failed to parse room summary", "roomId": key},
        );
      }
    });
    return RoomSummariesResponse(summaries: summaries);
  }
}

class RoomSummaryResponse {
  /// The session's activity id — read from the `pangea.activity_plan` ref even
  /// when it is a thin `{activity_id, version_id}` reference. So it survives for
  /// v3 rooms, whose plan body is not embedded and leaves [activityPlan] null;
  /// coursemate-session discovery on the world map keys off it.
  final String? activityId;

  /// How the session is played, read from the `play_level` key the room
  /// preview projects beside the plan's other keys. Absent reads as easy.
  final PlayLevel playLevel;

  /// What one goal of the session pays, read from the `goal_xp` key beside it
  /// ([PlayLevel.goalXpFromStored]).
  final int goalXp;
  final ActivityPlanModel? activityPlan;
  final ActivityRolesModel? activityRoles;
  final ActivitySummaryModel? activitySummary;
  final ActivitySummaryAnalyticsModel? activitySummaryAnalytics;
  final CoursePlanEvent? coursePlan;

  /// The course's own Can-Do list, as the room preview returns it to someone
  /// who has not joined: projected, and empty when the app could not read it
  /// (synapse-pangea-chat room-preview.instructions.md). What a course
  /// preview shows in place of the plan's selection (client#9848); a course
  /// with no list it can read shows none (client#9828).
  final CourseListRules courseListRules;

  final JoinRules? joinRule;
  final Map<String, int>? powerLevels;
  final Map<String, String> membershipSummary;
  final String? displayName;
  final String? avatarUrl;

  /// No new member can join the room: nobody in it may let one in, so a join
  /// can only fail. The server's call (`closed_to_new_members`,
  /// synapse-pangea-chat room-preview.instructions.md): a preview names seat
  /// holders only, so the app cannot tell. An invitee can still accept, so
  /// [SessionInviteeExtension.openToInvitees] clears it for one.
  bool closedToNewMembers;

  RoomSummaryResponse({
    required this.membershipSummary,
    this.closedToNewMembers = false,
    this.activityId,
    this.playLevel = PlayLevel.easy,
    this.goalXp = kGoalXp,
    this.activityPlan,
    this.activityRoles,
    this.activitySummary,
    this.activitySummaryAnalytics,
    this.coursePlan,
    this.courseListRules = CourseListRules.none,
    this.joinRule,
    this.powerLevels,
    this.displayName,
    this.avatarUrl,
  });

  List<String> get adminUserIDs {
    if (powerLevels == null) return [];
    return powerLevels!.entries
        .where((entry) => entry.value >= 100)
        .map((entry) => entry.key)
        .toList();
  }

  Membership? getMembershipForUserId(String userId) {
    final membershipString = membershipSummary[userId];
    if (membershipString == null) return null;
    return Membership.values.firstWhere(
      (m) => m.name == membershipString,
      orElse: () => Membership.join,
    );
  }

  Map<String, ActivityRoleModel> get joinedUsersWithRoles {
    if (activityRoles == null) return {};
    return Map.fromEntries(
      activityRoles!.roles.entries.where(
        (role) => getMembershipForUserId(role.value.userId) == Membership.join,
      ),
    );
  }

  /// The plan's roles no joined member holds — the seats a joiner can take.
  /// Empty while the plan is still hydrating.
  List<String> get openRoleIds {
    final plan = resolvedActivityPlan;
    if (plan == null) return const [];
    final taken = joinedUsersWithRoles.keys.toSet();
    return [
      for (final id in plan.roles.keys)
        if (!taken.contains(id)) id,
    ];
  }

  int get joinedMemberCount => membershipSummary.values
      .where((membership) => membership == Membership.join.name)
      .length;

  /// The members still in the session. Someone who left or was only invited
  /// says nothing about who will answer.
  Iterable<String> get joinedMemberIds => membershipSummary.entries
      .where((e) => e.value == Membership.join.name)
      .map((e) => e.key);

  /// Resolves a thin activity ref to its hydrated plan. Defaults to the
  /// [ActivityPlanRepo] lookup (kicking off hydration on first read — the same
  /// pattern as `Room.activityPlan`); replaceable in tests, where the repo's
  /// storage/app context doesn't exist.
  @visibleForTesting
  static ActivityPlanModel? Function(String activityId) referencePlanResolver =
      defaultReferencePlanResolver;

  static ActivityPlanModel? defaultReferencePlanResolver(String activityId) {
    ActivityPlanRepo.instance.ensure(activityId);
    return ActivityPlanRepo.instance.cachedPlan(activityId);
  }

  /// The plan for seat math: the embedded plan when present, else the hydrated
  /// reference plan. Null while hydration is pending, in which case seats are
  /// unknown and the joinable gate stays permissive.
  ActivityPlanModel? get resolvedActivityPlan {
    if (activityPlan != null) return activityPlan;
    final id = activityId;
    if (id == null) return null;
    return referencePlanResolver(id);
  }

  bool get isStarted {
    if (isFinished) return true;
    // Resolve thin v3 references so a full session stops reading as joinable
    // once its plan hydrates (#7645); an unresolved plan stays permissive.
    final activityPlan = resolvedActivityPlan;
    if (activityPlan == null) return false;
    return activityPlan.roles.length - joinedUsersWithRoles.length <= 0;
  }

  bool get isFinished {
    final activityRoles = this.activityRoles;
    if (activityRoles == null) return false;
    final roles = activityRoles.roles.values.where(
      (r) => r.userId != BotName.byEnvironment,
    );

    if (roles.isEmpty) return false;
    if (!roles.any((r) => r.isFinished)) return false;

    return roles.every((r) {
      if (r.isFinished) return true;

      // if the user is in the chat (not null && membership is join),
      // then the activity is not finished for them
      final membership = getMembershipForUserId(r.userId);
      return membership == null || membership != Membership.join;
    });
  }

  bool isActivityInstance(String activityId) => this.activityId == activityId;

  /// Someone is actually present: at least one non-bot member currently
  /// joined. Filters stale, abandoned rooms (started, then left, never
  /// finished) — see world-map.instructions.md "Open sessions".
  bool get hasPresentNonBotMember => membershipSummary.entries.any(
    (e) => e.value == Membership.join.name && e.key != BotName.byEnvironment,
  );

  bool get isActivityOpenToJoin {
    // v3 sessions carry a thin activity_plan ref, so key off [activityId] (set
    // even when the plan body is not embedded) rather than the parsed plan.
    if (activityId == null) return false;

    // An abandoned session must not read as open (#8150): the room is
    // knock_restricted, so with no joined member left to authorize the join,
    // attempting it errors. The preview's membership summary keeps role-holders
    // who left (value "leave"), so presence — not map emptiness — is the test.
    if (!hasPresentNonBotMember) return false;
    if (closedToNewMembers) return false;
    if (isDiscussionRoom) return false;
    if (resolvedActivityPlan?.activityMode.listsOpenSessions == false) {
      return false;
    }
    return !isStarted;
  }

  /// A discussion's room, known from its seats before its plan loads: the
  /// preview carries no create event, but every discussion room holds a
  /// student's seat from its creation, keyed by student
  /// ([ActivityMode.isDiscussionSeatKey]). A discussion lists no open
  /// sessions, so its room is never one to join from the map.
  bool get isDiscussionRoom =>
      activityRoles?.roles.keys.any(ActivityMode.isDiscussionSeatKey) ?? false;

  bool isCompleteByUserId(String userID) =>
      activityRoles?.roles.values.any(
        (v) => v.userId == userID && v.isArchived,
      ) ==
      true;

  factory RoomSummaryResponse.fromJson(
    Map<String, dynamic> json, {
    required String? l1Code,
  }) {
    final planEntry =
        json[PangeaEventTypes.activityPlan]?["default"]?["content"];
    ActivityPlanModel? plan;
    // v3 rooms store a thin { activity_id, version_id } reference (no `req`);
    // only an embedded plan can be parsed here. References are resolved lazily
    // by consumers, so the summary's plan stays null.
    if (planEntry is Map<String, dynamic> &&
        planEntry[ActivitySessionConstants.activityPlanRequest] != null) {
      plan = ActivityPlanModel.fromJson(planEntry);
    }

    final rolesEntry =
        json[PangeaEventTypes.activityRole]?["default"]?["content"];
    ActivityRolesModel? roles;
    if (rolesEntry != null && rolesEntry is Map<String, dynamic>) {
      roles = ActivityRolesModel.fromJson(rolesEntry);
    }

    // The room-wide slots, in the same order, as ActivitySummaryRoomExtension:
    // the bot's summary (once the whole activity has finished, its copy of
    // every card), else one an older client wrote.
    final summaryEntries = json[PangeaEventTypes.activitySummary];
    Map<String, dynamic>? summaryContent(
      String? stateKey, {
      bool fromBot = false,
    }) {
      final entry = summaryEntries is Map ? summaryEntries[stateKey] : null;
      if (entry is! Map<String, dynamic>) return null;
      if (fromBot && entry['sender'] != BotName.byEnvironment) return null;
      final content = entry['content'];
      return content is Map<String, dynamic> ? content : null;
    }

    final summaryJson =
        summaryContent(ActivitySummaryStateKeys.canonical, fromBot: true) ??
        summaryContent(l1Code) ??
        summaryContent(ActivitySummaryStateKeys.legacyPreview);
    final summary = summaryJson == null
        ? null
        : ActivitySummaryModel.fromJson(summaryJson);
    final analyticsJson = summaryContent(ActivitySummaryStateKeys.analytics);
    var summaryAnalytics = analyticsJson == null
        ? summary?.analytics
        : ActivitySummaryAnalyticsModel.fromJson(analyticsJson);
    // Each learner's own slot wins over the room's.
    if (summaryEntries is Map) {
      for (final MapEntry(:key, :value) in summaryEntries.entries) {
        final owner = key is String
            ? ActivitySummaryStateKeys.analyticsOwner(key)
            : null;
        final content = value is Map ? value['content'] : null;
        if (owner == null || content is! Map<String, dynamic>) continue;
        final own = learnerAnalyticsFromSlot(
          owner: owner,
          sender: value['sender'] as String?,
          content: content,
        );
        if (own == null) continue;
        (summaryAnalytics ??= ActivitySummaryAnalyticsModel())
                .constructs[owner] =
            own;
      }
    }

    final coursePlanEntry =
        json[PangeaEventTypes.coursePlan]?["default"]?["content"];
    CoursePlanEvent? coursePlan;
    if (coursePlanEntry != null && coursePlanEntry is Map<String, dynamic>) {
      coursePlan = CoursePlanEvent.tryParse(coursePlanEntry);
    }

    // The server returns every course's list, empty unless the app can read
    // it (synapse-pangea-chat#409).
    final courseListRules = coursePlan == null
        ? CourseListRules.none
        : CourseListRules.ofCourse(
            json[PangeaEventTypes.courseMissions]?['default']?['content'],
          );

    final powerLevelsEntry =
        json[EventTypes.RoomPowerLevels]?['default']?['content']?['users'];
    Map<String, int>? powerLevels;
    if (powerLevelsEntry != null) {
      powerLevels = Map<String, int>.from(powerLevelsEntry);
    }

    final joinRulesString =
        json[EventTypes.RoomJoinRules]?['default']?['content']?['join_rule'];
    JoinRules? joinRule;
    if (joinRulesString != null && joinRulesString is String) {
      joinRule = JoinRules.values.singleWhereOrNull(
        (element) => element.text == joinRulesString,
      );
    }

    final displayName =
        json[EventTypes.RoomName]?['default']?['content']?['name'] as String?;

    String? avatarUrl =
        json[EventTypes.RoomAvatar]?['default']?['content']?['url'] as String?;
    if (avatarUrl != null && Uri.tryParse(avatarUrl) == null) {
      avatarUrl = null;
    }

    return RoomSummaryResponse(
      activityId: planEntry is Map<String, dynamic>
          ? planEntry[ActivitySessionConstants.activityId] as String?
          : null,
      playLevel: PlayLevel.fromValue(
        planEntry is Map<String, dynamic>
            ? planEntry[ActivitySessionConstants.playLevel]
            : null,
      ),
      goalXp: PlayLevel.goalXpFromStored(
        planEntry is Map<String, dynamic>
            ? planEntry[ActivitySessionConstants.goalXp]
            : null,
      ),
      activityPlan: plan,
      activityRoles: roles,
      activitySummary: summary,
      activitySummaryAnalytics: summaryAnalytics,
      coursePlan: coursePlan,
      courseListRules: courseListRules,
      powerLevels: powerLevels,
      joinRule: joinRule,
      membershipSummary: Map<String, String>.from(
        json['membership_summary'] ?? {},
      ),
      closedToNewMembers: json['closed_to_new_members'] == true,
      displayName: displayName,
      avatarUrl: avatarUrl,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'playLevel': playLevel.value,
      'goalXp': goalXp,
      'activityPlan': activityPlan?.toJson(),
      'activityRoles': activityRoles?.toJson(),
      'activitySummary': activitySummary?.toJson(),
      'coursePlan': coursePlan?.toJson(),
      'joinRule': joinRule?.text,
      'powerLevels': powerLevels,
      'membershipSummary': membershipSummary,
      'displayName': displayName,
      'avatarUrl': avatarUrl,
    };
  }
}
