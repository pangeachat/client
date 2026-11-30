import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';

/// An action a Protected course's controls refused: an `M_FORBIDDEN` that
/// names the refusing control, as `<group>.<control>` or `unavailable`
/// (managed-accounts.instructions.md; synapse-pangea-chat
/// student_invitations/controls.py). The server's own `error` text is never
/// shown: on a refused invite it is Synapse core's "Invites have been
/// disabled on this server", which is not what happened.
class ProtectedRefusal {
  static const String controlField = 'org.pangea.control';

  final String control;

  const ProtectedRefusal(this.control);

  static ProtectedRefusal? fromError(Object? error) {
    if (error is! MatrixException || error.error != MatrixError.M_FORBIDDEN) {
      return null;
    }
    final control = error.raw[controlField];
    if (control is! String) return null;
    return ProtectedRefusal(control);
  }

  /// The refusal in the learner's app language. Outside the course names
  /// where; inside it the sentence ends at what is off. A control this client
  /// does not know reads as unavailable rather than the server's text.
  String message(L10n l10n) => switch (control) {
    'outside.dms' => l10n.protectedRefusedMessagesOutside,
    'outside.calls' => l10n.protectedRefusedCallsOutside,
    'outside.other_courses' => l10n.protectedRefusedCoursesOutside,
    'in_course.dms' => l10n.protectedRefusedMessages,
    'in_course.calls' => l10n.protectedRefusedCalls,
    'in_course.other_courses' => l10n.protectedRefusedCourses,
    _ => l10n.protectedUnavailable,
  };
}
