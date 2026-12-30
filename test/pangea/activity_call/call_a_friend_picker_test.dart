import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import '../get_test_client.dart';

/// The fake homeserver, plus the account-data write a new direct chat
/// makes, which it does not know; records each room created or joined and
/// each `m.direct` written.
class _Server extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  final created = <Map<String, dynamic>>[];
  final joined = <String>[];
  final direct = <Map<String, dynamic>>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.path;
    if (request.method == 'PUT' && path.endsWith('/account_data/m.direct')) {
      direct.add(
        jsonDecode(await request.finalize().bytesToString())
            as Map<String, dynamic>,
      );
      return http.StreamedResponse(Stream.value(utf8.encode('{}')), 200);
    }
    if (request.method == 'POST' && path.endsWith('/join')) {
      joined.add(
        Uri.decodeComponent(path.split('/rooms/').last.split('/').first),
      );
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'room_id': joined.last}))),
        200,
      );
    }
    if (request.method == 'POST' && path.endsWith('/createRoom')) {
      final body = await request.finalize().bytesToString();
      created.add(jsonDecode(body) as Map<String, dynamic>);
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'room_id': '!new:x'}))),
        200,
      );
    }
    return _matrix.send(request);
  }
}

/// "Call a friend" lists a contact by their membership as loaded on demand:
/// member events are loaded lazily, so one not in memory after a restart is
/// not a friend who left.
void main() {
  late Client client;
  final server = _Server();

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tempDir = await Directory.systemTemp.createTemp('call_a_friend');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    // The bot and support accounts are named by the environment.
    dotenv.testLoad(mergeWith: {});
    client = await getTestClient(httpClient: server);
  });
  tearDownAll(() => client.dispose(closeDatabase: true));

  Room dmWith(String peer, String id) {
    final room = Room(id: id, client: client, membership: Membership.join);
    room.summary = RoomSummary.fromJson({'m.joined_member_count': 2});
    client.rooms.add(room);
    return room;
  }

  test('a joined friend whose member event is not in memory is listed; one '
      'still invited is not', () async {
    client.rooms.clear();
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        '@joined:x': ['!a:x'],
        '@invited:x': ['!b:x'],
      },
    );
    final joinedDm = dmWith('@joined:x', '!a:x');
    dmWith('@invited:x', '!b:x');
    // Nothing about either peer is loaded in the room itself.
    expect(joinedDm.getState(EventTypes.RoomMember, '@joined:x'), isNull);

    final asked = <String>[];
    final friends = await callableFriends(
      client,
      membershipOf: (room, userId) async {
        asked.add(userId);
        return userId == '@joined:x' ? Membership.join : Membership.invite;
      },
    );
    expect(asked, containsAll(['@joined:x', '@invited:x']));
    expect(friends.map((u) => u.id), ['@joined:x']);
  });

  group('the direct chat a Hard-session call goes through (#10184)', () {
    const peer = '@peer:x';
    var n = 0;

    // A direct chat with [peer] that this account has joined, with [peer]'s
    // own membership loaded, and its last message at [at].
    Room chat(String id, Membership peerMembership, DateTime at) {
      final room = Room(id: id, client: client, membership: Membership.join);
      room.setState(
        Event(
          type: EventTypes.RoomMember,
          stateKey: peer,
          content: {'membership': peerMembership.name},
          senderId: peer,
          eventId: '\$m${n++}',
          originServerTs: at,
          room: room,
        ),
      );
      room.lastEvent = Event(
        type: EventTypes.Message,
        content: {'msgtype': 'm.text', 'body': 'hi'},
        senderId: client.userID!,
        eventId: '\$t${n++}',
        originServerTs: at,
        room: room,
      );
      client.rooms.add(room);
      return room;
    }

    void direct(List<String> roomIds) {
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {peer: roomIds},
      );
    }

    setUp(() => client.rooms.clear());

    test('a joined chat the other person left is not called through, and is '
        'no pending request', () async {
      direct(['!left:x']);
      chat('!left:x', Membership.leave, DateTime(2026, 12, 3));

      final found = await peerChat(client, peer);
      expect(found.callable, isNull);
      expect(found.requestSent, isFalse);
    });

    test('the newest chat both have joined is called through, not a newer '
        'one the other person left', () async {
      direct(['!older:x', '!both:x', '!left:x']);
      chat('!older:x', Membership.join, DateTime(2026, 12, 1));
      chat('!both:x', Membership.join, DateTime(2026, 12, 2));
      chat('!left:x', Membership.leave, DateTime(2026, 12, 3));

      final found = await peerChat(client, peer);
      expect(found.callable?.id, '!both:x');
    });

    test('a chat I joined where the other person is still invited is a chat '
        'request sent', () async {
      direct(['!left:x', '!asked:x']);
      chat('!left:x', Membership.leave, DateTime(2026, 12, 1));
      chat('!asked:x', Membership.invite, DateTime(2026, 12, 2));

      final found = await peerChat(client, peer);
      expect(found.callable, isNull);
      expect(found.requestSent, isTrue);
    });

    test('a friend whose only chat they left is not offered in "Call a '
        'friend"', () async {
      direct(['!left:x']);
      final left = chat('!left:x', Membership.leave, DateTime(2026, 12, 3));
      left.summary = RoomSummary.fromJson({'m.joined_member_count': 1});

      expect(await callableFriends(client), isEmpty);
    });

    test('a chat request to someone whose joined chat they left starts a new '
        'direct chat inviting them, not the old chat', () async {
      direct(['!left:x']);
      chat('!left:x', Membership.leave, DateTime(2026, 12, 3));
      expect(client.getDirectChatFromUserId(peer), '!left:x');
      // The new chat, as its first sync brings it in, so nothing waits on it.
      client.rooms.add(
        Room(id: '!new:x', client: client, membership: Membership.join),
      );
      server.created.clear();

      await sendChatRequest(client, peer);

      expect(server.created, hasLength(1));
      final body = server.created.single;
      expect(body['invite'], [peer]);
      expect(body['is_direct'], isTrue);
    });

    test('a chat request they sent first is accepted, even beside a newer '
        'joined chat they left, and no new chat is started', () async {
      direct(['!left:x']);
      chat('!left:x', Membership.leave, DateTime(2026, 12, 3));
      final theirs = Room(
        id: '!theirs:x',
        client: client,
        membership: Membership.invite,
      );
      theirs.setState(
        Event(
          type: EventTypes.RoomMember,
          stateKey: client.userID!,
          content: {'membership': 'invite', 'is_direct': true},
          senderId: peer,
          eventId: '\$m${n++}',
          originServerTs: DateTime(2026, 12, 2),
          room: theirs,
        ),
      );
      client.rooms.add(theirs);
      server.created.clear();
      server.joined.clear();
      server.direct.clear();

      await sendChatRequest(client, peer);

      expect(server.joined, ['!theirs:x']);
      expect(server.created, isEmpty);
      // Filed as a direct chat with them, so it is found once joined.
      expect(server.direct.last[peer], contains('!theirs:x'));
    });

    test('nothing new is started when, by the tap, they have accepted or a '
        'request is already waiting', () async {
      direct(['!left:x', '!both:x']);
      chat('!left:x', Membership.leave, DateTime(2026, 12, 3));
      final both = chat('!both:x', Membership.join, DateTime(2026, 12, 2));
      server.created.clear();

      await sendChatRequest(client, peer);
      expect(server.created, isEmpty);

      client.rooms.remove(both);
      direct(['!left:x', '!asked:x']);
      chat('!asked:x', Membership.invite, DateTime(2026, 12, 2));

      await sendChatRequest(client, peer);
      expect(server.created, isEmpty);
    });

    test('their accepting is seen on the next sync, though an earlier read '
        'left "invited" in memory of a chat never opened', () async {
      direct(['!sent:x']);
      // The earlier read cached "invited"; the chat was never opened, so the
      // sync bringing their join writes it to the store and not to memory.
      final sent = chat('!sent:x', Membership.invite, DateTime(2026, 12, 2));
      expect(sent.partial, isTrue);
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'accepted',
          rooms: RoomsUpdate(
            join: {
              sent.id: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: EventTypes.RoomMember,
                      stateKey: peer,
                      content: {'membership': 'join'},
                      senderId: peer,
                      eventId: '\$accepted',
                      originServerTs: DateTime(2026, 12, 3),
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      );
      expect(
        sent.getState(EventTypes.RoomMember, peer)?.content['membership'],
        'invite',
      );

      expect(await loadedMembership(sent, peer), Membership.join);
      expect((await peerChat(client, peer)).callable, sent);
    });
  });
}
