import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:matrix/src/models/timeline_chunk.dart';

import 'package:fluffychat/features/bot/bot_event_extension.dart';
import 'package:fluffychat/features/support/support_event_extension.dart';
import 'package:fluffychat/features/support/support_event_keys.dart';
import 'package:fluffychat/routes/chat/redoable_answer_extension.dart';
import '../get_test_client.dart';

/// Which message the user can ask a bot to write again. In the support chat
/// the conditions are the shared contract's (pangeachat/.github#1197).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const supportId = '@support:pangea.chat';
  const botId = '@bot:pangea.chat';
  const supportChatId = '!support:fakeServer.notExisting';
  const otherChatId = '!other:fakeServer.notExisting';
  const path = '/?right=settings,settingspage:subscription';
  const byBot = {SupportEventKeys.supportBot: true};

  late Client client;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('redoable_answer');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': botId,
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
  });

  setUp(() async {
    client = await getTestClient();
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'b1',
        accountData: [
          BasicEvent(
            type: 'm.direct',
            content: {
              supportId: [supportChatId],
            },
          ),
        ],
        rooms: RoomsUpdate(
          join: {
            supportChatId: JoinedRoomUpdate(),
            otherChatId: JoinedRoomUpdate(),
          },
        ),
      ),
    );
  });

  tearDown(() => client.dispose());

  Event message(
    String id,
    String senderId, {
    String roomId = supportChatId,
    Map<String, Object?> extra = const {},
    int hoursAgo = 0,
  }) => Event(
    type: EventTypes.Message,
    content: {'msgtype': MessageTypes.Text, 'body': 'Words $id', ...extra},
    senderId: senderId,
    eventId: id,
    originServerTs: DateTime.now().subtract(Duration(hours: hoursAgo)),
    room: client.getRoomById(roomId)!,
  );

  /// [events] are newest first, as a timeline holds them.
  Timeline timelineOf(List<Event> events) => Timeline(
    room: events.first.room,
    chunk: TimelineChunk(events: events),
  );

  String? redoable(List<Event> events) => timelineOf(events).redoableAnswerId;

  test("the support bot's latest reply, also after the user wrote again", () {
    expect(
      redoable([
        message(r'$question', client.userID!),
        message(r'$new', supportId, extra: byBot),
        message(r'$old', supportId, extra: byBot),
      ]),
      r'$new',
    );
  });

  test('nothing once a person on the team wrote', () {
    expect(
      redoable([
        message(r'$person', supportId),
        message(r'$bot', supportId, extra: byBot),
      ]),
      isNull,
    );
  });

  const handover = {...byBot, SupportEventKeys.escalated: true};

  test('nothing from a handover until a day of silence, nor for it', () {
    expect(
      redoable([
        message(r'$bot', supportId, extra: byBot),
        message(r'$handover', supportId, extra: handover, hoursAgo: 23),
      ]),
      isNull,
    );
    expect(
      redoable([
        message(r'$bot', supportId, extra: byBot),
        message(r'$handover', supportId, extra: handover, hoursAgo: 25),
      ]),
      r'$bot',
    );
    expect(
      redoable([
        message(r'$handover', supportId, extra: handover, hoursAgo: 25),
      ]),
      isNull,
    );
  });

  test('nothing after a person wrote, until a day of silence', () {
    // The user's own messages keep the chat from being silent.
    expect(
      redoable([
        message(r'$bot', supportId, extra: byBot),
        message(r'$user', client.userID!, hoursAgo: 20),
        message(r'$person', supportId, hoursAgo: 40),
      ]),
      isNull,
    );
    expect(
      redoable([
        message(r'$bot', supportId, extra: byBot),
        message(r'$user', client.userID!, hoursAgo: 1),
        message(r'$person', supportId, hoursAgo: 26),
      ]),
      r'$bot',
    );
    // The silence can also be the one since the last message.
    expect(
      redoable([
        message(r'$bot', supportId, extra: byBot, hoursAgo: 25),
        message(r'$person', supportId, hoursAgo: 26),
      ]),
      r'$bot',
    );
  });

  test('a removed message of a person does not count', () {
    final removed = message(r'$person', supportId, hoursAgo: 1);
    removed.setRedactionEvent(message(r'$removal', supportId));
    expect(
      redoable([message(r'$bot', supportId, extra: byBot), removed]),
      r'$bot',
    );
  });

  test('nothing for a removed reply', () {
    final removed = message(r'$bot', supportId, extra: byBot);
    removed.setRedactionEvent(message(r'$removal', supportId));
    expect(redoable([removed]), isNull);
  });

  test('nothing in another chat, even with the key', () {
    expect(
      redoable([
        message(r'$bot', supportId, roomId: otherChatId, extra: byBot),
      ]),
      isNull,
    );
  });

  test('a redone reply is not redone again, and keeps its button', () {
    final original = message(r'$bot', supportId, extra: byBot);
    final content = {
      'msgtype': MessageTypes.Text,
      'body': 'Another answer',
      ...byBot,
      BotEventExtension.noticeDestinationPathKey: path,
    };
    final redone = message(
      r'$redone',
      supportId,
      extra: {
        ...content,
        'm.new_content': content,
        'm.relates_to': {
          'rel_type': RelationshipTypes.edit,
          'event_id': r'$bot',
        },
      },
    );
    final timeline = timelineOf([redone, original]);
    expect(timeline.redoableAnswerId, isNull);
    final shown = original.getDisplayEvent(timeline);
    expect(shown.body, 'Another answer');
    expect(shown.supportDestinationPath, path);
  });

  test("Pangea Bot's latest reply, as before", () {
    expect(redoable([message(r'$bot', botId, roomId: otherChatId)]), r'$bot');
    expect(redoable([message(r'$mine', client.userID!)]), isNull);
  });
}
