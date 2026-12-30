import 'package:flutter/widgets.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/support/composer_draft_offers.dart';
import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Opens the account's chat with Pangea support, starting it when there is
/// none. [draft] is put in the message box for the learner to send. A chat
/// that cannot be started is shown as a failure by the loading dialog.
Future<void> openSupportChat(BuildContext context, {String? draft}) async {
  final resp = await showFutureLoadingDialog(
    context: context,
    future: Matrix.of(context).client.startChatWithSupport,
  );
  if (!context.mounted || resp.isError) return;
  final roomId = resp.result!;
  if (draft != null) ComposerDraftOffers.instance.offer(roomId, draft);
  final uri = GoRouterState.of(context).uri;
  final opened = WorkspaceNav.openRoomById(uri, roomId);
  // One column shows the panel opened last, and a chat that is already open
  // is not opened again: there, the settings it was opened from close, so
  // the chat is what shows.
  context.go(
    FluffyThemes.isColumnMode(context)
        ? opened
        : WorkspaceNav.closeSettingsPanels(Uri.parse(opened)),
  );
}
