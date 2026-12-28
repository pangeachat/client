import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/course_filter_row.dart';
import 'package:fluffychat/routes/courses/course_level_filter.dart';
import 'package:fluffychat/routes/courses/course_search_controller.dart';
import 'package:fluffychat/routes/courses/new_course_search_controller.dart';
import 'package:fluffychat/routes/courses/public_course_search_controller.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';

/// The course lists' level filter (#9409): Start my own asks the catalog for
/// one level and otherwise lists lowest level first; Browse narrows the pages
/// it fetches, since its catalog does not filter by level.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  final tempDir = Directory.systemTemp.createTempSync('course_level_filter');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (methodCall) async => tempDir.path,
      );

  setUpAll(() async {
    MatrixState.pangeaController = FakePangeaController(
      accessToken: 'test-token',
    );
    dotenv.testLoad(mergeWith: {'CMS_API': 'https://cms.test'});
    await GetStorage.init('env_override');
    await GetStorage.init('quest_removed_storage');
  });

  setUp(() async {
    await GetStorage('quest_removed_storage').erase();
    QuestRepo.removedQuests = QuestRepo.newRemovedQuestsCache();
  });

  Map<String, dynamic> quest(String id, String level) => {
    'id': id,
    'req': {'target_language': 'es', 'target_l1': 'en', 'target_cefr': level},
    'res': {
      'name': id,
      'description': '',
      'learning_objective_sequence': [
        {'id': 'lo-1'},
      ],
    },
  };

  http.Response page(List<Map<String, dynamic>> docs, {bool more = false}) =>
      http.Response(
        jsonEncode({
          'docs': docs,
          'totalDocs': docs.length,
          'limit': 10,
          'page': 1,
          'totalPages': 1,
          'hasNextPage': more,
          'hasPrevPage': false,
        }),
        200,
      );

  Future<Client> matrixClient(
    String name, {
    List<Map<String, dynamic>> publicCourses = const [],
  }) async {
    final client = Client(
      name,
      httpClient: MockClient(
        (request) async => http.Response(
          jsonEncode({'chunk': publicCourses, 'next_batch': null}),
          200,
        ),
      ),
      database: await MatrixSdkDatabase.init(
        name,
        database: await databaseFactoryFfi.openDatabase(':memory:'),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    client.homeserver = Uri.parse('https://matrix.test');
    client.bearerToken = 'syt_test';
    return client;
  }

  Future<void> settled(CourseSearchController<dynamic> controller) async {
    for (var i = 0; i < 100 && controller.loadingMore.value; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(controller.loadingMore.value, isFalse, reason: 'load never ended');
  }

  group('Start my own', () {
    /// A catalog that answers the level clauses and the sort the way the CMS
    /// does: levels compare by their code, so `PREA1` sorts after `C2`.
    final catalog = [
      quest('c2', 'C2'),
      quest('pre', 'PREA1'),
      quest('b2-new', 'B2'),
      quest('a1', 'A1'),
      quest('b2-old', 'B2'),
    ];
    late List<String> queries;

    MockClient cms() => MockClient((request) async {
      final query = Uri.decodeFull(request.url.query);
      queries.add(query);
      final only = RegExp(
        r'\[req\.target_cefr\]\[equals\]=(\w+)',
      ).firstMatch(query)?.group(1);
      final except = RegExp(
        r'\[req\.target_cefr\]\[not_equals\]=(\w+)',
      ).firstMatch(query)?.group(1);
      final docs = catalog.where((q) {
        final level = (q['req'] as Map)['target_cefr'];
        return (only == null || level == only) && level != except;
      }).toList();
      if (query.contains('sort=req.target_cefr')) {
        docs.sort(
          (a, b) => ((a['req'] as Map)['target_cefr'] as String).compareTo(
            (b['req'] as Map)['target_cefr'] as String,
          ),
        );
      }
      return page(docs);
    });

    List<String> shown(NewCourseSearchController controller) =>
        controller.loadedCourses.map((c) => c.uuid).toList();

    setUp(() => queries = []);

    test('every level lists lowest first, Pre-A1 before A1', () async {
      await http.runWithClient(() async {
        final controller = NewCourseSearchController(
          client: await matrixClient('own-all-levels'),
        );
        controller.initCourseSearch();
        await settled(controller);
        expect(shown(controller), ['pre', 'a1', 'b2-new', 'b2-old', 'c2']);
        expect(controller.fullyLoaded, isTrue);
        controller.disposeCourseSearch();
      }, cms);
    });

    test('a picked level asks the catalog for that level only', () async {
      await http.runWithClient(() async {
        final controller = NewCourseSearchController(
          client: await matrixClient('own-one-level'),
        )..levelFilter.value = LanguageLevelTypeEnum.b2;
        controller.initCourseSearch();
        await settled(controller);
        expect(shown(controller), ['b2-new', 'b2-old']);
        expect(queries, hasLength(1));
        expect(queries.single, contains('[req.target_cefr][equals]=B2'));

        controller.setLevelFilter(null);
        await settled(controller);
        expect(shown(controller), ['pre', 'a1', 'b2-new', 'b2-old', 'c2']);
        controller.disposeCourseSearch();
      }, cms);
    });

    test(
      'a level with no courses is not reported as a broken catalog',
      () async {
        await http.runWithClient(() async {
          final controller = NewCourseSearchController(
            client: await matrixClient('own-empty-level'),
          )..levelFilter.value = LanguageLevelTypeEnum.c1;
          controller.initCourseSearch();
          await settled(controller);
          expect(shown(controller), isEmpty);
          expect(controller.fullyLoaded, isTrue);
          expect(controller.emptyResultIsUnexpected, isFalse);
          controller.disposeCourseSearch();
        }, cms);
      },
    );
  });

  group('Start my own, paged', () {
    /// Two courses a page, so each phase of the read spans pages.
    final catalog = [
      quest('pre-1', 'PREA1'),
      quest('pre-2', 'PREA1'),
      quest('pre-3', 'PREA1'),
      quest('a1-1', 'A1'),
      quest('a1-2', 'A1'),
      quest('b2-1', 'B2'),
    ];
    var failOtherLevels = false;

    MockClient cms() => MockClient((request) async {
      final query = Uri.decodeFull(request.url.query);
      final preA1 = query.contains('[req.target_cefr][equals]=PREA1');
      if (!preA1 && failOtherLevels) return http.Response('down', 500);
      final docs = catalog
          .where((q) => ((q['req'] as Map)['target_cefr'] == 'PREA1') == preA1)
          .toList();
      final pageNumber = int.parse(
        RegExp(r'(?:^|&)page=(\d+)').firstMatch(query)!.group(1)!,
      );
      final start = (pageNumber - 1) * 2;
      return page(
        docs.skip(start).take(2).toList(),
        more: start + 2 < docs.length,
      );
    });

    Future<List<String>> loadAll(NewCourseSearchController controller) async {
      for (var i = 0; i < 10 && !controller.fullyLoaded; i++) {
        controller.loadMore();
        await settled(controller);
      }
      return controller.loadedCourses.map((c) => c.uuid).toList();
    }

    setUp(() => failOtherLevels = false);

    test('both phases page through without a gap or a repeat', () async {
      await http.runWithClient(() async {
        final controller = NewCourseSearchController(
          client: await matrixClient('own-paged'),
        );
        controller.initCourseSearch();
        await settled(controller);
        expect(await loadAll(controller), [
          'pre-1',
          'pre-2',
          'pre-3',
          'a1-1',
          'a1-2',
          'b2-1',
        ]);
        controller.disposeCourseSearch();
      }, cms);
    });

    test('a failure after Pre-A1 retries the other levels only', () async {
      await http.runWithClient(() async {
        failOtherLevels = true;
        final controller = NewCourseSearchController(
          client: await matrixClient('own-paged-failure'),
        );
        controller.initCourseSearch();
        await settled(controller);
        for (var i = 0; i < 3; i++) {
          controller.loadMore();
          await settled(controller);
        }
        expect(controller.fullyLoaded, isFalse);

        failOtherLevels = false;
        expect(await loadAll(controller), [
          'pre-1',
          'pre-2',
          'pre-3',
          'a1-1',
          'a1-2',
          'b2-1',
        ]);
        controller.disposeCourseSearch();
      }, cms);
    });
  });

  group('Browse', () {
    Map<String, dynamic> course(String level) => {
      'room_id': '!$level',
      'name': level,
      'num_joined_members': 1,
      'world_readable': false,
      'guest_can_join': false,
      'join_rule': 'public',
      'course_id': level,
    };

    /// Each course's quest id is its level.
    MockClient cms() => MockClient((request) async {
      final ids = RegExp(
        r'where\[id\]\[in\]\[\d+\]=([^&]+)',
      ).allMatches(Uri.decodeFull(request.url.query)).map((m) => m.group(1)!);
      return page(ids.map((id) => quest(id, id)).toList());
    });

    test('a picked level narrows the fetched courses', () async {
      await http.runWithClient(() async {
        final controller = PublicCourseSearchController(
          client: await matrixClient(
            'browse-level',
            publicCourses: [course('A1'), course('B2'), course('PREA1')],
          ),
        );
        List<String> shown() =>
            controller.loadedCourses.map((c) => c.room.roomId).toList();

        controller.initCourseSearch();
        await settled(controller);
        expect(shown(), unorderedEquals(['!A1', '!B2', '!PREA1']));

        controller.setLevelFilter(LanguageLevelTypeEnum.b2);
        await settled(controller);
        expect(shown(), ['!B2']);

        controller.setLevelFilter(LanguageLevelTypeEnum.c1);
        await settled(controller);
        expect(shown(), isEmpty);
        expect(controller.emptyResultIsUnexpected, isFalse);

        controller.setLevelFilter(null);
        await settled(controller);
        expect(shown(), unorderedEquals(['!A1', '!B2', '!PREA1']));
        controller.disposeCourseSearch();
      }, cms);
    });
  });

  group('CourseLevelFilter', () {
    Future<void> pump(
      WidgetTester tester,
      LanguageLevelTypeEnum? value,
      ValueChanged<LanguageLevelTypeEnum?> onChanged,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: Center(
              child: CourseLevelFilter(value: value, onChanged: onChanged),
            ),
          ),
        ),
      );
      // The localizations load a frame after the first pump.
      await tester.pumpAndSettle();
    }

    testWidgets('reads "All levels" and offers every level by name', (
      tester,
    ) async {
      LanguageLevelTypeEnum? picked;
      await pump(tester, null, (level) => picked = level);
      expect(find.text('All levels'), findsOneWidget);

      await tester.tap(find.text('All levels'));
      await tester.pumpAndSettle();
      for (final name in [
        'Novice Low (Pre A1)',
        'Novice Mid (A1)',
        'Novice High (A2)',
        'Intermediate Mid (B1)',
        'Advanced Low (B2)',
        'Advanced Mid (C1)',
        'Superior (C2)',
      ]) {
        expect(find.text(name), findsOneWidget);
      }

      await tester.tap(find.text('Advanced Low (B2)'));
      await tester.pumpAndSettle();
      expect(picked, LanguageLevelTypeEnum.b2);
    });

    testWidgets('a picked level reads as its short code and can be cleared', (
      tester,
    ) async {
      LanguageLevelTypeEnum? picked = LanguageLevelTypeEnum.b2;
      await pump(tester, picked, (level) => picked = level);
      expect(find.text('B2'), findsOneWidget);
      expect(find.bySemanticsLabel('CEFR level: B2'), findsOneWidget);

      await tester.tap(find.text('B2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('All levels'));
      await tester.pumpAndSettle();
      expect(picked, isNull);
    });
  });

  group('CourseFilterRow', () {
    Future<void> pumpRow(
      WidgetTester tester, {
      required double width,
      double textScale = 1,
      LanguageLevelTypeEnum? pickedLevel,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                // The list's own side padding is 12 each side.
                width: width - 24,
                child: CourseFilterRow(
                  languageOrSearch: const SizedBox(
                    key: ValueKey('language'),
                    height: 48,
                  ),
                  level: pickedLevel,
                  onLevelChanged: (_) {},
                  searchToggle: IconButton(
                    icon: const Icon(Icons.search),
                    onPressed: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final language = find.byKey(const ValueKey('language'));
    final level = find.byType(CourseLevelFilter);

    testWidgets('the level menu sits beside the language filter', (
      tester,
    ) async {
      // The test font is about twice as wide as the app's, so its one-line
      // widths are wider than a phone; the app's own are checked on screen.
      for (final width in [460.0, 520.0]) {
        await pumpRow(tester, width: width);
        expect(
          tester.getCenter(level).dy,
          closeTo(tester.getCenter(language).dy, 2),
          reason: 'at $width',
        );
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('at large text it drops to its own line, the language whole', (
      tester,
    ) async {
      for (final (width, scale) in [(375.0, 2.0), (375.0, 3.0), (320.0, 1.3)]) {
        await pumpRow(tester, width: width, textScale: scale);
        expect(
          tester.getTopLeft(level).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(language).dy),
          reason: 'at $width, ${scale}x',
        );
        expect(tester.getSize(language).width, greaterThan(width - 24 - 110));
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('a label wider than the panel wraps inside it', (tester) async {
      // In the test font "All levels" at 3x is wider than a 320 phone, as a
      // long translation is in the app's font.
      await pumpRow(tester, width: 320, textScale: 3);
      expect(tester.takeException(), isNull);
      expect(tester.getSize(level).width, lessThanOrEqualTo(320 - 24));
    });

    testWidgets('picking a level never moves the row between layouts', (
      tester,
    ) async {
      // A layout change would rebuild the pill and drop the focus its
      // closing menu hands back. The short "B2" must not buy a one-line row
      // that "All levels" does not fit.
      for (final width in [320.0, 375.0, 430.0, 460.0]) {
        await pumpRow(tester, width: width);
        final stacked =
            tester.getTopLeft(level).dy >= tester.getBottomLeft(language).dy;
        await pumpRow(
          tester,
          width: width,
          pickedLevel: LanguageLevelTypeEnum.b2,
        );
        expect(
          tester.getTopLeft(level).dy >= tester.getBottomLeft(language).dy,
          stacked,
          reason: 'at $width',
        );
      }
    });
  });
}
