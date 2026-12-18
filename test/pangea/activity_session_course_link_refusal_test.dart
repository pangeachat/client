// #799 — a session with other people that a Protected course's control keeps
// out of the course must not be left behind unlinked: owned by no course, no
// control applies to it.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/routes/chat/activity_sessions/launch_activity_session.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'activity_session_launch_wait_test.dart' show seedActivityPlanState;
import 'get_test_client.dart';

const _session = '!1234:fakeServer.notExisting';
const _course = '!course:fakeServer.notExisting';

/// FakeMatrixApi, except that listing a room in the course is refused by the
/// course's control, and every leave and forget is recorded.
class _RefusingLink extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  final List<String> left = [];
  final List<String> forgotten = [];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = Uri.decodeFull(request.url.path);
    if (request.method == 'PUT' &&
        path.contains('/rooms/$_course/state/m.space.child/')) {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'errcode': 'M_FORBIDDEN',
              'error': 'Not allowed by the course that manages this account',
              ProtectedRefusal.controlField: 'outside.other_courses',
            }),
          ),
        ),
        403,
        headers: {'content-type': 'application/json'},
      );
    }
    if (path.endsWith('/leave')) left.add(path);
    if (path.endsWith('/forget')) forgotten.add(path);
    return _matrix.send(request);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late _RefusingLink server;
  late Room course;

  ActivityPlanModel plan() => ActivityPlanModel(
    req: ActivityPlanRequest(
      topic: 'jobs',
      mode: 'Roleplay',
      objective: 'introduce yourself',
      media: MediaEnum.nan,
      cefrLevel: LanguageLevelTypeEnum.a1,
      languageOfInstructions: 'en',
      targetLanguage: 'de',
      numberOfParticipants: 2,
    ),
    title: 'Speed-Dating Interview',
    learningObjective: 'lo',
    instructions: 'i',
    vocab: const [],
    activityId: 'act-1',
    roles: const {},
  );

  setUp(() async {
    final tempDir = await Directory.systemTemp.createTemp('link_refusal');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': 'pangeabot'});
    server = _RefusingLink();
    client = await getTestClient(
      importantStateEvents: {PangeaEventTypes.activityPlan},
      httpClient: server,
    );
    await seedActivityPlanState(client, _session);
    course = Room(id: _course, client: client, membership: Membership.join);
    course.setState(
      Event(
        type: EventTypes.RoomCreate,
        content: {'type': 'm.space'},
        stateKey: '',
        senderId: client.userID!,
        eventId: '\$create',
        originServerTs: DateTime.now(),
        room: course,
      ),
    );
    client.rooms.add(course);
  });

  tearDown(() async {
    await client.dispose();
  });

  test('a refused link leaves the session and says why', () async {
    await expectLater(
      client.launchActivitySession(
        plan(),
        null,
        primarySpace: course,
        requireCourseLink: true,
      ),
      throwsA(
        isA<MatrixException>().having(
          (e) => ProtectedRefusal.fromError(e)?.control,
          'control',
          'outside.other_courses',
        ),
      ),
    );
    expect(server.left, [contains(_session)]);
    expect(server.forgotten, [contains(_session)]);
  });

  test(
    'without a required link the session stays, as with Pangea Bot',
    () async {
      final roomId = await client.launchActivitySession(
        plan(),
        null,
        primarySpace: course,
      );
      expect(roomId, _session);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.left, isEmpty);
    },
  );
}
