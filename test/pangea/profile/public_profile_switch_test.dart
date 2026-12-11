import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/profile/public_profile_switch.dart';

/// The "found in search" switch is hidden for a managed student and shown for
/// anyone else, including before `/mine` has been read.
void main() {
  const me = '@student:example.org';

  setUp(ProtectedCourseStatusStore.instance.clear);
  tearDown(ProtectedCourseStatusStore.instance.clear);

  Future<void> pump(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: PublicProfileSwitch(userId: me, value: true, onChanged: (_) {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shown before the status is read', (tester) async {
    await pump(tester);
    expect(find.byType(SwitchListTile), findsOneWidget);
  });

  testWidgets('shown for a student no course manages', (tester) async {
    ProtectedCourseStatusStore.instance.debugSet(
      me,
      const ProtectedCourseStatus(),
    );
    await pump(tester);
    expect(find.byType(SwitchListTile), findsOneWidget);
  });

  testWidgets('hidden for a managed student, and when they become managed', (
    tester,
  ) async {
    await pump(tester);
    expect(find.byType(SwitchListTile), findsOneWidget);

    ProtectedCourseStatusStore.instance.debugSet(
      me,
      const ProtectedCourseStatus(managedBy: ['!course:example.org']),
    );
    await tester.pump();
    expect(find.byType(SwitchListTile), findsNothing);
  });
}
