import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:fluffychat/features/bot_call/bot_call_avatar.dart';
import 'package:fluffychat/features/bot_call/bot_call_captions.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';

/// A call with Pangea Bot, shown inside its activity session where a friend
/// call shows: the same dark panel under the goal header, the bot's face
/// where a friend's avatar sits, its name, the timer, the bot's words as
/// captions (on by default, one tap to hide), mute and hang up. No camera,
/// no full screen.
class BotCallHost extends StatelessWidget {
  final String roomId;

  /// Clear of the activity's floating goal header, as [CallPanel] is.
  final double topInset;

  /// Whether this screen docks a minimized call under the activity's goals,
  /// as [ChatCallHost.docksUnderGoals]: decided by the screen that builds
  /// both, so this host and the docked tile flip in the same frame.
  final bool docksUnderGoals;

  const BotCallHost({
    required this.roomId,
    this.topInset = 0,
    this.docksUnderGoals = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<BotCallSession?>(
    valueListenable: BotCallSession.active,
    builder: (context, _, _) {
      final session = BotCallSession.presentedIn(roomId);
      if (session == null) return const SizedBox.shrink();
      return ListenableBuilder(
        listenable: session,
        builder: (context, _) {
          // Minimized, it is the tile docked under the goals; still
          // presented here, so the app's floating tile stays away. On a
          // screen that does not dock it stays the panel, as a friend call.
          if (session.minimized && docksUnderGoals) {
            return _Presenting(
              session: session,
              child: const SizedBox.shrink(),
            );
          }
          return Positioned.fill(
            child: _Presenting(
              session: session,
              child: _BotCallPanel(
                session: session,
                topInset: topInset,
                canMinimize: docksUnderGoals,
              ),
            ),
          );
        },
      );
    },
  );
}

/// Tells the call it is shown on its screen while this is mounted, so the
/// app's floating call tile stands down, as a friend call's panel does.
class _Presenting extends StatefulWidget {
  final BotCallSession session;
  final Widget child;
  const _Presenting({required this.session, required this.child});

  @override
  State<_Presenting> createState() => _PresentingState();
}

class _PresentingState extends State<_Presenting> {
  late BotCallSession _attached;

  @override
  void initState() {
    super.initState();
    _attached = widget.session..attachPresenter();
  }

  @override
  void didUpdateWidget(_Presenting old) {
    super.didUpdateWidget(old);
    if (!identical(old.session, widget.session)) {
      _attached.detachPresenter();
      _attached = widget.session..attachPresenter();
    }
  }

  @override
  void dispose() {
    _attached.detachPresenter();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

class _BotCallPanel extends StatelessWidget {
  final BotCallSession session;
  final double topInset;

  /// Whether Minimize is offered: only where it docks the call.
  final bool canMinimize;

  const _BotCallPanel({
    required this.session,
    required this.topInset,
    required this.canMinimize,
  });

  BotCallAvatarPhase _phase() {
    final controller = session.controller;
    if (session.connectedAt == null) return BotCallAvatarPhase.connecting;
    if (controller.ended) return BotCallAvatarPhase.ended;
    if (!controller.connected) return BotCallAvatarPhase.reconnecting;
    return BotCallAvatarPhase.live;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final media = MediaQuery.of(context);
    // Opaque to the semantics tree, as [CallPanel] is: on web with semantics
    // on, the chat it covers must not stay clickable through it (#8681).
    return Semantics(
      container: true,
      hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
      child: MediaQuery(
        data: media.padding.top >= topInset
            ? media
            : media.copyWith(padding: media.padding.copyWith(top: topInset)),
        child: Material(
          color: const Color(0xFF14131A),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  theme.colorScheme.primary.withValues(alpha: 0.28),
                  const Color(0xFF14131A),
                ],
              ),
            ),
            child: SafeArea(
              child: ListenableBuilder(
                listenable: session,
                builder: (context, _) => Column(
                  children: [
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Flexible(
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 20),
                              child: BotCallAvatar(
                                phase: _phase(),
                                botLevel: session.botLevel,
                                micLevel: session.micLevel,
                              ),
                            ),
                          ),
                          Text(
                            l10n.botDisplayName,
                            style: theme.textTheme.headlineSmall?.copyWith(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 14),
                          Text(
                            session.statusLine(l10n),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: Colors.white70,
                            ),
                          ),
                          const SizedBox(height: 16),
                          BotCallCaptions(
                            caption: session.controller.caption,
                            visible: session.captions,
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Text(
                        l10n.activityCallRecordingNotice,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: Colors.white38,
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(bottom: 28, top: 16),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        // The same order as a friend call played as an
                        // activity: minimize, the call's own extra, mute,
                        // and hang up last.
                        children: [
                          // To the tile under the goals, as a friend call;
                          // offered only where the screen docks it.
                          if (canMinimize) ...[
                            CallButton(
                              icon: Icons.expand_more,
                              label: l10n.callMinimize,
                              background: Colors.white.withValues(alpha: 0.14),
                              foreground: Colors.white,
                              onPressed: session.minimize,
                            ),
                            const SizedBox(width: 22),
                          ],
                          CallButton(
                            icon: session.captions
                                ? Icons.closed_caption
                                : Icons.closed_caption_off,
                            label: session.captions
                                ? l10n.botCallHideCaptions
                                : l10n.botCallShowCaptions,
                            background: Colors.white.withValues(alpha: 0.14),
                            foreground: Colors.white,
                            onPressed: session.toggleCaptions,
                          ),
                          const SizedBox(width: 22),
                          CallButton(
                            icon: session.muted ? Icons.mic_off : Icons.mic,
                            label: session.muted
                                ? l10n.callUnmute
                                : l10n.callMute,
                            background: Colors.white.withValues(alpha: 0.14),
                            foreground: Colors.white,
                            onPressed: session.canToggleMute
                                ? session.toggleMute
                                : null,
                          ),
                          const SizedBox(width: 22),
                          CallButton(
                            icon: Icons.call_end,
                            label: l10n.callHangUp,
                            background: const Color(0xFFD32F2F),
                            foreground: Colors.white,
                            large: true,
                            onPressed: session.hangUp,
                          ),
                        ],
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
