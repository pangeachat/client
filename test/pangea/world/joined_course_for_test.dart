import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/world_map_client_extension.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

/// The joined course a course-scoped map reads its list, pins and sessions
/// from. A preview reads none, even when the learner has joined another
/// course built from the same quest (client#9848).
void main() {
  late Client client;
  late Room joined;

  setUp(() async {
    client = await getTestClient();
    joined = Room(
      id: '!joined:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    putState(joined, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putState(
      joined,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
    );
    client.rooms.add(joined);
  });
  tearDown(() => client.dispose());

  test('a joined course\'s map reads that course', () {
    expect(
      client.joinedCourseFor(CourseMapContext('q1', spaceId: joined.id)),
      joined,
    );
  });

  test('a preview on the same quest reads no joined course', () {
    expect(client.joinedCourseFor(const CoursePreviewMapContext('q1')), isNull);
  });

  test('the world map reads no course', () {
    expect(client.joinedCourseFor(const WorldMapContext()), isNull);
  });
}
