import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/message_practice_exercise_request.dart';

/// The chat, sender and time shown above a practice example survive a stored
/// session, and a session stored before they were recorded still loads.
void main() {
  final source = ExampleMessageSource(
    roomId: '!room:staging.pangea.chat',
    eventId: r'$source',
    senderId: '@friend:staging.pangea.chat',
    timestamp: DateTime.fromMillisecondsSinceEpoch(1765400000000),
  );

  test('example message keeps its source through a stored session', () {
    final info = ExampleMessageInfo(
      exampleMessage: const [
        TextSpan(text: 'hola '),
        TextSpan(
          text: 'amigo',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ],
      textOffset: 3,
      source: source,
    );

    final restored = ExampleMessageInfo.fromJson(info.toJson());

    expect(restored.textOffset, 3);
    expect(restored.source?.roomId, source.roomId);
    expect(restored.source?.eventId, source.eventId);
    expect(restored.source?.senderId, source.senderId);
    expect(restored.source?.timestamp, source.timestamp);
  });

  test('a session stored without a source loads with none', () {
    final restored = ExampleMessageInfo.fromJson({
      'segments': [
        {'text': 'hola', 'isBold': false},
      ],
      'text_offset': 0,
    });

    expect(restored.source, isNull);
    expect(restored.exampleMessage, hasLength(1));
  });

  test('a malformed source is dropped rather than thrown', () {
    expect(
      ExampleMessageSource.fromJson({'room_id': '!r:x', 'timestamp': 'later'}),
      isNull,
    );
  });

  test('grammar error request keeps its source through a stored session', () {
    final restored = GrammarErrorRequestInfo.fromJson(
      GrammarErrorRequestInfo(
        choreo: ChoreoRecordModel(
          originalText: 'hola',
          choreoSteps: const [],
          openMatches: const [],
        ),
        stepIndex: 0,
        eventID: r'$event',
        source: source,
      ).toJson(),
    );

    expect(restored.source?.senderId, source.senderId);
    expect(restored.source?.timestamp, source.timestamp);
  });
}
