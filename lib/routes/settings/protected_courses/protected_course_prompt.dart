import 'dart:async';

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/course_chats_notice_repo.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/run_when_unblocked.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/pangea/spaces/public_course_extension.dart';
import 'package:fluffychat/pangea/spaces/space_gone_gate.dart';
import 'package:fluffychat/routes/settings/protected_courses/graduation_sheet.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_name.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Headless shell resident that tells a student about each unseen graduation
/// and asks about each Protected course that asked to manage their account
/// (managed-accounts.instructions.md): when the app opens, and again whenever
/// a sync may have changed it (a course turned Protected, a graduation, the
/// student joining or leaving a course). Each one is shown once a session; a
/// dialog closed without an answer is asked again the next time the app opens.
class ProtectedCoursePrompt extends StatefulWidget {
  const ProtectedCoursePrompt({super.key});

  @override
  State<ProtectedCoursePrompt> createState() => _ProtectedCoursePromptState();
}

class _ProtectedCoursePromptState extends State<ProtectedCoursePrompt> {
  RunWhenUnblocked? _gate;
  StreamSubscription<SyncUpdate>? _syncs;
  Client? _client;

  /// Graduations and asks already queued this session, by room.
  final Set<String> _queued = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _gate?.dispose();
    _syncs?.cancel();
    ProtectedCourseStatusStore.instance.removeListener(_onStatus);
    super.dispose();
  }

  /// Gives way to a tutorial that is running or queued, then shows once it
  /// ends. Not to one merely unseen: the world-map tour starts only on the
  /// bare map, so a student who stays in their course would never be asked.
  /// A tutorial due while a dialog is open does not start over it (the
  /// overlay controller refuses a launch under a modal).
  bool get _tutorialRunning => !MatrixState.tutorialOverlayController.isIdle;

  /// One dialog at a time: a tutorial running, or another dialog open (the
  /// app-download suggestion, a course's own notice), is waited for.
  bool get _mustWait => _tutorialRunning || OpenDialogs.instance.any;

  Future<void> _start() async {
    // After the first sync, so course names are the rooms' own and the
    // tutorial seen-flags are the account's.
    await TutorialSeenBackfill.instance.ensureResolved();
    if (!mounted) return;
    final client = _client = Matrix.of(context).client;
    final userId = client.userID;
    if (userId == null) return;
    _syncs = client.onSync.stream
        .where(
          (update) => touchesProtectedStatus(
            update,
            userId,
            (roomId) => client.getRoomById(roomId)?.isSpace,
          ),
        )
        .listen((_) => _refresh());
    // Every read lands in the store, whoever asked for it, so the prompt
    // queues from there: a read that ran behind another one is not lost.
    ProtectedCourseStatusStore.instance.addListener(_onStatus);
    await _refresh();
  }

  Future<void> _refresh() async {
    final client = _client;
    if (client == null || !mounted) return;
    try {
      await ProtectedCourseStatusStore.instance.refresh(client);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  Future<void> _onStatus() async {
    final client = _client;
    if (client == null || !mounted) return;
    final userId = client.userID!;
    final status = ProtectedCourseStatusStore.instance.statusOf(userId);
    if (status == null) return;
    // Read from the state, not from the leaves the turn-off made, so a turn-off
    // that happened while the app was closed is told too.
    if (status.courseChatsAllowed == false && status.managedBy.isNotEmpty) {
      _courseChatsTurnedOff();
    } else if (status.courseChatsAllowed == true || status.managedBy.isEmpty) {
      // Not awaited: the asks and graduations below never wait on storage.
      unawaited(
        CourseChatsNoticeRepo.clear(userId).catchError(
          (Object e, StackTrace s) =>
              ErrorHandler.logError(e: e, s: s, data: {}),
        ),
      );
    }
    final graduations = status.graduations
        .where((roomId) => _queued.add('graduated $roomId'))
        .toList();
    final asked = status.asked
        .where((roomId) => _queued.add('asked $roomId'))
        .toList();
    if (graduations.isEmpty && asked.isEmpty) return;
    if (!mounted) return;
    final names = await protectedCourseNames(context, [
      ...graduations,
      ...asked,
    ]);
    if (!mounted) return;
    _steps.addAll([
      for (final roomId in graduations)
        () => _graduated(client, roomId, names[roomId]!),
      for (final roomId in asked) () => _asked(client, roomId, names[roomId]!),
    ]);
    // A dialog already waiting or open takes the new ones in turn.
    if (_gate == null) _next();
  }

  final List<Future<void> Function()> _steps = [];

  /// Once per turn-off: the teacher's turn-off takes the student out of the
  /// course's chats, and they are told once. Marked told only as the dialog
  /// opens, so an app closed while it waited tells them next time.
  Future<void> _courseChatsTurnedOff() async {
    final userId = _client?.userID;
    if (userId == null) return;
    if (await CourseChatsNoticeRepo.told(userId)) return;
    if (!mounted) return;
    _steps.add(() => _courseChatsNotice(userId));
    if (_gate == null) _next();
  }

  Future<void> _courseChatsNotice(String userId) async {
    if (!mounted || await CourseChatsNoticeRepo.told(userId)) return;
    if (!mounted) return;
    // Everything below runs without a wait up to the dialog, so what it
    // checks is still true when it opens. A tutorial or dialog that started
    // during the read above sends it back to wait its turn.
    if (_mustWait) {
      _steps.insert(0, () => _courseChatsNotice(userId));
      return;
    }
    // Several reads can queue it, and course chats may be back on by now.
    final now = ProtectedCourseStatusStore.instance.statusOf(userId);
    if (now == null ||
        now.courseChatsAllowed != false ||
        now.managedBy.isEmpty) {
      return;
    }
    unawaited(
      CourseChatsNoticeRepo.markTold(userId).catchError(
        (Object e, StackTrace s) => ErrorHandler.logError(e: e, s: s, data: {}),
      ),
    );
    await showOkAlertDialog(
      context: context,
      title: L10n.of(context).courseChatsTurnedOff,
    );
  }

  /// Each dialog waits its own turn, decided when it would open: a tutorial
  /// that started during the reads or an earlier dialog is waited for, not
  /// covered.
  void _next() {
    _gate?.dispose();
    _gate = null;
    if (!mounted || _steps.isEmpty) return;
    _gate = RunWhenUnblocked(
      blocked: () => !mounted || _mustWait,
      retry: Listenable.merge([
        MatrixState.tutorialOverlayController.sequenceEnded,
        OpenDialogs.instance,
      ]),
      run: () async {
        try {
          await _steps.removeAt(0)();
        } catch (e, s) {
          // One dialog failing never holds up the rest.
          ErrorHandler.logError(e: e, s: s, data: {});
        }
        _next();
      },
    )..start();
  }

  /// Whether the last read still lists [roomId] in [of]: an ask answered or
  /// a graduation seen elsewhere while this one waited is not shown.
  bool _stillPending(
    Client client,
    String roomId,
    List<String> Function(ProtectedCourseStatus) of,
  ) {
    final status = ProtectedCourseStatusStore.instance.statusOf(client.userID);
    return status != null && of(status).contains(roomId);
  }

  Future<void> _graduated(Client client, String roomId, String name) async {
    if (!mounted || !_stillPending(client, roomId, (s) => s.graduations)) {
      return;
    }
    final listed = await _listedCourseInLanguage(client);
    if (!mounted) return;
    final choice = await GraduationSheet.show(
      context,
      courseName: name,
      listedCourse: listed,
    );
    if (choice == null || !mounted) return;
    final seen = await showFutureLoadingDialog(
      context: context,
      future: () => client.markGraduationSeen(roomId),
    );
    if (seen.isError || !mounted) return;
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    final here = router.routeInformationProvider.value.uri;
    switch (choice) {
      case FindCourseChoice(:final course):
        final language = MatrixState.pangeaController.userController.userL2Code;
        router.go(
          WorkspaceNav.openAddCoursePage(
            here,
            AddCourseSubpageEnum.browse,
            previewRoomId: course?.room.roomId,
            initialLanguageFilter: language,
            allLanguagesFilter: language == null,
          ),
        );
      case ContinueCourseChoice():
        router.go(WorkspaceNav.openCourse(here, roomId));
    }
  }

  /// A listed course in the graduate's language they are not in, for the
  /// graduation's next step; null when none is listed or the read fails, and
  /// the step opens the listed courses instead.
  Future<PublicCoursesChunk?> _listedCourseInLanguage(Client client) async {
    final language = MatrixState.pangeaController.userController.userL2Code;
    if (language == null) return null;
    try {
      final listed = await client.requestPublicCourses(
        limit: 10,
        targetLanguage: language,
      );
      return listed.courses.firstWhereOrNull(
        (c) => client.getRoomById(c.room.roomId)?.membership != Membership.join,
      );
    } catch (e, s) {
      // The step falls back to the listed courses; the failure is reported.
      ErrorHandler.logError(e: e, s: s, data: {'language': language});
      return null;
    }
  }

  Future<void> _asked(Client client, String roomId, String name) async {
    if (!mounted || !_stillPending(client, roomId, (s) => s.asked)) return;
    final l10n = L10n.of(context);
    final result = await showOkCancelAlertDialog(
      context: context,
      title: l10n.protectedAskedToManage(name),
      message: l10n.protectedDeclineLeaves(name),
      okLabel: l10n.accept,
      cancelLabel: l10n.decline,
    );
    if (result == null || !mounted) return;
    final accept = result == OkCancelResult.ok;
    // Declining takes the student out of the course. They chose to leave, so
    // the "removed from this course" notice must not follow. Set before the
    // request, since the leave can sync before its answer arrives, and undone
    // if the decline failed, so a real removal is still told.
    if (!accept) SpaceGoneGate.suppressFor(roomId);
    final answered = await showFutureLoadingDialog(
      context: context,
      future: () => client.answerManagement(roomId, accept: accept),
    );
    if (!accept && answered.isError) SpaceGoneGate.unsuppressFor(roomId);
    if (answered.isError) return;
    // The answer changes who manages the account, which the refusal wording
    // and "Managed by" read; it need not come with a sync that says so.
    unawaited(_refresh());
    if (accept || !mounted) return;
    // Off the course they just left, if it is the one on screen.
    final router = GoRouter.maybeOf(context);
    if (router != null &&
        activeSpaceIdFor(router.routeInformationProvider.value.uri) == roomId) {
      router.go(WorkspaceNav.clearAll());
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
