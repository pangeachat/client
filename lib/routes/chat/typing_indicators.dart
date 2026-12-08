import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/extensions/localized_display_name_extension.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/matrix.dart';

class TypingIndicators extends StatelessWidget {
  final ChatController controller;
  const TypingIndicators(this.controller, {super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Object>(
      stream: controller.room.client.onSync.stream.where(
        (syncUpdate) =>
            syncUpdate.rooms?.join?[controller.room.id]?.ephemeral?.any(
              (ephemeral) => ephemeral.type == 'm.typing',
            ) ??
            false,
      ),
      builder: (context, _) {
        final typingUsers = controller.room.typingUsers
          ..removeWhere((u) => u.stateKey == Matrix.of(context).client.userID);

        return ListenableBuilder(
          listenable: controller.scrollController,
          builder: (context, _) {
            // The list builds this row only when no newer messages are left
            // to load, so the bottom of the scroll is the live end.
            final atLiveEnd = TypingIndicatorSlot.isScrolledToBottom(
              controller.scrollController,
            );
            final theme = Theme.of(context);
            return TypingIndicatorSlot(
              atLiveEnd: atLiveEnd,
              indicator: typingUsers.isEmpty
                  ? null
                  : Row(
                      children: [
                        Container(
                          alignment: Alignment.center,
                          height: TypingIndicatorSlot.avatarSize,
                          width: Avatar.defaultSize,
                          child: Stack(
                            children: [
                              Avatar(
                                size: TypingIndicatorSlot.avatarSize,
                                mxContent: typingUsers.first.avatarUrl,
                                userId: typingUsers.first.id,
                                name: typingUsers.first.localizedDisplayname(
                                  L10n.of(context),
                                ),
                              ),
                              if (typingUsers.length == 2)
                                Padding(
                                  padding: const EdgeInsets.only(left: 16),
                                  child: Avatar(
                                    size: TypingIndicatorSlot.avatarSize,
                                    mxContent: typingUsers.last.avatarUrl,
                                    userId: typingUsers.last.id,
                                    name: typingUsers.last.localizedDisplayname(
                                      L10n.of(context),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Material(
                          color: theme.colorScheme.surfaceContainerHigh,
                          borderRadius: const BorderRadius.all(
                            Radius.circular(AppConfig.borderRadius),
                          ),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: _TypingDots(),
                          ),
                        ),
                      ],
                    ),
            );
          },
        );
      },
    );
  }
}

/// The bottom row of the message list, where the typing indicator shows.
///
/// At the live end of the timeline the row opens while someone is typing,
/// sliding the messages up so the indicator sits below the latest one instead
/// of over it (#9987), and closes when they stop. Once the learner has
/// scrolled up at all, the row keeps the height it had: in the reversed list a
/// change to this row's height moves every message, and a learner reading
/// earlier messages must not have them move under them (#9928).
class TypingIndicatorSlot extends StatefulWidget {
  /// The indicator to show, or null while nobody is typing.
  final Widget? indicator;

  /// Whether the timeline is at its live end, not scrolled up at all.
  final bool atLiveEnd;

  const TypingIndicatorSlot({
    required this.indicator,
    required this.atLiveEnd,
    super.key,
  });

  static const double avatarSize = Avatar.defaultSize / 2;
  static const double _verticalPadding = 4;
  static const double height = avatarSize + 2 * _verticalPadding;

  /// Whether the timeline is at its bottom, not scrolled up at all.
  static bool isScrolledToBottom(ScrollController scrollController) =>
      !scrollController.hasClients || scrollController.position.pixels <= 0;

  @override
  State<TypingIndicatorSlot> createState() => _TypingIndicatorSlotState();
}

class _TypingIndicatorSlotState extends State<TypingIndicatorSlot>
    with SingleTickerProviderStateMixin, AutomaticKeepAliveClientMixin {
  /// How open the row is, from closed (0) to room for the indicator (1).
  /// Follows the typing state only at the live end. Once the learner scrolls
  /// up it stops where it is, even partway through opening or closing.
  late final AnimationController _openness = AnimationController(
    vsync: this,
    duration: FluffyThemes.animationDuration,
    value: widget.atLiveEnd && widget.indicator != null ? 1 : 0,
  );

  late final Animation<double> _sizeFactor = CurvedAnimation(
    parent: _openness,
    curve: FluffyThemes.animationCurve,
  );

  // Kept when scrolled far off screen, so a row held open while the learner
  // reads earlier messages is not rebuilt closed.
  @override
  bool get wantKeepAlive => true;

  @override
  void didUpdateWidget(TypingIndicatorSlot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.atLiveEnd) {
      _openness.stop();
    } else if (widget.indicator != null) {
      _openness.forward();
    } else {
      _openness.reverse();
    }
  }

  @override
  void dispose() {
    _openness.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final indicator = widget.indicator;
    return SizeTransition(
      sizeFactor: _sizeFactor,
      alignment: Alignment.topCenter,
      child: SizedBox(
        height: TypingIndicatorSlot.height,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: 8,
            vertical: TypingIndicatorSlot._verticalPadding,
          ),
          child: AnimatedSwitcher(
            duration: FluffyThemes.animationDuration,
            switchInCurve: FluffyThemes.animationCurve,
            switchOutCurve: FluffyThemes.animationCurve,
            child: indicator == null
                ? const SizedBox.expand()
                : KeyedSubtree(
                    key: const ValueKey('typing-indicator'),
                    child: indicator,
                  ),
          ),
        ),
      ),
    );
  }
}

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => __TypingDotsState();
}

class __TypingDotsState extends State<_TypingDots> {
  int _tick = 0;

  late final Timer _timer;

  static const Duration animationDuration = Duration(milliseconds: 300);

  @override
  void initState() {
    _timer = Timer.periodic(animationDuration, (_) {
      if (!mounted) {
        return;
      }
      setState(() {
        _tick = (_tick + 1) % 4;
      });
    });
    super.initState();
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    const size = 8.0;

    return Row(
      mainAxisSize: .min,
      children: [
        for (var i = 1; i <= 3; i++)
          AnimatedContainer(
            duration: animationDuration * 1.5,
            curve: FluffyThemes.animationCurve,
            width: size,
            height: _tick == i ? size * 2 : size,
            margin: EdgeInsets.symmetric(
              horizontal: 2,
              vertical: _tick == i ? 4 : 8,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(size * 2),
              color: theme.colorScheme.secondary,
            ),
          ),
      ],
    );
  }
}
