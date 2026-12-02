import 'dart:async';

import 'package:flutter/material.dart';

import 'package:matrix/matrix.dart';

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
            // Shown only at the live end of the timeline: the indicator covers
            // the foot of the message list, and a learner reading earlier
            // messages should not have it drawn over them.
            final atLiveEnd =
                TypingIndicatorSlot.isScrolledToBottom(
                  controller.scrollController,
                ) &&
                controller.timeline?.canRequestFuture != true;
            final shownUsers = atLiveEnd ? typingUsers : const <User>[];
            final theme = Theme.of(context);
            return Container(
              width: double.infinity,
              alignment: Alignment.center,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: FluffyThemes.maxTimelineWidth,
                ),
                child: TypingIndicatorSlot(
                  indicator: shownUsers.isEmpty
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
                                    mxContent: shownUsers.first.avatarUrl,
                                    userId: shownUsers.first.id,
                                    name: shownUsers.first.localizedDisplayname(
                                      L10n.of(context),
                                    ),
                                  ),
                                  if (shownUsers.length == 2)
                                    Padding(
                                      padding: const EdgeInsets.only(left: 16),
                                      child: Avatar(
                                        size: TypingIndicatorSlot.avatarSize,
                                        mxContent: shownUsers.last.avatarUrl,
                                        userId: shownUsers.last.id,
                                        name: shownUsers.last
                                            .localizedDisplayname(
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
                ),
              ),
            );
          },
        );
      },
    );
  }
}

/// The box the typing indicator fades in and out of.
///
/// The chat draws the slot over the foot of the timeline instead of placing it
/// in the message list. As a row of the list, each change of the typing state
/// moved every message (#9928).
class TypingIndicatorSlot extends StatelessWidget {
  /// The indicator to show, or null while nobody is typing.
  final Widget? indicator;

  const TypingIndicatorSlot({required this.indicator, super.key});

  static const double avatarSize = Avatar.defaultSize / 2;
  static const double _verticalPadding = 4;
  static const double height = avatarSize + 2 * _verticalPadding;

  /// Whether the timeline is at its bottom, not scrolled up at all.
  static bool isScrolledToBottom(ScrollController scrollController) =>
      !scrollController.hasClients || scrollController.position.pixels <= 0;

  @override
  Widget build(BuildContext context) {
    final indicator = this.indicator;
    return SizedBox(
      height: height,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: 8,
          vertical: _verticalPadding,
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
