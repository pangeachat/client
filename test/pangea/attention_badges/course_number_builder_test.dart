import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:badges/badges.dart' as b;
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics_access/analytics_request_extension.dart';
import 'package:fluffychat/features/attention_badges/course_number_badge.dart';
import 'package:fluffychat/features/attention_badges/course_number_builder.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import '../get_test_client.dart';

/// #10323 — a course's picture carries one number: what waits in that course.
/// Pings are counted in `unread_course_pings_test.dart`; here, the rest of
/// the sum and where it shows.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  const teacherId = '@teacher:fakeServer.notExisting';

  setUpAll(() async {
    // Who counts as a course admin leaves the bot out, by its name from the
    // environment; initialize dotenv inline so no real `.env` is needed. The
    // name is read through a GetStorage box, which needs path_provider.
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');
    final tempDir = await Directory.systemTemp.createTemp('course_number');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
  });

  setUp(() async {
    client = await getTestClient();
  });
  tearDown(() async {
    await client.dispose();
  });

  Event state(
    Room room,
    String type,
    Map<String, Object?> content, {
    String stateKey = '',
    String? senderId,
  }) => Event(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: senderId ?? client.userID!,
    eventId: '\$$type$stateKey${room.id}',
    originServerTs: DateTime.utc(2026),
    room: room,
  );

  /// A course with [teacherId] as an admin beside the viewer.
  Room course(
    String id, {
    Membership membership = Membership.join,
    int ownPowerLevel = 0,
    List<String> knocking = const [],
  }) {
    final room = Room(id: id, client: client, membership: membership);
    room.setState(
      state(room, EventTypes.RoomPowerLevels, {
        ...RoomDefaults.defaultPowerLevelsContent(),
        'users': {
          client.userID!: ownPowerLevel,
          teacherId: SpaceConstants.powerLevelOfAdmin,
        },
      }),
    );
    for (final userId in knocking) {
      room.setState(
        state(
          room,
          EventTypes.RoomMember,
          {'membership': 'knock'},
          stateKey: userId,
          senderId: userId,
        ),
      );
    }
    return room;
  }

  /// The viewer's analytics room, with [teacherId]'s request for [course] on
  /// its record.
  void analyticsRoomAskedFor(Room course, String id) {
    final room = Room(id: id, client: client, membership: Membership.join);
    room.setState(
      state(room, EventTypes.RoomCreate, {
        'type': PangeaRoomTypes.analytics,
        'creator': client.userID,
      }),
    );
    room.setState(
      state(room, PangeaEventTypes.courseShare, {
        'asked': [teacherId],
      }, stateKey: course.id),
    );
    client.rooms.add(room);
  }

  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: Center(child: child)),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Two courses reading their pings at once queue on the test database's
  /// lock, whose ten-second watchdog would outlive the test.
  Future<void> drainDatabaseWatchdog(WidgetTester tester) =>
      tester.pump(const Duration(seconds: 11));

  Widget numberOf(Room room) => CourseNumberBuilder(
    course: room,
    builder: (context, number) => Text('number $number'),
  );

  testWidgets('a course with nothing waiting has no number', (tester) async {
    await pump(tester, numberOf(course('!quiet:x')));

    expect(find.text('number 0'), findsOneWidget);
    await drainDatabaseWatchdog(tester);
  });

  testWidgets('an invitation to the course is 1', (tester) async {
    await pump(
      tester,
      numberOf(course('!invited:x', membership: Membership.invite)),
    );

    expect(find.text('number 1'), findsOneWidget);
    await drainDatabaseWatchdog(tester);
  });

  testWidgets('each person asking to join counts, for an admin only', (
    tester,
  ) async {
    const knocking = ['@a:x', '@b:x'];
    await pump(
      tester,
      Column(
        children: [
          numberOf(
            course(
              '!admin:x',
              ownPowerLevel: SpaceConstants.powerLevelOfAdmin,
              knocking: knocking,
            ),
          ),
          numberOf(course('!member:x', knocking: knocking)),
        ],
      ),
    );

    expect(find.text('number 2'), findsOneWidget);
    expect(find.text('number 0'), findsOneWidget);
    await drainDatabaseWatchdog(tester);
  });

  // The builder adds one per asking admin. Counted here without a widget:
  // mounting the watcher starts database reads that outlive a widget test.
  test(
    'a request for the learner\'s analytics counts once, for its course',
    () {
      final asked = course('!asked:x');
      final other = course('!other:x');
      analyticsRoomAskedFor(asked, '!analyticsEs:x');
      analyticsRoomAskedFor(asked, '!analyticsFr:x');

      expect(asked.analyticsRequests.keys.map((user) => user.id), [teacherId]);
      expect(asked.analyticsRequests.values.single, hasLength(2));
      expect(other.analyticsRequests, isEmpty);
    },
  );

  testWidgets('an icon for several courses carries their sum', (tester) async {
    await pump(
      tester,
      CourseNumberSumBuilder(
        courses: [
          course('!invited:x', membership: Membership.invite),
          course('!quiet:x'),
          course(
            '!admin:x',
            ownPowerLevel: SpaceConstants.powerLevelOfAdmin,
            knocking: const ['@a:x'],
          ),
        ],
        builder: (context, number) =>
            CourseNumberBadge(number: number, child: const SizedBox()),
      ),
    );

    expect(find.text('2'), findsOneWidget);
    await drainDatabaseWatchdog(tester);
  });

  testWidgets('no badge is drawn at zero', (tester) async {
    await pump(tester, const CourseNumberBadge(number: 0, child: SizedBox()));

    expect(tester.widget<b.Badge>(find.byType(b.Badge)).showBadge, isFalse);
    await drainDatabaseWatchdog(tester);
  });
}
