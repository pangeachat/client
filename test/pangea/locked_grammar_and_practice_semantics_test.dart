import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/features/analytics/construct_identifier.dart';
import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics/construct_use_model.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/morphs/grammar_constructs_response.dart';
import 'package:fluffychat/pangea/morphs/morph_features_and_tags.dart';
import 'package:fluffychat/pangea/morphs/morph_features_enum.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/analytics_details_popup.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/morph_analytics_list_view.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'contrast_ratio.dart';
import 'one_node_control.dart';

/// #10336 — a locked grammar chip and the locked Practice button showed their
/// state only as a drawn padlock, so a screen reader announced them as
/// ordinary buttons. Each now says "locked" in its name; Practice also gives
/// the reason as its hint, and its label is held to 4.5:1 because the button
/// still answers a press.
void main() {
  // A chip asks which homeserver this is (the support account sees every chip
  // unlocked), and that reads the environment-override box.
  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('locked_semantics');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init(Environment.appConfigurationStorageName);
    dotenv.testLoad(mergeWith: {'SYNAPSE_URL': 'https://matrix.example.org'});
  });

  ThemeData themeFor(Brightness brightness) => ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: ColorScheme.fromSeed(
      brightness: brightness,
      seedColor: const Color(0xFF8560E0),
      dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
    ),
    extensions: [PangeaColors.of(brightness)],
  );

  Future<L10n> pump(
    WidgetTester tester,
    Widget child, {
    _FakeAnalytics? analytics,
  }) async {
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(analytics ?? _FakeAnalytics()),
        child: MaterialApp(
          theme: themeFor(Brightness.light),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(Scaffold)));
  }

  group('grammar chip', () {
    // A feature with no icon image, so an unlocked chip loads nothing.
    const tag = GrammarTag(
      value: 'unlisted',
      title: 'Noun',
      description: '',
      display: true,
      example: '',
      sequencePosition: 1.0,
    );

    MorphTagChip chip({ConstructUses? uses}) => MorphTagChip(
      feature: MorphFeaturesEnum.Foreign,
      tag: tag,
      constructAnalytics: uses,
      onTap: () {},
    );

    testWidgets('a locked chip is one button named "<title>, locked"', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final l10n = await pump(tester, chip());

      expectOneNodeControl(tester, l10n.lockedItemLabel('Noun'));
      expect(find.bySemanticsLabel('Noun'), findsNothing);
      semantics.dispose();
    });

    testWidgets('an unlocked chip is named by its title alone', (tester) async {
      final semantics = tester.ensureSemantics();
      final used = ConstructUses(
        constructType: ConstructTypeEnum.morph,
        lemma: tag.value,
        category: MorphFeaturesEnum.Foreign.name,
        uses: [
          OneConstructUse(
            useType: ConstructUseTypeEnum.wa,
            lemma: tag.value,
            constructType: ConstructTypeEnum.morph,
            category: MorphFeaturesEnum.Foreign,
            form: 'Haus',
            xp: 3,
            metadata: ConstructUseMetaData(
              roomId: '!r:x',
              timeStamp: DateTime.utc(2026, 12, 1),
            ),
          ),
        ],
      );
      final l10n = await pump(tester, chip(uses: used));

      expectOneNodeControl(tester, 'Noun');
      expect(find.bySemanticsLabel(l10n.lockedItemLabel('Noun')), findsNothing);
      semantics.dispose();
    });
  });

  group('grammar box', () {
    const noun = GrammarTag(
      value: 'unlisted',
      title: 'Noun',
      description: '',
      display: true,
      example: '',
      sequencePosition: 1.0,
    );
    final featureTags = MorphFeatureTags(
      feature: GrammarFeature(
        value: MorphFeaturesEnum.Foreign.name,
        title: 'Foreign',
        tags: const [noun],
      ),
      tags: const [noun],
    );
    // As the Grammar panel builds it: the chips share one focus group.
    final box = RovingFocusGroup(
      ids: [for (final id in featureTags.constructIds) id.storageKey],
      child: MorphFeatureBox(language: 'de', featureTags: featureTags),
    );

    testWidgets('a chip is not called locked before its uses are read', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final uses = Completer<Map<ConstructIdentifier, ConstructUses>>();
      final l10n = await pump(
        tester,
        box,
        analytics: _FakeAnalytics(constructUses: () => uses.future),
      );
      final locked = l10n.lockedItemLabel('Noun');

      expectOneNodeControl(tester, 'Noun');
      expect(find.bySemanticsLabel(locked), findsNothing);

      // Read, and the learner has never used it: now it is locked.
      uses.complete({});
      await tester.pumpAndSettle();
      expectOneNodeControl(tester, locked);
      semantics.dispose();
    });

    testWidgets('a chip whose uses could not be read is not called locked', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final l10n = await pump(
        tester,
        box,
        analytics: _FakeAnalytics(
          constructUses: () => Future.error(StateError('read failed')),
        ),
      );

      expectOneNodeControl(tester, 'Noun');
      expect(find.bySemanticsLabel(l10n.lockedItemLabel('Noun')), findsNothing);
      semantics.dispose();
    });
  });

  group('Practice button', () {
    for (final view in ConstructTypeEnum.values) {
      testWidgets('locked ${view.name}: named as locked, with the reason', (
        tester,
      ) async {
        final semantics = tester.ensureSemantics();
        final l10n = await pump(
          tester,
          AnalyticsPracticeButton(view: view),
          analytics: _FakeAnalytics(
            constructs: AnalyticsPracticeButton.minConstructsToPractice - 1,
          ),
        );
        final name = l10n.lockedItemLabel(
          view == ConstructTypeEnum.vocab
              ? l10n.practiceVocab
              : l10n.practiceGrammar,
        );

        expectOneNodeControl(tester, name);
        expect(
          tester.getSemantics(find.bySemanticsLabel(name)).hint,
          l10n.notEnoughToPractice,
        );

        // Still pressable: the press says why, as before.
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        expect(find.text(l10n.notEnoughToPractice), findsOneWidget);
        semantics.dispose();
      });
    }

    testWidgets('available: plain name, no hint', (tester) async {
      final semantics = tester.ensureSemantics();
      final l10n = await pump(
        tester,
        const AnalyticsPracticeButton(view: ConstructTypeEnum.morph),
        analytics: _FakeAnalytics(
          constructs: AnalyticsPracticeButton.minConstructsToPractice,
        ),
      );

      expectOneNodeControl(tester, l10n.practiceGrammar);
      expect(
        tester.getSemantics(find.bySemanticsLabel(l10n.practiceGrammar)).hint,
        isEmpty,
      );
      semantics.dispose();
    });

    testWidgets('still loading: not announced as locked', (tester) async {
      final semantics = tester.ensureSemantics();
      final l10n = await pump(
        tester,
        const AnalyticsPracticeButton(view: ConstructTypeEnum.vocab),
        analytics: _FakeAnalytics(initializing: true),
      );

      expectOneNodeControl(tester, l10n.practiceVocab);
      semantics.dispose();
    });

    for (final brightness in Brightness.values) {
      test('unavailable label clears 4.5:1 in ${brightness.name} mode', () {
        final scheme = themeFor(brightness).colorScheme;
        final ink = AnalyticsPracticeButton.unavailableInk(scheme);
        for (final fill in [
          AnalyticsPracticeButton.lockedFill(scheme),
          AnalyticsPracticeButton.loadingFill(scheme),
        ]) {
          expect(contrastRatio(ink, fill), greaterThanOrEqualTo(4.5));
        }
      });
    }
  });
}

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

class _FakeAnalytics implements AnalyticsDataService {
  _FakeAnalytics({
    this.constructs = 0,
    this.initializing = false,
    Future<Map<ConstructIdentifier, ConstructUses>> Function()? constructUses,
  }) : _constructUses = constructUses ?? (() async => {});

  final int constructs;
  final bool initializing;
  final Future<Map<ConstructIdentifier, ConstructUses>> Function()
  _constructUses;

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  Future<Map<ConstructIdentifier, ConstructUses>> getConstructUses(
    List<ConstructIdentifier> ids,
    String language,
  ) => _constructUses();

  @override
  bool get isInitializing => initializing;

  @override
  int numConstructs(ConstructTypeEnum type) => constructs;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
