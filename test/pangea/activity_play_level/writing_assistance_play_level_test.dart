import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/focus_ring_tap_target.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/writing_assistance_ring_gate.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import 'ready_pangea_controller.dart';

/// Writing assistance does not run in a Medium or Hard session and its ring
/// is not built there; in an Easy session both work as they always did.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          call,
        ) async {
          return call.method.startsWith('get') ? [] : 1;
        });
  });

  setUp(() async {
    client = await getTestClient(
      importantStateEvents: {PangeaEventTypes.activityPlan},
    );
    MatrixState.pangeaController = ReadyPangeaController(
      client,
      loggedIn: false,
    );
  });
  tearDown(() => client.dispose());

  var roomCount = 0;

  /// A joined room whose plan reference carries [level], or none.
  Future<Room> room(PlayLevel? level) async {
    final roomId = '!wa${roomCount++}:fakeServer.notExisting';
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'wa-$roomId',
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              state: [
                MatrixEvent(
                  type: PangeaEventTypes.activityPlan,
                  content: {
                    'activity_id': 'act-1',
                    'play_level': ?level?.value,
                  },
                  stateKey: '',
                  senderId: client.userID!,
                  eventId: '\$plan-$roomId',
                  originServerTs: DateTime.now(),
                ),
              ],
            ),
          },
        ),
      ),
    );
    return client.getRoomById(roomId)!;
  }

  /// A choreographer for [room] holding text a check would be asked about.
  /// Its orchestrator reads the room's timeline on construction; waiting that
  /// read out keeps it from outliving the client.
  Future<Choreographer> choreographerFor(Room room) async {
    final choreographer = Choreographer(inputFocus: FocusNode(), room: room);
    addTearDown(choreographer.dispose);
    await room.getTimeline();
    // Text set all at once reads as a paste, which does not start the typing
    // pause's timer.
    choreographer.textController.text = 'hola me llamo ana';
    return choreographer;
  }

  /// Whether a check was started by [request]: a started check turns the
  /// choreographer's fetching flag on. The request itself then ends in the
  /// test client's failure to reach the server, which is no concern here.
  Future<bool> startsACheck(
    Choreographer choreographer,
    Future<void> Function(Choreographer) request,
  ) async {
    var started = false;
    choreographer.isFetching.addListener(() {
      if (choreographer.isFetching.value) started = true;
    });
    await request(choreographer);
    return started;
  }

  group('Choreographer.requestWritingAssistance', () {
    testWidgets('runs a check in an easy session (the test setup does reach '
        'the check)', (tester) async {
      await tester.runAsync(() async {
        final c = await choreographerFor(await room(PlayLevel.easy));
        expect(
          await startsACheck(
            c,
            (c) => c.requestWritingAssistance(manual: true),
          ),
          isTrue,
        );
      });
    });

    testWidgets('runs a check in a room with no play_level (a session made '
        'before the choice existed)', (tester) async {
      await tester.runAsync(() async {
        final c = await choreographerFor(await room(null));
        expect(
          await startsACheck(
            c,
            (c) => c.requestWritingAssistance(manual: true),
          ),
          isTrue,
        );
      });
    });

    for (final level in [PlayLevel.medium, PlayLevel.hard]) {
      testWidgets('runs no check in a ${level.name} session, whether asked '
          'by the ring or by the typing pause', (tester) async {
        await tester.runAsync(() async {
          final c = await choreographerFor(await room(level));
          expect(
            await startsACheck(
              c,
              (c) => c.requestWritingAssistance(manual: true),
            ),
            isFalse,
          );
          expect(
            await startsACheck(c, (c) => c.requestWritingAssistance()),
            isFalse,
          );
        });
      });
    }
  });

  group('WritingAssistanceRingGate', () {
    Future<void> pump(WidgetTester tester, Room room) async {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: WritingAssistanceRingGate(
            room: room,
            builder: (_) => const Text('ring'),
          ),
        ),
      );
    }

    testWidgets('builds the ring in an easy session', (tester) async {
      await pump(
        tester,
        await tester.runAsync(() => room(PlayLevel.easy)) as Room,
      );
      expect(find.text('ring'), findsOneWidget);
    });

    testWidgets('builds the ring in a room with no play_level', (tester) async {
      await pump(tester, await tester.runAsync(() => room(null)) as Room);
      expect(find.text('ring'), findsOneWidget);
    });

    testWidgets('does not build the ring in a hard session', (tester) async {
      await pump(
        tester,
        await tester.runAsync(() => room(PlayLevel.hard)) as Room,
      );
      expect(find.text('ring'), findsNothing);
    });

    testWidgets('a medium session has a live ring while a hint is waiting', (
      tester,
    ) async {
      var pressed = 0;
      final hint = ValueNotifier('');
      addTearDown(hint.dispose);
      final medium =
          await tester.runAsync(() => room(PlayLevel.medium)) as Room;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: WritingAssistanceRingGate(
              room: medium,
              hintWaiting: () => hint.value.isNotEmpty,
              hintChanges: hint,
              builder: (_) => TextButton(
                onPressed: () => pressed++,
                child: const Text('ring'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      // No hint: disabled, as any Medium session.
      await tester.tap(find.text('ring'));
      await tester.pumpAndSettle();
      expect(pressed, 0);

      hint.value = 'Say why you like it.';
      await tester.pumpAndSettle();
      expect(find.byType(FocusRingTapTarget), findsNothing);
      await tester.tap(find.text('ring'));
      expect(pressed, 1);
    });

    // On the web with semantics on from startup, a row whose semantics nodes
    // were swapped by the first typed letter lost that letter and every one
    // after it (the browser's text box was rebuilt mid-keystroke).
    testWidgets('a medium ring keeps one semantics node as a hint comes and '
        'goes, so typing beside it is not interrupted', (tester) async {
      final handle = tester.ensureSemantics();
      final hint = ValueNotifier('Say why you like it.');
      addTearDown(hint.dispose);
      final medium =
          await tester.runAsync(() => room(PlayLevel.medium)) as Room;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Row(
              children: [
                const Expanded(child: TextField()),
                WritingAssistanceRingGate(
                  room: medium,
                  hintWaiting: () => hint.value.isNotEmpty,
                  hintChanges: hint,
                  // As the real ring: a button with no node of its own,
                  // which merges into the nearest node above it.
                  builder: (_) => Semantics(
                    button: true,
                    label: 'ring',
                    onTap: () {},
                    child: const SizedBox(width: 40, height: 40),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      SemanticsNode ring() => tester.getSemantics(_ringContainer);
      int ringId() => ring().id;
      List<int> rowIds() {
        final ids = <int>[];
        ring().parent!.visitChildren((n) {
          ids.add(n.id);
          return true;
        });
        return ids;
      }

      // The container stays a plain group; the button is a node inside it.
      void expectPlainGroup() {
        expect(ring().flagsCollection.isButton, isFalse);
        expect(ring().childrenCount, 1);
      }

      final live = ringId();
      final liveRow = rowIds();
      expect(liveRow, contains(live));
      expectPlainGroup();

      hint.value = '';
      await tester.pumpAndSettle();
      expect(ringId(), live);
      expect(rowIds(), liveRow);
      expectPlainGroup();

      hint.value = 'Ask a question.';
      await tester.pumpAndSettle();
      expect(ringId(), live);
      expect(rowIds(), liveRow);
      expectPlainGroup();
      handle.dispose();
    });

    testWidgets('a disabled medium ring is one button named by the notice, '
        'and the keyboard never reaches the ring under it', (tester) async {
      final handle = tester.ensureSemantics();
      final ringFocus = FocusNode();
      addTearDown(ringFocus.dispose);
      final medium =
          await tester.runAsync(() => room(PlayLevel.medium)) as Room;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: WritingAssistanceRingGate(
              room: medium,
              builder: (_) => TextButton(
                focusNode: ringFocus,
                onPressed: () {},
                child: const Text('ring'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // A screen reader finds the notice button and nothing of the ring.
      expect(
        find.semantics.byLabel('Writing help is off in Medium.'),
        findsOne,
      );
      expect(find.semantics.byLabel('ring'), findsNothing);
      final container = tester.getSemantics(_ringContainer);
      final buttons = <SemanticsNode>[];
      void collect(SemanticsNode n) {
        if (n.flagsCollection.isButton) buttons.add(n);
        n.visitChildren((c) {
          collect(c);
          return true;
        });
      }

      collect(container);
      expect(buttons, hasLength(1));

      // Tab lands on the notice target; a second Tab does not move on to the
      // ring, and the ring cannot be given focus at all.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(ringFocus.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(ringFocus.hasFocus, isFalse);
      ringFocus.requestFocus();
      await tester.pump();
      expect(ringFocus.hasFocus, isFalse);
      handle.dispose();
    });

    testWidgets('a medium session shows the ring disabled and says why', (
      tester,
    ) async {
      var pressed = false;
      final medium =
          await tester.runAsync(() => room(PlayLevel.medium)) as Room;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: WritingAssistanceRingGate(
              room: medium,
              builder: (_) => TextButton(
                onPressed: () => pressed = true,
                child: const Text('ring'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('ring'), findsOneWidget);
      // The shared target paints the keyboard-only focus ring.
      expect(find.byType(FocusRingTapTarget), findsOneWidget);
      await tester.tap(find.text('ring'));
      await tester.pumpAndSettle();

      expect(pressed, isFalse);
      expect(find.text('Writing help is off in Medium.'), findsOneWidget);

      // The keyboard reaches the same notice and never the ring itself.
      ScaffoldMessenger.of(
        tester.element(find.byType(WritingAssistanceRingGate)),
      ).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.text('Writing help is off in Medium.'), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(pressed, isFalse);
      expect(find.text('Writing help is off in Medium.'), findsWidgets);
    });
  });
}

/// The ring's own semantics node: the outermost one the gate marks as a
/// container.
Finder get _ringContainer => find
    .descendant(
      of: find.byType(WritingAssistanceRingGate),
      matching: find.byWidgetPredicate((w) => w is Semantics && w.container),
    )
    .first;
