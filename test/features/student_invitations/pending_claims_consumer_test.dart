import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/pending_claims_consumer.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/utils/p_vguard.dart';
import 'package:fluffychat/widgets/matrix.dart';

class _FakeClient implements Client {
  _FakeClient(this.httpClient);

  @override
  final http.Client httpClient;

  @override
  bool isLogged() => true;

  @override
  Uri? get homeserver => Uri.parse('https://matrix.example.org');

  @override
  String? get accessToken => 'syt_student';

  @override
  Room? getRoomById(String id) => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeMatrix implements MatrixState {
  _FakeMatrix(this.client);

  @override
  final Client client;

  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_FakeMatrix';

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The shell's consumer opens an invitation the `/` guard stores while the
/// shell is already up, even when that landing leaves the URL as it was.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const inv = 'Q2xhc3NJbnZpdGUtMDAx_-';
  late List<http.Request> sent;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('claims_consumer');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
  });

  setUp(() async {
    sent = [];
    await SpaceCodeRepo.clearPendingInvitation();
    await SpaceCodeRepo.setSeatApprovalPending(false);
  });

  testWidgets('an invitation stored on `/` while the shell is up is opened '
      'without a navigation', (tester) async {
    final module = MockClient((request) async {
      sent.add(request);
      return http.Response(
        jsonEncode({
          'result': 'claimed',
          'invitation_id': inv,
          'room_id': '!c:example.org',
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrix(_FakeClient(module)),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: PendingClaimsConsumer(uri: Uri.parse('/'))),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(sent, isEmpty, reason: 'nothing was stored when it mounted');

    // The link `/?inv=<id>` opened while on `/`: the guard stores the id and
    // strips back to `/`, so the consumer's location does not change.
    final stripped = await tester.runAsync(
      () => PAuthGaurd.stashInvitation(Uri.parse('/?inv=$inv')),
    );
    expect(stripped, '/');
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();

    expect(sent.map((r) => r.url.path), [
      '/_synapse/client/pangea/v1/student_invitations/$inv/open',
    ]);
    expect(SpaceCodeRepo.pendingInvitation, isNull);
  });
}
