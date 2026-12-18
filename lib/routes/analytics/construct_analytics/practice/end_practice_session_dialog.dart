import 'package:flutter/material.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';

/// The one confirm-then-discard prompt for the held practice session. Ending
/// throws away in-progress work, so both paths that end one — the panel's End
/// control and starting the other section's practice over it — ask first. See
/// practice-exercises.instructions.md, "A session's life".
class EndPracticeSessionDialog {
  /// Asks, and drops the held session if confirmed. Returns whether it ended,
  /// so callers close or navigate only on a yes.
  ///
  /// Covers the whole screen, the practice panel's own [Navigator] included:
  /// confined to the panel, it has no room for the message on a short screen.
  static Future<bool> confirmAndEnd(
    BuildContext context, {
    required ConstructTypeEnum type,
  }) async {
    final l10n = L10n.of(context);
    final result = await showOkCancelAlertDialog(
      context: context,
      title: l10n.areYouSure,
      okLabel: l10n.yes,
      cancelLabel: l10n.cancel,
      message: type.practiceExitMessage(l10n),
    );

    if (result != OkCancelResult.ok) return false;
    PracticeSessionHolder.instance.end();
    return true;
  }
}
