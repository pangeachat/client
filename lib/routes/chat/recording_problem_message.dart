import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/microphone_off_dialog.dart';
import 'package:fluffychat/routes/chat/recording_controller.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';

/// Tells the learner why a voice message was not recorded or sent.
abstract final class RecordingProblemMessage {
  static void show(BuildContext context, RecordingProblem problem) {
    final l10n = L10n.of(context);
    switch (problem) {
      case RecordingProblem.refused:
        MicrophoneOffDialog.show(
          context,
          webMessage: l10n.recordingMicrophoneOffWeb,
          appMessage: l10n.recordingMicrophoneOffApp,
        );
      case RecordingProblem.microphoneUnavailable:
        showOkAlertDialog(
          context: context,
          title: l10n.readAloudMicUnavailableTitle,
          message: l10n.recordingMicrophoneUnavailable,
        );
      case RecordingProblem.letGoTooSoon:
        _showSnackBar(context, l10n.recordingLetGoTooSoon);
      case RecordingProblem.noSound:
        _showSnackBar(context, l10n.recordingNoSound);
      case RecordingProblem.sendFailed:
        ScaffoldMessenger.of(
          context,
        ).showErrorSnackBar(l10n.recordingSendFailed);
    }
  }

  static void _showSnackBar(BuildContext context, String message) =>
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBarAnnounced(SnackBar(content: Text(message)));
}
