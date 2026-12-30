import 'package:flutter/foundation.dart';

import 'package:async/async.dart';
import 'package:http/http.dart' show Response;

import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/network/urls.dart';
import 'package:fluffychat/pangea/common/utils/base_repo.dart';
import 'package:fluffychat/pangea/common/utils/memory_repo_cache.dart';
import 'package:fluffychat/routes/chat/events/models/language_detection_model.dart';
import 'package:fluffychat/routes/chat/events/models/pangea_token_model.dart';
import 'package:fluffychat/routes/chat/events/repo/token_api_models.dart';

/// In-memory cached tokenization (`POST /tokenize`).
/// `persist: false` — short-lived per-message token results aren't worth
/// keeping across restarts.
class TokensRepo extends BaseRepo<TokensRequestModel, TokensResponseModel> {
  TokensRepo._internal()
    : super(
        cache: MemoryRepoCache<TokensResponseModel>(),
        responseFromJson: TokensResponseModel.fromJson,
        cacheDuration: const Duration(minutes: 10),
      );

  static final TokensRepo _instance = TokensRepo._internal();
  static TokensRepo get instance => _instance;

  /// Empty text has nothing to tokenize, and choreo refuses it with a 422 the
  /// severity table reads as a client bug — which it is. Answered here, where
  /// every caller routes through, rather than at each call site
  /// (CLIENT-EBS, #9071).
  @override
  Future<Result<TokensResponseModel>> get(
    TokensRequestModel request, {
    bool forceRefresh = false,
  }) {
    if (request.fullText.trim().isEmpty) {
      return Future.value(
        Result.value(
          TokensResponseModel(
            tokens: const [],
            lang: request.langCode ?? LanguageKeys.unknownLanguage,
            detections: const [],
          ),
        ),
      );
    }
    // The server tokenizes at most [maxFullTextChars] in one request; a
    // longer text (a call's whole transcript) is sent in pieces.
    if (request.fullText.runes.length > maxFullTextChars) {
      return getInPieces(
        request,
        (piece) => super.get(piece, forceRefresh: forceRefresh),
      );
    }
    return super.get(request, forceRefresh: forceRefresh);
  }

  /// The most characters (code points, as the server counts them) the
  /// tokenizer takes in one request: the server's rule, not ours.
  static const maxFullTextChars = 1000;

  /// Tokenizes [request]'s text in pieces of at most [maxFullTextChars], cut
  /// at a space (never mid-word), the way the server cuts a transcript for
  /// its own tokenizer, and joins the tokens with their offsets on the whole
  /// text. A piece that fails costs only its own tokens; only when every
  /// piece fails is the result an error.
  @visibleForTesting
  static Future<Result<TokensResponseModel>> getInPieces(
    TokensRequestModel request,
    Future<Result<TokensResponseModel>> Function(TokensRequestModel piece)
    tokenize, {
    int maxChars = maxFullTextChars,
  }) async {
    final tokens = <PangeaToken>[];
    final detections = <LanguageDetectionModel>[];
    String? lang;
    Object? firstError;
    var answered = false;
    for (final piece in pieces(request.fullText, maxChars: maxChars)) {
      final res = await tokenize(
        TokensRequestModel(
          fullText: piece.text,
          langCode: request.langCode,
          senderL1: request.senderL1,
          senderL2: request.senderL2,
          mock: request.mock,
        ),
      );
      final value = res.asValue?.value;
      if (value == null) {
        firstError ??= res.asError?.error ?? StateError('No tokens');
        continue;
      }
      answered = true;
      // The first piece that answered names the text's language.
      lang ??= value.lang;
      detections.addAll(value.detections);
      for (final token in value.tokens) {
        // A copy: the piece's own result may be cached and must keep its
        // own offsets.
        final shifted = PangeaToken.fromJson(token.toJson());
        shifted.text.offset += piece.start;
        tokens.add(shifted);
      }
    }
    if (!answered && firstError != null) return Result.error(firstError);
    return Result.value(
      TokensResponseModel(
        tokens: tokens,
        lang: lang ?? request.langCode ?? LanguageKeys.unknownLanguage,
        detections: detections,
      ),
    );
  }

  /// [text] cut into pieces of at most [maxChars] code points, at the last
  /// space in reach where there is one; each with its start, in code points,
  /// on the whole text. Whitespace-only pieces are left out.
  @visibleForTesting
  static List<({int start, String text})> pieces(
    String text, {
    int maxChars = maxFullTextChars,
  }) {
    final runes = text.runes.toList();
    final out = <({int start, String text})>[];
    var start = 0;
    while (start < runes.length) {
      var end = start + maxChars < runes.length
          ? start + maxChars
          : runes.length;
      if (end < runes.length) {
        final space = runes.lastIndexOf(0x20, end - 1);
        if (space > start) end = space + 1;
      }
      final piece = String.fromCharCodes(runes.sublist(start, end));
      if (piece.trim().isNotEmpty) out.add((start: start, text: piece));
      start = end;
    }
    return out;
  }

  @override
  Future<Response> fetch(Requests req, TokensRequestModel request) =>
      req.post(url: PApiUrls.tokenize, body: request.toJson());
}
