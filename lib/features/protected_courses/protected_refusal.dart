import 'dart:convert';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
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

  /// A Synapse module route answered outside the SDK: its body as the
  /// [MatrixException] the rest of the app reads refusals from, when it is a
  /// refusal; null otherwise, and the caller raises its own failure.
  static MatrixException? exceptionFromBody(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map<String, Object?>) return null;
      final error = MatrixException.fromJson(json);
      return fromError(error) == null ? null : error;
    } on FormatException {
      // silent-ok: a body that is not JSON is no refusal; the caller raises
      // its own failure for it.
      return null;
    }
  }

  static ProtectedRefusal? fromError(Object? error) {
    if (error is! MatrixException || error.error != MatrixError.M_FORBIDDEN) {
      return null;
    }
    final control = error.raw[controlField];
    if (control is! String) return null;
    return ProtectedRefusal(control);
  }

  /// The refusal in the app language, for the account [viewer] that met it.
  /// The managed student reads their teacher's control: outside the course
  /// names where, inside it ends at what is off (the dashboard's control
  /// names). Someone no course manages was refused because the OTHER person
  /// is managed, so they read that person's teacher's. Until `/mine` has been
  /// read the student's wording is used. A control this client does not know
  /// reads as unavailable rather than the server's text.
  String message(L10n l10n, {required String? viewer}) {
    if (control == 'unavailable') return l10n.protectedUnavailable;
    final outsider =
        ProtectedCourseStatusStore.instance.isManaged(viewer) == false;
    return switch (control) {
      'outside.dms' ||
      'in_course.dms' when outsider => l10n.protectedRefusedTheirMessages,
      'outside.calls' ||
      'in_course.calls' when outsider => l10n.protectedRefusedTheirCalls,
      'outside.other_courses' || 'in_course.other_courses' when outsider =>
        l10n.protectedRefusedTheirCourses,
      'outside.dms' => l10n.protectedRefusedMessagesOutside,
      'outside.calls' => l10n.protectedRefusedCallsOutside,
      'outside.other_courses' => l10n.protectedRefusedCoursesOutside,
      'in_course.dms' => l10n.protectedRefusedMessages,
      'in_course.calls' => l10n.protectedRefusedCalls,
      'in_course.other_courses' => l10n.protectedRefusedCourseChats,
      _ => l10n.protectedUnavailable,
    };
  }
}
