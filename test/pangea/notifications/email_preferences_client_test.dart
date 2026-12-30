import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/notifications/email_category.dart';
import 'package:fluffychat/features/notifications/notifications_client_extension.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import '../get_test_client.dart';
import 'fake_email_preferences_server.dart';

/// client#9234: the app reads both records of what a person refused, and
/// turning a kind back on clears both.
void main() {
  late FakeEmailPreferencesServer server;
  late Client client;

  setUp(() async {
    server = FakeEmailPreferencesServer();
    client = await getTestClient(httpClient: server);
  });

  tearDown(() => client.dispose());

  test('reads the account and the contact', () async {
    server.accountPreferences = {
      'refused': ['suggestions'],
      'all_off': false,
    };
    server.contact = {
      'refused': ['campaigns'],
      'all_off': false,
      'suppressed': false,
      'disabled': false,
    };
    final preferences = await client.emailPreferences;
    expect(preferences.addresses, {'learner@example.com'});
    expect(preferences.isSent(EmailCategory.suggestions), isFalse);
    expect(preferences.isSent(EmailCategory.campaigns), isFalse);
    expect(preferences.isSent(EmailCategory.activityNudges), isTrue);
  });

  test('a contact that cannot be read fails the whole read', () async {
    server.contactUnavailable = true;
    await expectLater(
      client.emailPreferences,
      throwsA(isA<PangeaHttpException>()),
    );
  });

  test('an account with no address does not ask about a contact', () async {
    server
      ..addresses = []
      ..contactUnavailable = true;
    final preferences = await client.emailPreferences;
    expect(preferences.hasAddress, isFalse);
  });

  test('turning a kind off writes the account only', () async {
    final current = await client.emailPreferences;
    await client.setEmailCategoryEnabled(
      EmailCategory.campaigns,
      false,
      current: current,
    );
    expect(server.accountPreferences?['refused'], ['campaigns']);
    expect(server.accountPreferences?['source'], 'app');
    expect(server.contactClears, isEmpty);
  });

  test('turning on a kind both records refused clears both', () async {
    server.accountPreferences = {
      'refused': ['campaigns', 'suggestions'],
      'all_off': false,
    };
    server.contact = {
      ...server.contact,
      'refused': ['campaigns'],
    };
    final current = await client.emailPreferences;
    await client.setEmailCategoryEnabled(
      EmailCategory.campaigns,
      true,
      current: current,
    );
    expect(server.contactClears, [
      {'category': 'campaigns'},
    ]);
    expect(server.accountPreferences?['refused'], ['suggestions']);
    expect(
      (await client.emailPreferences).isSent(EmailCategory.campaigns),
      isTrue,
    );
  });

  test('turning on a kind only the account refused asks the contact '
      'nothing', () async {
    server.accountPreferences = {
      'refused': ['campaigns'],
      'all_off': false,
    };
    final current = await client.emailPreferences;
    await client.setEmailCategoryEnabled(
      EmailCategory.campaigns,
      true,
      current: current,
    );
    expect(server.contactClears, isEmpty);
    expect(server.accountPreferences?['refused'], isEmpty);
  });

  test(
    'when the contact cannot be cleared the account stays refused',
    () async {
      server.accountPreferences = {
        'refused': ['campaigns'],
        'all_off': false,
      };
      server.contact = {
        ...server.contact,
        'refused': ['campaigns'],
      };
      final current = await client.emailPreferences;
      server.contactUnavailable = true;
      await expectLater(
        client.setEmailCategoryEnabled(
          EmailCategory.campaigns,
          true,
          current: current,
        ),
        throwsA(isA<PangeaHttpException>()),
      );
      expect(server.accountPreferences?['refused'], ['campaigns']);
    },
  );

  test('pausing writes the account and keeps each refusal', () async {
    server.accountPreferences = {
      'refused': ['campaigns'],
      'all_off': false,
    };
    final current = await client.emailPreferences;
    await client.setEmailPaused(true, current: current);
    expect(server.accountPreferences?['all_off'], isTrue);
    expect(server.accountPreferences?['refused'], ['campaigns']);
    expect(server.contactClears, isEmpty);
  });

  test('lifting the pause clears the contact\'s pause too', () async {
    server.accountPreferences = {'refused': <String>[], 'all_off': true};
    server.contact = {...server.contact, 'all_off': true};
    final current = await client.emailPreferences;
    await client.setEmailPaused(false, current: current);
    expect(server.contactClears, [
      {'all_off': true},
    ]);
    expect(server.accountPreferences?['all_off'], isFalse);
    expect((await client.emailPreferences).paused, isFalse);
  });

  test('a pause the contact would not lift stays on the account', () async {
    server.accountPreferences = {'refused': <String>[], 'all_off': true};
    server.contact = {...server.contact, 'all_off': true};
    final current = await client.emailPreferences;
    server.contactUnavailable = true;
    await expectLater(
      client.setEmailPaused(false, current: current),
      throwsA(anything),
    );
    expect(server.accountPreferences?['all_off'], isTrue);
  });

  test('an account with two addresses lists both', () async {
    server.addresses = ['learner@example.com', 'second@example.com'];
    final preferences = await client.emailPreferences;
    expect(preferences.addresses, [
      'learner@example.com',
      'second@example.com',
    ]);
  });

  test('missed-message email keeps its pusher in step', () async {
    server.accountPreferences = {
      'refused': ['missed_message'],
      'all_off': false,
    };
    final current = await client.emailPreferences;
    await client.setEmailCategoryEnabled(
      EmailCategory.missedMessage,
      true,
      current: current,
    );
    expect(server.accountPreferences?['refused'], isEmpty);
    expect(server.pusherPosts.single['kind'], 'email');
    expect(server.pusherPosts.single['pushkey'], 'learner@example.com');
    expect(server.contactClears, isEmpty);
  });
}
