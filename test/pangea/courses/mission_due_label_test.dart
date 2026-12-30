import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/mission_due_date.dart';
import 'package:fluffychat/l10n/l10n.dart';

/// The dates a Can-Do runs, as the course page and the full course plan
/// show them: an itinerary range in the course's time zone, with no year,
/// no time of day and no "Due".
void main() {
  const newYork = 'America/New_York';

  Future<String> label(
    WidgetTester tester,
    DateTime dueAt, {
    DateTime? startAt,
    String? timeZone = newYork,
  }) async {
    late String shown;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Builder(
          builder: (context) {
            shown = missionDueLabel(context, dueAt, timeZone, startAt: startAt);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    return shown;
  }

  testWidgets('a range inside one month names the month once', (tester) async {
    expect(
      await label(
        tester,
        DateTime.utc(2026, 12, 12, 22),
        startAt: DateTime.utc(2026, 12, 6, 15),
      ),
      'Dec 6-12',
    );
  });

  testWidgets('a range across months, or across the new year, names both', (
    tester,
  ) async {
    expect(
      await label(
        tester,
        DateTime.utc(2027, 1, 8, 22),
        startAt: DateTime.utc(2026, 12, 28, 15),
      ),
      'Dec 28-Jan 8',
    );
    // The same month a year apart is still two dates.
    expect(
      await label(
        tester,
        DateTime.utc(2027, 12, 8, 22),
        startAt: DateTime.utc(2026, 12, 28, 15),
      ),
      'Dec 28-Dec 8',
    );
  });

  testWidgets('with no start, or one on the end\'s own day, it is that day '
      'alone', (tester) async {
    final dueAt = DateTime.utc(2026, 12, 12, 22);
    expect(await label(tester, dueAt), 'Dec 12');
    expect(
      await label(tester, dueAt, startAt: DateTime.utc(2026, 12, 12, 14)),
      'Dec 12',
    );
  });

  testWidgets('both ends are read in the course\'s zone, so a class reads '
      'the same days wherever it is', (tester) async {
    // 03:00 UTC is still the evening before in New York, and already the
    // afternoon in Tokyo.
    final startAt = DateTime.utc(2026, 12, 7, 3);
    final dueAt = DateTime.utc(2026, 12, 13, 3);
    expect(await label(tester, dueAt, startAt: startAt), 'Dec 6-12');
    expect(
      await label(tester, dueAt, startAt: startAt, timeZone: 'Asia/Tokyo'),
      'Dec 7-13',
    );
  });

  testWidgets('an old zone name a browser still gives reads as its current '
      'zone', (tester) async {
    final dueAt = DateTime.utc(2026, 12, 12, 20);
    expect(
      await label(tester, dueAt, timeZone: 'Asia/Calcutta'),
      await label(tester, dueAt, timeZone: 'Asia/Kolkata'),
    );
    expect(await label(tester, dueAt, timeZone: 'Asia/Calcutta'), 'Dec 13');
  });

  testWidgets('an unknown zone, or none, falls back to the device\'s own '
      'day', (tester) async {
    final dueAt = DateTime.utc(2026, 12, 12, 12);
    final local = await label(tester, dueAt, timeZone: null);
    expect(await label(tester, dueAt, timeZone: 'Nowhere/Nope'), local);
  });
}
