import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/account_updater.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

/// Adds a joined course to [client] that records [l2] as the language it
/// teaches, last active at [active]. The account administers it, the app's
/// sign of a teacher, unless [teaches] is false.
Room addCourse(
  Client client, {
  required String id,
  String? l2,
  bool teaches = true,
  DateTime? active,
}) {
  final course = Room(id: id, client: client, membership: Membership.join);
  void setState(String type, Map<String, Object?> content) => course.setState(
    Event(
      type: type,
      content: content,
      stateKey: '',
      senderId: client.userID!,
      eventId: '\$$type$id',
      originServerTs: active ?? DateTime(2026, 12),
      room: course,
    ),
  );
  setState(EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
  setState(EventTypes.RoomPowerLevels, {
    'users': {client.userID!: teaches ? 100 : 0},
  });
  setState(
    PangeaEventTypes.coursePlan,
    CoursePlanEvent(uuid: 'plan$id', l2: l2).toJson(),
  );
  client.rooms.add(course);
  return course;
}

/// A course's content teaching [teaches] at [level].
CoursePlanModel quest({
  required String teaches,
  LanguageLevelTypeEnum level = LanguageLevelTypeEnum.b1,
}) => CoursePlanModel(
  targetLanguage: teaches,
  languageOfInstructions: 'en',
  cefrLevel: level,
  title: 'Course',
  description: 'Course for testing',
  topicIds: [],
  mediaIds: [],
  updatedAt: DateTime(2026, 5, 1),
  createdAt: DateTime(2026, 5, 1),
  uuid: 'quest-$teaches',
);

/// Each course's content by room, null where it doesn't load; records which
/// courses were asked for.
class QuestsByRoom extends MockCourseProvider {
  QuestsByRoom(this.quests);

  final Map<String, CoursePlanModel> quests;
  final List<String> asked = [];

  @override
  Future<CoursePlanModel?> getCourseByRoomId(String roomId) async {
    asked.add(roomId);
    return quests[roomId];
  }
}

/// The profile as saved, and how many saves there were.
class SavedProfile implements AccountUpdater {
  Profile profile = Profile.emptyProfile;
  int writes = 0;

  @override
  Future<void> updateProfile(Profile Function(Profile) update) async {
    writes++;
    profile = Profile.fromAccountData(update(profile).toJson())!;
  }
}
