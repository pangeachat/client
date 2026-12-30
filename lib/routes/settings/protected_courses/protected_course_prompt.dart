import 'dart:async';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/course_chats_notice_repo.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/run_when_unblocked.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/settings/protected_courses/graduation_sheet.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_name.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Headless shell resident that tells a student about each unseen graduation
/// and each course made Protected with them in it, which manages their account
/// from then on (managed-accounts.instructions.md): when the app opens, and
/// again whenever a sync may have changed it (a course turned Protected, a
/// graduation, the student joining or leaving a course). Each one is shown
/// once a session. A course made Protected offers no choice, and its notice
/// stays until the student taps that they have read it.
class ProtectedCoursePrompt extends StatefulWidget {
  const ProtectedCoursePrompt({super.key});

  @override
  State<ProtectedCoursePrompt> createState() => _ProtectedCoursePromptState();
}

class _ProtectedCoursePromptState extends State<ProtectedCoursePrompt> {
  RunWhenUnblocked? _gate;
  StreamSubscription<SyncUpdate>? _syncs;
  Client? _client;
  Timer? _readAgain;

  /// Graduations and notices already queued this session, by room.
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
    _readAgain?.cancel();
    ProtectedCourseStatusStore.instance.removeListener(_onStatus);
    super.dispose();
  }

  /// Gives way to a tutorial that is running or queued, then shows once it
  /// ends. Not to one merely unseen: the world-map tour starts only on the
  /// bare map, so a student who stays in their course would never be told.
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
        .listen((_) => _onTouched());
    // Every read lands in the store, whoever asked for it, so the prompt
    // queues from there: a read that ran behind another one is not lost.
    ProtectedCourseStatusStore.instance.addListener(_onStatus);
    await _refresh();
  }

  /// How long to wait before each further read, while a Protected course is not
  /// yet managing the student.
  static const _readAgainAfter = [
    Duration(seconds: 5),
    Duration(seconds: 15),
    Duration(seconds: 45),
    Duration(minutes: 2),
  ];

  /// The server manages a course's students just after it writes the event that
  /// makes the course Protected, and sends nothing when it is done. A read this
  /// quick can come before that, by longer in a large course or when a read
  /// fails, so more follow until the course manages the student. They stop
  /// after the last wait: a student who graduated is still in a Protected
  /// course that does not manage them, and one still untold is told at the
  /// next start.
  Future<void> _onTouched([int attempt = 0]) async {
    await _refresh();
    final client = _client;
    if (client == null || !mounted) return;
    final managing =
        ProtectedCourseStatusStore.instance
            .statusOf(client.userID)
            ?.managedBy ??
        const [];
    final waiting = client.rooms.any(
      (room) =>
          room.isSpace &&
          room.membership == Membership.join &&
          room.isProtectedCourse &&
          !room.isRoomAdmin &&
          !managing.contains(room.id),
    );
    _readAgain?.cancel();
    if (!waiting || attempt >= _readAgainAfter.length) return;
    _readAgain = Timer(_readAgainAfter[attempt], () => _onTouched(attempt + 1));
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
    // Read from the controls, not from any room event, so a turn-off that
    // happened while the app was closed is told too.
    if (status.courseChatsAllowed == false && status.managedBy.isNotEmpty) {
      _courseChatsTurnedOff();
    } else if (status.courseChatsAllowed == true || status.managedBy.isEmpty) {
      // Not awaited: the notices and graduations below never wait on storage.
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
    final madeProtected = status.madeProtected
        .where((course) => _queued.add('protected ${course.roomId}'))
        .toList();
    if (graduations.isEmpty && madeProtected.isEmpty) return;
    if (!mounted) return;
    final names = await protectedCourseNames(context, graduations);
    if (!mounted) return;
    _steps.addAll([
      for (final roomId in graduations)
        () => _graduated(client, roomId, names[roomId]!),
      for (final course in madeProtected) () => _madeProtected(client, course),
    ]);
    // A dialog already waiting or open takes the new ones in turn.
    if (_gate == null) _next();
  }

  final List<Future<void> Function()> _steps = [];

  /// Once per turn-off: the teacher's turn-off locks the course's chats,
  /// which the student stays in, and they are told once. Marked told only as the dialog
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

  /// Whether the last read still lists [roomId] in [of]: one seen on another
  /// device while this one waited is not shown.
  bool _stillPending(
    Client client,
    String roomId,
    Iterable<String> Function(ProtectedCourseStatus) of,
  ) {
    final status = ProtectedCourseStatusStore.instance.statusOf(client.userID);
    return status != null && of(status).contains(roomId);
  }

  Future<void> _graduated(Client client, String roomId, String name) async {
    if (!mounted || !_stillPending(client, roomId, (s) => s.graduations)) {
      return;
    }
    final next = await GraduationSheet.show(context, courseName: name);
    if (next != true || !mounted) return;
    final seen = await showFutureLoadingDialog(
      context: context,
      future: () => client.markGraduationSeen(roomId),
    );
    if (seen.isError || !mounted) return;
    final router = GoRouter.maybeOf(context);
    if (router == null) return;
    router.go(
      WorkspaceNav.openCourse(
        router.routeInformationProvider.value.uri,
        roomId,
      ),
    );
  }

  Future<void> _madeProtected(Client client, MadeProtected course) async {
    final roomId = course.roomId;
    bool pending() => _stillPending(
      client,
      roomId,
      (s) => s.madeProtected.map((c) => c.roomId),
    );
    if (!mounted || !pending()) return;
    final others = ProtectedCourseStatusStore.instance
        .statusOf(client.userID)!
        .managedBy
        .where((other) => other != roomId)
        .toList();
    final (names, teacher) = await (
      protectedCourseNames(context, [roomId, ...others]),
      _nameOf(client, course.by),
    ).wait;
    if (!mounted || !pending()) return;
    // Something opened during the reads: wait its turn again.
    if (_mustWait) {
      _steps.insert(0, () => _madeProtected(client, course));
      return;
    }
    final l10n = L10n.of(context);
    final read = await showOkAlertDialog(
      context: context,
      title: l10n.protectedNowManages(names[roomId]!),
      message: [
        l10n.protectedNowManagesWho(teacher),
        if (others.isNotEmpty)
          l10n.protectedAlsoManagedBy(
            others.map((other) => names[other]!).join(', '),
          ),
      ].join('\n\n'),
      okLabel: l10n.gotIt,
      selectable: false,
      // It stays until the student says they have read it.
      barrierDismissible: false,
    );
    if (read == null || !mounted) return;
    // A failure is shown, and the notice comes back the next time they open
    // the app.
    await showFutureLoadingDialog(
      context: context,
      future: () => client.markMadeProtectedSeen(roomId),
    );
  }

  /// [userId]'s name; the name in their address when their profile has none or
  /// cannot be read.
  Future<String> _nameOf(Client client, String userId) async {
    try {
      final name = (await client.getProfileFromUserId(userId)).displayName;
      if (name != null && name.isNotEmpty) return name;
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {'user_id': userId});
    }
    return userId.localpart ?? userId;
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
