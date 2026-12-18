import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_call_seats.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_room_extension.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import '../get_test_client.dart';

/// Who is let in without asking, and who writes a Hard seat's finish:
/// a direct-message invite is accepted on its own only from a learner seated
/// with this one in the same Hard session (owner decision D9), and the app
/// never writes a Hard seat's finish (contract section 4).
void main() {
  late Client client;
  const partner = '@partner:x';
  const stranger = '@stranger:x';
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

  Room dmInviteFrom(String inviter) {
    final room = Room(
      id: '!dm${counter++}:x',
      client: client,
      membership: Membership.invite,
    );
    put(
      room,
      EventTypes.RoomMember,
      {'membership': 'invite', 'is_direct': true},
      stateKey: client.userID!,
      sender: inviter,
    );
    client.rooms.add(room);
    return room;
  }

  test('a DM invite from the learner seated with me in a Hard session is '
      'accepted on its own', () {
    session(playLevel: 'hard', seated: [client.userID!, partner]);
    expect(acceptsDmInviteAutomatically(client, dmInviteFrom(partner)), isTrue);
  });

  test('no other DM invite is: not from someone outside the session, not '
      'from a partner in a session that is not Hard', () {
    session(playLevel: 'hard', seated: [client.userID!, partner]);
    expect(
      acceptsDmInviteAutomatically(client, dmInviteFrom(stranger)),
      isFalse,
    );
    client.rooms.clear();
    session(playLevel: 'medium', seated: [client.userID!, partner]);
    expect(
      acceptsDmInviteAutomatically(client, dmInviteFrom(partner)),
      isFalse,
    );
  });

  test('the app never writes a Hard seat\'s finish', () async {
    final room = session(playLevel: 'hard', seated: [client.userID!, partner]);
    expect(room.finishActivity, throwsStateError);
    expect(room.finishActivityForAll, throwsStateError);
    expect(room.ownRoleState?.isFinished, isFalse);
  });

  group('a coursemate ringing me into a Hard session', () {
    // A course I have joined, listing [sessionId], with [members] joined.
    Room course(String sessionId, List<String> members) {
      final room = Room(
        id: '!course${counter++}:x',
        client: client,
        membership: Membership.join,
      );
      put(room, EventTypes.RoomCreate, {'type': 'm.space'});
      put(room, PangeaEventTypes.coursePlan, {'uuid': 'plan'});
      put(room, EventTypes.SpaceChild, {
        'via': ['x'],
      }, stateKey: sessionId);
      for (final m in members) {
        put(room, EventTypes.RoomMember, {'membership': 'join'}, stateKey: m);
      }
      client.rooms.add(room);
      return room;
    }

    // A session I am invited to, by [inviter].
    Room invitedSession(String inviter) {
      final room = Room(
        id: '!invited${counter++}:x',
        client: client,
        membership: Membership.invite,
      );
      put(
        room,
        EventTypes.RoomMember,
        {'membership': 'invite'},
        stateKey: client.userID!,
        sender: inviter,
      );
      client.rooms.add(room);
      return room;
    }

    // The session's preview, as the open-session list reads it.
    RoomSummaryResponse preview({
      required String playLevel,
      required List<String> seated,
    }) => RoomSummaryResponse.fromJson({
      PangeaEventTypes.activityPlan: {
        'default': {
          'content': {'activity_id': 'act', 'play_level': playLevel},
        },
      },
      PangeaEventTypes.activityRole: {
        'default': {
          'content': ActivityRolesModel({
            for (final (i, user) in seated.indexed)
              'role$i': ActivityRoleModel(id: 'role$i', userId: user),
          }).toJson(),
        },
      },
      'membership_summary': {for (final u in seated) u: 'join'},
    }, l1Code: null);

    Future<bool> accepts(
      Room dm,
      RoomSummaryResponse? Function(String id) read,
    ) =>
        acceptsDmInviteForCoursemateCall(client, dm.id, (id) async => read(id));

    test('accepted: invited by them to a Hard session our course lists, with '
        'them in a seat', () async {
      final session = invitedSession(partner);
      course(session.id, [client.userID!, partner]);
      final dm = dmInviteFrom(partner);
      expect(
        await accepts(dm, (_) => preview(playLevel: 'hard', seated: [partner])),
        isTrue,
      );
    });

    test('not accepted: the inviter not seated, a session not Hard, no '
        'invite to the session from them, no shared course, an unreadable '
        'preview', () async {
      // Not seated.
      var session = invitedSession(partner);
      course(session.id, [client.userID!, partner]);
      var dm = dmInviteFrom(partner);
      expect(
        await accepts(dm, (_) => preview(playLevel: 'hard', seated: [])),
        isFalse,
      );
      // Medium, not Hard.
      expect(
        await accepts(
          dm,
          (_) => preview(playLevel: 'medium', seated: [partner]),
        ),
        isFalse,
      );
      // Unreadable preview.
      expect(await accepts(dm, (_) => null), isFalse);
      client.rooms.clear();

      // Invited to the session by someone else.
      session = invitedSession(stranger);
      course(session.id, [client.userID!, partner, stranger]);
      dm = dmInviteFrom(partner);
      expect(
        await accepts(dm, (_) => preview(playLevel: 'hard', seated: [partner])),
        isFalse,
      );
      client.rooms.clear();

      // No course of mine lists the session with them in it.
      session = invitedSession(partner);
      course(session.id, [client.userID!]);
      dm = dmInviteFrom(partner);
      expect(
        await accepts(dm, (_) => preview(playLevel: 'hard', seated: [partner])),
        isFalse,
      );
    });

    test('not accepted when the session invite is withdrawn while the preview '
        'is being read', () async {
      final session = invitedSession(partner);
      course(session.id, [client.userID!, partner]);
      final dm = dmInviteFrom(partner);
      expect(
        await accepts(dm, (_) {
          // Withdrawn meanwhile.
          session.membership = Membership.leave;
          return preview(playLevel: 'hard', seated: [partner]);
        }),
        isFalse,
      );
    });

    test('the DM invite withdrawn before a later consideration: not '
        'accepted', () async {
      final session = invitedSession(partner);
      course(session.id, [client.userID!, partner]);
      final dm = dmInviteFrom(partner);
      dm.membership = Membership.leave;
      expect(
        await accepts(dm, (_) => preview(playLevel: 'hard', seated: [partner])),
        isFalse,
      );
    });
  });
}
