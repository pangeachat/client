import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_access/course_settings_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';

/// The learner `getTestClient` signs in.
const learnerId = '@test:fakeServer.notExisting';
const analyticsRoomId = '!analytics:fakeServer.notExisting';

Event stateEvent(
  Room room,
  String type,
  Map<String, Object?> content, {
  String stateKey = '',
}) => Event(
  type: type,
  content: content,
  senderId: learnerId,
  eventId: '\$$type-$stateKey-${room.id}',
  originServerTs: DateTime.utc(2026, 1, 1),
  stateKey: stateKey,
  room: room,
);

Event joinEvent(Room room, String userId) => stateEvent(
  room,
  EventTypes.RoomMember,
  {'membership': 'join'},
  stateKey: userId,
);

/// Puts the learner and [others] in [room], as its whole member list.
void joinAll(Room room, List<String> others) {
  for (final id in [learnerId, ...others]) {
    room.setState(joinEvent(room, id));
  }
  room.summary = RoomSummary.fromJson({
    'm.joined_member_count': others.length + 1,
    'm.invited_member_count': 0,
  });
  // All of it is here, so reading the members does not go to the database.
  room.partial = false;
}

/// A joined course, German unless [lang] says otherwise. [teachers] are its
/// admins; those in [gone] keep their power level but have left it.
Room course(
  Client client,
  String id,
  List<String> teachers, {
  List<String> gone = const [],
  bool requireAnalyticsAccess = true,
  int ownLevel = 0,
  String lang = 'de',
}) {
  final room = Room(id: id, client: client, membership: Membership.join);
  room.setState(
    stateEvent(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}),
  );
  room.setState(
    stateEvent(room, EventTypes.RoomPowerLevels, {
      'users': {learnerId: ownLevel, for (final t in teachers) t: 100},
    }),
  );
  joinAll(room, [
    for (final t in teachers)
      if (!gone.contains(t)) t,
  ]);
  room.setState(
    stateEvent(
      room,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'quest-1', l2: lang).toJson(),
    ),
  );
  room.setState(
    stateEvent(
      room,
      PangeaEventTypes.courseSettings,
      CourseSettingsModel(
        requireAnalyticsAccess: requireAnalyticsAccess,
      ).toJson(),
    ),
  );
  return room;
}

/// The learner's analytics room for [lang], with [viewers] let into it.
Room analyticsRoom(Client client, List<String> viewers, {String lang = 'de'}) {
  final room = Room(
    id: analyticsRoomId,
    client: client,
    membership: Membership.join,
  );
  room.setState(
    stateEvent(room, EventTypes.RoomCreate, {
      'type': PangeaRoomTypes.analytics,
      ModelKey.langCode: lang,
    }),
  );
  joinAll(room, viewers);
  return room;
}
