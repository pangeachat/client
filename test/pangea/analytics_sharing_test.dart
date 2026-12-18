import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_access/analytics_sharing_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_extension.dart';
import 'package:fluffychat/features/analytics_access/join_room_analytics_access_handler.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'analytics_sharing_rooms.dart';
import 'get_test_client.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const teacherA = '@teacherA:fakeServer.notExisting';
  const coTeacher = '@coteacher:fakeServer.notExisting';
  const teacherC = '@teacherC:fakeServer.notExisting';
  // Teaches none of the learner's courses: a teacher of a course they left.
  const formerTeacher = '@former:fakeServer.notExisting';
  // BOT_NAME below; the bot is never listed.
  const bot = 'pangeabot';
  const courseA = '!courseA:fakeServer.notExisting';
  const courseB = '!courseB:fakeServer.notExisting';
  const courseC = '!courseC:fakeServer.notExisting';
  const grantPath =
      '/_synapse/client/pangea/v1/grant_instructor_analytics_access';

  late Client client;
  late FakeMatrixApi api;
  late List<String> kicked;
  late List<Map<String, dynamic>> grants;

  setUpAll(() async {
    // The teacher sets skip the bot by name: BotName.byEnvironment reads
    // GetStorage (path_provider-backed) and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('analytics_sharing');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
  });

  setUp(() async {
    client = await getTestClient();
    api = FakeMatrixApi.currentApi!;
    kicked = [];
    grants = [];
    api.api['POST']!['/client/v3/rooms/!analytics%3AfakeServer.notExisting'
        '/kick'] = (body) {
      kicked.add((jsonDecode(body as String) as Map)['user_id'] as String);
      return {};
    };
    api.api['POST']![grantPath] = (body) {
      grants.add(jsonDecode(body as String) as Map<String, dynamic>);
      return {};
    };
    api.api['GET']!['/client/v3/profile/%40test%3AfakeServer.notExisting'] =
        (_) => {
          PangeaEventTypes.profileAnalytics: {
            'analytics': {
              'de': {'level': 1, 'analytics_room_id': analyticsRoomId},
            },
          },
        };
  });

  tearDown(() async {
    await client.dispose();
  });

  /// The server answers that the learner and [others] are in [roomId].
  void serverMembers(String roomId, List<String> Function() others) {
    final path = '/client/v3/rooms/${Uri.encodeComponent(roomId)}/members';
    api.api['GET']![path.replaceFirst('%21', '!')] = (_) => {
      'chunk': [
        for (final id in [learnerId, ...others()])
          {
            'type': EventTypes.RoomMember,
            'state_key': id,
            'sender': id,
            'event_id': '\$member-$id',
            'room_id': roomId,
            'origin_server_ts': 1,
            'content': {'membership': 'join'},
          },
      ],
    };
  }

  /// Each listed course's teachers, by course.
  Future<Map<String, List<String>>> listedCourses() async => {
    for (final shared in (await client.analyticsSharing()).courses)
      shared.course.id: shared.teachers.map((u) => u.id).toList(),
  };

  test('groups who sees the analytics by course, then everyone else', () async {
    client.rooms = [
      course(client, courseA, [teacherA, coTeacher]),
      course(client, courseB, [coTeacher]),
      // Began to require sharing after the learner joined: its teacher was not
      // let into the analytics they already had ("Forward-only").
      course(client, courseC, [teacherC]),
      analyticsRoom(client, [teacherA, coTeacher, formerTeacher, bot]),
    ];

    expect(await listedCourses(), {
      courseA: [teacherA, coTeacher],
      courseB: [coTeacher],
    });
    expect((await client.analyticsSharing()).others.map((u) => u.id), [
      formerTeacher,
    ]);
  });

  // The popup on joining already says these teachers see the learner's
  // progress; their access follows the first analytics (#10143).
  group('a course the learner has no analytics for yet', () {
    test('is listed from the join, with the teachers who are in it', () async {
      client.rooms = [
        course(client, courseA, [teacherA, coTeacher, bot], gone: [coTeacher]),
      ];

      expect(await listedCourses(), {
        courseA: [teacherA],
      });
      expect((await client.analyticsSharing()).others, isEmpty);
    });

    test('is listed beside analytics in another language', () async {
      client.rooms = [
        course(client, courseA, [teacherA, coTeacher]),
        analyticsRoom(client, [coTeacher, formerTeacher], lang: 'fr'),
      ];

      expect(await listedCourses(), {
        courseA: [teacherA, coTeacher],
      });
      expect((await client.analyticsSharing()).others.map((u) => u.id), [
        formerTeacher,
      ]);
    });

    test('has its members downloaded once', () async {
      var downloads = 0;
      serverMembers(courseA, () {
        downloads++;
        return [teacherA, coTeacher];
      });
      final room = course(client, courseA, [teacherA, coTeacher]);
      // Sync brought only some of its members.
      room.states[EventTypes.RoomMember]!.remove(coTeacher);
      client.rooms = [room];

      for (var read = 0; read < 3; read++) {
        expect(await listedCourses(), {
          courseA: [teacherA, coTeacher],
        });
      }
      expect(downloads, 1);
    });

    test('is not listed when it does not require sharing', () async {
      client.rooms = [
        course(client, courseA, [teacherA], requireAnalyticsAccess: false),
      ];

      expect(await listedCourses(), isEmpty);
    });

    test('is not listed to one of its own teachers', () async {
      client.rooms = [
        course(client, courseA, [coTeacher], ownLevel: 100),
      ];

      expect(await listedCourses(), isEmpty);
    });

    test('is not listed once every teacher has left', () async {
      client.rooms = [
        course(client, courseA, [teacherA], gone: [teacherA]),
      ];

      expect(await listedCourses(), isEmpty);
    });
  });

  // The server lets the teachers in after the request, and sync shows them
  // later still; the popup has already said they see the progress (#10143).
  group('a course whose teachers are being let into the analytics', () {
    late Future<void> granting;

    setUp(() {
      client.rooms = [
        course(client, courseA, [teacherA]),
        // Began to require sharing after the learner joined.
        course(client, courseB, [coTeacher]),
        analyticsRoom(client, []),
      ];
    });

    test('is listed from the join, and the others are not', () async {
      granting = client.grantInstructorsAnalyticsAccess(courseA);

      expect(await listedCourses(), {
        courseA: [teacherA],
      });
      await granting;
      expect(grants.single['mx_course_id'], courseA);
      expect(await listedCourses(), {
        courseA: [teacherA],
      });
    });

    test('stays listed when the server fails to let them in', () async {
      api.api['POST']!.remove(grantPath);

      await client.grantInstructorsAnalyticsAccess(courseA);

      expect(grants, isEmpty);
      expect(await listedCourses(), {
        courseA: [teacherA],
      });
    });

    test('does not list a teacher it gains after that', () async {
      final joined = course(client, courseA, [teacherA]);
      client.rooms = [joined, analyticsRoom(client, [])];
      await client.grantInstructorsAnalyticsAccess(courseA);

      joined.setState(
        stateEvent(joined, EventTypes.RoomPowerLevels, {
          'users': {learnerId: 0, teacherA: 100, coTeacher: 100},
        }),
      );
      joinAll(joined, [teacherA, coTeacher]);

      expect(await listedCourses(), {
        courseA: [teacherA],
      });
    });

    test(
      'is listed once the first analytics in its language are made',
      () async {
        client.rooms = [
          course(client, courseA, [teacherA]),
          analyticsRoom(client, []),
        ];

        await client.grantAnalyticsAccessByAnalyticsRoom(analyticsRoomId, 'de');

        expect(await listedCourses(), {
          courseA: [teacherA],
        });
      },
    );

    test('is the only one listed when those are made, not a course in another '
        'language', () async {
      client.rooms = [
        course(client, courseA, [teacherA]),
        // Began to require sharing after the learner joined.
        course(client, courseB, [coTeacher], lang: 'fr'),
        analyticsRoom(client, [], lang: 'fr'),
      ];

      await client.grantAnalyticsAccessByAnalyticsRoom('!german:x', 'de');

      expect(await listedCourses(), {
        courseA: [teacherA],
      });
    });

    test('is forgotten for the next account signed in', () async {
      const nextLearner = '@next:fakeServer.notExisting';
      final joined = client.getRoomById(courseA)!;
      await client.grantInstructorsAnalyticsAccess(courseA);
      expect(client.teachersLetIn(joined), {teacherA});

      await client.logout();
      api.api['POST']!['/client/v3/login'] = (_) => {
        'user_id': nextLearner,
        'access_token': 'next',
        'device_id': 'NEXT',
      };
      await client.checkHomeserver(Uri.parse('https://fakeserver.notexisting'));
      await client.login(LoginType.mLoginToken, token: 'next');
      expect(client.userID, nextLearner);

      expect(client.teachersLetIn(joined), isEmpty);
    });
  });

  test('removing someone takes them out of the analytics room', () async {
    client.rooms = [
      analyticsRoom(client, [formerTeacher]),
    ];

    await client.removeAnalyticsViewer(formerTeacher);

    expect(kicked, [formerTeacher]);
  });

  test('someone removed is off the list before sync says so', () async {
    serverMembers(analyticsRoomId, () => [if (kicked.isEmpty) formerTeacher]);
    final room = analyticsRoom(client, [formerTeacher]);
    room.states[EventTypes.RoomMember]!.remove(formerTeacher);
    client.rooms = [room];
    expect((await client.analyticsSharing()).others, hasLength(1));

    await client.removeAnalyticsViewer(formerTeacher);

    expect((await client.analyticsSharing()).others, isEmpty);
  });

  // Leaving stops the sharing (course-analytics-access.instructions.md).
  test(
    'leaving removes the course\'s teachers, but not the bot or one who still '
    'teaches another of the learner\'s courses',
    () async {
      final leaving = course(client, courseA, [teacherA, coTeacher, bot]);
      client.rooms = [
        leaving,
        course(client, courseB, [coTeacher]),
        analyticsRoom(client, [teacherA, coTeacher, bot]),
      ];

      await client.removeCourseTeachersFromAnalytics(leaving);

      expect(kicked, [teacherA]);
    },
  );

  testWidgets(
    'a join that outran sync grants and tells once the course lands',
    (tester) async {
      client.rooms = [];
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

      JoinRoomAnalyticsAccessHandler.handleOnceSynced(
        client,
        courseA,
        navigatorContext: () => context,
      );
      await tester.pump();
      expect(grants, isEmpty);

      client.rooms = [
        course(client, courseA, [teacherA]),
      ];
      client.onSync.add(SyncUpdate(nextBatch: 'landed'));
      for (var i = 0; i < 5 && grants.isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)),
        );
        await tester.pump();
      }

      expect(grants.single['mx_course_id'], courseA);
      expect(
        find.textContaining('can now see your learning progress'),
        findsOneWidget,
      );
      // Let the snackbar's timer run out, so it does not outlive the test.
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
    },
  );
}
