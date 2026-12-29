import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/join_codes/join_code_constants.dart';
import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat_details/course_header_actions.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import '../get_test_client.dart';

/// #8866 — the focus-on-map button is gated on the course having something
/// on the map to fit, but it must not blink out while the outline is merely
/// still loading: the context bar and the course card each warm their own
/// loader, so a loading-state gap showed as a flicker at every hand-off.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  Future<QuestObjectivesLoader> pump(
    WidgetTester tester, {
    Future<void> Function()? beforeFocus,
    int? powerLevel,
  }) async {
    final room = Room(
      id: '!course:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    if (powerLevel != null) {
      for (final (type, content) in [
        (
          EventTypes.RoomPowerLevels,
          {
            'users': {client.userID!: powerLevel},
          },
        ),
        (
          EventTypes.RoomJoinRules,
          {'join_rule': 'knock', JoinCodeConstants.accessCode: 'abc1234'},
        ),
      ]) {
        room.setState(
          Event(
            type: type,
            content: content,
            stateKey: '',
            senderId: client.userID!,
            eventId: '\$$type',
            originServerTs: DateTime.now(),
            room: room,
          ),
        );
      }
    }
    final loader = QuestObjectivesLoader(client: client);
    addTearDown(loader.dispose);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: CourseHeaderActions(
            room: room,
            objectivesProvider: loader,
            beforeFocus: beforeFocus,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return loader;
  }

  // Sharing hands out the course's code, so only its admins are offered it.
  testWidgets('share shows for an admin of the course and not for a member', (
    tester,
  ) async {
    await pump(tester, powerLevel: 100);
    expect(find.byTooltip('Share course'), findsOneWidget);

    await pump(tester, powerLevel: 0);
    expect(find.byTooltip('Share course'), findsNothing);
  });

  testWidgets('focus-on-map shows while the outline is loading', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byIcon(Icons.my_location), findsOneWidget);
  });

  testWidgets('focus-on-map hides once the outline settles with nothing '
      'to fit', (tester) async {
    final loader = await pump(tester);

    // No quest at all — the loader settles on a missing-quest error.
    await loader.loadOutline(null);
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.my_location), findsNothing);
  });

  // Focusing the map first gets the open course panel out of the map's way:
  // the camera moves only once the panel has finished collapsing.
  testWidgets('focus-on-map waits for the panel to collapse before the '
      'camera moves', (tester) async {
    final collapsed = Completer<void>();
    var collapses = 0;
    await pump(
      tester,
      beforeFocus: () {
        collapses++;
        return collapsed.future;
      },
    );
    final before = MapCameraFocusRequests.notifier.value;

    await tester.tap(find.byTooltip('Focus on map'));
    await tester.pump();
    expect(collapses, 1);
    expect(
      MapCameraFocusRequests.notifier.value,
      before,
      reason: 'the panel is still collapsing',
    );

    collapsed.complete();
    await tester.pump();
    expect(MapCameraFocusRequests.notifier.value, before + 1);
  });

  testWidgets('with no panel to collapse, focus-on-map moves the camera at '
      'once', (tester) async {
    await pump(tester);
    final before = MapCameraFocusRequests.notifier.value;
    await tester.tap(find.byTooltip('Focus on map'));
    await tester.pump();
    expect(MapCameraFocusRequests.notifier.value, before + 1);
  });
}
