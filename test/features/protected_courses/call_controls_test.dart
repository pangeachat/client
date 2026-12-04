import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/protected_courses/control_rules.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';

/// The client's reading of synapse-pangea-chat's call rule
/// (student_invitations/controls.py): a call in a direct message needs the
/// managed caller's `calls` control, inside a managing course when the other
/// person is a member of it, outside otherwise; every managing course must
/// allow it; a course the student admins does not count; a configured
/// always-reachable account or an admin of any managing course can always be
/// called. Only a refusal the client is sure of hides the button.
void main() {
  const course = '!course:x';
  const other = '@other:x';

  Map<String, Object?> controls({bool inCourse = true, bool outside = true}) =>
      {
        'in_course': {'calls': inCourse, 'dms': true, 'other_courses': true},
        'outside': {'calls': outside, 'dms': true, 'other_courses': true},
      };

  ProtectedCourseStatus status(List<Map<String, Object?>> courses) =>
      ProtectedCourseStatus.fromJson({'courses': courses});

  Map<String, Object?> managing(
    String roomId, {
    bool inCourse = true,
    bool outside = true,
    bool admin = false,
  }) => {
    'room_id': roomId,
    'management': controls(inCourse: inCourse, outside: outside),
    'admin': admin,
  };

  bool refused(
    ProtectedCourseStatus? s, {
    String who = other,
    Map<String, bool?> member = const {},
    Map<String, bool?> admin = const {},
    Set<String> reachable = const {},
  }) => callRefusedByControls(
    s,
    who,
    alwaysReachable: reachable,
    isMember: (roomId) => member[roomId],
    // Not an admin unless the test says so; an explicit null is "cannot tell".
    isAdmin: (roomId) => admin.containsKey(roomId) ? admin[roomId] : false,
  );

  test('nothing known, or nothing managing: never hidden', () {
    expect(refused(null), isFalse);
    expect(refused(status([])), isFalse);
  });

  test('outside calls off: hidden for someone outside the course', () {
    final s = status([managing(course, outside: false)]);
    expect(refused(s, member: {course: false}), isTrue);
    expect(refused(s, member: {course: true}), isFalse);
  });

  test('course calls off: hidden for a classmate only', () {
    final s = status([managing(course, inCourse: false)]);
    expect(refused(s, member: {course: true}), isTrue);
    expect(refused(s, member: {course: false}), isFalse);
  });

  test('membership unknown: hidden only when both are off', () {
    expect(refused(status([managing(course, inCourse: false)])), isFalse);
    expect(
      refused(status([managing(course, inCourse: false, outside: false)])),
      isTrue,
    );
  });

  test('the strictest of two managing courses wins', () {
    final s = status([managing(course), managing('!other:x', outside: false)]);
    expect(refused(s, member: {course: true, '!other:x': false}), isTrue);
  });

  test('a course the student admins does not count', () {
    final s = status([managing(course, outside: false, admin: true)]);
    expect(refused(s, member: {course: false}), isFalse);
  });

  test('admins of any managing course, the bot and support keep it', () {
    final s = status([
      managing(course, inCourse: false, outside: false),
      managing('!mine:x', admin: true),
    ]);
    expect(refused(s, admin: {course: true}), isFalse);
    expect(refused(s, admin: {'!mine:x': true}), isFalse);
    expect(refused(s, reachable: {other}), isFalse);
    expect(refused(s, admin: {course: null}), isFalse);
    expect(refused(s), isTrue);
  });
}
