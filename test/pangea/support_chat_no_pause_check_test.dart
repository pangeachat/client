import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/choreographer/assistance_state_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_constants.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer_state_extension.dart';
import 'activity_play_level/start_page_harness.dart';

/// The chat with support sends without a writing check, and none starts after
/// a pause in typing either: a learner who edits a message to support, such
/// as the graduation request (#10387), is not held up by one.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  testWidgets('typing in the support chat starts no writing check', (
    tester,
  ) async {
    final requests = <String>[];
    await http.runWithClient(
      () async {
        final room = Room(
          id: '!support:fakeServer.notExisting',
          client: h.client,
          membership: Membership.join,
        );
        h.client.rooms.add(room);
        h.client.accountData['m.direct'] = BasicEvent(
          type: 'm.direct',
          content: {
            Environment.supportUserId: [room.id],
          },
        );
        expect(room.isSupportDM, isTrue);

        await h.mountChat(tester, room);
        for (var i = 0; i < 40; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)),
          );
          await tester.pump(const Duration(milliseconds: 100));
        }
        final chat = tester.state<ChatController>(
          find.byType(ChatPageWithRoom),
        );
        final composer = chat.choreographer;

        for (final char in 'I would like to graduate!'.split('')) {
          composer.textController.text += char;
        }
        requests.clear();
        await tester.pump(
          const Duration(milliseconds: ChoreoConstants.msBeforeIGCStart + 1000),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        expect(composer.assistanceState, AssistanceStateEnum.notFetched);
        expect(requests.where((r) => r.contains('grammar')), isEmpty);

        await tester.pumpWidget(const SizedBox());
        // The profile reads the chat started carry 30 s timeouts.
        await tester.pump(const Duration(seconds: 61));
      },
      () => MockClient((request) async {
        requests.add(request.url.path);
        return http.Response('{}', 400);
      }),
    );
  });
}
