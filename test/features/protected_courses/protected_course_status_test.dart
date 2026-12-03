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
        'asked': [
          {'room_id': '!q:x'},
        ],
      });

      expect(status.managedBy, ['!a:x']);
      expect(status.graduations, ['!g:x']);
      expect(status.asked, ['!q:x']);
    });

    test('a course the student admins does not manage them', () {
      final status = ProtectedCourseStatus.fromJson({
        'courses': [
          {'room_id': '!b:x', 'admin': true},
        ],
      });
      expect(status.managedBy, isEmpty);
    });

    test('missing lists read as empty (asked is newer than /mine)', () {
      final status = ProtectedCourseStatus.fromJson({
        'courses': [],
        'controls': {},
        'graduations': [],
      });
      expect(status.managedBy, isEmpty);
      expect(status.graduations, isEmpty);
      expect(status.asked, isEmpty);
    });

    test('entries without a string room_id are skipped', () {
      final status = ProtectedCourseStatus.fromJson({
        'courses': [
          {'room_id': 5, 'admin': false},
          'junk',
        ],
        'graduations': [{}],
        'asked': [
          {'room_id': null},
        ],
      });
      expect(status.managedBy, isEmpty);
      expect(status.graduations, isEmpty);
      expect(status.asked, isEmpty);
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
}
