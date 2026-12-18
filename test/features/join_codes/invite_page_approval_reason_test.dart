import 'dart:convert';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/join_codes/knock_notification_utils.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/routes/chat/chat_details/invite/pangea_invitation_selection.dart';
import '../../pangea/get_test_client.dart';
import '../../pangea/invite_page_harness.dart';

/// The learner's notification says their request to join was accepted only
/// when the invite carries the approval reason (#10167), so approving someone
/// from the invite page's list of people asking must send it.
void main() {
  const me = '@test:fakeServer.notExisting';
  const asking = '@asking:fakeServer.notExisting';
  const other = '@other:fakeServer.notExisting';
  const roomId = '!course:fakeServer.notExisting';
  final invitePath = '/client/v3/rooms/${Uri.encodeComponent(roomId)}/invite';

  late Client client;
  late InvitePageHarness harness;

  setUpAll(() async {
    harness = await InvitePageHarness.create();
  });

  setUp(() async {
    client = await getTestClient();
    final api = FakeMatrixApi.currentApi!;
    api.api['POST']![invitePath] = (_) => {};
    api.api['GET']!['/client/v3/rooms/${Uri.encodeComponent(roomId)}/members'] =
        (_) => {
          'chunk': [
            for (final (user, membership) in [(me, 'join'), (asking, 'knock')])
              {
                'type': EventTypes.RoomMember,
                'state_key': user,
                'sender': user,
                'event_id': '\$member$user',
                'room_id': roomId,
                'origin_server_ts': 0,
                'content': {'membership': membership},
              },
          ],
        };
  });

  tearDown(() => client.dispose());

  Event state(
    Room room,
    String type,
    Map<String, Object?> content, [
    String stateKey = '',
  ]) => Event(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: me,
    eventId: '\$$type$stateKey',
    originServerTs: DateTime.now(),
    room: room,
  );

  void buildRoom() {
    final room = Room(id: roomId, client: client, membership: Membership.join);
    room.setState(
      state(room, EventTypes.RoomPowerLevels, {
        ...RoomDefaults.defaultPowerLevelsContent(),
        'users': {me: 100},
      }),
    );
    room.setState(
      state(room, EventTypes.RoomJoinRules, {
        'join_rule': 'knock',
        'access_code': 'abc12de',
      }),
    );
    room.setState(
      state(room, EventTypes.RoomMember, {'membership': 'join'}, me),
    );
    room.setState(
      state(room, EventTypes.RoomMember, {'membership': 'knock'}, asking),
    );
    client.rooms.add(room);
  }

  Future<Map<String, Object?>> inviteBody(
    WidgetTester tester,
    String userId,
  ) async {
    buildRoom();
    await harness.pump(tester, client: client, roomId: roomId);
    final controller = tester.state<PangeaInvitationSelectionController>(
      find.byType(PangeaInvitationSelection),
    );
    await tester.runAsync(() async {
      controller.inviteAction(userId);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump(const Duration(seconds: 1));
    final calls = FakeMatrixApi.calledEndpoints[invitePath] ?? [];
    expect(calls, isNotEmpty);
    final body = calls.first;
    return (body is String ? jsonDecode(body) : body) as Map<String, Object?>;
  }

  testWidgets('approving someone who asked sends the approval reason', (
    tester,
  ) async {
    final body = await inviteBody(tester, asking);

    expect(body['user_id'], asking);
    expect(body['reason'], knockApprovalReason);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('inviting someone who did not ask sends no reason', (
    tester,
  ) async {
    final body = await inviteBody(tester, other);

    expect(body['user_id'], other);
    expect(body.containsKey('reason'), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1));
  });
}
