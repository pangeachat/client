import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';

/// Mounts the writing-assistance ring in the composer. Where writing
/// assistance runs (every room but a Medium or Hard session) it builds the
/// ring as it always has. A Medium session shows it disabled, and a tap says
/// writing help is off in Medium (`Choreographer.requestWritingAssistance` is
/// the matching check where a check is requested), except while a goal hint
/// is waiting: the hint is part of the activity, so the ring is live then and
/// opens it. A Hard session is played by call and has no composer, so nothing
/// is built there.
class WritingAssistanceRingGate extends StatelessWidget {
  final Room room;
  final WidgetBuilder builder;

  /// Whether a goal hint is waiting behind the ring, and what says it may
  /// have changed. Without them the ring is never live in a Medium session.
  final bool Function()? hintWaiting;
  final Listenable? hintChanges;

  const WritingAssistanceRingGate({
    super.key,
    required this.room,
    required this.builder,
    this.hintWaiting,
    this.hintChanges,
  });

  @override
  Widget build(BuildContext context) {
    final changes = hintChanges;
    return changes == null
        ? _RingGate(this)
        : ListenableBuilder(
            listenable: changes,
            builder: (context, _) => _RingGate(this),
          );
  }
}

class _RingGate extends StatelessWidget {
  final WritingAssistanceRingGate gate;

  const _RingGate(this.gate);

  @override
  Widget build(BuildContext context) {
    final room = gate.room;
    final builder = gate.builder;
    final level = room.playLevel;
    if (level.writingAssistanceOn) return builder(context);
    if (level != PlayLevel.medium) return const SizedBox.shrink();
    // The ring keeps one place in the tree whether or not a hint is waiting.
    // The first letter typed ends the wait; were the ring rebuilt under a
    // different parent at that moment, a browser running the app with
    // semantics on would drop the letter and every one after it.
    final live = gate.hintWaiting?.call() ?? false;
    final l10n = L10n.of(context);
    final notice = l10n.writingHelpOffInMedium(PlayLevel.medium.title(l10n));
    void explain() {
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBarAnnounced(
        SnackBar(content: Text(notice), showCloseIcon: true),
      );
    }

    // Disabled, pointer, keyboard and screen reader all reach [explain] and
    // nothing else: the ring underneath takes no taps, no focus and no
    // semantics actions, so it can never run a check or open the paywall from
    // here. The shared target paints the keyboard-only focus ring over the
    // faded ring.
    //
    // The container is the ring's one fixed place among the message row's
    // semantics nodes, and stays a plain group: the button of either state is
    // a node of its own inside it, never merged up into it.
    return Semantics(
      container: true,
      explicitChildNodes: true,
      child: Stack(
        alignment: Alignment.center,
        children: [
          ExcludeFocus(
            excluding: !live,
            child: AbsorbPointer(
              absorbing: !live,
              child: ExcludeSemantics(
                excluding: !live,
                // Disabled, it stays still: no pulse or spin.
                child: TickerMode(
                  enabled: live,
                  child: Opacity(
                    opacity: live ? 1 : 0.5,
                    child: builder(context),
                  ),
                ),
              ),
            ),
          ),
          if (!live)
            Positioned.fill(
              child: FocusRingTapTarget(
                onTap: explain,
                shape: const CircleBorder(),
                label: notice,
                child: const SizedBox.expand(),
              ),
            ),
        ],
      ),
    );
  }
}
