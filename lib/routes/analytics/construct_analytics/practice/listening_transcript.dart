import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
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
    final textStyle = practiceExampleStyle(context)?.copyWith(color: textColor);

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

/// Opens [transcript] under a listening item's player once there is one.
///
/// A short screen has no room to hold for it, and a learner who scrolled down
/// to the last choice would have it open out of sight above them. The page
/// then scrolls up to the message (Will, 2026-12-31), once per answered item.
class OpeningTranscript extends StatefulWidget {
  /// The answered item's transcript; null until then.
  final Widget? transcript;

  /// The height of the player above, brought into view with the transcript.
  final double playerHeight;

  const OpeningTranscript({
    super.key,
    required this.transcript,
    required this.playerHeight,
  });

  @override
  State<OpeningTranscript> createState() => _OpeningTranscriptState();
}

class _OpeningTranscriptState extends State<OpeningTranscript> {
  bool _opening = false;

  @override
  void didUpdateWidget(OpeningTranscript oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.transcript == null) {
      _opening = false;
    } else if (oldWidget.transcript == null) {
      _opening = true;
    }
  }

  void _onEnd() {
    if (!_opening) return;
    _opening = false;
    // The transcript's full size is laid out later in this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || widget.transcript == null) return;
      final box = context.findRenderObject()! as RenderBox;
      // Scrolls only as far as it must, and not at all when all is in view.
      box.showOnScreen(
        rect: Rect.fromLTRB(
          0,
          -widget.playerHeight,
          box.size.width,
          box.size.height,
        ),
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : FluffyThemes.animationDuration,
        curve: FluffyThemes.animationCurve,
      );
    });
  }

  @override
  Widget build(BuildContext context) => AnimatedSize(
    duration: FluffyThemes.animationDuration,
    alignment: Alignment.topCenter,
    onEnd: _onEnd,
    child: widget.transcript ?? const SizedBox(width: 0),
  );
}
