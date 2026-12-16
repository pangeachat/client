import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/analytics/construct_type_enum.dart';
import 'package:fluffychat/features/analytics_data/analytics_data_service.dart';
import 'package:fluffychat/features/analytics_data/analytics_update_dispatcher.dart';
import 'package:fluffychat/features/navigation/token_params/analytics_practice_token.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/analytics/construct_analytics/practice/practice_session_holder.dart';
import 'package:fluffychat/routes/world/right_panel/right_panel_analytics_practice_subpage.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// Analytics still loading, so the panel claims its session and waits.
class _LoadingAnalytics implements AnalyticsDataService {
  @override
  final Completer<void> initCompleter = Completer<void>();

  @override
  late final AnalyticsUpdateDispatcher updateDispatcher =
      AnalyticsUpdateDispatcher(this);

  @override
  bool get hasInitError => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// #10060 — the end card's button sits beside an open practice panel, so a tap
/// can change what that panel practises without closing it first.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;

  setUpAll(() async => client = await getTestClient());
  tearDownAll(() => client.dispose());

  testWidgets('an open practice panel takes up the scope its address changes '
      'to', (tester) async {
    final controller = FakePangeaController(
      client: client,
      analytics: _LoadingAnalytics(),
    );
    MatrixState.pangeaController = controller;

    Future<void> open({String? missionId, String? activityRoomId}) async {
      await tester.pumpWidget(
        Provider<MatrixState>.value(
          value: controller.matrixState,
          child: MaterialApp(
            localizationsDelegates: L10n.localizationsDelegates,
            supportedLocales: L10n.supportedLocales,
            home: RightPanelAnalyticsPracticeSubpage(
              param: AnalyticsPracticeTokenParam(
                constructType: ConstructTypeEnum.vocab,
                missionId: missionId,
                activityRoomId: activityRoomId,
              ),
              icon: Icons.close,
              tooltip: 'Close',
              close: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }

    final holder = PracticeSessionHolder.instance;
    await open();
    final unscoped = holder.current;
    expect(unscoped!.activityRoomId, isNull);

    await open(activityRoomId: '!a:example.org');
    final first = holder.current;
    expect(first!.activityRoomId, '!a:example.org');

    await open(activityRoomId: '!a:example.org');
    expect(holder.current, same(first));

    await open(activityRoomId: '!b:example.org');
    expect(holder.current!.activityRoomId, '!b:example.org');

    await open(missionId: 'lo-1');
    expect(holder.current!.missionId, 'lo-1');
    expect(holder.current!.activityRoomId, isNull);

    holder.end();
    await tester.pumpWidget(const SizedBox());
  });
}
