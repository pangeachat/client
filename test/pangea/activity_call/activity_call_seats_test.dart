import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../get_test_client.dart';

/// Who writes a Hard seat's finish: the app never does (contract section 4).
void main() {
  late Client client;
  const partner = '@partner:x';
  var counter = 0;

  setUpAll(() async => client = await getTestClient());
  tearDownAll(() => client.dispose(closeDatabase: true));
  tearDown(() => client.rooms.clear());

  void put(
    Room room,
    String type,
    Map<String, dynamic> content, {
    String stateKey = '',
    String? sender,
  }) {
    room.setState(
      Event(
        type: type,
        stateKey: stateKey,
        content: content,
        eventId: '\$e${counter++}',
        senderId: sender ?? client.userID!,
        originServerTs: DateTime(2026, 12, 2),
        room: room,
      ),
    );
  }

  Room session({required String playLevel, required List<String> seated}) {
    final room = Room(
      id: '!session${counter++}:x',
      client: client,
      membership: Membership.join,
    );
    put(room, PangeaEventTypes.activityPlan, {
      'activity_id': 'act',
      'play_level': playLevel,
    });
    put(
      room,
      PangeaEventTypes.activityRole,
      ActivityRolesModel({
        for (final (i, user) in seated.indexed)
          'role$i': ActivityRoleModel(id: 'role$i', userId: user, role: 'r$i'),
      }).toJson(),
    );
    client.rooms.add(room);
    return room;
  }

  test('the app never writes a Hard seat\'s finish', () async {
    final room = session(playLevel: 'hard', seated: [client.userID!, partner]);
    expect(room.finishActivity, throwsStateError);
    expect(room.finishActivityForAll, throwsStateError);
    expect(room.ownRoleState?.isFinished, isFalse);
  });
}
