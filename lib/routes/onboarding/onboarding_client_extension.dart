import 'dart:async';

import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/user/server_account_data_extension.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/spaces/client_spaces_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/onboarding/course_not_in_room_exception.dart';
import 'package:fluffychat/routes/onboarding/onboarding_settings_model.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';

extension OnboardingClientExtension on Client {
  OnboardingSettingsModel get _onboardingSettingsModel {
    final entry = accountData[PangeaEventTypes.onboardingSettings];
    if (entry != null) {
      return OnboardingSettingsModel.fromJson(entry.content);
    }
    return OnboardingSettingsModel(showedTrialPage: false);
  }

  bool get showedTrialPage => _onboardingSettingsModel.showedTrialPage;

  /// This account's saved settings, read from this client's own account data
  /// rather than the process-wide profile cache, which belongs to whichever
  /// account is foregrounded.
  UserSettings? get savedUserSettings => Profile.fromAccountData(
    accountData[UserConstants.userProfile]?.content,
  )?.userSettings;

  /// The role this account chose in an earlier onboarding, so a restarted
  /// onboarding resumes on the same path.
  UserType? get selfIdentifiedRole => savedUserSettings?.selfIdentifiedRole;

  Map<String, Object?> get _progress =>
      accountData[PangeaEventTypes.onboardingProgress]?.content ?? const {};

  /// Reads from the server what a mark is decided and built from, when this
  /// device's copy lacks it. Each mark replaces the whole progress record, and
  /// a copy missing it, or missing the saved L2, wrote a started mark over an
  /// account past onboarding and sent it back there on every start (#10068).
  /// Throws, and so refuses the mark, when the server cannot be read.
  Future<void> _readMarkInputs() async {
    await readMissingAccountData(PangeaEventTypes.onboardingProgress);
    await readMissingAccountData(UserConstants.userProfile);
  }

  /// The account whose onboarding reached its end on this client in this
  /// session, whether or not the finished mark has saved yet.
  static final Expando<String> _finishedHere = Expando();

  /// The account that opened a run of the onboarding pages on this client in
  /// this session, whether or not the started mark has saved yet.
  static final Expando<String> _startedHere = Expando();

  /// Whether this account started an onboarding run and has not finished it,
  /// so it is sent back to onboarding. An account with neither mark predates
  /// the marks and counts as finished (onboarding.instructions.md § What
  /// onboarding reads and saves).
  bool get onboardingUnfinished =>
      _progress['started'] == true &&
      _progress['finished'] != true &&
      _finishedHere[this] != userID;

  /// The account whose teacher set-up ran on this client in this session.
  static final Expando<String> _teacherSetUpHere = Expando();

  /// Whether this account teaches, as an admin of a course or by the role it
  /// chose, and so never sees the onboarding pages
  /// (onboarding.instructions.md): the set-up page takes its answers from its
  /// courses, and the app asks for a language they don't give
  /// (TeacherLanguagePrompt). A run of the pages opened in this session goes
  /// on, so a new teacher who picks the role there finishes them.
  bool get skipsOnboardingAsTeacher =>
      _startedHere[this] != userID &&
      (selfIdentifiedRole == UserType.teacher || taughtCourses.isNotEmpty);

  /// Whether this account's teacher set-up ran in this session, so it is let
  /// into the app even with no L2 yet; a new session sets it up again, which
  /// tries its courses again. Never so on a client nobody is signed in to.
  bool get teacherSetUpHere =>
      userID != null && _teacherSetUpHere[this] == userID;

  void markTeacherSetUpHere() => _teacherSetUpHere[this] = userID;

  /// Saves an onboarding mark of this account without holding the person up:
  /// a failed one is reported, the start mark's run then finishes with its L2
  /// as runs before the marks did, and an unsaved finished mark resumes
  /// onboarding on the next app open.
  Future<void> saveOnboardingMark(String mark, Future<void> write) async {
    try {
      await write;
    } catch (e, s) {
      // silent-ok: a save cut off by logging out of this account has nothing
      // left to save to (repos-and-error-handling.instructions.md).
      if (!isLogged()) return;
      ErrorHandler.logError(e: e, s: s, data: {'mark': mark});
    }
  }

  /// Marks a run of the pages opened in this session, and saves the started
  /// mark for an account with no marks and no L2. An account that saved its
  /// L2 before the marks existed finished onboarding then.
  Future<void> markOnboardingStarted() async {
    _startedHere[this] = userID;
    await _readMarkInputs();
    if (_progress.isNotEmpty || savedUserSettings?.targetLanguage != null) {
      return;
    }
    await setAccountData(userID!, PangeaEventTypes.onboardingProgress, {
      ..._progress,
      'started': true,
    });
  }

  /// Whether this run's name and picture are saved, so a resumed run opens
  /// past the profile page.
  bool get onboardingProfileSaved => _progress['profile_saved'] == true;

  /// Marks the profile page saved. Carries the started mark: Next can come
  /// before that write is back in sync, and this write would overwrite it. An
  /// account that saved its L2 before the marks existed is not in a marked run.
  Future<void> markOnboardingProfileSaved() async {
    if (onboardingProfileSaved) return;
    await _readMarkInputs();
    if (onboardingProfileSaved) return;
    if (_progress['started'] != true &&
        savedUserSettings?.targetLanguage != null) {
      return;
    }
    await setAccountData(userID!, PangeaEventTypes.onboardingProgress, {
      ..._progress,
      'started': true,
      'profile_saved': true,
    });
  }

  /// Whether this run's level is saved, so a resumed run opens past the level
  /// page.
  bool get onboardingLevelSaved => _progress['level_saved'] == true;

  /// Marks the level saved, for a run that has started. The profile has a
  /// default level, so the level itself can't say whether one was chosen.
  Future<void> markOnboardingLevelSaved() async {
    if (onboardingLevelSaved) return;
    await _readMarkInputs();
    if (onboardingLevelSaved || _progress['started'] != true) return;
    await setAccountData(userID!, PangeaEventTypes.onboardingProgress, {
      ..._progress,
      'level_saved': true,
    });
  }

  /// Marks the run finished. The person is let into the app at once, before
  /// the write lands or even if it fails, so a failed save never keeps them in
  /// onboarding; an unsaved mark resumes it on the next app open.
  Future<void> markOnboardingFinished() async {
    _finishedHere[this] = userID;
    await _readMarkInputs();
    await setAccountData(userID!, PangeaEventTypes.onboardingProgress, {
      ..._progress,
      'finished': true,
    });
  }

  Future<void> _setOnboardingSettings(OnboardingSettingsModel update) async {
    await setAccountData(
      userID!,
      PangeaEventTypes.onboardingSettings,
      update.toJson(),
    );
  }

  Future<void> setShowedTrialPage() => _setOnboardingSettings(
    _onboardingSettingsModel.copyWith(showedTrialPage: true),
  );

  /// The course id of the joined room [roomId], waiting up to [wait] for the
  /// room and its course plan to sync. Throws [CourseNotInRoomException],
  /// which says what was missing, when they do not arrive.
  Future<String> getCourseIdByRoomId(
    String roomId, {
    Duration wait = const Duration(seconds: 10),
  }) async {
    // Wait for the course plan, not just the membership: a space's initial
    // state syncs event by event, so a just-claimed course can show the
    // user as joined before its course plan arrives (#9368).
    bool hasCourse() {
      final room = getRoomById(roomId);
      return room?.membership == Membership.join && room?.coursePlan != null;
    }

    final waited = !hasCourse();
    if (waited) {
      try {
        await onSync.stream.firstWhere((_) => hasCourse()).timeout(wait);
      } catch (e) {
        if (e is! TimeoutException) rethrow;
      }
    }

    final room = getRoomById(roomId);
    if (room?.coursePlan == null) {
      throw CourseNotInRoomException(
        roomId: roomId,
        room: room,
        waited: waited,
      );
    }

    return room!.coursePlan!.uuid;
  }
}
