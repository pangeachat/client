import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/message_practice_mode_enum.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/practice_controller.dart';
import 'package:fluffychat/routes/chat/toolbar/message_practice/reading_assistance_input_bar.dart';
import 'package:fluffychat/routes/chat/toolbar/practice_exercises/practice_selection.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// #9871: before a practice type was chosen, the tray under the message
/// showed only a barbell, and a playtester did not know to tap one of the
/// shimmering type buttons. The tray now asks for a type until one is chosen.
void main() {
  late Client client;
  late Timeline timeline;
  late PracticeController practice;

  setUpAll(() {
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() async {
    client = await getTestClient();
    final room = Room(id: '!practice:fakeServer.notExisting', client: client);
    timeline = await room.getTimeline();
    practice = PracticeController(
      PangeaMessageEvent(
        event: Event(
          type: EventTypes.Message,
          eventId: r'$practice:fakeServer.notExisting',
          senderId: '@sender:fakeServer.notExisting',
          originServerTs: DateTime.now(),
          content: {'msgtype': MessageTypes.Text, 'body': 'Bonjour'},
          room: room,
        ),
        timeline: timeline,
        ownMessage: false,
      ),
    );
  });

  tearDown(() async {
    practice.dispose();
    timeline.cancelSubscriptions();
    await client.dispose();
  });

  Future<L10n> pumpTray(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ReadingAssistanceInputBar(
            practice,
            maxWidth: 400,
            selectedToken: null,
            onClose: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(ReadingAssistanceInputBar)));
  }

  testWidgets('asks for a practice type before one is chosen', (tester) async {
    final l10n = await pumpTray(tester);

    expect(find.text(l10n.practiceChooseAType), findsOneWidget);
  });

  testWidgets('stops asking once a practice type is chosen', (tester) async {
    final l10n = await pumpTray(tester);
    expect(find.text(l10n.practiceChooseAType), findsOneWidget);

    practice.updateToolbarMode(MessagePracticeMode.listening);
    await tester.pumpAndSettle();

    expect(find.text(l10n.practiceChooseAType), findsNothing);
  });

  testWidgets('says all done instead when no type has anything left', (
    tester,
  ) async {
    // A selection with nothing in any type: every type is finished, so there
    // is no practice to start.
    practice.practiceSelection = PracticeSelection({});
    final l10n = await pumpTray(tester);

    expect(find.text(l10n.allDone), findsOneWidget);
    expect(find.text(l10n.practiceChooseAType), findsNothing);
  });
}
