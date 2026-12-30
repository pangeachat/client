import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/course_plans/courses/course_list_unreadable_exception.dart';
import 'package:fluffychat/features/course_plans/courses/course_missions_event.dart';
import 'package:fluffychat/features/quests/models/quest_plan_model.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/error_indicator.dart';
import 'package:fluffychat/routes/courses/course_objectives/course_objectives_view.dart';
import 'package:fluffychat/routes/courses/course_objectives/empty_course_plan_view.dart';
import 'package:fluffychat/routes/courses/own/selected_course_view.dart';

/// A course space whose quest plan is confirmed gone (404) is a known state,
/// not breakage: the learner is told the course is no longer available, and
/// only an admin is offered a new course plan (#7479, #380).
void main() {
  Future<void> pump(WidgetTester tester, Widget child) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('course plan tab', () {
    testWidgets('an admin is offered a new course plan', (tester) async {
      await pump(
        tester,
        QuestLoadErrorView(
          MissingQuestException(),
          showAddCourse: true,
          onRetry: () {},
        ),
      );

      expect(find.text('This course is no longer available'), findsOneWidget);
      expect(find.text('Pick a new course plan.'), findsOneWidget);
      expect(find.text('Add a course plan'), findsOneWidget);
    });

    testWidgets('a member is told the course is gone, with no re-select', (
      tester,
    ) async {
      await pump(
        tester,
        QuestLoadErrorView(
          MissingQuestException(),
          showAddCourse: false,
          onRetry: () {},
        ),
      );

      expect(find.text('This course is no longer available'), findsOneWidget);
      expect(
        find.text('Ask your teacher to choose a new course.'),
        findsOneWidget,
      );
      expect(find.text('Add a course plan'), findsNothing);
    });

    for (final admin in [true, false]) {
      testWidgets('any other failure offers ${admin ? 'an admin' : 'a member'} '
          'a retry, and never a re-select', (tester) async {
        var retries = 0;
        await pump(
          tester,
          QuestLoadErrorView(
            Exception('network'),
            showAddCourse: admin,
            onRetry: () => retries++,
          ),
        );

        expect(find.byType(ErrorIndicator), findsOneWidget);
        expect(find.text('Add a course plan'), findsNothing);
        await tester.tap(find.text('Try again'));
        expect(retries, 1);
      });
    }

    testWidgets('a preview shows any other failure with no retry', (
      tester,
    ) async {
      await pump(
        tester,
        QuestLoadErrorView(
          Exception('network'),
          showAddCourse: false,
          onRetry: null,
        ),
      );

      expect(find.byType(ErrorIndicator), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
    });
  });

  // A course with no Can-Do list of its own that the app can read shows none
  // of its quest's (#9828).
  group('course list unreadable', () {
    CourseListUnreadableException unreadable(CourseListProblem problem) =>
        CourseListUnreadableException(
          problem: problem,
          roomId: '!course',
          questId: 'quest-1',
        );

    testWidgets('a damaged list offers an admin a retry, and never a new '
        'course plan or a rebuild', (tester) async {
      var retries = 0;
      await pump(
        tester,
        QuestLoadErrorView(
          unreadable(CourseListProblem.damaged),
          showAddCourse: true,
          onRetry: () => retries++,
          onConfirmQuest: (_) {},
        ),
      );

      expect(
        find.textContaining(
          "This course's Can-Do list can't be read.",
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text('Pick a new course plan.'), findsNothing);
      expect(find.text('Add a course plan'), findsNothing);
      expect(find.text('Use this course plan'), findsNothing);
      await tester.tap(find.text('Try again'));
      expect(retries, 1);
    });

    testWidgets('a damaged list sends a member to their teacher', (
      tester,
    ) async {
      await pump(
        tester,
        QuestLoadErrorView(
          unreadable(CourseListProblem.damaged),
          showAddCourse: false,
          onRetry: () {},
        ),
      );

      expect(
        find.text('Ask your teacher to choose a new course.'),
        findsOneWidget,
      );
      expect(find.text('Add a course plan'), findsNothing);
    });

    testWidgets('a missing list offers a retry, and never a re-select', (
      tester,
    ) async {
      var retries = 0;
      await pump(
        tester,
        QuestLoadErrorView(
          unreadable(CourseListProblem.missing),
          showAddCourse: true,
          onRetry: () => retries++,
        ),
      );

      expect(
        find.textContaining(
          "This course's Can-Do list isn't available right now. "
          'Try again in a moment.',
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text('Add a course plan'), findsNothing);
      await tester.tap(find.text('Try again'));
      expect(retries, 1);
    });

    // Once the app is sure (pangeachat/.github#1130), an admin confirms the
    // course's quest; the app never rebuilds the list without them.
    const quest = QuestPlan(
      id: 'quest-1',
      name: 'Cafe Spanish',
      description: '',
      targetLanguage: 'es',
      sequence: [],
    );

    testWidgets('a list the server says is missing asks an admin to confirm '
        'the quest by name', (tester) async {
      final confirmed = <QuestPlan>[];
      await pump(
        tester,
        QuestLoadErrorView(
          unreadable(CourseListProblem.missing).withQuestToConfirm(quest),
          showAddCourse: true,
          onRetry: () {},
          onConfirmQuest: confirmed.add,
        ),
      );

      expect(find.text('This course has no Can-Do list.'), findsOneWidget);
      expect(
        find.text("Set it up from this course's plan, “Cafe Spanish”?"),
        findsOneWidget,
      );
      expect(find.text('Add a course plan'), findsNothing);
      expect(find.text('Try again'), findsNothing);
      await tester.tap(find.text('Use this course plan'));
      expect(confirmed.single.id, 'quest-1');
    });

    // A list that exists is never offered a rebuild, whatever the error
    // carries (client#10346).
    for (final problem in [
      CourseListProblem.damaged,
      CourseListProblem.newerFormat,
    ]) {
      testWidgets('a ${problem.name} list never offers an admin a rebuild, '
          'even with a quest to confirm', (tester) async {
        await pump(
          tester,
          QuestLoadErrorView(
            unreadable(problem).withQuestToConfirm(quest),
            showAddCourse: true,
            onRetry: () {},
            onConfirmQuest: (_) {},
          ),
        );

        expect(find.text('Use this course plan'), findsNothing);
        expect(find.text('This course has no Can-Do list.'), findsNothing);
        expect(find.text('Try again'), findsOneWidget);
      });
    }

    for (final admin in [true, false]) {
      testWidgets(
        'a list in a newer format tells ${admin ? 'an admin' : 'a '
                  'member'} to update the app, with no button that writes',
        (tester) async {
          await pump(
            tester,
            QuestLoadErrorView(
              unreadable(CourseListProblem.newerFormat),
              showAddCourse: admin,
              onRetry: () {},
              onConfirmQuest: (_) {},
            ),
          );

          expect(
            find.textContaining(
              "This course's Can-Do list was saved with a newer version of the "
              'app. Update the app to see it.',
              findRichText: true,
            ),
            findsOneWidget,
          );
          expect(find.text('Use this course plan'), findsNothing);
          expect(find.text('Add a course plan'), findsNothing);
          expect(find.text('Ask your teacher for a new course.'), findsNothing);
        },
      );
    }

    testWidgets("a member never sees the confirm step: a missing list stays "
        'unavailable', (tester) async {
      await pump(
        tester,
        QuestLoadErrorView(
          unreadable(CourseListProblem.missing).withQuestToConfirm(quest),
          showAddCourse: false,
          onRetry: () {},
          onConfirmQuest: (_) {},
        ),
      );

      expect(find.text('Use this course plan'), findsNothing);
      expect(find.text('Try again'), findsOneWidget);
    });

    testWidgets("a preview's missing list says so, with no retry: it would "
        'read the same preview again', (tester) async {
      await pump(
        tester,
        QuestLoadErrorView(
          unreadable(CourseListProblem.missing),
          showAddCourse: false,
          onRetry: null,
        ),
      );

      expect(
        find.textContaining(
          "This course's Can-Do list isn't available right now.",
          findRichText: true,
        ),
        findsOneWidget,
      );
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Add a course plan'), findsNothing);
    });
  });

  // A plan that loads with no activities still exists, so nobody is sent to
  // replace it (#9902). The view takes no role: admin and member see the same.
  group('empty course plan', () {
    testWidgets('says the course has no activities yet, with no re-select', (
      tester,
    ) async {
      await pump(tester, const EmptyCoursePlanView());

      expect(find.text('This course has no activities yet'), findsOneWidget);
      expect(find.text('This course is no longer available'), findsNothing);
      expect(find.text('Add a course plan'), findsNothing);
      expect(find.text('Pick a new course plan.'), findsNothing);
      expect(
        find.text('Ask your teacher to choose a new course.'),
        findsNothing,
      );
    });
  });

  group('course preview', () {
    Widget view({String? unavailableMessage}) => SelectedCourseView(
      title: 'Join course',
      hasError: true,
      unavailableMessage: unavailableMessage,
      onTapCta: () {},
      ctaButtonText: 'Join',
    );

    testWidgets('a course that is gone says so, with no join button', (
      tester,
    ) async {
      await pump(
        tester,
        view(unavailableMessage: 'This course is no longer available'),
      );

      expect(find.text('This course is no longer available'), findsOneWidget);
      expect(find.byType(ErrorIndicator), findsNothing);
      expect(find.text('Join'), findsNothing);
    });

    testWidgets('a link to no course says not found', (tester) async {
      await pump(tester, view(unavailableMessage: 'Course not found'));

      expect(find.text('Course not found'), findsOneWidget);
      expect(find.byType(ErrorIndicator), findsNothing);
      expect(find.text('Join'), findsNothing);
    });

    testWidgets('any other failure stays a generic error', (tester) async {
      await pump(tester, view());

      expect(find.byType(ErrorIndicator), findsOneWidget);
      expect(find.text('Course not found'), findsNothing);
    });
  });
}
