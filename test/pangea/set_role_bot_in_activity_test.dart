import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/widgets/users/member_actions.dart';
import 'get_test_client.dart';

/// pangea-bot#1598 — the bot writes session state (awarded goals, summaries)
/// at its own power level, so a session admin lowering it from the bot's
/// member menu silently lost the learner's goal credit. Kick and ban were
/// already hidden for the bot in an activity; the permission item now is too.

void main() {
  const userId = '@test:fakeServer.notExisting';
  const botId = '@bot:fakeServer.notExisting';
  const roomId = '!session:fakeServer.notExisting';

  late Client client;

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  User botInAdminRoom() {
    final room = Room(id: roomId, client: client, membership: Membership.join);
    room.setState(
      Event(
        type: EventTypes.RoomPowerLevels,
        content: {
          ...RoomDefaults.defaultPowerLevelsContent(),
          'users': {userId: 100, botId: 50},
        },
        stateKey: '',
        senderId: userId,
        eventId: '\$powerLevels',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    client.rooms.add(room);
    return User(botId, membership: 'join', room: room);
  }

  test('hidden for the bot in an activity session', () {
    final action = SetRoleMemberAction(
      user: botInAdminRoom(),
      isBotInActivity: true,
    );
    expect(action.visible(), false);
  });

  test('still shown to an admin outside an activity session', () {
    final action = SetRoleMemberAction(
      user: botInAdminRoom(),
      isBotInActivity: false,
    );
    expect(action.visible(), true);
  });
}
