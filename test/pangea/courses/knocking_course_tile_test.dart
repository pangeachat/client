// Flutter imports:
import 'package:flutter/material.dart';

// Package imports:
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

// Project imports:
import 'package:fluffychat/features/attention_badges/course_number_builder.dart';
import 'package:fluffychat/features/attention_badges/course_number_store.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/common/widgets/course_avatar.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/courses/add_course_tile.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';
import 'package:fluffychat/routes/courses/add_course_tile_list.dart';
import '../get_test_client.dart';

/// Coverage for #8246: mobile has no nav rail, so the courses list is where a
/// course admin learns that someone is knocking. The knock has to count in
/// the number on the list tiles too — admin-only, and only for tiles that
/// have a real course room behind them.
///
/// What is under test is the wiring — which tiles get a
/// [CourseNumberBuilder], and what the builder's answer does to the tile — so
/// the avatar's own number and the tile's announced label are the assertions.
class _StubCourseTileContent extends AddCourseTileContent {
  @override
  final Room? space;

  _StubCourseTileContent({this.space});

  @override
  String title(L10n l10n) => 'Elementary German I';

  @override
  int? get members => 12;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  const userId = '@test:fakeServer.notExisting';
  const knockerId = '@knocker:fakeServer.notExisting';

  setUpAll(() {
    // `Avatar` inside `CourseAvatar` resolves the bot name from the environment
    // at build time; initialize dotenv inline so no real `.env` is needed.
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');
  });

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  /// A course space with one user knocking on it. [ownPowerLevel] decides
  /// whether the viewer is the admin who can act on that knock.
  Room courseRoom({required int ownPowerLevel}) {
    final room = Room(
      id: '!course:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    // The course's number is counted for the account's courses: the spaces
    // among its rooms.
    room.setState(
      StrippedStateEvent(
        type: EventTypes.RoomCreate,
        content: {'type': RoomCreationTypes.mSpace},
        stateKey: '',
        senderId: userId,
      ),
    );
    client.rooms.add(room);
    room.setState(
      Event(
        type: EventTypes.RoomPowerLevels,
        content: {
          ...RoomDefaults.defaultPowerLevelsContent(),
          'users': {userId: ownPowerLevel},
        },
        stateKey: '',
        senderId: userId,
        eventId: '\$powerLevels',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    room.setState(
      Event(
        type: EventTypes.RoomMember,
        content: {'membership': 'knock'},
        stateKey: knockerId,
        senderId: knockerId,
        eventId: '\$knock',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    return room;
  }

  Future<void> pumpList(
    WidgetTester tester,
    AddCourseTileContent content,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 360,
            child: AddCourseTileList(content: [content], onTap: (_) {}),
          ),
        ),
      ),
    );
    // L10n's delegate resolves from a deferred library, so the tile isn't in
    // the tree until localizations finish loading.
    await tester.pumpAndSettle();
  }

  /// A widget test's clock never lets the store's read of the device's
  /// storage finish, so its time limit is still pending when the test ends.
  /// With the tile gone the store has stopped listening; running the clock
  /// past the limit ends the read.
  Future<void> endStoreRead(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(CourseNumberStore.readTimeout);
  }

  int avatarNumber(WidgetTester tester) =>
      tester.widget<CourseAvatar>(find.byType(CourseAvatar)).number;

  testWidgets('a course admin sees the knock counted on the list tile', (
    tester,
  ) async {
    await pumpList(
      tester,
      _StubCourseTileContent(
        space: courseRoom(ownPowerLevel: SpaceConstants.powerLevelOfAdmin),
      ),
    );

    expect(avatarNumber(tester), 1);

    final context = tester.element(find.byType(AddCourseTile));
    final semantics = tester.widget<Semantics>(
      find
          .descendant(
            of: find.byType(AddCourseTile),
            matching: find.byType(Semantics),
          )
          .first,
    );
    expect(
      semantics.properties.label,
      contains(L10n.of(context).courseNumberLabel('1')),
      reason: 'the badge is a bare number; the tile has to say it out loud',
    );
    expect(
      find.ancestor(
        of: find.byType(CourseAvatar),
        matching: find.byType(ExcludeSemantics),
      ),
      findsWidgets,
      reason: 'the picture\'s own badge would say the number a second time',
    );
    await endStoreRead(tester);
  });

  testWidgets('a non-admin member never sees the knock counted', (
    tester,
  ) async {
    await pumpList(
      tester,
      _StubCourseTileContent(space: courseRoom(ownPowerLevel: 0)),
    );

    expect(avatarNumber(tester), 0);

    final context = tester.element(find.byType(AddCourseTile));
    expect(
      tester
          .widget<Semantics>(
            find
                .descendant(
                  of: find.byType(AddCourseTile),
                  matching: find.byType(Semantics),
                )
                .first,
          )
          .properties
          .label,
      isNot(contains(L10n.of(context).courseNumberLabel('1'))),
    );
    await endStoreRead(tester);
  });

  testWidgets('a tile with no room behind it never loads knocking members', (
    tester,
  ) async {
    await pumpList(tester, _StubCourseTileContent());

    expect(
      find.byType(CourseNumberBuilder),
      findsNothing,
      reason: 'public-course previews have no members to request',
    );
    expect(avatarNumber(tester), 0);
  });
}
