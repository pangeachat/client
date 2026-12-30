import 'dart:async';
import 'dart:ui' as ui show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/listening_exposure_declaration.dart';
import 'package:fluffychat/features/dosage/dosage_audio_category.dart';
import 'package:fluffychat/features/dosage/dosage_tts_listening_probe.dart';
import 'package:fluffychat/features/overlay/overlay.dart';
import 'package:fluffychat/features/overlay/overlay_display_details.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/language_semantics.dart';
import 'package:fluffychat/routes/chat/activity_sessions/activity_session_details_row.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_controller.dart';
import 'package:fluffychat/routes/chat/events/text_to_speech/tts_use_case.dart';
import 'package:fluffychat/routes/chat/events/tokens/collectable_tokens_mixin.dart';
import 'package:fluffychat/routes/chat/events/tokens/token_rendering_util.dart';
import 'package:fluffychat/routes/chat/events/tokens/tokens_util.dart';
import 'package:fluffychat/routes/chat/events/tokens/underline_text_widget.dart';
import 'package:fluffychat/routes/chat/toolbar/word_card/word_zoom_widget.dart';
import 'package:fluffychat/widgets/hover_builder.dart';
import 'package:fluffychat/widgets/matrix.dart';

class ActivityVocabWidget extends StatelessWidget {
  final List<Vocab> vocab;
  final String langCode;
  final String targetId;
  final String activityLangCode;
  final ValueNotifier<Set<String>>? usedVocab;

  /// The room a tapped vocab chip's audio belongs to, or null where there is
  /// none, for the listening measurement in [_VocabChipsState._selectVocab].
  ///
  /// Required despite being nullable, because this widget renders on two
  /// surfaces that differ on exactly this point: the in-chat activity summary
  /// has a room, and the session start page has none until a session room
  /// exists. Null is an answer each caller must give rather than fall into, and
  /// a room borrowed from the other surface would be fabricated.
  final String? roomId;

  /// The words alone, as the start page draws them: no "Suggested vocab"
  /// heading and no underline, so a new word is not marked here. Tapping one
  /// does what it does everywhere.
  final bool plain;

  const ActivityVocabWidget({
    super.key,
    required this.vocab,
    required this.langCode,
    required this.targetId,
    required this.activityLangCode,
    required this.usedVocab,
    required this.roomId,
    this.plain = false,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      spacing: 8.0,
      mainAxisSize: .min,
      crossAxisAlignment: .start,
      children: [
        if (!plain)
          ActivitySessionDetailsRow(
            icon: Symbols.dictionary,
            iconSize: 16.0,
            child: Text(
              L10n.of(context).suggestedVocab,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
        usedVocab == null
            ? _VocabChips(
                vocab: vocab,
                targetId: targetId,
                langCode: langCode,
                usedVocab: const {},
                activityLangCode: activityLangCode,
                roomId: roomId,
                plain: plain,
              )
            : ValueListenableBuilder(
                valueListenable: usedVocab!,
                builder: (context, used, _) => _VocabChips(
                  vocab: vocab,
                  targetId: targetId,
                  langCode: langCode,
                  usedVocab: used,
                  activityLangCode: activityLangCode,
                  roomId: roomId,
                  plain: plain,
                ),
              ),
      ],
    );
  }
}

/// The overlay key and transform-target id of one chip's card.
String _vocabKeyFor(String targetId, Vocab v) => "$targetId-${v.lemma}";

class _VocabChips extends StatefulWidget {
  final List<Vocab> vocab;
  final String targetId;
  final String langCode;
  final String activityLangCode;
  final Set<String>? usedVocab;

  /// See [ActivityVocabWidget.roomId]. Required here too: this is where the
  /// emit happens, so a default would decide the question for both surfaces.
  final String? roomId;

  final bool plain;

  const _VocabChips({
    required this.vocab,
    required this.targetId,
    required this.langCode,
    required this.activityLangCode,
    required this.roomId,
    required this.plain,
    this.usedVocab,
  });

  @override
  State<_VocabChips> createState() => _VocabChipsState();
}

class _VocabChipsState extends State<_VocabChips> with CollectableTokensMixin {
  Vocab? _selectedVocab;
  Set<PangeaTokenText> _newTokens = {};
  static const String _newTokensCacheKey = "activity_tokens";

  late final StreamSubscription _analyticsSubscription;

  @override
  void initState() {
    super.initState();

    _analyticsSubscription = Matrix.of(context)
        .analyticsDataService
        .updateDispatcher
        .constructUpdateStream
        .stream
        .listen((_) => _computeNewTokens());

    _computeNewTokens();
  }

  @override
  void didUpdateWidget(covariant _VocabChips oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.vocab != widget.vocab ||
        oldWidget.activityLangCode != widget.activityLangCode) {
      _computeNewTokens();
    }
  }

  @override
  void dispose() {
    TokensUtil.instance.clearNewTokenCache();
    _analyticsSubscription.cancel();
    super.dispose();
  }

  String _vocabKey(Vocab v) => _vocabKeyFor(widget.targetId, v);

  bool _isNew(Vocab v) =>
      _newTokens.any((t) => t.content.toLowerCase() == v.lemma.toLowerCase());

  void _computeNewTokens() {
    final newTokens = TokensUtil.instance.getNewTokens(
      _newTokensCacheKey,
      widget.vocab.map((v) => v.asToken()).toList(),
      widget.activityLangCode,
    );
    if (mounted && newTokens.length != _newTokens.length) {
      setState(() => _newTokens = newTokens);
    }
  }

  void _selectVocab(Vocab vocab, {bool isNew = false}) {
    // Activating the chip whose card is already open closes it. A screen
    // reader activates the chip straight through the semantics tree, and
    // re-opening a key that is already open is a no-op, so the card had no way
    // to close (#8620). A pointer arrives the same way now, through the chip's
    // tap target above the open card's backdrop (#9122). Asking the overlay
    // rather than [_selectedVocab] keeps a card that failed to open (no render
    // box) re-openable instead of stuck selected.
    if (MatrixState.pAnyState.isOverlayOpen(overlayKey: _vocabKey(vocab))) {
      // Clears [_selectedVocab] too, via the card's onClose.
      MatrixState.pAnyState.closeOverlay(_vocabKey(vocab));
      return;
    }

    setState(() => _selectedVocab = vocab);
    if (isNew) _onSelectNewVocab(vocab);
    TtsController.tryToSpeak(
      vocab.lemma,
      langCode: widget.langCode,
      useCase: TtsUseCase.words,
      roomId: widget.roomId,
      // Listening category 5 (#104): a WORD the learner tapped.
      //
      // The room comes from whichever surface built this widget and is null on
      // the one that has none — see [ActivityVocabWidget.roomId]. A fresh probe
      // per call: it holds a running measurement.
      listening: DosageTtsListeningProbe(
        category: DosageListeningCategory.wordAudio,
        roomId: widget.roomId,
        // Read live: an account switch or a token refresh mid-playback must not
        // post under a stale identity.
        userId: () => MatrixState.pangeaController.matrixState.client.userID,
        accessToken: () =>
            MatrixState.pangeaController.matrixState.client.accessToken,
      ),
      exposure: ListeningExposureDeclaration.ofTokens([
        vocab.asToken(),
      ], langCode: widget.langCode),
    );
    _showWordCard(vocab);
  }

  Future<void> _onSelectNewVocab(Vocab vocab) async {
    final token = vocab.asToken();
    await collectToken(
      token: token,
      tokenCacheKey: _newTokensCacheKey,
      targetId: _vocabKey(vocab),
      langCode: widget.langCode,
    );
    _computeNewTokens();
  }

  void _showWordCard(Vocab vocab) {
    final target = _vocabKey(vocab);
    // Opening a chip's card while another is open moves the card rather than
    // stacking one: a screen reader activates chips straight through the
    // semantics tree, and a pointer reaches them through the tap targets
    // above the open card's backdrop, so without this every chip stacked one
    // card + backdrop until each was dismissed (#8279). Close this widget's
    // other card first so only one is ever open.
    for (final other in widget.vocab) {
      if (other != vocab) {
        MatrixState.pAnyState.closeOverlay(_vocabKey(other));
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // The chip can be gone by the time this frame runs — the session ends,
      // the learner backs out — and `context` on a disposed State throws
      // (#9052). There is no card left to position then. The card's own
      // onClose below already guards the same way.
      if (!mounted) return;
      OverlayUtil.showPositionedCard(
        context: context,
        cardToShow: _WordCardWrapper(
          v: vocab,
          langCode: widget.langCode,
          target: target,
          // From the chips, not the card: on a page with no Navigator of its
          // own, such as the start page over the map, the card opens in the
          // root overlay, where it reaches no Scaffold (#9873).
          messenger: ScaffoldMessenger.of(context),
          onClose: () {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              // When closed as a side effect of opening another chip's card,
              // _selectedVocab already points at the newer card — leave it.
              if (mounted && _selectedVocab == vocab) {
                setState(() => _selectedVocab = null);
              }
            });
          },
        ),
        displayDetails: PositionedOverlayDisplayDetails(
          overlayKey: target,
          transformTargetId: target,
          closePrevOverlay: false,
          addBorder: false,
          maxWidth: AppConfig.toolbarMinWidth,
          // Same scaled height the card itself uses — a fixed 250 here would
          // clip the card back to its unscaled size at large device text.
          maxHeight: AppConfig.scaledToolbarMaxHeight(context),
          // Above or below the chip with the chat's gap, never over it.
          keepMessageClear: true,
          // The card can overlap a second run of chips, whose tap targets sit
          // right under it: absorb taps on the card's own body so they never
          // fall through to a chip (#9122).
          blockPointerThrough: true,
          aboveBackdrop: _VocabTapTargets(
            targetId: widget.targetId,
            vocab: widget.vocab,
            onSelect: (v) => _selectVocab(v, isNew: _isNew(v)),
          ),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 4.0,
      runSpacing: 4.0,
      children: [
        ...widget.vocab.map((v) {
          final isNew = _isNew(v);

          return LanguageSemantics(
            langCode: widget.langCode,
            child: _VocabChip(
              v: v,
              isUsed:
                  widget.usedVocab?.contains(v.lemma.toLowerCase()) ?? false,
              isNew: isNew,
              isSelected: _selectedVocab == v,
              underlined: !widget.plain,
              onTap: () => _selectVocab(v, isNew: isNew),
              target: _vocabKey(v),
            ),
          );
        }),
      ],
    );
  }
}

/// One invisible tap target per chip, laid over the chip while a card from
/// its row is open. The page chips stay the visible row and the only one a
/// screen reader hears; these exist so a pointer can reach a chip through the
/// open card's backdrop and switch cards in one tap (#9122) — see
/// [OverlayDisplayDetails.aboveBackdrop] for why a hole in the backdrop can't.
/// Only the chips are reachable this way, so a tap meant to dismiss the card
/// never lands on the page's close, a role card or a button.
class _VocabTapTargets extends StatelessWidget {
  final String targetId;
  final List<Vocab> vocab;
  final ValueChanged<Vocab> onSelect;

  const _VocabTapTargets({
    required this.targetId,
    required this.vocab,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    // Expanded so the stack's own bounds never reject a hit at a chip's
    // position; each follower then hit-tests at its chip, not at the origin.
    return SizedBox.expand(
      child: Stack(
        children: [
          for (final v in vocab)
            if (MatrixState.pAnyState.getRenderBox(_vocabKeyFor(targetId, v))
                case final RenderBox chip)
              CompositedTransformFollower(
                link: MatrixState.pAnyState
                    .layerLinkAndKey(_vocabKeyFor(targetId, v))
                    .link,
                showWhenUnlinked: false,
                // On web with the semantics tree on this is what takes the
                // click: a DOM element of its own above the backdrop's Dismiss
                // node, with no tap action, so the engine forwards the pointer
                // events to the framework and they land on the detector.
                // It says nothing to a screen reader; the page chip beneath
                // is the announced one.
                child: Semantics(
                  container: true,
                  hitTestBehavior: ui.SemanticsHitTestBehavior.opaque,
                  excludeSemantics: true,
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      excludeFromSemantics: true,
                      onTap: () => onSelect(v),
                      child: SizedBox.fromSize(size: chip.size),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }
}

class _VocabChip extends StatelessWidget {
  final Vocab v;
  final bool isUsed;
  final bool isNew;
  final bool isSelected;

  /// Whether the word is underlined when new, selected or hovered. Without it,
  /// a selected or hovered chip has a stronger fill instead.
  final bool underlined;
  final VoidCallback onTap;
  final String target;

  const _VocabChip({
    required this.v,
    required this.isUsed,
    required this.isNew,
    required this.isSelected,
    required this.underlined,
    required this.onTap,
    required this.target,
  });

  @override
  Widget build(BuildContext context) {
    final linkAndKey = MatrixState.pAnyState.layerLinkAndKey(target);

    final theme = Theme.of(context);
    return CompositedTransformTarget(
      link: linkAndKey.link,
      child: InkWell(
        key: linkAndKey.key,
        borderRadius: BorderRadius.circular(24.0),
        onTap: onTap,
        child: HoverBuilder(
          builder: (context, hovered) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: isUsed
                  ? theme.pangea.goldFixedDim.withAlpha(50)
                  : theme.colorScheme.primary.withAlpha(
                      !underlined && (isSelected || hovered) ? 50 : 20,
                    ),
              borderRadius: BorderRadius.circular(20),
            ),
            child: UnderlineText(
              text: v.lemma,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface,
                fontSize: 14,
              ),
              underlineColor: !underlined
                  ? null
                  : TokenRenderingUtil.underlineColor(
                      context,
                      Theme.of(context).colorScheme.primary.withAlpha(200),
                      isNew: isNew,
                      selected: isSelected,
                      hovered: hovered,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WordCardWrapper extends StatefulWidget {
  final Vocab v;
  final String langCode;
  final String target;
  final ScaffoldMessengerState messenger;
  final VoidCallback onClose;

  const _WordCardWrapper({
    required this.v,
    required this.langCode,
    required this.target,
    required this.messenger,
    required this.onClose,
  });

  @override
  State<_WordCardWrapper> createState() => _WordCardWrapperState();
}

class _WordCardWrapperState extends State<_WordCardWrapper> {
  @override
  void dispose() {
    widget.onClose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final token = PangeaTokenText(
      content: widget.v.lemma,
      length: widget.v.lemma.characters.length,
      offset: 0,
    );
    return WordZoomWidget(
      token: token,
      construct: ConstructIdentifier(
        lemma: widget.v.lemma,
        type: ConstructTypeEnum.vocab,
        category: widget.v.pos,
      ),
      langCode: widget.langCode,
      pos: widget.v.pos,
      onClose: () {
        MatrixState.pAnyState.closeOverlay(widget.target);
        widget.onClose();
      },
      enableAnalyticsNavigation: true,
      enableEmojiSelection: true,
      enableEmojiReactions: false,
      messenger: widget.messenger,
    );
  }
}
