import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/calls/call_service.dart';

/// The SDK's `getTimeline` returns the room's newest timeline, whoever asked for
/// it. Other code that loads the same room as a chat opens must not leave that
/// chat with a timeline that is cancelled or updates nobody: it then shows no
/// new message until the app is reloaded.
///
/// The loads only overlap while senders are read from disk, so each test starts
/// the client from a database it has not read yet.
void main() {
  const me = '@test:fakeServer.notExisting';
  const friend = '@friend:fakeServer.notExisting';
  const roomId = '!dm:fakeServer.notExisting';

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(sqfliteFfiInit);

  late Database disk;

  Future<Client> client() async => Client(
    'timeline-race-test',
    httpClient: FakeMatrixApi(),
    database: await MatrixSdkDatabase.init(
      'timeline-race-test',
      database: disk,
      sqfliteFactory: databaseFactoryFfi,
    ),
  );

  MatrixEvent message(String id, String sender) => MatrixEvent(
    type: EventTypes.Message,
    content: {'msgtype': MessageTypes.Text, 'body': id},
    senderId: sender,
    eventId: '\$$id',
    originServerTs: DateTime.now(),
  );

  SyncUpdate sync(String batch, List<MatrixEvent> events) => SyncUpdate(
    nextBatch: batch,
    rooms: RoomsUpdate(
      join: {
        roomId: JoinedRoomUpdate(timeline: TimelineUpdate(events: events)),
      },
    ),
  );

  Future<Room> coldRoom() async {
    disk = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    final before = await client();
    await before.login(
      LoginType.mLoginPassword,
      token: 'abcd',
      identifier: AuthenticationUserIdentifier(user: me),
      deviceId: 'GHTYAJCE',
    );
    await before.abortSync();
    await before.handleSync(
      SyncUpdate(
        nextBatch: 'a',
        accountData: [
          BasicEvent(
            type: 'm.direct',
            content: {
              friend: [roomId],
            },
          ),
        ],
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  for (final user in [me, friend])
                    MatrixEvent(
                      type: EventTypes.RoomMember,
                      content: {'membership': 'join'},
                      senderId: user,
                      stateKey: user,
                      eventId: '\$join$user',
                      originServerTs: DateTime.now(),
                    ),
                  message('hello', me),
                  message('hi', friend),
                ],
              ),
            ),
          },
        ),
      ),
    );
    // The app starting again on the same device.
    final after = await client();
    await after.init(waitForFirstSync: false);
    await after.abortSync();
    return after.getRoomById(roomId)!;
  }

  Future<void> expectLive(
    Room room,
    Future<Object?> Function() otherLoad, {
    required bool chatFirst,
  }) async {
    var updates = 0;
    void onUpdate() => updates++;
    late Timeline chat;
    Future<void> openChat() async =>
        chat = await room.getOwnTimeline(onUpdate: onUpdate);

    await Future.wait(
      chatFirst ? [openChat(), otherLoad()] : [otherLoad(), openChat()],
    );
    updates = 0;
    await room.client.handleSync(sync('b', [message('new', friend)]));
    await pumpEventQueue();

    expect(chat.events.first.eventId, r'$new');
    expect(chat.onUpdate, onUpdate);
    expect(updates, isPositive);
  }

  test('a chat opened midway through the missed-call scan', () async {
    final room = await coldRoom();
    var scanning = true;
    final scan = CallService(
      room.client,
    ).ringsMissed().whenComplete(() => scanning = false);
    // A scan that makes a timeline is now reading that timeline's senders.
    while (scanning && room.timeline == null) {
      await Future<void>.delayed(Duration.zero);
    }
    await expectLive(room, () => scan, chatFirst: true);
  });

  for (final chatFirst in [true, false]) {
    final order = chatFirst ? 'before' : 'after';

    test('a chat opened just $order the missed-call scan', () async {
      final room = await coldRoom();
      expect(CallService.couldRingHere(room), isTrue);
      await expectLive(
        room,
        CallService(room.client).ringsMissed,
        chatFirst: chatFirst,
      );
    });

    test('a chat opened just $order a chat list preview loads', () async {
      final room = await coldRoom();
      await expectLive(room, room.getTimeline, chatFirst: chatFirst);
    });
  }
}
