import 'package:flutter/material.dart';

import 'package:fluffychat/features/support/open_support_chat.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The managed student's way to ask for graduation from one course
/// (managed-accounts.instructions.md, "How the student is told"): it opens
/// their chat with Pangea support with a request naming the course in the
/// message box, for them to send. Kept small, and absent for a student who
/// has blocked support, like the settings' own support line.
class AskToGraduateButton extends StatefulWidget {
  final String courseName;

  const AskToGraduateButton({super.key, required this.courseName});

  @override
  State<AskToGraduateButton> createState() => _AskToGraduateButtonState();
}

class _AskToGraduateButtonState extends State<AskToGraduateButton> {
  bool _opening = false;

  Future<void> _ask() async {
    // A second tap in the same frame arrives before the button is disabled.
    if (_opening) return;
    setState(() => _opening = true);
    try {
      await openSupportChat(
        context,
        draft: L10n.of(context).askToGraduateMessage(widget.courseName),
      );
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final blocked = Matrix.of(context).client.ignoredUsers;
    if (blocked.contains(Environment.supportUserId)) {
      return const SizedBox.shrink();
    }
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        child: TextButton(
          onPressed: _opening ? null : _ask,
          child: Text(L10n.of(context).askToGraduate),
        ),
      ),
    );
  }
}
