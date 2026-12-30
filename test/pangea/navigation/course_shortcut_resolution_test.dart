import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/courses_list_client_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/layouts/workspace_shell.dart';
import '../get_test_client.dart';

/// Regression coverage for #8599: the narrow rail's course-shortcut slot must
/// track the LIVE joined-course set. Deleting a course removes it from the
/// joined set via sync, and the resolution — and the fingerprint that gates
/// the shell's sync-driven rebuild — must reflect that immediately, instead of
/// showing the deleted course until the next route-driven rebuild.
///
/// Drives the production resolver ([resolveCourseShortcut]) and fingerprint
/// ([courseShortcutFingerprint]) in `workspace_shell.dart` directly; the
/// StreamBuilder wiring rebuilds exactly when the fingerprint changes
/// (`distinct()`), so fingerprint equality IS the rebuild contract.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '@test:fakeServer.notExisting';
  const courseAId = '!course-a:fakeServer.notExisting';
  const courseBId = '!course-b:fakeServer.notExisting';

  late Client client;

  setUp(() async {
    resetCourseShortcutMemoryForTest();
    client = await getTestClient();
  });
  tearDown(() async {
    await client.dispose();
  });

  Room joinedSpace(
    String id, {
    required String name,
    Membership membership = Membership.join,
  }) {
    final space = Room(id: id, client: client, membership: membership);
    space.setState(
      Event(
        type: EventTypes.RoomCreate,
        content: {'type': RoomCreationTypes.mSpace},
        stateKey: '',
        senderId: userId,
        eventId: '\$create_$id',
        originServerTs: DateTime.utc(2026, 1, 1),
        room: space,
      ),
    );
    space.setState(
      Event(
        type: EventTypes.RoomName,
        content: {'name': name},
        stateKey: '',
        senderId: userId,
        eventId: '\$name_$id',
        originServerTs: DateTime.utc(2026, 1, 1),
        room: space,
      ),
    );
    client.rooms.add(space);
    return space;
  }

  group('resolveCourseShortcut', () {
    test('no joined courses resolves to null (the + button)', () {
      expect(resolveCourseShortcut(client, activeSpaceId: null), isNull);
      expect(courseShortcutFingerprint(null), '');
    });

    test('remembers the active course and keeps it once inactive', () {
      joinedSpace(courseAId, name: 'Course A');
      joinedSpace(courseBId, name: 'Course B');

      // Opening course B records it as most recent...
      expect(
        resolveCourseShortcut(client, activeSpaceId: courseBId)?.id,
        courseBId,
      );
      // ...and it stays the shortcut after the scope leaves it.
      expect(resolveCourseShortcut(client, activeSpaceId: null)?.id, courseBId);
    });

    test('a deleted course leaves the slot immediately (#8599)', () {
      joinedSpace(courseAId, name: 'Course A');
      final courseB = joinedSpace(courseBId, name: 'Course B');

      resolveCourseShortcut(client, activeSpaceId: courseBId);

      // The delete's marked self-leave arrives via sync: B is no longer
      // joined, so the slot must fall back to a course that still is.
      courseB.membership = Membership.leave;
      expect(resolveCourseShortcut(client, activeSpaceId: null)?.id, courseAId);
    });
  });

  group('courseShortcutFingerprint — the rebuild gate', () {
    test('is stable while nothing the slot renders changes', () {
      joinedSpace(courseAId, name: 'Course A');
      final first = courseShortcutFingerprint(
        resolveCourseShortcut(client, activeSpaceId: courseAId),
      );
      final second = courseShortcutFingerprint(
        resolveCourseShortcut(client, activeSpaceId: courseAId),
      );
      // distinct() suppresses these — no rebuild on an unrelated sync.
      expect(second, first);
    });

    test('changes when the resolved course changes (#8599)', () {
      joinedSpace(courseAId, name: 'Course A');
      final courseB = joinedSpace(courseBId, name: 'Course B');

      final before = courseShortcutFingerprint(
        resolveCourseShortcut(client, activeSpaceId: courseBId),
      );
      courseB.membership = Membership.leave;
      final after = courseShortcutFingerprint(
        resolveCourseShortcut(client, activeSpaceId: null),
      );
      // distinct() lets this through — the deletion triggers the rebuild.
      expect(after, isNot(before));
    });

    test('changes when the shortcut course is renamed', () {
      final courseA = joinedSpace(courseAId, name: 'Course A');
      final before = courseShortcutFingerprint(
        resolveCourseShortcut(client, activeSpaceId: courseAId),
      );
      courseA.setState(
        Event(
          type: EventTypes.RoomName,
          content: {'name': 'Course A, renamed'},
          stateKey: '',
          senderId: userId,
          eventId: '\$rename_$courseAId',
          originServerTs: DateTime.utc(2026, 1, 2),
          room: courseA,
        ),
      );
      final after = courseShortcutFingerprint(
        resolveCourseShortcut(client, activeSpaceId: courseAId),
      );
      expect(after, isNot(before));
    });
  });

  // The bar also draws every joined course for a managed student whose
  // Courses list is hidden, and the Courses item while an invitation waits.
  group('the phone bar\'s course slots', () {
    late L10n l10n;
    const courseCId = '!course-c:fakeServer.notExisting';
    final store = ProtectedCourseStatusStore.instance;

    setUpAll(() async => l10n = await lookupL10n(const Locale('en')));
    setUp(store.clear);
    tearDown(store.clear);

    // A managed student whose teacher has turned off joining other courses.
    void manage() => store.debugSet(
      client.userID!,
      ProtectedCourseStatus.fromJson({
        'courses': [
          {'room_id': courseAId, 'admin': false},
        ],
        'controls': {
          'outside': {'other_courses': false},
        },
      }),
    );

    Room? shortcut() =>
        courseBarShortcutCourse(client, l10n, activeSpaceId: courseBId);
    Room? second() => courseBarSecondCourse(client, l10n);

    test('two courses take both slots in the Courses list\'s order', () {
      manage();
      joinedSpace(courseBId, name: 'Course B');
      joinedSpace(courseAId, name: 'Course A');
      final order = client.joinedCoursesInListOrder(l10n);
      expect(order, hasLength(2));
      expect(shortcut()?.id, order.first.id);
      expect(second()?.id, order.last.id);
      expect(client.hidesCoursesList, isTrue, reason: 'no Courses item');
      // The tour's Courses step opens the course it points at.
      expect(client.coursesTourCourse(l10n)?.id, shortcut()?.id);
    });

    test('a waiting invitation keeps the Courses item and one slot', () {
      manage();
      joinedSpace(courseAId, name: 'Course A');
      joinedSpace(courseBId, name: 'Course B');
      joinedSpace(courseCId, name: 'Course C', membership: Membership.invite);
      expect(client.hidesCoursesList, isFalse);
      expect(second(), isNull);
      expect(
        shortcut()?.id,
        resolveCourseShortcut(client, activeSpaceId: courseBId)?.id,
      );
    });

    // #10323: the Courses item carries the numbers of these, and each
    // slot's own picture carries its own.
    test('the courses with no slot are the rest of the Courses list', () {
      joinedSpace(courseAId, name: 'Course A');
      joinedSpace(courseBId, name: 'Course B');
      joinedSpace(courseCId, name: 'Course C', membership: Membership.invite);
      final withoutSlot = coursesWithoutBarSlot(
        client,
        l10n,
        activeSpaceId: courseBId,
      ).map((course) => course.id);
      expect(withoutSlot, unorderedEquals([courseAId, courseCId]));
      expect(withoutSlot, isNot(contains(shortcut()?.id)));
    });

    test('other students keep the usual shortcut and no second slot', () {
      joinedSpace(courseAId, name: 'Course A');
      joinedSpace(courseBId, name: 'Course B');
      expect(second(), isNull);
      expect(
        shortcut()?.id,
        resolveCourseShortcut(client, activeSpaceId: courseBId)?.id,
      );
    });
  });

  group('courseBarFingerprint — the bar\'s rebuild gate', () {
    late L10n l10n;
    const courseCId = '!course-c:fakeServer.notExisting';
    final store = ProtectedCourseStatusStore.instance;

    setUpAll(() async => l10n = await lookupL10n(const Locale('en')));
    setUp(store.clear);
    tearDown(store.clear);

    String fingerprint() =>
        courseBarFingerprint(client, l10n, activeSpaceId: courseAId);

    test('is stable while nothing the bar draws changes', () {
      joinedSpace(courseAId, name: 'Course A');
      joinedSpace(courseBId, name: 'Course B');
      expect(fingerprint(), fingerprint());
    });

    test('changes when a managed student joins a second course', () {
      store.debugSet(
        client.userID!,
        ProtectedCourseStatus.fromJson({
          'courses': [
            {'room_id': courseAId, 'admin': false},
          ],
          'controls': {
            'outside': {'other_courses': false},
          },
        }),
      );
      joinedSpace(courseAId, name: 'Course A');
      final before = fingerprint();
      joinedSpace(courseBId, name: 'Course B');
      expect(fingerprint(), isNot(before));
    });

    test('changes when a course invitation arrives', () {
      joinedSpace(courseAId, name: 'Course A');
      final before = fingerprint();
      joinedSpace(courseCId, name: 'Course C', membership: Membership.invite);
      expect(fingerprint(), isNot(before));
    });
  });
}
