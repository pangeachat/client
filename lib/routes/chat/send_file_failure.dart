import 'dart:io';

import 'package:flutter/material.dart';

import 'package:http/http.dart' show ClientException;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';

extension SendFileFailureMessenger on ScaffoldMessengerState {
  /// Says why a photo, file or voice message wasn't sent. The learner may have
  /// left the chat by then, so this reads only the messenger's own context.
  void showSendFileFailure(Object error) {
    clearSnackBars();
    final theme = Theme.of(context);
    showSnackBarAnnounced(
      SnackBar(
        backgroundColor: theme.colorScheme.errorContainer,
        closeIconColor: theme.colorScheme.onErrorContainer,
        content: Text(
          ModerationRefusal.fromError(error)?.message(L10n.of(context)) ??
              error.toLocalizedString(context),
          style: TextStyle(color: theme.colorScheme.onErrorContainer),
        ),
        duration: const Duration(seconds: 30),
        showCloseIcon: true,
      ),
      assertive: true,
    );
  }
}

extension SendFileError on Object {
  /// This error as it may be reported. An upload's URL and a file's path hold
  /// the file's name, which is learner content.
  Object get withoutFileName => switch (this) {
    final ClientException e => ClientException(e.message),
    final FileSystemException e => FileSystemException(
      e.message,
      null,
      e.osError,
    ),
    _ => this,
  };
}

extension SendVoiceMessage on Room {
  /// Sends a voice message and returns its event ID, or null when it wasn't
  /// sent. A failure is reported, and [scaffoldMessenger] says why.
  Future<String?> sendVoiceMessage(
    MatrixAudioFile file, {
    required ScaffoldMessengerState scaffoldMessenger,
    required Map<String, dynamic> extraContent,
    Event? inReplyTo,
    String? threadRootEventId,
  }) async {
    try {
      final eventId = await sendFileEvent(
        file,
        inReplyTo: inReplyTo,
        threadRootEventId: threadRootEventId,
        extraContent: extraContent,
      );
      // The SDK gives up on a message by returning no event ID, not an error.
      if (eventId == null) {
        throw Exception('The SDK gave up on sending a voice message');
      }
      return eventId;
    } catch (e, s) {
      // silent-ok: the learner signed out during the upload.
      if (!client.isLogged()) return null;
      scaffoldMessenger.showSendFileFailure(e);
      ErrorHandler.logError(e: e.withoutFileName, s: s, data: {'roomId': id});
      return null;
    }
  }
}
