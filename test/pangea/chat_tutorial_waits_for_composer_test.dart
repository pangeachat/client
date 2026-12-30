import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/edit_type_enum.dart';
import 'package:fluffychat/routes/chat/events/constants/message_constants.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/tokens/tokens_util.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'activity_play_level/ready_pangea_controller.dart';
import 'activity_play_level/start_page_harness.dart';
import 'audio_players_stub.dart';
import 'tutorials/fake_tutorial_progress.dart';

/// #10391: the chat tutorial does not start over a message the learner is
/// writing. It waits, and starts once the message box is empty again.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  PangeaToken token(String content, int offset, String partOfSpeech) =>
      PangeaToken.fromJson({
        'text': {
          'content': content,
          'offset': offset,
          'length': content.length,
        },
        'lemma': {'text': content, 'save_vocab': true, 'form': content},
        'morph': {'Pos': partOfSpeech},
      });

  Event partnerMessage(Room room) => Event(
    room: room,
    type: EventTypes.Message,
    eventId: r'$partner',
    senderId: ana,
    originServerTs: DateTime.utc(2026, 12, 29, 12),
    content: {
      'msgtype': MessageTypes.Text,
      'body': 'El gato duerme',
      MessageConstants.tokensSent: {
        'tkns': [
          token('El', 0, 'DET'),
          token('gato', 3, 'NOUN'),
          token('duerme', 8, 'VERB'),
        ].map((token) => token.toJson()).toList(),
        'detections': [
          {'lang_code': 'es', 'confidence': '1.0000'},
        ],
      },
    },
  );

  /// Hands [message] to the chat as a sync does: into the open timeline, then
  /// announced, which is what asks the chat whether the tutorial can start.
  void deliver(Room room, Event message) {
    room.client.onTimelineEvent.add(message);
    room.client.onSync.add(
      SyncUpdate(
        nextBatch: '',
        rooms: RoomsUpdate(
          join: {
            room.id: JoinedRoomUpdate(
              timeline: TimelineUpdate(events: [message]),
            ),
          },
        ),
      ),
    );
  }

  /// Runs [body] in a chat open for a new learner, with [tutorials] as the
  /// app's tutorial controller.
  void chatTest(
    String description,
    Future<void> Function(
      WidgetTester tester,
      TutorialOverlayController tutorials,
      ChatController chat,
      Room room,
    )
    body,
  ) => testWidgets(description, (tester) async {
    AudioPlayersStub.install();
    await http.runWithClient(() async {
      TokensUtil.instance.clearNewTokenCache();
      final tutorials = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      MatrixState.tutorialOverlayController = tutorials;

      final room = await h.mountSession(tester, null);
      MatrixState.pangeaController = _NewLearner(h.client);

      try {
        await body(
          tester,
          tutorials,
          tester.state<ChatController>(find.byType(ChatPageWithRoom)),
          room,
        );
      } finally {
        // Also after a failed expectation: a chat left mounted keeps the
        // test from ever ending, which hides the failure.
        AudioPlayersStub.uninstall();
        await tester.pumpWidget(const SizedBox());
        // The profile reads the chat started carry 30 s timeouts.
        await tester.pump(const Duration(seconds: 61));
      }
    }, () => MockClient((_) async => http.Response('{}', 400)));
  });

  bool showsReadingTutorial(TutorialOverlayController tutorials) =>
      tutorials.isCurrentTutorial(TutorialEnum.readingAssistance);

  chatTest('the tutorial waits for an empty message box', (
    tester,
    tutorials,
    chat,
    room,
  ) async {
    chat.sendController.setSystemText('hola', EditTypeEnum.other);
    deliver(room, partnerMessage(room));
    await h.settle(tester);
    expect(tutorials.hasActiveSequence, isFalse);

    chat.sendController.setSystemText('', EditTypeEnum.other);
    await h.settle(tester);
    expect(showsReadingTutorial(tutorials), isTrue);
  });

  chatTest('a tutorial queued behind another gives way to a message begun '
      'while it waited', (tester, tutorials, chat, room) async {
    // No screen here can show the tour, so it holds the overlay.
    tutorials.requestSequence(TutorialSequences.appTourSequence);
    deliver(room, partnerMessage(room));
    await h.settle(tester);
    expect(showsReadingTutorial(tutorials), isFalse);

    chat.sendController.setSystemText('hola', EditTypeEnum.other);
    tutorials.releaseSequence(TutorialSequences.appTourSequence);
    await h.settle(tester);
    expect(tutorials.hasActiveSequence, isFalse);

    chat.sendController.setSystemText('', EditTypeEnum.other);
    await h.settle(tester);
    expect(showsReadingTutorial(tutorials), isTrue);
  });

  // Last in the file: its send is left waiting on a server the test does not
  // have, and a test that runs after it in this file hangs.
  chatTest('sending the message does not start the tutorial mid-send', (
    tester,
    tutorials,
    chat,
    room,
  ) async {
    chat.sendController.setSystemText('hola', EditTypeEnum.other);
    deliver(room, partnerMessage(room));
    await h.settle(tester);

    // The send empties the box before its message is in the timeline.
    // Not awaited: past placing the message, the send waits on a server the
    // test does not have.
    chat.send().ignore();
    // A frame while the box is already empty and the message is still on its
    // way to the timeline: the moment the tutorial must not take.
    await tester.pump();
    expect(chat.sendController.text, isEmpty);
    expect(tutorials.hasActiveSequence, isFalse);
    // Placing the message writes to the database, on the real clock.
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 25)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(chat.sendController.text, isEmpty);
    expect(chat.timeline!.events.first.senderId, room.client.userID);
    expect(tutorials.hasActiveSequence, isFalse);
  });
}

/// A subscribed learner of Spanish who has used no words yet, so every
/// content word is new to them.
class _NewLearner extends ReadyPangeaController {
  _NewLearner(super.client);

  final MatrixState _matrixState = _LoadedMatrixState();

  @override
  MatrixState get matrixState => _matrixState;
}

class _LoadedMatrixState implements MatrixState {
  @override
  final AnalyticsDataService analyticsDataService = _NoWordsUsed();

  // `State` mixes in Diagnosticable, whose toString takes a named argument
  // that `Object.toString` lacks, the one member noSuchMethod can't cover.
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_LoadedMatrixState';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoWordsUsed implements AnalyticsDataService {
  @override
  bool get isInitializing => false;

  @override
  bool hasUsedConstruct(ConstructIdentifier id) => false;

  @override
  bool isConstructBlocked(ConstructIdentifier id) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
