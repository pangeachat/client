import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';

/// An activity's card names a level only where it is true: the learner's own
/// ongoing session's level; else the one level every open session shares;
/// else none.
void main() {
  test('the learner\'s own ongoing session names its level', () {
    expect(
      PlayLevel.shownOnCard(
        own: PlayLevel.hard,
        open: [PlayLevel.easy, PlayLevel.medium],
      ),
      PlayLevel.hard,
    );
  });

  test('open sessions all at one level name it', () {
    expect(
      PlayLevel.shownOnCard(open: [PlayLevel.medium, PlayLevel.medium]),
      PlayLevel.medium,
    );
  });

  test('open sessions at mixed levels name none', () {
    expect(
      PlayLevel.shownOnCard(open: [PlayLevel.easy, PlayLevel.hard]),
      isNull,
    );
  });

  test('no own session and none open names none', () {
    expect(PlayLevel.shownOnCard(), isNull);
  });
}
