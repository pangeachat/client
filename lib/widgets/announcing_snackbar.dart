import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:fluffychat/config/themes.dart';

/// WCAG 4.1.3 (Status Messages): a SnackBar is shown visually but is silent to
/// screen readers, so status, success, and error toasts are never heard. This
/// wraps [ScaffoldMessengerState.showSnackBar] to also announce the message as a
/// live-region update via [SemanticsService.sendAnnouncement] — it moves no focus
/// and is invisible to sighted users, so there is no downside for them.
///
/// Announce politely by default; pass `assertive: true` for errors so they
/// interrupt. Pass an explicit [announcement] when the SnackBar content is not
/// simple text. See issue #7203.
extension AnnouncingScaffoldMessenger on ScaffoldMessengerState {
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason>
  showSnackBarAnnounced(
    SnackBar snackBar, {
    String? announcement,
    bool assertive = false,
  }) {
    final controller = showSnackBar(snackBar);
    final message = announcement ?? snackBarAnnouncementText(snackBar.content);
    if (message != null && message.trim().isNotEmpty) {
      SemanticsService.sendAnnouncement(
        View.of(context),
        message,
        Directionality.maybeOf(context) ?? TextDirection.ltr,
        assertiveness: assertive
            ? Assertiveness.assertive
            : Assertiveness.polite,
      );
    }
    return controller;
  }

  /// Shows [message] as an error: the app's snackbar shape in the error
  /// colours, with a close button, announced assertively. Errors keep their own
  /// colours under the app-wide snackbar theme (#10017). With an [action] it
  /// stays until it is used or closed.
  ScaffoldFeatureController<SnackBar, SnackBarClosedReason> showErrorSnackBar(
    String message, {
    Duration duration = const Duration(milliseconds: 4000),
    SnackBarAction Function(Color foreground)? action,
  }) {
    final colors = Theme.of(context).colorScheme;
    return showSnackBarAnnounced(
      SnackBar(
        backgroundColor: colors.errorContainer,
        closeIconColor: colors.onErrorContainer,
        shape: FluffyThemes.snackBarShape(colors.error),
        content: Text(
          message,
          style: TextStyle(color: colors.onErrorContainer),
        ),
        duration: duration,
        action: action?.call(colors.onErrorContainer),
        showCloseIcon: true,
      ),
      assertive: true,
    );
  }
}

/// Best-effort plain text of a SnackBar's [content] for a screen-reader
/// announcement. Returns null when the content is not simple text, in which case
/// the caller should pass an explicit `announcement`.
String? snackBarAnnouncementText(Widget content) {
  if (content is Text) {
    // semanticsLabel overrides the visible text for screen readers, so prefer
    // it when present (CodeRabbit, #7203).
    return content.semanticsLabel ??
        content.data ??
        content.textSpan?.toPlainText();
  }
  if (content is RichText) {
    // toPlainText() substitutes a placeholder glyph for WidgetSpan children, so
    // RichText carrying its label in a WidgetSpan (e.g. a tappable link) must
    // pass an explicit announcement at the call site instead (#7203).
    return content.text.toPlainText();
  }
  return null;
}
