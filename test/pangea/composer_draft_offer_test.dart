import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/support/composer_draft_offers.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'activity_play_level/start_page_harness.dart';
import 'activity_session_fixtures.dart';

/// A message another screen wrote for a chat lands in that chat's message
/// box, unsent, whether the chat opens afterwards or is already open, and
/// never inside an edit or a reply (#10387).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  testWidgets('an offered draft is put in the message box for the learner', (
    tester,
  ) async {
    await http.runWithClient(() async {
      const request = 'I would like to graduate from Spanish 2.';
      final offers = ComposerDraftOffers.instance;

      // Made before the chat opens: taken as it opens.
      offers.offer(testSessionRoomId, request);
      final room = await h.mountSession(tester, PlayLevel.medium);
      expect(room.id, testSessionRoomId);
      final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
      final composer = chat.choreographer;
      expect(composer.currentText, request);
      expect(offers.take(room.id), isNull);

      // Made while the chat is open: taken at once, once.
      offers.offer(room.id, request);
      expect(composer.currentText, request);

      // Another chat's offer is left for that chat.
      offers.offer('!other:fakeServer.notExisting', 'not for this chat');
      expect(composer.currentText, request);
      expect(offers.take('!other:fakeServer.notExisting'), isNotNull);

      // What the learner had typed stays, with the offer on its own line.
      composer.textController.text = 'My app is slow';
      offers.offer(room.id, request);
      expect(composer.currentText, 'My app is slow\n$request');

      Event message(String id, String sender, String body) => Event(
        room: room,
        eventId: id,
        senderId: sender,
        type: EventTypes.Message,
        content: {'msgtype': 'm.text', 'body': body},
        originServerTs: DateTime(2026, 12, 30),
      );

      // In an edit, the offer would rewrite the edited message: the edit
      // closes, and what was typed before it comes back with the offer.
      composer.textController.text = 'typed before';
      chat.selectedEvents.add(message(r'$sent', room.client.userID!, 'hola'));
      chat.editSelectedEventAction();
      expect(composer.currentText, 'hola');
      offers.offer(room.id, request);
      expect(chat.editEvent.value, isNull);
      expect(composer.currentText, 'typed before\n$request');

      // In a reply, closing the reply would throw the offer away: the reply
      // is dropped, and what was typed in it stays.
      composer.textController.text = '';
      chat.replyAction(replyTo: message(r'$asked', ana, 'hola'));
      composer.textController.text = 'typed in the reply';
      offers.offer(room.id, request);
      expect(chat.replyEvent.value, isNull);
      expect(composer.currentText, 'typed in the reply\n$request');

      // A closed chat no longer listens, and the offer waits.
      await tester.pumpWidget(const SizedBox());
      offers.offer(room.id, request);
      expect(offers.take(room.id), request);
      // The profile reads the chat started carry 30 s timeouts.
      await tester.pump(const Duration(seconds: 61));
    }, () => MockClient((_) async => http.Response('{}', 400)));
  });
}
