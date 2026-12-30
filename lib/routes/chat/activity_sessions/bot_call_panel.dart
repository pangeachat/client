import 'dart:math' show max, min;
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/bot_call/bot_call_avatar.dart';
import 'package:fluffychat/features/bot_call/bot_call_captions.dart';
import 'package:fluffychat/features/bot_call/bot_call_session.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/calls/chat_call_host.dart';

/// A call with Pangea Bot, shown inside its activity session where a friend
/// call shows: a dark panel under the goal header, which goes dark with it
/// ([BotCallHeaderTheme]), the bot's face where a friend's avatar sits, the
/// timer, the bot's words as captions (on by default, one tap to hide), a
/// hint when the learner asks for one, and one row of controls. No camera, no
/// full screen. It fits a short window by the rule at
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

/// The app's dark theme for [child], a part of the session's goal header,
/// while a bot call's panel fills the screen under it: the panel is dark in
/// both modes, so a light header over it would mix the two.
class BotCallHeaderTheme extends StatelessWidget {
  final String roomId;

  /// As [BotCallHost.docksUnderGoals].
  final bool docksUnderGoals;
  final Widget child;

  const BotCallHeaderTheme({
    required this.roomId,
    required this.docksUnderGoals,
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<BotCallSession?>(
    valueListenable: BotCallSession.active,
    builder: (context, call, _) => ListenableBuilder(
      listenable: Listenable.merge([?call]),
      // Always a Theme, so the header keeps its state as a call comes and goes.
      builder: (context, _) => Theme(
        data: botCallPanelCovers(roomId, docksUnderGoals: docksUnderGoals)
            ? FluffyThemes.darkOf(context)
            : Theme.of(context),
        child: child,
      ),
    ),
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

  /// Between the face and the words under it. Small, because the avatar's
  /// square already holds about 18 clear below the face's ring at full size.
  static const double _faceGap = 2;
  static const double _statusGap = 14;

  /// The least clear space above and below the hint.
  static const double _hintGap = 16;

  /// How many caption lines [room] holds under the face and [textBlock]:
  /// three always, and more, up to six, only where the face still fits at
  /// its full size above them and a hint below them.
  int _captionLines(BuildContext context, double room, double textBlock) {
    final spare =
        room -
        _fullAvatar -
        _faceGap -
        textBlock -
        _hintGap * 2 -
        _BotCallHint.minHeightOf(context);
    return (spare / BotCallCaptions.lineHeightOf(context)).floor().clamp(
      BotCallCaptions.minLines,
      BotCallCaptions.maxLines,
    );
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
                builder: (context, _) => Stack(
                  children: [
                    Column(
                      children: [
                        Expanded(
                          child: ValueListenableBuilder<String?>(
                            valueListenable: session.hint,
                            builder: (context, hint, _) => LayoutBuilder(
                              builder: (context, centre) => _centre(
                                context,
                                room: centre.maxHeight,
                                hint: hint,
                              ),
                            ),
                          ),
                        ),
                        _BotCallControls(session: session),
                      ],
                    ),
                    // The clock belongs to the whole call, not to the bot's
                    // turn, so it is in the corner, apart from the bot.
                    if (session.clockLine(l10n) case final clock?)
                      PositionedDirectional(
                        top: 12,
                        start: 16,
                        child: Text(clock, style: _statusStyle(context)),
                      ),
                    // To the tile under the goals; offered only where the
                    // screen docks it. In the other corner, so the row below
                    // holds only the call's own controls.
                    if (canMinimize)
                      PositionedDirectional(
                        top: 0,
                        end: 0,
                        child: IconButton(
                          tooltip: l10n.callMinimize,
                          icon: const Icon(
                            Icons.expand_more,
                            color: Colors.white,
                          ),
                          onPressed: session.minimize,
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

  static TextStyle? _statusStyle(BuildContext context) =>
      Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white70);

  /// The bot's side of the call (its face, how the call stands when that takes
  /// words, and what it says) with the
  /// learner's [hint] apart from it below, in the [room] above the controls.
  Widget _centre(
    BuildContext context, {
    required double room,
    required String? hint,
  }) {
    final l10n = L10n.of(context);
    final statusStyle = _statusStyle(context);
    // Rounded up, as a laid-out line of text is.
    final statusHeight =
        (MediaQuery.textScalerOf(context).scale(statusStyle?.fontSize ?? 16) *
                (statusStyle?.height ?? 1.5))
            .ceilToDouble();
    // Held with or without a line of words: without one it keeps the captions
    // clear of the corners when there is no face above them.
    final textBlock = statusHeight + _statusGap;
    final inWords = session.clockLine(l10n) == null;
    final lines = _captionLines(context, room, textBlock);
    final captionsHeight = lines * BotCallCaptions.lineHeightOf(context);
    // What is left for a hint once the face has given way: a longer hint
    // scrolls there.
    final hintRoom = max(0.0, room - textBlock - captionsHeight - _hintGap * 2);
    // Too short a screen for both: a hint is what the learner asked for, so
    // it takes the captions' place while it shows.
    final swap = hint != null && hintRoom < _BotCallHint.minHeightOf(context);
    return Column(
      // The free height is shared above, between and below the two.
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // As a friend call's face: the one part that gives way,
              // shrinking first and leaving altogether when too little is
              // left to read as a face.
              Flexible(
                child: LayoutBuilder(
                  builder: (context, box) {
                    final room = box.maxHeight - _faceGap;
                    if (room < CallPanel.minAvatar) {
                      return SizedBox(
                        height: inWords ? 0 : min(textBlock, box.maxHeight),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: _faceGap),
                      child: BotCallAvatar(
                        size: min(room, _fullAvatar),
                        phase: _phase(),
                        botLevel: session.botLevel,
                        micLevel: session.micLevel,
                      ),
                    );
                  },
                ),
              ),
              // One line, as [textBlock] counts it.
              if (inWords) ...[
                Text(
                  session.statusLine(l10n),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: statusStyle,
                ),
                const SizedBox(height: _statusGap),
              ],
              if (swap)
                _BotCallHint(
                  hint: hint,
                  // At least the captions' height, so a short one moves
                  // nothing else.
                  constraints: BoxConstraints(
                    minHeight: captionsHeight,
                    maxHeight: captionsHeight + hintRoom,
                  ),
                )
              else
                BotCallCaptions(
                  caption: session.controller.caption,
                  visible: session.captions,
                  lines: lines,
                ),
            ],
          ),
        ),
        if (hint != null && !swap)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: _hintGap),
            child: _BotCallHint(
              hint: hint,
              constraints: BoxConstraints(maxHeight: hintRoom),
            ),
          ),
      ],
    );
  }
}

/// The call's controls: one row of five the same size with no text, Hang up
/// first, then Mute, Captions, Hint and Repeat. They keep
/// [CallControl.defaultSize] down to a 360-wide phone and shrink below that.
class _BotCallControls extends StatelessWidget {
  final BotCallSession session;
  const _BotCallControls({required this.session});

  static const double _gap = 12;
  static const double _margin = 16;

  @override
  Widget build(BuildContext context) {
    final l10n = L10n.of(context);
    final lit = FluffyThemes.darkOf(context).colorScheme;
    final fill = Colors.white.withValues(alpha: 0.14);
    return Padding(
      padding: const EdgeInsets.fromLTRB(_margin, 14, _margin, 18),
      child: LayoutBuilder(
        builder: (context, row) {
          final size = min(
            CallControl.defaultSize,
            (row.maxWidth - _gap * 4) / 5,
          );
          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: _gap,
            children: [
              CallControl(
                icon: Icons.call_end,
                label: l10n.callHangUp,
                background: const Color(0xFFD32F2F),
                foreground: Colors.white,
                size: size,
                tooltip: true,
                onPressed: session.hangUp,
              ),
              CallControl(
                icon: session.muted ? Icons.mic_off : Icons.mic,
                label: session.muted ? l10n.callUnmute : l10n.callMute,
                background: fill,
                foreground: Colors.white,
                size: size,
                tooltip: true,
                onPressed: session.canToggleMute ? session.toggleMute : null,
              ),
              // Lit while captions are on screen.
              CallControl(
                icon: session.captions
                    ? Icons.closed_caption
                    : Icons.closed_caption_off,
                // Its name says which way it goes, so a screen reader is not
                // also told it is on.
                label: session.captions
                    ? l10n.botCallHideCaptions
                    : l10n.botCallShowCaptions,
                background: session.captions ? lit.primary : fill,
                foreground: session.captions ? lit.onPrimary : Colors.white,
                size: size,
                tooltip: true,
                onPressed: session.toggleCaptions,
              ),
              // Lit while its hint is on screen, and puts it away then.
              ValueListenableBuilder<String?>(
                valueListenable: session.hint,
                builder: (context, hint, _) => CallControl(
                  icon: hint != null
                      ? Icons.lightbulb
                      : Icons.lightbulb_outline,
                  label: l10n.botCallHint,
                  semanticsHint: l10n.botCallHintTooltip,
                  toggled: hint != null,
                  background: hint != null ? lit.primary : fill,
                  foreground: hint != null ? lit.onPrimary : Colors.white,
                  size: size,
                  tooltip: true,
                  onPressed: session.canToggleHint ? session.toggleHint : null,
                ),
              ),
              CallControl(
                icon: Icons.replay,
                label: l10n.botCallRepeat,
                semanticsHint: l10n.botCallRepeatTooltip,
                background: fill,
                foreground: Colors.white,
                size: size,
                tooltip: true,
                onPressed: session.canRepeat ? session.repeatLastLine : null,
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The hint, until the learner or the bot next speaks or the learner puts it
/// away: under a bulb in the lit control's colour, apart from the captions, or
/// in their place on a screen too short for both. One longer than its
/// [constraints] scrolls, with its scroll bar showing as the captions' does.
class _BotCallHint extends StatefulWidget {
  final String hint;
  final BoxConstraints constraints;
  const _BotCallHint({required this.hint, required this.constraints});

  static const double _bulb = 28;
  static const double _bulbGap = 8;

  /// The bulb and two lines: with less room than this the hint takes the
  /// captions' place.
  static double minHeightOf(BuildContext context) =>
      _bulb + _bulbGap + 2 * BotCallCaptions.lineHeightOf(context);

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
  Widget build(BuildContext context) => ConstrainedBox(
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
          padding: const EdgeInsets.symmetric(
            horizontal: BotCallCaptions.margin,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: Column(
              children: [
                Icon(
                  Icons.lightbulb,
                  size: _BotCallHint._bulb,
                  color: FluffyThemes.darkOf(context).colorScheme.primary,
                  // What the sentence is, for a learner who cannot see the
                  // bulb.
                  semanticLabel: L10n.of(context).botCallHint,
                ),
                const SizedBox(height: _BotCallHint._bulbGap),
                Text(
                  widget.hint,
                  textAlign: TextAlign.center,
                  style: BotCallCaptions.styleOf(
                    context,
                  ).copyWith(fontStyle: FontStyle.italic),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
