import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_access/course_settings_model.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'get_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const userId = '@test:fakeServer.notExisting';
  const courseRoomId = '!course:fakeServer.notExisting';
  const analyticsRoomId = '!analytics:fakeServer.notExisting';
  const grantPath =
      '/_synapse/client/pangea/v1/grant_instructor_analytics_access';

  late Client client;
  late FakeMatrixApi api;
  late List<Map<String, dynamic>> grants;

  setUp(() async {
    client = await getTestClient();
    api = FakeMatrixApi.currentApi!;
    grants = [];

    api.api['POST']![grantPath] = (body) {
      grants.add(jsonDecode(body as String) as Map<String, dynamic>);
      return {};
    };
  });

  tearDown(() async {
    await client.dispose();
  });

  Room courseRoom({bool requireAnalyticsAccess = true, int powerLevel = 0}) {
    final room = Room(
      id: courseRoomId,
      client: client,
      membership: Membership.join,
    );
    room.setState(
      Event(
        type: EventTypes.RoomPowerLevels,
        content: {
          'users': {userId: powerLevel},
        },
        senderId: userId,
        eventId: '\$powerLevels',
        originServerTs: DateTime.utc(2026, 1, 1),
        stateKey: '',
        room: room,
      ),
    );
    room.setState(
      Event(
        type: PangeaEventTypes.coursePlan,
        content: CoursePlanEvent(uuid: 'quest-1', l2: 'de').toJson(),
        senderId: userId,
        eventId: '\$coursePlan',
        originServerTs: DateTime.utc(2026, 1, 1),
        stateKey: '',
        room: room,
      ),
    );
    room.setState(
      Event(
        type: PangeaEventTypes.courseSettings,
        content: CourseSettingsModel(
          requireAnalyticsAccess: requireAnalyticsAccess,
        ).toJson(),
        senderId: userId,
        eventId: '\$courseSettings',
        originServerTs: DateTime.utc(2026, 1, 1),
        stateKey: '',
        room: room,
      ),
    );
    return room;
  }

  Room analyticsRoom(String id) {
    final room = Room(id: id, client: client, membership: Membership.join);
    room.setState(
      Event(
        type: EventTypes.RoomCreate,
        content: {'type': PangeaRoomTypes.analytics, ModelKey.langCode: 'de'},
        senderId: userId,
        eventId: '\$create-$id',
        originServerTs: DateTime.utc(2026, 1, 1),
        stateKey: '',
        room: room,
      ),
    );
    return room;
  }

  void profileWithAnalyticsRoom(String? roomId) {
    api.api['GET']!['/client/v3/profile/%40test%3AfakeServer.notExisting'] =
        (_) => {
          PangeaEventTypes.profileAnalytics: {
            'analytics': {
              'de': {
                'level': 1,
                ...roomId == null ? const {} : {'analytics_room_id': roomId},
              },
            },
          },
        };
  }

  List<String> createRoomCalls() => FakeMatrixApi.calledEndpoints.keys
      .where((path) => path.contains('/createRoom'))
      .toList();

  group('grantInstructorsAnalyticsAccess', () {
    Future<BuildContext> pumpScaffold(WidgetTester tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Builder(
              builder: (value) {
                context = value;
                return const SizedBox();
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      return context;
    }

    testWidgets('a teacher joining their own course shares nothing', (
      tester,
    ) async {
      final room = courseRoom(powerLevel: 100);
      client.rooms = [room];
      final context = await pumpScaffold(tester);
      final before = FakeMatrixApi.calledEndpoints.toString();

      final result = await JoinRoomAnalyticsAccessHandler(
        const JoinResponse(roomId: courseRoomId),
        room,
      ).handle(context);
      await tester.pumpAndSettle();

      expect(result, courseRoomId);
      expect(FakeMatrixApi.calledEndpoints.toString(), before);
      expect(grants, isEmpty);
      expect(find.byType(SnackBar), findsNothing);
    });

    // Told, not asked (course-analytics-access.instructions.md): no dialog,
    // the grant goes out, and a snackbar says so.
    testWidgets('a learner joining a course that requires sharing is granted '
        'without a question and told', (tester) async {
      profileWithAnalyticsRoom(analyticsRoomId);
      final room = courseRoom();
      client.rooms = [room];
      final context = await pumpScaffold(tester);

      final result = await JoinRoomAnalyticsAccessHandler(
        const JoinResponse(roomId: courseRoomId),
        room,
      ).handle(context);
      for (var i = 0; i < 5 && grants.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
      }

      expect(result, courseRoomId);
      expect(find.byType(Dialog), findsNothing);
      expect(grants.single['mx_analytics_room_id'], analyticsRoomId);
      expect(
        find.textContaining('can now see your learning progress'),
        findsOneWidget,
      );
      // Let the snackbar's timer run out, so it does not outlive the test.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    });

    group('a join the server reports as already joined', () {
      final powerLevelsPath =
          '/client/v3/rooms/${Uri.encodeComponent(courseRoomId)}/state/m.room.power_levels';

      Future<void> handleAlreadyJoined(WidgetTester tester) async {
        profileWithAnalyticsRoom(analyticsRoomId);
        // The local room still reads as a learner.
        final room = courseRoom();
        client.rooms = [room];
        final context = await pumpScaffold(tester);

        late String result;
        await tester.runAsync(() async {
          result = await JoinRoomAnalyticsAccessHandler(
            const JoinResponse(roomId: courseRoomId, alreadyJoined: true),
            room,
          ).handle(context);
          await Future<void>.delayed(const Duration(milliseconds: 400));
        });
        await tester.pump();
        expect(result, courseRoomId);
      }

      Future<void> expectTold(WidgetTester tester) async {
        expect(
          find.textContaining('can now see your learning progress'),
          findsOneWidget,
        );
        expect(grants.single['mx_course_id'], courseRoomId);
        // Let the snackbar's timer run out, so it does not outlive the test.
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();
      }

      // An invitation makes a teacher in two steps on the server, and the
      // join can reach the app before the power level does (#10359).
      testWidgets('shares nothing and shows no notice when the server holds '
          'the account as an admin', (tester) async {
        api.api['GET']![powerLevelsPath] = (_) => {
          'users': {userId: 100},
        };

        await handleAlreadyJoined(tester);
        await tester.pumpAndSettle();

        expect(find.byType(SnackBar), findsNothing);
        expect(grants, isEmpty);
      });

      // The server also answers this way for a student it joined itself from
      // an emailed invitation, who is newly sharing.
      testWidgets('grants and tells a learner the server joined', (
        tester,
      ) async {
        api.api['GET']![powerLevelsPath] = (_) => {
          'users': {userId: 0, '@teacher:fakeServer.notExisting': 100},
          'users_default': 0,
        };

        await handleAlreadyJoined(tester);

        await expectTold(tester);
      });

      testWidgets('goes by the local room when the server does not answer in '
          'time', (tester) async {
        final wait = JoinRoomAnalyticsAccessHandler.serverRoleWait;
        JoinRoomAnalyticsAccessHandler.serverRoleWait = const Duration(
          milliseconds: 50,
        );
        addTearDown(() => JoinRoomAnalyticsAccessHandler.serverRoleWait = wait);
        // The fake server answers at once whatever its handler returns, so
        // the stall is in the HTTP client.
        client.httpClient = _StallingClient(client.httpClient, 'power_levels');

        await handleAlreadyJoined(tester);

        await expectTold(tester);
      });

      testWidgets('goes by the local room when the server cannot be read', (
        tester,
      ) async {
        api.api['GET']![powerLevelsPath] = (_) => throw Exception('offline');

        await handleAlreadyJoined(tester);

        await expectTold(tester);
      });
    });

    test('course admin skips the analytics grant', () async {
      profileWithAnalyticsRoom(analyticsRoomId);
      final room = courseRoom(powerLevel: 100);
      client.rooms = [room];

      await client.grantInstructorsAnalyticsAccess(courseRoomId);
      await client.grantAnalyticsAccessByAnalyticsRoom(analyticsRoomId, 'de');

      expect(grants, isEmpty);
    });

    test(
      'grants using profile analytics_room_id without a local analytics room',
      () async {
        profileWithAnalyticsRoom(analyticsRoomId);
        client.rooms = [courseRoom()];

        await client.grantInstructorsAnalyticsAccess(courseRoomId);

        expect(grants, [
          {
            'mx_course_id': courseRoomId,
            'mx_analytics_room_id': analyticsRoomId,
          },
        ]);
        expect(createRoomCalls(), isEmpty);
      },
    );

    test(
      'falls back to the local canonical analytics room before the call',
      () async {
        profileWithAnalyticsRoom(null);
        client.rooms = [courseRoom(), analyticsRoom(analyticsRoomId)];

        await client.grantInstructorsAnalyticsAccess(courseRoomId);

        expect(grants.single['mx_analytics_room_id'], analyticsRoomId);
        expect(createRoomCalls(), isEmpty);
      },
    );

    test('prefers the local canonical room over the profile room id', () async {
      // CLIENT-EFF: a profile can carry a room id copied from another account
      // (#8531), and the server refuses a room the caller did not create. The
      // local room is checked to be this learner's own.
      profileWithAnalyticsRoom('!theirs:fakeServer.notExisting');
      client.rooms = [courseRoom(), analyticsRoom(analyticsRoomId)];

      await client.grantInstructorsAnalyticsAccess(courseRoomId);

      expect(grants.single['mx_analytics_room_id'], analyticsRoomId);
      expect(createRoomCalls(), isEmpty);
    });

    test(
      'does not grant or create a room when neither profile nor local has one',
      () async {
        profileWithAnalyticsRoom(null);
        client.rooms = [courseRoom()];

        await client.grantInstructorsAnalyticsAccess(courseRoomId);

        expect(grants, isEmpty);
        expect(createRoomCalls(), isEmpty);
      },
    );

    test(
      'does not grant on a course that does not require analytics access',
      () async {
        // CLIENT-EFF (#9270): every course join runs this, and on an optional
        // course the server refuses the grant with a 403. Access there is
        // asked for by an instructor and allowed by the student instead.
        profileWithAnalyticsRoom(analyticsRoomId);
        client.rooms = [
          courseRoom(requireAnalyticsAccess: false),
          analyticsRoom(analyticsRoomId),
        ];

        await client.grantInstructorsAnalyticsAccess(courseRoomId);

        expect(grants, isEmpty);
      },
    );
  });

  group('grantAnalyticsAccessByAnalyticsRoom', () {
    // The new-student sequence: the student joins a required course before
    // they have an analytics room (the join-time grant has nothing to grant
    // into), and their first practice creates the room, which fires this. The
    // course room's own `pangea.course_plan` carries the target language, so
    // the grant must not hinge on the course-plan read from the CMS, which
    // the test environment (like a failing or malformed read) cannot serve.
    test(
      'grants every required course whose own l2 matches the new room',
      () async {
        client.rooms = [courseRoom(), analyticsRoom(analyticsRoomId)];

        await client.grantAnalyticsAccessByAnalyticsRoom(analyticsRoomId, 'de');

        expect(grants, [
          {
            'mx_course_id': courseRoomId,
            'mx_analytics_room_id': analyticsRoomId,
          },
        ]);
      },
    );

    test('does not grant a required course in another language', () async {
      client.rooms = [courseRoom(), analyticsRoom(analyticsRoomId)];

      await client.grantAnalyticsAccessByAnalyticsRoom(analyticsRoomId, 'es');

      expect(grants, isEmpty);
    });

    test('does not grant a course that does not require access', () async {
      client.rooms = [
        courseRoom(requireAnalyticsAccess: false),
        analyticsRoom(analyticsRoomId),
      ];

      await client.grantAnalyticsAccessByAnalyticsRoom(analyticsRoomId, 'de');

      expect(grants, isEmpty);
    });

    test('logs when a required course language cannot be resolved', () async {
      final printed = <String>[];
      final original = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) printed.add(message);
      };
      addTearDown(() => debugPrint = original);

      final room = courseRoom();
      // A course plan event with no `l2`, and a course-plan read that does
      // not resolve: nothing says which language the course is in.
      room.setState(
        Event(
          type: PangeaEventTypes.coursePlan,
          content: CoursePlanEvent(uuid: 'quest-1').toJson(),
          senderId: userId,
          eventId: '\$coursePlanNoL2',
          originServerTs: DateTime.utc(2026, 1, 2),
          stateKey: '',
          room: room,
        ),
      );
      client.rooms = [room, analyticsRoom(analyticsRoomId)];

      await client.grantAnalyticsAccessByAnalyticsRoom(analyticsRoomId, 'de');

      expect(grants, isEmpty);
      expect(
        printed,
        contains(
          contains('Course language unresolved; analytics grant skipped'),
        ),
      );
    });
  });
}

/// Never answers a request whose path contains [stalledPath]; passes on the
/// rest.
class _StallingClient extends http.BaseClient {
  final http.Client _inner;
  final String stalledPath;

  _StallingClient(this._inner, this.stalledPath);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      request.url.path.contains(stalledPath)
      ? Completer<http.StreamedResponse>().future
      : _inner.send(request);
}
