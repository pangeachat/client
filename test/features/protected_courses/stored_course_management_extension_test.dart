import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/stored_course_management_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/utils/client_manager.dart';

const _nonPreloadState = 'box_non_preload_room_states';

/// A database whose reads of the state the SDK does not load at startup can
/// be held, so a test can land a sync while the one-time load is reading.
class _HeldReadsDatabase implements Database {
  _HeldReadsDatabase(this._inner);

  final Database _inner;
  Completer<void>? hold;
  final Completer<void> reading = Completer();

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) async {
    final hold = this.hold;
    if (table == _nonPreloadState && hold != null) {
      if (!reading.isCompleted) reading.complete();
      await hold.future;
    }
    return _inner.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) => _inner.insert(
    table,
    values,
    nullColumnHack: nullColumnHack,
    conflictAlgorithm: conflictAlgorithm,
  );

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _inner.delete(table, where: where, whereArgs: whereArgs);

  @override
  Batch batch() => _inner.batch();

  @override
  Future<void> close() => _inner.close();

  @override
  String get path => _inner.path;

  @override
  bool get isOpen => _inner.isOpen;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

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

  bool? loaded() =>
      store.getBool('pangea.stored_course_management.cold-start-test');

  Future<Database> openDatabase() => databaseFactoryFfi.openDatabase(
    databasePath,
    options: OpenDatabaseOptions(singleInstance: false),
  );

  /// The important state events before `pangea.course_management` joined them.
  Set<String> earlierImportantStateEvents() =>
      ClientManager.importantStateEvents
        ..remove(PangeaEventTypes.courseManagement);

  /// A client on the stored database, as the app opens it at a start: signed
  /// in for the first run, the session restored from the database after.
  Future<Client> start(
    Set<String> importantStateEvents, {
    bool firstRun = false,
    Database? database,
  }) async {
    final client = Client(
      'cold-start-test',
      httpClient: FakeMatrixApi(),
      importantStateEvents: importantStateEvents,
      database: await MatrixSdkDatabase.init(
        'cold-start-test',
        database: database ?? await openDatabase(),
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
  Future<void> syncCourse(
    Client client,
    String managementEventId, {
    String roomId = courseId,
  }) => client.database.transaction(
    () => client.handleSync(
      SyncUpdate(
        nextBatch: managementEventId,
        rooms: RoomsUpdate(
          join: {
            roomId: JoinedRoomUpdate(
              state: [
                MatrixEvent(
                  type: EventTypes.RoomCreate,
                  content: {'type': RoomCreationTypes.mSpace},
                  stateKey: '',
                  senderId: teacher,
                  eventId: '\$create$roomId',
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
    expect(loaded(), isTrue);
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

  test(
    'a sync during the load keeps its newer copy, and may add rooms',
    () async {
      final firstRun = await start(
        earlierImportantStateEvents(),
        firstRun: true,
      );
      await syncCourse(firstRun, '\$stored');
      await firstRun.dispose();

      final database = _HeldReadsDatabase(await openDatabase());
      final updated = await start(
        ClientManager.importantStateEvents,
        database: database,
      );
      database.hold = Completer();
      final load = updated.loadStoredCourseManagement(store);
      await database.reading.future;
      // The load has read nothing yet; syncs land before it writes, and one
      // joins a room the load did not see.
      await syncCourse(updated, '\$synced');
      await syncCourse(updated, '\$new', roomId: '!new:fakeServer.notExisting');
      database.hold!.complete();
      await load;
      expect(managementEventId(updated), '\$synced');
      expect(loaded(), isTrue);
      await updated.dispose();

      final nextStart = await start(ClientManager.importantStateEvents);
      expect(managementEventId(nextStart), '\$synced');
      await nextStart.dispose();
    },
  );

  test('a course whose copy cannot be read does not stop the others, and '
      'the load runs again at the next start', () async {
    const otherCourse = '!other:fakeServer.notExisting';
    final firstRun = await start(earlierImportantStateEvents(), firstRun: true);
    await syncCourse(firstRun, '\$management');
    await syncCourse(firstRun, '\$other', roomId: otherCourse);
    await firstRun.dispose();
    final raw = await openDatabase();
    await raw.insert(_nonPreloadState, {
      'k': '$courseId|org.example.unreadable|',
      'v': 'not json',
    });
    await raw.close();

    final updated = await start(ClientManager.importantStateEvents);
    // The unreadable course is read first.
    expect(updated.rooms.where((room) => room.isSpace).map((room) => room.id), [
      courseId,
      otherCourse,
    ]);
    await updated.loadStoredCourseManagement(store);
    expect(updated.getRoomById(courseId)!.isProtectedCourse, isFalse);
    expect(updated.getRoomById(otherCourse)!.isProtectedCourse, isTrue);
    expect(loaded(), isNot(true));
    await updated.dispose();
  });
}
