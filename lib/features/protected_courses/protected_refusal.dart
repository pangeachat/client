import 'dart:convert';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';

/// An action a Protected course's controls refused: an `M_FORBIDDEN` that
/// names the refusing control, as `<group>.<control>` or `unavailable`
/// (managed-accounts.instructions.md; synapse-pangea-chat
/// student_invitations/controls.py). The server's own `error` text is never
/// shown: on a refused invite it is Synapse core's "Invites have been
/// disabled on this server", which is not what happened.
class ProtectedRefusal {
  static const String controlField = 'org.pangea.control';

  static const String controlByField = 'org.pangea.control_by';

  /// The control a refusal names when the server could not read the
  /// controls: a failure, not a decision.
  static const String unavailable = 'unavailable';

  /// Not a course control: the account is suspended
  /// (managed-accounts.instructions.md, "Suspending an account"). Synapse
  /// refuses a suspended account's action with [userSuspendedErrcode]
  /// (MSC3823), and the choreographer its AI tools with a 403
  /// [accountSuspendedDetail]; both read as this refusal, so every place
  /// that says why a control refused says the one paused line instead of a
  /// generic error.
  static const String suspended = 'suspended';

  static const String userSuspendedErrcode = 'M_USER_SUSPENDED';

  static const String accountSuspendedDetail = 'account_suspended';

  /// The controls a course decides with (`<group>.<name>`): a refusal naming
  /// one is the product working. Anything else, `unavailable` included, is a
  /// failure.
  static const Set<String> decisions = {
    'in_course.other_courses',
    'in_course.dms',
    'in_course.calls',
    'outside.other_courses',
    'outside.dms',
    'outside.calls',
    'in_course.media',
    'outside.media',
    suspended,
  };

  /// Whether a course's control decided this refusal, as opposed to the
  /// server failing to decide.
  bool get isDecision => decisions.contains(control);

  final String control;

  /// Whose teacher's control refused: `you` (the account that met it) or
  /// `them` (the other person). Null when the server did not say.
  final String? controlBy;

  /// The courses that own the room the action was in, when the client knows
  /// them: an `in_course` control is one course's, so only its owner's
  /// setters can be named for it.
  final Set<String> courseIds;

  const ProtectedRefusal(
    this.control, {
    this.controlBy,
    this.courseIds = const {},
  });

  /// A Synapse module route answered outside the SDK: its body as the
  /// [MatrixException] the rest of the app reads refusals from, when it is a
  /// refusal; null otherwise, and the caller raises its own failure.
  static MatrixException? exceptionFromBody(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map<String, Object?>) return null;
      // Checked on the raw body first, so a body whose fields have other
      // types is no refusal and falls to the caller's typed failure.
      if (json['errcode'] != 'M_FORBIDDEN' || json[controlField] is! String) {
        return null;
      }
      final error = MatrixException.fromJson(json);
      return fromError(error) == null ? null : error;
    } on FormatException {
      // silent-ok: a body that is not JSON is no refusal; the caller raises
      // its own failure for it.
      return null;
    }
  }

  /// [courseIds] are the courses owning the room the action was in, when the
  /// caller has it, so an in-course refusal can name who set its course's controls.
  static ProtectedRefusal? fromError(
    Object? error, {
    Set<String> courseIds = const {},
  }) {
    if (error is PangeaHttpException) {
      return error.statusCode == 403 && error.detail == accountSuspendedDetail
          ? const ProtectedRefusal(suspended)
          : null;
    }
    if (error is! MatrixException) return null;
    if (error.errcode == userSuspendedErrcode) {
      return const ProtectedRefusal(suspended);
    }
    if (error.error != MatrixError.M_FORBIDDEN) return null;
    final control = error.raw[controlField];
    if (control is! String) return null;
    final by = error.raw[controlByField];
    return ProtectedRefusal(
      control,
      controlBy: by is String ? by : null,
      courseIds: courseIds,
    );
  }

  /// The refusal in the app language, for the account [viewer] that met it.
  /// The sentence says what is turned off, then which teacher set it when
  /// the viewer's own course did and the app knows who they are (the managed
  /// page lists the same names). Whoever's course refused, as the server
  /// says ([controlBy]): `you` reads "Messages ... are turned off." (outside
  /// the course naming where, inside ending at what is off, as the dashboard
  /// names the controls); `them` adds "for this person". A student in
  /// two courses can be refused by the other person's teacher though they are
  /// managed too, so only when the server does not say does the viewer's own
  /// management decide: someone no course manages reads the other person's
  /// teacher, and until `/mine` has been read the student's wording is used.
  /// A control this client does not know reads as unavailable rather than
  /// the server's text.
  String message(L10n l10n, {required String? viewer}) {
    if (control == suspended) return _paused(l10n, viewer);
    final what = _what(l10n, viewer: viewer);
    final teacher = _ownSetters(viewer);
    return teacher == null ? what : l10n.protectedRefusedSetBy(what, teacher);
  }

  /// The teacher who set the control that refused the viewer: only when
  /// the viewer's own course decided (not the other person's, whose teacher
  /// the app cannot name), and the control is one a course decides with.
  String? _ownSetters(String? viewer) {
    final parts = control.split('.');
    if (!isDecision || parts.length != 2 || controlBy != 'you') return null;
    final store = ProtectedCourseStatusStore.instance;
    final status = store.statusOf(viewer);
    if (status == null || status.managedBy.isEmpty) return null;
    // An outside control is the strictest of the managing courses', so each
    // course that turned it off is named. An in-course control is the room's
    // own course's: only that course's setter, and none when the client
    // does not know which course the action was in.
    final inCourse = parts[0] == ProtectedControls.inCourse;
    if (inCourse && courseIds.isEmpty) return null;
    final deciding = status.courses
        .where(
          (c) =>
              !c.isAdmin &&
              c.allows(parts[0], parts[1]) == false &&
              (!inCourse || courseIds.contains(c.roomId)),
        )
        .map((c) => c.roomId)
        .toList();
    if (deciding.isEmpty) return null;
    // One teacher is named: when several courses refused, only if they were
    // all set by the same one, and not at all if any setter is unknown.
    final setters = [
      for (final roomId in deciding) store.setterOf(viewer, roomId),
    ];
    final first = setters.first;
    return first != null && setters.every((s) => s?.id == first.id)
        ? first.name
        : null;
  }

  /// The one paused line: who paused the account (the course, by name when
  /// the app has it, or Pangea) and who to ask (its admins, or support).
  /// Before `/mine` says the account is suspended, the course wording is
  /// used and `/mine` is read again, so the rest of the app follows.
  String _paused(L10n l10n, String? viewer) {
    final store = ProtectedCourseStatusStore.instance;
    final suspension = store.statusOf(viewer)?.suspension;
    if (suspension?.suspended != true) {
      store.refreshFor(viewer);
      return l10n.accountPausedByYourCourse;
    }
    if (suspension!.byPangea) return l10n.accountPausedByPangea;
    final roomId = suspension.roomId;
    final name = roomId == null ? null : store.roomName(viewer, roomId);
    return name == null
        ? l10n.accountPausedByYourCourse
        : l10n.accountPausedByCourse(name);
  }

  String _what(L10n l10n, {required String? viewer}) {
    if (control == unavailable) return l10n.protectedUnavailable;
    final outsider = switch (controlBy) {
      'them' => true,
      'you' => false,
      _ => ProtectedCourseStatusStore.instance.isManaged(viewer) == false,
    };
    return switch ((control, outsider)) {
      // Only the sender's own course decides images and videos.
      ('outside.media', _) => l10n.protectedRefusedMediaOutside,
      ('in_course.media', _) => l10n.protectedRefusedMedia,
      ('outside.dms', false) => l10n.protectedRefusedMessagesOutside,
      ('outside.calls', false) => l10n.protectedRefusedCallsOutside,
      ('outside.other_courses', false) => l10n.protectedRefusedCoursesOutside,
      ('in_course.dms', false) => l10n.protectedRefusedMessages,
      ('in_course.calls', false) => l10n.protectedRefusedCalls,
      ('in_course.other_courses', false) => l10n.protectedRefusedCourseChats,
      ('outside.dms' || 'in_course.dms', true) =>
        l10n.protectedRefusedTheirMessages,
      ('outside.calls' || 'in_course.calls', true) =>
        l10n.protectedRefusedTheirCalls,
      ('outside.other_courses', true) => l10n.protectedRefusedTheirCourses,
      ('in_course.other_courses', true) =>
        l10n.protectedRefusedTheirCourseChats,
      _ => l10n.protectedUnavailable,
    };
  }
}
