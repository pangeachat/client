import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:async/async.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart' hide Result;

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/world/activity_course_resolver.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import 'package:fluffychat/routes/world/world_map_pins_manager.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../courses/course_missions_fixtures.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// The course listing with the course's activity copies (Content Studio v2): a
/// member's read asks for them (`include_activity_copies`, `extra_lo_ids`),
/// the per-activity `family_ids` come back into the outline, and a Can-Do the
/// record added beyond the quest is shown from the listing's own missions.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('quest_listing_copies');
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
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
  });

  tearDown(() => QuestRepo.debugDisplayL1 = null);

  Map<String, dynamic> planEntry(
    String id, {
    required List<String> refs,
    List<String>? family,
  }) => {
    'plan': {
      'activity_id': id,
      'title': id,
      'user_id': '@teacher:test',
      'l2': 'es',
      'roles': [
        {'role_id': 'r1', 'name': 'r1'},
      ],
      'goals': [
        {
          'id': '$id-g1',
          'goal': 'g1',
          'role_ids': ['r1'],
        },
      ],
    },
    'version_id': 'v-$id',
    'learning_objective_refs': refs,
    'family_ids': ?family,
  };

  /// Serves the quest row (Can-Do `lo1` only) and the choreo listing [body],
  /// recording what each listing request asks for: its JSON body, since every
  /// read is a POST (#9864). A listing answers once [answerAfter] completes.
  Future<T> serving<T>(
    Map<String, dynamic> body,
    List<Map<String, dynamic>> listingRequests,
    Future<T> Function() run, {
    List<http.Request>? sent,
    Map<String, dynamic> Function(Map<String, dynamic> asked)? bodyFor,
    Future<void>? Function(Map<String, dynamic> asked)? answerAfter,
  }) => http.runWithClient(run, () {
    return MockClient((request) async {
      if (request.url.path.endsWith('/quests/q1/activities')) {
        expect(request.method, 'POST');
        final asked = jsonDecode(request.body) as Map<String, dynamic>;
        listingRequests.add(asked);
        sent?.add(request);
        await answerAfter?.call(asked);
        return http.Response(jsonEncode(bodyFor?.call(asked) ?? body), 200);
      }
      if (request.url.path.endsWith('/quest-plans/q1')) {
        return http.Response(
          jsonEncode({
            'id': 'q1',
            'req': {
              'target_language': 'es',
              'target_l1': 'en',
              'target_cefr': 'A1',
            },
            'res': {
              'name': 'Quest',
              'description': '',
              'learning_objective_sequence': [
                {'learning_objective': 'lo1'},
              ],
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });
  });

  Map<String, dynamic> listing() => {
    'missions': [
      {'lo_id': 'lo1', 'objective': 'Can order.'},
      {'lo_id': 'lo-added', 'objective': 'Can pay.'},
    ],
    'activities': [
      planEntry('a1', refs: ['lo1'], family: ['a1', 'c1']),
      planEntry('c1', refs: ['lo1'], family: ['a1', 'c1']),
      planEntry('p1', refs: ['lo-added']),
    ],
  };

  group('a course the learner has not joined (#9848)', () {
    CourseListRules listOf(List<String> ids) => CourseListRules(
      missions: CourseMissionsEvent.tryParse({
        'version': 1,
        'revision': 1,
        'missions': [
          {'lo_id': 'lo1', 'activity_ids': ids},
        ],
      }),
    );

    /// The server's rule for a non-member: the quest's own choice (`a1`), plus
    /// every activity the request names.
    Future<List<String>> shown(
      CourseListRules rules,
      List<http.Request> sent, {
      String? courseRoomId,
      List<Map<String, dynamic>>? asked,
    }) => serving(
      const {},
      asked ?? [],
      sent: sent,
      bodyFor: (request) {
        final ids = (request['activity_ids'] as List? ?? const [])
            .cast<String>();
        return {
          'missions': [
            {'lo_id': 'lo1', 'objective': 'Can order.'},
          ],
          'activities': [
            for (final id in {'a1', ...ids}) planEntry(id, refs: ['lo1']),
          ],
        };
      },
      () async {
        final outline = (await QuestRepo.outline(
          'q1',
          courseRoomId: courseRoomId,
          copyRevision: rules.revision,
          activityIds: rules.activityIds,
        )).result!.forRules(rules);
        return [for (final a in outline.groups.single.activities) a.activityId];
      },
    );

    test('its preview shows every activity its list names', () async {
      final sent = <http.Request>[];
      expect(await shown(listOf(['x1', 'a1', 'x2']), sent), ['x1', 'a1', 'x2']);
      expect(sent.single.method, 'POST');
    });

    test('two courses on one quest never share an answer', () async {
      final sent = <http.Request>[];
      expect(await shown(listOf(['x1']), sent), ['x1']);
      expect(await shown(listOf(['x2']), sent), ['x2']);
      expect(sent, hasLength(2));
    });

    test('a joined course asks with its room and the ids its list names; a '
        'plan with no course asks with neither (#9864)', () async {
      final asked = <Map<String, dynamic>>[];
      expect(
        await shown(
          listOf(['x1', 'a1']),
          [],
          courseRoomId: '!c:x',
          asked: asked,
        ),
        ['x1', 'a1'],
      );
      await shown(CourseListRules.none, [], asked: asked);
      expect(asked.first['course_room_id'], '!c:x');
      expect(asked.first['include_activity_copies'], isTrue);
      expect(asked.first['activity_ids'], unorderedEquals(['x1', 'a1']));
      expect(asked.last.keys, ['l1', 'defer_translation']);
    });

    test('its preview asks for and shows the Can-Dos its list added', () async {
      final rules = CourseListRules(
        missions: CourseMissionsEvent.tryParse({
          'version': 1,
          'revision': 1,
          'missions': [
            {
              'lo_id': 'lo1',
              'activity_ids': ['a1'],
            },
            {
              'lo_id': 'lo-added',
              'activity_ids': ['p1'],
            },
          ],
        }),
      );
      final sent = <http.Request>[];
      final outline = await serving(listing(), [], sent: sent, () async {
        return (await QuestRepo.outline(
          'q1',
          courseLoIds: rules.missions!.allLoIds,
          copyRevision: rules.revision,
          activityIds: rules.activityIds,
        )).result!;
      });
      final body = jsonDecode(sent.single.body) as Map<String, dynamic>;
      expect(body['extra_lo_ids'], ['lo-added']);
      expect(body.containsKey('course_room_id'), isFalse);
      final shown = outline.forRules(rules);
      expect(
        {
          for (final g in shown.groups)
            g.objective.id: g.activities.map((a) => a.activityId).toList(),
        },
        {
          'lo1': ['a1'],
          'lo-added': ['p1'],
        },
      );
    });

    test(
      'with no activities to name, it still asks for the added Can-Dos',
      () async {
        final requests = <Map<String, dynamic>>[];
        await serving(listing(), requests, () async {
          await QuestRepo.outline('q1', courseLoIds: {'lo1', 'lo-added'});
        });
        expect(requests.single['extra_lo_ids'], ['lo-added']);
        expect(requests.single.containsKey('include_activity_copies'), isFalse);
        expect(requests.single.containsKey('activity_ids'), isFalse);
      },
    );

    test(
      'two courses with different added Can-Dos never share an answer',
      () async {
        final sent = <http.Request>[];
        await serving(listing(), [], sent: sent, () async {
          await QuestRepo.outline(
            'q1',
            courseLoIds: {'lo1', 'lo-added'},
            activityIds: {'a1'},
          );
          await QuestRepo.outline(
            'q1',
            courseLoIds: {'lo1', 'lo-other'},
            activityIds: {'a1'},
          );
        });
        expect(
          [for (final r in sent) jsonDecode(r.body)['extra_lo_ids']],
          [
            ['lo-added'],
            ['lo-other'],
          ],
        );
      },
    );
  });

  group("a course's map", () {
    final placed = listing();
    for (final entry in placed['activities'] as List) {
      entry['plan']['coordinates'] = [2.35, 48.85];
    }
    test('shares the course page\'s one read of the listing', () async {
      final requests = <Map<String, dynamic>>[];
      final manager = WorldMapPinsManager();
      await serving(placed, requests, () async {
        await Future.wait([
          QuestRepo.outline('q1', courseRoomId: '!r'),
          manager.loadCourseScopedPins('q1', courseRoomId: '!r'),
        ]);
      });
      expect(requests, hasLength(1));
      expect(manager.focusPoints, isNotEmpty);
    });

    test('opened twice shows the course opened last, whichever is read '
        'first', () async {
      final reads = <String, Completer<Result<QuestOutline>>>{};
      QuestRepo.debugBuildOutline = (id, {courseRoomId}) =>
          (reads[courseRoomId!] = Completer()).future;
      addTearDown(() => QuestRepo.debugBuildOutline = null);
      const empty = QuestOutline(
        quest: QuestPlan(
          id: 'q1',
          name: '',
          description: '',
          targetLanguage: 'es',
          sequence: [],
        ),
        groups: [],
      );
      final manager = WorldMapPinsManager();

      final first = manager.loadCourseScopedPins('q1', courseRoomId: '!a');
      final last = manager.loadCourseScopedPins('q1', courseRoomId: '!b');
      reads['!b']!.complete(Result.value(empty));
      expect(await last, isTrue);
      reads['!a']!.complete(Result.value(empty));
      expect(await first, isFalse);
    });

    test('ranks from the course page\'s one read too', () async {
      final requests = <Map<String, dynamic>>[];
      final manager = WorldMapPinsManager();
      await serving(placed, requests, () async {
        await Future.wait([
          manager.ensureScopedCourseOutline(
            const CourseMapContext('q1'),
            courseRoomId: '!r',
          ),
          manager.loadCourseScopedPins('q1', courseRoomId: '!r'),
        ]);
      });
      expect(requests, hasLength(1));
    });

    test('keeps its pins while the server has asked us to wait', () async {
      addTearDown(QuestRepo.activityReadPause.reset);
      final requests = <Map<String, dynamic>>[];
      final manager = WorldMapPinsManager();
      await serving(placed, requests, () async {
        await manager.loadCourseScopedPins('q1', courseRoomId: '!r');
        final shown = manager.focusPoints;
        expect(shown, isNotEmpty);

        // Every course waits, not only the one that got the 429.
        QuestRepo.activityReadPause.recordFailure(
          PangeaHttpException(statusCode: 429, method: 'GET', path: '/choreo'),
        );
        await manager.loadCourseScopedPins('q1', courseRoomId: '!other');
        expect(manager.focusPoints, shown);
        expect(requests, hasLength(1));
      });
    });
  });

  group('extraLoIdsFor', () {
    test('keeps only Can-Dos the quest does not carry, in a stable order', () {
      expect(
        QuestRepo.extraLoIdsFor({'lo2', 'lo1', 'lo-b', 'lo-a'}, ['lo1', 'lo2']),
        ['lo-a', 'lo-b'],
      );
    });

    test('is empty when the quest carries every Can-Do', () {
      expect(QuestRepo.extraLoIdsFor({'lo1'}, ['lo1']), isEmpty);
    });
  });

  test('a member read asks with its room for copies, the added Can-Dos and '
      'every activity its list names', () async {
    final requests = <Map<String, dynamic>>[];
    await serving(listing(), requests, () async {
      await QuestRepo.outline(
        'q1',
        courseRoomId: '!room:test',
        courseLoIds: {'lo1', 'lo-added', 'lo-gone'},
        copyRevision: 4,
        activityIds: {'a1', 'p1'},
      );
    });
    expect(requests, hasLength(1));
    expect(requests.single, {
      'l1': 'en',
      'defer_translation': true,
      'course_room_id': '!room:test',
      'include_activity_copies': true,
      'extra_lo_ids': ['lo-added', 'lo-gone'],
      'activity_ids': ['a1', 'p1'],
    });
  });

  test('a course\'s read asks for every activity its list names, removed ones '
      'and those of removed Can-Dos included', () {
    final rules = CourseListRules(
      missions: CourseMissionsEvent.tryParse({
        'version': 1,
        'revision': 2,
        'missions': [
          {
            'lo_id': 'lo1',
            'activity_ids': ['a1'],
            'removed_activity_ids': ['a2'],
          },
        ],
        'removed_missions': [
          {
            'lo_id': 'lo-old',
            'activity_ids': ['o1'],
            'shown_count': 1,
          },
        ],
      }),
    );
    expect(rules.missions, isNotNull);
    expect(rules.activityIds, {'a1', 'a2', 'o1'});
  });

  test(
    'ids no read accepts are left out of it, so the course still reads',
    () async {
      final longest = 'y' * QuestRepo.maxIdLength;
      final requests = <Map<String, dynamic>>[];
      final outline = await serving(listing(), requests, () {
        return QuestRepo.outline(
          'q1',
          courseRoomId: '!room:test',
          courseLoIds: {'lo1', 'lo-added', ''},
          copyRevision: 1,
          activityIds: {'a1', '', '  ', longest, '${longest}y'},
        );
      });
      expect(outline.result, isNotNull);
      expect(requests.single['extra_lo_ids'], ['lo-added']);
      expect(requests.single['activity_ids'], ['a1', longest]);
    },
  );

  test('a new session counts toward the Can-Do its course added the activity '
      'to, which the quest never chose (#10087)', () async {
    final client = await getTestClient();
    addTearDown(client.dispose);
    final course = Room(
      id: '!course:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    putState(course, EventTypes.RoomCreate, {'type': RoomCreationTypes.mSpace});
    putPowerLevels(course);
    putState(
      course,
      PangeaEventTypes.coursePlan,
      CoursePlanEvent(uuid: 'q1', l2: 'es').toJson(),
    );
    putCopy(course, {
      'lo1': ['t1'],
    });

    final requests = <Map<String, dynamic>>[];
    final canDo = await serving(
      listing(),
      requests,
      () => ActivityCourseResolver.sessionCanDo('t1', course: course),
      // As choreo answers: an activity the quest did not choose comes back
      // only when the read asks for it.
      bodyFor: (asked) => {
        ...listing(),
        'activities': [
          ...listing()['activities'] as List,
          if ((asked['activity_ids'] as List?)?.contains('t1') ?? false)
            planEntry('t1', refs: ['lo1']),
        ],
      },
    );

    expect(canDo.asValue?.value, 'lo1');
    expect(requests.single['activity_ids'], ['t1']);
  });

  test('more activities than one read accepts are each asked for with every '
      'batch of Can-Dos, none dropped', () async {
    final extras = [
      for (var i = 0; i <= QuestRepo.extraLoIdsPerRead; i++) 'x$i',
    ];
    final ids = {
      for (var i = 0; i <= QuestRepo.activityIdsPerRead; i++) 'id$i',
    };
    final requests = <Map<String, dynamic>>[];
    await serving(listing(), requests, () async {
      await QuestRepo.outline(
        'q1',
        courseRoomId: '!room:test',
        courseLoIds: extras.toSet(),
        activityIds: ids,
      );
    });
    List<String> asked(Map<String, dynamic> r, String key) =>
        (r[key] as List).cast<String>();
    expect(requests, hasLength(4));
    for (final r in requests) {
      expect(asked(r, 'activity_ids').length, lessThanOrEqualTo(3000));
      expect(asked(r, 'extra_lo_ids').length, lessThanOrEqualTo(30));
    }
    // Each batch of Can-Dos goes with every activity.
    for (final batch in {for (final r in requests) asked(r, 'extra_lo_ids')}) {
      expect({
        for (final r in requests)
          if (listEquals(asked(r, 'extra_lo_ids'), batch))
            ...asked(r, 'activity_ids'),
      }, ids);
    }
  });

  test('a listing read with no answer fails once its time is up, and the '
      'next read asks again', () async {
    final limit = QuestRepo.listingReadTimeout;
    addTearDown(() {
      QuestRepo.listingReadTimeout = limit;
      QuestRepo.resetOutlineCacheForTest();
    });
    QuestRepo.listingReadTimeout = const Duration(milliseconds: 50);
    QuestRepo.resetOutlineCacheForTest();
    final requests = <Map<String, dynamic>>[];
    final never = Completer<void>();
    final unanswered = await serving(
      listing(),
      requests,
      () => QuestRepo.outline('q1', courseRoomId: '!room:test'),
      answerAfter: (_) => never.future,
    );
    expect(
      unanswered.asError?.error,
      isA<TimeoutException>().having(
        (e) => e.message,
        'message',
        allOf(startsWith('POST '), endsWith('/choreo/quests/q1/activities')),
      ),
    );
    // The failure is not kept: the next read asks again and is answered.
    final answered = await serving(
      listing(),
      requests,
      () => QuestRepo.outline('q1', courseRoomId: '!room:test'),
    );
    expect(answered.isValue, isTrue);
    expect(requests, hasLength(2));
  });

  test('more extra Can-Dos than one read accepts are read in batches and '
      'merged, none dropped', () async {
    final extras = [
      for (var i = 0; i < 40; i++) 'x${i.toString().padLeft(2, '0')}',
    ];
    final requests = <Map<String, dynamic>>[];
    // Each read answers only for the Can-Dos it was asked about.
    Map<String, dynamic> answer(Map<String, dynamic> request) {
      final asked = (request['extra_lo_ids'] as List? ?? const [])
          .cast<String>();
      return {
        'missions': [
          for (final id in asked) {'lo_id': id, 'objective': id},
        ],
        'activities': [
          for (final id in asked) planEntry('p-$id', refs: [id]),
        ],
      };
    }

    final outline = await serving(const {}, requests, () async {
      return (await QuestRepo.outline(
        'q1',
        courseRoomId: '!room:test',
        courseLoIds: extras.toSet(),
        copyRevision: 1,
      )).result!;
    }, bodyFor: answer);
    final asked = [
      for (final r in requests)
        (r['extra_lo_ids'] as List? ?? const []).cast<String>(),
    ];
    expect(asked.map((a) => a.length), [
      QuestRepo.extraLoIdsPerRead,
      40 - QuestRepo.extraLoIdsPerRead,
    ]);
    expect([...asked[0], ...asked[1]], extras);
    expect(
      outline.addedGroups.map((g) => g.objective.id).toSet(),
      extras.toSet(),
    );
    expect(
      outline.addedGroups
          .expand((g) => g.activities)
          .map((a) => a.activityId)
          .toSet(),
      {for (final id in extras) 'p-$id'},
    );
  });

  test('a read outside a course with no record asks for neither', () async {
    final requests = <Map<String, dynamic>>[];
    await serving(listing(), requests, () async {
      await QuestRepo.outline('q1');
    });
    expect(requests.single, {'l1': 'en', 'defer_translation': true});
  });

  test('a course with no record asks for no extras', () async {
    final requests = <Map<String, dynamic>>[];
    await serving(listing(), requests, () async {
      await QuestRepo.outline('q1', courseRoomId: '!room:test');
    });
    expect(requests.single['include_activity_copies'], isTrue);
    expect(requests.single.containsKey('extra_lo_ids'), isFalse);
  });

  test('family ids and the added Can-Do come back into the outline', () async {
    final requests = <Map<String, dynamic>>[];
    final outline = await serving(listing(), requests, () async {
      return (await QuestRepo.outline(
        'q1',
        courseRoomId: '!room:test',
        courseLoIds: {'lo1', 'lo-added'},
        copyRevision: 1,
      )).result!;
    });
    expect(outline.familyIdsByActivity, {
      'a1': ['a1', 'c1'],
      'c1': ['a1', 'c1'],
    });
    // The shared quest's own list is untouched by the added Can-Do.
    expect(outline.groups.map((g) => g.objective.id), ['lo1']);
    expect(outline.addedGroups.map((g) => g.objective.id), ['lo-added']);
    expect(outline.addedGroups.single.activities.map((a) => a.activityId), [
      'p1',
    ]);
  });

  test('forRules shows the record, not every listed copy, and the added '
      'Can-Do', () async {
    final requests = <Map<String, dynamic>>[];
    final outline = await serving(listing(), requests, () async {
      return (await QuestRepo.outline(
        'q1',
        courseRoomId: '!room:test',
        courseLoIds: {'lo1', 'lo-added'},
        copyRevision: 1,
      )).result!;
    });
    final copy = CourseMissionsEvent.tryParse({
      'version': 1,
      'revision': 1,
      'missions': [
        {
          'lo_id': 'lo1',
          'activity_ids': ['c1'],
          'removed_activity_ids': ['a1'],
        },
        {
          'lo_id': 'lo-added',
          'activity_ids': ['p1'],
        },
      ],
    })!;
    final shown = outline.forRules(CourseListRules(missions: copy));
    expect(
      {
        for (final g in shown.groups)
          g.objective.id: g.activities.map((a) => a.activityId).toList(),
      },
      {
        'lo1': ['c1'],
        'lo-added': ['p1'],
      },
    );
    expect(shown.quest.learningObjectiveIds, ['lo1', 'lo-added']);
    // The original is hidden but its stars still reach the copy.
    expect(shown.credit.canonicalOf('a1'), 'c1');
  });

  test('a read that waited asks in the language it is kept under', () async {
    final requests = <Map<String, dynamic>>[];
    await serving(listing(), requests, () async {
      final reads = [
        for (var i = 0; i <= QuestRepo.maxOutlineReads; i++)
          QuestRepo.outline('q1', courseRoomId: '!r$i'),
      ];
      QuestRepo.debugDisplayL1 = 'es';
      await Future.wait(reads);
    });
    expect({for (final request in requests) request['l1']}, {'en'});
  });

  test('a new record revision misses the cached listing', () async {
    final requests = <Map<String, dynamic>>[];
    await serving(listing(), requests, () async {
      await QuestRepo.outline('q1', courseRoomId: '!r', copyRevision: 1);
      await QuestRepo.outline('q1', courseRoomId: '!r', copyRevision: 1);
      expect(requests, hasLength(1));
      await QuestRepo.outline('q1', courseRoomId: '!r', copyRevision: 2);
      expect(requests, hasLength(2));
    });
  });
}
