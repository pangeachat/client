import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Client;
import 'package:provider/provider.dart';

import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/analytics_details_popup.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'fake_pangea_controller.dart';

/// #10363: a single word's page read and sorted the learner's whole vocabulary
/// before drawing a detail view that reads that one word itself, so every word
/// opened waited for all of them. A page now reads only what it draws.
///
/// The analytics service reports itself as still starting, so the page keeps
/// its spinner and the test sees only the page's own reads.
void main() {
  final word = ConstructIdentifier(
    lemma: 'casa',
    type: ConstructTypeEnum.vocab,
    category: 'noun',
  );

  late _CountingAnalytics analytics;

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
  }

  ConstructAnalyticsViewState page(WidgetTester tester) =>
      tester.state(find.byType(ConstructAnalyticsView));

  testWidgets('a single word does not read the whole vocabulary', (
    tester,
  ) async {
    await pump(tester, construct: word);

    expect(analytics.vocabularyReads, 0);
    expect(
      page(tester).loadingAnalytics,
      isFalse,
      reason: 'the page has nothing of its own to wait for',
    );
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

  @override
  bool get isInitializing => true;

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
