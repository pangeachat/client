import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_language_lock.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_model.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/utils/async_state.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/courses/add_course_tile_content.dart';
import 'package:fluffychat/routes/courses/course_language_filter.dart';
import 'package:fluffychat/routes/courses/course_search_controller.dart';
import 'package:fluffychat/routes/courses/course_search_view.dart';
import 'package:fluffychat/routes/courses/new_course_search_controller.dart';
import '../get_test_client.dart';
import 'course_missions_fixtures.dart';

/// "Change course" keeps a course with students in its language (#10258).
void main() {
  const self = '@test:fakeServer.notExisting';
  const coTeacher = '@coteacher:fakeServer.notExisting';
  const student = '@student:fakeServer.notExisting';
  const bot = '@bot:fakeServer.notExisting';
  // The one room id the fake homeserver accepts state writes for.
  const spaceId = '!1234:fakeServer.notExisting';

  late _MembersServer server;
  late Client client;

  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // The bot's name is read through the environment override's storage.
    final tempDir = await Directory.systemTemp.createTemp('language_lock');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init(Environment.appConfigurationStorageName);
  });

  setUp(() async {
    dotenv.testLoad(mergeWith: {'BOT_NAME': bot});
    server = _MembersServer();
    client = await getTestClient(httpClient: server);
    FakeMatrixApi.calledEndpoints.clear();
    resetCanDoListSavesForTest();
  });
  tearDown(() {
    resetCanDoListSavesForTest();
    client.dispose();
  });

  /// A course in [language] whose admins are [self] and [coTeacher].
  /// [members] maps every other member to their membership. The member list
  /// is complete on the device unless [membersUnloaded].
  Room course({
    String? language = 'fr',
    Map<String, Membership> members = const {},
    bool membersUnloaded = false,
  }) {
    final all = {self: Membership.join, coTeacher: Membership.join, ...members};
    int count(Membership m) => all.values.where((v) => v == m).length;
    final room = Room(
      id: spaceId,
      client: client,
      membership: Membership.join,
      summary: RoomSummary.fromJson({
        'm.joined_member_count':
            count(Membership.join) + (membersUnloaded ? 1 : 0),
        'm.invited_member_count': count(Membership.invite),
      }),
    );
    putState(room, EventTypes.RoomPowerLevels, {
      'users': {self: 100, coTeacher: 100},
      'events': {'m.space.child': 0},
    }, sender: self);
    putState(room, PangeaEventTypes.coursePlan, {
      ...CoursePlanEvent(uuid: 'q1', l2: language).toJson(),
    }, sender: self);
    for (final member in all.entries) {
      room.setState(
        Event(
          type: EventTypes.RoomMember,
          content: {'membership': member.value.name},
          stateKey: member.key,
          senderId: member.key,
          eventId: '\$member_${member.key}',
          originServerTs: DateTime.utc(2026, 12, 1),
          room: room,
        ),
      );
    }
    client.rooms.add(room);
    return room;
  }

  List<String> planWrites() => [
    for (final k in FakeMatrixApi.calledEndpoints.keys)
      if (k.contains('/state/${PangeaEventTypes.coursePlan}')) k,
  ];

  group('lockedCourseLanguage', () {
    test('a course with a joined student is held to its language', () async {
      final room = course(members: {student: Membership.join});
      expect((await room.lockedCourseLanguage())?.langCode, 'fr');
    });

    test('admins and the bot are not students', () async {
      final room = course(members: {bot: Membership.join});
      expect(await room.lockedCourseLanguage(), isNull);
    });

    test('an invited or knocking student has not joined', () async {
      final room = course(
        members: {
          student: Membership.invite,
          '@other:fakeServer.notExisting': Membership.knock,
        },
      );
      expect(await room.lockedCourseLanguage(), isNull);
    });

    test('a course with no language recorded is not held', () async {
      final room = course(language: null, members: {student: Membership.join});
      expect(await room.lockedCourseLanguage(), isNull);
    });

    test('a member list that cannot be loaded is not read as '
        '"no students"', () async {
      final room = course(membersUnloaded: true);
      await expectLater(room.lockedCourseLanguage(), throwsA(anything));
    });
  });

  group('addCourseToSpace', () {
    test('refuses a plan in another language once a student has joined, '
        'and writes nothing', () async {
      final room = course(members: {student: Membership.join});
      await expectLater(
        room.addCourseToSpace('q2', targetLanguage: 'es'),
        throwsA(
          isA<CourseLanguageLockedException>()
              .having((e) => e.roomId, 'roomId', spaceId)
              .having((e) => e.courseLanguage, 'courseLanguage', 'fr')
              .having((e) => e.planLanguage, 'planLanguage', 'es'),
        ),
      );
      expect(planWrites(), isEmpty);
      expect(FakeMatrixApi.calledEndpoints.keys, isEmpty);
    });

    test('a regional variant of the course language is the same '
        'language', () async {
      final room = course(members: {student: Membership.join});
      await room.checkCourseLanguageAllows('fr-CA');
    });

    test('a course with no students may change language', () async {
      final room = course();
      await room.checkCourseLanguageAllows('es');
    });

    test('a plan in the course language does not load the members', () async {
      final room = course(membersUnloaded: true);
      await room.checkCourseLanguageAllows('fr');
      expect(server.memberReads, 0);
    });
  });

  group('Change course search', () {
    // One entry per catalog read. A load makes two: the Pre-A1 courses, then
    // the other levels (#9409).
    late List<String?> searched;

    NewCourseSearchController search({String? spaceId}) {
      searched = [];
      return NewCourseSearchController(
        client: client,
        spaceId: spaceId,
        searchPlans: ({required filter, page = 1}) async {
          searched.add(filter.targetLanguage?.langCodeShort);
          return (quests: <CoursePlanModel>[], hasNextPage: false);
        },
      );
    }

    final spanish = LanguageModel(langCode: 'es', displayName: 'Spanish');

    test('a course with a student is searched in its own language from the '
        'first load', () async {
      course(members: {student: Membership.join});
      final controller = search(spaceId: spaceId)
        ..targetLanguageFilter.value = spanish;
      await controller.loadMore();
      expect(searched.toSet(), {'fr'});
      expect(controller.lockedTargetLanguage.value?.langCode, 'fr');
      controller.disposeCourseSearch();
    });

    test('a course with no students keeps the chosen filter', () async {
      course();
      final controller = search(spaceId: spaceId)
        ..targetLanguageFilter.value = spanish;
      await controller.loadMore();
      expect(searched.toSet(), {'es'});
      expect(controller.lockedTargetLanguage.value, isNull);
      controller.disposeCourseSearch();
    });

    test('creating a course holds nothing', () async {
      course(members: {student: Membership.join});
      final controller = search()..targetLanguageFilter.value = spanish;
      await controller.loadMore();
      expect(searched.toSet(), {'es'});
      expect(controller.lockedTargetLanguage.value, isNull);
      controller.disposeCourseSearch();
    });

    test('a member list that fails to load shows the error, searches '
        'nothing, and is read again on Try again', () async {
      course(membersUnloaded: true);
      final controller = search(spaceId: spaceId);
      await controller.loadMore();
      expect(controller.filteredCoursesLoader.value, isA<AsyncError>());
      expect(searched, isEmpty);
      expect(server.memberReads, 1);

      await controller.loadMore();
      expect(searched, isEmpty);
      expect(server.memberReads, 2);
      controller.disposeCourseSearch();
    });

    test('a filter changed while the members load still ends held', () async {
      course(members: {student: Membership.join});
      final controller = search(spaceId: spaceId);
      final first = controller.loadMore();
      controller.setTargetLanguageFilter(spanish);
      await first;
      await pumpEventQueue();
      expect(controller.lockedTargetLanguage.value?.langCode, 'fr');
      expect(controller.targetLanguageFilter.value?.langCode, 'fr');
      expect(searched, isNot(contains('es')));
      controller.disposeCourseSearch();
    });
  });

  testWidgets('a held search shows its language in place of the filter', (
    tester,
  ) async {
    final held = _Search()
      ..lockTargetLanguage(
        LanguageModel(langCode: 'fr', displayName: 'French'),
      );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: CourseSearchView<String>(
          title: 'Add a course plan',
          actions: null,
          closeButton: null,
          notFoundMessage: '',
          notFoundButtonLabel: '',
          labelText: '',
          courseSearch: held,
        ),
      ),
    );
    // The localisations load over a few frames; the list's spinner never
    // settles.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CourseLanguageFilter), findsNothing);
    expect(find.textContaining('only French plans are shown'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    held.disposeCourseSearch();
  });

  testWidgets('on a short screen the search row scrolls away with the results '
      'in place of overflowing', (tester) async {
    // A phone held sideways leaves the sheet about this much room.
    tester.view.physicalSize = const Size(400, 120);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final held = _Search()
      ..lockTargetLanguage(
        LanguageModel(langCode: 'fr', displayName: 'French'),
      );
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: CourseSearchView<String>(
          title: 'Add a course plan',
          actions: null,
          closeButton: null,
          notFoundMessage: '',
          notFoundButtonLabel: '',
          labelText: '',
          courseSearch: held,
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    final notice = find.textContaining('only French plans are shown');
    expect(notice, findsOneWidget);
    // Scrolled away, the row must stay in the semantics tree: on web the
    // search field's input otherwise leaves the page and loses its text.
    expect(
      find.ancestor(
        of: find.byIcon(Icons.search),
        matching: find.byType(SliverEnsureSemantics),
      ),
      findsOneWidget,
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -200));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(notice, findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    held.disposeCourseSearch();
  });

  group('a search held to one language', () {
    final french = LanguageModel(langCode: 'fr', displayName: 'French');
    final spanish = LanguageModel(langCode: 'es', displayName: 'Spanish');

    test('keeps its language whatever the filter is set to', () {
      final search = _Search()..targetLanguageFilter.value = spanish;
      search.lockTargetLanguage(french);
      expect(search.lockedTargetLanguage.value, french);
      expect(search.targetLanguageFilter.value, french);

      search.setTargetLanguageFilter(spanish);
      search.setTargetLanguageFilter(null);
      expect(search.targetLanguageFilter.value, french);
      expect(search.reloads, 0);
      search.disposeCourseSearch();
    });
  });
}

/// A homeserver whose member list cannot be read.
class _MembersServer extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  int memberReads = 0;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (request.url.path.endsWith('/members')) {
      memberReads++;
      return Future.value(
        http.StreamedResponse(
          Stream.value(
            utf8.encode(jsonEncode({'errcode': 'M_UNKNOWN', 'error': 'down'})),
          ),
          500,
          headers: {'content-type': 'application/json'},
        ),
      );
    }
    return _matrix.send(request);
  }
}

class _Search extends CourseSearchController<String> {
  _Search() : super(getCourseName: (c) => c);

  int reloads = 0;

  @override
  void reset() => reloads++;

  @override
  AddCourseTileContent courseToTileContent(String course) =>
      throw UnimplementedError();

  @override
  void onSelect(String course, BuildContext context) {}

  @override
  void onNotFound(BuildContext context) {}

  @override
  Future<void> fetchAndAppend(int generation) async {}
}
