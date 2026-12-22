import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/preset_avatars.dart';
import 'package:fluffychat/routes/profile/complete_profile_tile.dart';

/// The profile page asks for a photo and a bio while either is missing, opens
/// the missing one, never moves the bio field while someone types in it, and
/// never asks a managed student (client#9680).
void main() {
  const me = '@student:example.org';
  final ownPhoto = Uri.parse('mxc://example.org/own');

  setUp(ProtectedCourseStatusStore.instance.clear);
  tearDown(ProtectedCourseStatusStore.instance.clear);

  late List<String> opened;
  late TextEditingController bio;
  late FocusNode bioFocus;

  Future<Profile> profileWith(Uri? avatarUrl) =>
      Future.value(Profile(userId: me, avatarUrl: avatarUrl));

  /// The card above the bio field, as on the profile page.
  Future<void> pump(
    WidgetTester tester, {
    required Future<Profile> profile,
    String bioText = '',
  }) async {
    opened = [];
    bio = TextEditingController(text: bioText);
    bioFocus = FocusNode();
    addTearDown(bio.dispose);
    addTearDown(bioFocus.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              CompleteProfileTile(
                userId: me,
                ownProfile: profile,
                bio: bio,
                bioFocusNode: bioFocus,
                onAddPhoto: () => opened.add('photo'),
              ),
              TextField(controller: bio, focusNode: bioFocus),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a missing photo opens the photo choices first', (tester) async {
    await pump(tester, profile: profileWith(PresetAvatars.all.first));
    await tester.tap(find.byType(ListTile));
    await tester.pump();
    expect(opened, ['photo']);
    expect(bioFocus.hasFocus, isFalse);
  });

  testWidgets('with a photo, a missing bio opens the bio', (tester) async {
    await pump(tester, profile: profileWith(ownPhoto));
    await tester.tap(find.byType(ListTile));
    await tester.pump();
    expect(opened, isEmpty);
    expect(bioFocus.hasFocus, isTrue);
  });

  testWidgets('with a bio, a missing photo still asks for one', (tester) async {
    await pump(tester, profile: profileWith(null), bioText: 'I like jazz');
    await tester.tap(find.byType(ListTile));
    expect(opened, ['photo']);
  });

  testWidgets('hidden once the photo and bio are both set', (tester) async {
    await pump(tester, profile: profileWith(ownPhoto), bioText: 'I like jazz');
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('the bio field stays put while a bio is typed into it', (
    tester,
  ) async {
    await pump(tester, profile: profileWith(ownPhoto));
    await tester.tap(find.byType(ListTile));
    await tester.pump();
    final fieldTop = tester.getTopLeft(find.byType(TextField)).dy;

    await tester.enterText(find.byType(TextField), 'I like jazz');
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsOneWidget);
    expect(tester.getTopLeft(find.byType(TextField)).dy, fieldTop);

    bioFocus.unfocus();
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNothing);
  });

  testWidgets('clearing the bio brings the card back once the field is left', (
    tester,
  ) async {
    await pump(tester, profile: profileWith(ownPhoto), bioText: 'I like jazz');
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNothing);

    bioFocus.unfocus();
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsOneWidget);
  });

  testWidgets('a missing bio shows the card before the profile loads', (
    tester,
  ) async {
    final profile = Completer<Profile>();
    await pump(tester, profile: profile.future);
    expect(find.byType(ListTile), findsOneWidget);

    profile.complete(Profile(userId: me, avatarUrl: PresetAvatars.all.first));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ListTile));
    expect(opened, ['photo']);
  });

  testWidgets('hidden for a managed student, and when they become managed', (
    tester,
  ) async {
    await pump(tester, profile: profileWith(PresetAvatars.all.first));
    expect(find.byType(ListTile), findsOneWidget);

    ProtectedCourseStatusStore.instance.debugSet(
      me,
      const ProtectedCourseStatus(managedBy: ['!course:example.org']),
    );
    await tester.pump();
    expect(find.byType(ListTile), findsNothing);
  });
}
