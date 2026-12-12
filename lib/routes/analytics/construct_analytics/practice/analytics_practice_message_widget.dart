import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_bubble.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_words.dart';

class AnalyticsPracticeExerciseExampleMessage extends StatelessWidget {
  final Future<ExampleMessageInfo?> future;
  final String langCode;

  /// Whether the example's words open their word cards (vocab practice).
  final bool wordHelp;

  /// Whether the session is offline ([ExampleMessageWords.offline]).
  final bool offline;

  /// See [ExampleMessageWords.concealTarget].
  final bool concealTarget;

  /// See [ExampleMessageWords.answerEmojis].
  final Set<String> answerEmojis;

  const AnalyticsPracticeExerciseExampleMessage(
    this.future, {
    required this.langCode,
    required this.wordHelp,
    this.offline = false,
    this.concealTarget = false,
    this.answerEmojis = const {},
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final textStyle = FluffyThemes.isColumnMode(context)
        ? Theme.of(context).textTheme.titleMedium
        : Theme.of(context).textTheme.titleSmall;

    return FutureBuilder<ExampleMessageInfo?>(
      future: future,
      builder: (context, snapshot) {
        final info = snapshot.data;
        if (info == null || info.exampleMessage.isEmpty) {
          return const SizedBox();
        }

        return ExampleMessageBubble(
          source: info.source,
          builder: (context, textColor) => LanguageSemantics(
            langCode: langCode,
            child: ExampleMessageWords(
              info: info,
              langCode: langCode,
              wordHelp: wordHelp,
              offline: offline,
              concealTarget: concealTarget,
              answerEmojis: answerEmojis,
              style: textStyle?.copyWith(color: textColor),
            ),
          ),
        );
      },
    );
  }
}
