import 'package:flutter/material.dart';

import 'package:flutter_linkify/flutter_linkify.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/url_launcher.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';

enum OkCancelResult { ok, cancel }

Future<OkCancelResult?> showOkCancelAlertDialog({
  required BuildContext context,
  required String title,
  String? message,
  String? okLabel,
  String? cancelLabel,
  bool isDestructive = false,
  bool useRootNavigator = true,
  // #Pangea
  bool? barrierDismissible,
  // Pangea#
}) => showAdaptiveDialog<OkCancelResult>(
  context: context,
  useRootNavigator: useRootNavigator,
  // #Pangea
  barrierDismissible: barrierDismissible,
  // Pangea#
  builder: (context) => PopScope(
    // A dialog that cannot be dismissed by tapping outside cannot be
    // dismissed by the system back either: only its buttons answer it.
    canPop: barrierDismissible != false,
    child: AlertDialog.adaptive(
      title: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 256),
        child: Text(title),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 256),
        child: message == null
            ? null
            : Semantics(
                label: message,
                container: true,
                child: SelectableLinkify(
                  text: message,
                  textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
                  linkStyle: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    decorationColor: Theme.of(context).colorScheme.primary,
                  ),
                  options: const LinkifyOptions(humanize: false),
                  onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
                ),
              ),
      ),
      actions: [
        AdaptiveDialogAction(
          onPressed: () =>
              Navigator.of(context).pop<OkCancelResult>(OkCancelResult.cancel),
          child: Text(cancelLabel ?? L10n.of(context).cancel),
        ),
        AdaptiveDialogAction(
          onPressed: () =>
              Navigator.of(context).pop<OkCancelResult>(OkCancelResult.ok),
          autofocus: true,
          child: Text(
            okLabel ?? L10n.of(context).ok,
            style: isDestructive
                ? TextStyle(color: Theme.of(context).colorScheme.error)
                : null,
          ),
        ),
      ],
    ),
  ),
);

Future<OkCancelResult?> showOkAlertDialog({
  required BuildContext context,
  required String title,
  String? message,
  String? okLabel,
  bool useRootNavigator = true,
  // #Pangea
  bool? barrierDismissible,
  // False for a message that must be readable to its end on a small screen: on
  // the web a browser text box lies over selectable text and takes a finger's
  // drag, so nothing scrolls.
  bool selectable = true,
  // Pangea#
}) => showAdaptiveDialog<OkCancelResult>(
  context: context,
  useRootNavigator: useRootNavigator,
  // #Pangea
  barrierDismissible: barrierDismissible,
  // Pangea#
  builder: (context) => PopScope(
    // As in [showOkCancelAlertDialog].
    canPop: barrierDismissible != false,
    child: AlertDialog.adaptive(
      // #Pangea
      // Scrolls a message taller than the dialog, as on a phone held sideways.
      // The Cupertino dialog always does.
      scrollable: true,
      // Pangea#
      title: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 256),
        child: Text(title),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 256),
        child: message == null
            ? null
            // #Pangea
            : !selectable
            ? Text(message)
            // Pangea#
            : SelectableLinkify(
                text: message,
                textScaleFactor: MediaQuery.textScalerOf(context).scale(1),
                linkStyle: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  decorationColor: Theme.of(context).colorScheme.primary,
                ),
                options: const LinkifyOptions(humanize: false),
                onOpen: (url) => UrlLauncher(context, url.url).launchUrl(),
              ),
      ),
      actions: [
        AdaptiveDialogAction(
          onPressed: () =>
              Navigator.of(context).pop<OkCancelResult>(OkCancelResult.ok),
          autofocus: true,
          child: Text(okLabel ?? L10n.of(context).close),
        ),
      ],
    ),
  ),
);
