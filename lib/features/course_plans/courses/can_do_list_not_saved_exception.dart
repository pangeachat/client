import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/self_describing_error.dart';

/// The change that needed the course's own Can-Do list saved.
enum CanDoListSave {
  /// A course was just created from a quest.
  newCourse,

  /// "Add course plan" gave an existing course a quest.
  newPlan,
}

/// Why a course's own Can-Do list was not saved.
enum CanDoListNotSavedReason {
  /// The CMS says the quest is gone, so trying again cannot help.
  questGone,

  /// The server asked the app to slow down. Its pause lasts longer than the
  /// read waits ([RateLimitPause]).
  rateLimited,

  /// The quest's list could not be read: no answer in time, no connection, or
  /// a server error, after the read's retries.
  readFailed,

  /// The list was read, but writing it to the course failed.
  writeFailed,

  /// The course was not in this device's sync yet.
  courseNotSynced,

  /// This account is not the course's admin, and only an admin's list counts.
  notAdmin,

  /// The server could not be asked whether the course already has a list, so
  /// nothing was written over what may be there (client#10346).
  listUnconfirmed,

  /// The course has a list the app cannot read, damaged or emptied, and one
  /// is never built over it on the same quest.
  listUnreadable,

  /// The course's list is in a format newer than this build reads; an older
  /// build never writes over it.
  listNewerFormat;

  /// The reason a failed read of the quest's list gives.
  static CanDoListNotSavedReason ofReadFailure(Object error) {
    if (error is MissingQuestException) return questGone;
    if (RateLimitPause.isRateLimited(error)) return rateLimited;
    return readFailed;
  }
}

/// A course was left without the Can-Do list it should have: a course never
/// shows its quest in place of its own list (content-lifecycle doc).
///
/// Nothing was cleared: a new course has no list yet, and a course that got a
/// new plan keeps its old list. The screen that started the change shows this
/// error, and the admin can try again from there.
class CanDoListNotSavedException implements SelfDescribingError {
  const CanDoListNotSavedException({
    required this.save,
    required this.reason,
    required this.roomId,
    required this.questId,
    this.cause,
  });

  final CanDoListSave save;
  final CanDoListNotSavedReason reason;
  final String roomId;
  final String questId;

  /// The failure underneath, when there is one.
  final Object? cause;

  /// What the admin is told. A throttle and a quest that is gone each have
  /// their own remedy; every other failure is one that trying again can fix.
  String message(L10n l10n) => switch (reason) {
    CanDoListNotSavedReason.rateLimited => l10n.errorRateLimited,
    CanDoListNotSavedReason.questGone => l10n.missingCourseOutline,
    CanDoListNotSavedReason.listUnconfirmed => l10n.courseCanDoListUnavailable(
      CanDoTerm.singular,
    ),
    CanDoListNotSavedReason.listUnreadable => l10n.courseCanDoListUnreadable(
      CanDoTerm.singular,
    ),
    CanDoListNotSavedReason.listNewerFormat => l10n.courseCanDoListNewerFormat(
      CanDoTerm.singular,
    ),
    // The new plan's list is saved only after the plan, so the plan changed.
    CanDoListNotSavedReason.writeFailed when save == CanDoListSave.newPlan =>
      l10n.coursePlanSavedCanDoListNotSaved(CanDoTerm.singular),
    _ => switch (save) {
      CanDoListSave.newCourse => l10n.courseCanDoListNotSaved(
        CanDoTerm.singular,
      ),
      CanDoListSave.newPlan => l10n.coursePlanNotChanged,
    },
  };

  /// A new course left without its list, and a list that failed to save after
  /// the plan changed, are errors whatever the cause. A new plan whose list
  /// could not be read changed nothing: the read was already reported, at its
  /// own level, so this report keeps that level.
  ///
  /// A list left alone because the server could not be asked, or because it
  /// is newer than this build, lost nothing: a warning. The failed ask was
  /// reported where it failed.
  @override
  SentryLevel? get reportLevel =>
      reason == CanDoListNotSavedReason.listUnconfirmed ||
          reason == CanDoListNotSavedReason.listUnreadable ||
          reason == CanDoListNotSavedReason.listNewerFormat
      ? SentryLevel.warning
      : save == CanDoListSave.newPlan &&
            reason != CanDoListNotSavedReason.writeFailed &&
            cause != null
      ? PangeaHttpException.severityOf(cause)
      : SentryLevel.error;

  @override
  Map<String, dynamic> get reportData => {
    'room_id': roomId,
    'quest_id': questId,
    if (cause != null) 'cause': '$cause',
  };

  /// The title of the report, so it names no room or quest.
  @override
  String toString() =>
      'CanDoListNotSavedException: ${save.name} ${reason.name}';
}
