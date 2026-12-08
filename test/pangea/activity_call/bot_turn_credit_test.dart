import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_finisher.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/widgets/matrix.dart';

final _spanish = LanguageModel(langCode: 'es', displayName: 'Spanish');

class _FakeUserController implements UserController {
  @override
  LanguageModel? get userL2 => _spanish;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakePangeaController implements PangeaController {
  @override
  final UserController userController = _FakeUserController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeUpdateService implements AnalyticsUpdateService {
  final added = <List<OneConstructUse>>[];

  @override
  Future<void> addAnalytics(
    String? targetID,
    List<OneConstructUse> newConstructs,
    String language, {
    bool forceUpdate = false,
  }) async => added.add(newConstructs);

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeDataService implements AnalyticsDataService {
  @override
  final AnalyticsUpdateService updateService = _FakeUpdateService();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

PangeaToken _token(String content, {bool saveVocab = true}) =>
    PangeaToken.fromJson({
      'text': {'content': content, 'offset': 0, 'length': content.length},
      'lemma': {'text': content, 'save_vocab': saveVocab, 'form': content},
      'pos': 'NOUN',
      'morph': <String, dynamic>{},
    });

/// Words a learner speaks on a call are call speech, whichever kind of call
/// it was: a bot-call turn is credited as `pvc`, as a friend call's
/// transcript is (call_transcript_sink.dart), never as typed writing (`wa`).
void main() {
  test('a bot-call turn credits its spoken words as call speech', () async {
    MatrixState.pangeaController = _FakePangeaController();
    final data = _FakeDataService();
    await ActivityCallFinisher.creditTo(data)(
      roomId: '!room:example.org',
      eventId: r'$turn',
      text: 'casa y',
      tokens: PangeaMessageTokens(
        tokens: [_token('casa'), _token('y', saveVocab: false)],
        detections: const [
          LanguageDetectionModel(langCode: 'es', confidence: 1),
        ],
      ),
    );
    final uses = (data.updateService as _FakeUpdateService).added.single;
    expect(uses, isNotEmpty);
    expect(uses.map((use) => use.useType).toSet(), {ConstructUseTypeEnum.pvc});
    expect(
      uses.every((use) => use.xp == ConstructUseTypeEnum.pvc.pointValue),
      isTrue,
    );
    // Only words saved as vocabulary count, as for a friend call.
    expect(uses.any((use) => use.lemma == 'y'), isFalse);
  });
}
