import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Membership, Room;

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_state_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/text_editing/edit_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';
import 'xp_scoring_fixtures.dart';

/// What a message written in the composer earns (#10060), from the record the
/// composer itself keeps. The rules are in xp_scoring_rules_test.dart.
void main() {
  late Choreographer composer;

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Disposing a choreographer stops text-to-speech, and an unanswered engine
    // call never returns.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (call) async => call.method.startsWith('get') ? [] : 1,
        );
  });

  setUp(() async {
    MatrixState.pangeaController = FakePangeaController();
    final client = await getTestClient();
    addTearDown(client.dispose);
    final room = Room(
      id: '!wa:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    composer = Choreographer(inputFocus: FocusNode(), room: room);
    addTearDown(composer.dispose);
    // Waits out the read its orchestrator starts, which must not outlive the
    // client.
    await room.getTimeline();
  });

  /// One character at a time, as a keyboard sends them.
  void type(String text) {
    for (final char in text.characters) {
      composer.textController.text += char;
    }
  }

  /// The check's edit of [from], the first in the composer, to [to].
  Map<String, dynamic> edit(String from, String to, String type) => {
    ModelKey.offset: composer.currentText.indexOf(from),
    ModelKey.length: from.length,
    'choices': [
      {'value': to, 'type': 'suggestion'},
    ],
    'type': type,
  };

  /// A check of the composer's text that answers with [edits].
  Future<void> check(List<Map<String, dynamic>> edits) async {
    // Begins the record, as a check does, with nothing pasted.
    composer.onPaste('');
    composer.igcController.loadResponse(
      IGCResponseModel.fromJson({
        'original_input': composer.currentText,
        'full_text_correction': null,
        'matches': edits,
        ModelKey.userL1: 'en',
        ModelKey.userL2: 'es',
      }),
      checkedText: composer.currentText,
    );
    await composer.igcController.acceptNormalizationMatches();
    await pumpEventQueue();
  }

  /// Opens the card of the flag that offers [choice], as a tap does.
  Future<PangeaMatchState> open(String choice) async {
    final flag = composer.igcController.openMatches.firstWhere(
      (m) => m.updatedMatch.match.choices!.first.value == choice,
    );
    composer.igcController.setMatchToShow(flag);
    await pumpEventQueue();
    return flag;
  }

  /// Accepts [choice] on its card, which then opens the next flag's.
  Future<void> accept(String choice) async {
    final flag = await open(choice);
    flag.selectChoice(0);
    composer.igcController
      ..updateMatchStatus(flag, PangeaMatchStatusEnum.accepted)
      ..showNextMatchToShow();
    await pumpEventQueue();
  }

  /// Expects [words] of the message [sent], both from the record it is sent
  /// with and from that record read back.
  Future<void> expectScored(
    String sent,
    Map<String, List<String>> words,
  ) async {
    expect(composer.currentText, sent);
    // A send empties the composer before it builds the message.
    composer.textController.setSystemText('', EditTypeEnum.other);
    final record = (await composer.getMessageContent(sent)).choreo!;
    expect(scored(sent, record), words);
    expect(scored(sent, readBack(record)), words, reason: 'read back');
  }

  test('several fixes applied at once, and one suggestion left', () async {
    type('hola voy a tomar cafe pero no gusta el te');
    await check([
      edit('hola', '¡Hola!', 'punct'),
      edit('cafe', 'café', 'diacritics'),
      edit('gusta', 'me gusta', 'verb_conjugation'),
      edit('el te', 'el té', 'diacritics'),
    ]);
    await expectScored('¡Hola! voy a tomar café pero no gusta el té', {
      'Hola': fixed,
      'voy': own,
      'a': own,
      'tomar': own,
      'café': fixed,
      'pero': own,
      'no': own,
      'gusta': ignored,
      'el': own,
      'té': fixed,
    });
  });

  test('words typed after two fixes', () async {
    type('hola mama');
    await check([
      edit('hola', 'Hola', 'cap'),
      edit('mama', 'mamá', 'diacritics'),
    ]);
    type(' voy a la playa');
    await expectScored('Hola mamá voy a la playa', {
      'Hola': fixed,
      'mamá': fixed,
      'voy': own,
      'a': own,
      'la': own,
      'playa': own,
    });
  });

  test('words typed after a flag was opened and left', () async {
    type('hola yo come');
    await check([
      edit('hola', 'Hola', 'cap'),
      edit('come', 'como', 'verb_conjugation'),
    ]);
    await open('como');
    composer.igcController.clearMatchToShow();
    type(' a la una');
    // Typing on clears the flags, and this message is sent unchecked.
    await expectScored('Hola yo come a la una', {
      'Hola': fixed,
      'yo': own,
      'come': own,
      'a': own,
      'la': own,
      'una': own,
    });
  });

  test('words typed after a correction was accepted', () async {
    type('mama esta en casa y yo come');
    await check([
      edit('esta', 'está', 'verb_conjugation'),
      edit('come', 'como', 'verb_conjugation'),
    ]);
    await accept('está');
    composer.igcController.clearMatchToShow();
    type(' a las dos');
    await expectScored('mama está en casa y yo come a las dos', {
      'mama': own,
      'está': corrected,
      'en': own,
      'casa': own,
      'y': own,
      'yo': own,
      'come': own,
      'a': own,
      'las': own,
      'dos': own,
    });
  });

  test('a new message typed once a fixed one was cleared', () async {
    type('hola mama');
    await check([
      edit('hola', 'Hola', 'cap'),
      edit('mama', 'mamá', 'diacritics'),
    ]);
    composer.textController.text = '';
    type('voy a casa');
    await expectScored('voy a casa', {'voy': own, 'a': own, 'casa': own});
  });

  test('text pasted after two fixes earns nothing', () async {
    type('hola mama');
    await check([
      edit('hola', 'Hola', 'cap'),
      edit('mama', 'mamá', 'diacritics'),
    ]);
    composer.textController.text += ' tengo mucha hambre';
    await check([]);
    await expectScored('Hola mamá tengo mucha hambre', {
      'Hola': fixed,
      'mamá': fixed,
    });
  });

  test('a second check fixes one more word', () async {
    type('hola mama');
    await check([
      edit('hola', 'Hola', 'cap'),
      edit('mama', 'mamá', 'diacritics'),
    ]);
    type(' estoy aqui');
    await check([edit('aqui', 'aquí', 'diacritics')]);
    await expectScored('Hola mamá estoy aquí', {
      'Hola': fixed,
      'mamá': fixed,
      'estoy': own,
      'aquí': fixed,
    });
  });

  test('a second check fixes the words around a corrected one', () async {
    type('hola yo come cafe');
    await check([edit('come', 'como', 'verb_conjugation')]);
    await accept('como');
    await check([
      edit('hola', 'Hola', 'cap'),
      edit('cafe', 'café', 'diacritics'),
    ]);
    await expectScored('Hola yo como café', {
      'Hola': fixed,
      'yo': own,
      'como': corrected,
      'café': fixed,
    });
  });
}
