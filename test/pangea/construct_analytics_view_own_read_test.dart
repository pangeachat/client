import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' show Client;
import 'package:provider/provider.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/languages/language_constants.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/morphs/default_grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_repo.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_request.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_response.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/analytics_details_popup.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/construct_analytics_details/vocab_analytics_details_view.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// #10363: a single word's page read and sorted the learner's whole vocabulary
/// before drawing a detail view that reads that one word itself, so every word
/// opened waited for all of them. A page now reads only what it draws.
///
/// The analytics service starts out reporting itself as still starting, as it
/// is just after the app opens.
void main() {
  final word = ConstructIdentifier(
    lemma: 'casa',
    type: ConstructTypeEnum.vocab,
    category: 'noun',
  );

  late _CountingAnalytics analytics;

  // The page waits for the saved grammar labels to be readable, so the test
  // saves some before any page is built: reading them is then a matter of
  // microtasks, which a widget test's clock runs. The storage container
  // reaches for path_provider when it is built.
  TestWidgetsFlutterBinding.ensureInitialized();
  final tempDir = Directory.systemTemp.createTempSync('own_read_test');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  setUpAll(() async {
    MatrixState.pangeaController = FakePangeaController();
    await GetStorage.init('grammar_constructs_storage');
    // The pair the provider asks for under the shared test controller, which
    // reports no target language code.
    await GrammarConstructsRepo.instance.setCached(
      GrammarConstructsRequest(
        targetLanguage: LanguageKeys.defaultLanguage,
        userL1: 'en',
      ),
      GrammarConstructsResponse.fromJson(defaultGrammarConstructsResponse),
    );
  });

  setUp(() {
    analytics = _CountingAnalytics();
    MatrixState.pangeaController = FakePangeaController(
      userL2: LanguageModel(langCode: 'es', displayName: 'Spanish'),
    );
  });

  Future<void> pump(
    WidgetTester tester, {
    ConstructIdentifier? construct,
  }) async {
    await tester.pumpWidget(_app(analytics, construct));
    await tester.pump(_textLoad);
    // The page's own read, which starts when it is first built. It waits on
    // the label storage, which was opened outside the test's clock, so real
    // time has to pass once before the next frame sees its answer.
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }

  ConstructAnalyticsViewState page(WidgetTester tester) =>
      tester.state(find.byType(ConstructAnalyticsView));

  testWidgets('a single word does not read the whole vocabulary', (
    tester,
  ) async {
    await pump(tester, construct: word);

    expect(analytics.vocabularyReads, 0);
    expect(page(tester).loadingAnalytics, isFalse);
  });

  testWidgets('a word opened after start-up draws no spinner first', (
    tester,
  ) async {
    analytics.initializing = false;
    await tester.pumpWidget(_app(analytics, word));
    // One frame: the page is built in it, and nothing it waits on through a
    // future can have answered yet.
    await tester.pump(_textLoad);
    // The detail view's own content needs the whole app behind it and fails
    // to build here. Only that the page hands over to it is under test.
    tester.takeException();

    expect(find.byType(VocabDetailsView), findsOneWidget);
  });

  testWidgets('a word opened while analytics start is shown when they finish', (
    tester,
  ) async {
    await pump(tester, construct: word);
    expect(find.byType(VocabDetailsView), findsNothing);

    // What the service does when it finishes starting.
    analytics.initializing = false;
    analytics.updateDispatcher.sendEmptyAnalyticsUpdate();
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
    // The detail view's own content needs the whole app behind it and fails
    // to build here. Only that the page hands over to it is under test.
    tester.takeException();

    expect(find.byType(VocabDetailsView), findsOneWidget);
    expect(analytics.vocabularyReads, 0);
  });
}

/// Long enough for the app's text to load, which the page waits behind.
const _textLoad = Duration(milliseconds: 50);

/// The page under an app.
Widget _app(AnalyticsDataService analytics, ConstructIdentifier? construct) =>
    Provider<MatrixState>.value(
      value: _FakeMatrixState(analytics),
      child: MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: ConstructAnalyticsView(
          view: ConstructTypeEnum.vocab,
          construct: construct,
          closeButton: const SizedBox.shrink(),
        ),
      ),
    );

class _FakeMatrixState implements MatrixState {
  _FakeMatrixState(this.analyticsDataService);

  @override
  final AnalyticsDataService analyticsDataService;

  @override
  final Client client = _FakeClient();

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_FakeMatrixState';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeClient implements Client {
  @override
  String? get userID => '@learner:example.org';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _CountingAnalytics implements AnalyticsDataService {
  int vocabularyReads = 0;

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  bool initializing = true;

  @override
  bool get isInitializing => initializing;

  /// Never answers: the detail view's own read is not what is tested here.
  @override
  Future<ConstructUses> getConstructUse(
    ConstructIdentifier id,
    String language,
  ) => Completer<ConstructUses>().future;

  @override
  int numConstructs(ConstructTypeEnum type) => 0;

  @override
  Future<Map<ConstructIdentifier, ConstructUses>> getAggregatedConstructs(
    ConstructTypeEnum type,
    String language,
  ) async {
    vocabularyReads++;
    return {};
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
