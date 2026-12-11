import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';

/// Mounts the writing-assistance ring in the composer. Where writing
/// assistance runs (every room but a Medium or Hard session) it builds the
/// ring as it always has. A Medium session shows it disabled, and a tap says
/// writing help is off in Medium (`Choreographer.requestWritingAssistance` is
/// the matching check where a check is requested). A Hard session is played
/// by call and has no composer, so nothing is built there.
class WritingAssistanceRingGate extends StatelessWidget {
  final Room room;
  final WidgetBuilder builder;

  const WritingAssistanceRingGate({
    super.key,
    required this.room,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final level = room.playLevel;
    if (level.writingAssistanceOn) return builder(context);
    if (level != PlayLevel.medium) return const SizedBox.shrink();
    final l10n = L10n.of(context);
    final notice = l10n.writingHelpOffInMedium(PlayLevel.medium.title(l10n));
    void explain() {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBarAnnounced(
        SnackBar(content: Text(notice), showCloseIcon: true),
      );
    }

    // Pointer, keyboard and screen reader all reach [explain] and nothing
    // else: the ring inside takes no taps, no focus and no semantics actions,
    // so it can never run a check or open the paywall from here.
    return FocusableActionDetector(
      mouseCursor: SystemMouseCursors.click,
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            explain();
            return null;
          },
        ),
      },
      child: Semantics(
        button: true,
        enabled: false,
        label: notice,
        onTap: explain,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: explain,
          child: ExcludeSemantics(
            child: ExcludeFocus(
              child: AbsorbPointer(
                // Disabled, so it stays still: no pulse or spin.
                child: TickerMode(
                  enabled: false,
                  child: Opacity(opacity: 0.5, child: builder(context)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
