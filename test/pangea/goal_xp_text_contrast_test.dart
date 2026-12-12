import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/config/pangea_colors.dart';
import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_mode.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/goal_header_constants.dart';

/// #9929 — the XP beside an activity's goals is gold text, so it must clear
/// WCAG AA (4.5:1) on every background it is drawn on: the app bar's colour,
/// and the goal band's gold tint once every goal is earned.
void main() {
  double contrast(Color a, Color b) {
    final la = a.computeLuminance();
    final lb = b.computeLuminance();
    return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'gold XP text clears 4.5:1 on the goal band, ${brightness.name}',
      (tester) async {
        late ThemeData theme;
        await tester.pumpWidget(
          Builder(
            builder: (context) {
              theme = FluffyThemes.buildTheme(context, brightness);
              return const SizedBox.shrink();
            },
          ),
        );
        for (final isComplete in [false, true]) {
          final band = GoalHeaderConstants.bandColor(
            theme,
            isComplete: isComplete,
          );
          expect(
            contrast(theme.pangea.gold, band),
            greaterThanOrEqualTo(4.5),
            reason: 'complete: $isComplete',
          );
        }
        expect(
          contrast(theme.pangea.gold, theme.colorScheme.surface),
          greaterThanOrEqualTo(4.5),
        );
      },
    );
  }

  test('a discussion calls its goals questions', () async {
    final l10n = await L10n.delegate.load(const Locale('en'));
    expect(ActivityMode.roleplay.goalsLabel(l10n), l10n.goals);
    expect(ActivityMode.discussion.goalsLabel(l10n), l10n.activityQuestions);
    expect(
      ActivityMode.discussion.allGoalsDoneHint(l10n, touch: true),
      l10n.allQuestionsAnsweredHintTouch,
    );
  });
}
