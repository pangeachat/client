import 'package:flutter/material.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/pressable_button.dart';
import 'package:fluffychat/routes/courses/course_objectives/mission_xp_ring.dart';

/// The Mission card's main action, "Conversation": the page's one solid
/// button. It always reads the same; [action] and [target] say in its tooltip
/// and accessible name what it does with which activity, the highlighted first
/// card of the row under it.
class MissionPlayButton extends StatelessWidget {
  final VoidCallback? onPressed;

  /// "Next activity", "Continue activity" or "Play again".
  final String action;

  /// The activity it opens, or null when there is none to name.
  final String? target;

  const MissionPlayButton({
    required this.onPressed,
    required this.action,
    this.target,
    super.key,
  });

  /// The height it shares with Practice beside it.
  static const double height = 46.0;
  static const BorderRadius radius = BorderRadius.all(Radius.circular(999.0));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final enabled = onPressed != null;
    final fill = enabled ? scheme.primary : scheme.surfaceContainerHighest;
    final ink = enabled ? scheme.onPrimary : scheme.onSurfaceVariant;
    final target = this.target;
    final l10n = L10n.of(context);
    final detail = target == null
        ? action
        : l10n.missionPlayTarget(action, target);
    return Tooltip(
      message: detail,
      excludeFromSemantics: true,
      child: Semantics(
        button: true,
        enabled: enabled,
        // Leads with the words on the button, for voice control.
        label: '${l10n.missionConversation}, $detail',
        // The pressable below is excluded, so the tap is published here.
        onTap: onPressed,
        child: ExcludeSemantics(
          child: PressableButton(
            borderRadius: radius,
            color: fill,
            buttonHeight: 4.0,
            onPressed: onPressed,
            builder: (context, depressed, shadowColor) => Container(
              height: height,
              alignment: Alignment.center,
              padding: const EdgeInsets.symmetric(horizontal: 14.0),
              decoration: BoxDecoration(
                color: depressed ? shadowColor : fill,
                borderRadius: radius,
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6.0,
                  children: [
                    Icon(
                      MissionRingPalette.conversationIcon,
                      size: 18.0,
                      color: ink,
                    ),
                    Text(
                      l10n.missionConversation,
                      maxLines: 1,
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: ink,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
