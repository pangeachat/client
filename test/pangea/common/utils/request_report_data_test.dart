import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' hide BaseRequest, BaseResponse;
import 'package:http/testing.dart';

import 'package:fluffychat/pangea/common/network/requests.dart';
import 'package:fluffychat/pangea/common/utils/base_repo.dart';
import 'package:fluffychat/pangea/common/utils/base_request.dart';
import 'package:fluffychat/pangea/common/utils/base_response.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/pangea/common/utils/memory_repo_cache.dart';
import 'package:fluffychat/pangea/common/utils/report_data.dart';
import 'package:fluffychat/routes/chat/events/repo/language_detection_request.dart';
import '../../sentry_capture_harness.dart';

/// #10191: a failed request reported its whole body to Sentry, so a
/// writing-assistance, tokenize or language-detection failure carried the
/// message the learner wrote. A report holds ids, codes and lengths, never
/// learner text (sentry.instructions.md, Capture conventions).

const _secret = 'my secret sentence about my weekend';

class _Req extends BaseRequest {
  @override
  String get storageKey => 'fixed-key';

  @override
  Map<String, dynamic> toJson() => {
    'full_text': _secret,
    'user_l1': 'en',
    'user_l2': 'es',
    'user_id': '@learner:pangea.chat',
    'enable_igc': true,
    'offset': 3,
    'prev_messages': [
      {'content': _secret, 'sender': 'bot'},
    ],
    'tokens': [
      {
        'text': {'content': _secret, 'offset': 0},
        'pos': 'NOUN',
      },
    ],
    'mock': null,
  };
}

class _Resp extends BaseResponse {
  @override
  Map<String, dynamic> toJson() => const {};
}

/// Answers every call with a 500, the CLIENT-EF0 shape.
class _FailingRepo extends BaseRepo<_Req, _Resp> {
  _FailingRepo()
    : super(
        cache: MemoryRepoCache<_Resp>(),
        responseFromJson: (_) => _Resp(),
        cacheDuration: const Duration(minutes: 1),
      );

  @override
  Requests createRequests() => Requests(accessToken: 'test-token');

  @override
  Future<Response> fetch(Requests req, _Req request) => runWithClient(
    () => req.post(
      url: 'https://api.pangea.chat/choreo/grammar_v2',
      body: request.toJson(),
      enrichBody: false,
    ),
    () => MockClient((_) async => Response('{"detail": "boom"}', 500)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ReportData.scrub', () {
    final scrubbed = ReportData.scrub(_Req().toJson());

    test('holds no learner text anywhere', () {
      expect(jsonEncode(scrubbed), isNot(contains(_secret)));
    });

    test('keeps the length of each text it removes', () {
      expect(scrubbed['full_text'], '<redacted, ${_secret.length} chars>');
    });

    test('keeps language codes, ids, flags, numbers and nulls', () {
      expect(scrubbed['user_l1'], 'en');
      expect(scrubbed['user_l2'], 'es');
      expect(scrubbed['user_id'], '@learner:pangea.chat');
      expect(scrubbed['enable_igc'], true);
      expect(scrubbed['offset'], 3);
      expect(scrubbed.containsKey('mock'), isTrue);
      expect(scrubbed['mock'], isNull);
    });

    test('keeps the shape of nested maps and lists', () {
      final token = (scrubbed['tokens'] as List).single as Map;
      expect(token['pos'], 'NOUN');
      expect((token['text'] as Map)['offset'], 0);
      final prev = (scrubbed['prev_messages'] as List).single as Map;
      expect(prev['content'], '<redacted, ${_secret.length} chars>');
    });

    test('keeps what a chat event is and who sent it, not what it says', () {
      final event = ReportData.scrub({
        'type': 'm.room.message',
        'sender': '@learner:pangea.chat',
        'event_id': r'$event',
        'content': {
          'msgtype': 'm.text',
          'body': _secret,
          'm.new_content': {'msgtype': 'm.text', 'body': _secret},
        },
      });
      expect(event['type'], 'm.room.message');
      expect(event['sender'], '@learner:pangea.chat');
      expect(event['event_id'], r'$event');
      expect((event['content'] as Map)['msgtype'], 'm.text');
      expect(jsonEncode(event), isNot(contains(_secret)));
    });

    test('redacts a text in a list with no key to vouch for it', () {
      expect(
        ReportData.scrub({
          'words': [_secret],
        })['words'],
        ['<redacted, ${_secret.length} chars>'],
      );
    });
  });

  test('a request reports its body scrubbed by default', () {
    final report = LanguageDetectionRequest(
      text: _secret,
      senderl1: 'en',
      senderl2: 'es',
    ).toReportData();
    expect(report, {
      'full_text': '<redacted, ${_secret.length} chars>',
      'sender_l1': 'en',
      'sender_l2': 'es',
    });
  });

  group('a failed BaseRepo request', () {
    final harness = SentryCaptureHarness();
    setUp(harness.init);
    tearDown(() async {
      ErrorHandler.resetReportedOnceKeysForTest();
      await harness.close();
    });

    test('reaches Sentry without the learner text', () async {
      final event = await harness.capture(() => _FailingRepo().get(_Req()));
      final crumbs = jsonEncode(
        event.breadcrumbs?.map((b) => b.toJson()).toList(),
      );
      expect(crumbs, isNot(contains(_secret)));
      expect(crumbs, contains('"user_l1":"en"'));
      expect(crumbs, contains('<redacted, ${_secret.length} chars>'));
      expect(jsonEncode(event.toJson()), isNot(contains(_secret)));
    });
  });
}
