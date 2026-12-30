import 'package:async/async.dart';
import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/join_codes/space_code_controller.dart';
import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/quests/repo/quest_plans_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/onboarding/custom_course_repo.dart';
import 'package:fluffychat/routes/onboarding/custom_course_request_model.dart';
import 'package:fluffychat/routes/onboarding/custom_course_response_model.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

abstract class CourseProvider {
  /// The course join code riding the login-bounce destination — the folded
  /// join link a brand-new user opened before signing up — or null when the
  /// destination is not a join link (routing.instructions.md § A signed-out
  /// visitor's destination).
  String? getCachedJoinCode();

  /// Drop the ferried destination once onboarding is finished with its join
  /// code (joined on success, handed off to manual entry on failure) —
  /// onboarding lands on the joined course itself, so nothing is left for
  /// the guard to re-enter. A leftover would surprise-join a later login
  /// (#7524).
  Future<void> clearCachedJoinCode();

  Future<String> joinSpaceWithCode(String code);

  /// A course this account is already in, or null. An emailed invitation is
  /// claimed by the server at sign-up or sign-in, with no link and no code on
  /// this device (#10384), so onboarding carries on from that course as it
  /// does after a join of its own (onboarding.instructions.md).
  String? getJoinedCourseRoomId();

  /// The joined course's quest, or null when it cannot be resolved — a space
  /// pointing at a retired plan id, or a content service that didn't answer.
  /// The join still stands, so onboarding continues without the course's
  /// details (#8593).
  Future<CoursePlanModel?> getCourseByRoomId(String roomId);

  Future<Result<CustomCourseResponseModel>> requestCustomCourse(
    CustomCourseRequestModel request,
  );
}

class ClientCourseProvider implements CourseProvider {
  final Client client;
  const ClientCourseProvider({required this.client});

  @override
  String? getCachedJoinCode() => SpaceCodeRepo.pendingJoinCode;

  @override
  Future<void> clearCachedJoinCode() => SpaceCodeRepo.clearDestination();

  @override
  Future<String> joinSpaceWithCode(String code) async {
    final result = await SpaceCodeController.joinSpaceWithCode(
      code,
      client: client,
    );
    final joinResp = result.result;
    if (joinResp == null) {
      // Rethrow the underlying failure with its own stack: throwing the
      // Result wrapper gave Sentry the blind "Instance of 'ErrorResult'"
      // title (#8693).
      final error = result.asError;
      if (error != null) {
        Error.throwWithStackTrace(error.error, error.stackTrace);
      }
      throw Exception("Failed to join space with code");
    }

    return joinResp.roomId;
  }

  @override
  String? getJoinedCourseRoomId() {
    final joined = client.rooms.where(
      (r) => r.isSpace && r.membership == Membership.join,
    );
    // A space that records its course plan comes first. One whose plan has
    // not synced yet still counts: the join stands either way.
    return (joined.firstWhereOrNull((r) => r.coursePlan != null) ??
            joined.firstOrNull)
        ?.id;
  }

  @override
  Future<CoursePlanModel?> getCourseByRoomId(String roomId) async {
    try {
      final courseId = await client.getCourseIdByRoomId(roomId);
      final quest = await QuestPlansRepo.get(courseId);
      if (quest == null) {
        // Reported once per course: an orphaned course re-fails for every user
        // who joins it, and each repeat carries no new signal (#8083).
        await ErrorHandler.logErrorOnce(
          key: 'onboarding-course-load:$courseId',
          e: Exception('No quest plan found for course $courseId'),
          data: {'roomId': roomId},
        );
      }
      return quest;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'roomId': roomId});
      return null;
    }
  }

  @override
  Future<Result<CustomCourseResponseModel>> requestCustomCourse(
    CustomCourseRequestModel request,
  ) => CustomCourseRepo.instance.get(request);
}

class MockCourseProvider implements CourseProvider {
  @override
  String? getCachedJoinCode() => null;

  @override
  Future<void> clearCachedJoinCode() async {}

  @override
  Future<String> joinSpaceWithCode(String code) async =>
      '!aeSvkSZmeiXqgwLVNS:staging.pangea.chat';

  @override
  String? getJoinedCourseRoomId() => null;

  @override
  Future<CoursePlanModel?> getCourseByRoomId(String roomId) async =>
      CoursePlanModel(
        targetLanguage: "es",
        languageOfInstructions: "en",
        cefrLevel: LanguageLevelTypeEnum.a1,
        title: "Test Course",
        description: "Course for testing",
        topicIds: [],
        mediaIds: [],
        updatedAt: DateTime(2026, 5, 1),
        createdAt: DateTime(2026, 5, 1),
        uuid: "49e6b07f-cf95-44df-9790-3829dce72a12",
      );

  @override
  Future<Result<CustomCourseResponseModel>> requestCustomCourse(
    CustomCourseRequestModel request,
  ) async =>
      Result.value(CustomCourseResponseModel(id: "123", status: "generating"));
}
