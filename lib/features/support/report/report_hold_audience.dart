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

  bool get includesThisUser => switch (this) {
    ReportHoldAudience.everyone => true,
    ReportHoldAudience.team =>
      MatrixState.pangeaController.userController.showDeveloperOptions,
  };
}
