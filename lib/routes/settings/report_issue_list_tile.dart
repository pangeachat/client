import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/support/report/report_issue_dialog.dart';
import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// For a user who does not know the hold that starts a report, or cannot make
/// it.
class ReportIssueListTile extends StatelessWidget {
  const ReportIssueListTile({super.key});

  @override
  Widget build(BuildContext context) {
    if (!Matrix.of(context).client.canReportToSupport) {
      return const SizedBox.shrink();
    }
    return ListTile(
      leading: const Icon(Icons.bug_report_outlined),
      title: Text(L10n.of(context).reportIssue),
      onTap: () => ReportIssueDialog.showWithoutPicture(GoRouter.of(context)),
    );
  }
}
