import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/protected_courses/control_rules.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';

/// The client's reading of synapse-pangea-chat's `in_room` and direct-message
/// rules (student_invitations/controls.py), which decide whether the app
/// offers the message box, a course chat's Join, and the call button.
void main() {
  const mine = '!mine:x';
  const otherCourse = '!other:x';
  const chat = '!chat:x';

  Map<String, Object?> managing(
    String roomId, {
    Map<String, bool> inCourse = const {},
    Map<String, bool> outside = const {},
    bool admin = false,
  }) => {
    'room_id': roomId,
    'admin': admin,
    'management': {
      'in_course': {
        'other_courses': true,
        'dms': true,
        'calls': true,
        ...inCourse,
      },
      'outside': {
        'other_courses': false,
        'dms': false,
        'calls': false,
        ...outside,
      },
    },
  };

  ProtectedCourseStatus status(List<Map<String, Object?>> courses) =>
      ProtectedCourseStatus.fromJson({'courses': courses});

  group('roomRefusedByControls', () {
    test('course chats off: its own chats are refused, its space is not', () {
      final s = status([
        managing(mine, inCourse: {'other_courses': false}),
      ]);
      expect(roomRefusedByControls(s, chat, {mine}), 'in_course.other_courses');
      expect(roomRefusedByControls(s, mine, {mine}), isNull);
    });

    test('course chats on: its chats are allowed', () {
      expect(
        roomRefusedByControls(status([managing(mine)]), chat, {mine}),
        isNull,
      );
    });

    test('another course\'s chat asks the outside control', () {
      expect(
        roomRefusedByControls(status([managing(mine)]), chat, {otherCourse}),
        'outside.other_courses',
      );
      final open = status([
        managing(mine, outside: {'other_courses': true}),
      ]);
      expect(roomRefusedByControls(open, chat, {otherCourse}), isNull);
    });

    test('a course the account admins, or owners unknown: never refused', () {
      final admin = status([
        managing(mine, inCourse: {'other_courses': false}, admin: true),
      ]);
      expect(roomRefusedByControls(admin, chat, {mine}), isNull);
      final off = status([
        managing(mine, inCourse: {'other_courses': false}),
      ]);
      expect(roomRefusedByControls(off, chat, {}), isNull);
      expect(roomRefusedByControls(null, chat, {mine}), isNull);
    });
  });

  group('personRefusedByControls, messages', () {
    String? refused(ProtectedCourseStatus s, {required bool? member}) =>
        personRefusedByControls(
          s,
          '@them:x',
          ProtectedControls.dms,
          alwaysReachable: const {},
          isMember: (_) => member,
          isAdmin: (_) => false,
        );

    test('outside messages off by default: someone outside is refused', () {
      final s = status([managing(mine)]);
      expect(refused(s, member: false), 'outside.dms');
      expect(refused(s, member: true), isNull);
    });

    test('in-course messages off: a classmate is refused', () {
      final s = status([
        managing(mine, inCourse: {'dms': false}),
      ]);
      expect(refused(s, member: true), 'in_course.dms');
    });
  });

  group('theirControlsRefuse', () {
    const off = SharedProtectedCourse(
      otherIsManagedMember: true,
      inCourseAllows: false,
    );

    test('a classmate managed by a course with the control off', () {
      expect(
        theirControlsRefuse(
          [off],
          ProtectedControls.calls,
          viewerAdminsAProtectedCourse: false,
          viewerAlwaysReachable: false,
        ),
        'in_course.calls',
      );
    });

    test('not sure, on, or the viewer can always reach them: no refusal', () {
      for (final shared in [
        const SharedProtectedCourse(
          otherIsManagedMember: null,
          inCourseAllows: false,
        ),
        const SharedProtectedCourse(
          otherIsManagedMember: true,
          inCourseAllows: true,
        ),
      ]) {
        expect(
          theirControlsRefuse(
            [shared],
            ProtectedControls.calls,
            viewerAdminsAProtectedCourse: false,
            viewerAlwaysReachable: false,
          ),
          isNull,
        );
      }
      expect(
        theirControlsRefuse(
          [off],
          ProtectedControls.calls,
          viewerAdminsAProtectedCourse: true,
          viewerAlwaysReachable: false,
        ),
        isNull,
      );
      // Someone outside every course managing them sees none of it.
      expect(
        theirControlsRefuse(
          const [],
          ProtectedControls.calls,
          viewerAdminsAProtectedCourse: false,
          viewerAlwaysReachable: false,
        ),
        isNull,
      );
    });
  });

  group('mediaRefusedByControls', () {
    const bot = '@bot:x';
    const teacher = '@teacher:x';
    const classmate = '@classmate:x';
    const stranger = '@stranger:x';
    const owned = {mine};

    String? media(
      List<Map<String, Object?>> courses, {
      String? other,
      Set<String> owners = const {},
      bool? Function(String courseId)? isAdmin,
    }) => mediaRefusedByControls(
      status(courses),
      other,
      owners,
      alwaysReachable: const {bot},
      isMember: (courseId) => other == classmate && courseId == mine,
      isAdmin: isAdmin ?? (_) => false,
    );

    final outsideOff = managing(mine, outside: {'media': false});
    final insideOff = managing(mine, inCourse: {'media': false});

    test('a course Protected before the switches has no keys: allowed', () {
      for (final owners in [owned, const <String>{}]) {
        expect(media([managing(mine)], owners: owners), isNull);
        expect(media([managing(mine)], other: stranger), isNull);
      }
    });

    test('in the course\'s chats the in-course switch decides', () {
      expect(media([insideOff], owners: owned), 'in_course.media');
      expect(media([outsideOff], owners: owned), isNull);
      expect(media([insideOff], other: classmate), 'in_course.media');
      expect(media([outsideOff], other: classmate), isNull);
    });

    test('everywhere else the outside switch decides', () {
      expect(media([outsideOff]), 'outside.media');
      expect(media([outsideOff], owners: {otherCourse}), 'outside.media');
      expect(media([outsideOff], other: stranger), 'outside.media');
      expect(media([insideOff], other: stranger), isNull);
      expect(media([insideOff], owners: {otherCourse}), isNull);
    });

    test('the strictest managing course wins; one the account admins does not '
        'count', () {
      expect(
        media([managing(otherCourse), outsideOff], owners: {otherCourse}),
        'outside.media',
      );
      expect(
        media([
          managing(mine, outside: {'media': false}, admin: true),
        ]),
        isNull,
      );
      expect(media([]), isNull);
    });

    test('with the bot, support or a managing course admin: allowed', () {
      final off = [
        managing(mine, outside: {'media': false}, inCourse: {'media': false}),
      ];
      for (final owners in [owned, const <String>{}]) {
        expect(media(off, other: bot, owners: owners), isNull);
        expect(
          media(
            off,
            other: teacher,
            owners: owners,
            isAdmin: (id) => id == mine,
          ),
          isNull,
        );
        // An admin check the client cannot answer hides nothing.
        expect(
          media(off, other: teacher, owners: owners, isAdmin: (_) => null),
          isNull,
        );
      }
      expect(media(off, other: stranger), 'outside.media');
    });
  });
}
