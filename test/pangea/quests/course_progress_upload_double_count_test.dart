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
import 'package:matrix/matrix.dart' hide Result;
import 'package:package_info_plus/package_info_plus.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/analytics/construct_use_type_enum.dart';
import 'package:fluffychat/features/analytics/constructs_event.dart';
import 'package:fluffychat/features/analytics/constructs_model.dart';
import 'package:fluffychat/features/analytics/goal_record.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_database.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_service.dart';
import 'package:fluffychat/features/analytics_data/unfinished_upload.dart';
import 'package:fluffychat/features/connection_status/connection_status_controller.dart';
import 'package:fluffychat/features/course_plans/courses/course_plan_event.dart';
import 'package:fluffychat/features/dosage/dosage_audio_buffer.dart';
import 'package:fluffychat/features/dosage/dosage_engagement_tracker.dart';
import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/quests/mission_xp_cache.dart';
import 'package:fluffychat/features/quests/models/learning_objective_model.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/chat_details/teacher_mode_model.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_room_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../analytics_data/analytics_fixtures.dart';
import '../courses/course_missions_fixtures.dart';
import '../get_test_client.dart';

const _questId = 'quest-1';
const _missionId = 'lo-1';
const _activityId = 'activity-1';
const _courseRoomId = '!course:fakeServer.notExisting';
// FakeMatrixApi answers state writes for this room only.
const _analyticsRoomId = '!1234:fakeServer.notExisting';

/// The course progress record around an analytics upload (#9932,
/// ADMIN-DASH-API-1W). From the moment an upload's server copy is stored until
/// its sent batches are cleared, the store holds those uses twice. The Mission
/// XP read in between counted them twice, the check after the upload posted
/// that to the teacher dashboard, and the next read posted the lower, true
/// figure.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final tempDir = Directory.systemTemp.createTempSync('progress_upload');
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tempDir.path,
      );

  final es = LanguageModel(langCode: testLang, displayName: 'Spanish');
  final cache = MissionXpCache.instance;
  late Client client;
  late Room analyticsRoom;
  late _UploadServer server;
  late _StoreDataService data;
  late AnalyticsUpdateService service;
  var storeCount = 0;

  setUpAll(() async {
    await GetStorage.init('activity_plan_storage');
    await GetStorage.init('env_override');
    dotenv.testLoad();
    PackageInfo.setMockInitialValues(
      appName: 'Pangea Chat',
      packageName: 'com.talktolearn.chat',
      version: '5.0.18',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  /// The Mission's word practised three times outside any session, 2 XP each,
  /// waiting on the device for the next upload.
  setUp(() async {
    server = _UploadServer();
    client = await getTestClient(httpClient: server);
    FakeMatrixApi.calledEndpoints.clear();
    QuestRepo.resetOutlineCacheForTest();
    QuestRepo.debugDisplayL1 = 'en';
    QuestRepo.debugBuildOutline = (id, {courseRoomId}) async =>
        Result.value(_outline());
    _registerCourse(client);
    analyticsRoom = _registerAnalyticsRoom(client);

    data = _StoreDataService(
      await freshDatabase(name: 'progress_upload_${storeCount++}'),
      analyticsRoom,
    );
    await data.database.updateLocalAnalytics(
      usesFor('casa', count: 3, xpEach: 2),
      testLang,
    );
    MatrixState.pangeaController = _Controller(
      _Users(es, client),
      _Matrix(data),
    );
    cache.ensureWired();
    await cache.refresh();
    expect(cache.practiceXpByLemma, {'casa': 6});

    service = AnalyticsUpdateService(
      data,
      tracker: DosageEngagementTracker(),
      audioBuffer: DosageAudioBuffer(),
      connectionStatus: ValueNotifier(ConnectionStatus.connected),
    );
    // What the sync controller does with an upload's server copy: store it and
    // announce it, at which the Mission XP is read again, before the upload
    // goes on to clear the sent batches.
    server.onAccepted = (eventId, uses) async {
      await data.storeServerCopy(eventId, uses);
      await cache.refresh();
      expect(cache.practiceXpByLemma, {
        'casa': 12,
      }, reason: 'the store holds the sent uses twice until they are cleared');
      await server.duringUpload?.call();
      server.syncServerCopy(client, eventId);
    };
  });

  tearDown(() async {
    cache.clear();
    QuestRepo.debugBuildOutline = null;
    QuestRepo.debugDisplayL1 = null;
    QuestRepo.resetOutlineCacheForTest();
    await client.dispose();
  });

  /// The Mission's entry in each course progress record written, in order.
  List<Map> postedEntries() => [
    for (final entry in FakeMatrixApi.calledEndpoints.entries)
      if (entry.key.contains('/state/${PangeaEventTypes.courseProgress}'))
        for (final body in entry.value)
          (_decoded(body)['can_dos'] as Map)[_missionId] as Map,
  ];

  /// The XP of the Mission in each course progress record written, in order.
  List<int> postedXp() => [
    for (final entry in postedEntries()) entry['xp'] as int,
  ];

  /// Whether each record written shows the Mission complete, in order.
  List<bool> postedCompleted() => [
    for (final entry in postedEntries()) entry['completed'] as bool,
  ];

  /// Every course progress check asked for so far has ended. The turns let the
  /// cache announce an XP change, which starts a check; the check itself waits
  /// on the local store, which no number of turns is sure to cover.
  Future<void> checksDone() async {
    await pumpEventQueue();
    await service.courseProgressIdle;
  }

  test('the check after an upload posts its uses once', () async {
    await service.sendLocalAnalyticsToAnalyticsRoom();
    await checksDone();

    expect(server.sends, 1);
    expect(await data.getLocalUseBatches(testLang), isEmpty);
    expect(postedXp(), [6]);
  });

  // client#10367: a word's XP limit counts from its first use, so XP read
  // from part of the history is too high, and a kept best never comes down.
  test('nothing is posted from a history still loading', () async {
    data.historyComplete = false;

    await service.sendLocalAnalyticsToAnalyticsRoom();
    await checksDone();

    expect(server.sends, 1);
    expect(postedXp(), isEmpty);
  });

  test('the Can-Do meters count an upload\'s uses once', () async {
    await service.sendLocalAnalyticsToAnalyticsRoom();

    expect(cache.practiceXpByLemma, {'casa': 6});
    await checksDone();
  });

  test('a read in flight when the batches are cleared is read again', () async {
    // A read that has the doubled uses in hand and has not published them.
    server.duringUpload = () async {
      data.holdRead = Completer<void>();
      data.readHeld = Completer<void>();
      unawaited(cache.refresh());
      await data.readHeld!.future;
    };

    await service.sendLocalAnalyticsToAnalyticsRoom();

    expect(cache.practiceXpByLemma, {'casa': 6});
    await checksDone();
    expect(postedXp(), [6]);
  });

  // client#9698: XP from a session still running comes off if the learner
  // leaves it before the next upload, and the record is what keeps a Mission
  // complete, so a Mission is recorded as soon as the XP completes it.
  group('as the XP moves between uploads', () {
    /// The course's Missions complete at 10 XP, and the app has started and
    /// checked the course once its XP was read.
    Future<void> started() async {
      final course = client.getRoomById(_courseRoomId)!;
      course.setState(
        _stateEvent(
          course,
          type: PangeaEventTypes.teacherMode,
          content: const TeacherModeModel(
            enabled: true,
            xpToCompleteObjective: 10,
          ).toJson(),
        ),
      );
      service.start();
      addTearDown(service.dispose);
      await checksDone();
      expect(postedXp(), [6]);
    }

    Future<void> practise(int count) async {
      await data.database.updateLocalAnalytics(
        usesFor('casa', count: count, xpEach: 2),
        testLang,
      );
      await cache.refresh();
      await checksDone();
    }

    test('a Mission completed is recorded at once', () async {
      await started();
      await practise(3);

      expect(postedXp(), [6, 12]);
      expect(postedCompleted(), [false, true]);
    });

    test('XP that completes nothing waits for the upload', () async {
      await started();
      await practise(1);

      expect(postedXp(), [6]);
    });
  });

  test('a check asked for during an upload waits for it to end', () async {
    server.duringUpload = () async {
      unawaited(service.updateCourseProgress());
      await pumpEventQueue();
    };

    await service.sendLocalAnalyticsToAnalyticsRoom();
    await checksDone();

    expect(postedXp(), [6]);
  });
}

Map<String, dynamic> _decoded(Object? body) =>
    (body is String ? jsonDecode(body) : body) as Map<String, dynamic>;

Event _stateEvent(
  Room room, {
  required String type,
  required Map<String, dynamic> content,
}) => Event(
  type: type,
  content: content,
  stateKey: '',
  senderId: testUserId,
  eventId: '\$$type',
  originServerTs: DateTime.utc(2026, 10, 1, 12),
  room: room,
);

void _registerCourse(Client client) {
  final space = Room(
    id: _courseRoomId,
    client: client,
    membership: Membership.join,
  );
  space.setState(
    _stateEvent(
      space,
      type: EventTypes.RoomCreate,
      content: {'type': RoomCreationTypes.mSpace},
    ),
  );
  space.setState(
    _stateEvent(
      space,
      type: PangeaEventTypes.coursePlan,
      content: CoursePlanEvent(uuid: _questId, l2: testLang).toJson(),
    ),
  );
  giveCourseItsList(space, {_missionId: []});
  client.rooms.add(space);
}

Room _registerAnalyticsRoom(Client client) {
  final room = Room(
    id: _analyticsRoomId,
    client: client,
    membership: Membership.join,
  );
  room.setState(
    _stateEvent(
      room,
      type: EventTypes.RoomCreate,
      content: {'type': PangeaRoomTypes.analytics, ModelKey.langCode: testLang},
    ),
  );
  client.rooms.add(room);
  return room;
}

/// A course whose one Mission lists one activity, with `casa` in its vocab.
QuestOutline _outline() => QuestOutline(
  quest: const QuestPlan(
    id: _questId,
    name: 'Quest',
    description: '',
    targetLanguage: testLang,
    sequence: [
      QuestObjectiveStep(
        objective: LearningObjective(id: _missionId, objective: 'm'),
        wasMinted: false,
      ),
    ],
  ),
  groups: [
    QuestObjectiveGroup(
      objective: const LearningObjective(id: _missionId, objective: 'm'),
      activities: [
        QuestActivity(
          activityId: _activityId,
          plan: ActivityPlanModel(
            req: ActivityPlanRequest(
              topic: 'food',
              mode: 'Roleplay',
              objective: 'order food',
              media: MediaEnum.nan,
              cefrLevel: LanguageLevelTypeEnum.a1,
              languageOfInstructions: 'en',
              targetLanguage: testLang,
              numberOfParticipants: 2,
            ),
            title: 'At the market',
            learningObjective: 'order food',
            instructions: 'i',
            vocab: [Vocab(lemma: 'casa', pos: 'noun')],
            activityId: _activityId,
            roles: const {},
          ),
        ),
      ],
    ),
  ],
);

/// A homeserver that accepts every analytics send and answers everything else
/// as [FakeMatrixApi] does.
class _UploadServer extends http.BaseClient {
  final FakeMatrixApi _fallback = FakeMatrixApi();
  int sends = 0;

  /// Runs once a send is accepted, before it returns: syncs the server copy.
  Future<void> Function(String eventId, List<OneConstructUse> uses)? onAccepted;

  /// Runs while the store holds the sent uses twice.
  Future<void> Function()? duringUpload;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final isConstructSend =
        request.method == 'PUT' &&
        request.url.path.contains('/send/${PangeaEventTypes.construct}/');
    if (!isConstructSend) return _fallback.send(request);

    sends++;
    final eventId = '\$construct$sends';
    final content = jsonDecode((request as http.Request).body);
    await onAccepted?.call(
      eventId,
      ConstructAnalyticsModel.fromJson(content as Map<String, dynamic>).uses,
    );
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({'event_id': eventId}))),
      200,
      headers: {'content-type': 'application/json'},
    );
  }

  void syncServerCopy(Client client, String eventId) => client.onSync.add(
    SyncUpdate(
      nextBatch: 'next',
      rooms: RoomsUpdate(
        join: {
          _analyticsRoomId: JoinedRoomUpdate(
            timeline: TimelineUpdate(
              events: [
                MatrixEvent(
                  type: PangeaEventTypes.construct,
                  content: {},
                  senderId: testUserId,
                  eventId: eventId,
                  originServerTs: DateTime.now(),
                ),
              ],
            ),
          ),
        },
      ),
    ),
  );
}

/// The account's analytics service over a real local store.
class _StoreDataService implements AnalyticsDataService {
  _StoreDataService(this.database, this.room);

  final AnalyticsDatabase database;
  final Room room;

  @override
  final AnalyticsUpdateDispatcher updateDispatcher = _Dispatcher();

  @override
  Completer<void> initCompleter = Completer<void>()..complete();

  @override
  bool get hasInitError => false;

  @override
  String? get initializedLanguage => testLang;

  @override
  String? get accountUserId => testUserId;

  @override
  bool get isActiveAccount => true;

  @override
  bool get isLogged => true;

  @override
  Room? getAnalyticsRoomLocal(LanguageModel lang) => room;

  @override
  Future<Room?> getAnalyticsRoom(LanguageModel lang) async => room;

  @override
  Future<Set<String>> getLocalUseLanguages() => database.getLocalUseLanguages();

  @override
  Future<Map<String, List<OneConstructUse>>> getLocalUseBatches(
    String language,
  ) => database.getLocalUseBatches(language);

  @override
  Future<UnfinishedUpload?> getUnfinishedUpload(String language) =>
      database.getUnfinishedUpload(language);

  @override
  Future<bool> isHistoryComplete(String language) async => historyComplete;

  bool historyComplete = true;

  @override
  Future<void> saveUnfinishedUpload(String language, UnfinishedUpload upload) =>
      database.saveUnfinishedUpload(language, upload);

  @override
  Future<List<GoalRecord>> getGoalRecords(String language) =>
      database.getGoalRecords(language);

  @override
  Future<List<OneConstructUse>> getUses(
    String language, {
    int? count,
    String? roomId,
    DateTime? since,
    List<ConstructUseTypeEnum>? types,
    bool filterCapped = true,
  }) async {
    final uses = await database.getUses(language);
    if (holdRead case final hold?) {
      readHeld?.complete();
      readHeld = null;
      await hold.future;
    }
    return uses;
  }

  /// When set, a read waits for it after reading the store; clearing the sent
  /// batches lets it go.
  Completer<void>? holdRead;

  /// Completes when a read starts to wait for [holdRead].
  Completer<void>? readHeld;

  /// Stores an upload's server copy and announces it, as the sync controller
  /// does when the copy syncs back.
  Future<void> storeServerCopy(
    String eventId,
    List<OneConstructUse> uses,
  ) async {
    await database.updateServerAnalytics([
      ConstructAnalyticsEvent(
        event: Event(
          content: ConstructAnalyticsModel(uses: uses).toJson(),
          type: PangeaEventTypes.construct,
          eventId: eventId,
          senderId: testUserId,
          originServerTs: at(10),
          room: room,
          status: EventStatus.synced,
        ),
      ),
    ], testLang);
    updateDispatcher.constructUpdateStream.add(AnalyticsStreamUpdate());
  }

  @override
  Future<void> clearLocalAnalytics(
    String language,
    Iterable<String> batchKeys, {
    Map<String, List<OneConstructUse>> trimmedBatches = const {},
    UnfinishedUpload? unfinishedUpload,
  }) async {
    await database.clearLocalConstructData(
      language,
      batchKeys: batchKeys,
      trimmedBatches: trimmedBatches,
      unfinishedUpload: unfinishedUpload,
    );
    holdRead?.complete();
    holdRead = null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Dispatcher implements AnalyticsUpdateDispatcher {
  @override
  final StreamController<AnalyticsStreamUpdate> constructUpdateStream =
      StreamController<AnalyticsStreamUpdate>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Users implements UserController {
  _Users(this.userL2, this.client);

  @override
  LanguageModel? userL2;

  @override
  final Client client;

  @override
  String? get userL1Code => 'en';

  @override
  final StreamController<LanguageUpdate> languageStream =
      StreamController<LanguageUpdate>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Matrix implements MatrixState {
  _Matrix(this.analytics);

  final AnalyticsDataService analytics;

  @override
  AnalyticsDataService? get analyticsServiceIfExists => analytics;

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_Matrix';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Controller implements PangeaController {
  _Controller(this.userController, this.matrixState);

  @override
  final UserController userController;

  @override
  final MatrixState matrixState;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
