import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/pangea/common/utils/repo_cache_item.dart';
import 'package:fluffychat/pangea/morphs/default_grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_provider.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_repo.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_request.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_response.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';

/// #10363: once the saved grammar labels passed a day old, every surface that
/// reads them waited for the server, although older labels were on the device.
/// The Vocabulary and Grammar panels showed a full-panel spinner for that
/// wait. Saved labels of any age are now returned at once and refreshed
/// behind; only a device with none waits.
///
/// Drives the real provider and repo singleton behind a mock backend.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Before the singleton is touched: its persistent cache builds a GetStorage
  // container on construction, which reaches for path_provider at once.
  final tempDir = Directory.systemTemp.createTempSync('grammar_saved_first');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  final repo = GrammarConstructsRepo.instance;
  // The pair the provider asks for when the learner has no target language,
  // which is what the shared test controller reports.
  final request = GrammarConstructsRequest(
    targetLanguage: LanguageKeys.defaultLanguage,
    userL1: 'en',
  );

  setUpAll(() async {
    MatrixState.pangeaController = FakePangeaController(
      accessToken: 'test-token',
    );
    // The request URL reads the choreo host from dotenv.
    dotenv.testLoad(mergeWith: {'CHOREO_API': 'https://choreo.test'});
    await GetStorage.init('env_override');
    await GetStorage.init('grammar_constructs_storage');
  });

  setUp(() => repo.clearCache());

  /// The built-in labels for the test's pair, with [title] on the first
  /// feature so a test can tell which copy it was given.
  GrammarConstructsResponse labels(String title) {
    final base = GrammarConstructsResponse.fromJson(
      defaultGrammarConstructsResponse,
    ).copyWith(targetLanguage: request.targetLanguage, userL1: request.userL1);
    return base.copyWith(
      features: [
        base.features.first.copyWith(title: title),
        ...base.features.skip(1),
      ],
    );
  }

  // Bytes, because the labels hold text outside Latin-1.
  http.Response serverLabels() => http.Response.bytes(
    utf8.encode(jsonEncode(labels('server').toJson())),
    200,
  );

  Future<void> save(String title, {required Duration age}) => repo.cache.set(
    request.storageKey,
    RepoCacheItem(
      timestamp: DateTime.now().subtract(age),
      response: labels(title),
    ),
  );

  Future<String> shownTitle() async =>
      (await GrammarConstructsProvider.fetchFeaturesAndTags())
          .features
          .first
          .feature
          .title;

  /// The same title through the per-feature lookup the pages read, which
  /// remembers what it found.
  String? lookedUpTitle() => GrammarConstructsProvider.getFeature(
    feature: labels('').features.first.value,
  )?.title;

  test('saved labels past a day old are returned without waiting for the '
      'server, and refreshed behind', () async {
    await save('saved', age: const Duration(days: 2));

    final serverAnswer = Completer<http.Response>();
    var sent = 0;
    await http.runWithClient(
      () async {
        // The server has not answered: a read that waited for it would hang
        // here until the test timed out.
        expect(await shownTitle(), 'saved');
        expect(lookedUpTitle(), 'saved');
        await pumpEventQueue();
        expect(sent, 1, reason: 'the refresh still runs, behind the read');

        serverAnswer.complete(serverLabels());
        await pumpEventQueue();
        expect(await shownTitle(), 'server');
        expect(
          lookedUpTitle(),
          'server',
          reason: 'a title already looked up must not outlive the refresh',
        );
      },
      () => MockClient((_) {
        sent++;
        return serverAnswer.future;
      }),
    );
  });

  test('fresh saved labels send no request', () async {
    await save('saved', age: const Duration(hours: 1));

    var sent = 0;
    await http.runWithClient(
      () async {
        expect(await shownTitle(), 'saved');
        await pumpEventQueue();
      },
      () => MockClient((_) async {
        sent++;
        return http.Response('{}', 500);
      }),
    );
    expect(sent, 0);
  });

  test('a device with no saved labels waits for the server', () async {
    await http.runWithClient(
      () async => expect(await shownTitle(), 'server'),
      () => MockClient((_) async => serverLabels()),
    );
  });
}
