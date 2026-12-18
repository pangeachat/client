import 'package:flutter/foundation.dart';

import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/utils/firebase_analytics.dart';

/// Refuses the user id, as the platform can.
class _RefusingAnalytics implements FirebaseAnalytics {
  @override
  Future<void> setUserId({String? id, AnalyticsCallOptions? callOptions}) =>
      Future.error(StateError('user id refused'));

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  setUp(() => GoogleAnalytics.analytics = _RefusingAnalytics());
  tearDown(() => GoogleAnalytics.analytics = null);

  // Each caller goes on after this: an account's set-up on sign-in, and the
  // rest of the app's start.
  test('a refused user id is reported, not thrown to the caller', () async {
    final reports = <String>[];
    final debugPrintBefore = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('error message:') ?? false) {
        reports.add(message!);
      }
    };

    try {
      await GoogleAnalytics.analyticsUserUpdate('@learner:example.org');
    } finally {
      debugPrint = debugPrintBefore;
    }

    expect(reports, [contains('user id refused')]);
  });
}
