import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import '../get_test_client.dart';

/// A call's merged full-call copy is never sent for transcription: its words
/// are in the learners' own copies.
void main() {
  late Client client;
  late Room room;

  setUpAll(() async {
    client = await getTestClient();
    room = Room(id: '!session:fakeServer.notExisting', client: client);
  });
  tearDownAll(() => client.dispose(closeDatabase: true));

  test('the merged full-call copy is never sent for transcription', () async {
    final timeline = await room.getTimeline();
    final message = PangeaMessageEvent(
      event: Event(
        type: EventTypes.Message,
        eventId: r'$merged-copy',
        senderId: client.userID!,
        originServerTs: DateTime.now(),
        room: room,
        content: {
          'msgtype': MessageTypes.Audio,
          'body': 'Full call recording',
          'url': 'mxc://x/merged',
          'info': {'mimetype': 'audio/ogg', 'duration': 9000},
          ActivityCallCopy.marker: {
            'call_key': r'$call',
            'kind': ActivityCallCopy.mergedKind,
            'dm_merged_event_id': r'$merged',
            'started_at_ms': 1,
          },
        },
      ),
      timeline: timeline,
      ownMessage: true,
    );
    // No embedded transcript and no file to download here: anything past the
    // guard would have to fetch the audio and fail.
    final stt = await message.requestSpeechToText('en', 'es');
    expect(stt.results, isEmpty);
    timeline.cancelSubscriptions();
  });
}
