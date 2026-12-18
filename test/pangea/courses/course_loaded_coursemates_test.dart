import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/course_plans/courses/course_plan_room_extension.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import '../get_test_client.dart';

/// The coursemates Play with others shows (#9916): the course's other joined
/// members, without its admins, in the order the course page lists them.
void main() {
  late Client client;
  late Room course;

  const botId = '@bot:example.org';

  setUpAll(() async {
    // The bot's id is resolved from the environment, which reads GetStorage
    // (path_provider-backed) and dotenv.
    TestWidgetsFlutterBinding.ensureInitialized();
    final tempDir = await Directory.systemTemp.createTemp('loaded_coursemates');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': botId});
  });

  setUp(() async {
    client = await getTestClient();
    course = Room(id: '!course:fakeServer.notExisting', client: client);
  });

  tearDown(() async {
    await client.dispose();
  });

  String idOf(String localpart) => switch (localpart) {
    'bot' => botId,
    _ => '@$localpart:fakeServer.notExisting',
  };

  void addMember(
    String localpart, {
    String? name,
    Membership membership = Membership.join,
  }) => course.setState(
    Event(
      type: EventTypes.RoomMember,
      stateKey: idOf(localpart),
      content: {
        'membership': membership.name,
        'displayname': name ?? localpart,
      },
      senderId: idOf(localpart),
      eventId: '\$member_$localpart',
      originServerTs: DateTime.now(),
      room: course,
    ),
  );

  void makeAdmins(List<String> localparts) => course.setState(
    Event(
      type: EventTypes.RoomPowerLevels,
      content: {
        'users': {
          for (final localpart in localparts)
            idOf(localpart): SpaceConstants.powerLevelOfAdmin,
        },
      },
      stateKey: '',
      senderId: idOf('zoe'),
      eventId: '\$power',
      originServerTs: DateTime.now(),
      room: course,
    ),
  );

  List<String> coursemateIds() =>
      course.loadedCoursemates.map((member) => member.id).toList();

  test('lists the other joined members by name, without the admins', () {
    addMember('test', name: 'Aaron');
    addMember('bot', name: 'Pangea Bot');
    addMember('zoe', name: 'Zoe');
    addMember('bob', name: 'Bob');
    addMember('amy', name: 'Amy');
    makeAdmins(['zoe']);

    expect(client.userID, idOf('test'));
    expect(coursemateIds(), [idOf('amy'), idOf('bob')]);
  });

  test('is empty when everyone else is an admin', () {
    addMember('test');
    addMember('zoe');
    makeAdmins(['zoe']);

    expect(coursemateIds(), isEmpty);
  });

  test('leaves out invited, knocking and departed members', () {
    addMember('amy');
    addMember('ian', membership: Membership.invite);
    addMember('kim', membership: Membership.knock);
    addMember('lee', membership: Membership.leave);
    addMember('ben', membership: Membership.ban);

    expect(coursemateIds(), [idOf('amy')]);
  });

  test('is empty when the learner is the only member besides the bot', () {
    addMember('test');
    addMember('bot');

    expect(coursemateIds(), isEmpty);
  });
}
