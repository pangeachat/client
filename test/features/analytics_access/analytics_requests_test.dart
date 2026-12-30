import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/app_config.dart';
import 'package:fluffychat/features/attention_badges/course_ping_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/analytics/analytics_page_constants.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_catch_up.dart';
import 'package:fluffychat/utils/client_manager.dart';
import '../../pangea/get_test_client.dart';

/// Answers the chat server's analytics endpoints and removals itself, as
/// [answer] says, and records them; everything else is [FakeMatrixApi]'s.
class _Server extends http.BaseClient {
  final _matrix = FakeMatrixApi();

  /// `<endpoint> <body>` of each call, in order.
  final List<String> calls = [];
  http.Response Function(String endpoint) answer = (_) =>
      http.Response('{"errors": []}', 200);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final endpoint = request.url.pathSegments.last;
    if (!request.url.path.startsWith('/_synapse/client/pangea/') &&
        endpoint != 'kick') {
      return _matrix.send(request);
    }
    final body = Map<String, Object?>.from(
      jsonDecode((request as http.Request).body) as Map,
    );
    calls.add('$endpoint ${body.values.join(' ')}');
    final response = endpoint == 'kick'
        ? http.Response('{}', 200)
        : answer(endpoint);
    return http.StreamedResponse(
      Stream.value(response.bodyBytes),
      response.statusCode,
      request: request,
    );
  }
}

/// A teacher asks for a student's analytics for one course (#491): on that
/// course's record in the student's analytics room, or with a knock that names
/// the course, which is all an older chat server has.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const student = '@test:fakeServer.notExisting';
  const teacher = '@teacher:fakeServer.notExisting';
  const other = '@other:fakeServer.notExisting';
  const courseA = '!a:fakeServer.notExisting';
  const courseB = '!b:fakeServer.notExisting';
  const analytics = '!analytics:fakeServer.notExisting';

  late _Server server;
  late Client client;
  var events = 0;

  setUpAll(() {
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');
    // The languages store wants a folder.
    final directory = Directory.systemTemp.createTempSync('requests');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
    // The dialog's picture stays loading, so no test reads the image files the
    // app keeps on disk: on Linux, as in CI, a finished read schedules their
    // cleanup, a timer that outlives the test.
    imageCache.putIfAbsent(
      CachedNetworkImageProvider(
        '${AppConfig.assetsBaseURL}/${AnalyticsPageConstants.dinoBotFileName}',
      ),
      () => OneFrameImageStreamCompleter(Completer<ImageInfo>().future),
    );
  });

  setUp(() async {
    server = _Server();
    client = await getTestClient(
      importantStateEvents: ClientManager.importantStateEvents,
      httpClient: server,
    );
    // Catch up draws the store's pings. Left to read them itself it reads
    // each course's messages, which nothing here is about.
    CoursePingStore.of(client).debugSetWaiting(const []);
  });

  tearDown(() => client.dispose());

  Map<String, Object?> state(
    String type,
    Map<String, Object?> content, {
    String key = '',
    String sender = student,
  }) => {
    'type': type,
    'state_key': key,
    'sender': sender,
    'event_id': '\$${events++}',
    'origin_server_ts': 1,
    'content': content,
  };

  Map<String, Object?> member(
    String user,
    String membership, {
    String? reason,
  }) => state(
    EventTypes.RoomMember,
    {'membership': membership, 'displayname': user, 'reason': ?reason},
    key: user,
    sender: user,
  );

  Map<String, Object?> record(String course, Map<String, Object?> content) =>
      state('pangea.course_share', content, key: course);

  /// Brings [timeline] to the room by sync, as the homeserver sends it.
  Future<void> sync(String room, List<Map<String, Object?>> timeline) {
    final members = client.getRoomById(room);
    return client.handleSync(
      SyncUpdate.fromJson({
        'next_batch': '${events++}',
        'rooms': {
          'join': {
            room: {
              if (members == null)
                'summary': {
                  'm.joined_member_count': timeline
                      .map((e) => e['content'] as Map)
                      .where((content) => content['membership'] == 'join')
                      .length,
                  'm.invited_member_count': 0,
                },
              'timeline': {'events': timeline},
            },
          },
        },
      }),
    );
  }

  Future<void> course(String id, {List<String> admins = const [teacher]}) =>
      sync(id, [
        state(EventTypes.RoomCreate, {'type': 'm.space'}, sender: teacher),
        state(EventTypes.RoomPowerLevels, {
          ...RoomDefaults.defaultPowerLevelsContent(),
          'users': {
            for (final admin in admins) admin: SpaceConstants.powerLevelOfAdmin,
          },
        }, sender: teacher),
        for (final user in [student, teacher, other]) member(user, 'join'),
      ]);

  Future<void> analyticsRoom(List<Map<String, Object?>> more) => sync(
    analytics,
    [
      state(EventTypes.RoomCreate, {'type': 'p.analytics', 'lang_code': 'es'}),
      member(student, 'join'),
      ...more,
    ],
  );

  /// Lets the app's reads of its database finish, then draws.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }
  }

  Future<L10n> openCourse(WidgetTester tester, String id) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 360,
              child: CourseCatchUp(
                key: ValueKey(id),
                room: client.getRoomById(id)!,
              ),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
    return L10n.of(tester.element(find.byType(CourseCatchUp)));
  }

  /// Opens the request on [id]'s page and answers it.
  Future<L10n> answerRequest(
    WidgetTester tester,
    String id, {
    required bool allow,
  }) async {
    final l10n = await openCourse(tester, id);
    await tester.tap(find.text(l10n.reviewRequest).first);
    await settle(tester);
    await tester.tap(find.text(allow ? l10n.allow : l10n.deny));
    await settle(tester);
    return l10n;
  }

  testWidgets('each teacher who asked for the course shows once', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await course(courseA, admins: [teacher, other]);
      await course(courseB, admins: [teacher, other]);
      await analyticsRoom([
        // One asked twice over, and one is in the room through another course.
        member(teacher, 'knock', reason: courseA),
        member(other, 'join'),
        record(courseA, {
          'asked': [teacher, other],
        }),
      ]);
    });

    var l10n = await openCourse(tester, courseA);
    expect(find.text(l10n.adminRequestedAccess), findsNWidgets(2));
    expect(find.text(teacher), findsOneWidget);
    expect(find.text(other), findsOneWidget);

    l10n = await openCourse(tester, courseB);
    expect(find.text(l10n.adminRequestedAccess), findsNothing);
  });

  testWidgets('a request shows as it arrives, even with a new room, and ends '
      'when who asked is no longer an admin', (tester) async {
    await tester.runAsync(() => course(courseA));
    final l10n = await openCourse(tester, courseA);
    await tester.runAsync(
      () => analyticsRoom([
        record(courseA, {
          'asked': [teacher],
        }),
      ]),
    );
    await settle(tester);
    expect(find.text(l10n.adminRequestedAccess), findsOneWidget);

    await tester.runAsync(
      () => sync(courseA, [
        state(EventTypes.RoomPowerLevels, {
          ...RoomDefaults.defaultPowerLevelsContent(),
          'users': <String, Object?>{},
        }, sender: teacher),
      ]),
    );
    await settle(tester);
    expect(find.text(l10n.adminRequestedAccess), findsNothing);
  });

  testWidgets(
    'a request sits under a ping and over a request to join, and Review is '
    'reached by keyboard',
    (tester) async {
      await tester.runAsync(() async {
        // The student is an admin too here, so a request to join shows as
        // well.
        await course(courseA, admins: [teacher, student]);
        await sync(courseA, [member('@asking:example.org', 'knock')]);
        await analyticsRoom([
          record(courseA, {
            'asked': [teacher],
          }),
        ]);
      });
      CoursePingStore.of(client).debugSetWaiting([
        CoursePing(
          courseId: courseA,
          activityId: 'activity-1',
          sessionRoomId: '!session:fakeServer.notExisting',
          senderId: other,
          eventId: '\$ping',
          sentAt: DateTime.utc(2026, 1, 2),
        ),
      ]);
      final l10n = await openCourse(tester, courseA);

      // The ping is the only row with a clock on it, so it leads.
      expect(
        tester.getTopLeft(find.text(l10n.join)).dy,
        lessThan(tester.getTopLeft(find.text(l10n.reviewRequest)).dy),
      );
      expect(
        tester.getTopLeft(find.text(l10n.reviewRequest)).dy,
        lessThan(tester.getTopLeft(find.text(l10n.approve)).dy),
      );

      // The rows are one Tab stop: Tab lands on Join, Down moves to Review.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settle(tester);
      expect(find.text(l10n.allow), findsOneWidget);
      expect(find.text(l10n.deny), findsOneWidget);
    },
  );

  testWidgets('Deny answers one course and leaves the other', (tester) async {
    await tester.runAsync(() async {
      await course(courseA);
      await course(courseB);
      await analyticsRoom([
        member(teacher, 'join'),
        for (final id in [courseA, courseB])
          record(id, {
            'asked': [teacher],
          }),
      ]);
    });

    var l10n = await answerRequest(tester, courseA, allow: false);
    expect(server.calls, ['deny_analytics_access $courseA $analytics']);

    // The chat server writes the answer; the open page follows.
    await tester.runAsync(() => sync(analytics, [record(courseA, {})]));
    await settle(tester);
    expect(find.text(l10n.adminRequestedAccess), findsNothing);
    l10n = await openCourse(tester, courseB);
    expect(find.text(l10n.adminRequestedAccess), findsOneWidget);
  });

  testWidgets('Deny on an older chat server ends the knock, and only that', (
    tester,
  ) async {
    server.answer = (_) =>
        http.Response('{"errcode": "M_UNRECOGNIZED", "error": ""}', 404);
    await tester.runAsync(() async {
      await course(courseA, admins: [teacher, other]);
      await analyticsRoom([
        member(teacher, 'knock', reason: courseA),
        member(other, 'join'),
        record(courseA, {
          'asked': [teacher, other],
        }),
      ]);
    });

    await answerRequest(tester, courseA, allow: false);
    expect(server.calls, [
      'deny_analytics_access $courseA $analytics',
      'kick $teacher',
    ]);
  });

  testWidgets('a Deny the chat server refuses is shown and ends nothing', (
    tester,
  ) async {
    server.answer = (_) =>
        http.Response('{"errcode": "M_NOT_FOUND", "error": ""}', 404);
    await tester.runAsync(() async {
      await course(courseA);
      await analyticsRoom([member(teacher, 'knock', reason: courseA)]);
    });

    final l10n = await answerRequest(tester, courseA, allow: false);
    expect(server.calls, ['deny_analytics_access $courseA $analytics']);
    expect(find.text(l10n.oopsSomethingWentWrong), findsOneWidget);
    expect(find.text(l10n.adminRequestedAccess), findsOneWidget);
  });

  testWidgets('Allow names one admin for the course, and an assistant too', (
    tester,
  ) async {
    const assistant = '@assistant:fakeServer.notExisting';
    await tester.runAsync(() async {
      await course(courseA, admins: [teacher, other]);
      await analyticsRoom([
        member(assistant, 'knock', reason: courseA),
        record(courseA, {
          'asked': [teacher, other],
        }),
      ]);
    });

    await answerRequest(tester, courseA, allow: true);
    expect(server.calls, [
      'grant_instructor_analytics_access $courseA $analytics $teacher',
      'grant_instructor_analytics_access $courseA $analytics $assistant',
    ]);
  });
}
