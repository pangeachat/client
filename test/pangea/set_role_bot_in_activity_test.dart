import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/widgets/users/member_actions.dart';
import 'activity_session_fixtures.dart';
import 'get_test_client.dart';

/// pangea-bot#1598 — the bot writes session state (awarded goals, summaries)
/// at its own power level, so a session admin lowering it from the bot's
/// member menu silently lost the learner's goal credit. The bot's menu in an
/// activity session offers no permission change, as it offers no kick or ban.

void main() {
  const botId = '@bot:fakeServer.notExisting';
  const otherId = '@other:fakeServer.notExisting';

  late Client client;

  setUpAll(() async {
    // User.isBotInActivity reads BotName.byEnvironment, which needs
    // GetStorage and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('set_role_bot');
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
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
  });

  tearDown(() async {
    await client.dispose();
  });

  /// Gives [room] the session power levels with the viewer as admin and the
  /// bot at 50, as a session the viewer launched has them.
  Room withAdminViewer(Room room) {
    room.setState(
      activitySessionStateEvent(
        room,
        type: EventTypes.RoomPowerLevels,
        content: {
          ...RoomDefaults.defaultPowerLevelsContent(),
          'users': {testSessionUserId: 100, botId: 50},
        },
      ),
    );
    client.rooms.add(room);
    return room;
  }

  Room sessionRoom() => withAdminViewer(activitySessionRoom(client));

  Room groupChat() => withAdminViewer(
    Room(
      id: '!group:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    ),
  );

  User member(String id, Room room) => User(id, membership: 'join', room: room);

  group('User.isBotInActivity', () {
    test('true for the bot in a session room', () {
      final room = sessionRoom();
      expect(member(botId, room).isBotInActivity(room: room), true);
    });

    test("falls back to the member's own room when none is passed", () {
      expect(member(botId, sessionRoom()).isBotInActivity(), true);
    });

    test('false for another member of a session room', () {
      final room = sessionRoom();
      expect(member(otherId, room).isBotInActivity(room: room), false);
    });

    test('false for the bot in a group chat', () {
      final room = groupChat();
      expect(member(botId, room).isBotInActivity(room: room), false);
    });
  });

  group('SetRoleMemberAction', () {
    SetRoleMemberAction actionFor(User user) => SetRoleMemberAction(
      user: user,
      isBotInActivity: user.isBotInActivity(),
    );

    test('hidden for the bot in a session room', () {
      expect(actionFor(member(botId, sessionRoom())).visible(), false);
    });

    test('shown for another member of a session room', () {
      expect(actionFor(member(otherId, sessionRoom())).visible(), true);
    });

    test('shown for the bot in a group chat', () {
      expect(actionFor(member(botId, groupChat())).visible(), true);
    });
  });
}
