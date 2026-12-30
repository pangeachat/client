import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';

void main() {
  group('ProtectedCourseStatus.fromJson', () {
    test('reads managing courses, unseen graduations and asked courses', () {
      final status = ProtectedCourseStatus.fromJson({
        'courses': [
          {
            'room_id': '!a:x',
            'management': {'protected': true},
            'admin': false,
          },
          {
            'room_id': '!b:x',
            'management': {'protected': true},
            'admin': true,
          },
        ],
        'controls': {
          'outside': {'other_courses': false, 'dms': false, 'calls': false},
        },
        'graduations': [
          {'room_id': '!g:x', 'graduated_by': '@t:x', 'graduated_at_ms': 1},
        ],
        'made_protected': [
          {'room_id': '!a:x', 'protected_by': '@t:x'},
        ],
      });

      expect(status.managedBy, ['!a:x']);
      expect(status.graduations, ['!g:x']);
      expect(status.madeProtected.single.roomId, '!a:x');
      expect(status.madeProtected.single.by, '@t:x');
    });

    test('a course the student admins does not manage them', () {
      final status = ProtectedCourseStatus.fromJson({
        'courses': [
          {'room_id': '!b:x', 'admin': true},
        ],
      });
      expect(status.managedBy, isEmpty);
    });

    test(
      'missing lists read as empty (made_protected is newer than /mine)',
      () {
        final status = ProtectedCourseStatus.fromJson({
          'courses': [],
          'controls': {},
          'graduations': [],
        });
        expect(status.managedBy, isEmpty);
        expect(status.graduations, isEmpty);
        expect(status.madeProtected, isEmpty);
      },
    );

    test('entries without a string room_id are skipped', () {
      final status = ProtectedCourseStatus.fromJson({
        'courses': [
          {'room_id': 5, 'admin': false},
          'junk',
        ],
        'graduations': [{}],
        'made_protected': [
          {'room_id': null, 'protected_by': '@t:x'},
          {'room_id': '!q:x'},
        ],
      });
      expect(status.managedBy, isEmpty);
      expect(status.graduations, isEmpty);
      expect(status.madeProtected, isEmpty);
    });
  });

  test('reads whether course chats are allowed', () {
    expect(
      ProtectedCourseStatus.fromJson({
        'controls': {
          'in_course': {'other_courses': false},
        },
      }).courseChatsAllowed,
      isFalse,
    );
    expect(
      ProtectedCourseStatus.fromJson({
        'controls': {
          'in_course': {'other_courses': true},
        },
      }).courseChatsAllowed,
      isTrue,
    );
    expect(
      ProtectedCourseStatus.fromJson({'controls': {}}).courseChatsAllowed,
      isNull,
    );
  });

  group('suspension (course_management/mine)', () {
    test('a course suspended the account: names the course', () {
      final status = ProtectedCourseStatus.fromJson({
        'courses': [],
        'suspension': {'suspended': true, 'room_id': '!c:x'},
      });
      expect(status.suspension?.suspended, isTrue);
      expect(status.suspension?.roomId, '!c:x');
      expect(status.suspension?.byPangea, isFalse);
      expect(status.isSuspended, isTrue);
      expect(status.hidesAddCourse, isTrue);
    });

    test('Pangea suspended the account: no course', () {
      final status = ProtectedCourseStatus.fromJson({
        'suspension': {'suspended': true, 'room_id': null},
      });
      expect(status.isSuspended, isTrue);
      expect(status.suspension?.roomId, isNull);
      expect(status.suspension?.byPangea, isTrue);
    });

    test('a room_id not said, or not a string: suspended, by no one named', () {
      for (final suspension in [
        {'suspended': true},
        {'suspended': true, 'room_id': 3},
      ]) {
        final status = ProtectedCourseStatus.fromJson({
          'suspension': suspension,
        });
        expect(status.isSuspended, isTrue);
        expect(status.suspension?.roomId, isNull);
        expect(status.suspension?.byPangea, isFalse);
      }
    });

    test('not suspended, or not said: nothing is paused', () {
      final off = ProtectedCourseStatus.fromJson({
        'suspension': {'suspended': false, 'room_id': null},
      });
      expect(off.isSuspended, isFalse);
      expect(off.hidesAddCourse, isFalse);
      final unsaid = ProtectedCourseStatus.fromJson({});
      expect(unsaid.suspension, isNull);
      expect(unsaid.isSuspended, isFalse);
      final malformed = ProtectedCourseStatus.fromJson({
        'suspension': {'suspended': 'yes'},
      });
      expect(malformed.isSuspended, isFalse);
    });
  });
}
