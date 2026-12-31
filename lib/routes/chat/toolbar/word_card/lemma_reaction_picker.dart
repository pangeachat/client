import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:collection/collection.dart';
import 'package:matrix/matrix.dart';
import 'package:shimmer/shimmer.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/widgets/pulsing_glow.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/lemmas/lemma_meaning_builder.dart';
import 'package:fluffychat/routes/analytics/analytics_navigation_util.dart';
import 'package:fluffychat/routes/chat/reaction_listener.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/emoji_hints.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/lemma_emoji_setter_mixin.dart';
import 'package:fluffychat/utils/frame_phase.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/matrix.dart';

class LemmaReactionPicker extends StatefulWidget {
  final LemmaMeaningBuilderState controller;
  final Event? event;
  final ConstructIdentifier constructId;
  final String langCode;
  final String? form;

  final bool enableSelection;
  final bool enableReactions;

  /// Deals every emoji face down, as a lightbulb card the learner turns over
  /// one at a time. On a practice item one of them may be the emoji on the
  /// right choice: a turn is a gamble on a clue, not a way to read them all at
  /// a glance (Will, 2026-12-13). Null shows them all.
  final EmojiHints? hints;

  /// The messenger that shows the emoji notice, resolved from the context
  /// that opened the card rather than from the card's own. A card in the root
  /// overlay sits above the workspace's messenger, so its own context reaches
  /// no Scaffold (`workspace_shell.dart`). Null uses the page the card is in.
  final ScaffoldMessengerState? messenger;

  const LemmaReactionPicker({
    super.key,
    required this.controller,
    required this.constructId,
    required this.langCode,
    required this.enableSelection,
    required this.enableReactions,
    this.event,
    this.form,
    this.messenger,
    this.hints,
  });

  @override
  LemmaReactionPickerState createState() => LemmaReactionPickerState();
}

class LemmaReactionPickerState extends State<LemmaReactionPicker>
    with LemmaEmojiSetter {
  String? _selectedEmoji;

  void _turnOver(String emoji) {
    final hints = widget.hints;
    if (hints == null || !hints.deal.turn(emoji)) return;
    setState(() {});
    hints.onTurn();
  }

  Map<String, Event> _userReactionEvents = {};

  ScaffoldMessengerState? _noticeMessenger;

  /// How many emojis the learner has chosen on this card, to tell a choice from
  /// a later one made while it was saving.
  int _choices = 0;

  StreamSubscription? _lemmaEmojiUpdateSubscription;
  ReactionListener? _reactionSubscription;

  @override
  void initState() {
    super.initState();
    _selectedEmoji = widget.constructId.userSetEmoji;
    _setEmojiSub();
    _setReactionSub();
    _setUserReactionEvents();
  }

  @override
  void didUpdateWidget(LemmaReactionPicker oldWidget) {
    if (oldWidget.constructId != widget.constructId) {
      _setSelectedEmoji(widget.constructId.userSetEmoji);
      _setEmojiSub();
    }

    if (oldWidget.event?.eventId != widget.event?.eventId) {
      _setReactionSub();
      _setUserReactionEvents();
    }

    super.didUpdateWidget(oldWidget);
  }

  @override
  void dispose() {
    _hideNotice();
    _lemmaEmojiUpdateSubscription?.cancel();
    _reactionSubscription?.dispose();
    super.dispose();
  }

  bool get _matchesL2 =>
      widget.langCode.split("-").first ==
      MatrixState.pangeaController.userController.userL2?.langCodeShort;

  void _setEmojiSub() {
    _lemmaEmojiUpdateSubscription?.cancel();
    _lemmaEmojiUpdateSubscription = Matrix.of(context)
        .analyticsDataService
        .updateDispatcher
        .lemmaUpdateStream(widget.constructId)
        .listen((update) => _setSelectedEmoji(update.emojis?.firstOrNull));
  }

  void _setReactionSub() {
    _reactionSubscription?.dispose();

    final event = widget.event;
    if (event == null) {
      _reactionSubscription = null;
      return;
    }

    _reactionSubscription = ReactionListener(
      event: event,
      onUpdate: _setUserReactionEvents,
    );
  }

  void _setSelectedEmoji(String? emoji) {
    if (_selectedEmoji != emoji) {
      setState(() => _selectedEmoji = emoji);
    }
  }

  void _setUserReactionEvents() {
    final event = widget.event;
    if (event == null) return;

    final updatedEvents = event
        .aggregatedEvents(event.room.timeline!, RelationshipTypes.reaction)
        .where((e) => e.senderId == Matrix.of(context).client.userID)
        .toList();

    final Map<String, Event> updateEventsMap = {};
    for (final event in updatedEvents) {
      final emoji = event.content.tryGetMap('m.relates_to')?['key'];
      if (emoji is! String) continue;
      updateEventsMap[emoji] = event;
    }

    setState(() => _userReactionEvents = updateEventsMap);
  }

  Future<void> _setLemmaEmoji(String emoji, String targetId) async {
    final choice = ++_choices;
    final saved = await setLemmaEmoji(
      widget.constructId,
      widget.langCode,
      emoji,
      targetId,
      widget.event?.roomId,
      widget.event?.eventId,
      widget.form,
    );

    // A choice that wasn't saved, or was replaced while it was saving, doesn't
    // bring up the notice, which would name an emoji the word doesn't have.
    if (!mounted || !saved || choice != _choices) return;
    _showLemmaEmojiSnackbar(emoji);
  }

  void _showLemmaEmojiSnackbar(String emoji) {
    final messenger = widget.messenger ?? _enclosingScaffoldMessenger;
    // silent-ok: a card with no Scaffold to show the notice in (one over a
    // modal, such as the tutorial's, or one whose page has gone) leaves it
    // unspent for a card that can.
    if (messenger == null || !messenger.mounted) return;
    _noticeMessenger = messenger;
    showLemmaEmojiSnackbar(
      messenger,
      context,
      widget.constructId,
      widget.langCode,
      emoji,
      () {
        if (!mounted) return;
        AnalyticsNavigationUtil.navigateToAnalytics(
          context: context,
          view: widget.constructId.type.indicator,
          construct: widget.constructId,
        );
      },
    );
  }

  /// Hides the notice this card showed, as the card goes away. With accessible
  /// navigation on, a hide removes the notice at once, so one made during the
  /// unmount would rebuild the messenger mid-frame, which throws and strands
  /// the notice on screen. By the time it runs, the messenger may be gone too:
  /// a card in the root overlay can outlive the page that handed it in.
  void _hideNotice() {
    final messenger = _noticeMessenger;
    _noticeMessenger = null;
    if (messenger == null) return;
    FramePhase.runOutsideFrame(() {
      if (messenger.mounted) messenger.hideCurrentSnackBar();
    });
  }

  /// The messenger the Scaffold around this card presents for, or null where
  /// none encloses it: in the root overlay, whose nearest messenger (the app
  /// root's) has no Scaffold to show anything in.
  ScaffoldMessengerState? get _enclosingScaffoldMessenger {
    final scaffold = Scaffold.maybeOf(context);
    return scaffold == null
        ? null
        : ScaffoldMessenger.maybeOf(scaffold.context);
  }

  Future<void> _sendOrRedactReaction(String emoji) async {
    final event = widget.event;
    if (event == null || event.room.timeline == null) return;

    try {
      final reactionEvent = _userReactionEvents[emoji];
      reactionEvent != null
          ? await reactionEvent.redactEvent()
          : await event.room.sendReactionOrDiscard(event.eventId, emoji);
    } catch (e, s) {
      ErrorHandler.logError(
        e: e,
        s: s,
        data: {'emoji': emoji, 'eventId': event.eventId},
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final targetIdBase =
        "emoji-choice-item-${widget.constructId.lemma}-$hashCode";

    final globallyEnable = _matchesL2;
    final globallyEnableSelection = globallyEnable && widget.enableSelection;
    final globallyEnableReactions = globallyEnable && widget.enableReactions;

    final bool hasSentSelectedEmojiReaction =
        _selectedEmoji != null &&
        _userReactionEvents.containsKey(_selectedEmoji!);

    final canShowReactionBadge =
        globallyEnableReactions && !hasSentSelectedEmojiReaction;

    return switch (widget.controller.state) {
      AsyncError() => const SizedBox.shrink(),
      AsyncLoaded(value: final lemmaInfo) => ScrollableEmojiRow(
        children: [
          ...(widget.hints?.deal.inOrder(lemmaInfo.emoji) ?? lemmaInfo.emoji)
              .map((emoji) {
                final selected = _selectedEmoji == emoji;
                final targetId = "$targetIdBase-$emoji";

                final showReactionBadge = canShowReactionBadge && selected;
                final badge = showReactionBadge
                    ? const Icon(Icons.add_reaction, size: 12.0)
                    : null;

                final hidden = widget.hints?.deal.isTurned(emoji) == false;
                final enabled =
                    !hidden &&
                    (selected
                        ? globallyEnableReactions
                        : globallyEnableSelection);
                final flip = hidden ? () => _turnOver(emoji) : null;
                final emojiStyle = Theme.of(context).textTheme.headlineSmall;

                return HoverBuilder(
                  // An InkWell, not a bare gesture, so a face-down card can be
                  // reached and turned over from the keyboard.
                  builder: (context, hovered) => Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      mouseCursor: enabled || hidden
                          ? SystemMouseCursors.click
                          : SystemMouseCursors.basic,
                      borderRadius: BorderRadius.circular(
                        AppConfig.borderRadius,
                      ),
                      splashFactory: NoSplash.splashFactory,
                      hoverColor: Colors.transparent,
                      highlightColor: Colors.transparent,
                      focusColor: Theme.of(
                        context,
                      ).colorScheme.primary.withAlpha(60),
                      onTap: enabled
                          ? () => emoji != _selectedEmoji
                                ? _setLemmaEmoji(emoji, targetId)
                                : _sendOrRedactReaction(emoji)
                          : flip,
                      child: Stack(
                        children: [
                          PulsingGlow(
                            enabled: enabled && _selectedEmoji == null,
                            child: CompositedTransformTarget(
                              link: MatrixState.pAnyState
                                  .layerLinkAndKey(targetId)
                                  .link,
                              child: AnimatedContainer(
                                key: MatrixState.pAnyState
                                    .layerLinkAndKey(targetId)
                                    .key,
                                duration: const Duration(milliseconds: 200),
                                decoration: BoxDecoration(
                                  // A face-down card draws its own back, and
                                  // doesn't show which emoji the learner gave
                                  // the word.
                                  color:
                                      !hidden &&
                                          globallyEnableSelection &&
                                          (hovered || selected)
                                      ? Theme.of(
                                          context,
                                        ).colorScheme.secondary.withAlpha(30)
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(
                                    AppConfig.borderRadius,
                                  ),
                                  border: selected && !hidden
                                      ? Border.all(
                                          color: Colors.transparent,
                                          width: 4,
                                        )
                                      : null,
                                ),
                                child: _FlipSwitcher(
                                  child: hidden
                                      ? _FaceDownEmoji(
                                          key: const ValueKey(false),
                                          emoji: emoji,
                                          style: emojiStyle,
                                          hovered: hovered,
                                          onFlip: flip,
                                        )
                                      : Padding(
                                          key: const ValueKey(true),
                                          padding: _emojiPadding,
                                          child: Text(emoji, style: emojiStyle),
                                        ),
                                ),
                              ),
                            ),
                          ),
                          if (badge != null)
                            Positioned(right: 6, bottom: 6, child: badge),
                        ],
                      ),
                    ),
                  ),
                );
              }),
        ],
      ),
      _ => ScrollableEmojiRow(
        children: List.generate(
          3,
          (_) => Shimmer.fromColors(
            baseColor: Colors.transparent,
            highlightColor: Theme.of(context).colorScheme.primary.withAlpha(70),
            child: Container(
              height: 55.0,
              width: 55.0,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(AppConfig.borderRadius),
              ),
            ),
          ),
        ),
      ),
    };
  }
}

const EdgeInsets _emojiPadding = EdgeInsets.all(10);

/// The back of an emoji dealt face down on a concealed word card: a raised
/// tile the size of the emoji's own box, so turning it over moves nothing,
/// with a lightbulb on it, since turning it over is a hint (Will, 2026-12-31).
/// It replaces a blur, whose colours still hinted at the emoji under it.
class _FaceDownEmoji extends StatelessWidget {
  final String emoji;
  final TextStyle? style;
  final bool hovered;

  /// Given to screen readers, whose tap the excluded children would hide.
  final VoidCallback? onFlip;

  const _FaceDownEmoji({
    required this.emoji,
    required this.style,
    required this.hovered,
    this.onFlip,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: L10n.of(context).goalHint,
      onTap: onFlip,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: FluffyThemes.animationDuration,
        padding: _emojiPadding,
        decoration: BoxDecoration(
          color: hovered
              ? theme.colorScheme.surfaceContainerHighest
              : theme.colorScheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(AppConfig.borderRadius),
          boxShadow: [
            BoxShadow(
              color: theme.colorScheme.shadow.withAlpha(hovered ? 110 : 80),
              blurRadius: hovered ? 6 : 3,
              offset: Offset(0, hovered ? 3 : 2),
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // The emoji, unpainted, to give the tile its exact size.
            Opacity(opacity: 0, child: Text(emoji, style: style)),
            Icon(
              Icons.lightbulb_outline,
              size: MediaQuery.textScalerOf(
                context,
              ).scale(style?.fontSize ?? 24.0),
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// Turns its child over like a card when the child changes: the old face
/// swings edge-on, then the new one swings round from there.
class _FlipSwitcher extends StatelessWidget {
  final Widget child;

  const _FlipSwitcher({required this.child});

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: FluffyThemes.animationDuration,
      switchInCurve: const Interval(0.5, 1.0, curve: Curves.easeOut),
      switchOutCurve: const Interval(0.5, 1.0, curve: Curves.easeOut),
      transitionBuilder: (child, animation) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) => Transform(
          alignment: Alignment.center,
          transform: Matrix4.rotationY((1.0 - animation.value) * math.pi / 2),
          child: child,
        ),
      ),
      child: child,
    );
  }
}

/// Lays the emoji choices out in a centered row that scrolls horizontally
/// when there are too many of them to fit the width of the word card.
class ScrollableEmojiRow extends StatelessWidget {
  final List<Widget> children;

  const ScrollableEmojiRow({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 70.0,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: constraints.hasBoundedWidth
                  ? constraints.maxWidth
                  : 0.0,
            ),
            child: Row(
              spacing: 4.0,
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: children,
            ),
          ),
        ),
      ),
    );
  }
}
