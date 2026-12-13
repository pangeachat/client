import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_xp_tally.dart';

/// The header's running XP is signed, so a session that has lost XP reads as
/// a loss rather than a bare number.
void main() {
  test('the tally signs gains and losses', () {
    expect(PracticeSessionXpTally.format(0), '+0 XP');
    expect(PracticeSessionXpTally.format(12), '+12 XP');
    expect(PracticeSessionXpTally.format(-3), '−3 XP');
  });
}
