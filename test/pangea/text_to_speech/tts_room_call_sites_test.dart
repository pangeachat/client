import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// An activity session speaks in the accent of the activity's place on Auto
/// (#10025), and [TtsController.tryToSpeak] learns the place only from the
/// `roomId` its caller passes. A caller that leaves it out compiles, passes
/// every other test and plays the default accent, which is how word taps and
/// read-aloud first missed it. So every call that knows its room, because
/// its listening probe names one, must also pass that room to playback: the
/// call names `roomId:` twice, once for the probe and once for playback.
void main() {
  /// The balanced `(...)` block that opens at the first [opener] in
  /// [source] from [from], or null.
  ({int start, int end})? block(String source, String opener, [int from = 0]) {
    final start = source.indexOf(opener, from);
    if (start < 0) return null;
    var depth = 0;
    for (var i = source.indexOf('(', start); i < source.length; i++) {
      if (source[i] == '(') depth++;
      if (source[i] == ')') depth--;
      if (depth == 0) return (start: start, end: i + 1);
    }
    return null;
  }

  /// A room id argument that is not `null`.
  final namesRoom = RegExp(r'\broomId:(?!\s*null\b)');

  test('every tryToSpeak call that knows its room passes it', () {
    final missing = <String>[];
    var knowing = 0;
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      final source = file.readAsStringSync();
      var from = 0;
      while (true) {
        final call = block(source, 'TtsController.tryToSpeak(', from);
        if (call == null) break;
        from = call.end;
        final text = source.substring(call.start, call.end);
        // Read-aloud builds its probe in `_listeningProbe`, which always
        // names the message's room.
        final helper = file.path.endsWith('message_read_aloud_controller.dart')
            ? block(text, '_listeningProbe(')
            : null;
        final probe = helper ?? block(text, 'DosageTtsListeningProbe(');
        if (probe == null) continue;
        if (helper == null &&
            !namesRoom.hasMatch(text.substring(probe.start, probe.end))) {
          continue;
        }
        knowing++;
        final rest = text.substring(0, probe.start) + text.substring(probe.end);
        if (!namesRoom.hasMatch(rest)) missing.add(file.path);
      }
    }
    // Guards the scan itself: a rename that matched nothing would pass.
    expect(knowing, greaterThanOrEqualTo(8));
    expect(missing, isEmpty);
  });

  test('read-aloud always names its room in its listening probe', () {
    final source = File(
      'lib/routes/chat/events/text_to_speech/message_read_aloud_controller.dart',
    ).readAsStringSync();
    final helper = block(source, 'DosageTtsListeningProbe _listeningProbe(');
    expect(helper, isNotNull);
    final body = source.substring(
      helper!.start,
      source.indexOf(';', helper.end),
    );
    expect(body, contains('roomId: room.id'));
  });

  test('the Listen button speaks in its room\'s activity accent', () {
    // `PangeaMessageEvent.requestTextToSpeech` saves audio into the room for
    // every member to reuse, so it must ask in the activity's accent.
    final source = File(
      'lib/routes/chat/events/event_wrappers/pangea_message_event.dart',
    ).readAsStringSync();
    final start = source.indexOf(
      'Future<PangeaAudioFile> requestTextToSpeech(',
    );
    expect(start, isNot(-1));
    final body = source.substring(start, source.indexOf('\n  }\n', start));
    expect(
      body,
      matches(RegExp(r'activityCountry:\s*room\.activityPlan\?\.country')),
    );
  });
}
