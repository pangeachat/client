import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/config/setting_keys.dart';
import 'package:fluffychat/features/authentication/device_storage_exception.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/startup/device_storage_failure_app.dart';
import 'package:fluffychat/routes/startup/device_storage_failure_page.dart';

void main() {
  DeviceStorageException storageFailure({required bool outOfSpace}) =>
      DeviceStorageException(
        const FileSystemException('Cannot write file'),
        StackTrace.empty,
        outOfSpace: outOfSpace,
        clientNamesToRestore: const {},
      );

  Future<void> neverRetried(DeviceStorageException _) =>
      throw StateError('retried');

  /// The app's lifecycle as the engine reports it, with the states between.
  Future<void> setLifecycle(AppLifecycleState state) =>
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            'flutter/lifecycle',
            const StringCodec().encodeMessage(state.toString()),
            (_) {},
          );

  Future<L10n> pumpPage(
    WidgetTester tester, {
    required DeviceStorageException failure,
    required Future<void> Function(DeviceStorageException failure) retry,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: DeviceStorageFailurePage(failure: failure, retry: retry),
      ),
    );
    await tester.pumpAndSettle();
    return L10n.of(tester.element(find.byType(DeviceStorageFailurePage)));
  }

  testWidgets('tells a learner whose device is full to free space', (
    tester,
  ) async {
    final l10n = await pumpPage(
      tester,
      failure: storageFailure(outOfSpace: true),
      retry: neverRetried,
    );

    expect(find.text(l10n.deviceOutOfStorageTitle), findsOneWidget);
    expect(
      find.text(l10n.deviceOutOfStorageBody(l10n.tryAgain)),
      findsOneWidget,
    );
    expect(find.text(l10n.tryAgain), findsOneWidget);
  });

  testWidgets('names any other storage failure without blaming space', (
    tester,
  ) async {
    final l10n = await pumpPage(
      tester,
      failure: storageFailure(outOfSpace: false),
      retry: neverRetried,
    );

    expect(find.text(l10n.deviceStorageFailedTitle), findsOneWidget);
    expect(
      find.text(l10n.deviceStorageFailedBody(l10n.tryAgain)),
      findsOneWidget,
    );
    expect(find.text(l10n.deviceOutOfStorageTitle), findsNothing);
  });

  testWidgets('Try again shows progress until the app takes over', (
    tester,
  ) async {
    final started = Completer<void>();
    var tries = 0;
    final l10n = await pumpPage(
      tester,
      failure: storageFailure(outOfSpace: true),
      retry: (_) {
        tries++;
        return started.future;
      },
    );

    await tester.tap(find.text(l10n.tryAgain));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(
      find.bySemanticsLabel(l10n.loadingPleaseWait),
      findsOneWidget,
      reason: 'a screen reader says the button is busy',
    );
    await tester.tap(find.byType(FilledButton));
    expect(tries, 1, reason: 'a try already running is not started again');

    started.complete();
    await tester.pump();
    expect(
      find.byType(CircularProgressIndicator),
      findsOneWidget,
      reason: 'the accounts started; nothing may start them a second time',
    );
  });

  testWidgets('a try that fails shows what failed this time', (tester) async {
    final first = storageFailure(outOfSpace: true);
    final second = storageFailure(outOfSpace: false);
    final retried = <DeviceStorageException>[];
    final l10n = await pumpPage(
      tester,
      failure: first,
      retry: (failure) async {
        retried.add(failure);
        throw second;
      },
    );

    await tester.tap(find.text(l10n.tryAgain));
    await tester.pump();
    expect(find.text(l10n.deviceStorageFailedTitle), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(find.text(l10n.tryAgain));
    await tester.pump();
    expect(retried, [
      first,
      second,
    ], reason: 'each try needs the accounts the last one marked for restore');
  });

  testWidgets('coming back to the app tries again', (tester) async {
    await setLifecycle(AppLifecycleState.resumed);
    var tries = 0;
    await pumpPage(
      tester,
      failure: storageFailure(outOfSpace: true),
      retry: (_) async {
        tries++;
        throw storageFailure(outOfSpace: true);
      },
    );

    await setLifecycle(AppLifecycleState.paused);
    await tester.pump();
    expect(tries, 0);

    await setLifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(tries, 1);
  });

  testWidgets('the app becoming active as the page shows is not a try', (
    tester,
  ) async {
    await setLifecycle(AppLifecycleState.inactive);
    var tries = 0;
    await pumpPage(
      tester,
      failure: storageFailure(outOfSpace: true),
      retry: (_) async => tries++,
    );

    await setLifecycle(AppLifecycleState.resumed);
    await tester.pump();
    expect(tries, 0);
  });

  testWidgets('stands in for the app, in the learner\'s language', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await AppSettings.init(loadWebConfigFile: false);

    await tester.pumpWidget(
      DeviceStorageFailureApp(
        failure: storageFailure(outOfSpace: true),
        retry: neverRetried,
      ),
    );
    await tester.pumpAndSettle();

    final l10n = L10n.of(tester.element(find.byType(DeviceStorageFailurePage)));
    expect(find.text(l10n.deviceOutOfStorageTitle), findsOneWidget);
  });
}
