import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';

/// The Settings and Profile rename dialogs show an error through
/// `toLocalizedString`: a name the server's name checks refused (#10023)
/// reads in the app language, not as the server's English sentence.
void main() {
  testWidgets('a refused display name reads as the name copy', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        locale: const Locale('en'),
        home: Builder(
          builder: (inner) {
            context = inner;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    final refused = MatrixException.fromJson({
      'errcode': 'M_FORBIDDEN',
      'error': 'server wording',
      ModerationRefusal.ruleField: ModerationRefusal.nameNotAllowed,
      'chat.pangea.moderation.automated': true,
    });
    expect(
      refused.toLocalizedString(context),
      L10n.of(context).moderationRefusedName,
    );
  });
}
