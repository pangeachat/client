import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/routes/chat/chat_details/invite/invite_all_in_space_tile.dart';
import '../../pangea/get_test_client.dart';
import '../../pangea/invite_page_harness.dart';

/// "Invite all in this course" refused by a Protected course reads as the
/// teacher's control, never Synapse's "Invites have been disabled on this
/// server".
class _RefusingInvites extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'POST' && request.url.path.endsWith('/invite')) {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'errcode': 'M_FORBIDDEN',
              'error': 'Invites have been disabled on this server',
              'org.pangea.control': 'outside.dms',
              'org.pangea.control_by': 'them',
            }),
          ),
        ),
        403,
        headers: {'content-type': 'application/json'},
      );
    }
    return _matrix.send(request);
  }
}

void main() {
  const userId = '@test:fakeServer.notExisting';
  const chatId = '!chat:fakeServer.notExisting';
  const courseId = '!course:fakeServer.notExisting';
  const classmateId = '@classmate:fakeServer.notExisting';

  late InvitePageHarness harness;
  late Client client;

  setUpAll(() async {
    harness = await InvitePageHarness.create();
    // The avatars' image cache keeps its index in sqflite.
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    client = await getTestClient(httpClient: _RefusingInvites());
  });

  tearDown(() async {
    await client.dispose();
  });

  Event state(
    Room room,
    String type,
    Map<String, dynamic> content, [
    String stateKey = '',
  ]) => Event(
    type: type,
    content: content,
    stateKey: stateKey,
    senderId: userId,
    eventId: 'event-$type-$stateKey-${room.id}',
    originServerTs: DateTime.now(),
    room: room,
  );

  testWidgets('a refused invite-all shows the refusal sentence', (
    tester,
  ) async {
    final chat = Room(id: chatId, client: client, membership: Membership.join);
    chat.setState(
      state(chat, EventTypes.RoomJoinRules, {
        'join_rule': 'knock',
        'access_code': 'abc12de',
      }),
    );
    client.rooms.add(chat);
    final course = Room(
      id: courseId,
      client: client,
      membership: Membership.join,
    );
    course
      ..setState(
        state(course, EventTypes.RoomCreate, {
          'type': RoomCreationTypes.mSpace,
        }),
      )
      ..setState(
        state(course, EventTypes.SpaceChild, {
          'via': ['fakeServer.notExisting'],
        }, chatId),
      )
      ..setState(
        state(course, EventTypes.RoomMember, {
          'membership': 'join',
          'displayname': 'Classmate',
        }, classmateId),
      );
    client.rooms.add(course);

    await harness.pump(tester, client: client, roomId: chatId);
    await tester.tap(
      find.descendant(
        of: find.byType(InviteAllInSpaceTile),
        matching: find.byIcon(Icons.add),
      ),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
    }

    const sentence = "This person's teacher has turned off messages.";
    // The loading dialog says it first.
    expect(find.text(sentence), findsOneWidget);
    await tester.tap(find.text('Close'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Then the page's own snackbar.
    expect(find.text(sentence), findsOneWidget);
    expect(find.textContaining('disabled on this server'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    // The avatars' image cache schedules a cleanup ten seconds out.
    await tester.pump(const Duration(seconds: 11));
  });
}
