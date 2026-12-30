import 'package:async/async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/repo/token_api_models.dart';
import 'package:fluffychat/routes/chat/events/repo/tokens_repo.dart';

/// A call's whole transcript runs past the tokenizer's 1,000-character rule
/// for one request: it is tokenized in pieces cut at a space, the tokens come
/// back with their offsets on the whole text, and a refused piece costs only
/// its own tokens.
void main() {
  // One "word" token per whitespace-separated word of [text], offsets in code
  // points from the start of [text], as the server answers.
  TokensResponseModel tokenizeWords(String text) {
    final tokens = <PangeaToken>[];
    final runes = text.runes.toList();
    var i = 0;
    while (i < runes.length) {
      if (runes[i] == 0x20) {
        i++;
        continue;
      }
      var j = i;
      while (j < runes.length && runes[j] != 0x20) {
        j++;
      }
      final word = String.fromCharCodes(runes.sublist(i, j));
      tokens.add(
        PangeaToken.fromJson({
          'text': {'content': word, 'offset': i},
          'lemma': {'text': word, 'save_vocab': true, 'form': word},
          'pos': 'NOUN',
          'morph': <String, dynamic>{},
        }),
      );
      i = j;
    }
    return TokensResponseModel(tokens: tokens, lang: 'en', detections: []);
  }

  // About 2,500 characters, as many short segments joined by spaces.
  final transcript = List.generate(
    120,
    (i) => 'segment number $i said here.',
  ).join(' ');

  TokensRequestModel request() => TokensRequestModel(
    fullText: transcript,
    langCode: 'en',
    senderL1: 'es',
    senderL2: 'en',
  );

  test('a long transcript is tokenized in pieces under the limit, never cut '
      'mid-word, with every token at its offset on the whole text', () async {
    expect(transcript.length, greaterThan(2400));
    final sent = <String>[];
    final res = await TokensRepo.getInPieces(request(), (piece) async {
      sent.add(piece.fullText);
      return Result.value(tokenizeWords(piece.fullText));
    });
    expect(sent.length, greaterThan(2));
    for (final piece in sent) {
      expect(piece.runes.length, lessThanOrEqualTo(1000));
    }
    expect(sent.join(), transcript, reason: 'no character lost or repeated');

    final tokens = res.asValue!.value.tokens;
    final words = transcript.split(' ');
    expect(tokens.map((t) => t.text.content), words);
    for (final token in tokens) {
      expect(
        transcript.substring(
          token.text.offset,
          token.text.offset + token.text.content.length,
        ),
        token.text.content,
      );
    }
  });

  test('a refused piece still leaves every other piece\'s tokens', () async {
    var n = 0;
    final res = await TokensRepo.getInPieces(request(), (piece) async {
      if (n++ == 1) return Result.error(Exception('refused'));
      return Result.value(tokenizeWords(piece.fullText));
    });
    final tokens = res.asValue!.value.tokens;
    expect(tokens, isNotEmpty);
    expect(tokens.length, lessThan(transcript.split(' ').length));
    for (final token in tokens) {
      expect(
        transcript.substring(
          token.text.offset,
          token.text.offset + token.text.content.length,
        ),
        token.text.content,
      );
    }
  });
}
