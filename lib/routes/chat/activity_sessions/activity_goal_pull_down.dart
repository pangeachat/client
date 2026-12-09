import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/pangea/common/widgets/embed_pointer_shield.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';

/// A live session's goal list, pulled down from under the chat's app bar
/// (#9929). Closed, it takes no room at all: the diamonds and the current goal
/// live in the band under the app bar's title ([ActivityGoalBand]), whose tint it shares. Open, it dims the timeline, and a tap on the dim
/// closes it ([onDismiss]).
class ActivityGoalPullDown extends StatelessWidget {
  final bool open;
  final bool isComplete;
  final Widget child;
  final VoidCallback onDismiss;

  const ActivityGoalPullDown({
    super.key,
    required this.open,
    required this.isComplete,
    required this.child,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const radius = Radius.circular(AppConfig.borderRadius);
    return Positioned.fill(
      child: Stack(
        children: [
          if (open) ...[
            // On web the panel and its dim sit over a timeline that can hold
            // a live video embed, and a click on a Flutter layer over an
            // embed is taken by the embed (#9063). The shield wins it back.
            const Positioned.fill(child: EmbedPointerShield()),
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: onDismiss,
                child: ColoredBox(
                  color: theme.colorScheme.scrim.withAlpha(100),
                ),
              ),
            ),
          ],
          // Full width, flush under the app bar, so the list reads as the
          // handle row above it growing downward.
          Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: double.infinity,
              child: ClipRect(
                child: AnimatedAlign(
                  duration: GoalHeaderConstants.openDuration,
                  curve: GoalHeaderConstants.openCurve,
                  alignment: Alignment.bottomCenter,
                  heightFactor: open ? 1.0 : 0.0,
                  child: Material(
                    color: GoalHeaderConstants.bandColor(
                      theme,
                      isComplete: isComplete,
                    ),
                    elevation: 4.0,
                    surfaceTintColor: Colors.transparent,
                    clipBehavior: Clip.antiAlias,
                    borderRadius: const BorderRadius.vertical(bottom: radius),
                    // Closed, its controls are out of the Tab order too.
                    child: ExcludeFocus(
                      excluding: !open,
                      child: SingleChildScrollView(child: child),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
