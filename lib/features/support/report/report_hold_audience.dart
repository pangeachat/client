import 'package:flutter/widgets.dart';

import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Who can start a report by holding on a screen. Everyone has the Report an
/// issue entry in Settings either way.
enum ReportHoldAudience {
  everyone,

  /// Accounts with developer options turned on, which is how the app knows a
  /// team member's account.
  team;

  /// The one switch between the two (pangeachat/.github#1197).
  static const ReportHoldAudience current = ReportHoldAudience.everyone;

  /// Whether a hold starts a report for the account in use. It asks that
  /// account and no other signed-in one, because the report is sent from it.
  static bool includesUserOf(BuildContext context) =>
      MatrixState.isPangeaControllerInitialized &&
      Matrix.of(context).client.canReportToSupport &&
      current._includesThisUser;

  bool get _includesThisUser => switch (this) {
    ReportHoldAudience.everyone => true,
    ReportHoldAudience.team =>
      MatrixState.pangeaController.userController.showDeveloperOptions,
  };
}
