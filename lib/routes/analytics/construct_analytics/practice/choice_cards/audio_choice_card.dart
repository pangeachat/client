import 'package:flutter/material.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/game_choice_card.dart';
import 'package:fluffychat/routes/chat/events/phonetic_transcription/phonetic_transcription_widget.dart';

/// Choice card for audio analytics practice exercises with phonetic transcription above the word
class AudioChoiceCard extends StatelessWidget {
  final String choiceId;
  final String targetId;
  final String displayText;
  final LanguageModel textLanguage;
  final VoidCallback onPressed;
  final bool isCorrect;
  final bool isEnabled;
  final bool showHint;
  final bool isSelected;

  const AudioChoiceCard({
    required this.choiceId,
    required this.targetId,
    required this.displayText,
    required this.textLanguage,
    required this.onPressed,
    required this.isCorrect,
    this.isEnabled = true,
    this.showHint = false,
    this.isSelected = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return GameChoiceCard(
      shouldFlip: false,
      targetId: targetId,
      onPressed: onPressed,
      isCorrect: isCorrect,
      isEnabled: isEnabled,
      isSelected: isSelected,
      shrinkWrap: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showHint)
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhoneticTranscriptionWidget(
                  text: displayText,
                  pos: 'other',
                  textLanguage: textLanguage,
                  // Analytics practice is not in a room, and `textOnly` renders
                  // no audio control here in any case.
                  roomId: null,
                  textOnly: true,
                  // Upright, medium weight and full-strength ink: small
                  // italic text with tone marks was hard to read on a fill.
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w500,
                    color: theme.colorScheme.onSurface,
                    fontSize: 15,
                  ),
                  maxLines: 1,
                ),
                const SizedBox(height: 4),
              ],
            ),
          // Main word text
          Text(
            displayText,
            style: theme.textTheme.titleMedium,
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          SizedBox(width: 8.0),
        ],
      ),
    );
  }
}
