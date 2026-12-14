import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';

/// The body Synapse sends when a Protected course's control refuses an action
/// (synapse-pangea-chat student_invitations/controls.py): `M_FORBIDDEN` with
/// the refusing control. A refused direct invite keeps Synapse core's own
/// `error` text, which the app must never show.
MatrixException refusal(String control) => MatrixException.fromJson({
  'errcode': 'M_FORBIDDEN',
  'error': 'Invites have been disabled on this server',
  'org.pangea.control': control,
});

void main() {
  late L10n l10n;

  setUpAll(() async {
    l10n = await lookupL10n(const Locale('en'));
  });

  String? messageFor(Object error) =>
      ProtectedRefusal.fromError(error)?.message(l10n, viewer: null);

  group('ProtectedRefusal.fromError', () {
    test('reads the control from a refusal', () {
      expect(
        ProtectedRefusal.fromError(refusal('outside.dms'))?.control,
        'outside.dms',
      );
    });

    test('an M_FORBIDDEN without a control is not a refusal', () {
      final permissionDenied = MatrixException.fromJson({
        'errcode': 'M_FORBIDDEN',
        'error': 'You are not allowed to send messages here',
      });
      expect(ProtectedRefusal.fromError(permissionDenied), isNull);
    });

    test('a control on another errcode is not a refusal', () {
      final other = MatrixException.fromJson({
        'errcode': 'M_UNKNOWN',
        'error': 'x',
        'org.pangea.control': 'outside.dms',
      });
      expect(ProtectedRefusal.fromError(other), isNull);
    });

    test('a non-string control is not a refusal', () {
      final other = MatrixException.fromJson({
        'errcode': 'M_FORBIDDEN',
        'error': 'x',
        'org.pangea.control': 3,
      });
      expect(ProtectedRefusal.fromError(other), isNull);
    });

    test('anything other than a MatrixException is not a refusal', () {
      expect(ProtectedRefusal.fromError(Exception('outside.dms')), isNull);
    });
  });

  group('ProtectedRefusal.message', () {
    test('outside the course names what is off and where', () {
      expect(
        messageFor(refusal('outside.dms')),
        'Messages outside this course are turned off.',
      );
      expect(
        messageFor(refusal('outside.calls')),
        'Calls outside this course are turned off.',
      );
      expect(
        messageFor(refusal('outside.other_courses')),
        'Joining other courses is turned off.',
      );
    });

    test('inside the course drops "outside this course"', () {
      expect(messageFor(refusal('in_course.dms')), 'Messages are turned off.');
      expect(messageFor(refusal('in_course.calls')), 'Calls are turned off.');
      expect(
        messageFor(refusal('in_course.other_courses')),
        'Course chats and sessions are turned off.',
      );
    });

    test('images and videos off says where, as messages do', () {
      expect(
        messageFor(refusal('outside.media')),
        'Images and videos outside this course are turned off.',
      );
      expect(
        messageFor(refusal('in_course.media')),
        'Images and videos are turned off.',
      );
      expect(ProtectedRefusal('outside.media').isDecision, isTrue);
      expect(ProtectedRefusal('in_course.media').isDecision, isTrue);
      expect(ProtectedRefusal('media').isDecision, isFalse);
    });

    test('unavailable asks to try again later', () {
      expect(
        messageFor(refusal('unavailable')),
        "This isn't available right now, try again later.",
      );
    });

    test('never shows the server text, even for an unknown control', () {
      final message = messageFor(refusal('outside.something_new'));
      expect(message, isNot(contains('disabled on this server')));
      expect(message, "This isn't available right now, try again later.");
    });
  });

  group('ProtectedRefusal.exceptionFromBody', () {
    test('a refusal body becomes the refusal', () {
      final error = ProtectedRefusal.exceptionFromBody(
        '{"errcode":"M_FORBIDDEN","error":"x","org.pangea.control":"unavailable"}',
      );
      expect(ProtectedRefusal.fromError(error)?.control, 'unavailable');
    });

    test('any other body is not one', () {
      expect(
        ProtectedRefusal.exceptionFromBody(
          '{"errcode":"M_FORBIDDEN","error":"Forbidden"}',
        ),
        isNull,
      );
      expect(ProtectedRefusal.exceptionFromBody('<html>'), isNull);
      expect(ProtectedRefusal.exceptionFromBody('[1]'), isNull);
    });

    test('a body whose fields have other types is not one', () {
      expect(
        ProtectedRefusal.exceptionFromBody(
          '{"errcode":403,"org.pangea.control":"unavailable"}',
        ),
        isNull,
      );
      expect(
        ProtectedRefusal.exceptionFromBody(
          '{"errcode":"M_FORBIDDEN","org.pangea.control":7}',
        ),
        isNull,
      );
    });
  });

  group('someone no course manages', () {
    const outsider = '@outsider:x';
    const student = '@student:x';

    setUp(() {
      ProtectedCourseStatusStore.instance
        ..clear()
        ..debugSet(outsider, const ProtectedCourseStatus())
        ..debugSet(
          student,
          const ProtectedCourseStatus(managedBy: ['!course:x']),
        );
    });

    tearDown(ProtectedCourseStatusStore.instance.clear);

    String? to(String viewer, String control) => ProtectedRefusal.fromError(
      refusal(control),
    )?.message(l10n, viewer: viewer);

    test("reads the other person's teacher's control", () {
      expect(
        to(outsider, 'outside.dms'),
        "Messages are turned off for this person.",
      );
      expect(
        to(outsider, 'in_course.dms'),
        "Messages are turned off for this person.",
      );
      expect(
        to(outsider, 'outside.calls'),
        "Calls are turned off for this person.",
      );
      expect(
        to(outsider, 'outside.other_courses'),
        "Joining other courses is turned off for this person.",
      );
      expect(
        to(outsider, 'unavailable'),
        "This isn't available right now, try again later.",
      );
    });

    test('the managed student reads their own teacher\'s', () {
      expect(
        to(student, 'outside.dms'),
        'Messages outside this course are turned off.',
      );
    });
  });

  test('every control reads its own sentence, for you and for them', () {
    const expected = {
      ('outside.dms', 'you'): 'Messages outside this course are turned off.',
      ('outside.calls', 'you'): 'Calls outside this course are turned off.',
      ('outside.other_courses', 'you'): 'Joining other courses is turned off.',
      ('in_course.dms', 'you'): 'Messages are turned off.',
      ('in_course.calls', 'you'): 'Calls are turned off.',
      ('in_course.other_courses', 'you'):
          'Course chats and sessions are turned off.',
      ('outside.dms', 'them'): "Messages are turned off for this person.",
      ('outside.calls', 'them'): "Calls are turned off for this person.",
      ('outside.other_courses', 'them'):
          "Joining other courses is turned off for this person.",
      ('in_course.dms', 'them'): "Messages are turned off for this person.",
      ('in_course.calls', 'them'): "Calls are turned off for this person.",
      ('in_course.other_courses', 'them'):
          "Course chats and sessions are turned off for this person.",
      ('unavailable', 'you'):
          "This isn't available right now, try again later.",
      ('unavailable', 'them'):
          "This isn't available right now, try again later.",
    };
    for (final MapEntry(key: (control, by), value: sentence)
        in expected.entries) {
      final error = MatrixException.fromJson({
        'errcode': 'M_FORBIDDEN',
        'error': 'Invites have been disabled on this server',
        'org.pangea.control': control,
        'org.pangea.control_by': by,
      });
      expect(
        ProtectedRefusal.fromError(error)?.message(l10n, viewer: null),
        sentence,
        reason: '$control / $by',
      );
    }
  });

  group('a suspended account', () {
    const viewer = '@s:x';
    tearDown(ProtectedCourseStatusStore.instance.clear);

    test("Synapse's M_USER_SUSPENDED reads as the suspension", () {
      final error = MatrixException.fromJson({
        'errcode': 'M_USER_SUSPENDED',
        'error': 'Your account has been suspended',
      });
      final refusal = ProtectedRefusal.fromError(error);
      expect(refusal?.control, ProtectedRefusal.suspended);
      expect(refusal?.isDecision, isTrue);
    });

    test("choreo's 403 account_suspended reads as the suspension", () {
      final error = PangeaHttpException(
        statusCode: 403,
        method: 'POST',
        path: '/choreo/x',
        detail: 'account_suspended',
      );
      expect(
        ProtectedRefusal.fromError(error)?.control,
        ProtectedRefusal.suspended,
      );
      final other = PangeaHttpException(
        statusCode: 503,
        method: 'POST',
        path: '/choreo/x',
        detail: 'suspension_indeterminate',
      );
      expect(ProtectedRefusal.fromError(other), isNull);
    });

    test('names Pangea when its team suspended the account', () {
      ProtectedCourseStatusStore.instance.debugSet(
        viewer,
        ProtectedCourseStatus.fromJson({
          'suspension': {'suspended': true, 'room_id': null},
        }),
      );
      expect(
        const ProtectedRefusal(
          ProtectedRefusal.suspended,
        ).message(l10n, viewer: viewer),
        l10n.accountPausedByPangea,
      );
    });

    test('a course the app has not loaded reads as "your course"', () {
      ProtectedCourseStatusStore.instance.debugSet(
        viewer,
        ProtectedCourseStatus.fromJson({
          'suspension': {'suspended': true, 'room_id': '!c:x'},
        }),
      );
      expect(
        const ProtectedRefusal(
          ProtectedRefusal.suspended,
        ).message(l10n, viewer: viewer),
        l10n.accountPausedByYourCourse,
      );
    });

    test('before /mine says, reads as "your course"', () {
      expect(
        const ProtectedRefusal(
          ProtectedRefusal.suspended,
        ).message(l10n, viewer: viewer),
        l10n.accountPausedByYourCourse,
      );
    });
  });
}
