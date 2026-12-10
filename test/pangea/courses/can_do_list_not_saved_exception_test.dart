import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sentry_flutter/sentry_flutter.dart';

import 'package:fluffychat/features/course_plans/courses/can_do_list_not_saved_exception.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/network/rate_limit_pause.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import '../sentry_capture_harness.dart';

/// A course left without its own Can-Do list (client#10029): what the admin
/// is told, and the one report the team gives the course its list from.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late L10n en;
  setUpAll(() async {
    en = await lookupL10n(const Locale('en'));
  });

  CanDoListNotSavedException notSaved(
    CanDoListSave save,
    CanDoListNotSavedReason reason, {
    Object? cause,
  }) => CanDoListNotSavedException(
    save: save,
    reason: reason,
    roomId: '!course:server',
    questId: 'quest-1',
    cause: cause,
  );

  group('why a read failed', () {
    test('a quest the CMS says is gone', () {
      expect(
        CanDoListNotSavedReason.ofReadFailure(MissingQuestException()),
        CanDoListNotSavedReason.questGone,
      );
    });

    test('a throttle, answered or suppressed', () {
      expect(
        CanDoListNotSavedReason.ofReadFailure(
          PangeaHttpException(statusCode: 429, method: 'GET', path: '/x'),
        ),
        CanDoListNotSavedReason.rateLimited,
      );
      expect(
        CanDoListNotSavedReason.ofReadFailure(RateLimitedException()),
        CanDoListNotSavedReason.rateLimited,
      );
    });

    test('anything else is a failed read', () {
      for (final error in [
        TimeoutException('read', const Duration(seconds: 10)),
        http.ClientException('offline'),
        PangeaHttpException(statusCode: 503, method: 'GET', path: '/x'),
        'Failed to fetch activities',
      ]) {
        expect(
          CanDoListNotSavedReason.ofReadFailure(error),
          CanDoListNotSavedReason.readFailed,
          reason: '$error',
        );
      }
    });
  });

  group('what the admin is told', () {
    test('a new course: it exists, its list does not, try again', () {
      for (final reason in [
        CanDoListNotSavedReason.readFailed,
        CanDoListNotSavedReason.writeFailed,
        CanDoListNotSavedReason.courseNotSynced,
        CanDoListNotSavedReason.notAdmin,
      ]) {
        expect(
          notSaved(CanDoListSave.newCourse, reason).message(en),
          en.courseCanDoListNotSaved(CanDoTerm.singular),
          reason: reason.name,
        );
      }
    });

    test('a new plan whose list could not be read: the plan did not change, '
        'try again', () {
      expect(
        notSaved(
          CanDoListSave.newPlan,
          CanDoListNotSavedReason.readFailed,
        ).message(en),
        en.coursePlanNotChanged,
      );
    });

    test('a new plan whose list failed to save: the plan changed, its list '
        'did not, try again', () {
      expect(
        notSaved(
          CanDoListSave.newPlan,
          CanDoListNotSavedReason.writeFailed,
        ).message(en),
        en.coursePlanSavedCanDoListNotSaved(CanDoTerm.singular),
      );
    });

    test('the term Can-Do stays in English in every language', () async {
      final de = await lookupL10n(const Locale('de'));
      expect(
        notSaved(
          CanDoListSave.newCourse,
          CanDoListNotSavedReason.readFailed,
        ).message(de),
        contains(CanDoTerm.singular),
      );
    });

    test('a throttle says to wait, and a quest that is gone says the course is '
        'no longer available, whatever the change', () {
      for (final save in CanDoListSave.values) {
        expect(
          notSaved(save, CanDoListNotSavedReason.rateLimited).message(en),
          en.errorRateLimited,
        );
        expect(
          notSaved(save, CanDoListNotSavedReason.questGone).message(en),
          en.missingCourseOutline,
        );
      }
    });

    testWidgets('the loading dialog shows the same sentence', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Builder(
            builder: (c) {
              context = c;
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        notSaved(
          CanDoListSave.newPlan,
          CanDoListNotSavedReason.readFailed,
        ).toLocalizedString(context),
        en.coursePlanNotChanged,
      );
    });
  });

  group('the report', () {
    final sentry = SentryCaptureHarness();
    setUp(sentry.init);
    tearDown(sentry.close);

    test('an error, titled by the change and the reason, carrying the room, '
        'the quest and the cause', () async {
      final error = notSaved(
        CanDoListSave.newCourse,
        CanDoListNotSavedReason.readFailed,
        cause: http.ClientException('offline'),
      );
      final event = await sentry.capture(
        () => ErrorHandler.logError(e: error, data: const {}),
      );
      expect(event.level, SentryLevel.error);
      expect(
        '$error',
        'CanDoListNotSavedException: newCourse readFailed',
        reason: 'the title names no room or quest, so one issue per reason',
      );
      final data = event.breadcrumbs!.last.data!;
      expect(data['room_id'], '!course:server');
      expect(data['quest_id'], 'quest-1');
      expect(data['cause'], contains('offline'));
    });

    test('a new plan whose list could not be read changed nothing, so it '
        'keeps the read failure\'s level; a failed save is an error', () async {
      final unread = await sentry.capture(
        () => ErrorHandler.logError(
          e: notSaved(
            CanDoListSave.newPlan,
            CanDoListNotSavedReason.readFailed,
            cause: TimeoutException('read', const Duration(seconds: 8)),
          ),
          data: const {},
        ),
      );
      expect(unread.level, SentryLevel.warning);
      final unsaved = await sentry.capture(
        () => ErrorHandler.logError(
          e: notSaved(
            CanDoListSave.newPlan,
            CanDoListNotSavedReason.writeFailed,
            cause: TimeoutException('write', const Duration(seconds: 8)),
          ),
          data: const {},
        ),
      );
      expect(unsaved.level, SentryLevel.error);
    });

    test('one failure that reaches two handlers is one event', () async {
      final error = notSaved(
        CanDoListSave.newCourse,
        CanDoListNotSavedReason.readFailed,
      );
      await sentry.capture(
        () => ErrorHandler.logError(e: error, data: const {}),
      );
      await sentry.expectNoReport(
        () => ErrorHandler.logError(e: error, data: const {}),
      );
    });

    test('a later failure of the same kind is its own event', () async {
      await sentry.capture(
        () => ErrorHandler.logError(
          e: notSaved(
            CanDoListSave.newCourse,
            CanDoListNotSavedReason.readFailed,
          ),
          data: const {},
        ),
      );
      final again = await sentry.capture(
        () => ErrorHandler.logError(
          e: notSaved(
            CanDoListSave.newCourse,
            CanDoListNotSavedReason.readFailed,
          ),
          data: const {},
        ),
      );
      expect(again.breadcrumbs!.last.data!['room_id'], '!course:server');
    });
  });
}
