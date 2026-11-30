import 'package:flutter/material.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/activities/activity_archive.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// #9075 — a saved session's row carries the learner's own numbers: the XP
/// the session paid them, which is the figure its end card shows (#9696), and
/// how many distinct vocabulary and grammar items they used, from the summary
/// saved with the session (activities.instructions.md, "The Learning
/// Objectives page").
void main() {
  late Client client;

  const roomId = '!session:fakeServer.notExisting';
  const ownUserId = '@test:fakeServer.notExisting';
  const otherUserId = '@alice:example.org';

  setUpAll(() {
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');
    // The summary is stored under the viewer's L1, read off the static
    // controller.
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() async {
    client = await getTestClient();
    // The XP credited to the session's room. The room holds no plan, so no
    // goal XP is added to it.
    MissionXpCache.instance.seed(xpByRoom: {roomId: 40});
  });
  tearDown(() async {
    MissionXpCache.instance.seed();
    await client.dispose();
  });

  Map<String, dynamic> construct(String lemma, String type) => {
    'lemma': lemma,
    'type': type,
    'cat': 'n',
    'times_used': 10,
  };

  /// A session room holding a generated summary: the learner used three vocab
  /// items and two grammar items, 50 uses in all, and a coursemate's own items
  /// are in the same event without counting toward the learner's row.
  Room makeRoom({bool withSummary = true}) {
    final room = Room(id: roomId, client: client);
    room.setState(
      Event(
        type: EventTypes.RoomName,
        content: {'name': 'Ordering coffee'},
        stateKey: '',
        senderId: otherUserId,
        eventId: '\$name',
        originServerTs: DateTime.utc(2026, 1, 1),
        room: room,
      ),
    );
    if (withSummary) {
      room.setState(
        Event(
          type: PangeaEventTypes.activitySummary,
          content: {
            'summary': {
              'summary': 'A short chat at the counter.',
              'participants': [
                {
                  'participant_id': ownUserId,
                  'feedback': 'Nicely done.',
                  'cefr_level': 'A2',
                  'superlatives': [],
                },
              ],
            },
            'analytics': {
              ownUserId: [
                construct('café', 'vocab'),
                construct('leche', 'vocab'),
                construct('azúcar', 'vocab'),
                construct('Number', 'morph'),
                construct('Tense', 'morph'),
              ],
              otherUserId: [construct('mesa', 'vocab')],
            },
          },
          stateKey: 'en',
          senderId: otherUserId,
          eventId: '\$summary',
          originServerTs: DateTime.utc(2026, 1, 1),
          room: room,
        ),
      );
    }
    return room;
  }

  Future<void> pump(
    WidgetTester tester,
    Room room, {
    bool selected = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: AnalyticsActivityItem(room: room, selected: selected),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a saved summary puts the learner\'s own stats on the row', (
    tester,
  ) async {
    await pump(tester, makeRoom());

    // The XP the session paid, not the summary's 50 word uses.
    expect(find.text('40 XP'), findsOneWidget);
    // The learner's three vocab and two grammar items — the coursemate's item
    // belongs to their row, not this one.
    expect(find.text('3'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('A2'), findsOneWidget);
  });

  testWidgets('the counts carry a spoken label the bare number cannot', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pump(tester, makeRoom());

    expect(find.bySemanticsLabel(RegExp('3 vocab items used')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('2 grammar items used')), findsWidgets);

    semantics.dispose();
  });

  testWidgets('the XP follows the session\'s XP as it lands', (tester) async {
    await pump(tester, makeRoom());
    expect(find.text('40 XP'), findsOneWidget);

    MissionXpCache.instance.seed(xpByRoom: {roomId: 70});
    // The cache notifies on a microtask, so the rebuild is a frame later.
    await tester.pumpAndSettle();

    expect(find.text('70 XP'), findsOneWidget);
  });

  testWidgets('a session with no summary shows no stats and no level', (
    tester,
  ) async {
    await pump(tester, makeRoom(withSummary: false));

    expect(find.text('Ordering coffee'), findsOneWidget);
    expect(find.textContaining('XP'), findsNothing);
    expect(find.text('A2'), findsNothing);
  });

  testWidgets('a session with per-learner cards reads the learner\'s own card '
      'and analytics slot', (tester) async {
    final room = makeRoom(withSummary: false);
    room.setState(
      Event(
        type: PangeaEventTypes.activitySummary,
        content: {
          'summary': {
            'summary': '',
            'participants': [
              {
                'participant_id': ownUserId,
                'feedback': 'Nicely done.',
                'cefr_level': 'B1',
                'superlatives': [],
              },
            ],
          },
        },
        stateKey: 'card:$ownUserId',
        senderId: '@bot:example.org',
        eventId: '\$card',
        originServerTs: DateTime.utc(2026, 1, 1),
        room: room,
      ),
    );
    room.setState(
      Event(
        type: PangeaEventTypes.activitySummary,
        content: {
          ownUserId: [
            construct('café', 'vocab'),
            construct('leche', 'vocab'),
            construct('Tense', 'morph'),
          ],
        },
        stateKey: 'analytics:$ownUserId',
        senderId: ownUserId,
        eventId: '\$analytics',
        originServerTs: DateTime.utc(2026, 1, 1),
        room: room,
      ),
    );
    await pump(tester, room);

    expect(find.text('B1'), findsOneWidget);
    // Two vocab items and one grammar item, from the learner's own slot.
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
  });

  testWidgets(
    'XP drops the gold on the selected fill, which it fails against',
    (tester) async {
      await pump(tester, makeRoom(), selected: true);

      final context = tester.element(find.text('40 XP'));
      final theme = Theme.of(context);
      expect(
        tester.widget<Text>(find.text('40 XP')).style?.color,
        theme.colorScheme.onSurface,
      );
      expect(
        tester.widget<Text>(find.text('40 XP')).style?.color,
        isNot(theme.pangea.gold),
      );
    },
  );
}
