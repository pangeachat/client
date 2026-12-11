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
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/protected_send_gate.dart';
import 'package:fluffychat/routes/chat/send_refused_dialog.dart';
import 'package:fluffychat/routes/chat/suspended_message_composer.dart';
import '../../pangea/get_test_client.dart';

/// A suspended student's message box (managed-accounts.instructions.md,
/// "Suspending an account"): the one paused line in place of the box, and in
/// a chat with a managing course's admin, a plain-text box that sends
/// through `course_management/suspended_message`.

/// Answers `suspended_message` with [status] and [body], and `/mine` with
/// [mine]; everything else goes to the SDK's fake server.
class _Server extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  final List<Map<String, Object?>> suspendedSends = [];
  int status = 200;

  /// When set, `suspended_message` answers only once it completes.
  Completer<void>? hold;
  Map<String, Object?> body = {'event_id': r'$sent'};
  Map<String, Object?> mine = {};
  final List<String> normalSends = [];

  http.StreamedResponse _json(int status, Object body) => http.StreamedResponse(
    Stream.value(utf8.encode(jsonEncode(body))),
    status,
    headers: {'content-type': 'application/json'},
  );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/course_management/suspended_message')) {
      final sent = await request.finalize().bytesToString();
      suspendedSends.add(jsonDecode(sent) as Map<String, Object?>);
      await hold?.future;
      return _json(status, body);
    }
    if (request.url.path.contains('/send/m.room.message/')) {
      normalSends.add(Uri.decodeComponent(request.url.path));
    }
    if (request.url.path.endsWith('/course_management/mine')) {
      return _json(200, mine);
    }
    return _matrix.send(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    databaseFactory = databaseFactoryFfi;
    final tempDir = await Directory.systemTemp.createTemp('suspended');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
  });

  const course = '!course:fakeServer.notExisting';
  const teacher = '@teacher:fakeServer.notExisting';
  const classmate = '@classmate:fakeServer.notExisting';

  late Client client;
  late _Server server;

  Event state(
    Room room,
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
  }) => Event(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: teacher,
    eventId: '\$$type$stateKey${room.id}',
    originServerTs: DateTime.now(),
    room: room,
  );

  /// An invite-only direct chat with [other], marked direct.
  Room dm(String id, String other) {
    final room = Room(
      id: id,
      client: client,
      summary: RoomSummary.fromJson({
        'm.joined_member_count': 2,
        'm.invited_member_count': 0,
        'm.heroes': [other],
      }),
    );
    for (final userId in [client.userID!, other]) {
      room.setState(
        state(room, EventTypes.RoomMember, {
          'membership': 'join',
        }, stateKey: userId),
      );
    }
    room.setState(
      state(room, EventTypes.RoomJoinRules, {'join_rule': 'invite'}),
    );
    client.accountData['m.direct'] = BasicEvent(
      type: 'm.direct',
      content: {
        ...?client.accountData['m.direct']?.content,
        other: [id],
      },
    );
    client.rooms.add(room);
    return room;
  }

  /// The account suspended by [roomId] (null: by Pangea), as last read and
  /// as `/mine` answers again.
  void suspendedBy(String? roomId) {
    server.mine = {
      'courses': [
        {'room_id': course, 'admin': false, 'management': {}},
      ],
      'suspension': {'suspended': true, 'room_id': roomId},
    };
    ProtectedCourseStatusStore.instance.debugSet(
      client.userID!,
      ProtectedCourseStatus.fromJson(server.mine),
      client: client,
    );
  }

  setUp(() async {
    ProtectedCourseStatusStore.instance.clear();
    server = _Server();
    client = await getTestClient(httpClient: server);
    final space = Room(id: course, client: client);
    space.setState(state(space, EventTypes.RoomCreate, {'type': 'm.space'}));
    space.setState(state(space, EventTypes.RoomName, {'name': 'Spanish 1'}));
    space.setState(
      state(space, EventTypes.RoomPowerLevels, {
        'users': {teacher: 100},
      }),
    );
    space.setState(
      state(space, EventTypes.RoomMember, {
        'membership': 'join',
      }, stateKey: teacher),
    );
    client.rooms.add(space);
  });

  tearDown(() async {
    ProtectedCourseStatusStore.instance.clear();
    await client.dispose();
  });

  Future<L10n> pumpGate(WidgetTester tester, Room room) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ProtectedSendGate(
            room: room,
            padding: 8,
            child: const Text('full box'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(ProtectedSendGate)));
  }

  /// Taps send and lets the echo, the request and the answer land: the
  /// database and the HTTP stub run on real time.
  Future<void> sendAndWait(WidgetTester tester) async {
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_outlined));
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
  }

  testWidgets('a chat with a classmate shows the paused line, naming the '
      'course, in place of the box', (tester) async {
    final room = dm('!c:fakeServer.notExisting', classmate);
    suspendedBy(course);
    final l10n = await pumpGate(tester, room);
    expect(find.text('full box'), findsNothing);
    expect(find.byType(SuspendedMessageComposer), findsNothing);
    expect(find.text(l10n.accountPausedByCourse('Spanish 1')), findsOneWidget);
  });

  testWidgets('not suspended: the full box', (tester) async {
    final room = dm('!c:fakeServer.notExisting', classmate);
    await pumpGate(tester, room);
    expect(find.text('full box'), findsOneWidget);
  });

  testWidgets('a chat with the course admin keeps a text box that sends '
      'through suspended_message with the echo\'s id', (tester) async {
    final room = dm('!t:fakeServer.notExisting', teacher);
    suspendedBy(course);
    final l10n = await pumpGate(tester, room);
    expect(find.byType(SuspendedMessageComposer), findsOneWidget);
    expect(find.text(l10n.accountPausedByCourse('Spanish 1')), findsOneWidget);
    // Text only: no attachment, voice or sticker controls.
    expect(find.byIcon(Icons.add_outlined), findsNothing);
    expect(find.byIcon(Icons.mic_none_outlined), findsNothing);

    await tester.enterText(find.byType(TextField), 'May I come back?');
    await sendAndWait(tester);

    final sent = server.suspendedSends.single;
    expect(sent['room_id'], room.id);
    expect(sent['body'], 'May I come back?');
    final echo = await tester.runAsync(
      () => client.database.getEventById(sent['txn_id'] as String, room),
    );
    expect(echo?.body, 'May I come back?');
  });

  testWidgets('a refused chat gives the text back and says the line', (
    tester,
  ) async {
    final room = dm('!t:fakeServer.notExisting', teacher);
    suspendedBy(null);
    server
      ..status = 403
      ..body = {'errcode': 'ORG.PANGEA.SUSPENDED_MESSAGE_NOT_ALLOWED'};
    final l10n = await pumpGate(tester, room);
    await tester.enterText(find.byType(TextField), 'hello');
    await sendAndWait(tester);

    expect(server.suspendedSends, hasLength(1));
    expect(find.byType(SendRefusedDialog), findsOneWidget);
    // Once in the box, once in the dialog.
    expect(find.text(l10n.accountPausedByPangea), findsNWidgets(2));
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'hello',
    );
    final echo = await tester.runAsync(
      () => client.database.getEventById(
        server.suspendedSends.single['txn_id'] as String,
        room,
      ),
    );
    expect(echo, isNull);
  });

  testWidgets('throttled: a short retry note, the text given back', (
    tester,
  ) async {
    final room = dm('!t:fakeServer.notExisting', teacher);
    suspendedBy(course);
    server
      ..status = 429
      ..body = {'errcode': 'M_LIMIT_EXCEEDED'};
    final l10n = await pumpGate(tester, room);
    await tester.enterText(find.byType(TextField), 'hello');
    await sendAndWait(tester);
    expect(find.text(l10n.accountPausedSendRetry), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller?.text,
      'hello',
    );
  });

  testWidgets('no longer suspended: sends normally with the same id, and '
      'the full box comes back', (tester) async {
    final room = dm('!t:fakeServer.notExisting', teacher);
    suspendedBy(course);
    server
      ..status = 409
      ..body = {'errcode': 'ORG.PANGEA.NOT_SUSPENDED'};
    await pumpGate(tester, room);
    server.mine = {
      'suspension': {'suspended': false, 'room_id': null},
    };
    await tester.enterText(find.byType(TextField), 'hello');
    await sendAndWait(tester);
    final txnId = server.suspendedSends.single['txn_id'] as String;
    expect(server.normalSends.single, endsWith('/send/m.room.message/$txnId'));
    expect(find.text('full box'), findsOneWidget);
  });

  testWidgets('a refused send while a new message is typed keeps both texts', (
    tester,
  ) async {
    final room = dm('!t:fakeServer.notExisting', teacher);
    suspendedBy(course);
    server
      ..status = 403
      ..body = {'errcode': 'ORG.PANGEA.SUSPENDED_MESSAGE_NOT_ALLOWED'}
      ..hold = Completer<void>();
    await pumpGate(tester, room);
    await tester.enterText(find.byType(TextField), 'first');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_outlined));
    // Wait until the request is out, then start another message.
    for (var i = 0; i < 50 && server.suspendedSends.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    expect(server.suspendedSends, hasLength(1));
    await tester.enterText(find.byType(TextField), 'second');
    server.hold!.complete();
    for (var i = 0; i < 50; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final controller = tester
        .widget<TextField>(find.byType(TextField))
        .controller!;
    expect(controller.text, 'first\nsecond');
    expect(controller.selection.baseOffset, controller.text.length);
  });

  testWidgets('a send that fails after the box is gone keeps the message as '
      'a failed one', (tester) async {
    final room = dm('!t:fakeServer.notExisting', teacher);
    suspendedBy(course);
    server
      ..status = 503
      ..body = {'errcode': 'ORG.PANGEA.SUSPENDED_MESSAGE_UNAVAILABLE'}
      ..hold = Completer<void>();
    await pumpGate(tester, room);
    await tester.enterText(find.byType(TextField), 'keep me');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send_outlined));
    for (var i = 0; i < 50 && server.suspendedSends.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    // The chat closes while the request is out.
    await tester.pumpWidget(const SizedBox());
    server.hold!.complete();
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    final echo = await tester.runAsync(
      () => client.database.getEventById(
        server.suspendedSends.single['txn_id'] as String,
        room,
      ),
    );
    expect(echo?.body, 'keep me');
    expect(echo?.status, EventStatus.error);
  });
}
