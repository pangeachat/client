import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/common/widgets/role_badge.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/chat_details/chat_context_menu_action.dart';
import 'package:fluffychat/routes/chat/chat_details/participant_card.dart';
import 'package:fluffychat/routes/chat_list/chat_list.dart';
import 'package:fluffychat/widgets/users/member_actions.dart';
import 'activity_session_fixtures.dart';
import 'get_test_client.dart';

/// admin-dash#584 — whoever creates a course is its owner (150), above the
/// admins' 100. Matrix lets only a higher level demote or remove someone, so
/// only an owner is offered Remove and the permission change on an admin.

void main() {
  const ownerId = '@owner:fakeServer.notExisting';
  const adminId = '@admin:fakeServer.notExisting';
  const studentId = '@student:fakeServer.notExisting';

  late Client client;

  setUpAll(() async {
    // ParticipantCard.displayCompare reads BotName.byEnvironment, which needs
    // GetStorage and dotenv.
    final tempDir = await Directory.systemTemp.createTemp('course_owner');
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:fakeServer.notExisting',
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
  });

  setUp(() async {
    client = await getTestClient();
  });

  tearDown(() async {
    await client.dispose();
  });

  /// A course space whose viewer (the test client) sits at [viewerLevel],
  /// with an owner, an admin and a student.
  Room course(int viewerLevel) {
    final room = Room(
      id: '!course:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    room.setState(
      activitySessionStateEvent(
        room,
        type: EventTypes.RoomCreate,
        content: {'type': RoomCreationTypes.mSpace},
      ),
    );
    room.setState(
      activitySessionStateEvent(
        room,
        type: EventTypes.RoomPowerLevels,
        content: {
          ...RoomDefaults.defaultSpacePowerLevelsContent(),
          'users': {testSessionUserId: viewerLevel, ownerId: 150, adminId: 100},
        },
      ),
    );
    client.rooms.add(room);
    return room;
  }

  User member(String id, Room room) => User(id, membership: 'join', room: room);

  group('a new course space', () {
    test("makes its creator the owner at 150", () {
      final content = RoomDefaults.defaultSpacePowerLevelsContent(
        ownerUserId: testSessionUserId,
      );
      expect(content['users'], {testSessionUserId: 150});
      expect((content['events'] as Map)['m.room.power_levels'], 100);
    });

    test('without a creator leaves the users map to the server', () {
      expect(
        RoomDefaults.defaultSpacePowerLevelsContent(),
        isNot(contains('users')),
      );
    });
  });

  group('the Owner label', () {
    test('an owner wears Owner, an admin Admin, a student nothing', () {
      final room = course(100);
      expect(
        RoleBadgeType.forMember(member(ownerId, room)),
        RoleBadgeType.owner,
      );
      expect(
        RoleBadgeType.forMember(member(adminId, room)),
        RoleBadgeType.admin,
      );
      expect(RoleBadgeType.forMember(member(studentId, room)), isNull);
    });

    test('an owner is listed with the admins', () {
      final room = course(100);
      final sorted = [
        member(studentId, room),
        member(ownerId, room),
        member(adminId, room),
      ]..sort(ParticipantCard.displayCompare);
      expect(sorted.map((u) => u.id), [adminId, ownerId, studentId]);
    });
  });

  group('removing or demoting an admin', () {
    KickMemberAction kick(User user) =>
        KickMemberAction(user: user, isBotInActivity: false);
    SetRoleMemberAction setRole(User user) =>
        SetRoleMemberAction(user: user, isBotInActivity: false);

    test('an owner is offered both on an admin', () {
      final admin = member(adminId, course(150));
      expect(kick(admin).visible(), isTrue);
      expect(setRole(admin).visible(), isTrue);
    });

    test('an admin is offered neither on another admin or an owner', () {
      final room = course(100);
      for (final id in [adminId, ownerId]) {
        expect(kick(member(id, room)).visible(), isFalse, reason: id);
        expect(setRole(member(id, room)).visible(), isFalse, reason: id);
      }
    });

    test('an admin is still offered both on a student', () {
      final student = member(studentId, course(100));
      expect(kick(student).visible(), isTrue);
      expect(setRole(student).visible(), isTrue);
    });
  });

  group('deleting the course', () {
    /// Replaces the course's power levels with [content].
    Room withLevels(Map<String, Object?>? content) {
      final room = course(100);
      room.states.remove(EventTypes.RoomPowerLevels);
      if (content != null) {
        room.setState(
          activitySessionStateEvent(
            room,
            type: EventTypes.RoomPowerLevels,
            content: content,
          ),
        );
      }
      return room;
    }

    test('is for the owner, not an admin beside them', () {
      expect(course(150).holdsHighestPowerLevel, isTrue);
      expect(course(100).holdsHighestPowerLevel, isFalse);
    });

    test('on a course with no owner, is for its admins', () {
      final room = withLevels({
        'users': {testSessionUserId: 100, adminId: 100, studentId: 0},
      });
      expect(room.holdsHighestPowerLevel, isTrue);
    });

    test('is for nobody below users_default, or without power levels', () {
      expect(
        withLevels({
          'users': {testSessionUserId: 100},
          'users_default': 150,
        }).holdsHighestPowerLevel,
        isFalse,
      );
      expect(withLevels(null).holdsHighestPowerLevel, isFalse);
      // A level that is not a whole number cannot be compared: refused.
      expect(
        withLevels({
          'users': {testSessionUserId: 100, ownerId: '150'},
        }).holdsHighestPowerLevel,
        isFalse,
      );
    });

    testWidgets('the course menu offers Delete only to the owner', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const Scaffold(body: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      final context = tester.element(find.byType(Scaffold));
      Set<ChatContextAction> actions(Room room) =>
          chatContextMenuItems(
                context,
                room: room,
                source: ChatMenuSource.chatList,
              )
              .whereType<PopupMenuItem<ChatContextAction>>()
              .map((i) => i.value!)
              .toSet();

      expect(actions(course(100)), isNot(contains(ChatContextAction.delete)));
      expect(actions(course(150)), contains(ChatContextAction.delete));
    });
  });
}
