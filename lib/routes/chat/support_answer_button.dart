import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/support/support_event_extension.dart';
import 'package:fluffychat/features/support/support_screen_title.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// Under a support answer that names a screen: opens it. Nothing for any other
/// message.
class SupportAnswerButton extends StatelessWidget {
  final Event event;

  const SupportAnswerButton(this.event, {super.key});

  @override
  Widget build(BuildContext context) {
    final path = event.supportDestinationPath;
    if (path == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: FilledButton.tonalIcon(
        onPressed: () => context.go(path),
        icon: const Icon(Icons.arrow_forward),
        iconAlignment: IconAlignment.end,
        label: Text(
          SupportScreenTitle.of(event.supportScreen, L10n.of(context)),
        ),
      ),
    );
  }
}
