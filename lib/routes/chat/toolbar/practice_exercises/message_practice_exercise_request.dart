import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/utils/report_data.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_exercise_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_target.dart';

// includes feedback text and the bad exercise model
class PracticeExerciseQualityFeedback {
  final String feedbackText;
  final PracticeExerciseModel badExercise;

  PracticeExerciseQualityFeedback({
    required this.feedbackText,
    required this.badExercise,
  });

  Map<String, dynamic> toJson() {
    return {
      'feedback_text': feedbackText,
      'bad_activity': badExercise.toJson(),
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is PracticeExerciseQualityFeedback &&
        other.feedbackText == feedbackText &&
        other.badExercise == badExercise;
  }

  @override
  int get hashCode {
    return feedbackText.hashCode ^ badExercise.hashCode;
  }
}

class GrammarErrorRequestInfo {
  final ChoreoRecordModel choreo;
  final int stepIndex;
  final String eventID;

  /// The sentence in the learner's L1, shown as the hint. Null in an offline
  /// session, which has no hint because the translation needs the network.
  final String? translation;

  /// Fetches [translation] when the exercise is made. Not stored.
  final Future<String> Function()? loadTranslation;

  /// The message as it was actually sent — every accepted writing-assistance
  /// correction applied. The example sentence is rendered off this, not off the
  /// choreo step's own text, which only carries the corrections made up to that
  /// step and so can still read as L1 (#8044). Null on sessions restored from
  /// storage that predate this field; the generator falls back in that case.
  final String? sentText;

  /// The message's chat, sender and time, shown above the example. Null on
  /// sessions restored from storage that predate this field.
  final ExampleMessageSource? source;

  const GrammarErrorRequestInfo({
    required this.choreo,
    required this.stepIndex,
    required this.eventID,
    this.translation,
    this.loadTranslation,
    this.sentText,
    this.source,
  });

  Map<String, dynamic> toJson() {
    return {
      'choreo': choreo.toJson(),
      'step_index': stepIndex,
      'event_id': eventID,
      'translation': translation,
      'sent_text': sentText,
      'source': source?.toJson(),
    };
  }

  factory GrammarErrorRequestInfo.fromJson(Map<String, dynamic> json) {
    return GrammarErrorRequestInfo(
      choreo: ChoreoRecordModel.fromJson(json['choreo']),
      stepIndex: json['step_index'] as int,
      eventID: json['event_id'] as String,
      translation: json['translation'] as String?,
      sentText: json['sent_text'] as String?,
      source: ExampleMessageSource.fromJson(json['source']),
    );
  }
}

class MessagePracticeExerciseRequest {
  final String userL1;
  final String userL2;
  final PracticeTarget target;
  final PracticeExerciseQualityFeedback? exerciseQualityFeedback;
  final GrammarErrorRequestInfo? grammarErrorInfo;
  final ExampleMessageInfo? exampleMessage;
  final AudioExampleMessage? audioExampleMessage;
  final bool? mock;

  /// Content the user has flagged as wrong via practice feedback, keyed by
  /// construct. Generators steer their choice picks away from these values —
  /// a regenerated lemma row may legitimately still contain the flagged
  /// content (the server applies feedback as a minimal edit and cannot know
  /// which list entry the exercise displayed), and re-showing the exact
  /// content the user just reported reads as the feedback having done
  /// nothing. Client-side pick steering only: excluded from [toJson],
  /// [==], and [hashCode] (it is not part of the exercise's identity, and
  /// the feedback flow invalidates the cached exercise when it changes).
  final Map<ConstructIdentifier, String> avoidContent;

  /// For an offline practice session: the exercise is built only from what
  /// this device has, so a meaning exercise picks its wrong choices among
  /// words with a saved meaning. Client-side only, like [avoidContent].
  final bool offline;

  /// Messages a listening exercise already turned out not to be able to use,
  /// so its next try picks another. Client-side only, like [avoidContent].
  final Set<String> unusableExampleIds;

  MessagePracticeExerciseRequest({
    required this.userL1,
    required this.userL2,
    required this.exerciseQualityFeedback,
    required this.target,
    this.grammarErrorInfo,
    this.exampleMessage,
    this.audioExampleMessage,
    this.mock,
    this.avoidContent = const {},
    this.offline = false,
    this.unusableExampleIds = const {},
  }) {
    if (target.tokens.isEmpty) {
      throw Exception('Target tokens must not be empty');
    }
  }

  /// This request without the messages in [ids] as its example.
  MessagePracticeExerciseRequest withoutExamples(Set<String> ids) =>
      MessagePracticeExerciseRequest(
        userL1: userL1,
        userL2: userL2,
        exerciseQualityFeedback: exerciseQualityFeedback,
        target: target,
        grammarErrorInfo: grammarErrorInfo,
        exampleMessage: exampleMessage,
        audioExampleMessage: ids.contains(audioExampleMessage?.eventId)
            ? null
            : audioExampleMessage,
        mock: mock,
        avoidContent: avoidContent,
        offline: offline,
        unusableExampleIds: ids,
      );

  Map<String, dynamic> toJson() {
    return {
      ModelKey.userL1: userL1,
      ModelKey.userL2: userL2,
      'activity_quality_feedback': exerciseQualityFeedback?.toJson(),
      'target_tokens': target.tokens.map((e) => e.toJson()).toList(),
      'target_type': target.exerciseType.name,
      'target_morph_feature': target.morphFeature,
      'grammar_error_info': grammarErrorInfo?.toJson(),
      if (mock != null) ModelKey.mock: mock,
    };
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;

    return other is MessagePracticeExerciseRequest &&
        other.userL1 == userL1 &&
        other.userL2 == userL2 &&
        other.target == target &&
        other.exerciseQualityFeedback?.feedbackText ==
            exerciseQualityFeedback?.feedbackText &&
        other.grammarErrorInfo == grammarErrorInfo;
  }

  @override
  int get hashCode {
    return exerciseQualityFeedback.hashCode ^
        target.hashCode ^
        userL1.hashCode ^
        userL2.hashCode ^
        grammarErrorInfo.hashCode;
  }
}

class MessagePracticeExerciseResponse {
  final PracticeExerciseModel exercise;

  MessagePracticeExerciseResponse({required this.exercise});

  factory MessagePracticeExerciseResponse.fromJson(Map<String, dynamic> json) {
    if (!json.containsKey('activity')) {
      Sentry.addBreadcrumb(Breadcrumb(data: {"json": ReportData.scrub(json)}));
      throw Exception('Exercise not found in message exercise response');
    }

    if (json['activity'] is! Map<String, dynamic>) {
      Sentry.addBreadcrumb(Breadcrumb(data: {"json": ReportData.scrub(json)}));
      throw Exception('Exercise is not a map in message exercise response');
    }

    return MessagePracticeExerciseResponse(
      exercise: PracticeExerciseModel.fromJson(
        json['activity'] as Map<String, dynamic>,
      ),
    );
  }
}
