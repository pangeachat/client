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
  }) {
    final r = Room(id: id, client: client);
    void put(String type, Map<String, Object?> content) => r.setState(
      StrippedStateEvent(
        type: type,
        content: content,
        stateKey: '',
        senderId: '@t:x',
      ),
    );
    if (space) put(EventTypes.RoomCreate, {'type': 'm.space'});
    put('pangea.course_management', {'protected': protected});
    put(EventTypes.RoomPowerLevels, {
      'users': {client.userID!: ownLevel},
    });
    return r;
  }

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

  test('on a course that is not Protected, and on a chat', () {
    managedBy(['!course:x']);
    expect(room(protected: false).offersLeave, isTrue);
    expect(room(space: false).offersLeave, isTrue);
  });
}
