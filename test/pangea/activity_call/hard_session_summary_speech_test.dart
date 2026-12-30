import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import '../get_test_client.dart';

PangeaToken _token(String content, int offset) => PangeaToken.fromJson({
  'text': {'content': content, 'offset': offset, 'length': content.length},
  'lemma': {'text': content, 'save_vocab': true, 'form': content},
  'pos': 'NOUN',
  'morph': <String, dynamic>{},
});

/// In a Hard session typing is off, so a learner's text there is a turn
/// spoken on a bot call: the session summary counts it as call speech
/// (`pvc`), as a friend call's words are. Every other session keeps `wa`.
void main() {
  late Client client;

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async => client.dispose());

  /// The summary's XP for one learner text with two words, in a session of
  /// [level]. The summary keeps only XP per construct, so the use type shows
  /// as its point value.
  Future<int> summaryXp(String level) async {
    final room = Room(
      id: '!$level:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    room.setState(
      Event(
        type: PangeaEventTypes.activityPlan,
        content: {'activity_id': 'act-1', 'play_level': level},
        stateKey: '',
        senderId: client.userID!,
        eventId: '\$plan-$level',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    final timeline = await room.getTimeline();
    final message = PangeaMessageEvent(
      event: Event(
        type: EventTypes.Message,
        eventId: '\$turn-$level',
        senderId: client.userID!,
        originServerTs: DateTime.now(),
        content: {
          'msgtype': MessageTypes.Text,
          'body': 'casa perro',
          MessageConstants.tokensSent: PangeaMessageTokens(
            tokens: [_token('casa', 0), _token('perro', 5)],
            detections: const [
              LanguageDetectionModel(langCode: 'es', confidence: 1),
            ],
          ).toJson(),
        },
        room: room,
      ),
      timeline: timeline,
      ownMessage: true,
    );
    final analytics = ActivitySummaryAnalyticsModel()
      ..addMessageConstructs(message);
    timeline.cancelSubscriptions();
    return analytics.xpForUser(client.userID!);
  }

  test('a Hard session counts a learner text as call speech; an Easy one '
      'still counts it as written', () async {
    final easy = await summaryXp('easy');
    final hard = await summaryXp('hard');
    // The same words make the same uses: written at wa's points in Easy,
    // spoken at pvc's in Hard.
    expect(easy, greaterThan(0));
    expect(easy % ConstructUseTypeEnum.wa.pointValue, 0);
    final uses = easy ~/ ConstructUseTypeEnum.wa.pointValue;
    expect(hard, uses * ConstructUseTypeEnum.pvc.pointValue);
  });
}
