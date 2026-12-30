import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/authentication/p_logout.dart';
import 'package:fluffychat/features/room_summaries/activity_session_previews_extension.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import 'sentry_capture_harness.dart';

/// Work that started while the learner was signed in and kept going after
/// sign-out. On a signed-out client the SDK's `bearerToken!` and
/// `client.userID!` throw null checks, which reached Sentry as CLIENT-F0R,
/// CLIENT-DVN (the world map's member refill), CLIENT-FB2 (a second logout)
/// and CLIENT-FAV (a translation saved after sign-out).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late SentryCaptureHarness sentry;

  setUp(() async {
    sentry = SentryCaptureHarness();
    await sentry.init();
  });

  tearDown(() => sentry.close());

  /// A client nobody is logged in on: `userID` and `bearerToken` are null,
  /// as they are once sign-out has cleared the account.
  Future<Client> signedOutClient(String name) async {
    final client = Client(
      name,
      httpClient: FakeMatrixApi(),
      database: await MatrixSdkDatabase.init(
        name,
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    addTearDown(client.dispose);
    return client;
  }

  test('the world map member refill stops once the account is signed out '
      '(CLIENT-F0R, CLIENT-DVN)', () async {
    final client = await signedOutClient('refill');
    // A joined session room whose seat holder's membership is unknown: the
    // shape the refill sweep picks up.
    final room = Room(
      id: '!session:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    Event state(String type, Map<String, dynamic> content) => Event(
      type: type,
      content: content,
      stateKey: '',
      senderId: '@other:fakeServer.notExisting',
      eventId: '\$$type',
      originServerTs: DateTime.utc(2026, 1, 1),
      room: room,
    );
    room.setState(
      state(EventTypes.RoomCreate, {
        'type': '${PangeaRoomTypes.activitySession}:activity-1',
      }),
    );
    room.setState(
      state(
        PangeaEventTypes.activityRole,
        ActivityRolesModel({
          'r1': ActivityRoleModel(
            id: 'r1',
            userId: '@other:fakeServer.notExisting',
            role: 'Guide',
          ),
        }).toJson(),
      ),
    );
    client.rooms.add(room);

    late bool filled;
    await sentry.expectNoReport(() async {
      filled = await WorldMapPinsManager().loadSessionParticipants(client);
    });
    expect(filled, isFalse);
  });

  test('logging out an account that is already signed out does nothing '
      '(CLIENT-FB2)', () async {
    final client = await signedOutClient('logout');
    await expectLater(logOutIfSignedIn(client), completes);
  });

  test('a translation that returns after sign-out is not saved '
      '(CLIENT-FAV)', () async {
    final client = await signedOutClient('representation');
    final room = Room(
      id: '!chat:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    final timeline = await room.getTimeline();
    addTearDown(timeline.cancelSubscriptions);
    final message = PangeaMessageEvent(
      event: Event(
        type: EventTypes.Message,
        eventId: r'$msg:fakeServer.notExisting',
        senderId: '@other:fakeServer.notExisting',
        originServerTs: DateTime.utc(2026, 1, 1),
        content: {'msgtype': 'm.text', 'body': 'hola'},
        room: room,
      ),
      timeline: timeline,
      ownMessage: false,
    );

    final saved = await message.sendTokenCorrection(
      'hola',
      PangeaMessageTokens(
        tokens: [
          PangeaToken.fromJson({
            'text': {'content': 'hola', 'offset': 0, 'length': 4},
            'lemma': {'text': 'hola', 'save_vocab': true, 'form': 'hola'},
            'pos': 'INTJ',
            'morph': <String, dynamic>{},
          }),
        ],
      ),
    );
    expect(saved, isNull);
  });

  test('a session read with no access token says the account is signed out '
      '(CLIENT-FD1)', () async {
    final client = await signedOutClient('sessions');
    final signedOut = throwsA(isA<NotLoggedInException>());

    await expectLater(
      client.loadRoomSummaries(['!session:x'], l1Code: null),
      signedOut,
    );
    await expectLater(
      client.loadActivitySessionPreviews(['!course:x'], l1Code: null),
      signedOut,
    );
  });
}
