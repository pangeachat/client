import 'dart:io';

import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/room_summaries/room_summary_extension.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'courses/course_missions_fixtures.dart';

/// A course preview reads the course's own Can-Do list from the room preview,
/// as synapse-pangea-chat returns it to someone who has not joined
/// (client#9848): projected, and emptied unless a course admin sent it.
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

  RoomSummaryResponse parse(
    Map<String, dynamic> events, {
    bool isCourse = true,
  }) => RoomSummaryResponse.fromJson({
    'membership_summary': <String, String>{},
    if (isCourse) PangeaEventTypes.coursePlan: state({'uuid': 'quest-1'}),
    ...events,
  }, l1Code: 'en');

  test('reads the list the preview returns', () {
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
    });

    final rules = summary.courseListRules;
    expect(rules.problem, isNull);
    expect(rules.revision, 4);
    expect(rules.missions!.missions.map((m) => m.loId), ['lo-2', 'lo-1']);
    expect(rules.missions!.missions.first.note, 'Lesson 6');
  });

  test('an emptied list (a non-admin sent it, it could not be read, or it '
      "was cleared) is no list, so the preview shows none of the quest's "
      '(#9828)', () {
    final summary = parse({PangeaEventTypes.courseMissions: state(const {})});

    expect(summary.courseListRules.missions, isNull);
    expect(summary.courseListRules.problem, CourseListProblem.missing);
  });

  test(
    "no list at all is no list: the server returns every course's list "
    "(synapse-pangea-chat#409), so the preview shows none of the quest's",
    () {
      final summary = parse(const {});

      expect(summary.courseListRules.missions, isNull);
      expect(summary.courseListRules.problem, CourseListProblem.missing);
    },
  );

  test('a room with no course plan has no course list', () {
    final summary = parse({
      PangeaEventTypes.courseMissions: state(const {}),
    }, isCourse: false);

    expect(summary.courseListRules, same(CourseListRules.none));
  });
}
