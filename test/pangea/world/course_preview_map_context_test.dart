import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/routes/world/map_context.dart';
import '../courses/course_missions_fixtures.dart';

// The course preview's map scope (#7826): a CourseMapContext subtype the map
// treats as course-scoped, distinguished for the preview-only behavior
// (auto-fit, banner, inert pins), plus the browse flow's room → plan-uuid
// resolution registry. See course-preview.instructions.md.
void main() {
  tearDown(() {
    MapContextController.set(const WorldMapContext());
    CoursePreviewPlans.clear('!room');
  });

  group('CoursePreviewMapContext', () {
    test('is a course scope, but never equal to the plain one', () {
      const plain = CourseMapContext('plan-uuid');
      const preview = CoursePreviewMapContext('plan-uuid');
      expect(preview, isA<CourseMapContext>());
      // Distinct in both directions — otherwise the context notifier would
      // treat a plain→preview scope change on the same plan as a no-op and
      // the map would never learn it is previewing.
      expect(preview == plain, isFalse);
      expect(plain == preview, isFalse);
      expect(
        const CoursePreviewMapContext('plan-uuid'),
        const CoursePreviewMapContext('plan-uuid'),
      );
      expect(
        const CoursePreviewMapContext('a'),
        isNot(const CoursePreviewMapContext('b')),
      );
    });

    test('two joined courses on one plan are distinct scopes (#9026)', () {
      const a = CourseMapContext('plan-uuid', spaceId: '!a:x');
      const b = CourseMapContext('plan-uuid', spaceId: '!b:x');
      expect(a, isNot(b));
      expect(a, const CourseMapContext('plan-uuid', spaceId: '!a:x'));
      expect(a, isNot(const CourseMapContext('plan-uuid')));
      // Switching between the two courses must reach the map.
      MapContextController.set(a);
      MapContextController.set(b);
      expect(MapContextController.notifier.value, b);
    });

    test('re-scoping the same plan from joined to preview notifies', () {
      MapContextController.set(const CourseMapContext('plan-uuid'));
      MapContextController.set(const CoursePreviewMapContext('plan-uuid'));
      expect(
        MapContextController.notifier.value,
        isA<CoursePreviewMapContext>(),
      );
    });
  });

  group('CoursePreviewPlans', () {
    test('publish stores the resolution and scopes the live map', () {
      CoursePreviewPlans.publish('!room', 'plan-uuid');
      expect(CoursePreviewPlans.planIdFor('!room'), 'plan-uuid');
      expect(
        MapContextController.notifier.value,
        const CoursePreviewMapContext('plan-uuid', roomId: '!room'),
      );
    });

    test("the live scope reads the course's own list (#9848)", () {
      final rules = CourseListRules(
        missions: CourseMissionsEvent.tryParse(
          copyContent({
            'lo-1': ['a1'],
          }),
        ),
      );
      CoursePreviewPlans.publish('!room', 'plan-uuid', rules: rules);
      final scope = MapContextController.notifier.value;
      expect(scope, isA<CoursePreviewMapContext>());
      expect((scope as CoursePreviewMapContext).listRules, same(rules));
    });

    test('two courses on one plan are distinct previews; a plan picked in '
        '"Start my own" reads no list', () {
      expect(
        const CoursePreviewMapContext('plan-uuid', roomId: '!a'),
        isNot(const CoursePreviewMapContext('plan-uuid', roomId: '!b')),
      );
      expect(
        const CoursePreviewMapContext('plan-uuid'),
        isNot(const CoursePreviewMapContext('plan-uuid', roomId: '!a')),
      );
      expect(
        const CoursePreviewMapContext('plan-uuid').listRules,
        same(CourseListRules.none),
      );
    });

    test('clear forgets the resolution and the list', () {
      CoursePreviewPlans.publish(
        '!room',
        'plan-uuid',
        rules: const CourseListRules(
          pins: {
            'lo-1': ['a1'],
          },
        ),
      );
      CoursePreviewPlans.clear('!room');
      expect(CoursePreviewPlans.planIdFor('!room'), isNull);
      expect(CoursePreviewPlans.rulesFor('!room'), isNull);
    });

    test('an unknown room resolves to null (map keeps its current scope)', () {
      expect(CoursePreviewPlans.planIdFor('!unknown'), isNull);
      expect(CoursePreviewPlans.planIdFor(null), isNull);
    });
  });
}
