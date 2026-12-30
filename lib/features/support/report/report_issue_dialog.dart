import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/support/report/support_report_details.dart';
import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/widgets/dialog_wrapper.dart';
import 'package:fluffychat/utils/platform_infos.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Shows the user their report before anything is sent: the picture, which
/// they can remove, and a field for their words. Closing it discards the
/// report (report-an-issue.instructions.md).
class ReportIssueDialog extends StatefulWidget {
  final Uint8List? picture;

  /// The picture was wanted and could not be taken.
  final bool pictureFailed;

  /// Sends the report. Completes with whether it reached support; on a
  /// failure the dialog stays, with the user's words in it.
  final Future<bool> Function(String words, Uint8List? picture) onSend;

  const ReportIssueDialog({
    required this.onSend,
    this.picture,
    this.pictureFailed = false,
    super.key,
  });

  /// A report started by holding on a screen. [picture] is null when it could
  /// not be taken.
  static Future<void> showForScreen(GoRouter router, Uint8List? picture) =>
      _show(router, picture: picture, pictureFailed: picture == null);

  /// A report started from Settings, which has no picture: what the user
  /// means is not on this screen.
  static Future<void> showWithoutPicture(GoRouter router) => _show(router);

  static Future<void> _show(
    GoRouter router, {
    Uint8List? picture,
    bool pictureFailed = false,
  }) async {
    final context = router.routerDelegate.navigatorKey.currentContext;
    if (context == null) {
      ErrorHandler.logError(
        e: StateError('No navigator to open a report on'),
        data: {},
      );
      return;
    }
    final client = Matrix.of(context).client;
    final user = MatrixState.pangeaController.userController;
    final details = SupportReportDetails.gather(
      router: router,
      client: client,
      l1: user.userL1Code,
      l2: user.userL2Code,
    );
    // A message's menu or a word card floats above every dialog, and holding
    // on a message opens one on the way.
    MatrixState.pAnyState.closeAllOverlays();

    final chatId = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => ReportIssueDialog(
        picture: picture,
        pictureFailed: pictureFailed,
        onSend: (words, picture) async {
          final sent = await showFutureLoadingDialog(
            context: dialogContext,
            canCloseWhileLoading: false,
            future: () async => client.sendSupportReport(
              details: await details,
              words: words,
              picture: picture,
            ),
          );
          final chatId = sent.asValue?.value;
          if (chatId == null) return false;
          if (dialogContext.mounted) Navigator.of(dialogContext).pop(chatId);
          return true;
        },
      ),
    );
    if (chatId == null) return;
    final uri = router.routeInformationProvider.value.uri;
    if (uri.path == PRoutes.world) {
      router.go(WorkspaceNav.openRoomById(uri, chatId));
    } else if (context.mounted) {
      // Still setting up the account: chats are not reachable yet, and going
      // to one would lose the user's place.
      ScaffoldMessenger.of(context).showSnackBarAnnounced(
        SnackBar(content: Text(L10n.of(context).reportIssueSent)),
      );
    }
  }

  @override
  State<ReportIssueDialog> createState() => _ReportIssueDialogState();
}

class _ReportIssueDialogState extends State<ReportIssueDialog> {
  static const double _maxPictureHeight = 260;

  /// On a short screen the picture gives way, so the field for the user's
  /// words is in view without scrolling.
  static const double _maxPictureShare = 0.28;

  final TextEditingController _words = TextEditingController();
  late Uint8List? _picture = widget.picture;
  bool _isSending = false;

  @override
  void dispose() {
    _words.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() => _isSending = true);
    try {
      await widget.onSend(_words.text.trim(), _picture);
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final picture = _picture;
    return PopScope(
      // Closing now would not stop the send, only lose its answer.
      canPop: !_isSending,
      child: DialogWrapper(
        backgroundColor: theme.colorScheme.surfaceContainerHigh,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 12,
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: l10n.close,
                  icon: const Icon(Icons.close),
                  onPressed: _isSending
                      ? null
                      : () => Navigator.of(context).pop(),
                ),
                Expanded(
                  child: Semantics(
                    header: true,
                    child: Text(
                      l10n.reportIssue,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                ),
                // Balances the close button, so the title is centered.
                const SizedBox(width: kMinInteractiveDimension),
              ],
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 12,
                  children: [
                    if (picture != null) ...[
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: min(
                            _maxPictureHeight,
                            MediaQuery.sizeOf(context).height *
                                _maxPictureShare,
                          ),
                        ),
                        child: Image.memory(
                          picture,
                          fit: BoxFit.contain,
                          semanticLabel: l10n.reportIssuePicture,
                        ),
                      ),
                      Center(
                        child: TextButton.icon(
                          onPressed: _isSending
                              ? null
                              : () => setState(() => _picture = null),
                          icon: const Icon(Icons.hide_image_outlined),
                          label: Text(l10n.reportIssueRemovePicture),
                        ),
                      ),
                    ],
                    if (widget.pictureFailed)
                      Text(
                        l10n.reportIssuePictureFailed,
                        textAlign: TextAlign.center,
                      ),
                    Text(
                      l10n.reportIssuePrompt,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyLarge,
                    ),
                    TextField(
                      controller: _words,
                      // On a phone the keyboard would cover the picture.
                      autofocus: !PlatformInfos.isPhoneOrTabletSystem,
                      minLines: 3,
                      maxLines: 6,
                      keyboardType: TextInputType.multiline,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: InputDecoration(
                        labelText: l10n.reportIssueHint,
                        alignLabelWithHint: true,
                        border: const OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ValueListenableBuilder(
              valueListenable: _words,
              builder: (context, words, _) => FilledButton.icon(
                onPressed: _isSending || words.text.trim().isEmpty
                    ? null
                    : _send,
                icon: const Icon(Icons.send_outlined),
                label: Text(l10n.reportIssueSend),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
