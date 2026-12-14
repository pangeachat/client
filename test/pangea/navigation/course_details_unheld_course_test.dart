import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/join_codes/joined_room_from_server_extension.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/chat_details/chat_details.dart';
import 'package:fluffychat/routes/world/left_panel/left_panel_course_details_subpage.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../../utils/test_client.dart';
import '../get_test_client.dart';

/// #9586 — a `course` token naming a course the learner is not in (a
/// join-course notice's path, a stale or hand-edited `?c=`) has no card to
/// render. Once the room list is complete, the token is replaced in place by
/// the course's preview, where the learner can join. Until then the panel
/// shows its loading state with the injected close control, so the learner
/// is never stranded on a panel they cannot close (#8322).
class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  Client get client => _client;
}

// Bare: no home domain is set in a widget test, so the id rides as typed.
const _courseId = '!notheld';
const _closeKey = Key('the-close-button');

GoRouter _router(MatrixState matrixState, [String courseId = _courseId]) =>
    GoRouter(
      initialLocation: '/?c=$courseId&left=course',
      routes: [
        GoRoute(
          path: '/',
          // Like the shell: the course panel renders only while `?c=` names it.
          builder: (context, state) => activeSpaceIdFor(state.uri) == null
              ? const SizedBox.shrink()
              : Provider<MatrixState>.value(
                  value: matrixState,
                  child: LeftPanelCourseDetailsSubpage(
                    param: null,
                    spaceId: activeSpaceIdFor(state.uri),
                    closeButton: const IconButton(
                      key: _closeKey,
                      icon: Icon(Icons.close),
                      onPressed: null,
                    ),
                  ),
                ),
        ),
      ],
    );

/// #10078 — a sync that brings a course the local copy lacked as one new
/// event alone leaves it as a joined room with no state.
Future<void> _syncEmptyJoinedRoom(Client client, String roomId) =>
    client.database.transaction(
      () => client.handleSync(
        SyncUpdate(
          nextBatch: '',
          rooms: RoomsUpdate(
            join: {
              roomId: JoinedRoomUpdate(
                timeline: TimelineUpdate(
                  events: [
                    MatrixEvent(
                      type: EventTypes.RoomMember,
                      stateKey: client.userID,
                      senderId: client.userID!,
                      eventId: '\$member$roomId',
                      originServerTs: DateTime.fromMillisecondsSinceEpoch(0),
                      content: {'membership': 'join', 'displayname': 'New'},
                    ),
                  ],
                ),
              ),
            },
          ),
        ),
      ),
    );

/// Serves [roomId]'s state with this account's membership as [membership],
/// and counts the reads.
int Function() _serveState(
  FakeMatrixApi api,
  Client client,
  String roomId,
  String membership,
) {
  var reads = 0;
  MatrixEvent state(String type, Map<String, Object?> content, String key) =>
      MatrixEvent(
        type: type,
        stateKey: key,
        senderId: '@admin:fakeServer.notExisting',
        eventId: '\$$type$key$roomId',
        originServerTs: DateTime.fromMillisecondsSinceEpoch(0),
        content: content,
      );
  final path = '/client/v3/rooms/${Uri.encodeComponent(roomId)}/state';
  api.api['GET']![path] = (_) {
    reads++;
    return [
      state(EventTypes.RoomCreate, {'type': 'm.space'}, '').toJson(),
      state(EventTypes.RoomMember, {
        'membership': membership,
      }, client.userID!).toJson(),
    ];
  };
  return () => reads;
}

Future<void> _settle(WidgetTester tester, GoRouter router) async {
  await tester.runAsync(() async {
    await _pump(tester, router);
    for (var i = 0; i < 10; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    }
  });
}

Future<void> _pump(WidgetTester tester, GoRouter router) => tester.pumpWidget(
  MaterialApp.router(
    routerConfig: router,
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
  ),
);

void main() {
  late Client syncedClient;
  late FakeMatrixApi syncedApi;
  late Client freshClient;

  // Built outside the widget tests: the store's real I/O never completes
  // inside their fake-async zone.
  setUpAll(() async {
    syncedClient = await getTestClient();
    syncedApi = FakeMatrixApi.currentApi!;
    freshClient = await prepareTestClient();
  });

  tearDownAll(() async {
    await syncedClient.dispose();
    await freshClient.dispose();
  });

  testWidgets('a course not in the complete room list opens its preview', (
    tester,
  ) async {
    // Logged in and past its first sync, so the room list is the answer.
    expect(syncedClient.prevBatch, isNotNull);
    expect(syncedClient.getRoomById(_courseId), isNull);

    final router = _router(_FakeMatrixState(syncedClient));
    // The panel awaits the client's room-list future, which completes on the
    // real event loop, never inside the fake-async zone.
    await tester.runAsync(() async {
      await _pump(tester, router);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tester.pump();
    });
    // A spinner never settles: a replace that did not land fails here fast.
    await tester.pumpAndSettle(
      const Duration(milliseconds: 100),
      EnginePhase.sendSemanticsUpdate,
      const Duration(seconds: 10),
    );

    final uri = router.routerDelegate.currentConfiguration.uri;
    expect(activeSpaceIdFor(uri), isNull);
    expect(
      parseOpenPanels(uri).left.last,
      isA<AddCoursePagePanelToken>().having(
        (t) => t.param?.previewRoomId,
        'previewRoomId',
        _courseId,
      ),
    );
  });

  testWidgets('an empty joined course is read from the server once, then '
      'shown', (tester) async {
    const roomId = '!emptyjoined';
    late int Function() reads;
    await tester.runAsync(() async {
      await _syncEmptyJoinedRoom(syncedClient, roomId);
      reads = _serveState(syncedApi, syncedClient, roomId, 'join');
    });

    final router = _router(_FakeMatrixState(syncedClient), roomId);
    await tester.runAsync(() async {
      await _pump(tester, router);
      // The router reads the address on the real event loop.
      await Future<void>.delayed(Duration.zero);
      await tester.pump();
      // The panel waits instead of showing the empty room as a bare chat.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(ChatDetails), findsNothing);
      // A redraw while the read waits on the store starts no second read.
      await tester.pump();
      expect(syncedClient.hasJoinedRoomWithState(roomId), isFalse);
      // Let the read finish without drawing what follows: the course page
      // needs the whole app (avatars, the Pangea controller), which this
      // harness lacks.
      await Future<void>.delayed(const Duration(milliseconds: 200));
    });

    expect(reads(), 1);
    expect(syncedClient.hasJoinedRoomWithState(roomId), isTrue);
    // Still on the course, not sent to its preview.
    expect(
      activeSpaceIdFor(router.routerDelegate.currentConfiguration.uri),
      roomId,
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('an empty joined course the server says was left opens its '
      'preview', (tester) async {
    const roomId = '!emptyleft';
    late int Function() reads;
    await tester.runAsync(() async {
      await _syncEmptyJoinedRoom(syncedClient, roomId);
      reads = _serveState(syncedApi, syncedClient, roomId, 'leave');
    });
    expect(syncedClient.getRoomById(roomId)?.membership, Membership.join);

    final router = _router(_FakeMatrixState(syncedClient), roomId);
    await _settle(tester, router);

    // The panel asked the server instead of showing the empty room.
    expect(reads(), 1);
    final uri = router.routerDelegate.currentConfiguration.uri;
    expect(activeSpaceIdFor(uri), isNull);
    expect(
      parseOpenPanels(uri).left.last,
      isA<AddCoursePagePanelToken>().having(
        (t) => t.param?.previewRoomId,
        'previewRoomId',
        roomId,
      ),
    );
  });

  testWidgets('before the first sync the panel waits, and can be closed', (
    tester,
  ) async {
    expect(freshClient.prevBatch, isNull);

    final router = _router(_FakeMatrixState(freshClient));
    await _pump(tester, router);
    // Not pumpAndSettle: the loading spinner never settles.
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byKey(_closeKey), findsOneWidget);
    expect(
      activeSpaceIdFor(router.routerDelegate.currentConfiguration.uri),
      _courseId,
    );
  });
}
