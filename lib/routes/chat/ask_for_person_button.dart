import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/still_loading_exception.dart';

/// Above the message box in the support chat, where a bot answers first: asks
/// for a person from the team instead (support.instructions.md).
class AskForPersonButton extends StatefulWidget {
  final Room room;

  const AskForPersonButton({required this.room, super.key});

  @override
  State<AskForPersonButton> createState() => _AskForPersonButtonState();
}

class _AskForPersonButtonState extends State<AskForPersonButton> {
  bool _isAsking = false;

  Future<void> _ask() async {
    final l10n = L10n.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _isAsking = true);
    try {
      final sending = widget.room.askForSupportPerson(l10n.askForPersonMessage);
      final result = await showFutureLoadingDialog(
        context: context,
        leaveNotice: l10n.supportSendLeaveNotice,
        future: () => sending,
      );
      if (result.error is! StillLoadingException) return;
      try {
        await sending;
      } catch (_) {
        // silent-ok: the loading dialog has reported it.
        if (messenger.mounted) {
          messenger.showErrorSnackBar(
            l10n.supportMessageNotSent,
            duration: const Duration(seconds: 10),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isAsking = false);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: OutlinedButton.icon(
        onPressed: _isAsking ? null : _ask,
        icon: const Icon(Icons.support_agent_outlined),
        label: Text(L10n.of(context).askForPerson),
      ),
    ),
  );
}
