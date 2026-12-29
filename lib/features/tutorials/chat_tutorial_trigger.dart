import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/tokens_util.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';

/// The message and word that start the chat tutorial sequence: the newest
/// message, when it is a text message in the learner's target language with a
/// word new to them.
class ChatTutorialTrigger {
  final Event event;
  final PangeaToken token;

  const ChatTutorialTrigger._(this.event, this.token);

  /// Null means "not yet": the message's language, its tokens and the
  /// analytics that say which words are new can each arrive after the message.
  ///
  /// [composerText] is what the learner has in the message box. With any text
  /// there they are mid-message, with writing assistance possibly open over
  /// the very bubble the first card lights (#10391), so the sequence waits
  /// until the box is empty again.
  static ChatTutorialTrigger? find(
    Timeline timeline, {
    required String targetLanguage,
    required String? userId,
    required String composerText,
  }) {
    if (composerText.isNotEmpty) return null;

    final event = _newestMessage(timeline);
    if (event == null) return null;
    if (event.messageType != MessageTypes.Text) return null;
    if (event.redacted || !event.status.isSynced) return null;

    final message = PangeaMessageEvent(
      event: event,
      timeline: timeline,
      ownMessage: event.senderId == userId,
    );
    final messageLanguage = message.correctedSent?.langCode.split('-').first;
    if (messageLanguage != targetLanguage) return null;

    final newTokens = TokensUtil.instance.getNewTokensByEvent(message);
    if (newTokens.isEmpty) return null;
    final newTokenText = newTokens.first;
    final token = message.correctedSent?.tokens?.firstWhereOrNull(
      (token) => newTokenText == token.text,
    );
    if (token == null) return null;

    return ChatTutorialTrigger._(event, token);
  }

  /// The newest message the chat shows, not the newest event: the records
  /// that arrive after a message are newer than it (its representations,
  /// their tokens, reactions, edits, read-aloud recordings), and a bot reply
  /// whose tokens come a moment later is never the newest event once they
  /// do (#10012).
  static Event? _newestMessage(Timeline timeline) =>
      timeline.events.firstWhereOrNull(
        (event) => event.type == EventTypes.Message && event.isVisibleInGui,
      );
}
