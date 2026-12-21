import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/routes/settings/settings_learning/learning_settings_view_model.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Saves a settings page's pending profile and waits for it to sync. A failed
/// save is reported and the learner is told it did not stick. Shared by the
/// Learning and Audio pages, which edit the same profile through
/// [LearningSettingsViewModel]; [page] names the page in the timeout.
Future<void> saveProfileSettings(
  BuildContext context,
  LearningSettingsViewModel viewModel, {
  required String page,
}) async {
  try {
    await MatrixState.pangeaController.userController
        .updateProfile((_) => viewModel.updatedProfile, waitForDataInSync: true)
        .timeoutNamed(
          const Duration(seconds: 15),
          'updateProfile: $page settings',
        );
  } catch (e, s) {
    // Not the profile: it holds what the learner wrote, such as their bio.
    ErrorHandler.logError(e: e, s: s, data: {'page': page});

    if (context.mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBarAnnounced(
        SnackBar(
          content: Text(L10n.of(context).oopsSomethingWentWrong),
          showCloseIcon: true,
        ),
        assertive: true,
      );
    }
  }
}
