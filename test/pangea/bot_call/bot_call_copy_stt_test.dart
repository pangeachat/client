import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import '../get_test_client.dart';

/// A bot call's recording copy is never sent for transcription: its words are
/// already in the session as turn and bot-line messages.
void main() {
  late Client client;
  late Room room;
  const bot = '@bot:x';

  setUpAll(() async {
    client = await getTestClient();
    room = Room(id: '!session:fakeServer.notExisting', client: client);
  });
  tearDownAll(() => client.dispose(closeDatabase: true));

  Event copy() => Event(
    type: EventTypes.Message,
    eventId: r'$copy',
    senderId: client.userID!,
    originServerTs: DateTime.now(),
    room: room,
    content: {
      'msgtype': MessageTypes.Audio,
      'body': 'Call recording',
      'url': 'mxc://x/rec',
      'info': {'mimetype': 'audio/wav', 'duration': 9000},
      ActivityCallCopy.marker: {
        'call_key': 'rtc_1',
        'started_at_ms': 1,
        'segments': [
          {'text': 'Hola', 'at_ms': 500, 'speaker': bot},
          {
            'text': 'Un cafe, por favor',
            'at_ms': 3000,
            'speaker': client.userID,
          },
        ],
        'outcome': ActivityCallCopy.spokenInTurns,
      },
    },
  );

  test('a bot call copy is never sent for transcription', () async {
    final timeline = await room.getTimeline();
    final message = PangeaMessageEvent(
      event: copy(),
      timeline: timeline,
      ownMessage: true,
    );
    // No embedded transcript and no file to download in this test: anything
    // past the guard would have to fetch the audio and fail.
    final stt = await message.requestSpeechToText('en', 'es');
    expect(stt.results, isEmpty);
    timeline.cancelSubscriptions();
  });
}
