import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/activity_sessions/activity_call_copy.dart';
import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/routes/chat/calls/call_record.dart';
import 'package:fluffychat/routes/chat/calls/session_call_card.dart';
import 'package:fluffychat/routes/chat/calls/session_call_view.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/extensions/pangea_event_extension.dart';
import 'package:fluffychat/utils/matrix_sdk_extensions/filtered_timeline_extension.dart';
import '../get_test_client.dart';

/// A call played for an activity leaves nothing to see in its DM: its card
/// is still written there, but neither drawn in the conversation nor taken
/// as the chat list's line. An ordinary call's card is unchanged.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  late Client client;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('call_card_hidden');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'BOT_NAME': '@bot:x', 'SYNAPSE_URL': 'https://example.com'},
    );
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);
    client = await getTestClient();
  });
  tearDownAll(() => client.dispose(closeDatabase: true));

  Event card(
    Room room, {
    String? activityRoomId,
    bool answered = true,
    String? id,
  }) => Event(
    type: PangeaEventTypes.call,
    content: {
      'msgtype': PangeaEventTypes.call,
      'body': 'Voice call (0:52)',
      'duration_ms': 52000,
      'video': false,
      'answered': answered,
      'declined': false,
      'call_key': r'$call',
      'activity_room_id': ?activityRoomId,
    },
    senderId: client.userID!,
    eventId: id ?? (activityRoomId == null ? r'$plain' : r'$tagged'),
    originServerTs: DateTime(2026, 12, 3),
    room: room,
  );

  test('a card tagged with an activity is hidden in the DM and never the '
      'chat list line; an ordinary card still shows', () {
    final dm = Room(id: '!dm:x', client: client, membership: Membership.join);
    final tagged = card(dm, activityRoomId: '!session:x');
    final plain = card(dm);

    expect(tagged.isVisibleLastEvent, isFalse);
    expect(plain.isVisibleLastEvent, isTrue);
    expect([tagged, plain].filterByVisibleInGui().map((e) => e.eventId), [
      r'$plain',
    ]);
  });

  test('a tagged MISSED card still shows, as any missed call does, since it '
      'notifies the person it missed', () {
    final dm = Room(id: '!dm:x', client: client, membership: Membership.join);
    final missed = card(
      dm,
      activityRoomId: '!session:x',
      answered: false,
      id: r'$missed',
    );
    expect(missed.isVisibleLastEvent, isTrue);
    expect([missed].filterByVisibleInGui().map((e) => e.eventId), [r'$missed']);
  });

  group('a call card in its activity session', () {
    const partner = '@partner:x';
    late Room session;
    late Room dm;

    setUp(() {
      dm = Room(id: '!dmcall:x', client: client, membership: Membership.join);
      client.rooms.add(dm);
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          partner: [dm.id],
        },
      );
      session = Room(
        id: '!session:x',
        client: client,
        membership: Membership.join,
      );
      var n = 0;
      void state(String type, String key, Map<String, dynamic> content) =>
          session.setState(
            Event(
              type: type,
              stateKey: key,
              content: content,
              senderId: client.userID!,
              eventId: '\$s${n++}',
              originServerTs: DateTime(2026, 12, 3),
              room: session,
            ),
          );
      state(PangeaEventTypes.activityRole, '', {
        'roles': {
          'a': ActivityRoleModel(id: 'a', userId: client.userID!).toJson(),
          'b': ActivityRoleModel(id: 'b', userId: partner).toJson(),
        },
      });
      state(EventTypes.RoomMember, client.userID!, {'membership': 'join'});
      state(EventTypes.RoomMember, partner, {'membership': 'join'});
    });
    tearDown(() => client.rooms.remove(dm));

    Event copy(String sender) => Event(
      type: EventTypes.Message,
      content: {
        'msgtype': MessageTypes.Audio,
        'body': 'Call recording',
        ActivityCallCopy.marker: {
          'call_key': r'$call',
          'segments': const [],
          'outcome': 'transcript',
        },
      },
      senderId: sender,
      eventId: '\$copy$sender',
      originServerTs: DateTime(2026, 12, 3),
      room: session,
    );

    test('it shows there (no activity tag, answered: never hidden, never a '
        'missed call), while the DM card stays hidden', () {
      final sessionCard = card(session, id: r'$sessioncard');
      expect(sessionCard.isVisibleLastEvent, isTrue);
      expect(CallRecord.isMissed(sessionCard.content), isFalse);
      expect(card(dm, activityRoomId: session.id).isVisibleLastEvent, isFalse);
    });

    test('a copy is drawn as the card only when the card exists, and the '
        'card opens in the DM only for someone who was on the call', () {
      final mine = copy(client.userID!);
      final theirs = copy(partner);
      final sessionCard = card(session, id: r'$sessioncard');

      // No card: the copies show as before.
      expect(copyShownAsCard(mine, [mine, theirs]), isFalse);
      // The card: both copies are drawn as it, for a learner on the call,
      // and it opens in their DM.
      final all = [mine, theirs, sessionCard];
      expect(copyShownAsCard(mine, all), isTrue);
      expect(copyShownAsCard(theirs, all), isTrue);
      expect(sessionCallDm(session, r'$call', all)?.id, dm.id);
      // Someone not on the call (no copy of their own): the card opens the
      // call from the copies instead, so the copies are drawn as it too.
      expect(sessionCallDm(session, r'$call', [theirs, sessionCard]), isNull);
      expect(copyShownAsCard(theirs, [theirs, sessionCard]), isTrue);
    });

    Event friendCopy(String sender, int startedAt, List<Map> segments) => Event(
      type: EventTypes.Message,
      content: {
        'msgtype': MessageTypes.Audio,
        'body': 'Call recording',
        'url': 'mxc://x/$sender',
        'info': {'duration': 20000},
        ActivityCallCopy.marker: {
          'call_key': r'$call',
          'started_at_ms': startedAt,
          'segments': segments,
          'outcome': 'transcript',
        },
      },
      senderId: sender,
      eventId: '\$friend$sender',
      originServerTs: DateTime(2026, 12, 3),
      room: session,
    );

    test('for someone not on a friend call, the card opens both speakers\' '
        'turns in time order, each in its own recording', () {
      final call = SessionCall.of(session, r'$call', [
        friendCopy(client.userID!, 1000, [
          {'text': 'Hola', 'at_ms': 0},
          {'text': 'Un cafe', 'at_ms': 4000},
        ]),
        // The partner's device started its clock half a second later.
        friendCopy(partner, 1500, [
          {'text': 'Buenos dias', 'at_ms': 1000},
        ]),
      ]);
      expect(
        [for (final t in call.turns) t.text],
        ['Hola', 'Buenos dias', 'Un cafe'],
      );
      expect(
        [for (final t in call.turns) t.senderId],
        [client.userID, partner, client.userID],
      );
      expect(
        [for (final t in call.turns) t.at.inMilliseconds],
        [0, 1500, 4000],
      );
      expect(call.recordings, hasLength(2));
      expect([for (final t in call.turns) t.audioStartMs], [0, 1000, 4000]);
      expect(call.recordingOf[1]!.copy.senderId, partner);
    });

    // A teacher is not in the learners' DM: the call's merged recording,
    // copied to the session, is its full-call player; each learner's own
    // recording stays, and the turns stay with them.
    test('the merged copy is the full-call recording, listed first; the turns '
        'stay with each learner\'s own', () {
      final merged = Event(
        type: EventTypes.Message,
        content: {
          'msgtype': MessageTypes.Audio,
          'body': 'Full call recording',
          'url': 'mxc://x/merged',
          'info': {'mimetype': 'audio/ogg', 'size': 300, 'duration': 21000},
          ActivityCallCopy.marker: {
            'call_key': r'$call',
            'kind': ActivityCallCopy.mergedKind,
            'dm_merged_event_id': r'$m',
            'started_at_ms': 1000,
          },
        },
        senderId: partner,
        eventId: r'$mergedcopy',
        originServerTs: DateTime(2026, 12, 3),
        room: session,
      );
      final call = SessionCall.of(session, r'$call', [
        friendCopy(client.userID!, 1000, [
          {'text': 'Hola', 'at_ms': 0},
        ]),
        merged,
        friendCopy(partner, 1500, [
          {'text': 'Buenos dias', 'at_ms': 1000},
        ]),
      ]);
      expect(call.recordings, hasLength(3));
      expect(call.recordings.first.full, isTrue);
      expect(call.recordings.first.copy.eventId, r'$mergedcopy');
      expect([for (final t in call.turns) t.text], ['Hola', 'Buenos dias']);
      expect(
        [for (final r in call.recordingOf) r!.copy.eventId],
        ['\$friend${client.userID}', '\$friend$partner'],
      );
    });
  });

  group('a bot call card in its activity session', () {
    late Room session;

    setUp(() {
      session = Room(
        id: '!botsession:x',
        client: client,
        membership: Membership.join,
      );
      var n = 0;
      void state(String type, String key, Map<String, dynamic> content) =>
          session.setState(
            Event(
              type: type,
              stateKey: key,
              content: content,
              senderId: client.userID!,
              eventId: '\$b${n++}',
              originServerTs: DateTime(2026, 12, 3),
              room: session,
            ),
          );
      state(PangeaEventTypes.activityRole, '', {
        'roles': {
          'a': ActivityRoleModel(id: 'a', userId: client.userID!).toJson(),
          'b': ActivityRoleModel(id: 'b', userId: '@bot:x').toJson(),
        },
      });
      state(EventTypes.RoomMember, client.userID!, {'membership': 'join'});
      state(EventTypes.RoomMember, '@bot:x', {'membership': 'join'});
    });

    test('its copy is drawn as the card, which opens the copy\'s lines in '
        'order for the learner and for anyone else', () {
      final copy = Event(
        type: EventTypes.Message,
        content: {
          'msgtype': MessageTypes.Audio,
          'body': 'Call recording',
          'url': 'mxc://x/rec',
          'info': {'duration': 9000},
          ActivityCallCopy.marker: {
            'call_key': 'rtc_1',
            'started_at_ms': 1,
            'segments': [
              {'text': 'Hola', 'at_ms': 500, 'speaker': '@bot:x'},
              {'text': 'Un cafe', 'at_ms': 3000, 'speaker': client.userID},
            ],
            'outcome': ActivityCallCopy.spokenInTurns,
          },
        },
        senderId: client.userID!,
        eventId: r'$botcopy',
        originServerTs: DateTime(2026, 12, 3),
        room: session,
      );
      final card = Event(
        type: PangeaEventTypes.call,
        content: {
          'msgtype': PangeaEventTypes.call,
          'body': 'Voice call (0:09)',
          'duration_ms': 9000,
          'video': false,
          'answered': true,
          'declined': false,
          'call_key': 'rtc_1',
        },
        senderId: client.userID!,
        eventId: r'$botcard',
        originServerTs: DateTime(2026, 12, 3),
        room: session,
      );
      final all = [copy, card];
      expect(copyShownAsCard(copy, all), isTrue);
      // No partner's direct chat: the card opens the call from its copy,
      // for the learner as for a teacher.
      expect(sessionCallDm(session, 'rtc_1', all), isNull);
      final call = SessionCall.of(session, 'rtc_1', all);
      expect([for (final t in call.turns) t.text], ['Hola', 'Un cafe']);
      expect(
        [for (final t in call.turns) t.senderId],
        ['@bot:x', client.userID],
      );
      expect([for (final t in call.turns) t.audioStartMs], [500, 3000]);
      expect(call.recordings, hasLength(1));
    });
  });
}
