import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'courses/course_missions_fixtures.dart';

/// A course preview reads the course's own Can-Do list and pins from the room
/// preview, as synapse-pangea-chat returns them to someone who has not joined
/// (client#9848): the list projected and emptied unless a course admin sent
/// it, the teacher settings cut down to the pins.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    dotenv.testLoad(fileInput: 'BOT_NAME=@bot:example.org');
    final tempDir = await Directory.systemTemp.createTemp('preview_list');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
  });

  Map<String, dynamic> state(Map<String, dynamic> content) => {
    'default': {'sender': kTeacher, 'state_key': '', 'content': content},
  };

  RoomSummaryResponse parse(Map<String, dynamic> events) =>
      RoomSummaryResponse.fromJson({
        'membership_summary': <String, String>{},
        ...events,
      }, l1Code: 'en');

  test('reads the list and the pins the preview returns', () {
    final summary = parse({
      PangeaEventTypes.courseMissions: state(
        copyContent(
          {
            'lo-2': ['b1'],
            'lo-1': ['a1', 'a2'],
          },
          revision: 4,
          notes: {'lo-2': 'Lesson 6'},
        ),
      ),
      PangeaEventTypes.teacherMode: state({
        'pinned_activities_by_objective': {
          'lo-1': ['a1'],
        },
      }),
    });

    final rules = summary.courseListRules;
    expect(rules.revision, 4);
    expect(rules.missions!.missions.map((m) => m.loId), ['lo-2', 'lo-1']);
    expect(rules.missions!.missions.first.note, 'Lesson 6');
    expect(rules.pins, {
      'lo-1': ['a1'],
    });
  });

  test('an emptied list (a non-admin sent it, or it was cleared) reads as no '
      'list, so the pins still count', () {
    final summary = parse({
      PangeaEventTypes.courseMissions: state(const {}),
      PangeaEventTypes.teacherMode: state({
        'pinned_activities_by_objective': {
          'lo-1': ['a1'],
        },
      }),
    });

    expect(summary.courseListRules.missions, isNull);
    expect(summary.courseListRules.revision, 0);
    expect(summary.courseListRules.pins, {
      'lo-1': ['a1'],
    });
  });

  test('a server that returns neither shows the plan, as before', () {
    final summary = parse(const {});

    expect(summary.courseListRules.missions, isNull);
    expect(summary.courseListRules.pins, isNull);
  });
}
