import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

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
    final message = L10n.of(context).askForPersonMessage;
    setState(() => _isAsking = true);
    try {
      await showFutureLoadingDialog(
        context: context,
        canCloseWhileLoading: false,
        future: () => widget.room.askForSupportPerson(message),
      );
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
