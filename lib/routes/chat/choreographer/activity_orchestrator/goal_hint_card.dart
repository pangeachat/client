import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/choreographer/activity_orchestrator/orchestrator_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer_state_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/writing_assistance_popup.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/writing_asssitance_popup_manager.dart';

/// The orchestrator's hint on the learner's current goal, in the popup slot
/// above the message field (#10084). Opened from the lightbulb while the
/// composer is empty; closed by its own button, the lightbulb, or the first
/// typed character, as the suggestion card is.
class GoalHintCard extends StatefulWidget {
  final OrchestratorController controller;
  final WritingAssistancePopupManager popupManager;

  /// The height available in the shared popup slot above the input field.
  final double maxHeight;

  const GoalHintCard({
    required this.controller,
    required this.popupManager,
    required this.maxHeight,
    super.key,
  });

  @override
  State<GoalHintCard> createState() => _GoalHintCardState();
}

class _GoalHintCardState extends State<GoalHintCard> {
  Choreographer get _choreographer => widget.popupManager.choreographer;

  @override
  void initState() {
    super.initState();
    // Notified for the hint as well as for the composer.
    _choreographer.addListener(_onChange);
  }

  @override
  void dispose() {
    _choreographer.removeListener(_onChange);
    super.dispose();
  }

  void _onChange() {
    if (!mounted) return;
    if (_choreographer.assistanceState != AssistanceStateEnum.hinting) {
      widget.popupManager.close();
      return;
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = L10n.of(context);
    final hint = widget.controller.hint.value;
    // With no hint yet, the goal itself is the help.
    final hasHint = hint.isNotEmpty;
    final style = theme.textTheme.bodyLarge ?? const TextStyle();
    // The popup wrapper is always built: disposing it is the only thing that
    // tells the manager the card is gone (#8980).
    return WritingAssistancePopup(
      widget.popupManager,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsetsDirectional.only(
                  start: 12.0,
                  top: 8.0,
                  bottom: 8.0,
                ),
                child: Text.rich(
                  key: const ValueKey('goal-hint-card-text'),
                  TextSpan(
                    children: [
                      TextSpan(
                        text:
                            '${hasHint ? l10n.goalHint : l10n.currentGoalLabel}: ',
                        style: style.copyWith(
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                      TextSpan(
                        text: hasHint
                            ? hint
                            : widget.controller.currentGoalText.value,
                        style: style.copyWith(fontStyle: FontStyle.italic),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: l10n.close,
              icon: const Icon(Icons.close),
              color: theme.iconTheme.color,
              onPressed: widget.popupManager.close,
            ),
          ],
        ),
      ),
    );
  }
}
