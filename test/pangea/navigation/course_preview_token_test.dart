import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/token_params/add_course_token.dart';
import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/pangea/spaces/course_access_filter.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';

// The single-course PREVIEW state of the add-course flow (#7826) — the token
// predicate the shell keys the low sheet rest, the map's preview scope, and
// the camera padding on. See course-preview.instructions.md.
void main() {
  group('AddCoursePageTokenParam.isCoursePreview (#7826)', () {
    test('the browse list is not a preview; a tapped course is', () {
      const list = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.browse,
      );
      const preview = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.browse,
        previewRoomId: '!abc',
      );
      expect(list.isCoursePreview, isFalse);
      expect(preview.isCoursePreview, isTrue);
    });

    test(
      'the own list is not a preview; a selected plan is; the invite step is not',
      () {
        const list = AddCoursePageTokenParam(subpage: AddCourseSubpageEnum.own);
        const selected = AddCoursePageTokenParam(
          subpage: AddCourseSubpageEnum.own,
          createCourseId: 'plan-uuid',
        );
        const invite = AddCoursePageTokenParam(
          subpage: AddCourseSubpageEnum.own,
          createCourseId: 'plan-uuid',
          showNewCourseInvitePage: true,
        );
        expect(list.isCoursePreview, isFalse);
        expect(selected.isCoursePreview, isTrue);
        expect(invite.isCoursePreview, isFalse);
      },
    );

    test('only the start-my-own preview carries the access row (#9359)', () {
      const browse = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.browse,
        previewRoomId: '!abc',
      );
      const own = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.own,
        createCourseId: 'plan-uuid',
      );
      const invite = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.own,
        createCourseId: 'plan-uuid',
        showNewCourseInvitePage: true,
      );
      expect(browse.isCreateCoursePreview, isFalse);
      expect(own.isCreateCoursePreview, isTrue);
      expect(invite.isCreateCoursePreview, isFalse);
    });

    test('the enter-a-code page is never a preview', () {
      const code = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.private,
        privateCourseJoinCode: 'vj3pc8b',
      );
      expect(code.isCoursePreview, isFalse);
    });

    test('preview state survives the URL round-trip', () {
      const browse = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.browse,
        previewRoomId: '!room',
      );
      expect(
        AddCoursePageTokenParam.parse(browse.build()).isCoursePreview,
        isTrue,
      );

      const own = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.own,
        createCourseId: 'plan-uuid',
      );
      expect(
        AddCoursePageTokenParam.parse(own.build()).isCoursePreview,
        isTrue,
      );
    });
  });

  // The browse list's access pill rides the token like the language filter,
  // so it survives opening a preview and coming back (#9358).
  group('AddCoursePageTokenParam.accessFilter (#9358)', () {
    test('round-trips the URL, with and without a preview', () {
      for (final filter in CourseAccessFilter.values) {
        for (final previewRoomId in [null, '!room']) {
          final param = AddCoursePageTokenParam(
            subpage: AddCourseSubpageEnum.browse,
            initialLanguageFilter: 'es',
            previewRoomId: previewRoomId,
            accessFilter: filter,
          );
          expect(AddCoursePageTokenParam.parse(param.build()), param);
        }
      }
    });

    test('the default leaves the URL unchanged', () {
      const param = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.browse,
        initialLanguageFilter: 'es',
      );
      expect(param.build(), 'browse.les');
    });

    test('an unknown filter name opens the list unfiltered', () {
      expect(
        AddCoursePageTokenParam.parse('browse.les.rbogus').accessFilter,
        CourseAccessFilter.all,
      );
    });

    test('backing out of a preview keeps the filter', () {
      const preview = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.browse,
        previewRoomId: '!room',
        accessFilter: CourseAccessFilter.public,
      );
      expect(preview.poppedParam?.accessFilter, CourseAccessFilter.public);
    });

    test('the preview back button carries it from the open panel', () {
      final previewUrl = WorkspaceNav.openAddCoursePage(
        Uri.parse('/'),
        AddCourseSubpageEnum.browse,
        previewRoomId: '!room',
        accessFilter: CourseAccessFilter.restricted,
      );
      final backUrl = WorkspaceNav.openAddCoursePage(
        Uri.parse(previewUrl),
        AddCourseSubpageEnum.browse,
      );
      final list = parseOpenPanels(
        Uri.parse(backUrl),
      ).left.whereType<AddCoursePagePanelToken>().single.param!;
      expect(list.previewRoomId, isNull);
      expect(list.accessFilter, CourseAccessFilter.restricted);
    });
  });
  // The level rides the token on both lists, so it survives opening a preview
  // and coming back (#9409).
  group('AddCoursePageTokenParam.levelFilter (#9409)', () {
    test('round-trips the URL on both lists, with and without a preview', () {
      for (final level in [null, ...LanguageLevelTypeEnum.values]) {
        for (final preview in [false, true]) {
          final params = [
            AddCoursePageTokenParam(
              subpage: AddCourseSubpageEnum.browse,
              initialLanguageFilter: 'es',
              previewRoomId: preview ? '!room' : null,
              accessFilter: CourseAccessFilter.public,
              levelFilter: level,
            ),
            AddCoursePageTokenParam(
              subpage: AddCourseSubpageEnum.own,
              initialLanguageFilter: 'es',
              createCourseId: preview ? 'quest-1' : null,
              levelFilter: level,
            ),
          ];
          for (final param in params) {
            final parsed = AddCoursePageTokenParam.parse(param.build());
            expect(parsed, param);
            expect(parsed.levelFilter, level);
          }
        }
      }
    });

    test('every level leaves the URL unchanged', () {
      const param = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.own,
        initialLanguageFilter: 'es',
      );
      expect(param.build(), 'own.les');
    });

    test('an unknown level opens every level', () {
      expect(
        AddCoursePageTokenParam.parse('own.les.cbogus').levelFilter,
        isNull,
      );
    });

    test('backing out of either preview keeps the level', () {
      const browse = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.browse,
        previewRoomId: '!room',
        levelFilter: LanguageLevelTypeEnum.b2,
      );
      const own = AddCoursePageTokenParam(
        subpage: AddCourseSubpageEnum.own,
        createCourseId: 'quest-1',
        levelFilter: LanguageLevelTypeEnum.b2,
      );
      expect(browse.poppedParam?.levelFilter, LanguageLevelTypeEnum.b2);
      expect(own.poppedParam?.levelFilter, LanguageLevelTypeEnum.b2);
    });

    AddCoursePageTokenParam listAfter(String url) => parseOpenPanels(
      Uri.parse(url),
    ).left.whereType<AddCoursePagePanelToken>().single.param!;

    test('the preview back button carries it from the open panel', () {
      final previewUrl = WorkspaceNav.openAddCoursePage(
        Uri.parse('/'),
        AddCourseSubpageEnum.own,
        createCourseId: 'quest-1',
        levelFilter: LanguageLevelTypeEnum.b2,
      );
      final backUrl = WorkspaceNav.openAddCoursePage(
        Uri.parse(previewUrl),
        AddCourseSubpageEnum.own,
      );
      expect(listAfter(backUrl).createCourseId, isNull);
      expect(listAfter(backUrl).levelFilter, LanguageLevelTypeEnum.b2);
    });

    test('a preview opened after clearing the level drops the old one', () {
      final b2List = WorkspaceNav.openAddCoursePage(
        Uri.parse('/'),
        AddCourseSubpageEnum.own,
        levelFilter: LanguageLevelTypeEnum.b2,
      );
      final previewUrl = WorkspaceNav.openAddCoursePage(
        Uri.parse(b2List),
        AddCourseSubpageEnum.own,
        createCourseId: 'quest-1',
        allLevelsFilter: true,
      );
      expect(listAfter(previewUrl).levelFilter, isNull);
    });
  });

  group('RoomSubpageTokenParam.levelFilter (#9409)', () {
    test('the change-course list keeps its level through a course', () {
      const list = RoomSubpageTokenParam(
        subpage: RoomSubpageEnum.addcourse,
        initialLanguageFilter: 'es',
        levelFilter: LanguageLevelTypeEnum.b2,
      );
      expect(RoomSubpageTokenParam.parse(list.build()), list);

      const course = RoomSubpageTokenParam(
        subpage: RoomSubpageEnum.addcourse,
        courseId: 'course-1',
        initialLanguageFilter: 'es',
        levelFilter: LanguageLevelTypeEnum.b2,
      );
      final parsed = RoomSubpageTokenParam.parse(course.build());
      expect(parsed, course);
      expect(parsed.poppedParam, list);
    });

    test('an address without a level still parses', () {
      const list = RoomSubpageTokenParam(
        subpage: RoomSubpageEnum.addcourse,
        initialLanguageFilter: 'es',
      );
      expect(list.build(), isNot(contains('.c')));
      expect(RoomSubpageTokenParam.parse(list.build()).levelFilter, isNull);
    });
  });
}
