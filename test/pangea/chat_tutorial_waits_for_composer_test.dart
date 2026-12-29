import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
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

  testWidgets('the tutorial waits for an empty message box', (tester) async {
    AudioPlayersStub.install();
    await http.runWithClient(() async {
      TokensUtil.instance.clearNewTokenCache();
      final tutorials = TutorialOverlayController(
        progress: const FakeTutorialProgress(),
      );
      MatrixState.tutorialOverlayController = tutorials;

      final room = await h.mountSession(tester, null);
      MatrixState.pangeaController = _NewLearner(h.client);
      final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));

      chat.sendController.setSystemText('hola', EditTypeEnum.other);
      // As a sync delivers it: into the open timeline, then announced, which
      // is what asks the chat whether the tutorial can start.
      final message = partnerMessage(room);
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
      await h.settle(tester);
      expect(tutorials.hasActiveSequence, isFalse);

      chat.sendController.setSystemText('', EditTypeEnum.other);
      await h.settle(tester);
      expect(
        tutorials.isCurrentTutorial(TutorialEnum.readingAssistance),
        isTrue,
      );

      AudioPlayersStub.uninstall();
      await tester.pumpWidget(const SizedBox());
      // The profile reads the chat started carry 30 s timeouts.
      await tester.pump(const Duration(seconds: 61));
    }, () => MockClient((_) async => http.Response('{}', 400)));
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
