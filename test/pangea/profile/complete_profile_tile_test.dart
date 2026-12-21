import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/profile/complete_profile_tile.dart';

/// The profile page asks for a photo and a bio while either is missing, opens
/// the missing one, and never asks a managed student (client#9680).
void main() {
  const me = '@student:example.org';

  setUp(ProtectedCourseStatusStore.instance.clear);
  tearDown(ProtectedCourseStatusStore.instance.clear);

  late List<String> opened;

  Future<void> pump(
    WidgetTester tester, {
    required bool needsPhoto,
    required bool needsBio,
  }) async {
    opened = [];
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: CompleteProfileTile(
            userId: me,
            needsPhoto: needsPhoto,
            needsBio: needsBio,
            onAddPhoto: () => opened.add('photo'),
            onAddBio: () => opened.add('bio'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a missing photo opens the photo choices first', (tester) async {
    await pump(tester, needsPhoto: true, needsBio: true);
    await tester.tap(find.byType(ListTile));
    expect(opened, ['photo']);
  });

  testWidgets('with a photo, a missing bio opens the bio', (tester) async {
    await pump(tester, needsPhoto: false, needsBio: true);
    await tester.tap(find.byType(ListTile));
    expect(opened, ['bio']);
  });

  testWidgets('hidden once the photo and bio are both set', (tester) async {
    await pump(tester, needsPhoto: false, needsBio: false);
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('hidden for a managed student, and when they become managed', (
    tester,
  ) async {
    await pump(tester, needsPhoto: true, needsBio: true);
    expect(find.byType(ListTile), findsOneWidget);

    ProtectedCourseStatusStore.instance.debugSet(
      me,
      const ProtectedCourseStatus(managedBy: ['!course:example.org']),
    );
    await tester.pump();
    expect(find.byType(ListTile), findsNothing);
  });
}
