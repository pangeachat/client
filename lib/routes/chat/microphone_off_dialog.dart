import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:app_settings/app_settings.dart' as app_settings;

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';

/// Tells the learner that the microphone is off and how to turn it on, in the
/// words of what they were trying to do.
abstract final class MicrophoneOffDialog {
  static Future<void> show(
    BuildContext context, {
    required String webMessage,
    required String appMessage,
  }) async {
    final l10n = L10n.of(context);
    // A browser gives no way to open its settings.
    if (kIsWeb) {
      await showOkAlertDialog(
        context: context,
        title: l10n.recordingMicrophoneOffTitle,
        message: webMessage,
      );
      return;
    }
    final answer = await showOkCancelAlertDialog(
      context: context,
      title: l10n.recordingMicrophoneOffTitle,
      message: appMessage,
      okLabel: l10n.settings,
    );
    if (answer == OkCancelResult.ok) {
      await app_settings.AppSettings.openAppSettings();
    }
  }
}
