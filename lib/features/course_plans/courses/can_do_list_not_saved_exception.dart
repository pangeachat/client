import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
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
  notAdmin;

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
    CanDoListNotSavedReason.questGone => l10n.errorTryAgainLater,
    _ => switch (save) {
      CanDoListSave.newCourse => l10n.courseCanDoListNotSaved,
      CanDoListSave.newPlan => l10n.coursePlanNotChanged,
    },
  };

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
