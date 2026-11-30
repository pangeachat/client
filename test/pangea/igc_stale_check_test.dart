import 'dart:async';

import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_request_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';
import 'sentry_capture_harness.dart';

/// #9877: a writing assistance check is about the text it was asked about.
///
/// A check runs while the learner can still type, and its corrections are
/// positioned in the text as it was when it started. The controller applied
/// them to that older text, and the choreographer then wrote the result into
/// the composer, so whatever the learner had typed in the meantime was gone
/// from the message they sent. The server also trims the text it checks, so a
/// correction on a message ending in a space took the space with it.
void main() {
  late SentryCaptureHarness harness;

  setUp(() async {
    MatrixState.pangeaController = FakePangeaController();
    harness = SentryCaptureHarness();
    await harness.init();
  });

  tearDown(() => harness.close());

  test(
    'a check that returns after the learner typed on changes nothing',
    () async {
      var composer = 'te gusta patinar';
      final reply = Completer<Result<IGCResponseModel>>();
      final igc = _controller(() => composer, reply);

      final run = igc.fetchIGC(_request(composer));
      // The learner keeps typing while the check runs.
      composer = 'te gusta patinar? y a ti';
      reply.complete(
        Result.value(
          _response('te gusta patinar', [_span(0, 2, '¿Te', 'punct')]),
        ),
      );

      expect(await run, isFalse);
      await igc.acceptNormalizationMatches();

      // The choreographer writes `currentText` into the composer after every
      // automatic correction. "¿Te gusta patinar" here would erase "? y a ti".
      expect(igc.currentText, isNull);
      expect(igc.matches, isEmpty);
    },
  );

  // Negative control: without this, a controller that dropped every check
  // would pass the case above.
  test('a check of the text still in the composer is applied', () async {
    const composer = 'te gusta patinar?';
    final reply = Completer<Result<IGCResponseModel>>();
    final igc = _controller(() => composer, reply);

    final run = igc.fetchIGC(_request(composer));
    reply.complete(
      Result.value(_response(composer, [_span(0, 2, '¿Te', 'punct')])),
    );

    expect(await run, isTrue);
    await igc.acceptNormalizationMatches();

    expect(igc.currentText, '¿Te gusta patinar?');
  });

  test('a correction keeps the space the learner typed after it', () async {
    // Mobile keyboards end a word with a space, and the server trims it.
    const composer = 'te gusta patinar ';
    final reply = Completer<Result<IGCResponseModel>>();
    final igc = _controller(() => composer, reply);

    final run = igc.fetchIGC(_request(composer));
    reply.complete(
      Result.value(_response('te gusta patinar', [_span(0, 2, 'Te', 'cap')])),
    );

    expect(await run, isTrue);
    await igc.acceptNormalizationMatches();

    expect(igc.currentText, 'Te gusta patinar ');
  });

  test('a correction lands on its word after leading spaces', () async {
    const composer = '  hola';
    final reply = Completer<Result<IGCResponseModel>>();
    final igc = _controller(() => composer, reply);

    final run = igc.fetchIGC(_request(composer));
    reply.complete(
      Result.value(_response('hola', [_span(0, 4, 'Hola', 'cap')])),
    );

    expect(await run, isTrue);
    expect(igc.matches.single.updatedMatch.match.errorSpan, 'hola');
    await igc.acceptNormalizationMatches();

    expect(igc.currentText, '  Hola');
  });

  test('a response about some other text is dropped and reported', () async {
    const composer = 'hola';
    final reply = Completer<Result<IGCResponseModel>>();
    final igc = _controller(() => composer, reply);

    late Future<bool> run;
    final event = await harness.capture(() {
      run = igc.fetchIGC(_request(composer));
      reply.complete(
        Result.value(_response('adiós', [_span(0, 5, 'Adiós', 'cap')])),
      );
    });

    expect(await run, isFalse);
    expect(igc.currentText, isNull);
    expect(igc.matches, isEmpty);
    expect(event.throwable, isA<StateError>());
  });
}

/// A controller over a composer the test types into, whose one check is
/// answered when the test completes [reply].
IgcController _controller(
  String Function() composer,
  Completer<Result<IGCResponseModel>> reply,
) => IgcController(
  (_) {},
  () {},
  composerText: composer,
  fetch: (_) => reply.future,
);

IGCRequestModel _request(String text) => IGCRequestModel(
  fullText: text,
  enableIGC: true,
  enableIT: true,
  userId: '@learner:test',
  prevMessages: const [],
  cefr: 'A1',
  l1: 'en',
  l2: 'es',
);

/// A server-shaped response. Its `original_input` is the text the server
/// checked, which it trims. The text here is plain Latin, so code points and
/// grapheme clusters agree and offsets can be written directly.
IGCResponseModel _response(String checked, List<Map<String, dynamic>> spans) =>
    IGCResponseModel.fromJson({
      'original_input': checked,
      'full_text_correction': null,
      'matches': spans,
      ModelKey.userL1: 'en',
      ModelKey.userL2: 'es',
    });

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
