import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/edit_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';

/// #9877: the record a message is sent with says what the learner typed.
///
/// The activity summary reads the record's original text as the learner's own
/// words. A send empties the composer before it asks for the record, so a
/// record begun at that moment said the learner wrote nothing; and a record
/// begun earlier never heard about the typing after it began.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() {
    // The orchestrator listens to the stored activity plans, which open
    // device storage.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => Directory.systemTemp.path,
        );
    // Disposing a choreographer stops text-to-speech, and an unanswered
    // engine call never returns.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_tts'), (
          call,
        ) async {
          return call.method.startsWith('get') ? [] : 1;
        });
    MatrixState.pangeaController = FakePangeaController();
  });

  setUp(() async => client = await getTestClient());
  tearDown(() => client.dispose());

  /// A choreographer for a chat. Its orchestrator reads the room's timeline
  /// on construction; reading it once more waits that read out, since the
  /// database runs them in turn, so it cannot outlive the client.
  Future<Choreographer> choreographer() async {
    final room = Room(
      id: '!wa:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    final choreographer = Choreographer(inputFocus: FocusNode(), room: room);
    addTearDown(choreographer.dispose);
    await room.getTimeline();
    return choreographer;
  }

  /// Types [text] onto the end of the composer one keystroke at a time.
  void type(Choreographer choreographer, String text) {
    for (final char in text.split('')) {
      choreographer.textController.text += char;
    }
  }

  /// What `ChatController.send` does: empty the composer, then ask for the
  /// message's content.
  Future<String?> send(Choreographer choreographer) async {
    final message = choreographer.textController.text;
    choreographer.textController.setSystemText('', EditTypeEnum.other);
    final content = await choreographer.getMessageContent(message);
    return content.choreo?.originalText;
  }

  test('a message sent without a check records what was sent', () async {
    final c = await choreographer();

    type(c, 'hola');

    expect(await send(c), 'hola');
  });

  test('an undone correction is not in the record sent', () async {
    final c = await choreographer();
    // Text set all at once reads as a paste, which begins the record, as the
    // check would have.
    c.textController.text = 'te gusta';
    c.igcController.loadResponse(
      IGCResponseModel.fromJson({
        'original_input': 'te gusta',
        'full_text_correction': null,
        'matches': [
          {
            ModelKey.offset: 0,
            ModelKey.length: 2,
            'choices': [
              {'value': '¿Te', 'type': 'suggestion'},
            ],
            'type': 'punct',
          },
        ],
        ModelKey.userL1: 'en',
        ModelKey.userL2: 'es',
      }),
      checkedText: 'te gusta',
    );

    await c.igcController.acceptNormalizationMatches();
    await pumpEventQueue();
    expect(c.textController.text, '¿Te gusta');

    // The learner taps the corrected word and undoes it.
    c.igcController.updateMatchStatus(
      c.igcController.matches.single,
      PangeaMatchStatusEnum.undo,
    );
    await pumpEventQueue();
    expect(c.textController.text, 'te gusta');

    final message = c.textController.text;
    c.textController.setSystemText('', EditTypeEnum.other);
    final record = (await c.getMessageContent(message)).choreo!;

    expect(record.choreoSteps, isEmpty);
    expect(record.stepText(), 'te gusta');
  });

  test('typing after the record began reaches it', () async {
    final c = await choreographer();

    // A keyboard that commits several characters at once, such as a word
    // picked from Android's suggestion strip, reads as a paste, and a paste
    // begins the record.
    c.textController.text = 'Hola. ';
    type(c, 'Me llamo Ana');

    expect(await send(c), 'Hola. Me llamo Ana');
  });
}
