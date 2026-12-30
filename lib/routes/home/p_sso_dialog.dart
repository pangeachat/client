import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_linkify/flutter_linkify.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/url_launcher.dart';

class SSODialog extends StatefulWidget {
  final Future<String?> Function() future;
  const SSODialog({super.key, required this.future});

  @override
  SSODialogState createState() => SSODialogState();
}

class SSODialogState extends State<SSODialog> {
  Timer? _hintTimer;
  bool _showHint = false;

  @override
  void initState() {
    super.initState();
    _runFuture();
    _hintTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) {
        setState(() => _showHint = true);
      }
    });
  }

  @override
  void dispose() {
    _hintTimer?.cancel();
    super.dispose();
  }

  Future<void> _runFuture() async {
    final String? token;
    try {
      token = await widget.future();
    } catch (e, s) {
      // The provider's sign-in failed (a cancel comes back as null, not
      // here); the dialog closes with no token and nothing else reports it.
      // silent-ok: the learner closed the dialog, then the web sign-in they
      // left ran out of time (CLIENT-FBE). A blocked tab looks the same, so
      // it is reported only while the dialog is still open.
      if (!mounted && _isCallbackTimeout(e)) return;
      ErrorHandler.logError(e: e, s: s, data: {});
      if (mounted) Navigator.of(context).pop();
      return;
    }
    // Closed by the learner while the sign-in ran: nothing left to pop.
    if (mounted) Navigator.of(context).pop(token);
  }

  /// flutter_web_auth_2 gives up on the web after five minutes with only this
  /// message to tell the timeout from its other failures.
  static bool _isCallbackTimeout(Object e) =>
      e is PlatformException &&
      e.message == 'Timeout waiting for callback value';

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12.0)),
      backgroundColor: Theme.of(context).colorScheme.surface,
      child: Semantics(
        label: L10n.of(context).ssoDialogTitle,
        container: true,
        child: Container(
          padding: const EdgeInsets.all(12.0),
          constraints: const BoxConstraints(maxWidth: 450),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.topRight,
                child: Semantics(
                  container: true,
                  child: IconButton(
                    tooltip: L10n.of(context).close,
                    onPressed: Navigator.of(context).pop,
                    icon: const Icon(Icons.close),
                  ),
                ),
              ),
              ExcludeSemantics(
                child: Text(
                  L10n.of(context).ssoDialogTitle,
                  style: Theme.of(context).textTheme.headlineMedium,
                  textAlign: TextAlign.center,
                ),
              ),
              Semantics(
                container: true,
                child: Container(
                  alignment: Alignment.center,
                  constraints: const BoxConstraints(minHeight: 150),
                  padding: const EdgeInsets.all(4.0),
                  child: Column(
                    spacing: 16.0,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        label: L10n.of(context).ssoDialogDesc,
                        child: SelectableLinkify(
                          text: L10n.of(context).ssoDialogDesc,
                          textScaleFactor: MediaQuery.textScalerOf(
                            context,
                          ).scale(1),
                          linkStyle: TextStyle(
                            color: Theme.of(context).colorScheme.primary,
                            decorationColor: Theme.of(
                              context,
                            ).colorScheme.primary,
                          ),
                          options: const LinkifyOptions(humanize: false),
                          onOpen: (url) =>
                              UrlLauncher(context, url.url).launchUrl(),
                          style: Theme.of(context).textTheme.bodyLarge,
                          textAlign: TextAlign.center,
                        ),
                      ),
                      _showHint
                          ? Text(
                              L10n.of(context).ssoDialogHelpText,
                              style: Theme.of(context).textTheme.bodyLarge,
                              textAlign: TextAlign.center,
                            )
                          : const SizedBox(
                              height: 16.0,
                              width: 16.0,
                              child: CircularProgressIndicator.adaptive(),
                            ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
