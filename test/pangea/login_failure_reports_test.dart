import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/home/login_loading_dialog.dart';
import 'package:fluffychat/routes/home/p_sso_dialog.dart';

/// A client whose sign-in fails with [failure] before any request is made.
class _FailingLoginClient extends Client {
  final Object failure;

  _FailingLoginClient(this.failure, DatabaseApi database)
    : super('login_failure_reports_test', database: database);

  @override
  Future<LoginResponse> login(
    String type, {
    AuthenticationIdentifier? identifier,
    String? password,
    String? token,
    String? deviceId,
    String? initialDeviceDisplayName,
    bool? refreshToken,
    String? user,
    String? medium,
    String? address,
    void Function(InitState)? onInitStateChanged,
  }) async => throw failure;
}

void main() {
  late DatabaseApi database;
  late List<String> reports;

  setUpAll(() async {
    database = await MatrixSdkDatabase.init(
      'login_failure_reports_test',
      database: await databaseFactoryFfi.openDatabase(':memory:'),
      sqfliteFactory: databaseFactoryFfi,
    );
  });

  /// A widget test that collects what reaches `ErrorHandler` into [reports].
  /// The print hook is put back inside the body, before the binding checks
  /// that no debug variable was left changed.
  void testReports(String name, Future<void> Function(WidgetTester) body) {
    testWidgets(name, (tester) async {
      reports = [];
      final debugPrintBefore = debugPrint;
      debugPrint = (message, {wrapWidth}) {
        if (message?.startsWith('error message:') ?? false) {
          reports.add(message!);
        }
      };
      try {
        await body(tester);
      } finally {
        debugPrint = debugPrintBefore;
      }
    });
  }

  /// Opens [dialog] from a page and returns what the dialog popped with.
  Future<List<Object?>> openDialog(WidgetTester tester, Widget dialog) async {
    final popped = <Object?>[];
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => popped.add(
              await showDialog<Object?>(
                context: context,
                builder: (_) => dialog,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    // The localizations load before the page shows.
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return popped;
  }

  group('SSO dialog', () {
    testReports('a failed provider sign-in is reported and closes the dialog', (
      tester,
    ) async {
      final popped = await openDialog(
        tester,
        SSODialog(future: () async => throw StateError('provider failed')),
      );
      expect(find.byType(SSODialog), findsNothing);
      expect(popped, [null]);
      expect(reports, ['error message: Bad state: provider failed']);
    });

    testReports('a cancelled sign-in is not reported', (tester) async {
      final popped = await openDialog(
        tester,
        SSODialog(future: () async => null),
      );
      expect(find.byType(SSODialog), findsNothing);
      expect(popped, [null]);
      expect(reports, isEmpty);
    });

    testReports('a token closes the dialog with it', (tester) async {
      final popped = await openDialog(
        tester,
        SSODialog(future: () async => 'login-token'),
      );
      expect(popped, ['login-token']);
      expect(reports, isEmpty);
    });
  });

  group('Login loading dialog', () {
    testReports('a sign-in that could not finish is reported', (tester) async {
      var onErrorCalls = 0;
      await openDialog(
        tester,
        LoginLoadingDialog(
          client: _FailingLoginClient(StateError('setup failed'), database),
          loginType: LoginType.mLoginPassword,
          onError: () => onErrorCalls++,
        ),
      );
      expect(reports, ['error message: Bad state: setup failed']);
      expect(onErrorCalls, 1);
    });

    testReports('the homeserver refusing the credentials is not reported', (
      tester,
    ) async {
      var onErrorCalls = 0;
      await openDialog(
        tester,
        LoginLoadingDialog(
          client: _FailingLoginClient(
            MatrixException.fromJson({
              'errcode': 'M_FORBIDDEN',
              'error': 'Invalid username or password',
            }),
            database,
          ),
          loginType: LoginType.mLoginPassword,
          onError: () => onErrorCalls++,
        ),
      );
      expect(reports, isEmpty);
      expect(onErrorCalls, 1);
      expect(find.text('Invalid username or password'), findsOneWidget);
    });
  });
}
