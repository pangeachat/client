import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/pangea/common/utils/named_timeout.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';
import 'package:fluffychat/widgets/matrix.dart';

class AnalyticsPracticeAnalyticsController {
  final AnalyticsDataService analyticsService;

  const AnalyticsPracticeAnalyticsController(this.analyticsService);

  Future<double> levelProgress(String language) async {
    final derviedData = await analyticsService.derivedData(language);
    return derviedData.levelProgress;
  }

  Future<void> addCompletedExerciseAnalytics(
    List<OneConstructUse> uses,
    String? targetId,
    String language,
  ) => analyticsService.updateService.addAnalytics(targetId, uses, language);

  Future<bool> saveEmoji(ConstructIdentifier word, String emoji) =>
      analyticsService.updateService.setLemmaInfo(word, emoji: emoji);

  Future<void> addSkippedExerciseAnalytics(
    PracticeTarget target,
    String language, {
    String? sessionId,
  }) async {
    final uses = target.tokens
        .map(
          (t) => OneConstructUse(
            useType: ConstructUseTypeEnum.ignPA,
            constructType: target.exerciseType.constructUsesType,
            metadata: ConstructUseMetaData(
              roomId: null,
              timeStamp: DateTime.now(),
              sessionId: sessionId,
            ),
            category: t.pos,
            lemma: t.lemma.text,
            form: t.lemma.text,
            xp: 0,
          ),
        )
        .toList();
    await analyticsService.updateService.addAnalytics(null, uses, language);
  }

  /// The finishing bonuses. No XP animation of their own: the end screen
  /// counts them up in its list.
  Future<void> addSessionAnalytics(
    List<OneConstructUse> uses,
    String language,
  ) async {
    await analyticsService.updateService.addAnalytics(
      null,
      uses,
      language,
      forceUpdate: true,
    );
  }

  Future<ConstructUses> getTargetTokenConstruct(
    PracticeTarget target,
    String language,
  ) async {
    final token = target.tokens.first;
    final construct = target.targetTokenConstructID(token);
    return analyticsService.getConstructUse(construct, language);
  }

  Future<void> waitForAnalytics(String? userID) async {
    if (!analyticsService.initCompleter.isCompleted) {
      MatrixState.pangeaController.initControllers(userID);
      await analyticsService.initCompleter.future;
    }
    if (analyticsService.initError != null) {
      throw analyticsService.initError!;
    }
  }

  Future<void> waitForUpdate() => analyticsService
      .updateDispatcher
      .constructUpdateStream
      .stream
      .first
      .timeoutNamed(
        const Duration(seconds: 10),
        'constructUpdateStream: practice analytics',
      );
}
