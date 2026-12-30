import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import '../../utils/test_client.dart';

/// Leave is not offered on a course that manages the signed-in student
/// (managed-accounts.instructions.md): they cannot leave it, and the
/// homeserver refuses it.
void main() {
  setUpAll(sqfliteFfiInit);

  late Client client;
  setUp(() async {
    client = await prepareTestClient(loggedIn: true);
    ProtectedCourseStatusStore.instance.clear();
  });
  tearDown(() async {
    ProtectedCourseStatusStore.instance.clear();
    await client.dispose(closeDatabase: true);
  });

  Room room({
    String id = '!course:x',
    bool space = true,
    bool protected = true,
    int ownLevel = 0,
    bool course = false,
    Map<String, int> others = const {},
    Map<String, String> memberships = const {},
  }) {
    final r = Room(id: id, client: client);
    void put(
      String type,
      Map<String, Object?> content, {
      String stateKey = '',
    }) => r.setState(
      StrippedStateEvent(
        type: type,
        content: content,
        stateKey: stateKey,
        senderId: '@t:x',
      ),
    );
    if (space) put(EventTypes.RoomCreate, {'type': 'm.space'});
    put('pangea.course_management', {'protected': protected});
    if (course) put('pangea.course_plan', {'uuid': 'plan-1'});
    put(EventTypes.RoomPowerLevels, {
      'users': {client.userID!: ownLevel, ...others},
    });
    for (final m in memberships.entries) {
      put(EventTypes.RoomMember, {'membership': m.value}, stateKey: m.key);
    }
    return r;
  }

  /// A user on the signed-in account's homeserver.
  String u(String localpart) => '@$localpart:${client.userID!.domain}';

  void managedBy(List<String> rooms) => ProtectedCourseStatusStore.instance
      .debugSet(client.userID!, ProtectedCourseStatus(managedBy: rooms));

  test('not on a course that manages the student', () {
    managedBy(['!course:x']);
    expect(room().offersLeave, isFalse);
  });

  test('on another Protected course, or once graduated from this one', () {
    managedBy(['!other:x']);
    expect(room().offersLeave, isTrue);
    managedBy([]);
    expect(room().offersLeave, isTrue);
  });

  test('not before the status is read, unless the member is an admin', () {
    expect(room().offersLeave, isFalse);
    expect(room(ownLevel: 100).offersLeave, isTrue);
  });

  group('a course teacher, as the homeserver rules a leave', () {
    test('not to the only owner while only admins stay', () {
      final owner = room(
        course: true,
        protected: false,
        ownLevel: 150,
        others: {u('admin'): 100},
        memberships: {u('admin'): 'join'},
      );
      expect(owner.offersLeave, isFalse);
    });

    test('not to the only teacher', () {
      expect(
        room(course: true, protected: false, ownLevel: 100).offersLeave,
        isFalse,
      );
    });

    test('to an owner with another joined owner, or one not loaded yet', () {
      expect(
        room(
          course: true,
          protected: false,
          ownLevel: 150,
          others: {u('co'): 150},
          memberships: {u('co'): 'join'},
        ).offersLeave,
        isTrue,
      );
      expect(
        room(
          course: true,
          protected: false,
          ownLevel: 150,
          others: {u('co'): 150},
        ).offersLeave,
        isTrue,
      );
    });

    test('to an admin while the owner stays', () {
      expect(
        room(
          course: true,
          protected: false,
          ownLevel: 100,
          others: {u('owner'): 150},
          memberships: {u('owner'): 'join'},
        ).offersLeave,
        isTrue,
      );
    });

    test('not when the only other owner is on another homeserver', () {
      expect(
        room(
          course: true,
          protected: false,
          ownLevel: 150,
          others: {'@co:elsewhere.example': 150},
          memberships: {'@co:elsewhere.example': 'join'},
        ).offersLeave,
        isFalse,
      );
    });

    test('not when the other owner has left, and the bot never counts', () {
      expect(
        room(
          course: true,
          protected: false,
          ownLevel: 150,
          others: {u('co'): 150},
          memberships: {u('co'): 'leave'},
        ).offersLeave,
        isFalse,
      );
      expect(
        room(
          course: true,
          protected: false,
          ownLevel: 150,
          others: {u('bot'): 150},
          memberships: {u('bot'): 'join'},
        ).offersLeave,
        isFalse,
      );
      expect(
        room(
          course: true,
          protected: false,
          ownLevel: 150,
          others: {u('course-bot'): 150},
          memberships: {u('course-bot'): 'join'},
        ).offersLeave,
        isFalse,
      );
    });
  });

  test('on a course that is not Protected, and on a chat', () {
    managedBy(['!course:x']);
    expect(room(protected: false).offersLeave, isTrue);
    expect(room(space: false).offersLeave, isTrue);
  });
}
