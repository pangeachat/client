import 'package:fluffychat/features/analytics/client_analytics_extension.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/mode_tips/mode_tip_usage.dart';
import 'package:fluffychat/pangea/lemmas/user_lemma_info_extension.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// Reads [ModeTipUsage] from the learner's analytics. Called only when a tip
/// is being chosen, never on a rebuild.
abstract final class ModeTipUsageRepo {
  /// Rows read, newest first. A voice message records a row per word and
  /// grammar feature it shows, so this spans the few messages that retire the
  /// voice tip without walking a long history.
  static const _voiceRowsToRead = 200;

  /// Keyed by account and language. Nothing keeps a count of voice messages,
  /// so it is read once per app run; the session's own messages cover what
  /// changes after that.
  static final Map<String, int> _voiceMessagesSent = {};

  static Future<ModeTipUsage> read(String language) async {
    final matrix = MatrixState.pangeaController.matrixState;
    final key = '${matrix.client.userID}|$language';
    final voiceMessagesSent = _voiceMessagesSent[key] ??=
        await _readVoiceMessagesSent(matrix.analyticsDataService, language);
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
