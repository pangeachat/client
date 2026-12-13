import 'package:flutter/material.dart';

import 'package:fluffychat/features/instructions/instructions_inline_tooltip.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/toolbar_button.dart';

/// The four practice types, right above the message they change, with the
/// current type's tip under them. The tip used to float at the top of the
/// screen, where its X looked like the way out and covered the types on a
/// short phone (#10024). The way out and the progress are in the PracticeBar.
class PracticeHeader extends StatelessWidget {
  final PracticeController controller;

  const PracticeHeader(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final practiceMode = controller.practiceMode;
        final instruction = practiceMode.instruction;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 4.0,
              children: MessagePracticeMode.practiceModes.map((mode) {
                final complete = controller.isPracticeSessionDone(
                  mode.associatedActivityType!,
                );
                return ToolbarButton(
                  mode: mode,
                  setMode: () => controller.updateToolbarMode(mode),
                  isComplete: complete,
                  isSelected: practiceMode == mode,
                  shimmer:
                      practiceMode == MessagePracticeMode.noneSelected &&
                      !complete,
                );
              }).toList(),
            ),
            if (instruction != null && !controller.isCurrentPracticeSessionDone)
              InstructionsInlineTooltip(
                instructionsEnum: instruction,
                // The gap above the tip is part of its padding, so a hidden
                // tip leaves no gap.
                padding: const EdgeInsets.fromLTRB(16.0, 8.0, 16.0, 0.0),
                animate: false,
              ),
          ],
        );
      },
    );
  }
}
