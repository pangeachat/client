import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/notifications/communication_preferences.dart';
import 'package:fluffychat/features/notifications/contact_preferences.dart';
import 'package:fluffychat/features/notifications/email_category.dart';
import 'package:fluffychat/features/notifications/email_preferences.dart';

void main() {
  EmailPreferences preferences({
    Set<String> accountRefused = const {},
    bool accountAllOff = false,
    Set<String> contactRefused = const {},
    bool contactAllOff = false,
    bool suppressed = false,
    bool disabled = false,
  }) => EmailPreferences(
    addresses: const {'learner@example.com'},
    account: CommunicationPreferences(
      refused: accountRefused,
      allOff: accountAllOff,
    ),
    contact: ContactPreferences(
      refused: contactRefused,
      allOff: contactAllOff,
      suppressed: suppressed,
      disabled: disabled,
    ),
  );

  group('EmailPreferences', () {
    test('with nothing refused every kind is sent', () {
      final all = preferences();
      expect(EmailCategory.values.every(all.isSent), isTrue);
      expect(all.paused, isFalse);
    });

    test('a kind is off when only the account refused it', () {
      final refused = preferences(accountRefused: {'suggestions'});
      expect(refused.isSent(EmailCategory.suggestions), isFalse);
      expect(refused.contactRefuses(EmailCategory.suggestions), isFalse);
      expect(refused.isSent(EmailCategory.campaigns), isTrue);
    });

    test('a kind is off when only the contact refused it', () {
      final refused = preferences(contactRefused: {'campaigns'});
      expect(refused.isSent(EmailCategory.campaigns), isFalse);
      expect(refused.contactRefuses(EmailCategory.campaigns), isTrue);
    });

    test('the contact cannot refuse missed-message email', () {
      final refused = preferences(contactRefused: {'missed_message'});
      expect(refused.isSent(EmailCategory.missedMessage), isTrue);
      expect(refused.contactRefuses(EmailCategory.missedMessage), isFalse);
    });

    test('a pause in either record pauses', () {
      expect(preferences(accountAllOff: true).paused, isTrue);
      expect(preferences(contactAllOff: true).paused, isTrue);
    });

    test('the pause stops reminders and news but not email from people', () {
      final paused = preferences(accountAllOff: true);
      expect(paused.isSent(EmailCategory.missedMessage), isTrue);
      expect(paused.isSent(EmailCategory.courseInvite), isTrue);
      for (final category in EmailCategory.values.where(
        (category) => category.coveredByPause,
      )) {
        expect(paused.isSent(category), isFalse, reason: category.wireName);
        expect(paused.isChosen(category), isTrue, reason: category.wireName);
      }
    });

    test('a suppressed or disabled contact is undeliverable', () {
      expect(preferences().undeliverable, isFalse);
      expect(preferences(suppressed: true).undeliverable, isTrue);
      expect(preferences(disabled: true).undeliverable, isTrue);
    });
  });

  group('EmailCategory', () {
    test('wire names are the catalog categories a person can refuse', () {
      expect(EmailCategory.values.map((category) => category.wireName), {
        'missed_message',
        'course_invite',
        'activity_nudges',
        'suggestions',
        'class_messages',
        'onboarding_nudges',
        'trial_marketing',
        'campaigns',
        'teacher_setup',
        'weekly_class_report',
      });
    });
  });

  group('ContactPreferences', () {
    test('reads the endpoint answer', () {
      final contact = ContactPreferences.fromJson({
        'refused': ['campaigns'],
        'all_off': true,
        'suppressed': false,
        'disabled': false,
      });
      expect(contact.refused, {'campaigns'});
      expect(contact.allOff, isTrue);
      expect(contact.undeliverable, isFalse);
    });

    test('an answer of the wrong shape throws, never reads as nothing '
        'refused', () {
      expect(
        () => ContactPreferences.fromJson({'refused': 'campaigns'}),
        throwsFormatException,
      );
      expect(
        () => ContactPreferences.fromJson({
          'refused': <String>[],
          'all_off': false,
          'suppressed': false,
        }),
        throwsFormatException,
      );
    });
  });

  group('CommunicationPreferences', () {
    final now = DateTime.utc(2026, 12, 23);

    test('refusing a kind keeps the others and records the app', () {
      final updated = const CommunicationPreferences(
        refused: {'campaigns'},
        allOff: true,
      ).withCategoryRefused('suggestions', true, now);
      expect(updated.refused, {'campaigns', 'suggestions'});
      expect(updated.allOff, isTrue);
      expect(updated.source, CommunicationPreferences.sourceApp);
      expect(updated.updatedTs, now.millisecondsSinceEpoch);
    });

    test('the pause keeps each kind\'s own refusal', () {
      final updated = const CommunicationPreferences(
        refused: {'campaigns'},
      ).withAllOff(true, now);
      expect(updated.allOff, isTrue);
      expect(updated.refused, {'campaigns'});
      expect(updated.withAllOff(false, now).refused, {'campaigns'});
    });
  });
}
