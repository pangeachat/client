import 'dart:async';

import 'package:flutter/material.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/instructions/instructions_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/vocab_analytics_list_tile.dart';
import 'package:fluffychat/widgets/announcing_snackbar.dart';
import 'package:fluffychat/widgets/matrix.dart';

mixin LemmaEmojiSetter {
  /// Constructs whose one-time emoji XP this app run has already awarded.
  ///
  /// Never cleared. It can only ever suppress a second award, so growing it is
  /// safe, and losing it on restart just hands the decision back to the durable
  /// record in [ConstructIdentifier.userSetEmoji].
  static final Set<String> _claimedEmojiXP = {};

  /// Whether this selection is the one that earns [constructId]'s one-time
  /// emoji XP.
  ///
  /// [alreadySet] is the durable answer — the learner already has an emoji on
  /// this construct — but it is read back from the analytics room's state
  /// event, which only becomes readable once the write has round-tripped
  /// through sync. Two selections inside that window both read it as false and
  /// both award (#9005). The claim closes the window: it is taken
  /// synchronously, in the same turn as the decision, so the second selection
  /// loses even while the durable answer is still catching up. Keyed by account
  /// and language so that neither an account switch nor an L2 switch inherits
  /// the other's claims.
  static bool claimEmojiXP(
    ConstructIdentifier constructId, {
    required String accountId,
    required String language,
    required bool alreadySet,
  }) {
    if (alreadySet) return false;
    return _claimedEmojiXP.add(
      '$accountId|$language|${constructId.storageKey}',
    );
  }

  /// The practice picks being saved, each with the award of a word card
  /// selection made meanwhile, if any.
  static final Map<String, VoidCallback?> _pendingPicks = {};

  /// Runs [award] if a word card selection earns [constructId]'s one-time XP.
  /// While a practice pick of the word is being saved the XP is that pick's;
  /// this selection earns it if the pick fails.
  static void awardSelection(
    ConstructIdentifier constructId, {
    required String accountId,
    required String language,
    required bool alreadySet,
    required VoidCallback award,
  }) {
    if (claimEmojiXP(
      constructId,
      accountId: accountId,
      language: language,
      alreadySet: alreadySet,
    )) {
      award();
      return;
    }
    final key = '$accountId|$language|${constructId.storageKey}';
    if (!alreadySet && _pendingPicks.containsKey(key)) {
      _pendingPicks[key] = award;
    }
  }

  /// How long a practice pick waits for its emoji to be saved.
  static const Duration savePickLimit = Duration(seconds: 10);

  /// Claims [constructId]'s emoji XP and runs [save], and returns whether the
  /// emoji was saved and whether this pick earns the XP. A pick that is not
  /// saved gives its claim back, so the word can be offered, and earn, again.
  ///
  /// Past [savePickLimit] the pick counts as not saved, but the save may still
  /// land. The claim is kept until it ends, and [onSavedLate] runs if it
  /// lands, so that the word's one-time XP is not lost.
  static Future<({bool saved, bool earns})> saveEmojiPick(
    ConstructIdentifier constructId, {
    required String accountId,
    required String language,
    required bool alreadySet,
    required Future<bool> Function() save,
    required Future<void> Function() onSavedLate,
  }) async {
    final claimed = claimEmojiXP(
      constructId,
      accountId: accountId,
      language: language,
      alreadySet: alreadySet,
    );
    final key = '$accountId|$language|${constructId.storageKey}';
    if (claimed) _pendingPicks[key] = null;
    var late = false;

    /// The save to its end, whenever that is; never an error.
    Future<bool> settle() async {
      var saved = false;
      try {
        saved = await save();
        if (saved && late && claimed) await onSavedLate();
      } catch (e, s) {
        ErrorHandler.logError(e: e, s: s, data: {});
      }
      if (claimed) {
        final selection = _pendingPicks.remove(key);
        if (!saved) {
          // A word card selection made meanwhile takes over the claim.
          selection == null ? _claimedEmojiXP.remove(key) : selection();
        }
      }
      return saved;
    }

    try {
      final saved = await settle().timeoutNamed(
        savePickLimit,
        'save emoji pick',
      );
      return (saved: saved, earns: claimed && saved);
    } on TimeoutException catch (e, s) {
      late = true;
      ErrorHandler.logError(e: e, s: s, data: {});
      return (saved: false, earns: false);
    }
  }

  /// Whether the learner has given [constructId] an emoji, counting one chosen
  /// this app run that has yet to sync.
  static bool hasChosenEmoji(
    ConstructIdentifier constructId, {
    required String accountId,
    required String language,
  }) =>
      constructId.userSetEmoji != null ||
      _claimedEmojiXP.contains(
        '$accountId|$language|${constructId.storageKey}',
      );

  /// Saves [emoji] for the word, and returns whether the learner's room has it.
  Future<bool> setLemmaEmoji(
    ConstructIdentifier constructId,
    String langCode,
    String emoji,
    String? targetId,
    String? roomId,
    String? eventId,
    String? form,
  ) async {
    final language = langCode.split("-").first;
    final userL2 =
        MatrixState.pangeaController.userController.userL2?.langCodeShort;
    if (language != userL2) {
      // only set emoji for user's L2 language
      return false;
    }

    awardSelection(
      constructId,
      accountId: MatrixState.pangeaController.matrixState.client.userID ?? '',
      language: language,
      alreadySet: constructId.userSetEmoji != null,
      award: () => _getEmojiAnalytics(
        constructId,
        language: language,
        targetId: targetId,
        roomId: roomId,
        eventId: eventId,
        form: form,
      ),
    );

    return MatrixState
        .pangeaController
        .matrixState
        .analyticsDataService
        .updateService
        .setLemmaInfo(constructId, emoji: emoji);
  }

  Future<void> showLemmaEmojiSnackbar(
    ScaffoldMessengerState messenger,
    BuildContext context,
    ConstructIdentifier constructId,
    String langCode,
    String emoji,
    VoidCallback onTap,
  ) async {
    if (InstructionsEnum.setLemmaEmoji.isToggledOff) return;
    InstructionsEnum.setLemmaEmoji.setToggledOff(true);

    final theme = Theme.of(context);
    final l10n = L10n.of(context);

    messenger.showSnackBarAnnounced(
      SnackBar(
        showCloseIcon: false,
        padding: const EdgeInsets.all(8.0),
        content: Row(
          spacing: 8.0,
          children: [
            VocabAnalyticsListTile(
              constructId: constructId,
              langCode: langCode,
              textColor: theme.colorScheme.onSurface,
              listen: false,
              // A tile that isn't listening doesn't read the analytics room.
              emoji: emoji,
              onTap: () {
                messenger.hideCurrentSnackBar();
                onTap();
              },
            ),
            Expanded(
              child: Text(
                l10n.emojiSelectedSnackbar(constructId.lemma),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyLarge,
              ),
            ),
            IconButton(
              tooltip: L10n.of(context).close,
              icon: const Icon(Icons.close),
              color: theme.snackBarTheme.closeIconColor,
              onPressed: () => messenger.hideCurrentSnackBar(),
            ),
          ],
        ),
        duration: const Duration(seconds: 30),
      ),
      announcement: l10n.emojiSelectedSnackbar(constructId.lemma),
    );
  }

  void _getEmojiAnalytics(
    ConstructIdentifier constructId, {
    required String language,
    String? eventId,
    String? roomId,
    String? targetId,
    String? form,
  }) {
    final constructs = [
      OneConstructUse(
        useType: ConstructUseTypeEnum.em,
        lemma: constructId.lemma,
        constructType: constructId.type,
        metadata: ConstructUseMetaData(
          roomId: roomId,
          timeStamp: DateTime.now(),
          eventId: eventId,
        ),
        category: constructId.category,
        form: form ?? constructId.lemma,
        xp: ConstructUseTypeEnum.em.pointValue,
      ),
    ];

    MatrixState.pangeaController.matrixState.analyticsDataService.updateService
        .addAnalytics(targetId, constructs, language);
  }
}
