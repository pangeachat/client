import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';

class AnalyticsPracticeExerciseExampleMessage extends StatelessWidget {
  final Future<ExampleMessageInfo?> future;
  final String langCode;

  const AnalyticsPracticeExerciseExampleMessage(
    this.future, {
    required this.langCode,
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

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.primary,
            borderRadius: BorderRadius.circular(16),
          ),
          child: LanguageSemantics(
            langCode: langCode,
            child: RichText(
              textScaler: MediaQuery.textScalerOf(context),
              text: TextSpan(
                style: textStyle?.copyWith(
                  color: Theme.of(context).colorScheme.onPrimary,
                ),
                children: info.exampleMessage,
              ),
            ),
          ),
        );
      },
    );
  }
}
