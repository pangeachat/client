import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_role_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_roles_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_analytics_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_summary_room_extension.dart';
import 'package:fluffychat/features/activity_sessions/session_xp_room_extension.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/activity_sessions/coursemate_avatar_stack_widget.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_board.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_board_button.dart';
import 'package:fluffychat/routes/chat/activity_sessions/session_xp_entry.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'activity_session_fixtures.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

const _me = testSessionUserId;
const _alice = '@alice:fakeServer.notExisting';
const _bob = '@bob:fakeServer.notExisting';
const _bot = '@bot:fakeServer.notExisting';

/// Short enough to wait out on the real clock: a widget test's fake clock
/// never finishes the board's reads and sends.
const _sendDelay = Duration(milliseconds: 300);

/// The goal band's XP slot at its shortest, one line of goal text.
const _slotHeight = 32.0;

/// The homeserver a session board talks to: it answers the read-back of
/// session XP events with [sent] (newest first) and the read of the learners'
/// messages with [messages], or either with [readStatus] when that is not 200, records each session XP the app sends (refusing the
/// first [refusals] of them, rate-limited when [retryAfterMs] is set), and
/// passes every other request to [FakeMatrixApi].
class _SessionHomeserver extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  List<Map<String, Object?>> sent = [];
  List<Map<String, Object?>> messages = [];
  int readStatus = 200;
  int refusals = 0;
  int? retryAfterMs;
  final List<Map<String, dynamic>> readFilters = [];

  /// While set, a read of the learners' messages waits for it.
  Completer<void>? holdMessages;

  /// Each session XP the app tried to send, in order.
  final List<int> xpSent = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final segments = request.url.pathSegments;
    if (request.method == 'GET' &&
        segments.contains(testSessionRoomId) &&
        segments.last == 'messages') {
      final rawFilter = request.url.queryParameters['filter'];
      // The chat's own timeline asks for history with no filter.
      if (rawFilter == null) return _answer(200, {'chunk': [], 'start': 't0'});
      final filter = jsonDecode(rawFilter) as Map<String, dynamic>;
      readFilters.add(filter);
      if (readStatus != 200) {
        return _answer(readStatus, {'errcode': 'M_UNKNOWN', 'error': 'down'});
      }
      final readsMessages = (filter['types'] as List).contains(
        EventTypes.Message,
      );
      if (readsMessages) await holdMessages?.future;
      return _answer(200, {
        'chunk': readsMessages ? messages : sent,
        'start': 't0',
      });
    }
    if (request.method == 'PUT' &&
        segments.contains(PangeaEventTypes.sessionXp)) {
      final body = jsonDecode((request as http.Request).body) as Map;
      xpSent.add(body['xp'] as int);
      if (refusals > 0) {
        refusals--;
        final limit = retryAfterMs;
        return limit == null
            ? _answer(500, {'errcode': 'M_UNKNOWN', 'error': 'down'})
            : _answer(429, {
                'errcode': 'M_LIMIT_EXCEEDED',
                'error': 'slow down',
                'retry_after_ms': limit,
              });
      }
      return _answer(200, {'event_id': '\$sent${xpSent.length}'});
    }
    return _matrix.send(request);
  }

  http.StreamedResponse _answer(int status, Map<String, Object?> body) =>
      http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(body))),
        status,
        headers: {'content-type': 'application/json'},
      );
}

Map<String, Object?> _xpEvent(String sender, Object xp, {int at = 1000}) => {
  'type': PangeaEventTypes.sessionXp,
  'content': {'xp': xp},
  'sender': sender,
  'event_id': '\$xp_${sender}_$at',
  'origin_server_ts': at,
  'room_id': testSessionRoomId,
};

/// [sender]'s text message [body], with its words as the app sends them.
Map<String, Object?> _message(String sender, String body, {int at = 1000}) => {
  'type': EventTypes.Message,
  'content': {
    'msgtype': MessageTypes.Text,
    'body': body,
    MessageConstants.tokensSent: PangeaMessageTokens(
      tokens: [
        for (final m in RegExp(r'\S+').allMatches(body))
          PangeaToken.fromJson({
            'text': {
              'content': m[0],
              'offset': m.start,
              'length': m[0]!.length,
            },
            'lemma': {'text': m[0], 'save_vocab': true, 'form': m[0]},
            'morph': {'pos': 'NOUN'},
          }),
      ],
      detections: [LanguageDetectionModel(langCode: 'es', confidence: 1)],
    ).toJson(),
  },
  'sender': sender,
  'event_id': '\$msg_${sender}_$at',
  'origin_server_ts': at,
  'room_id': testSessionRoomId,
};

/// A learner's saved totals: one word used for [xp] XP.
ActivitySummaryAnalyticsModel _saved(String userId, int xp) =>
    ActivitySummaryAnalyticsModel()..addConstructs(userId, [
      OneConstructUse(
        useType: ConstructUseTypeEnum.wa,
        lemma: 'hola',
        constructType: ConstructTypeEnum.vocab,
        metadata: ConstructUseMetaData(
          roomId: testSessionRoomId,
          timeStamp: DateTime.fromMillisecondsSinceEpoch(1000),
        ),
        category: 'INTJ',
        form: 'hola',
        xp: xp,
      ),
    ]);

/// #9930: the session board lists each learner's XP in this session, highest
/// first, from what each learner's app sends, and sends the viewer's own.
void main() {
  late Client client;
  late _SessionHomeserver homeserver;
  late L10n l10n;
  SessionXpBoard? board;

  void learn(String langCode) =>
      MatrixState.pangeaController = FakePangeaController(
        userL2: LanguageModel(langCode: langCode, displayName: langCode),
      );

  setUpAll(() async {
    // The faces read BotName.byEnvironment, which needs GetStorage
    // (path_provider-backed) and dotenv.
    TestWidgetsFlutterBinding.ensureInitialized();
    final tempDir = await Directory.systemTemp.createTemp('session_xp_board');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': _bot});
    l10n = await lookupL10n(const Locale('en'));
  });

  setUp(() async {
    // The fixture's activity is in Spanish.
    learn('es');
    homeserver = _SessionHomeserver();
    client = await getTestClient(httpClient: homeserver);
    MissionXpCache.instance.seed(xpByRoom: {testSessionRoomId: 30});
  });

  tearDown(() async {
    board?.dispose();
    board = null;
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  /// The viewer plays the Fan with one goal earned (30 credited + 50), Alice
  /// and Bob the other seats unless [othersPlay] is false; the bot holds a
  /// seat too. Each is a member, so names need no request to the server.
  Room session({
    bool othersPlay = true,
    Map<String, List<String>> awarded = const {},
    Map<String, DateTime> finished = const {},
  }) {
    final names = {
      _me: 'Me',
      if (othersPlay) _alice: 'Alice',
      if (othersPlay) _bob: 'Bob',
      _bot: 'Pangea Bot',
    };
    final room = activitySessionRoom(
      client,
      roles: {
        'r1': ActivityRoleModel(id: 'r1', userId: _me, role: 'Fan'),
        if (othersPlay)
          'r2': ActivityRoleModel(
            id: 'r2',
            userId: _alice,
            role: 'Visitor',
            finishedAt: finished[_alice],
          ),
        if (othersPlay)
          'r3': ActivityRoleModel(id: 'r3', userId: _bob, role: 'Visitor'),
        'r4': ActivityRoleModel(id: 'r4', userId: _bot, role: 'Visitor'),
      },
      awarded: {
        'r1': ['g1'],
        ...awarded,
      },
    );
    for (final MapEntry(key: userId, value: name) in names.entries) {
      room.setState(
        activitySessionStateEvent(
          room,
          type: EventTypes.RoomMember,
          stateKey: userId,
          senderId: userId,
          content: {'membership': 'join', 'displayname': name},
        ),
      );
    }
    client.rooms.add(room);
    return room;
  }

  void syncXp(Room room, String sender, Object xp, {required int at}) => client
      .onTimelineEvent
      .add(Event.fromJson(_xpEvent(sender, xp, at: at), room));

  group('the board', () {
    /// Starts a board on [room], with the timeline its chat would have open
    /// unless [openTimeline] is false.
    Future<SessionXpBoard> startBoard(
      Room room, {
      bool openTimeline = true,
    }) async {
      if (openTimeline) await room.getTimeline();
      final started = SessionXpBoard(room, sendDelay: _sendDelay);
      board = started;
      await started.start();
      return started;
    }

    /// Lets sync deliver, and, given a [wait], the board's send go out.
    Future<void> settle([Duration wait = Duration.zero]) =>
        Future<void>.delayed(wait);

    /// [board]'s entries once the messages its first look asked for are read,
    /// as a board on screen shows them a moment after it opens.
    Future<List<SessionXpEntry>> settled(SessionXpBoard board) async {
      board.entries;
      await settle(const Duration(milliseconds: 100));
      return board.entries;
    }

    int? xpOf(List<SessionXpEntry> entries, String userId) =>
        entries.firstWhere((entry) => entry.userId == userId).xp;

    test('lists each learner highest first and the bot never', () async {
      homeserver.sent = [_xpEvent(_alice, 120), _xpEvent(_bot, 999)];
      final board = await startBoard(session());

      expect(await settled(board), const [
        SessionXpEntry(userId: _alice, xp: 120),
        SessionXpEntry(userId: _me, xp: 80),
        SessionXpEntry(userId: _bob, xp: 0),
      ]);
      expect(board.loadFailed, isFalse);
    });

    test('reads back only the learners\' session XP events, then only the '
        'messages of those filled in from them', () async {
      homeserver.sent = [_xpEvent(_alice, 120)];
      await settled(await startBoard(session()));

      expect(homeserver.readFilters.map((filter) => filter['types']), [
        [PangeaEventTypes.sessionXp],
        [EventTypes.Message],
      ]);
      expect((homeserver.readFilters.first['senders'] as List).toSet(), {
        _me,
        _alice,
        _bob,
      }, reason: 'the bot is no learner');
      expect(homeserver.readFilters.last['senders'], [
        _bob,
      ], reason: 'the viewer and Alice have figures of their own');
    });

    test('a board whose learners all have figures reads no messages', () async {
      homeserver.sent = [_xpEvent(_alice, 120), _xpEvent(_bob, 30)];
      await settled(await startBoard(session()));

      expect(homeserver.readFilters, hasLength(1));
    });

    test('a newer figure from sync replaces what was read back; an older or '
        'malformed one does not', () async {
      homeserver.sent = [_xpEvent(_alice, 120, at: 2000)];
      final room = session();
      final board = await startBoard(room);

      syncXp(room, _alice, 60, at: 1500);
      syncXp(room, _bob, 'lots', at: 2500);
      await settled(board);
      expect(
        board.entries.first,
        const SessionXpEntry(userId: _alice, xp: 120),
      );
      expect(board.entries.last, const SessionXpEntry(userId: _bob, xp: 0));

      syncXp(room, _bob, 200, at: 3000);
      await settle();
      expect(board.entries.first, const SessionXpEntry(userId: _bob, xp: 200));
    });

    test('sends the viewer\'s XP once it holds still, a burst as one, and '
        'never the same figure twice', () async {
      await startBoard(session());

      // Nothing was on the server for the viewer, so their 80 goes out.
      expect(homeserver.xpSent, isEmpty);
      await settle(_sendDelay * 3);
      expect(homeserver.xpSent, [80]);

      MissionXpCache.instance.seed(xpByRoom: {testSessionRoomId: 40});
      MissionXpCache.instance.seed(xpByRoom: {testSessionRoomId: 45});
      await settle(_sendDelay * 3);
      expect(homeserver.xpSent, [80, 95]);

      MissionXpCache.instance.seed(xpByRoom: {testSessionRoomId: 45});
      await settle(_sendDelay * 3);
      expect(homeserver.xpSent, [80, 95]);
    });

    test('a refused send is tried again, waiting longer each time, with no '
        'further change', () async {
      homeserver.refusals = 2;
      await startBoard(session());

      // Held 1 wait, refused; retried after 1 more, refused; then after 2.
      await settle(_sendDelay * 3);
      expect(homeserver.xpSent, [80, 80]);
      await settle(_sendDelay * 3);
      expect(homeserver.xpSent, [80, 80, 80]);
      await settle(_sendDelay * 4);
      expect(homeserver.xpSent, [80, 80, 80]);
    });

    test('a rate-limited send waits as long as the server asks', () async {
      homeserver
        ..refusals = 1
        ..retryAfterMs = (_sendDelay * 5).inMilliseconds;
      await startBoard(session());

      await settle(_sendDelay * 4);
      expect(homeserver.xpSent, [80]);
      await settle(_sendDelay * 4);
      expect(homeserver.xpSent, [80, 80]);
    });

    test(
      'XP that keeps changing still goes out after the longest hold',
      () async {
        await startBoard(session());

        // A change every two thirds of a hold, for twice the longest hold.
        for (var i = 1; i <= 12; i++) {
          MissionXpCache.instance.seed(xpByRoom: {testSessionRoomId: 30 + i});
          await settle(_sendDelay * 2 ~/ 3);
        }
        expect(homeserver.xpSent, isNotEmpty);
      },
    );

    test('sends nothing when the server already holds the viewer\'s '
        'figure', () async {
      homeserver.sent = [_xpEvent(_me, 80)];
      await startBoard(session());

      await settle(_sendDelay * 3);
      expect(homeserver.xpSent, isEmpty);
    });

    test('a session outside the language the viewer is learning sends no '
        'figure of theirs, and fills theirs in from the room', () async {
      learn('fr');
      final board = await startBoard(session());

      await settle(_sendDelay * 3);
      expect(homeserver.xpSent, isEmpty);
      // The viewer's one goal; they wrote nothing.
      expect(xpOf(await settled(board), _me), 50);
    });

    test('a learner whose app sent nothing is filled in from their messages '
        'and goals, counting messages that arrive later too', () async {
      homeserver.messages = [_message(_alice, 'me gusta la biología')];
      final room = session(
        awarded: {
          'r2': ['g4'],
        },
      );
      final board = await startBoard(room);

      final firstXp = room.messageXp(
        Event.fromJson(homeserver.messages.single, room),
        room.timeline!,
      )!;
      expect(firstXp, greaterThan(0));
      expect(xpOf(await settled(board), _alice), firstXp + 50);

      final later = _message(_alice, 'y la historia', at: 2000);
      client.onTimelineEvent.add(Event.fromJson(later, room));
      await settle();
      expect(
        board.entries.firstWhere((entry) => entry.userId == _alice).xp,
        firstXp +
            room.messageXp(Event.fromJson(later, room), room.timeline!)! +
            50,
      );
    });

    test('a learner who finished is filled in from the totals their app '
        'saved, unless they resumed after saving', () async {
      final room = session(
        finished: {_alice: DateTime.fromMillisecondsSinceEpoch(5000)},
      );
      void save(int at) => room.setState(
        activitySessionStateEvent(
          room,
          type: PangeaEventTypes.activitySummary,
          stateKey: ActivitySummaryStateKeys.learnerAnalytics(_alice),
          senderId: _alice,
          content: _saved(_alice, 30).toJson(),
          originServerTs: DateTime.fromMillisecondsSinceEpoch(at),
        ),
      );
      homeserver.messages = [_message(_alice, 'hola', at: 4000)];

      save(4000);
      final stale = await startBoard(room);
      final byMessages = room.messageXp(
        Event.fromJson(homeserver.messages.single, room),
        room.timeline!,
      );
      expect(
        xpOf(await settled(stale), _alice),
        byMessages,
        reason: 'saved before her latest finish',
      );

      save(6000);
      expect(
        stale.entries.firstWhere((entry) => entry.userId == _alice).xp,
        30,
      );
    });

    test('the viewer\'s message counts once the server has it: not as its '
        'local echo, and not when its send failed', () async {
      learn('fr');
      final room = session();
      final board = await startBoard(room);
      expect(xpOf(await settled(board), _me), 50);

      final json = _message(_me, 'los barcos salen temprano');
      final content = json['content'] as Map<String, Object?>;
      Event echo(String id, EventStatus status) => Event(
        type: EventTypes.Message,
        content: content,
        eventId: id,
        senderId: _me,
        originServerTs: DateTime.fromMillisecondsSinceEpoch(1000),
        room: room,
        status: status,
      );
      client.onTimelineEvent.add(echo('local-1', EventStatus.sending));
      client.onTimelineEvent.add(echo('local-2', EventStatus.error));
      expect(xpOf(await settled(board), _me), 50);

      final sent = Event.fromJson(json, room);
      client.onTimelineEvent.add(sent);
      client.onTimelineEvent.add(sent);
      expect(
        xpOf(await settled(board), _me),
        50 + room.messageXp(sent, room.timeline!)!,
      );
    });

    test('a message deleted while the board is open stops counting', () async {
      homeserver.messages = [_message(_alice, 'hola amigos')];
      final room = session();
      final board = await startBoard(room);
      expect(xpOf(await settled(board), _alice), greaterThan(0));

      client.onTimelineEvent.add(
        Event(
          type: EventTypes.Redaction,
          content: {},
          redacts: homeserver.messages.single['event_id'] as String,
          eventId: r'$redaction',
          senderId: _alice,
          originServerTs: DateTime.fromMillisecondsSinceEpoch(3000),
          room: room,
        ),
      );
      expect(xpOf(await settled(board), _alice), 0);
    });

    test('a board that starts before its chat opens the timeline fills in '
        'once it is open', () async {
      homeserver.messages = [_message(_alice, 'hola amigos')];
      final room = session();
      final board = await startBoard(room, openTimeline: false);
      expect(xpOf(await settled(board), _alice), isNull);

      await room.getTimeline();
      await settle(const Duration(milliseconds: 1200));
      expect(xpOf(board.entries, _alice), greaterThan(0));
    });

    test('learners seated while a message read is out are read together '
        'once it ends', () async {
      learn('fr');
      homeserver.messages = [
        _message(_alice, 'hola amigos'),
        _message(_bob, 'buenos dias amigos'),
      ];
      final hold = homeserver.holdMessages = Completer<void>();
      final room = session(othersPlay: false);
      final board = await startBoard(room);
      board.entries;
      await settle(const Duration(milliseconds: 50));
      expect(homeserver.readFilters.last['senders'], [_me]);

      final seats = activitySessionStateEvent(
        room,
        type: PangeaEventTypes.activityRole,
        content: ActivityRolesModel({
          'r1': ActivityRoleModel(id: 'r1', userId: _me, role: 'Fan'),
          'r2': ActivityRoleModel(id: 'r2', userId: _alice, role: 'Visitor'),
          'r3': ActivityRoleModel(id: 'r3', userId: _bob, role: 'Visitor'),
        }).toJson(),
        originServerTs: DateTime.utc(2026, 1, 2),
      );
      room.setState(seats);
      client.onRoomState.add((roomId: room.id, state: seats));
      await settle(const Duration(milliseconds: 50));
      expect(xpOf(board.entries, _alice), isNull);

      hold.complete();
      final entries = await settled(board);
      expect(xpOf(entries, _alice), greaterThan(0));
      expect(xpOf(entries, _bob), greaterThan(0));
      expect((homeserver.readFilters.last['senders'] as List).toSet(), {
        _alice,
        _bob,
      });
    });

    test('a figure a learner\'s app sent wins over one filled in', () async {
      homeserver
        ..sent = [_xpEvent(_bob, 7)]
        ..messages = [_message(_bob, 'muchas palabras aquí')];
      final board = await startBoard(session());

      expect(board.entries.firstWhere((entry) => entry.userId == _bob).xp, 7);
    });

    test('a failed read-back is reported on the board, and figures sent '
        'after it still arrive', () async {
      homeserver.readStatus = 500;
      final room = session();
      final board = await startBoard(room);

      expect(board.loadFailed, isTrue);
      syncXp(room, _alice, 70, at: 5000);
      await settle();
      expect(board.entries.first, const SessionXpEntry(userId: _me, xp: 80));
      expect(board.entries[1], const SessionXpEntry(userId: _alice, xp: 70));
    });
  });

  group('on the goal band', () {
    /// The band's XP slot with a started [room] board. The board reads on the
    /// real clock, and sends nothing while the test runs.
    Future<void> pumpBand(WidgetTester tester, Room room) async {
      final started = SessionXpBoard(room, sendDelay: const Duration(hours: 1));
      board = started;
      await tester.runAsync(started.start);
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: GoalHeaderConstants.xpSlot,
                height: _slotHeight,
                child: SessionXpBoardButton(
                  room: room,
                  board: started,
                  ringColor: Colors.purple,
                ),
              ),
            ),
          ),
        ),
      );
      // The strings load a frame later.
      await tester.pumpAndSettle();
    }

    Future<void> openBoard(WidgetTester tester) async {
      await tester.tap(find.byType(FocusRingTapTarget));
      await tester.pumpAndSettle();
    }

    double top(WidgetTester tester, String text) =>
        tester.getTopLeft(find.text(text)).dy;

    testWidgets('with no other learner, the total shows alone and opens '
        'nothing', (tester) async {
      await pumpBand(tester, session(othersPlay: false));

      expect(find.text(l10n.xpAmount(80)), findsOneWidget);
      expect(find.byType(CoursemateAvatarStack), findsNothing);
      expect(find.byType(FocusRingTapTarget), findsNothing);
    });

    testWidgets('the other learners\' faces open everyone\'s XP, highest '
        'first, kept current while open', (tester) async {
      homeserver.sent = [_xpEvent(_alice, 120)];
      final room = session();
      await pumpBand(tester, room);

      final faces = tester.widget<CoursemateAvatarStack>(
        find.byType(CoursemateAvatarStack),
      );
      expect(faces.coursemates.map((user) => user.id), [_alice, _bob]);
      // A screen reader names the button, then reads the total inside it.
      final button = tester.getSemantics(find.byType(FocusRingTapTarget));
      expect(button.label, startsWith(l10n.sessionXpBoardOpen));
      expect(button.label, contains(l10n.xpAmount(80)));

      await openBoard(tester);
      // The dash is read with its row: the learner's name, then this.
      final notShown = RegExp(RegExp.escape(l10n.sessionXpNotShown));
      expect(find.text(l10n.sessionXpBoardTitle), findsOneWidget);
      expect(top(tester, 'Alice'), lessThan(top(tester, l10n.you)));
      expect(top(tester, l10n.you), lessThan(top(tester, 'Bob')));
      expect(find.text(l10n.xpAmount(120)), findsOneWidget);
      expect(find.bySemanticsLabel(notShown), findsOneWidget);
      expect(find.text('Pangea Bot'), findsNothing);
      expect(find.text(l10n.sessionXpBoardLoadFailed), findsNothing);

      await tester.runAsync(() async {
        syncXp(room, _bob, 200, at: 3000);
        await Future<void>.delayed(Duration.zero);
      });
      await tester.pump();
      expect(top(tester, 'Bob'), lessThan(top(tester, 'Alice')));
      expect(find.text(l10n.xpAmount(200)), findsOneWidget);
      expect(find.bySemanticsLabel(notShown), findsNothing);
    });

    testWidgets('a tap anywhere in the slot opens the board, not only one on '
        'the faces and total, whose button alone wears the focus ring', (
      tester,
    ) async {
      learn('fr');
      await pumpBand(tester, session());

      final slot = tester.getRect(find.byType(SessionXpBoardButton));
      final button = tester.getRect(find.byType(FocusRingTapTarget));
      final faces = tester.getRect(find.byType(CoursemateAvatarStack));
      // With no total shown, the ring fits the faces and its padding.
      expect(button.width, faces.width + 8);
      expect(button.right, slot.right);
      // Left of the button, where the slot is otherwise empty.
      final leftOfButton = Offset(slot.left + 4, slot.center.dy);
      expect(button.contains(leftOfButton), isFalse);

      await tester.tapAt(leftOfButton);
      await tester.pumpAndSettle();
      expect(find.text(l10n.sessionXpBoardTitle), findsOneWidget);
    });

    testWidgets('a board that could not read everyone back says so', (
      tester,
    ) async {
      homeserver.readStatus = 500;
      await pumpBand(tester, session());

      await openBoard(tester);
      expect(find.text(l10n.sessionXpBoardLoadFailed), findsOneWidget);
    });
  });
}
