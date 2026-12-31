import 'package:flutter/material.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/choice_cards/game_choice_card.dart';

/// A choice in an emoji choice exercise. Picking one highlights it, without
/// the right-answer green: no choice is wrong.
class EmojiChoiceCard extends StatelessWidget {
  final String emoji;
  final String targetId;
  final VoidCallback onPressed;
  final double height;
  final bool isEnabled;
  final bool isSelected;

  const EmojiChoiceCard({
    required this.emoji,
    required this.targetId,
    required this.onPressed,
    required this.height,
    this.isEnabled = true,
    this.isSelected = false,
    super.key,
  });

  /// A picked emoji's fill: the wash a right or wrong answer gets, in purple.
  static Color pickedFill(ThemeData theme) =>
      GameChoiceCard.markFill(theme, theme.colorScheme.primary);

  @override
  Widget build(BuildContext context) => GameChoiceCard(
    targetId: targetId,
    onPressed: onPressed,
    isCorrect: true,
    pickedFill: pickedFill(Theme.of(context)),
    height: height,
    isEnabled: isEnabled,
    isSelected: isSelected,
    child: Padding(
      padding: const EdgeInsets.all(8.0),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(emoji, style: const TextStyle(fontSize: 40.0, height: 1.2)),
      ),
    ),
  );
}
