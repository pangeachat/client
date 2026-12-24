import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/navigation/token_params/room_subpage_token.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/world/left_panel/left_panel_room_details_subpage.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../../utils/test_client.dart';
import '../fake_matrix.dart';

void main() {
  late Client client;

  setUpAll(() async {
    client = await prepareTestClient();
  });

  tearDownAll(() => client.dispose());

  for (final subpage in [RoomSubpageEnum.invite, RoomSubpageEnum.emotes]) {
    testWidgets(
      'an unresolvable course id on ${subpage.name} renders the panel close control',
      (tester) async {
        const closeKey = Key('the-close-button');

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: Provider<MatrixState>.value(
              value: FakeMatrixState(client),
              child: LeftPanelRoomDetailsSubpage(
                roomId: '!fakecourseId:fakeserver.notexisting',
                param: RoomSubpageTokenParam(subpage: subpage),
                closeButton: const IconButton(
                  key: closeKey,
                  icon: Icon(Icons.close),
                  onPressed: null,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Read the localized string from the live element tree rather than
        // awaiting L10n.delegate.load — awaiting that future stalls the
        // testWidgets fake-async clock.
        final l10n = L10n.of(
          tester.element(find.byType(LeftPanelRoomDetailsSubpage)),
        );
        expect(find.text(l10n.oopsSomethingWentWrong), findsOneWidget);
        expect(find.byKey(closeKey), findsOneWidget);
      },
    );
  }
}
