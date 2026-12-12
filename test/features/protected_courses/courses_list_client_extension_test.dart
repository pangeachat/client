import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/courses_list_client_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import '../../pangea/get_test_client.dart';

/// A managed student who cannot join other courses and has no more than two
/// courses has no Courses list: the rail and the phone bar show the courses,
/// and the app tour's Courses step opens the first
/// (managed-accounts.instructions.md).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final store = ProtectedCourseStatusStore.instance;
  late Client client;
  late L10n l10n;

  setUpAll(() async => l10n = await lookupL10n(const Locale('en')));

  setUp(() async {
    store.clear();
    client = await getTestClient();
  });

  tearDown(() async {
    store.clear();
    await client.dispose();
  });

  void manage({required bool joiningOtherCourses}) => store.debugSet(
    client.userID!,
    ProtectedCourseStatus.fromJson({
      'courses': [
        {'room_id': '!managing:fakeServer.notExisting', 'admin': false},
      ],
      'controls': {
        'outside': {'other_courses': joiningOtherCourses},
      },
    }),
  );

  Room addCourse(String name, {Membership membership = Membership.join}) {
    final id = '!${name.toLowerCase()}:fakeServer.notExisting';
    final course = Room(id: id, client: client, membership: membership);
    for (final (type, content) in [
      (EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace}),
      (EventTypes.RoomName, {'name': name}),
    ]) {
      course.setState(
        Event(
          type: type,
          content: content,
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$$type$id',
          originServerTs: DateTime.utc(2026),
          room: course,
        ),
      );
    }
    client.rooms.add(course);
    return course;
  }

  group('hidesCoursesList', () {
    test('hidden with joining off and up to two courses', () {
      manage(joiningOtherCourses: false);
      expect(client.hidesCoursesList, isTrue, reason: 'no course');
      addCourse('Spanish');
      addCourse('French');
      expect(client.hidesCoursesList, isTrue, reason: 'two courses');
      addCourse('German');
      expect(client.hidesCoursesList, isFalse, reason: 'three courses');
    });

    test('shown while a course invitation waits', () {
      manage(joiningOtherCourses: false);
      addCourse('Spanish');
      expect(client.hasCourseInvite, isFalse);
      addCourse('French', membership: Membership.invite);
      expect(client.hasCourseInvite, isTrue);
      expect(client.hidesCoursesList, isFalse);
    });

    test('shown while joining is on, or before the status is read', () {
      addCourse('Spanish');
      expect(client.hidesCoursesList, isFalse, reason: 'not read yet');
      manage(joiningOtherCourses: true);
      expect(client.hidesCoursesList, isFalse, reason: 'joining on');
    });

    test('counts only the courses the student is in', () {
      manage(joiningOtherCourses: false);
      addCourse('Spanish');
      addCourse('French');
      addCourse('German', membership: Membership.leave);
      client.rooms.add(
        Room(
          id: '!chat:fakeServer.notExisting',
          client: client,
          membership: Membership.join,
        ),
      );
      expect(client.hidesCoursesList, isTrue);
    });
  });

  test('joinedCoursesInListOrder keeps the list order and leaves out '
      'invitations', () {
    addCourse('Spanish');
    addCourse('Arabic', membership: Membership.invite);
    addCourse('French');
    // No activity in any of them: the list orders them by title.
    expect(client.joinedCoursesInListOrder(l10n).map((c) => c.name), [
      'French',
      'Spanish',
    ]);
  });

  group('the app tour\'s Courses step', () {
    test('opens the first course while the list is hidden', () {
      manage(joiningOtherCourses: false);
      addCourse('Spanish');
      final french = addCourse('French');
      expect(client.coursesTourCourse(l10n), french);
      expect(client.skipsCoursesTourStep, isFalse);
    });

    test('opens the list while it is shown', () {
      expect(client.coursesTourCourse(l10n), isNull);
      expect(client.skipsCoursesTourStep, isFalse, reason: 'no course');
      addCourse('Spanish');
      expect(client.coursesTourCourse(l10n), isNull);
      expect(client.skipsCoursesTourStep, isFalse, reason: 'one course');
    });

    test('is skipped with the list hidden and no course', () {
      manage(joiningOtherCourses: false);
      expect(client.coursesTourCourse(l10n), isNull);
      expect(client.skipsCoursesTourStep, isTrue);
    });
  });
}
