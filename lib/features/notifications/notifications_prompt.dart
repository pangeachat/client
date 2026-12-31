import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:fluffychat/features/protected_courses/run_when_unblocked.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/routes/chat/recording_view_model.dart';
import 'package:fluffychat/widgets/local_notifications_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Headless shell resident that asks a learner whose notifications are off to
/// turn them on when the app opens, so one who signs in on a new device is
/// asked without opening a course or Settings first (#10410,
/// get-the-app.instructions.md). A course's page and the notification
/// settings ask too; all three share one prompt and its once-a-month limit.
///
/// The iOS app only. Android already asks when the app opens, for calls
/// ([MatrixState.askForCallRingingOnce]), and a second ask beside that one
/// would stack. In a browser the same prompt suggests the mobile app, which
/// would greet every sign-in on every new browser.
class NotificationsPrompt extends StatefulWidget {
  const NotificationsPrompt({super.key});

  @override
  State<NotificationsPrompt> createState() => _NotificationsPromptState();
}

class _NotificationsPromptState extends State<NotificationsPrompt> {
  RunWhenUnblocked? _gate;

  @override
  void initState() {
    super.initState();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _start());
  }

  @override
  void dispose() {
    _gate?.dispose();
    super.dispose();
  }

  /// Gives way to a tutorial that is running or queued, to the world-map
  /// greeting a new learner has still to see, to any other dialog, and to a
  /// call or a voice recording (no permission ask interrupts a call:
  /// voice-video-calls.instructions.md). It opens once they are done; a
  /// recording's end sends no signal, so after one it opens with the next of
  /// the others. Not to the course introduction merely unseen: it shows only
  /// on a course's page, and a returning learner has it still to see, so
  /// waiting on it would leave them unasked until they open a course.
  bool get _mustWait {
    final tutorials = MatrixState.tutorialOverlayController;
    return !tutorials.isIdle ||
        TutorialSequences.worldOrientationSequence.any(tutorials.isPending) ||
        OpenDialogs.instance.any ||
        Matrix.of(context).activeCall.value != null ||
        RecordingViewModelState.isRecordingAnywhere;
  }

  Future<void> _start() async {
    // After the profile and first sync, so the tutorial seen-flags read by
    // [_mustWait] are the account's own.
    await TutorialSeenBackfill.instance.ensureResolved();
    _waitForTurn();
  }

  void _waitForTurn() {
    _gate?.dispose();
    _gate = null;
    if (!mounted) return;
    _gate = RunWhenUnblocked(
      blocked: () => !mounted || _mustWait,
      retry: Listenable.merge([
        MatrixState.tutorialOverlayController.sequenceEnded,
        OpenDialogs.instance,
        Matrix.of(context).activeCall,
      ]),
      run: _ask,
    )..start();
  }

  Future<void> _ask() async {
    try {
      // Checked only now: a course's page may have asked while this waited.
      if (!await Matrix.of(context).notificationsPromptDue()) return;
      if (!mounted) return;
      // A tutorial or dialog that started during the check above sends it
      // back to wait its turn.
      if (_mustWait) return _waitForTurn();
      await Matrix.of(context).openNotificationsPrompt(context);
    } catch (e, s) {
      ErrorHandler.logError(e: e, s: s, data: {});
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
