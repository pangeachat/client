import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// An activity session speaks in the accent of the activity's place on Auto
/// (#10025), and [TtsController.tryToSpeak] learns the place only from the
/// `room` its caller passes. A caller that leaves it out compiles, passes
/// every other test and plays the default accent, which is how word taps and
/// read-aloud first missed it. So every call that knows its room, because
/// its listening probe names one, must also pass that room.
void main() {
  /// The argument list of each `TtsController.tryToSpeak(` call in [source].
  List<String> calls(String source) {
    final found = <String>[];
    var from = 0;
    while (true) {
      final start = source.indexOf('TtsController.tryToSpeak(', from);
      if (start < 0) return found;
      var depth = 0;
      var end = start;
      for (var i = source.indexOf('(', start); i < source.length; i++) {
        if (source[i] == '(') depth++;
        if (source[i] == ')') depth--;
        if (depth == 0) {
          end = i;
          break;
        }
      }
      found.add(source.substring(start, end + 1));
      from = end + 1;
    }
  }

  test('every tryToSpeak call that knows its room passes it', () {
    final missing = <String>[];
    var knowing = 0;
    for (final file
        in Directory('lib')
            .listSync(recursive: true)
            .whereType<File>()
            .where((f) => f.path.endsWith('.dart'))) {
      for (final call in calls(file.readAsStringSync())) {
        // `roomId: null` is a caller with no room to pass.
        if (!RegExp(r'\broomId:(?!\s*null\b)').hasMatch(call)) continue;
        knowing++;
        if (!RegExp(r'\broom:').hasMatch(call)) missing.add(file.path);
      }
    }
    // Guards the scan itself: a rename that matched nothing would pass.
    expect(knowing, greaterThanOrEqualTo(6));
    expect(missing, isEmpty);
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
