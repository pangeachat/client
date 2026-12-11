import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/add_course_options.dart';

ProtectedCourseStatus _status({
  required bool managed,
  required bool? otherCourses,
  bool admin = false,
}) => ProtectedCourseStatus.fromJson({
  'courses': [
    if (managed) {'room_id': '!course:x', 'admin': admin},
  ],
  'controls': {
    'outside': {'other_courses': ?otherCourses},
  },
});

void main() {
  const userId = '@student:x';
  final store = ProtectedCourseStatusStore.instance;

  tearDown(store.clear);

  group('ProtectedCourseStatus.hidesAddCourse', () {
    test('a managed student with other courses off is not offered them', () {
      expect(_status(managed: true, otherCourses: false).hidesAddCourse, true);
    });

    test('the actions stay once the teacher turns other courses on', () {
      expect(_status(managed: true, otherCourses: true).hidesAddCourse, false);
    });

    test('an unmanaged account always keeps them', () {
      expect(
        _status(managed: false, otherCourses: false).hidesAddCourse,
        false,
      );
    });

    test('a course the account admins does not hide them', () {
      expect(
        _status(managed: true, admin: true, otherCourses: false).hidesAddCourse,
        false,
      );
    });

    test('a control /mine did not give hides nothing', () {
      expect(_status(managed: true, otherCourses: null).hidesAddCourse, false);
    });
  });

  group('AddCourseHiddenBuilder.hidesCoursesList', () {
    test('hidden for a managed student with joining off and fewer than 3', () {
      store.debugSet(userId, _status(managed: true, otherCourses: false));
      for (final n in [0, 1, 2]) {
        expect(AddCourseHiddenBuilder.hidesCoursesList(userId, n), true);
      }
      expect(AddCourseHiddenBuilder.hidesCoursesList(userId, 3), false);
    });

    test('shown while a course invitation waits', () {
      store.debugSet(userId, _status(managed: true, otherCourses: false));
      expect(
        AddCourseHiddenBuilder.hidesCoursesList(userId, 1, invitePending: true),
        false,
      );
    });

    test('shown while joining is on, or before the status is read', () {
      expect(AddCourseHiddenBuilder.hidesCoursesList(userId, 1), false);
      store.debugSet(userId, _status(managed: true, otherCourses: true));
      expect(AddCourseHiddenBuilder.hidesCoursesList(userId, 1), false);
    });
  });

  // Managed-accounts: while joining other courses is off, Start my own, Enter
  // code and Browse public courses are not shown; they return when `/mine`
  // says the control is on.
  testWidgets('the add-course actions follow the status store', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: AddCourseHiddenBuilder(
            userId: userId,
            builder: (context, hidden) =>
                hidden ? const SizedBox.shrink() : const AddCourseOptions(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // No read yet: nothing is hidden.
    expect(find.byType(FilledButton), findsNWidgets(3));

    store.debugSet(userId, _status(managed: true, otherCourses: false));
    await tester.pumpAndSettle();
    expect(find.byType(FilledButton), findsNothing);

    store.debugSet(userId, _status(managed: true, otherCourses: true));
    await tester.pumpAndSettle();
    expect(find.byType(FilledButton), findsNWidgets(3));
  });

  testWidgets(
    'asks for a fresh read on opening unless no course manages the account',
    (tester) async {
      const userId = '@student:example.org';
      final store = ProtectedCourseStatusStore.instance;
      addTearDown(store.clear);
      var reads = 0;
      Widget page() => MaterialApp(
        home: AddCourseHiddenBuilder(
          key: UniqueKey(),
          userId: userId,
          refresh: () async => reads++,
          builder: (context, hidden) => const SizedBox(),
        ),
      );

      // Not read yet: ask.
      await tester.pumpWidget(page());
      expect(reads, 1);

      // Known to be unmanaged: nothing to re-check.
      store.debugSet(userId, _status(managed: false, otherCourses: null));
      await tester.pumpWidget(page());
      expect(reads, 1);

      // Managed, whatever the control last said: it may have changed.
      store.debugSet(userId, _status(managed: true, otherCourses: true));
      await tester.pumpWidget(page());
      expect(reads, 2);
      store.debugSet(userId, _status(managed: true, otherCourses: false));
      await tester.pumpWidget(page());
      expect(reads, 3);
    },
  );
}
