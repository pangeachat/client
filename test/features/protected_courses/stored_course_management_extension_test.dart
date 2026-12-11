import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/stored_course_management_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/client_manager.dart';

/// A course the student has not opened reads as Protected right after a cold
/// start: the client is started again on the database a previous run stored,
/// with the app's important state events.
void main() {
  setUpAll(sqfliteFfiInit);

  const courseId = '!course:fakeServer.notExisting';
  const teacher = '@teacher:fakeServer.notExisting';

  late String databasePath;
  late SharedPreferences store;

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('cold_start');
    addTearDown(() => directory.delete(recursive: true));
    databasePath = '${directory.path}/matrix.sqlite';
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
  });

  /// The important state events before `pangea.course_management` joined them.
  Set<String> earlierImportantStateEvents() =>
      ClientManager.importantStateEvents
        ..remove(PangeaEventTypes.courseManagement);

  /// A client on the stored database, as the app opens it at a start: signed
  /// in for the first run, the session restored from the database after.
  Future<Client> start(
    Set<String> importantStateEvents, {
    bool firstRun = false,
  }) async {
    final client = Client(
      'cold-start-test',
      httpClient: FakeMatrixApi(),
      importantStateEvents: importantStateEvents,
      database: await MatrixSdkDatabase.init(
        'cold-start-test',
        database: await databaseFactoryFfi.openDatabase(
          databasePath,
          options: OpenDatabaseOptions(singleInstance: false),
        ),
        sqfliteFactory: databaseFactoryFfi,
      ),
    );
    if (firstRun) {
      await client.login(
        LoginType.mLoginPassword,
        token: 'abcd',
        identifier: AuthenticationUserIdentifier(
          user: '@test:fakeServer.notExisting',
        ),
        deviceId: 'GHTYAJCE',
      );
    } else {
      await client.init(waitForFirstSync: false);
    }
    // Only this test's syncs reach the course.
    await client.abortSync();
    return client;
  }

  /// A sync bringing the course with its `pangea.course_management` state,
  /// applied in a transaction as the SDK's sync loop applies one.
  Future<void> syncCourse(Client client, String managementEventId) =>
      client.database.transaction(
        () => client.handleSync(
          SyncUpdate(
            nextBatch: managementEventId,
            rooms: RoomsUpdate(
              join: {
                courseId: JoinedRoomUpdate(
                  state: [
                    MatrixEvent(
                      type: EventTypes.RoomCreate,
                      content: {'type': RoomCreationTypes.mSpace},
                      stateKey: '',
                      senderId: teacher,
                      eventId: '\$create',
                      originServerTs: DateTime(2026, 12, 1),
                    ),
                    MatrixEvent(
                      type: PangeaEventTypes.courseManagement,
                      content: {'protected': true},
                      stateKey: '',
                      senderId: teacher,
                      eventId: managementEventId,
                      originServerTs: DateTime(2026, 12, 2),
                    ),
                  ],
                ),
              },
            ),
          ),
        ),
      );

  String? managementEventId(Client client) =>
      (client.getRoomById(courseId)!.getState(PangeaEventTypes.courseManagement)
              as Event?)
          ?.eventId;

  test('a course stored as Protected is Protected at the next start', () async {
    final firstRun = await start(
      ClientManager.importantStateEvents,
      firstRun: true,
    );
    await syncCourse(firstRun, '\$management');
    await firstRun.dispose();

    final coldStart = await start(ClientManager.importantStateEvents);
    final course = coldStart.getRoomById(courseId)!;
    expect(course.partial, isTrue);
    expect(course.isProtectedCourse, isTrue);
    await coldStart.dispose();
  });

  test('a copy stored before the type was important is loaded once, '
      'then at every start', () async {
    final firstRun = await start(earlierImportantStateEvents(), firstRun: true);
    await syncCourse(firstRun, '\$management');
    await firstRun.dispose();

    final updated = await start(ClientManager.importantStateEvents);
    final course = updated.getRoomById(courseId)!;
    expect(course.isProtectedCourse, isFalse);
    await updated.loadStoredCourseManagement(store);
    expect(course.partial, isTrue);
    expect(course.isProtectedCourse, isTrue);
    await updated.dispose();

    final nextStart = await start(ClientManager.importantStateEvents);
    expect(nextStart.getRoomById(courseId)!.isProtectedCourse, isTrue);
    await nextStart.dispose();
  });

  test('a copy synced since the update is kept over the stored one', () async {
    final firstRun = await start(earlierImportantStateEvents(), firstRun: true);
    await syncCourse(firstRun, '\$stored');
    await firstRun.dispose();

    final updated = await start(ClientManager.importantStateEvents);
    await syncCourse(updated, '\$synced');
    await updated.loadStoredCourseManagement(store);
    expect(managementEventId(updated), '\$synced');
    await updated.dispose();

    final nextStart = await start(ClientManager.importantStateEvents);
    expect(managementEventId(nextStart), '\$synced');
    await nextStart.dispose();
  });
}
