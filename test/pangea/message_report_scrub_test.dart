import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/routes/chat/events/extensions/pangea_event_extension.dart';
import 'get_test_client.dart';
import 'sentry_capture_harness.dart';

const _secret = 'mi número es 555 0100';

/// A report about a chat message names the message, never what it says.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a message that is not audio is reported without its text', () async {
    final sentry = SentryCaptureHarness();
    await sentry.init();
    addTearDown(sentry.close);
    final client = await getTestClient();
    addTearDown(client.dispose);
    final event = Event(
      type: EventTypes.Message,
      content: {'msgtype': MessageTypes.Text, 'body': _secret},
      senderId: '@learner:example.com',
      eventId: r'$text',
      originServerTs: DateTime.utc(2026),
      room: Room(id: '!room:example.com', client: client),
    );

    final report = await sentry.capture(() => event.getPangeaAudioFile());

    final data = jsonEncode([
      for (final crumb in report.breadcrumbs ?? <Never>[]) crumb.data,
    ]);
    expect(data, contains(r'$text'));
    expect(data, isNot(contains(_secret)));
  });
}
