import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat_list/chat_list_order_room_extension.dart';
import '../get_test_client.dart';

/// The Chats list's order (#10325): invitations, then favourites, then chats
/// with unread messages (most unread first), then the rest by newest. Newest
/// first alone buried an unread chat under read ones as soon as those got
/// newer messages.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '@test:fakeServer.notExisting';
  final now = DateTime(2026, 12, 28, 12);

  late Client client;

  Room addRoom(
    String name, {
    required int minutesAgo,
    int unread = 0,
    bool favourite = false,
    Membership membership = Membership.join,
  }) {
    final room = Room(
      id: '!$name:fakeServer.notExisting',
      client: client,
      membership: membership,
      notificationCount: unread,
    );
    room.lastEvent = Event(
      type: EventTypes.Message,
      content: {'msgtype': MessageTypes.Text, 'body': name},
      senderId: userId,
      eventId: '\$last-$name',
      originServerTs: now.subtract(Duration(minutes: minutesAgo)),
      room: room,
    );
    if (favourite) {
      room.roomAccountData['m.tag'] = BasicEvent(
        type: 'm.tag',
        content: {
          'tags': {TagType.favourite: <String, Object?>{}},
        },
      );
    }
    client.rooms.add(room);
    return room;
  }

  List<Room> ordered() =>
      client.rooms.toList()..sort((a, b) => a.compareInChatList(b));

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  test('an unread chat is listed above a read chat with a newer message', () {
    final readNewest = addRoom('read-newest', minutesAgo: 1);
    final unreadOlder = addRoom('unread-older', minutesAgo: 60, unread: 1);
    final readOldest = addRoom('read-oldest', minutesAgo: 120);

    expect(ordered(), [unreadOlder, readNewest, readOldest]);
  });

  test('among unread chats, the one with more unread comes first', () {
    final oneUnreadNewer = addRoom('one-unread', minutesAgo: 5, unread: 1);
    final fiveUnreadOlder = addRoom('five-unread', minutesAgo: 90, unread: 5);

    expect(ordered(), [fiveUnreadOlder, oneUnreadNewer]);
  });

  test('unread chats with the same count are listed newest first', () {
    final older = addRoom('older', minutesAgo: 30, unread: 2);
    final newer = addRoom('newer', minutesAgo: 10, unread: 2);

    expect(ordered(), [newer, older]);
  });

  test('a muted chat with new messages keeps its place by time', () {
    // The server counts no notifications for a muted chat, so a new message
    // there only moves it by its time.
    final readNewest = addRoom('read-newest', minutesAgo: 1);
    final mutedWithNewMessages = addRoom('muted', minutesAgo: 10);
    final unreadOldest = addRoom('unread-oldest', minutesAgo: 200, unread: 1);

    expect(ordered(), [unreadOldest, readNewest, mutedWithNewMessages]);
  });

  test('invitations lead, then favourites, then unread, then the rest', () {
    final rest = addRoom('rest', minutesAgo: 1);
    final unread = addRoom('unread', minutesAgo: 50, unread: 3);
    final favourite = addRoom('favourite', minutesAgo: 300, favourite: true);
    final invitation = addRoom(
      'invitation',
      minutesAgo: 400,
      membership: Membership.invite,
    );

    expect(ordered(), [invitation, favourite, unread, rest]);
  });

  test('a read chat returns to its place by time', () {
    final newest = addRoom('newest', minutesAgo: 1);
    final chat = addRoom('chat', minutesAgo: 60, unread: 2);
    final oldest = addRoom('oldest', minutesAgo: 120);
    expect(ordered(), [chat, newest, oldest]);

    chat.notificationCount = 0;

    expect(ordered(), [newest, chat, oldest]);
  });

  // The order is only real if the Chats list applies it. `filteredRooms`
  // reads the client through `Matrix.of(context)`, so exercising it means
  // pumping the whole chat list; a source check pins the call instead (the
  // same trade `chat_list_line_wiring_test.dart` makes).
  test('the Chats list sorts its rooms with this order', () {
    final source = File(
      'lib/routes/chat_list/chat_list.dart',
    ).readAsStringSync();
    final getter = source.indexOf('List<Room> get filteredRooms');
    expect(getter, isNonNegative);

    expect(
      source.substring(getter, getter + 300),
      contains('compareInChatList('),
    );
  });
}
