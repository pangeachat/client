import 'dart:math' show max;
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
/// no full screen. It fits a short window by the rule at
/// `FluffyThemes.shortScreenHeight`, measured from the room it is given.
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

  static const double _fullAvatar = 140;
  static const double _nameGap = 14;
  static const double _statusGap = 16;

  /// The height of the name, the status line and the gaps under them.
  double _textBlock(
    BuildContext context,
    TextStyle? nameStyle,
    TextStyle? statusStyle,
  ) {
    final scaler = MediaQuery.textScalerOf(context);
    // Rounded up, as a laid-out line of text is.
    double line(TextStyle? style) =>
        (scaler.scale(style?.fontSize ?? 16) * (style?.height ?? 1.5))
            .ceilToDouble();
    return line(nameStyle) + _nameGap + line(statusStyle) + _statusGap;
  }

  /// How many caption lines [room] holds under the face and [textBlock]:
  /// three always, and more, up to six, only where the face still fits at
  /// its full size above them.
  int _captionLines(BuildContext context, double room, double textBlock) {
    final spare = room - _fullAvatar - CallPanel.avatarGap - textBlock;
    return (spare / BotCallCaptions.lineHeightOf(context)).floor().clamp(
      BotCallCaptions.minLines,
      BotCallCaptions.maxLines,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final theme = Theme.of(context);
    final nameStyle = theme.textTheme.headlineSmall;
    final statusStyle = theme.textTheme.titleMedium;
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
                      child: LayoutBuilder(
                        builder: (context, centre) {
                          final textBlock = _textBlock(
                            context,
                            nameStyle,
                            statusStyle,
                          );
                          final lines = _captionLines(
                            context,
                            centre.maxHeight,
                            textBlock,
                          );
                          final captionsHeight =
                              lines * BotCallCaptions.lineHeightOf(context);
                          // What is left for a hint once the face has given
                          // way: a longer hint scrolls there.
                          final hintRoom = max(
                            0.0,
                            centre.maxHeight - textBlock - captionsHeight,
                          );
                          return Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              // As a friend call's face: the one part that
                              // gives way, shrinking first and leaving
                              // altogether when too little is left to read as
                              // a face.
                              Flexible(
                                child: LayoutBuilder(
                                  builder: (context, box) {
                                    final room =
                                        box.maxHeight - CallPanel.avatarGap;
                                    if (room < CallPanel.minAvatar) {
                                      return const SizedBox.shrink();
                                    }
                                    return Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: CallPanel.avatarGap,
                                      ),
                                      child: BotCallAvatar(
                                        size: room < _fullAvatar
                                            ? room
                                            : _fullAvatar,
                                        phase: _phase(),
                                        botLevel: session.botLevel,
                                        micLevel: session.micLevel,
                                      ),
                                    );
                                  },
                                ),
                              ),
                              // One line each, as [_textBlock] counts them.
                              Text(
                                l10n.botDisplayName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: nameStyle?.copyWith(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: _nameGap),
                              Text(
                                session.statusLine(l10n),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: statusStyle?.copyWith(
                                  color: Colors.white70,
                                ),
                              ),
                              const SizedBox(height: _statusGap),
                              ValueListenableBuilder<String?>(
                                valueListenable: session.hint,
                                builder: (context, hint, _) {
                                  // Too short a screen for both: a hint is
                                  // what the learner asked for, so it takes
                                  // the captions' place while it shows.
                                  final swap =
                                      hint != null &&
                                      hintRoom <
                                          BotCallCaptions.minLines *
                                              BotCallCaptions.lineHeightOf(
                                                context,
                                              );
                                  return Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!swap)
                                        BotCallCaptions(
                                          caption: session.controller.caption,
                                          visible: session.captions,
                                          lines: lines,
                                        ),
                                      if (hint != null)
                                        _BotCallHint(
                                          hint: hint,
                                          // In the captions' place it holds
                                          // their height, so nothing else
                                          // moves.
                                          constraints: swap
                                              ? BoxConstraints.tightFor(
                                                  height:
                                                      captionsHeight + hintRoom,
                                                )
                                              : BoxConstraints(
                                                  maxHeight: hintRoom,
                                                ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                            ],
                          );
                        },
                      ),
                    ),
                    // Help for the learner, apart from the call's own
                    // controls below, whose order is fixed.
                    _BotCallHelp(session: session),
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

/// "Say that again" and "Hint": two quiet buttons above the call's controls.
/// They wrap onto two lines rather than overflow.
class _BotCallHelp extends StatelessWidget {
  final BotCallSession session;
  const _BotCallHelp({required this.session});

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final style = TextButton.styleFrom(foregroundColor: Colors.white);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 4,
        children: [
          Tooltip(
            message: l10n.botCallRepeatTooltip,
            child: TextButton.icon(
              style: style,
              icon: const Icon(Icons.replay),
              label: Text(l10n.botCallRepeat),
              onPressed: session.canRepeat ? session.repeatLastLine : null,
            ),
          ),
          Tooltip(
            message: l10n.botCallHintTooltip,
            child: TextButton.icon(
              style: style,
              icon: const Icon(Icons.lightbulb_outline),
              label: Text(l10n.botCallHint),
              onPressed: session.canHint ? session.requestHint : null,
            ),
          ),
        ],
      ),
    );
  }
}

/// The hint, until the learner or the bot next speaks: under the captions, or
/// in their place on a screen too short for both. One longer than its
/// [constraints] scrolls, with its scroll bar showing as the captions' does.
class _BotCallHint extends StatefulWidget {
  final String hint;
  final BoxConstraints constraints;
  const _BotCallHint({required this.hint, required this.constraints});

  @override
  State<_BotCallHint> createState() => _BotCallHintState();
}

class _BotCallHintState extends State<_BotCallHint> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ConstrainedBox(
      constraints: widget.constraints,
      child: ScrollbarTheme(
        // The panel is dark whatever the app's theme is.
        data: const ScrollbarThemeData(
          thumbColor: WidgetStatePropertyAll(Colors.white38),
        ),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _scroll,
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 0),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: Column(
                children: [
                  Text(
                    L10n.of(context).botCallHintHeading,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: Colors.white60,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    widget.hint,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyLarge?.copyWith(
                      color: Colors.white,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
