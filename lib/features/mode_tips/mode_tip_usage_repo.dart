import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_signals.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_usage.dart';
import 'package:fluffychat/pangea/lemmas/user_lemma_info_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Reads [ModeTipUsage] from the learner's analytics. Called only when a tip
/// is being chosen, never on a rebuild. Errors reach the caller, which
/// reports them with the session's details and shows no tip.
abstract final class ModeTipUsageRepo {
  /// Rows read, newest first. A voice message records a row per word and
  /// grammar feature it shows, so a few voice messages fill a few dozen rows.
  /// Speaking practice writes rows of the same type with no message behind
  /// them; they share this window, so a learner who practises speaking a lot
  /// can read as having sent fewer voice messages and see the voice tip a
  /// little longer.
  static const _voiceRowsToRead = 200;

  /// Keyed by account, language and session. Nothing keeps a running count
  /// of voice messages, so each session reads it once; the session's own
  /// messages cover what changes after that. The pending read is kept, so
  /// two resolves never walk the analytics twice.
  static final Map<String, Future<int>> _voiceMessagesSent = {};

  static Future<ModeTipUsage> read(ModeTipSignals signals) async {
    final matrix = MatrixState.pangeaController.matrixState;
    final key = '${matrix.client.userID}|${signals.language}|${signals.roomId}';
    final pending = _voiceMessagesSent[key] ??= _readVoiceMessagesSent(
      matrix.analyticsDataService,
      signals.language,
    );
    final int voiceMessagesSent;
    try {
      voiceMessagesSent = await pending;
    } catch (_) {
      // A failed read is not kept, so the next resolve tries again.
      _voiceMessagesSent.remove(key);
      rethrow;
    }
    return ModeTipUsage(
      voiceMessagesSent: voiceMessagesSent,
      // A word's emoji lives in the target language's analytics room; a
      // learner without that room yet has given no word an emoji.
      wordsWithEmoji:
          matrix.client.ownAnalyticsRoomLocalByL2?.wordsWithUserSetEmoji ?? 0,
    );
  }

  static Future<int> _readVoiceMessagesSent(
    AnalyticsDataService analytics,
    String language,
  ) async {
    final uses = await analytics.getUses(
      language,
      count: _voiceRowsToRead,
      types: [ConstructUseTypeEnum.pvm],
      filterCapped: false,
    );
    return uses.map((use) => use.metadata.eventId).nonNulls.toSet().length;
  }
}
