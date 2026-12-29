import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer_state_extension.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_request_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/start_igc_button.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'activity_play_level/ready_pangea_controller.dart';
import 'get_test_client.dart';

/// #8193: a second tap on the check button, after a check has finished.
///
/// With a correction accepted, the tap checks the text as it is now and keeps
/// the correction. With none accepted, it tells the server the check missed
/// something. "Report content issue" still takes the corrections back before
/// its feedback re-run (#9898).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const typed = 'Yo querer hablar.';
  const corrected = 'Yo quiero hablar.';

  late Client client;

  setUpAll(() {
    // The orchestrator listens to the stored activity plans, which open
    // device storage.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => Directory.systemTemp.path,
        );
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
    MatrixState.pangeaController = ReadyPangeaController(client);
  });
  tearDown(() => client.dispose());

  /// A choreographer holding [typed], whose checks find the wrong verb while
  /// the text still has it, and record every request sent.
  Future<({Choreographer c, List<IGCRequestModel> sent})>
  choreographer() async {
    final sent = <IGCRequestModel>[];
    const roomId = '!recheck:fakeServer.notExisting';
    await client.handleSync(
      SyncUpdate(
        nextBatch: 'recheck',
        rooms: RoomsUpdate(join: {roomId: JoinedRoomUpdate()}),
      ),
    );
    final room = client.getRoomById(roomId)!;
    final c = Choreographer(
      inputFocus: FocusNode(),
      room: room,
      igcFetch: (request) async {
        sent.add(request);
        final text = request.fullText;
        return Result.value(
          IGCResponseModel.fromJson({
            'original_input': text,
            'full_text_correction': null,
            'matches': [
              if (text.contains('querer'))
                {
                  ModelKey.offset: 3,
                  ModelKey.length: 6,
                  'choices': [
                    {'value': 'quiero', 'type': 'suggestion'},
                    {'value': 'quieres', 'type': 'distractor'},
                  ],
                  'type': 'verbConjugation',
                },
            ],
            ModelKey.userL1: 'en',
            ModelKey.userL2: 'es',
          }),
        );
      },
    );
    addTearDown(c.dispose);
    await room.getTimeline();
    // Text set all at once reads as a paste, which starts no typing timer.
    c.textController.text = typed;
    return (c: c, sent: sent);
  }

  /// Runs the first check and accepts its one correction.
  Future<void> checkAndAccept(Choreographer c) async {
    await c.requestWritingAssistance(manual: true);
    final match = c.igcController.matches.single;
    match.selectBestChoice();
    c.igcController.updateMatchStatus(match, PangeaMatchStatusEnum.accepted);
    // The choreographer hears of the change on a stream.
    await Future<void>.delayed(Duration.zero);
    expect(c.textController.text, corrected);
    expect(c.assistanceState, AssistanceStateEnum.igcComplete);
  }

  testWidgets('a second tap after an accepted correction checks the text as '
      'it is now and keeps the correction', (tester) async {
    await tester.runAsync(() async {
      final (:c, :sent) = await choreographer();
      await checkAndAccept(c);

      await c.recheckWritingAssistance();

      expect(sent, hasLength(2));
      expect(sent.last.fullText, corrected);
      expect(sent.last.feedback, isEmpty);
      expect(c.textController.text, corrected);
      expect(c.igcController.currentText, corrected);
    });
  });

  testWidgets('a second tap with no correction accepted sends feedback', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final (:c, :sent) = await choreographer();
      c.textController.text = corrected;
      await c.requestWritingAssistance(manual: true);
      expect(c.assistanceState, AssistanceStateEnum.igcComplete);

      await c.recheckWritingAssistance();

      expect(sent, hasLength(2));
      expect(
        sent.last.feedback.single.feedback,
        ChoreoConstants.incorrectCompleteIgcFeedback,
      );
    });
  });

  testWidgets('"Report content issue" still takes the accepted corrections '
      'back before its feedback re-run', (tester) async {
    await tester.runAsync(() async {
      final (:c, :sent) = await choreographer();
      await checkAndAccept(c);

      await c.rerunWithFeedback('This correction is wrong');

      expect(sent.last.fullText, typed);
      expect(sent.last.feedback.single.feedback, 'This correction is wrong');
      expect(c.textController.text, typed);
    });
  });

  testWidgets('a second tap that may not check keeps the finished check', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final (:c, :sent) = await choreographer();
      await checkAndAccept(c);

      // The session turns writing help off between the two taps.
      await client.handleSync(
        SyncUpdate(
          nextBatch: 'recheck-medium',
          rooms: RoomsUpdate(
            join: {
              c.room.id: JoinedRoomUpdate(
                state: [
                  MatrixEvent(
                    type: PangeaEventTypes.activityPlan,
                    content: {
                      'activity_id': 'act-1',
                      'play_level': PlayLevel.medium.value,
                    },
                    stateKey: '',
                    senderId: client.userID!,
                    eventId: '\$plan-medium',
                    originServerTs: DateTime.now(),
                  ),
                ],
              ),
            },
          ),
        ),
      );

      await c.recheckWritingAssistance();

      expect(sent, hasLength(1));
      expect(c.igcController.currentText, corrected);
      expect(c.igcController.hasAcceptedMatches, isTrue);
      expect(c.assistanceState, AssistanceStateEnum.igcComplete);
    });
  });

  // #10084: the lightbulb is there only while a hint is, whether or not the
  // hint strip is open.
  testWidgets('the lightbulb goes when the hint clears', (tester) async {
    late Choreographer c;
    await tester.runAsync(() async {
      c = (await choreographer()).c;
    });
    c.textController.text = '';
    c.orchestratorController.hint.value = 'Say the price too.';
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        home: Scaffold(
          body: StartIGCButton(
            onPressed: () {},
            choreographer: c,
            initialState: c.assistanceState,
            initialForegroundColor: Colors.white,
            hintOpen: ValueNotifier(false),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(find.byIcon(Icons.lightbulb_outline), findsOneWidget);

    // One frame with no time passed: only the hint's own change can have
    // redrawn the button.
    c.orchestratorController.hint.value = '';
    await tester.pump();
    expect(find.byIcon(Icons.lightbulb_outline), findsNothing);

    // Let the typing timer the emptied box started run out.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 11));
  });
}
