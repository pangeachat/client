import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_notifications/email_preferences_section.dart';
import '../get_test_client.dart';
import 'fake_email_preferences_server.dart';

/// client#9234: the Email part of Settings › Notifications.
void main() {
  late FakeEmailPreferencesServer server;
  late Client client;

  setUp(() async {
    server = FakeEmailPreferencesServer();
    client = await getTestClient(httpClient: server);
  });

  tearDown(() => client.dispose());

  /// The requests mix real async (the client's database) with timers in the
  /// test's fake clock, so both are advanced until the section stops loading.
  Future<void> settle(WidgetTester tester, {bool loaded = true}) async {
    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    if (loaded) expect(find.byType(CircularProgressIndicator), findsNothing);
  }

  Future<L10n> pumpSection(WidgetTester tester) async {
    tester.view.physicalSize = const Size(500, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: EmailPreferencesSection(client: client),
          ),
        ),
      ),
    );
    await settle(tester);
    return L10n.of(tester.element(find.byType(EmailPreferencesSection)));
  }

  void leaveAndComeBack(WidgetTester tester) {
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
  }

  SwitchListTile tile(WidgetTester tester, String title) => tester.widget(
    find.ancestor(of: find.text(title), matching: find.byType(SwitchListTile)),
  );

  void makeCourseAdmin() {
    final space = Room(id: '!course:x', client: client);
    for (final entry in {
      EventTypes.RoomCreate: {'type': RoomCreationTypes.mSpace},
      EventTypes.RoomPowerLevels: {
        'users': {client.userID!: SpaceConstants.powerLevelOfAdmin},
      },
    }.entries) {
      space.setState(
        StrippedStateEvent(
          type: entry.key,
          content: entry.value,
          senderId: client.userID!,
          stateKey: '',
        ),
      );
    }
    client.rooms.add(space);
  }

  testWidgets('shows a switch per kind, off where either record refused', (
    tester,
  ) async {
    server.accountPreferences = {
      'refused': ['suggestions'],
      'all_off': false,
    };
    server.contact = {
      ...server.contact,
      'refused': ['campaigns'],
    };
    final l10n = await pumpSection(tester);

    expect(find.text(l10n.emailSentTo('learner@example.com')), findsOneWidget);
    expect(tile(tester, l10n.emailMissedMessagesTitle).value, isTrue);
    expect(tile(tester, l10n.emailSuggestionsTitle).value, isFalse);
    expect(tile(tester, l10n.emailNewsTitle).value, isFalse);
    expect(tile(tester, l10n.emailPauseAllTitle).value, isFalse);
    expect(find.text(l10n.emailGroupTeachers), findsNothing);
    expect(find.text(l10n.emailCourseSetupTitle), findsNothing);
  });

  testWidgets('turning a kind on clears both records and shows it on', (
    tester,
  ) async {
    server.accountPreferences = {
      'refused': ['campaigns'],
      'all_off': false,
    };
    server.contact = {
      ...server.contact,
      'refused': ['campaigns'],
    };
    final l10n = await pumpSection(tester);

    await tester.tap(find.text(l10n.emailNewsTitle));
    await settle(tester);

    expect(server.contactClears, [
      {'category': 'campaigns'},
    ]);
    expect(server.accountPreferences?['refused'], isEmpty);
    expect(tile(tester, l10n.emailNewsTitle).value, isTrue);
  });

  testWidgets('a failed change leaves the switch off', (tester) async {
    server.contact = {
      ...server.contact,
      'refused': ['campaigns'],
    };
    final l10n = await pumpSection(tester);

    server.contactUnavailable = true;
    await tester.tap(find.text(l10n.emailNewsTitle));
    await settle(tester);
    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);

    server.contactUnavailable = false;
    await tester.tap(find.text(l10n.tryAgain));
    await settle(tester);
    expect(tile(tester, l10n.emailNewsTitle).value, isFalse);
  });

  testWidgets('the pause dims reminders and news, not email from people', (
    tester,
  ) async {
    server.accountPreferences = {'refused': <String>[], 'all_off': true};
    final l10n = await pumpSection(tester);

    expect(tile(tester, l10n.emailPauseAllTitle).value, isTrue);
    expect(tile(tester, l10n.emailMissedMessagesTitle).value, isTrue);
    expect(tile(tester, l10n.emailMissedMessagesTitle).onChanged, isNotNull);
    expect(tile(tester, l10n.emailSuggestionsTitle).value, isFalse);
    expect(tile(tester, l10n.emailSuggestionsTitle).onChanged, isNull);
    expect(find.text(l10n.emailNotSentWhilePaused), findsNWidgets(6));
  });

  testWidgets('a state that could not be read shows no switches', (
    tester,
  ) async {
    server.contactUnavailable = true;
    final l10n = await pumpSection(tester);

    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);

    server.contactUnavailable = false;
    await tester.tap(find.text(l10n.tryAgain));
    await settle(tester);
    expect(find.text(l10n.emailLoadErrorTitle), findsNothing);
    expect(tile(tester, l10n.emailMissedMessagesTitle).value, isTrue);
  });

  testWidgets('an account with no address is offered to add one', (
    tester,
  ) async {
    server.addresses = [];
    final l10n = await pumpSection(tester);

    expect(find.text(l10n.emailNoAddressTitle), findsOneWidget);
    expect(find.text(l10n.emailAddAddress), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  for (final field in ['suppressed', 'disabled']) {
    testWidgets('an address on hold ($field) warns and locks nothing', (
      tester,
    ) async {
      server.contact = {...server.contact, field: true};
      final l10n = await pumpSection(tester);

      expect(find.text(l10n.emailUndeliverableTitle), findsOneWidget);
      expect(find.text(l10n.emailChangeAddress), findsOneWidget);

      // Missed-message email can still arrive, so it can still be refused.
      await tester.tap(find.text(l10n.emailMissedMessagesTitle));
      await settle(tester);
      expect(server.accountPreferences?['refused'], ['missed_message']);
      expect(tile(tester, l10n.emailMissedMessagesTitle).value, isFalse);
    });
  }

  testWidgets('addresses that could not be read show no switches', (
    tester,
  ) async {
    server.addressesUnavailable = true;
    final l10n = await pumpSection(tester);

    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('a change that saved but could not be read back does not say '
      'nothing changed', (tester) async {
    final l10n = await pumpSection(tester);

    server.contactUnavailable = true;
    await tester.tap(find.text(l10n.emailNewsTitle));
    await settle(tester);

    expect(server.accountPreferences?['refused'], ['campaigns']);
    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);
    expect(l10n.emailLoadErrorBody, isNot(contains('Nothing has changed')));
  });

  testWidgets('a switch keeps keyboard focus through its own change', (
    tester,
  ) async {
    final l10n = await pumpSection(tester);
    final node = Focus.of(
      tester.element(find.text(l10n.emailActivityRemindersTitle)),
    );
    node.requestFocus();
    await tester.pump();
    expect(node.hasFocus, isTrue);

    await tester.tap(find.text(l10n.emailActivityRemindersTitle));
    await tester.pump();
    expect(
      Focus.of(
        tester.element(find.text(l10n.emailActivityRemindersTitle)),
      ).hasFocus,
      isTrue,
    );
    await settle(tester);
    expect(tile(tester, l10n.emailActivityRemindersTitle).value, isFalse);
    expect(
      Focus.of(
        tester.element(find.text(l10n.emailActivityRemindersTitle)),
      ).hasFocus,
      isTrue,
    );
  });

  testWidgets('a refused teacher kind is listed for an account with no '
      'course', (tester) async {
    server.contact = {
      ...server.contact,
      'refused': ['teacher_setup'],
    };
    final l10n = await pumpSection(tester);

    expect(find.text(l10n.emailGroupTeachers), findsOneWidget);
    expect(tile(tester, l10n.emailCourseSetupTitle).value, isFalse);

    await tester.tap(find.text(l10n.emailCourseSetupTitle));
    await settle(tester);
    expect(tile(tester, l10n.emailCourseSetupTitle).value, isTrue);
  });

  testWidgets('a switch moves at once and a second change is not dropped', (
    tester,
  ) async {
    final l10n = await pumpSection(tester);
    server.holdAccountWrite = Completer();

    await tester.tap(find.text(l10n.emailNewsTitle));
    await tester.pump();
    expect(tile(tester, l10n.emailNewsTitle).value, isFalse);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);

    await tester.tap(find.text(l10n.emailProOffersTitle));
    await tester.pump();
    expect(tile(tester, l10n.emailProOffersTitle).value, isFalse);

    server.holdAccountWrite!.complete();
    server.holdAccountWrite = null;
    await settle(tester);
    expect(
      server.accountPreferences?['refused'],
      unorderedEquals(['campaigns', 'trial_marketing']),
    );
    expect(tile(tester, l10n.emailNewsTitle).value, isFalse);
    expect(tile(tester, l10n.emailProOffersTitle).value, isFalse);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('coming back to the app shows a kind refused elsewhere', (
    tester,
  ) async {
    final l10n = await pumpSection(tester);
    expect(tile(tester, l10n.emailNewsTitle).value, isTrue);

    server.contact = {
      ...server.contact,
      'refused': ['campaigns'],
    };
    leaveAndComeBack(tester);
    await settle(tester);
    expect(tile(tester, l10n.emailNewsTitle).value, isFalse);
  });

  testWidgets('a refresh that fails on coming back keeps the switches', (
    tester,
  ) async {
    final l10n = await pumpSection(tester);

    server.contactUnavailable = true;
    leaveAndComeBack(tester);
    await settle(tester);
    expect(find.text(l10n.emailLoadErrorTitle), findsNothing);
    expect(tile(tester, l10n.emailNewsTitle).value, isTrue);
  });

  testWidgets('a save that stalls drops what was queued and shows no '
      'switches until it is read again', (tester) async {
    final l10n = await pumpSection(tester);
    final hold = server.holdAccountWrite = Completer();

    await tester.tap(find.text(l10n.emailNewsTitle));
    await tester.tap(find.text(l10n.emailProOffersTitle));
    await settle(tester);
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);

    // The request never ends, and Try again still reads the true state.
    await tester.tap(find.text(l10n.tryAgain));
    await settle(tester);
    expect(tile(tester, l10n.emailNewsTitle).value, isTrue);
    expect(tile(tester, l10n.emailProOffersTitle).value, isTrue);

    // It lands late: the section reads again, and the dropped change was
    // never sent.
    hold.complete();
    server.holdAccountWrite = null;
    await settle(tester);
    expect(server.accountPreferences?['refused'], ['campaigns']);
    expect(tile(tester, l10n.emailNewsTitle).value, isFalse);
    expect(tile(tester, l10n.emailProOffersTitle).value, isTrue);
  });

  testWidgets('changes still queued when the page is left are saved', (
    tester,
  ) async {
    final l10n = await pumpSection(tester);
    final hold = server.holdAccountWrite = Completer();

    await tester.tap(find.text(l10n.emailNewsTitle));
    await tester.tap(find.text(l10n.emailProOffersTitle));
    await tester.tap(find.text(l10n.emailSuggestionsTitle));
    await tester.pump();
    await tester.pumpWidget(const SizedBox());
    hold.complete();
    server.holdAccountWrite = null;
    await settle(tester);

    expect(
      server.accountPreferences?['refused'],
      unorderedEquals(['campaigns', 'trial_marketing', 'suggestions']),
    );
  });

  testWidgets('Try again after a stalled save ends on the error card when '
      'its read fails', (tester) async {
    final l10n = await pumpSection(tester);
    final write = server.holdAccountWrite = Completer();

    await tester.tap(find.text(l10n.emailNewsTitle));
    await settle(tester);
    await tester.pump(const Duration(seconds: 31));
    await settle(tester);
    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);

    // The stalled save ends while the Try again read is out, and the read
    // that follows fails.
    final read = server.holdContactRead = Completer();
    server.contactUnavailable = true;
    await tester.tap(find.text(l10n.tryAgain));
    await tester.pump();
    write.complete();
    server.holdAccountWrite = null;
    await settle(tester, loaded: false);
    read.complete();
    server.holdContactRead = null;
    await settle(tester);

    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('a change no read confirmed does not stay on screen when the '
      'reads fail', (tester) async {
    server.contact = {
      ...server.contact,
      'refused': ['campaigns'],
    };
    final l10n = await pumpSection(tester);

    server.contactUnavailable = true;
    final hold = server.holdContactRead = Completer();
    await tester.tap(find.text(l10n.emailNewsTitle));
    await settle(tester);
    expect(tile(tester, l10n.emailNewsTitle).value, isTrue);

    // The app resumes while the read after the failed save is still out.
    leaveAndComeBack(tester);
    await settle(tester);
    hold.complete();
    server.holdContactRead = null;
    await settle(tester);

    expect(find.text(l10n.emailLoadErrorTitle), findsOneWidget);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('a self-identified teacher with no course sees the teacher '
      'kinds', (tester) async {
    client.accountData[UserConstants.userProfile] = BasicEvent(
      type: UserConstants.userProfile,
      content: {
        UserConstants.userSettings: {
          UserConstants.selfIdentifiedRole: UserType.teacher.name,
        },
      },
    );
    final l10n = await pumpSection(tester);

    expect(find.text(l10n.emailGroupTeachers), findsOneWidget);
    expect(tile(tester, l10n.emailCourseSetupTitle).value, isTrue);
  });

  testWidgets('a course admin also sees the teacher kinds', (tester) async {
    makeCourseAdmin();
    final l10n = await pumpSection(tester);

    expect(find.text(l10n.emailGroupTeachers), findsOneWidget);
    expect(tile(tester, l10n.emailCourseSetupTitle).value, isTrue);
    expect(tile(tester, l10n.emailWeeklyClassReportTitle).value, isTrue);
  });
}
