import 'dart:math';
import 'dart:ui' show SemanticsHitTestBehavior;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/app_section.dart';
import 'package:fluffychat/features/tutorials/tutorial_target.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/world/left_panel/floor_chevron.dart';
import 'package:fluffychat/routes/world/map_pin_obstacles.dart';
import 'package:fluffychat/widgets/layouts/mobile_course_slot.dart';
import 'package:fluffychat/widgets/layouts/mobile_nav_widget.dart';

/// Coverage for the world_v2 single-column bottom chrome: one floating
/// rounded-corner box combining the 4-item nav rail with an expandable cavity
/// above it. Generalizes `MobileCourseSheet`'s per-key static height memory
/// (#7332) and its #7128 Semantics-labeled drag handle to three rest states
/// (collapsed / half / full) and any section or course key. See
/// "Single-column bottom nav" in routing.instructions.md.
void main() {
  // Each test starts from a clean height-memory so a prior test's expanded
  // key doesn't leak into the next widget's initial height.
  setUp(MobileNavWidget.resetHeightMemoryForTest);

  Future<void> pumpNav(
    WidgetTester tester, {
    AppSection activeSection = AppSection.world,
    Widget? cavityChild,
    String? cavityKey,
    String? cavityContextId,
    bool cavityDefaultsToPeek = false,
    bool cavityDefaultsToFull = false,
    void Function(AppSection section)? onSectionTap,
    VoidCallback? onCourseShortcutTap,
    double maxHeightFraction = 0.75,
    double? preferredCavityHeightPx,
    AppSection? cavitySection,
    bool courseShortcutHostsCavity = false,
    VoidCallback? onDismissed,
    ValueChanged<bool>? onCavityFullChanged,
    double keyboardInset = 0.0,
    Widget Function(Widget child)? chatsBadgeBuilder,
    Widget Function(Widget child)? coursesBadgeBuilder,
    bool tapBodyExpands = false,
    bool hideRail = false,
    bool rememberHeight = true,
    bool settle = true,
    bool showCourseShortcut = true,
    bool showCoursesItem = true,
    MobileCourseSlot? secondCourseSlot,
    Widget? topAttachment,
    bool topAttachmentWhileCollapsedOnly = false,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: MobileNavWidget(
            activeSection: activeSection,
            courseShortcutIcon: const Icon(Icons.add),
            courseShortcutLabel: 'Add a course',
            showCourseShortcut: showCourseShortcut,
            showCoursesItem: showCoursesItem,
            secondCourseSlot: secondCourseSlot,
            onCourseShortcutTap: onCourseShortcutTap ?? () {},
            onSectionTap: onSectionTap ?? (_) {},
            cavityChild: cavityChild,
            cavityKey: cavityKey,
            cavityContextId: cavityContextId,
            cavityDefaultsToPeek: cavityDefaultsToPeek,
            cavityDefaultsToFull: cavityDefaultsToFull,
            maxHeightFraction: maxHeightFraction,
            preferredCavityHeightPx: preferredCavityHeightPx,
            cavitySection: cavitySection,
            courseShortcutHostsCavity: courseShortcutHostsCavity,
            onDismissed: onDismissed,
            onCavityFullChanged: onCavityFullChanged,
            keyboardInset: keyboardInset,
            chatsBadgeBuilder: chatsBadgeBuilder,
            coursesBadgeBuilder: coursesBadgeBuilder,
            tapBodyExpands: tapBodyExpands,
            hideRail: hideRail,
            rememberHeight: rememberHeight,
            topAttachment: topAttachment,
            topAttachmentWhileCollapsedOnly: topAttachmentWhileCollapsedOnly,
          ),
        ),
      ),
    );
    if (settle) await tester.pumpAndSettle();
  }

  // Drop the widget from the tree (as a full-screen surface mounting over it
  // does), disposing its State, so the next pumpNav is a genuinely fresh mount.
  Future<void> unmountNav(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: const Scaffold(body: SizedBox.expand()),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder handleFinder() => find.byWidgetPredicate(
    (w) =>
        w is GestureDetector &&
        w.onVerticalDragUpdate != null &&
        w.onTap != null,
  );

  // The cavity's rendered height = its animated rest height minus the (instant)
  // keyboard trim. It lives on the SizedBox keyed 'navCavityBox' inside the
  // cavity's TweenAnimationBuilder; absent (0) when there is no cavity.
  double cavityHeightOf(WidgetTester tester) {
    final finder = find.byKey(const ValueKey('navCavityBox'));
    if (finder.evaluate().isEmpty) return 0.0;
    return tester.getSize(finder).height;
  }

  group('rail', () {
    testWidgets('renders 4 items and highlights the active section', (
      tester,
    ) async {
      await pumpNav(tester, activeSection: AppSection.chats);

      // World (Pangea logo button), Chats, Courses (map icon), course shortcut.
      final worldButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip('World'),
          matching: find.byType(IconButton),
        ),
      );
      final chatsButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip(RegExp('All chats*')),
          matching: find.byType(IconButton),
        ),
      );
      final coursesButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byTooltip('Courses'),
          matching: find.byType(IconButton),
        ),
      );

      expect(worldButton.isSelected, isFalse);
      expect(chatsButton.isSelected, isTrue);
      expect(coursesButton.isSelected, isFalse);

      // The course shortcut renders too (4th item), addressed by its label.
      expect(find.byTooltip('Add a course'), findsOneWidget);
    });

    testWidgets('section taps invoke onSectionTap with the right section', (
      tester,
    ) async {
      final tapped = <AppSection>[];
      await pumpNav(
        tester,
        activeSection: AppSection.world,
        onSectionTap: tapped.add,
      );
      await tester.tap(
        find.ancestor(
          of: find.byTooltip(RegExp('All chats*')),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Courses'));
      await tester.pumpAndSettle();

      expect(tapped, [AppSection.chats, AppSection.courses]);
    });

    testWidgets('a hidden course shortcut is not drawn at all', (tester) async {
      // A managed student with no course and adding one turned off: the slot
      // is hidden, not shown locked (managed-accounts.instructions.md).
      await pumpNav(tester, showCourseShortcut: false);

      expect(find.byTooltip('Add a course'), findsNothing);
      expect(find.byTooltip('Courses'), findsOneWidget);
    });

    testWidgets('a hidden Courses item is not drawn', (tester) async {
      // A managed student with fewer than 3 courses and joining off: the
      // list would only repeat their courses (managed-accounts.instructions.md).
      await pumpNav(tester, showCoursesItem: false);

      expect(find.byTooltip('Courses'), findsNothing);
      expect(find.byTooltip('Add a course'), findsOneWidget);
    });

    testWidgets('the tour\'s Courses step points at the shortcut instead', (
      tester,
    ) async {
      bool tourTargetAbove(String tooltip) => find
          .ancestor(
            of: find.byTooltip(tooltip),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is TutorialTarget &&
                  w.targetId == TutorialTargetIds.navCourses,
            ),
          )
          .evaluate()
          .isNotEmpty;

      await pumpNav(tester);
      expect(tourTargetAbove('Add a course'), isFalse);

      await pumpNav(tester, showCoursesItem: false);
      expect(tourTargetAbove('Add a course'), isTrue);
    });

    testWidgets('a second course follows the shortcut and opens on tap', (
      tester,
    ) async {
      var tapped = false;
      await pumpNav(
        tester,
        showCoursesItem: false,
        secondCourseSlot: MobileCourseSlot(
          icon: const Icon(Icons.school),
          label: 'Second course',
          selected: false,
          hostsCavity: false,
          onTap: () => tapped = true,
        ),
      );

      expect(find.byTooltip('Courses'), findsNothing);
      // The shortcut holds the first course in the Courses list's order, so
      // the second comes after it.
      expect(
        tester.getCenter(find.byTooltip('Second course')).dx,
        greaterThan(tester.getCenter(find.byTooltip('Add a course')).dx),
      );
      await tester.tap(find.byTooltip('Second course'));
      await tester.pumpAndSettle();
      expect(tapped, isTrue);
    });

    testWidgets('course shortcut tap invokes onCourseShortcutTap', (
      tester,
    ) async {
      var tapped = false;
      await pumpNav(tester, onCourseShortcutTap: () => tapped = true);

      await tester.tap(find.byTooltip('Add a course'));
      await tester.pumpAndSettle();

      expect(tapped, isTrue);
    });

    testWidgets(
      'the injected badge wraps the Chats item — and only the Chats item '
      '(#8129)',
      (tester) async {
        // The shell injects the all-chats unread badge (UnreadRoomsBadge over
        // its sync stream) through this seam so the widget itself stays free
        // of Matrix lookups. The contract here: whatever is injected must
        // enclose exactly the Chats rail button.
        const badgeKey = ValueKey('chatsUnreadBadge');
        await pumpNav(
          tester,
          chatsBadgeBuilder: (child) =>
              KeyedSubtree(key: badgeKey, child: child),
        );

        expect(
          find.descendant(
            of: find.byKey(badgeKey),
            matching: find.ancestor(
              of: find.byTooltip(RegExp('All chats*')),
              matching: find.byType(IconButton),
            ),
          ),
          findsOneWidget,
          reason: 'the badge must enclose the Chats rail item',
        );
        for (final other in ['World', 'Courses', 'Add a course']) {
          expect(
            find.descendant(
              of: find.byKey(badgeKey),
              matching: find.byTooltip(other),
            ),
            findsNothing,
            reason: 'only the Chats item carries the unread badge',
          );
        }
      },
    );

    testWidgets(
      'the injected badge wraps the Courses item — and only the Courses item '
      '(#8190)',
      (tester) async {
        // Same seam as the Chats badge, for the invited-course envelope the
        // shell injects when a course invitation is pending.
        const badgeKey = ValueKey('invitedCourseBadge');
        await pumpNav(
          tester,
          coursesBadgeBuilder: (child) =>
              KeyedSubtree(key: badgeKey, child: child),
        );

        expect(
          find.descendant(
            of: find.byKey(badgeKey),
            matching: find.ancestor(
              of: find.byTooltip('Courses'),
              matching: find.byType(IconButton),
            ),
          ),
          findsOneWidget,
          reason: 'the badge must enclose the Courses rail item',
        );
        for (final other in ['World', 'All chats', 'Add a course']) {
          expect(
            find.descendant(
              of: find.byKey(badgeKey),
              matching: find.byTooltip(other),
            ),
            findsNothing,
            reason: 'only the Courses item carries the invite badge',
          );
        }
      },
    );

    testWidgets('a badged Chats item still taps through to onSectionTap', (
      tester,
    ) async {
      final tapped = <AppSection>[];
      await pumpNav(
        tester,
        onSectionTap: tapped.add,
        // A wrapper that adds real chrome around the button, like the badge
        // Stack does — the tap must reach the button through it.
        chatsBadgeBuilder: (child) =>
            Padding(padding: const EdgeInsets.all(2.0), child: child),
      );

      await tester.tap(
        find.ancestor(
          of: find.byTooltip(RegExp('All chats*')),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pumpAndSettle();

      expect(tapped, [AppSection.chats]);
    });
  });

  testWidgets('the Courses item and the number on it read as one button', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpNav(
      tester,
      // The shape of the course number's badge: a labelled mark stacked on
      // the button.
      coursesBadgeBuilder: (child) => Stack(
        children: [
          child,
          Semantics(
            label: '2 waiting',
            child: const SizedBox.square(dimension: 8),
          ),
        ],
      ),
    );

    final node = tester
        .getSemantics(find.bySemanticsLabel('2 waiting'))
        .getSemanticsData();
    expect(node.tooltip, 'Courses');
    expect(node.flagsCollection.isButton, isTrue);
    semantics.dispose();
  });

  group('cavity open height', () {
    testWidgets('a section cavity opens at half height by default', (
      tester,
    ) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        cavityDefaultsToPeek: false,
        maxHeightFraction: 0.75,
      );

      final screenHeight = 800.0;
      final maxHeightPx = screenHeight * 0.75;
      expect(cavityHeightOf(tester), closeTo(maxHeightPx * 0.5, 1.0));
    });

    testWidgets('a full-default cavity opens at full height (#8659)', (
      tester,
    ) async {
      // The add-course subpages (start my own / browse public / the course
      // preview) show content unrelated to the map behind them, so they open
      // at the full growth bound rather than half.
      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavityChild: const Text('Browse public courses'),
        cavityKey: 'addcoursepage',
        cavityDefaultsToFull: true,
        maxHeightFraction: 0.75,
      );

      final maxHeightPx = 800.0 * 0.75;
      expect(cavityHeightOf(tester), closeTo(maxHeightPx, 1.0));
    });

    testWidgets('a content-fit preferred height replaces half as the '
        'default open height', (tester) async {
      // The chats sheet opens showing all its chats: the shell passes the
      // content height and the cavity opens exactly there, not at 0.5.
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
        preferredCavityHeightPx: 240.0,
      );
      expect(cavityHeightOf(tester), closeTo(240.0, 1.0));
    });

    testWidgets('a preferred height beyond the cap clamps to the cap', (
      tester,
    ) async {
      // Long chat list: the fit height exceeds the space below the analytics
      // bar, so the sheet opens at the cap and scrolls.
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
        preferredCavityHeightPx: 5000.0,
      );
      final maxHeightPx = 800.0 * 0.75;
      expect(cavityHeightOf(tester), closeTo(maxHeightPx, 1.0));
    });

    testWidgets('a course cavity opens at a small peek by default', (
      tester,
    ) async {
      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-a',
        cavityDefaultsToPeek: true,
        maxHeightFraction: 0.75,
      );

      final maxHeightPx = 800.0 * 0.75;
      final height = cavityHeightOf(tester);
      // The designed 204px peek — the compact course header (title, the
      // Can-Do stars, the Can-Do on show and its bar), sections below the
      // fold (#7597): above 0 (rail-only) and clearly
      // short of half. Before the rest state was derived per-build, a cold
      // mount resolved against a zero max height and rendered the 0.2 fallback
      // (120px) instead.
      expect(height, closeTo(204.0, 1.0));
      expect(height, lessThan(maxHeightPx * 0.5));
    });

    testWidgets(
      'a course covered by a chat and reopened restores its height (#7332)',
      (tester) async {
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        final peek = cavityHeightOf(tester);

        // Expand to full (tap-the-body, #7609).
        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();
        final expanded = cavityHeightOf(tester);
        expect(expanded, greaterThan(peek));

        // A chat opening over the course DISPOSES the nav widget (the shell
        // drops it under a full-screen focus); closing the chat mounts it fresh.
        // The course context (`?c=`) never left — the course was only covered —
        // so it must reopen at the height the learner left it, not peek (#7332).
        await unmountNav(tester);
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        expect(cavityHeightOf(tester), closeTo(expanded, 1.0));
      },
    );

    testWidgets(
      'a course keeps its height across opening and closing an activity (#7332)',
      (tester) async {
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        final peek = cavityHeightOf(tester);

        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();
        final expanded = cavityHeightOf(tester);
        expect(expanded, greaterThan(peek));

        // Open an activity from the course: it rides the SAME cavity (the key
        // swaps course->activity) but keeps the course context, so it must NOT
        // forget the course's height. Then close the activity back to the card.
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Activity plan'),
          cavityKey: 'activity-x',
          cavityContextId: 'course-a',
        );
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        expect(cavityHeightOf(tester), closeTo(expanded, 1.0));
      },
    );

    testWidgets(
      'a course reopened after a session started from its activity comes '
      'back expanded (#9632)',
      (tester) async {
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        final peek = cavityHeightOf(tester);

        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();
        final expanded = cavityHeightOf(tester);
        expect(expanded, greaterThan(peek));

        // The activity takes the course's cavity, then the session's chat
        // covers everything and drops the widget; closing the session seats
        // the course card again under the same context.
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Activity plan'),
          cavityKey: 'activity-x',
          cavityContextId: 'course-a',
        );
        await unmountNav(tester);
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        expect(cavityHeightOf(tester), closeTo(expanded, 1.0));
      },
    );

    testWidgets(
      'a course genuinely closed reopens at peek, not its last height (#7609)',
      (tester) async {
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        final peek = cavityHeightOf(tester);

        // Expand to full, then LEAVE the course context — World clears `?c=`
        // (the only thing besides picking another course that resets scope).
        // That, unlike a covering chat or an in-course activity, forgets the
        // height (#7609).
        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), greaterThan(peek));
        await pumpNav(tester, activeSection: AppSection.world);

        // Reopening the same course arrives at the default peek — the
        // deterministic entry state; the expanded height was forgotten on close.
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityContextId: 'course-a',
          cavityDefaultsToPeek: true,
        );
        expect(cavityHeightOf(tester), closeTo(peek, 1.0));
      },
    );

    group("a course's page after the course was left small", () {
      Future<void> pumpCourse(WidgetTester tester) => pumpNav(
        tester,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-a',
        cavityContextId: 'course-a',
        cavityDefaultsToPeek: true,
        courseShortcutHostsCavity: true,
      );

      Future<void> pumpCoursePage(WidgetTester tester) => pumpNav(
        tester,
        cavityChild: const Text('Invite page'),
        cavityKey: 'course-a',
        cavityContextId: 'course-a',
        courseShortcutHostsCavity: true,
      );

      // Expands the course and collapses it again, so its small height is
      // remembered, not just its default.
      Future<double> leaveCourseSmall(WidgetTester tester) async {
        await pumpCourse(tester);
        final peek = cavityHeightOf(tester);
        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), greaterThan(peek));
        await tester.tap(find.byTooltip('Add a course'));
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), closeTo(peek, 1.0));
        return peek;
      }

      const half = 800.0 * 0.75 / 2;

      testWidgets('opens visible from another sheet, and its icon brings it '
          'back', (tester) async {
        final peek = await leaveCourseSmall(tester);
        await pumpNav(
          tester,
          cavityChild: const Text('Activity plan'),
          cavityKey: 'activity-x',
          cavityContextId: 'course-a',
        );

        await pumpCoursePage(tester);
        expect(cavityHeightOf(tester), closeTo(half, 1.0));

        await tester.tap(find.byTooltip('Add a course'));
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), 0.0);
        await tester.tap(find.byTooltip('Add a course'));
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), closeTo(half, 1.0));

        // Reopening the page is not choosing a height for the course.
        await pumpCourse(tester);
        expect(cavityHeightOf(tester), closeTo(peek, 1.0));
      });

      testWidgets('opens visible from the small course, which comes back '
          'small', (tester) async {
        final peek = await leaveCourseSmall(tester);

        await pumpCoursePage(tester);
        expect(cavityHeightOf(tester), closeTo(half, 1.0));

        await pumpCourse(tester);
        expect(cavityHeightOf(tester), closeTo(peek, 1.0));
      });
    });

    testWidgets('tapping the sheet body at peek expands to full (#7609)', (
      tester,
    ) async {
      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-a',
        cavityDefaultsToPeek: true,
      );
      final peek = cavityHeightOf(tester);

      // The tap lands on the card content, not the handle or a button —
      // the cavity-wide detector claims it.
      await tester.tap(find.text('Course card'));
      await tester.pumpAndSettle();

      expect(cavityHeightOf(tester), closeTo(800.0 * 0.75, 1.0));
      expect(cavityHeightOf(tester), greaterThan(peek));
    });

    testWidgets(
      'tapping the sheet body while expanded does NOT collapse or fall '
      'through (#7609)',
      (tester) async {
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityDefaultsToPeek: true,
        );
        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();
        final full = cavityHeightOf(tester);

        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();

        expect(cavityHeightOf(tester), closeTo(full, 1.0));
      },
    );

    testWidgets('dragging the sheet body resizes, not just the handle '
        '(#7609)', (tester) async {
      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-a',
        cavityDefaultsToPeek: true,
      );
      final peek = cavityHeightOf(tester);

      await tester.drag(find.text('Course card'), const Offset(0, -400));
      await tester.pumpAndSettle();

      expect(cavityHeightOf(tester), greaterThan(peek));
    });
  });

  group('handle', () {
    testWidgets('tap toggles half <-> full', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );

      final maxHeightPx = 800.0 * 0.75;
      expect(cavityHeightOf(tester), closeTo(maxHeightPx * 0.5, 1.0));

      await tester.tap(handleFinder());
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(maxHeightPx, 1.0));

      await tester.tap(handleFinder());
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(maxHeightPx * 0.5, 1.0));
    });

    // Half of the first sheet is under the 204px small course. The second is
    // shorter than the small course, which stops at nine tenths of it.
    for (final (fraction, full) in [(0.4, 320.0), (0.25, 200.0)]) {
      testWidgets('in a ${full}px sheet the course handle toggles full and the '
          'small course, which still opens', (tester) async {
        Future<void> tapHandle() async {
          // The small course's body opens it too; the handle comes first.
          await tester.tap(handleFinder().first);
          await tester.pumpAndSettle();
        }

        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityDefaultsToPeek: true,
          maxHeightFraction: fraction,
        );
        await tapHandle();
        expect(cavityHeightOf(tester), closeTo(full, 1.0));
        await tapHandle();
        expect(cavityHeightOf(tester), closeTo(min(204.0, full * 0.9), 1.0));

        // It is the small course, not a half one: a tap on its body opens it.
        await tester.tap(find.text('Course card'));
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), closeTo(full, 1.0));
      });
    }

    testWidgets('drag up grows the cavity, drag down shrinks it', (
      tester,
    ) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );

      final beforeUp = cavityHeightOf(tester);
      await tester.drag(handleFinder(), const Offset(0, -300));
      await tester.pumpAndSettle();
      final afterUp = cavityHeightOf(tester);
      expect(
        afterUp,
        greaterThan(beforeUp),
        reason: 'dragging the handle up must grow the cavity',
      );

      await tester.drag(handleFinder(), const Offset(0, 600));
      await tester.pumpAndSettle();
      final afterDown = cavityHeightOf(tester);
      expect(
        afterDown,
        lessThan(afterUp),
        reason: 'dragging the handle down must shrink the cavity',
      );
    });

    testWidgets(
      'a section sheet dragged fully down reopens at a real height (#7510)',
      (tester) async {
        await pumpNav(
          tester,
          activeSection: AppSection.chats,
          cavitySection: AppSection.chats,
          cavityChild: const Text('Chat list'),
          cavityKey: 'chats',
          maxHeightFraction: 0.75,
        );
        expect(cavityHeightOf(tester), greaterThan(0.0));

        // Drag the handle all the way down: the sheet dismisses to 0px (no
        // handle left to grab) — a dismissal, not a height preference.
        await tester.drag(handleFinder(), const Offset(0, 700));
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), 0.0);

        // The rail item must reopen it at a usable height, NOT the
        // remembered zero (the #7510 stuck state).
        await tester.tap(
          find.ancestor(
            of: find.byTooltip(RegExp('All chats*')),
            matching: find.byType(IconButton),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          cavityHeightOf(tester),
          greaterThan(100.0),
          reason: 'reopening after a drag-to-zero must restore a real height',
        );
      },
    );

    testWidgets(
      'the handle is its own tappable semantics node, not merged into the '
      'scrollable cavity (#7927)',
      (tester) async {
        // The activity-plan cavity (non-peek, dismiss-on-close): its outer
        // cavity GestureDetector carries the vertical-drag (scroll) actions but
        // no tap of its own. The handle must still surface as its OWN button
        // node. If it merges into the scrollable cavity node — inheriting
        // scrollUp/scrollDown — Flutter web's accessibility layer stops
        // delivering the tap, so clicking the handle does nothing and the sheet
        // can only be dragged (the #7927 report: reproduced on Opera/Windows,
        // where the a11y layer is active, but not on Chrome, where it isn't).
        final semantics = tester.ensureSemantics();
        await pumpNav(
          tester,
          cavityChild: const Text('Activity plan'),
          cavityKey: 'activity-a',
          onDismissed: () {},
        );

        final l10n = L10n.of(tester.element(find.byType(MobileNavWidget)));

        // Walk to the semantics root from any node, then collect every node
        // carrying the handle label.
        SemanticsNode root = tester.getSemantics(find.byType(MobileNavWidget));
        while (root.parent != null) {
          root = root.parent!;
        }

        final labelled = <SemanticsData>[];
        void collect(SemanticsNode node) {
          final data = node.getSemanticsData();
          if (data.label.contains(l10n.resizeCoursePanel)) labelled.add(data);
          node.visitChildren((child) {
            collect(child);
            return true;
          });
        }

        collect(root);

        expect(
          labelled,
          hasLength(1),
          reason: 'the handle must surface as exactly one semantics node',
        );
        final handle = labelled.single;

        expect(
          handle.hasAction(SemanticsAction.tap),
          isTrue,
          reason: 'the handle node must run the resize toggle on tap',
        );
        // The crux of #7927: a handle merged into the scrollable cavity node
        // would inherit its scroll actions (and the hosted content's label),
        // and that scrollable+tappable node drops the tap on Flutter web.
        expect(
          handle.hasAction(SemanticsAction.scrollUp),
          isFalse,
          reason: 'the handle must be its own node, not the scrollable cavity',
        );
        expect(handle.hasAction(SemanticsAction.scrollDown), isFalse);
        expect(
          handle.label,
          l10n.resizeCoursePanel,
          reason: 'a merged node would also carry the cavity content label',
        );

        semantics.dispose();
      },
    );
  });

  group('the toggle keys on what the cavity hosts (#7537)', () {
    testWidgets(
      'Courses tap NAVIGATES to the hub while a course sheet is hosted, '
      'even though the highlight resolves to Courses',
      (tester) async {
        AppSection? tapped;
        await pumpNav(
          tester,
          // A selected course: highlight says Courses, but the cavity hosts
          // the COURSE sheet (cavitySection null), not the hub.
          activeSection: AppSection.courses,
          cavitySection: null,
          cavityChild: const Text('Course sheet'),
          cavityKey: 'course-a',
          cavityDefaultsToPeek: true,
          onSectionTap: (s) => tapped = s,
        );
        final before = cavityHeightOf(tester);

        await tester.tap(find.byTooltip('Courses'));
        await tester.pumpAndSettle();

        expect(
          tapped,
          AppSection.courses,
          reason: 'the tap must navigate to the hub, not toggle the sheet',
        );
        expect(cavityHeightOf(tester), closeTo(before, 1.0));
      },
    );

    testWidgets('Courses tap toggles when the cavity hosts the hub itself', (
      tester,
    ) async {
      AppSection? tapped;
      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavitySection: AppSection.courses,
        cavityChild: const Text('Courses hub'),
        cavityKey: 'addcourse',
        onSectionTap: (s) => tapped = s,
      );
      expect(cavityHeightOf(tester), greaterThan(0.0));

      await tester.tap(find.byTooltip('Courses'));
      await tester.pumpAndSettle();

      expect(tapped, isNull, reason: 'the active hub tap is a toggle');
      expect(cavityHeightOf(tester), 0.0);
    });

    testWidgets('the course shortcut toggles its own hosted sheet instead of a '
        'same-URL no-op', (tester) async {
      var shortcutTaps = 0;
      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavitySection: null,
        courseShortcutHostsCavity: true,
        cavityChild: const Text('Course sheet'),
        cavityKey: 'course-a',
        cavityDefaultsToPeek: true,
        onCourseShortcutTap: () => shortcutTaps++,
      );
      final peek = cavityHeightOf(tester);
      expect(peek, greaterThan(0.0));

      // A peek cavity has a FLOOR rather than a close (#8816), so the toggle
      // runs between the peek and full and no tap takes the course menu off
      // screen. At the peek the tap EXPANDS, still without navigating.
      await tester.tap(find.byTooltip('Add a course'));
      await tester.pumpAndSettle();
      expect(shortcutTaps, 0);
      expect(cavityHeightOf(tester), greaterThan(peek));

      // Expanded -> tap returns to the peek, never to 0.
      await tester.tap(find.byTooltip('Add a course'));
      await tester.pumpAndSettle();
      expect(shortcutTaps, 0);
      expect(cavityHeightOf(tester), closeTo(peek, 1.0));
    });

    testWidgets(
      'the `+` shortcut toggles the add-course hub it is showing (#8098)',
      (tester) async {
        // With no courses joined the 4th slot IS the `+` add-course button, so
        // the hub is its own surface and the Courses item beside it toggles the
        // very same cavity. Distinct from the course-sheet case above: a
        // SECTION cavity is not a peek, so the collapse renders 0px and the
        // re-expand comes from the remembered content-fit height, not a peek.
        var shortcutTaps = 0;
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavitySection: AppSection.courses,
          courseShortcutHostsCavity: true,
          cavityChild: const Text('Courses hub'),
          cavityKey: 'addcourse',
          onCourseShortcutTap: () => shortcutTaps++,
        );
        final open = cavityHeightOf(tester);
        expect(open, greaterThan(0.0));

        await tester.tap(find.byTooltip('Add a course'));
        await tester.pumpAndSettle();
        expect(shortcutTaps, 0, reason: 'the active hub tap is a toggle');
        expect(cavityHeightOf(tester), 0.0);

        await tester.tap(find.byTooltip('Add a course'));
        await tester.pumpAndSettle();
        expect(shortcutTaps, 0);
        expect(cavityHeightOf(tester), closeTo(open, 1.0));
      },
    );

    testWidgets(
      'the course shortcut navigates when its course is NOT the hosted sheet',
      (tester) async {
        var shortcutTaps = 0;
        await pumpNav(
          tester,
          activeSection: AppSection.chats,
          cavitySection: AppSection.chats,
          cavityChild: const Text('Chat list'),
          cavityKey: 'chats',
          onCourseShortcutTap: () => shortcutTaps++,
        );

        await tester.tap(find.byTooltip('Add a course'));
        await tester.pumpAndSettle();
        expect(shortcutTaps, 1);
      },
    );
  });

  group('course shortcut is its own semantics node (#7944)', () {
    testWidgets(
      'the course shortcut surfaces as a standalone tappable node, not merged '
      'into the rail container',
      (tester) async {
        // The other three rail items are IconButtons, which stand alone. The
        // course shortcut is a custom InkWell; without `container: true` its
        // tap + selected state merged UP into the rail's "Navigation options"
        // node, leaving it with no node of its own. On Flutter web with the
        // accessibility layer active (Firefox / release builds), a tap on that
        // merged rail node dispatched to the live map behind and fell through —
        // so a collapsed course could never be re-expanded by the shortcut
        // (#7944; the sibling web-semantics tap loss of #7927 / #7803). Forcing
        // the shortcut into its own container node fixes it.
        final semantics = tester.ensureSemantics();
        await pumpNav(
          tester,
          activeSection: AppSection.courses,
          cavitySection: null,
          courseShortcutHostsCavity: true,
          cavityChild: const Text('Course card'),
          cavityKey: 'course-a',
          cavityDefaultsToPeek: true,
        );

        final l10n = L10n.of(tester.element(find.byType(MobileNavWidget)));

        SemanticsNode root = tester.getSemantics(find.byType(MobileNavWidget));
        while (root.parent != null) {
          root = root.parent!;
        }

        SemanticsData? shortcut;
        SemanticsData? railContainer;
        void collect(SemanticsNode node) {
          final data = node.getSemanticsData();
          if (data.label == 'Add a course') shortcut = data;
          if (data.label == l10n.navOptionsLabel) railContainer = data;
          node.visitChildren((child) {
            collect(child);
            return true;
          });
        }

        collect(root);

        expect(
          shortcut,
          isNotNull,
          reason:
              'the course shortcut must surface as its own labelled node, not '
              'be absorbed into the rail container',
        );
        expect(
          shortcut!.hasAction(SemanticsAction.tap),
          isTrue,
          reason: 'the standalone shortcut node must carry its own tap action',
        );

        // The crux of #7944: the rail container must NOT carry the shortcut's
        // tap — a merged tap on the wide rail node is what Firefox dropped to
        // the map.
        expect(
          railContainer,
          isNotNull,
          reason: 'the rail container node should still exist',
        );
        expect(
          railContainer!.hasAction(SemanticsAction.tap),
          isFalse,
          reason: 'the rail container must not absorb the shortcut tap',
        );

        semantics.dispose();
      },
    );
  });

  group('tap-outside collapse', () {
    testWidgets(
      'tapping outside collapses (ephemeral — no navigation), and the rail '
      'item re-expands to the remembered height',
      (tester) async {
        await pumpNav(
          tester,
          activeSection: AppSection.chats,
          cavitySection: AppSection.chats,
          cavityChild: const Text('Chat list'),
          cavityKey: 'chats',
          maxHeightFraction: 0.75,
        );

        final maxHeightPx = 800.0 * 0.75;
        // Expand to full first so the collapse is unambiguous.
        await tester.tap(handleFinder());
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), closeTo(maxHeightPx, 1.0));

        // Tap far above the floating widget — outside its bounds. The widget
        // mounts Positioned.fill so its barrier spans the whole screen.
        await tester.tapAt(const Offset(200, 20));
        await tester.pumpAndSettle();

        expect(cavityHeightOf(tester), 0.0);
        expect(
          find.text('Chat list'),
          findsNothing,
          reason: 'collapsed hides the cavity content but closes nothing',
        );

        // Tapping the still-active rail item re-expands to the remembered
        // (full) height rather than the section default (half).
        await tester.tap(
          find.ancestor(
            of: find.byTooltip(RegExp('All chats*')),
            matching: find.byType(IconButton),
          ),
        );
        await tester.pumpAndSettle();
        expect(cavityHeightOf(tester), closeTo(maxHeightPx, 1.0));
      },
    );

    testWidgets('covers the map without being a button itself', (tester) async {
      // On web with the semantics tree on, clicks land on semantics nodes. A
      // tappable node over the whole screen took the taps on the sheet's empty
      // areas and closed it. A node that blocks nothing would let a tap outside
      // the sheet press a map button behind it.
      final semantics = tester.ensureSemantics();
      await pumpNav(
        tester,
        activeSection: AppSection.chats,
        cavitySection: AppSection.chats,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
      );

      SemanticsNode root = tester.getSemantics(find.byType(MobileNavWidget));
      while (root.parent != null) {
        root = root.parent!;
      }
      final fullScreen = <SemanticsData>[];
      void collect(SemanticsNode node) {
        if (node.rect.size == const Size(400, 800)) {
          fullScreen.add(node.getSemanticsData());
        }
        node.visitChildren((child) {
          collect(child);
          return true;
        });
      }

      collect(root);

      expect(
        fullScreen.where((data) => data.hasAction(SemanticsAction.tap)),
        isEmpty,
      );
      expect(
        fullScreen.where(
          (data) => data.hitTestBehavior == SemanticsHitTestBehavior.opaque,
        ),
        hasLength(1),
      );

      semantics.dispose();
    });

    testWidgets('tapping the active rail item while expanded collapses it', (
      tester,
    ) async {
      await pumpNav(
        tester,
        activeSection: AppSection.chats,
        cavitySection: AppSection.chats,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );

      expect(cavityHeightOf(tester), greaterThan(0.0));

      await tester.tap(
        find.ancestor(
          of: find.byTooltip(RegExp('All chats*')),
          matching: find.byType(IconButton),
        ),
      );
      await tester.pumpAndSettle();

      expect(cavityHeightOf(tester), 0.0);
    });
  });

  group('dismiss-on-close sheets (#7614)', () {
    testWidgets('tapping outside a dismiss-on-close sheet calls onDismissed '
        'instead of collapsing', (tester) async {
      var dismissed = 0;
      await pumpNav(
        tester,
        cavityChild: const Text('Activity plan'),
        cavityKey: 'activity-a',
        onDismissed: () => dismissed++,
      );
      expect(cavityHeightOf(tester), greaterThan(0.0));

      // Outside the floating widget — on narrow this is the map.
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();

      expect(dismissed, 1);
    });

    testWidgets('dragging a dismiss-on-close sheet fully down calls '
        'onDismissed', (tester) async {
      var dismissed = 0;
      await pumpNav(
        tester,
        cavityChild: const Text('Activity plan'),
        cavityKey: 'activity-a',
        onDismissed: () => dismissed++,
      );
      expect(cavityHeightOf(tester), greaterThan(0.0));

      await tester.drag(handleFinder(), const Offset(0, 700));
      await tester.pumpAndSettle();

      expect(dismissed, 1);
    });

    testWidgets('without onDismissed the same gestures stay ephemeral '
        'collapses', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
      );
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), 0.0);
    });

    testWidgets('a peek cavity has a FLOOR: no gesture takes it to zero '
        '(#8816)', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-floor',
        cavityDefaultsToPeek: true,
      );
      final peek = cavityHeightOf(tester);
      expect(peek, greaterThan(0.0));

      // Dragging fully down settles AT the peek rather than away: on narrow
      // the peek is the course menu's floor, and the whole point is that no
      // gesture can put it off screen (routing.instructions.md ->
      // Closing a panel).
      // Dragged by the CONTENT: at a peek the body takes a drag recogniser of
      // its own, so the handle predicate matches two (as the peek drag test
      // above does).
      await tester.drag(find.text('Course card'), const Offset(0, 700));
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(peek, 1.0));

      // Nor does the ephemeral-collapse path, which zeroes a section sheet.
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(peek, 1.0));
    });

    testWidgets('a peek cavity never renders below its floor MID-drag, not '
        'just after the settle (#8816)', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-middrag',
        cavityDefaultsToPeek: true,
      );
      final peek = cavityHeightOf(tester);
      expect(peek, greaterThan(0.0));

      // Held down, dragging well past the bottom: the sheet must STOP at the
      // peek under the finger rather than shrink away and spring back on
      // release. Checked on every step, because a settle-only floor looks
      // right at rest and still lets the course menu disappear while the
      // gesture is live — and whatever the drag last rendered is what any
      // interrupted gesture leaves behind.
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Course card')),
      );
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 60));
        await tester.pump();
        expect(
          cavityHeightOf(tester),
          greaterThanOrEqualTo(peek - 1.0),
          reason: 'step $i dragged the floor cavity below its peek',
        );
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(peek, 1.0));
    });
  });

  group('the course chevron', () {
    Future<void> pumpCourse(WidgetTester tester, String courseId) => pumpNav(
      tester,
      activeSection: AppSection.courses,
      cavityChild: const FloorChevron(),
      cavityKey: courseId,
      cavityContextId: courseId,
      cavityDefaultsToPeek: true,
    );

    // The one flag behind the chevron's direction, tooltip and announced state.
    bool chevronIsExpanded(WidgetTester tester) =>
        tester.widget<ChevronToggle>(find.byType(ChevronToggle)).expanded;

    Future<void> pumpExpandedCourse(
      WidgetTester tester,
      String courseId,
    ) async {
      await pumpCourse(tester, courseId);
      await tester.tap(find.byType(ChevronToggle));
      await tester.pumpAndSettle();
      expect(chevronIsExpanded(tester), isTrue);
    }

    testWidgets('a course opened over an expanded one shows as collapsed', (
      tester,
    ) async {
      await pumpExpandedCourse(tester, 'course-a');

      await pumpCourse(tester, 'course-b');
      expect(cavityHeightOf(tester), closeTo(204.0, 1.0));
      expect(chevronIsExpanded(tester), isFalse);
    });

    testWidgets('a course that comes back full shows as expanded', (
      tester,
    ) async {
      await pumpExpandedCourse(tester, 'course-a');

      // The chat list takes the course's place and is collapsed over it.
      await pumpNav(
        tester,
        activeSection: AppSection.chats,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        cavityContextId: 'course-a',
      );
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();

      await pumpCourse(tester, 'course-a');
      expect(cavityHeightOf(tester), closeTo(800.0 * 0.75, 1.0));
      expect(chevronIsExpanded(tester), isTrue);
    });
  });

  group('no cavity chrome of its own', () {
    testWidgets('the cavity renders only the handle — no header or X', (
      tester,
    ) async {
      // Every hosted surface brings its own header and close/back affordance
      // (the chat list's panel header, the course card, the activity plan's
      // contextual controls) — a cavity-level X would double them (live QA).
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );

      expect(find.byIcon(Icons.close), findsNothing);
      expect(find.text('Chat list'), findsOneWidget);
    });
  });

  group('height memory', () {
    testWidgets('survives dispose/remount per key', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );

      final maxHeightPx = 800.0 * 0.75;
      await tester.tap(handleFinder()); // half -> full
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(maxHeightPx, 1.0));

      await unmountNav(tester); // a full-screen surface mounts over it
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );

      expect(
        cavityHeightOf(tester),
        closeTo(maxHeightPx, 1.0),
        reason: 'the same key reopens at the height it was left at',
      );
    });

    testWidgets('does not leak across keys', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );
      await tester.tap(handleFinder()); // half -> full
      await tester.pumpAndSettle();

      await unmountNav(tester);
      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-a',
        cavityDefaultsToPeek: true,
        maxHeightFraction: 0.75,
      );

      final maxHeightPx = 800.0 * 0.75;
      final height = cavityHeightOf(tester);
      expect(
        height,
        closeTo(204.0, 1.0), // the course peek, NOT the chats key's full
        reason: 'a different key must not inherit the previous key\'s height',
      );
      expect(height, lessThan(maxHeightPx));
    });
  });

  // The activity start page's sheet: it owns the container, opens full on a
  // tap, and never carries a dragged height into a later open
  // (activity-start-page.instructions.md, "The sheet and its container").
  group('the activity plan sheet', () {
    testWidgets('without height memory it reopens at its default stop', (
      tester,
    ) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Activity'),
        cavityKey: 'activity-1',
        preferredCavityHeightPx: 240.0,
        rememberHeight: false,
      );
      expect(cavityHeightOf(tester), closeTo(240.0, 1.0));

      await tester.tap(handleFinder()); // minimized -> full
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(800.0 * 0.75, 1.0));

      await unmountNav(tester);
      await pumpNav(
        tester,
        cavityChild: const Text('Activity'),
        cavityKey: 'activity-1',
        preferredCavityHeightPx: 240.0,
        rememberHeight: false,
      );

      expect(
        cavityHeightOf(tester),
        closeTo(240.0, 1.0),
        reason: 'a maximized activity reopens minimized',
      );
    });

    testWidgets('a tap on its minimized body opens it full', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Activity'),
        cavityKey: 'activity-1',
        preferredCavityHeightPx: 240.0,
        tapBodyExpands: true,
        rememberHeight: false,
      );

      await tester.tap(find.text('Activity'));
      await tester.pumpAndSettle();

      expect(cavityHeightOf(tester), closeTo(800.0 * 0.75, 1.0));
    });

    testWidgets('hiding the rail leaves the container to the sheet', (
      tester,
    ) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Activity'),
        cavityKey: 'activity-1',
        hideRail: true,
      );

      expect(find.text('Activity'), findsOneWidget);
      expect(find.byTooltip('World'), findsNothing);
      expect(find.byTooltip('Courses'), findsNothing);
      expect(find.byTooltip('Add a course'), findsNothing);
    });
  });

  group('keyboard inset (#7754)', () {
    // The cavity shrinks by the keyboard height so its top (and the search
    // field above it) stays clear of the analytics bar (#7754).
    testWidgets('shrinks the cavity by the keyboard height', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
      );
      final maxHeightPx = 800.0 * 0.75;
      // Baseline: opens at half with no keyboard.
      expect(cavityHeightOf(tester), closeTo(maxHeightPx * 0.5, 1.0));

      // Remount with a 200px keyboard up: the half-height cavity is trimmed
      // by exactly that inset.
      await unmountNav(tester);
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
        keyboardInset: 200.0,
      );
      expect(cavityHeightOf(tester), closeTo(maxHeightPx * 0.5 - 200.0, 1.0));
    });

    testWidgets('a keyboard taller than the cavity stops at the floor, '
        'keeping the surface mounted', (tester) async {
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
        // Half height is 300px; a 500px inset would trim past zero. The floor
        // holds instead: trimming to nothing unmounts the hosted surface, and
        // with it whatever interaction summoned the keyboard (#8072).
        keyboardInset: 500.0,
      );
      expect(cavityHeightOf(tester), closeTo(96.0, 1.0));
      expect(find.text('Chat list'), findsOneWidget);
    });
  });

  group('keyboard over a focused cavity input (#8072)', () {
    // A course card rests at peek and the add-course steps at a short half —
    // both shorter than the software keyboard. Tapping an input inside one used
    // to trim the cavity to nothing, which unmounted the field, dropped its
    // focus and closed the keyboard again. It must instead grow to full.
    const field = TextField(decoration: InputDecoration(hintText: 'Code'));

    Future<void> pumpCourseCavity(
      WidgetTester tester, {
      double keyboardInset = 0.0,
      bool settle = true,
    }) => pumpNav(
      tester,
      cavityChild: field,
      cavityKey: 'course-a',
      cavityContextId: 'course-a',
      cavityDefaultsToPeek: true,
      maxHeightFraction: 0.75,
      keyboardInset: keyboardInset,
      settle: settle,
    );

    bool inputHasFocus(WidgetTester tester) => tester
        .widget<EditableText>(find.byType(EditableText))
        .focusNode
        .hasFocus;

    testWidgets('grows a peeking cavity to full so the input stays visible', (
      tester,
    ) async {
      await pumpCourseCavity(tester);
      expect(cavityHeightOf(tester), closeTo(204.0, 1.0));

      // Tap the field, then let the keyboard the tap summoned arrive.
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await pumpCourseCavity(tester, keyboardInset: 300.0);

      final maxHeightPx = 800.0 * 0.75;
      expect(
        cavityHeightOf(tester),
        closeTo(maxHeightPx - 300.0, 1.0),
        reason: 'full height, minus the keyboard trim of #7754',
      );
      expect(
        inputHasFocus(tester),
        isTrue,
        reason: 'the field the learner tapped keeps its focus',
      );
    });

    testWidgets('keeps the focused input mounted while the cavity grows', (
      tester,
    ) async {
      await pumpCourseCavity(tester);
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();

      // A keyboard taller than the peek, observed on the FIRST frame — before
      // the grow has animated anywhere. Without the focused floor the cavity is
      // 0px here and the field is gone from the tree.
      await pumpCourseCavity(tester, keyboardInset: 500.0, settle: false);
      expect(cavityHeightOf(tester), greaterThan(0.0));
      expect(find.byType(TextField), findsOneWidget);
      expect(inputHasFocus(tester), isTrue);

      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      expect(inputHasFocus(tester), isTrue);
    });

    testWidgets('does not remember the keyboard height for the next open', (
      tester,
    ) async {
      await pumpCourseCavity(tester);
      await tester.tap(find.byType(TextField));
      await tester.pumpAndSettle();
      await pumpCourseCavity(tester, keyboardInset: 300.0);

      // The course reopens at the height the LEARNER left it at — the peek —
      // not the full the keyboard forced (#7332, #7609).
      await unmountNav(tester);
      await pumpCourseCavity(tester);
      expect(cavityHeightOf(tester), closeTo(204.0, 1.0));
    });

    testWidgets('holds the floor — but does not grow — without cavity focus', (
      tester,
    ) async {
      // A keyboard whose owner is outside the cavity's focus subtree (the
      // search bar above the widget, or a hosted dropdown's overlay menu).
      // The cavity must not grow to full — that height belongs to an
      // in-cavity input — but it must keep the floor: the keyboard's owner
      // can still be anchored inside (the dropdown case below).
      await pumpCourseCavity(tester, keyboardInset: 300.0);
      expect(cavityHeightOf(tester), closeTo(96.0, 1.0));
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('keeps a hosted dropdown\'s menu open when a keyboard trims '
        'the cavity', (tester) async {
      // Kel's reopen of #8072: the add-course language dropdown opens an
      // overlay-route menu with its own search field. That field's keyboard
      // trims the cavity; focus lives in the OVERLAY, not the cavity subtree,
      // so the focus-gated floor didn't hold — the trim unmounted the hosted
      // flow, disposing the menu's anchor and dismissing menu + keyboard.
      final dropdown = DropdownButton<String>(
        value: 'de',
        items: const [
          DropdownMenuItem(value: 'de', child: Text('German')),
          DropdownMenuItem(value: 'el', child: Text('Greek')),
        ],
        onChanged: (_) {},
      );
      Future<void> pumpDropdownCavity(
        WidgetTester tester, {
        double keyboardInset = 0.0,
      }) => pumpNav(
        tester,
        cavityChild: dropdown,
        cavityKey: 'course-a',
        cavityContextId: 'course-a',
        cavityDefaultsToPeek: true,
        maxHeightFraction: 0.75,
        keyboardInset: keyboardInset,
      );

      await pumpDropdownCavity(tester);
      await tester.tap(find.text('German'));
      await tester.pumpAndSettle();
      // Menu open: the unselected option is visible in the overlay.
      expect(find.text('Greek'), findsOneWidget);

      // The menu's search field summons a keyboard taller than the peek.
      await pumpDropdownCavity(tester, keyboardInset: 500.0);
      expect(
        find.text('Greek'),
        findsOneWidget,
        reason: 'the trim must not unmount the menu\'s anchor',
      );
      expect(find.byType(DropdownButton<String>), findsOneWidget);
    });
  });

  group('full-height reporting (#7697, #8247)', () {
    // The report is LEVEL-triggered: the latched value is re-sent after every
    // frame, so these assert the LAST report, not the exact sequence. The
    // repeats are what keeps the shell's process-global honest across a
    // dispose (#8247, below).
    testWidgets('reports full only on settle, and toggles back on collapse', (
      tester,
    ) async {
      final reports = <bool>[];
      await pumpNav(
        tester,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
        onCavityFullChanged: reports.add,
      );
      // Opens at half — never full — so it reports not-full.
      expect(reports.last, isFalse);

      // Handle tap settles at full.
      await tester.tap(handleFinder());
      await tester.pumpAndSettle();
      expect(reports.last, isTrue);

      // Handle tap settles back at half.
      await tester.tap(handleFinder());
      await tester.pumpAndSettle();
      expect(reports.last, isFalse);
    });

    testWidgets('an ephemeral tap-outside collapse reports not-full', (
      tester,
    ) async {
      final reports = <bool>[];
      await pumpNav(
        tester,
        activeSection: AppSection.chats,
        cavitySection: AppSection.chats,
        cavityChild: const Text('Chat list'),
        cavityKey: 'chats',
        maxHeightFraction: 0.75,
        onCavityFullChanged: reports.add,
      );
      await tester.tap(handleFinder()); // -> full
      await tester.pumpAndSettle();
      expect(reports.last, isTrue);

      // Tap outside collapses ephemerally — the sheet is no longer full.
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      expect(reports.last, isFalse);
    });

    testWidgets('a fresh mount re-asserts not-full after a full sheet was '
        'disposed (#8247)', (tester) async {
      final reports = <bool>[];
      await pumpNav(
        tester,
        cavityChild: const Text('Activity plan'),
        cavityKey: 'activity:a',
        maxHeightFraction: 0.75,
        onCavityFullChanged: reports.add,
      );
      await tester.tap(handleFinder()); // -> full
      await tester.pumpAndSettle();
      expect(reports.last, isTrue);

      // Launching the session drops the plan token (`liveView` siblings), so
      // the widget goes away WITHOUT a close: didUpdateWidget's closedNow
      // branch never runs and the State is disposed still latched full.
      await unmountNav(tester);
      reports.clear();

      // Back at the bare map: a genuinely fresh State with no cavity. It must
      // assert not-full rather than assume the last instance left it that way
      // — otherwise the shell's ActivitySheetFull stays true and the analytics
      // bar renders at opacity 0 for the rest of the process.
      await pumpNav(tester, onCavityFullChanged: reports.add);
      expect(reports.last, isFalse);
    });
  });

  // #10372: a course map's notice rides above the course sheet only while the
  // sheet rests at its peek. A sheet drawn taller leaves too little map for
  // the notice to be about, and at full height no room above for it.
  group('an attachment for the collapsed rest only', () {
    const rider = ValueKey('rider');

    Future<void> pumpCourse(
      WidgetTester tester, {
      required bool whileCollapsedOnly,
    }) => pumpNav(
      tester,
      activeSection: AppSection.courses,
      cavityChild: const Text('Course card'),
      cavityKey: 'course-a',
      cavityContextId: 'course-a',
      cavityDefaultsToPeek: true,
      topAttachment: const SizedBox(key: rider, height: 48),
      topAttachmentWhileCollapsedOnly: whileCollapsedOnly,
    );

    testWidgets('shows above a course at its peek, and over the bare rail', (
      tester,
    ) async {
      await pumpCourse(tester, whileCollapsedOnly: true);
      expect(find.byKey(rider), findsOneWidget);
      await unmountNav(tester);

      await pumpNav(
        tester,
        topAttachment: const SizedBox(key: rider, height: 48),
        topAttachmentWhileCollapsedOnly: true,
      );
      expect(find.byKey(rider), findsOneWidget);
    });

    testWidgets('leaves when the sheet is opened, and returns at the peek', (
      tester,
    ) async {
      await pumpCourse(tester, whileCollapsedOnly: true);
      final peek = cavityHeightOf(tester);

      // Expand (tap-the-body, #7609).
      await tester.tap(find.text('Course card'));
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), greaterThan(peek));
      expect(find.byKey(rider), findsNothing);

      // Back down to the peek by the handle's drag.
      await tester.drag(handleFinder(), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(peek, 1.0));
      expect(find.byKey(rider), findsOneWidget);
    });

    testWidgets('waits for a sheet closing from full to reach the peek', (
      tester,
    ) async {
      await pumpCourse(tester, whileCollapsedOnly: true);
      final peek = cavityHeightOf(tester);
      await tester.tap(find.text('Course card'));
      await tester.pumpAndSettle();
      expect(find.byKey(rider), findsNothing);

      // The handle closes it: collapsed by name at once, still drawn tall.
      await tester.tap(handleFinder());
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 40));
      expect(cavityHeightOf(tester), greaterThan(peek + 1.0));
      expect(find.byKey(rider), findsNothing);
      expect(tester.takeException(), isNull);

      await tester.pumpAndSettle();
      expect(cavityHeightOf(tester), closeTo(peek, 1.0));
      expect(find.byKey(rider), findsOneWidget);
    });

    testWidgets('a stepped drag of the sheet raises no error', (tester) async {
      await pumpCourse(tester, whileCollapsedOnly: true);
      final peek = cavityHeightOf(tester);
      final gesture = await tester.startGesture(
        tester.getCenter(handleFinder().first),
      );
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(0, -30));
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.takeException(), isNull, reason: 'step $i');
      }
      expect(cavityHeightOf(tester), greaterThan(peek + 1.0));
      expect(find.byKey(rider), findsNothing);
      await gesture.up();
      await tester.pumpAndSettle();
    });

    testWidgets('the search bar\'s kind of attachment rides at every height', (
      tester,
    ) async {
      await pumpCourse(tester, whileCollapsedOnly: false);
      await tester.tap(find.text('Course card'));
      await tester.pumpAndSettle();
      expect(find.byKey(rider), findsOneWidget);
    });
  });

  // #10319: the box is drawn over the map, so the map's cards and mid pins
  // keep clear of it at the height it is drawn, and of nothing above it.
  group('map pin obstacle', () {
    Rect obstacleOnScreen(WidgetTester tester) => MapPinObstacles.instance
        .rectsIn(tester.renderObject<RenderBox>(find.byType(MaterialApp)))
        .single;

    testWidgets('the rail alone covers only the bottom of the screen', (
      tester,
    ) async {
      await pumpNav(tester);
      final rect = obstacleOnScreen(tester);
      // The rounded box as drawn, inside the 12 px margin around it.
      expect(rect.left, 12);
      expect(rect.right, 400 - 12);
      expect(rect.bottom, 800 - 12);
      expect(rect.top, greaterThan(800 * 0.75));
    });

    testWidgets('what rides above the box is not marked by it', (tester) async {
      // The search bar marks its own drawn parts: the room beside them
      // shows the map.
      await pumpNav(
        tester,
        topAttachment: const SizedBox(key: ValueKey('rider'), height: 48),
      );
      final rider = tester.getRect(find.byKey(const ValueKey('rider')));
      final rect = obstacleOnScreen(tester);
      expect(rect.top, greaterThanOrEqualTo(rider.bottom));
    });

    testWidgets('a course sheet raises it to the sheet\'s top', (tester) async {
      await pumpNav(tester);
      final railOnly = obstacleOnScreen(tester);
      await unmountNav(tester);

      await pumpNav(
        tester,
        activeSection: AppSection.courses,
        cavityChild: const Text('Course card'),
        cavityKey: 'course-a',
        cavityDefaultsToPeek: true,
      );
      final cavity = tester.getRect(find.byKey(const ValueKey('navCavityBox')));
      final withSheet = obstacleOnScreen(tester);
      expect(withSheet.top, lessThanOrEqualTo(cavity.top));
      // The map's credits sit above the sheet, not the menu row (#10375).
      expect(
        MapPinObstacles.instance.bottomMenuTopIn(
          tester.renderObject<RenderBox>(find.byType(MaterialApp)),
        ),
        withSheet.top,
      );
      expect(withSheet.top, lessThan(railOnly.top - cavity.height + 1));
      expect(withSheet.bottom, 800 - 12);
    });
  });
}
