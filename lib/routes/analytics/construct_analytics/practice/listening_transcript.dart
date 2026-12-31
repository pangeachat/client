import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_widget.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// The words of a listening item's message and their translation, shown in
/// the message's bubble under its player once the item is answered, the way
/// the chat shows a voice message's transcript under it (Will, 2026-12-12).
/// The words open their word cards as in every vocab example; the hint adds
/// the pronunciation above them.
class ListeningTranscript extends StatelessWidget {
  final ExampleMessageInfo example;
  final String langCode;
  final String translation;
  final bool showHint;
  final Color textColor;

  /// The words the item asked for, highlighted in the transcript
  /// ([ExampleMessageWords.highlightWords]).
  final Set<String> answerWords;

  /// See [ExampleMessageWords.holdsRoom].
  final bool holdsRoom;

  const ListeningTranscript({
    super.key,
    required this.example,
    required this.langCode,
    required this.translation,
    required this.showHint,
    required this.textColor,
    required this.answerWords,
    this.holdsRoom = false,
  });

  @override
  Widget build(BuildContext context) {
    final exampleMessage = example.exampleMessage;
    if (exampleMessage.isEmpty) return const SizedBox.shrink();

    final exampleText = exampleMessage
        .map((s) => s is TextSpan ? s.text : null)
        .whereType<String>()
        .join();
    final textStyle =
        (FluffyThemes.isColumnMode(context)
                ? Theme.of(context).textTheme.titleMedium
                : Theme.of(context).textTheme.titleSmall)
            ?.copyWith(color: textColor);

    return Padding(
      padding: const EdgeInsets.only(top: 8.0),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        // The translation can be wider than the transcript, which then
        // starts at the side its language reads from.
        textDirection: exampleTextDirection(langCode),
        children: [
          AnimatedSize(
            duration: FluffyThemes.animationDuration,
            alignment: Alignment.topCenter,
            child: showHint
                ? Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: PhoneticTranscriptionWidget(
                      text: exampleText,
                      pos: 'other',
                      textLanguage:
                          MatrixState.pangeaController.userController.userL2!,
                      // Analytics practice is not in a room, and `textOnly`
                      // renders no audio control here in any case.
                      roomId: null,
                      textOnly: true,
                      style: textStyle,
                      maxLines: 2,
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          ExampleMessageWords(
            info: example,
            langCode: langCode,
            wordHelp: true,
            highlightWords: answerWords,
            holdsRoom: holdsRoom,
            style: textStyle,
          ),
          if (translation.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8.0),
              child: Text(
                translation,
                style: textStyle?.copyWith(fontStyle: FontStyle.italic),
              ),
            ),
        ],
      ),
    );
  }
}
