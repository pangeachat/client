import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/activity_sessions/hard_session_call_bar.dart';
import '../get_test_client.dart';

/// "Call a friend" lists a contact by their membership as loaded on demand:
/// member events are loaded lazily, so one not in memory after a restart is
/// not a friend who left.
void main() {
  late Client client;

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
    client = await getTestClient();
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

  test(
    'coursemates are offered beside friends: the course\'s joined members, '
    'not me, not the bot, not a teacher, not someone already listed',
    () async {
      client.rooms.clear();
      final session = Room(
        id: '!session:x',
        client: client,
        membership: Membership.join,
      );
      final course = Room(
        id: '!course:x',
        client: client,
        membership: Membership.join,
      );
      var n = 0;
      void put(String type, String key, Map<String, dynamic> content) =>
          course.setState(
            Event(
              type: type,
              stateKey: key,
              content: content,
              senderId: client.userID!,
              eventId: '\$c${n++}',
              originServerTs: DateTime(2026, 12, 3),
              room: course,
            ),
          );
      put(EventTypes.RoomCreate, '', {'type': 'm.space'});
      put('pangea.course_plan', '', {'uuid': 'plan'});
      put(EventTypes.SpaceChild, session.id, {
        'via': ['x'],
      });
      put(EventTypes.RoomPowerLevels, '', {
        'users': {'@teacher:x': 100},
      });
      const members = ['@friend:x', '@coursemate:x', '@teacher:x', '@bot:x'];
      for (final m in [client.userID!, ...members]) {
        put(EventTypes.RoomMember, m, {'membership': 'join'});
      }
      course.summary = RoomSummary.fromJson({
        'm.joined_member_count': members.length + 1,
        'm.invited_member_count': 0,
      });
      client.rooms
        ..add(session)
        ..add(course);
      dotenv.testLoad(mergeWith: {'BOT_NAME': '@bot:x'});

      final coursemates = await callableCoursemates(session, [
        session.unsafeGetUserFromMemoryOrFallback('@friend:x'),
      ]);
      expect(coursemates.map((u) => u.id), ['@coursemate:x']);
    },
  );
}
