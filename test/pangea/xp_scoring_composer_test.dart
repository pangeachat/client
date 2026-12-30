import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Membership, Room;

import 'package:fluffychat/features/languages/language_model.dart';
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
    // The orchestrator listens to the stored activity plans, which open
    // device storage.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (call) async => Directory.systemTemp.path,
        );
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

  /// The learner changes [from], the first in the composer, to [to].
  void change(String from, String to) => composer.textController.text = composer
      .currentText
      .replaceFirst(from, to);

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

  group('punctuation a fix put after a word', () {
    setUp(() async {
      type('me gusta la playa');
      await check([edit('playa', 'playa.', 'punct')]);
    });

    const words = {'me': own, 'gusta': own, 'la': own};

    test('counts for that word', () async {
      await expectScored('me gusta la playa.', {...words, 'playa': fixed});
    });

    test('no longer does once the learner takes it out', () async {
      change('.', '');
      type(' en verano');
      await expectScored('me gusta la playa en verano', {
        ...words,
        'playa': own,
        'en': own,
        'verano': own,
      });
    });

    test('or puts their own in its place', () async {
      change('.', '');
      type('!');
      await expectScored('me gusta la playa!', {...words, 'playa': own});
    });

    test('or types on in front of it', () async {
      for (final (i, char) in ' en verano'.characters.indexed) {
        composer.textController.text = composer.currentText.replaceRange(
          17 + i,
          17 + i,
          char,
        );
      }
      await expectScored('me gusta la playa en verano.', {
        ...words,
        'playa': own,
        'en': own,
        'verano': own,
      });
    });
  });

  group('fixes applied together claim only the words they changed', () {
    // Spelling is fixed without asking where only such a letter differs, which
    // the app works out for the learner's language.
    setUp(
      () => MatrixState.pangeaController = FakePangeaController(
        userL2: LanguageModel(langCode: 'fr', displayName: 'French'),
      ),
    );

    test('when one of them leaves fewer letters', () async {
      type('ma soeur va a la plage avec moi');
      await check([
        edit('soeur', 'sœur', 'spell'),
        edit('a la plage avec', 'à la plage avec', 'diacritics'),
        edit('moi', 'moi.', 'punct'),
      ]);
      await expectScored('ma sœur va à la plage avec moi.', {
        'ma': own,
        'sœur': fixed,
        'va': own,
        'à': fixed,
        'la': own,
        'plage': own,
        'avec': own,
        'moi': fixed,
      });
    });

    test('and an accepted correction between them keeps its words', () async {
      type('je vis dans la maisson');
      await check([edit('la maisson', 'la maison', 'spell')]);
      await accept('la maison');
      type(' de ma soeur');
      await check([edit('je', 'Je', 'cap'), edit('soeur', 'sœur', 'spell')]);
      await expectScored('Je vis dans la maison de ma sœur', {
        'Je': fixed,
        'vis': own,
        'dans': own,
        'la': corrected,
        'maison': corrected,
        'de': own,
        'ma': own,
        'sœur': fixed,
      });
    });

    test('a later fix leaves earlier words alone', () async {
      type('vivo en the house grande y bonita');
      await check([edit('the house', 'la casa', 'translation')]);
      await accept('la casa');
      await check([edit('grande y bonita', 'grande y bonita.', 'punct')]);
      await expectScored('vivo en la casa grande y bonita.', {
        'vivo': own,
        'en': own,
        'la': ['corIt:1'],
        'casa': ['corIt:1'],
        'grande': own,
        'y': own,
        'bonita': fixed,
      });
    });
  });

  test('a fix taken back leaves the words corrected before it', () async {
    type('yo quiero the red house aqui');
    await check([edit('the red house', 'la casa roja', 'translation')]);
    await accept('la casa roja');
    await check([edit('yo', 'Yo', 'cap'), edit('aqui', 'aquí', 'diacritics')]);
    composer.igcController.updateMatchStatus(
      composer.igcController.matches.firstWhere(
        (m) => m.updatedMatch.match.selectedChoice?.value == 'Yo',
      ),
      PangeaMatchStatusEnum.undo,
    );
    await pumpEventQueue();
    const translated = ['corIt:1'];
    await expectScored('yo quiero la casa roja aquí', {
      'yo': ignored,
      'quiero': own,
      'la': translated,
      'casa': translated,
      'roja': translated,
      'aquí': fixed,
    });
  });

  group('a correction the learner changes afterwards', () {
    test('also once words in front of it moved it', () async {
      type('vivo en el casa grande');
      await check([edit('el casa', 'la casa', 'article')]);
      await accept('la casa');
      for (final text in ['y vivo', 'yo vivo', 'yo  vivo']) {
        composer.textController.text = '$text en la casa grande';
      }
      change('yo  vivo', 'yo vivo');
      change('casa', 'casita');
      await expectScored('yo vivo en la casita grande', {
        'yo': own,
        'vivo': own,
        'en': own,
        'la': corrected,
        'casita': own,
        'grande': own,
      });
    });

    test('still counts for its other words', () async {
      type('vivo en el casa');
      await check([edit('el casa', 'la casa', 'article')]);
      await accept('la casa');
      type('s');
      change('casas', 'casitas');
      await expectScored('vivo en la casitas', {
        'vivo': own,
        'en': own,
        'la': corrected,
        'casitas': own,
      });
    });

    test('but not for a word spelled anew', () async {
      type('yo come');
      await check([edit('come', 'como', 'verb_conjugation')]);
      await accept('como');
      type('s');
      await expectScored('yo comos', {'yo': own, 'comos': own});
    });

    test('nor for a message typed over it', () async {
      type('vivo en el casa hoy');
      await check([edit('el casa', 'la casa', 'article')]);
      await accept('la casa');
      // With everything selected, the first key takes its place.
      composer.textController.text = 'a';
      type(' mi me gusta');
      await expectScored('a mi me gusta', {
        'a': own,
        'mi': own,
        'me': own,
        'gusta': own,
      });
    });
  });

  test('a wrong choice taken first counts on the word too', () async {
    type('yo come');
    await check([
      {
        ...edit('come', 'como', 'verb_conjugation'),
        'choices': [
          {'value': 'como', 'type': 'suggestion'},
          {'value': 'comes', 'type': 'distractor'},
        ],
      },
    ]);
    (await open('como')).selectChoice(1);
    await accept('como');
    await expectScored('yo como', {
      'yo': own,
      'como': ['corIGC:2', 'incIGC:-1'],
    });
  });
}
