import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/routes/chat/activity_sessions/course_ping_constants.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

const pingHost = '@host:example.com';
const pingBot = '@bot:example.org';

/// A coursemate's ping for [session], sent on January [day], or at [sentAt].
MatrixEvent pingEvent(
  String eventId, {
  required String session,
  required int day,
  String activityId = 'activity-1',
  String senderId = pingHost,
  DateTime? sentAt,
}) => MatrixEvent(
  eventId: eventId,
  type: EventTypes.Message,
  content: {
    'msgtype': MessageTypes.Text,
    'body': 'join my activity!',
    CoursePingConstants.coursePingRoomId: session,
    CoursePingConstants.coursePingActivityId: activityId,
  },
  senderId: senderId,
  originServerTs: sentAt ?? DateTime.utc(2026, 1, day),
);

ActivityPlanModel twoSeatPlan({String activityId = 'activity-1'}) =>
    ActivityPlanModel(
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
      title: 'Retratos en El Morro',
      learningObjective: 'lo',
      instructions: 'i',
      vocab: const [],
      activityId: activityId,
      roles: {
        for (final id in ['role_0', 'role_1'])
          id: ActivityRole(id: id, name: id, goal: null, goals: const []),
      },
    );

/// A session of the two-seat plan: its host in one seat, and [secondSeat] in
/// the other when given. [planLoaded] false is a session whose plan the app
/// has not loaded yet.
RoomSummaryResponse sessionPreview({
  String? secondSeat,
  bool planLoaded = true,
  String activityId = 'activity-1',
}) => RoomSummaryResponse(
  membershipSummary: {pingHost: 'join', ?secondSeat: 'join'},
  activityId: activityId,
  activityPlan: planLoaded ? twoSeatPlan(activityId: activityId) : null,
  activityRoles: ActivityRolesModel({
    'role_0': ActivityRoleModel(id: 'role_0', userId: pingHost),
    if (secondSeat != null)
      'role_1': ActivityRoleModel(id: 'role_1', userId: secondSeat),
  }),
);

/// Answers the store's seat requests from [previews], session by session; a
/// session it leaves out is one the server no longer has. Counts the
/// requests. Restored when the test ends.
class FakeSessionPreviews {
  final Map<String, RoomSummaryResponse> previews = {};

  /// Every session asked about has a seat, whatever [previews] holds.
  final bool allOpen;
  Object? failWith;

  /// When set, a request does not answer until it completes.
  Future<void>? holdUntil;
  int requests = 0;

  FakeSessionPreviews({this.allOpen = false}) {
    CoursePingStore.loadSessionSummaries = (_, ids) async {
      requests++;
      await holdUntil;
      final failure = failWith;
      if (failure != null) throw failure;
      return {
        for (final id in ids) id: ?(allOpen ? sessionPreview() : previews[id]),
      };
    };
    // No plan is looked up beyond the one a preview embeds.
    RoomSummaryResponse.referencePlanResolver = (_) => null;
    addTearDown(() {
      CoursePingStore.loadSessionSummaries =
          CoursePingStore.defaultLoadSessionSummaries;
      RoomSummaryResponse.referencePlanResolver =
          RoomSummaryResponse.defaultReferencePlanResolver;
    });
  }
}
