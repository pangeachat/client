import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/utils/error_handler.dart';

MatrixException _refusal(String control) => MatrixException.fromJson({
  'errcode': 'M_FORBIDDEN',
  'error': 'Not allowed by the course that manages this account',
  'org.pangea.control': control,
});

/// CLIENT-F8E: a Protected course's control refusing an action is the
/// product working, already shown to the learner, so it is not sent to
/// Sentry. A refusal because the server could not read the controls
/// (`unavailable`) is a failure, and other M_FORBIDDENs are still reported.
void main() {
  test('a control refusal is not reported', () {
    for (final control in [
      'outside.other_courses',
      'outside.dms',
      'in_course.calls',
    ]) {
      expect(ErrorHandler.shouldReport(_refusal(control)), isFalse);
    }
  });

  test(
    'an unavailable or unknown refusal and a plain M_FORBIDDEN are reported',
    () {
      expect(ErrorHandler.shouldReport(_refusal('unavailable')), isTrue);
      expect(ErrorHandler.shouldReport(_refusal('outside.unknown')), isTrue);
      expect(
        ErrorHandler.shouldReport(
          MatrixException.fromJson({
            'errcode': 'M_FORBIDDEN',
            'error': 'You are not allowed to send messages here',
          }),
        ),
        isTrue,
      );
    },
  );
}
