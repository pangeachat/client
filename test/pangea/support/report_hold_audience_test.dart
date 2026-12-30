import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/support/report/report_hold_audience.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_matrix.dart';
import '../fake_pangea_controller.dart';
import '../get_test_client.dart';

/// Holding on a screen asks the account the report is sent from.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('report_audience');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    await GetStorage.init('env_override');
  });

  testWidgets('another signed-in account does not turn the hold on', (
    tester,
  ) async {
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final (blocksSupport, canReport) = (await tester.runAsync(() async {
      final first = await getTestClient(name: 'first');
      final second = await getTestClient(name: 'second', deviceId: 'SECOND');
      await first.handleSync(
        SyncUpdate(
          nextBatch: 'b1',
          accountData: [
            BasicEvent(
              type: 'm.ignored_user_list',
              content: {
                'ignored_users': {Environment.supportUserId: {}},
              },
            ),
          ],
        ),
      );
      return (first, second);
    }))!;
    MatrixState.pangeaController = FakePangeaController();

    Future<bool> holdIsOnFor(List<Client> clients) async {
      late BuildContext inside;
      await tester.pumpWidget(
        TestMatrix(
          // The account in use is the first until the user switches.
          key: UniqueKey(),
          clients: clients,
          store: store,
          child: Builder(
            builder: (context) {
              inside = context;
              return const SizedBox();
            },
          ),
        ),
      );
      return ReportHoldAudience.includesUserOf(inside);
    }

    expect(await holdIsOnFor([blocksSupport, canReport]), isFalse);
    expect(await holdIsOnFor([canReport, blocksSupport]), isTrue);
    await tester.runAsync(() async {
      await blocksSupport.dispose();
      await canReport.dispose();
    });
  });
}
