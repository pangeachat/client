import 'dart:async';

import 'package:flutter/material.dart';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/quests/course_reload_requests.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/course_info_chip_widget.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objectives_view.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';
import '../quests/quest_outline_fixtures.dart';
import 'course_missions_fixtures.dart';

/// A course whose Can-Dos failed to load, as with the connection lost, offers
/// Try again, which loads them and has the map and the course's info chips read
/// the course again (#9828).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const spaceId = '!course:fakeServer.notExisting';
  late Client client;
  late QuestObjectivesLoader loader;

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = FakePangeaController(client: client);
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.error(Exception('no connection'));
    loader = QuestObjectivesLoader(client: client);
  });

  tearDown(() async {
    loader.dispose();
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    await client.dispose();
  });

  Future<void> pump(WidgetTester tester, Room? room) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: CourseObjectivesList(
            objectivesProvider: loader,
            room: room,
            questId: 'quest-1',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('a joined course loads on Try again, and asks the map to', (
    tester,
  ) async {
    final room = Room(id: spaceId, client: client, membership: Membership.join);
    client.rooms.add(room);
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putState(
      room,
      PangeaEventTypes.courseMissions,
      copyContent({
        'lo-1': ['a1'],
        'lo-2': ['b1'],
      }),
    );
    await loader.loadOutline('quest-1', courseRoomId: spaceId);
    expect(loader.questLoader.value, isA<AsyncError>());
    await pump(tester, room);

    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(twoCanDoOutline());
    final reloads = CourseReloadRequests.notifier.value;
    await tester.tap(find.text('Try again'));
    await tester.idle();

    expect(loader.questLoader.value, isA<AsyncLoaded<QuestOutline>>());
    expect(CourseReloadRequests.notifier.value, reloads + 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the low phone panel shows the failure and its retry, then '
      'loads', (tester) async {
    final room = Room(id: spaceId, client: client, membership: Membership.join);
    client.rooms.add(room);
    putState(room, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    giveCourseItsList(room, {'lo-1': [], 'lo-2': []});
    await loader.loadOutline('quest-1', courseRoomId: spaceId);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SizedBox(
            width: 360,
            height: 150,
            child: CourseCollapsedPeek(room: room, objectivesProvider: loader),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Try again').hitTestable(), findsOneWidget);

    final answer = Completer<void>();
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async {
      await answer.future;
      return Result.value(twoCanDoOutline());
    };
    await tester.tap(find.text('Try again'));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    answer.complete();
    await tester.idle();
    expect(loader.questLoader.value, isA<AsyncLoaded<QuestOutline>>());
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets("the course's language and level show after a retry", (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: CourseInfoChips('quest-1')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(CourseInfoChip), findsNothing);

    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(twoCanDoOutline());
    CourseReloadRequests.request();
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.language), findsOneWidget);
    expect(find.byIcon(Icons.school), findsOneWidget);
  });

  testWidgets('a preview offers no retry', (tester) async {
    await loader.loadOutline('quest-1');
    await pump(tester, null);

    expect(loader.questLoader.value, isA<AsyncError>());
    expect(find.text('Try again'), findsNothing);
  });
}
