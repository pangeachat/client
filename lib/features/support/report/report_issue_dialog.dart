import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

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
import 'package:fluffychat/widgets/still_loading_exception.dart';

/// Shows the user their report before anything is sent: the picture, which
/// they can remove, and a field for their words. Closing it discards the
/// report (report-an-issue.instructions.md).
class ReportIssueDialog extends StatefulWidget {
  final Uint8List? picture;

  /// The picture was wanted and could not be taken.
  final bool pictureFailed;

  /// What the user wrote in a report that did not reach support.
  final String initialWords;

  /// Sends the report. Completes with whether it reached support; on a
  /// failure the dialog stays, with the user's words in it.
  final Future<bool> Function(String words, Uint8List? picture) onSend;

  const ReportIssueDialog({
    required this.onSend,
    this.picture,
    this.pictureFailed = false,
    this.initialWords = '',
    super.key,
  });

  static int _openCount = 0;

  /// Whether a report is on the screen, however it was started.
  static bool get isOpen => _openCount > 0;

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
    final context = _contextOf(router);
    if (context == null) return;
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
    await open(
      router,
      send: (words, picture) async => client.sendSupportReport(
        details: await details,
        words: words,
        picture: picture,
      ),
      picture: picture,
      pictureFailed: pictureFailed,
    );
  }

  static BuildContext? _contextOf(GoRouter router) {
    final context = router.routerDelegate.navigatorKey.currentContext;
    if (context == null) {
      ErrorHandler.logError(
        e: StateError('No navigator to open a report on'),
        data: {},
      );
    }
    return context;
  }

  /// Opens the dialog, and the support chat once [send], which answers with
  /// that chat's id, is done.
  @visibleForTesting
  static Future<void> open(
    GoRouter router, {
    required Future<String> Function(String words, Uint8List? picture) send,
    Uint8List? picture,
    bool pictureFailed = false,
    String words = '',
  }) async {
    final context = _contextOf(router);
    if (context == null) return;
    final chatId = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => ReportIssueDialog(
        picture: picture,
        pictureFailed: pictureFailed,
        initialWords: words,
        onSend: (words, picture) async {
          final sending = send(words, picture);
          final sent = await showFutureLoadingDialog(
            context: dialogContext,
            leaveNotice: L10n.of(dialogContext).supportSendLeaveNotice,
            future: () => sending,
          );
          final chatId = sent.asValue?.value;
          final wasLeft = sent.error is StillLoadingException;
          if (wasLeft) {
            unawaited(
              _tellHowItEnded(
                router,
                sending,
                tryAgain: () =>
                    open(router, send: send, picture: picture, words: words),
              ),
            );
          }
          if ((chatId != null || wasLeft) && dialogContext.mounted) {
            Navigator.of(dialogContext).pop(chatId);
          }
          return chatId != null;
        },
      ),
    );
    if (chatId == null) return;
    final uri = router.routeInformationProvider.value.uri;
    if (uri.path == PRoutes.world) {
      // The chat opens in the page below. What the report was about, such as a
      // loading dialog that never ends, would stay in front of it.
      router.routerDelegate.navigatorKey.currentState?.popUntil(
        (route) => route is! PopupRoute,
      );
      router.go(WorkspaceNav.openRoomById(uri, chatId));
    } else if (context.mounted) {
      // Still setting up the account: chats are not reachable yet, and going
      // to one would lose the user's place.
      _tellItWasSent(context);
    }
  }

  static void _tellItWasSent(BuildContext context) =>
      ScaffoldMessenger.of(context).showSnackBarAnnounced(
        SnackBar(content: Text(L10n.of(context).reportIssueSent)),
      );

  /// For a report whose user went on while it was [sending].
  static Future<void> _tellHowItEnded(
    GoRouter router,
    Future<String> sending, {
    required VoidCallback tryAgain,
  }) async {
    var wasSent = true;
    try {
      await sending;
    } catch (_) {
      // silent-ok: the loading dialog has reported it.
      wasSent = false;
    }
    final context = _contextOf(router);
    if (context == null || !context.mounted) return;
    if (wasSent) return _tellItWasSent(context);
    final l10n = L10n.of(context);
    ScaffoldMessenger.of(context).showErrorSnackBar(
      l10n.supportMessageNotSent,
      action: (foreground) => SnackBarAction(
        label: l10n.tryAgain,
        textColor: foreground,
        onPressed: tryAgain,
      ),
    );
  }

  @override
  State<ReportIssueDialog> createState() => _ReportIssueDialogState();
}

class _ReportIssueDialogState extends State<ReportIssueDialog> {
  static const double _maxPictureHeight = 260;

  /// On a short screen the picture gives way, so the field for the user's
  /// words is in view without scrolling.
  static const double _maxPictureShare = 0.28;

  late final TextEditingController _words = TextEditingController(
    text: widget.initialWords,
  );
  late Uint8List? _picture = widget.picture;
  bool _isSending = false;

  @override
  void initState() {
    super.initState();
    ReportIssueDialog._openCount++;
  }

  @override
  void dispose() {
    ReportIssueDialog._openCount--;
    _words.dispose();
    super.dispose();
  }

  void _close() {
    if (!_isSending) Navigator.of(context).pop();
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
        child: CallbackShortcuts(
          bindings: {const SingleActivator(LogicalKeyboardKey.escape): _close},
          // Keeps the focus inside the shortcut when what had it goes away.
          child: FocusScope(
            autofocus: true,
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
                      onPressed: _isSending ? null : _close,
                    ),
                    Expanded(
                      child: Semantics(
                        header: true,
                        // On iOS a route is named by its title alone.
                        namesRoute: theme.platform != TargetPlatform.iOS,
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
        ),
      ),
    );
  }
}
