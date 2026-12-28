import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/panel_types_enum.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/l10n/l10n_en.dart';
import 'package:fluffychat/pangea/common/constants/can_do_term.dart';
import 'package:fluffychat/routes/world/right_panel/panel_card_with_header.dart';
import 'package:fluffychat/widgets/analytics_summary/progress_indicators_enum.dart';

/// #8729 — every workspace panel is ONE named semantic group, authored by the
/// panel dispatchers. Two guarantees here: every panel type resolves a
/// non-empty display name (the group label source), and the shared header
/// widget contributes no group of its own (it would nest a second group
/// inside every headered panel).
void main() {
  test('every panel type has a display name for its group label', () {
    final l10n = L10nEn();
    for (final type in PanelTypesEnum.values) {
      expect(
        type.displayName(l10n).trim(),
        isNotEmpty,
        reason:
            '${type.name} needs a name — the dispatchers label every '
            "panel's semantic group with it (#8729)",
      );
    }
  });

  // #10338: the right-panel dispatcher names an analytics page's group and
  // close button by AnalyticsTokenParam.title, and the Can-Dos tab's said
  // "Activities" under a "Can-Dos" heading. The Can-Dos page draws its
  // heading from the same name; the other headings are checked on staging.
  testWidgets('each analytics page has the name its heading shows', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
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
    final l10n = L10n.of(context);

    String tabName(String token) =>
        (PanelToken.parse(token)! as AnalyticsPanelToken).param!.title(context);

    final headings = {
      'analytics:sessions': CanDoTerm.plural,
      'analytics:vocab': l10n.vocab,
      'analytics:grammar': l10n.grammar,
      'analytics:level': l10n.level,
      'analytics:vocab/deleted': l10n.deletedVocab,
      'analytics:grammar/deleted': l10n.grammar,
    };
    for (final MapEntry(key: token, value: heading) in headings.entries) {
      expect(tabName(token), heading, reason: token);
    }

    final canDos = tabName('analytics:sessions');
    expect(l10n.pageLabel(canDos), 'Can-Dos page');
    expect(
      PanelTypesEnum.analytics.closeButtonLabel(l10n, named: canDos),
      'Close Can-Dos',
    );
    expect(
      ProgressIndicatorEnum.values.map((tab) => tab.tooltip(context)),
      isNot(contains(l10n.activities)),
      reason: 'no analytics tab is headed "Activities"',
    );
  });

  testWidgets('the shared header widget authors no semantic group of its own', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: PanelCardWithHeader(
            title: 'Sample',
            icon: Icons.close,
            onLeading: () {},
            tooltip: 'Close sample',
            child: const Text('content'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final l10n = L10n.of(tester.element(find.byType(PanelCardWithHeader)));
    expect(
      find.bySemanticsLabel(l10n.pageLabel('Sample')),
      findsNothing,
      reason:
          'the dispatcher authors the one group per panel (#8729); a second '
          'group here nests a group inside a group on every headered panel',
    );
    expect(find.text('Sample'), findsOneWidget);
    semantics.dispose();
  });
}
