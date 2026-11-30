import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';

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
      ProtectedRefusal.fromError(error)?.message(l10n);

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
        'Your teacher has turned off messages outside this course.',
      );
      expect(
        messageFor(refusal('outside.calls')),
        'Your teacher has turned off calls outside this course.',
      );
      expect(
        messageFor(refusal('outside.other_courses')),
        'Your teacher has turned off joining other courses outside this course.',
      );
    });

    test('inside the course drops "outside this course"', () {
      expect(
        messageFor(refusal('in_course.dms')),
        'Your teacher has turned off messages.',
      );
      expect(
        messageFor(refusal('in_course.calls')),
        'Your teacher has turned off calls.',
      );
      expect(
        messageFor(refusal('in_course.other_courses')),
        'Your teacher has turned off joining other courses.',
      );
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
  });
}
