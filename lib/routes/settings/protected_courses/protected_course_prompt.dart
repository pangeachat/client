import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/run_when_unblocked.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/spaces/space_gone_gate.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_name.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Headless shell resident that, when the app opens, tells a student about
/// each unseen graduation and asks about each Protected course that asked to
/// manage their account (managed-accounts.instructions.md). A dialog closed
/// without an answer is asked again the next time the app opens.
class ProtectedCoursePrompt extends StatefulWidget {
  const ProtectedCoursePrompt({super.key});

  @override
  State<ProtectedCoursePrompt> createState() => _ProtectedCoursePromptState();
}

class _ProtectedCoursePromptState extends State<ProtectedCoursePrompt> {
  RunWhenUnblocked? _gate;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _gate?.dispose();
    super.dispose();
  }

  /// Gives way to the world-map greeting and any tutorial running, then shows
  /// once it ends: a brand-new student is the one most likely to be in it.
  bool get _orientationRunningOrAboutToStart {
    final tutorials = MatrixState.tutorialOverlayController;
    return !tutorials.isIdle ||
        TutorialSequences.worldOrientationSequence.any(tutorials.isPending);
  }

  Future<void> _start() async {
    // After the first sync, so course names are the rooms' own and the
    // tutorial seen-flags are the account's.
    await TutorialSeenBackfill.instance.ensureResolved();
    if (!mounted) return;
    final client = Matrix.of(context).client;
    final ProtectedCourseStatus status;
    try {
      status = await client.protectedCourseStatus();
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
      return;
    }
    if (status.graduations.isEmpty && status.asked.isEmpty) return;
    if (!mounted) return;
    final names = await protectedCourseNames(context, [
      ...status.graduations,
      ...status.asked,
    ]);
    if (!mounted) return;
    _steps = [
      for (final roomId in status.graduations)
        () => _graduated(client, roomId, names[roomId]!),
      for (final roomId in status.asked)
        () => _asked(client, roomId, names[roomId]!),
    ];
    _next();
  }

  List<Future<void> Function()> _steps = [];

  /// Each dialog waits its own turn, decided when it would open: a tutorial
  /// that started during the reads or an earlier dialog is waited for, not
  /// covered.
  void _next() {
    _gate?.dispose();
    _gate = null;
    if (!mounted || _steps.isEmpty) return;
    _gate = RunWhenUnblocked(
      blocked: () => !mounted || _orientationRunningOrAboutToStart,
      retry: MatrixState.tutorialOverlayController.sequenceEnded,
      run: () async {
        await _steps.removeAt(0)();
        _next();
      },
    )..start();
  }

  Future<void> _graduated(Client client, String roomId, String name) async {
    if (!mounted) return;
    final l10n = L10n.of(context);
    final result = await showOkAlertDialog(
      context: context,
      title: l10n.graduatedTitle,
      message: name,
      okLabel: l10n.continueText,
    );
    if (result != OkCancelResult.ok || !mounted) return;
    await showFutureLoadingDialog(
      context: context,
      future: () => client.markGraduationSeen(roomId),
    );
  }

  Future<void> _asked(Client client, String roomId, String name) async {
    if (!mounted) return;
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
    if (accept || answered.isError || !mounted) return;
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
