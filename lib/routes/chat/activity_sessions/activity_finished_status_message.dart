import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_chat_controller.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

/// Bottom status bar for a session the user has finished while others are
/// still going: the waiting state, with a way back in. The learner's own card
/// shows in the chat meanwhile, with its own loading and error states
/// (`ActivitySummaryCards`), so the bar stays collapsed and the rating card
/// above it doesn't get pushed around (#8018). Saving is automatic
/// (ActivityAutoSaveService) — there is no manual save step here.
class ActivityFinishedStatusMessage extends StatelessWidget {
  final ActivityChatController activityController;

  const ActivityFinishedStatusMessage({
    super.key,
    required this.activityController,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final room = activityController.room;

    // The summary view recomputes on every role and membership change, so the
    // bar follows the room as learners finish or leave.
    return ValueListenableBuilder(
      valueListenable: activityController.summaryView,
      builder: (context, _, _) => AnimatedSize(
        alignment: Alignment.bottomCenter,
        duration: FluffyThemes.animationDuration,
        child: room.hasCompletedRole && !room.isActivityFinished
            ? Container(
                padding: const EdgeInsets.all(12.0),
                decoration: BoxDecoration(
                  color: theme.colorScheme.surface,
                  border: Border(top: BorderSide(color: theme.dividerColor)),
                ),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 400),
                    child: _WaitSection(
                      // A discussion never waits for others: each student
                      // ends their own seat.
                      waitsForOthers:
                          !(room.activityMode?.endsPerSeat ?? false),
                      // A session played by call has its seat finished by
                      // the bot, so there is no "Wait, I'm not done" there.
                      onContinue: room.playLevel == PlayLevel.hard
                          ? null
                          : () => showFutureLoadingDialog(
                              context: context,
                              future: room.continueActivity,
                            ),
                    ),
                  ),
                ),
              )
            : const SizedBox(),
      ),
    );
  }
}

class _WaitSection extends StatelessWidget {
  final bool waitsForOthers;
  final VoidCallback? onContinue;

  const _WaitSection({required this.waitsForOthers, required this.onContinue});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      spacing: 12,
      children: [
        if (waitsForOthers)
          Text(
            L10n.of(context).waitingForOthersToFinish,
            style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
            textAlign: TextAlign.center,
          ),
        if (onContinue != null)
          ElevatedButton(
            onPressed: onContinue,
            style: ElevatedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              foregroundColor: theme.colorScheme.primary,
              backgroundColor: theme.colorScheme.surface,
              side: BorderSide(
                color: theme.brightness == Brightness.light
                    ? theme.colorScheme.primary.withAlpha(120)
                    : theme.colorScheme.primaryContainer,
              ),
            ),
            child: Text(
              L10n.of(context).waitNotDone,
              style: const TextStyle(fontSize: 12),
            ),
          ),
      ],
    );
  }
}
