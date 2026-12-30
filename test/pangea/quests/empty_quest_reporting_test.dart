import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/quests/quest_objectives_loader.dart';
import 'package:fluffychat/features/quests/repo/quest_repo.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';

/// A quest that loads with no activities to show is reported once per quest
/// per session (#9902), under its own type: [MissingQuestException] means a
/// confirmed 404, which this is not.
void main() {
  setUp(ErrorHandler.resetReportedOnceKeysForTest);

  test('EmptyQuestException has a diagnosable toString', () {
    expect(
      EmptyQuestException().toString(),
      'EmptyQuestException: quest plan loaded with no activities to show',
    );
  });

  test('reports a quest once per session, then throttles', () async {
    expect(await QuestObjectivesLoader.reportEmptyQuest('quest-1'), isTrue);
    expect(await QuestObjectivesLoader.reportEmptyQuest('quest-1'), isFalse);
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      contains('quest-plan-empty:quest-1'),
    );
  });

  test('spends a separate key per quest', () async {
    expect(await QuestObjectivesLoader.reportEmptyQuest('quest-1'), isTrue);
    expect(await QuestObjectivesLoader.reportEmptyQuest('quest-2'), isTrue);
  });

  test('does not spend the missing-quest key', () async {
    await QuestObjectivesLoader.reportEmptyQuest('quest-1');
    expect(
      ErrorHandler.reportedOnceKeysForTest,
      isNot(contains('quest-plan-404:quest-1')),
    );
  });
}
