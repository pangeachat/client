import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'sentry_capture_harness.dart';

/// #9877: a correction the client applies without asking may change only
/// punctuation, capitals and accents.
///
/// Writing assistance applies punctuation, capitalization and accent
/// corrections the moment they arrive, which is only safe because those types
/// leave the words alone. A learner's "Te gusta patinar?" was sent as
/// "Te gusta patinar¿Te gusta patinar?": a correction typed as punctuation
/// named the "?" and replaced it with the whole question.
void main() {
  late SentryCaptureHarness harness;

  setUp(() async {
    harness = SentryCaptureHarness();
    await harness.init();
  });

  tearDown(() => harness.close());

  test('a punctuation correction that repeats the words is dropped', () async {
    const text = 'Te gusta patinar?';
    late IGCResponseModel response;
    final event = await harness.capture(() {
      response = _response(text, [
        _span(text.indexOf('?'), 1, '¿Te gusta patinar?', 'punct'),
      ]);
    });

    expect(response.matches, isEmpty);
    expect(event.throwable, isA<StateError>());
  });

  test('a capitalization correction that drops a word is dropped', () async {
    const text = 'hola hola';
    late IGCResponseModel response;
    await harness.capture(() {
      response = _response(text, [_span(0, text.length, 'Hola', 'cap')]);
    });

    expect(response.matches, isEmpty);
  });

  // Negative control: the guard must keep every correction that only touches
  // punctuation, capitals or accents, in every script, or it would cost
  // learners the corrections it exists to protect.
  test('surface corrections in any script are kept', () async {
    const corrections = [
      ('Te gusta patinar?', 'Te', '¿Te', 'punct'),
      ('dont go', 'dont', "don't", 'punct'),
      ('Hola,como estas', 'Hola,como', 'Hola, como', 'punct'),
      ('i am here', 'i', 'I', 'cap'),
      ('como estas', 'como', 'cómo', 'diacritics'),
      ('cafe con leche', 'cafe', 'café', 'diacritics'),
      ('καλημερα σας', 'καλημερα', 'καλημέρα', 'diacritics'),
      ('все хорошо', 'все', 'всё', 'diacritics'),
      ('मै ठीक हूँ', 'मै', 'मैं', 'diacritics'),
    ];

    await harness.expectNoReport(() {
      for (final (text, named, replacement, type) in corrections) {
        final response = _response(text, [
          _span(text.indexOf(named), named.length, replacement, type),
        ]);
        expect(response.matches, hasLength(1), reason: '$named → $replacement');
      }
    });
  });

  test('a correction the learner chooses may change the words', () async {
    const text = 'yo voy a casa';
    await harness.expectNoReport(() {
      final response = _response(text, [
        _span(text.indexOf('voy a'), 5, 'me voy a', 'pronoun'),
      ]);
      expect(response.matches, hasLength(1));
    });
  });
}

IGCResponseModel _response(String text, List<Map<String, dynamic>> spans) =>
    IGCResponseModel.fromJson({
      'original_input': text,
      'full_text_correction': null,
      'matches': spans,
      ModelKey.userL1: 'en',
      ModelKey.userL2: 'es',
    });

/// A server-shaped span, counted in code points as the server sends it. Every
/// span here starts before any character built from several code points, so
/// its offset is the same in both units; the model converts the length.
Map<String, dynamic> _span(
  int offset,
  int length,
  String replacement,
  String type,
) => {
  ModelKey.offset: offset,
  ModelKey.length: length,
  'choices': [
    {'value': replacement, 'type': 'suggestion'},
  ],
  'type': type,
};
