import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/pangea/lemmas/lemma.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/analytics_practice_session_model.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/example_message_util.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/vocab_audio_practice_exercise_generator.dart';
import 'package:fluffychat/routes/chat/events/event_wrappers/pangea_message_event.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_text_model.dart';
import 'package:fluffychat/routes/chat/events/models/tokens_event_content_model.dart';
import '../get_test_client.dart';

PangeaToken _token(String text, {String? lemma, int offset = 0}) => PangeaToken(
  text: PangeaTokenText(content: text, offset: offset, length: text.length),
  lemma: Lemma(text: lemma ?? text.toLowerCase(), saveVocab: true, form: text),
  pos: 'X',
  morph: const {},
);

ConstructIdentifier _candidate(String lemma) => ConstructIdentifier(
  lemma: lemma,
  type: ConstructTypeEnum.vocab,
  category: 'x',
);

List<String> _wrong(
  List<String> candidates,
  List<PangeaToken> spoken, {
  Set<String> answers = const {},
}) => VocabAudioPracticeExerciseGenerator.wrongChoicesFrom(
  candidates.map(_candidate),
  answers: answers,
  // Nothing is shown, so a test passes only by what is heard.
  example: AudioExampleMessage(
    tokens: const [],
    spokenTokens: spoken,
    exampleMessage: const ExampleMessageInfo(exampleMessage: []),
  ),
).map((c) => c.lemma).toList();

/// A listening item never offers, as a wrong choice, a word the learner hears.
void main() {
  // "Y tú, ¿estás cansado o cansada hoy? ¿Por qué?", as the tokenizer stored it.
  final message = [
    _token('Y'),
    _token('tú'),
    _token(','),
    _token('¿'),
    _token('estás', lemma: 'estar'),
    _token('cansado'),
    _token('o'),
    _token('cansada', lemma: 'cansado'),
    _token('hoy'),
    _token('?'),
    _token('¿'),
    _token('Por qué'),
    _token('?'),
  ];

  test('a word inside an expression stored whole is not a wrong choice', () {
    expect(
      _wrong(
        ['más', 'qué', 'el', 'por', 'un'],
        message,
        answers: {'y', 'hoy', 'cansada', 'o'},
      ),
      ['más', 'el', 'un'],
    );
  });

  test('an expression whose words are stored apart is not a wrong choice', () {
    final split = [_token('¿'), _token('Por'), _token('qué'), _token('?')];
    expect(_wrong(['por qué', 'por favor'], split), ['por favor']);
  });

  test('words that are not next to each other do not make an expression', () {
    final apart = [_token('por'), _token('eso'), _token('qué')];
    expect(_wrong(['por qué', 'qué por'], apart), ['por qué', 'qué por']);
  });

  test('a single word is left out by its form, its lemma or as an answer', () {
    expect(
      _wrong(
        ['Hoy', 'estás', 'estar', 'luna', 'sol'],
        message,
        answers: {'sol'},
      ),
      ['luna'],
    );
  });

  test('the dictionary form of a word inside an expression is left out', () {
    final spoken = [_token('Tengo que', lemma: 'tener que')];
    expect(_wrong(['tener', 'tengo', 'que', 'ir'], spoken), ['ir']);
  });

  test('a word that only shares letters with a spoken word can be offered', () {
    // "hoy" holds "ho" and "oy"; only whole words count.
    expect(_wrong(['ho', 'oy', 'cansa'], message), ['ho', 'oy', 'cansa']);
  });

  group('a heard word is held back when it is written another way:', () {
    void holdsBack(String name, List<String> heard, List<String> tokens) =>
        test(name, () {
          final spoken = [for (final t in tokens) _token(t)];
          expect(_wrong([...heard, 'xyz'], spoken), ['xyz']);
        });

    test('accents, in the reported message', () {
      expect(_wrong(['que', 'tu', 'luna'], message), ['luna']);
    });
    holdsBack('French accents', ['à', 'ou'], ['a', 'où']);
    holdsBack('Greek accents', ['που', 'η'], ['πού', 'ή']);
    holdsBack('Russian ё', ['ещё'], ['еще']);
    holdsBack(
      'Arabic alifs and vowel signs',
      ['أنا', 'كتاب'],
      ['انا', 'كِتَاب'],
    );
    holdsBack('Hebrew vowel points', ['שלום'], ['שָׁלוֹם']);
    holdsBack('accents typed apart', ['qué', 'que'], ['Por que\u0301']);
    holdsBack(
      'apostrophes',
      ['il', 'vous', 'ce', "aujourd'hui"],
      ["S'il vous plaît", "Qu'est-ce que", 'aujourd’hui'],
    );
    holdsBack("a contraction the tokenizer splits", ["don't"], ['do', "n't"]);
    holdsBack(
      'hyphens',
      ['vous', 'ice-cream'],
      ['rendez-vous', 'ice', 'cream'],
    );
    holdsBack('a hyphen for a space', ['ice cream', 'cream'], ['ice-cream']);
    holdsBack('punctuation in a token', ['bueno'], ['bueno, pues']);
    holdsBack('punctuation between', ['bueno pues'], ['bueno', ',', 'pues']);
    holdsBack('Chinese, split', ['不知道', '垃圾 邮件'], ['不', '知道', '垃圾邮件']);
    holdsBack('Chinese, joined', ['知道'], ['不知道']);
    holdsBack('Japanese', ['お疲れ様です'], ['お', '疲れ様', 'です']);
    holdsBack('Thai', ['รถไฟฟ้า', 'ไฟ'], ['รถ', 'ไฟฟ้า']);
  });

  test('other words are still offered in every script', () {
    expect(_wrong(['知人', '道'], [_token('你好')]), ['知人', '道']);
    expect(_wrong(['кот'], [_token('который')]), ['кот']);
    expect(_wrong(['की', 'का'], [_token('के')]), ['की', 'का']);
    expect(_wrong(['학교'], [_token('학생')]), ['학교']);
  });

  test('at most four are offered, in the order given', () {
    expect(_wrong(['a', 'b', 'qué', 'c', 'd', 'e'], message), [
      'a',
      'b',
      'c',
      'd',
    ]);
  });

  test('a long message is heard whole, past the part it shows', () async {
    final client = await getTestClient();
    final room = Room(id: '!1234:example.com', client: client);
    client.rooms.add(room);

    final text = 'Hola ${List.filled(12, 'verdaderamente').join(' ')} luna';
    final tokens = <PangeaToken>[];
    var offset = 0;
    for (final word in text.split(' ')) {
      tokens.add(_token(word, offset: offset));
      offset += word.length + 1;
    }
    final eventId = await room.pangeaSendTextEvent(
      text,
      txid: '1234',
      tokensSent: PangeaMessageTokens(
        tokens: tokens,
        detections: const [
          LanguageDetectionModel(langCode: 'es', confidence: 1),
        ],
      ),
    );
    final event = await client.getRoomById(room.id)!.getEventById(eventId!);
    final example = ExampleMessageUtil.audioExampleFromEvent(
      'Hola',
      PangeaMessageEvent(
        event: event!,
        timeline: await room.getTimeline(),
        ownMessage: true,
      ),
    )!;

    expect(example.tokens.map((t) => t.text.content), isNot(contains('luna')));
    expect(
      VocabAudioPracticeExerciseGenerator.wrongChoicesFrom(
        [_candidate('luna'), _candidate('sol')],
        answers: const {},
        example: example,
      ).map((c) => c.lemma),
      ['sol'],
    );
  });
}
