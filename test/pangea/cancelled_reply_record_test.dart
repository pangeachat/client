import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/choreographer/choreo_record_model.dart';
import 'package:fluffychat/routes/chat/reply_display.dart';
import 'activity_play_level/start_page_harness.dart';

/// Closing a reply empties the composer, and the record of what was in it must
/// go too. The next message would be sent with the dropped one's text in its
/// record, and scored against it (#10060). Closing an edit puts the unsent text
/// back, so its record stays, with what it knows of pasted text.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  testWidgets('a closed reply or edit leaves the composer its own record', (
    tester,
  ) async {
    await http.runWithClient(() async {
      final room = await h.mountSession(tester, PlayLevel.medium);
      final chat = tester.state<ChatController>(find.byType(ChatPageWithRoom));
      final composer = chat.choreographer;

      Event message(String id, String sender, String body) => Event(
        room: room,
        eventId: id,
        senderId: sender,
        type: EventTypes.Message,
        content: {'msgtype': 'm.text', 'body': body},
        originServerTs: DateTime(2026, 12, 15),
      );
      void type(String text) {
        for (final char in text.split('')) {
          composer.textController.text += char;
        }
      }

      // The X beside the reply or edit, pressed before a frame draws it: the
      // test font does not fit there.
      Future<void> close() async {
        final close = find.descendant(
          of: find.byType(ReplyDisplay),
          matching: find.widgetWithIcon(IconButton, Icons.close),
        );
        tester.widget<IconButton>(close).onPressed!();
        await tester.pump();
        expect(chat.replyEvent.value, isNull);
        expect(chat.editEvent.value, isNull);
      }

      Future<ChoreoRecordModel> recordSent() async {
        final text = composer.currentText;
        late ChoreoRecordModel record;
        await tester.runAsync(
          () async => record = (await composer.getMessageContent(text)).choreo!,
        );
        return record;
      }

      chat.replyAction(replyTo: message(r'$asked', ana, 'hola'));
      // Begins the record, as a check does, with nothing pasted.
      composer.onPaste('');
      type('vivo en casa');
      await close();
      expect(composer.currentText, isEmpty);
      type('voy');
      expect((await recordSent()).originalText, 'voy');

      // A paste goes into the record, and earns nothing.
      composer.textController.text += ' a casa';
      chat.selectedEvents.add(message(r'$sent', room.client.userID!, 'hola'));
      chat.editSelectedEventAction();
      expect(composer.currentText, 'hola');
      await close();
      expect(composer.currentText, 'voy a casa');
      expect((await recordSent()).pastedStrings, contains(' a casa'));

      await tester.pumpWidget(const SizedBox());
      // The profile reads the chat started carry 30 s timeouts.
      await tester.pump(const Duration(seconds: 61));
    }, () => MockClient((_) async => http.Response('{}', 400)));
  });
}
