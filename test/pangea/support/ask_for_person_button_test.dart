import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/ask_for_person_button.dart';
import 'package:fluffychat/widgets/future_loading_dialog.dart';

class _Database extends Fake implements DatabaseApi {
  @override
  Future<Event?> getEventById(String eventId, Room room) async => null;
}

class _Client extends Fake implements Client {
  @override
  String generateUniqueTransactionId() => 'txid';

  @override
  DatabaseApi get database => _Database();
}

class _SlowRoom extends Fake implements Room {
  final Completer<String?> server = Completer();
  int sends = 0;

  @override
  Client get client => _Client();

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #sendEvent) {
      sends++;
      return server.future;
    }
    return super.noSuchMethod(invocation);
  }
}

/// Asking for a person when the message takes long to go.
void main() {
  late _SlowRoom room;

  Future<void> askAndLeave(WidgetTester tester) async {
    room = _SlowRoom();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(body: AskForPersonButton(room: room)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ask for a person'));
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(LoadingDialog<void>), findsOneWidget);
    expect(find.text('Close'), findsNothing);
    await tester.pump(const Duration(seconds: 10));
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(LoadingDialog<void>), findsNothing);
  }

  testWidgets('once left, it cannot be asked twice, and a failure is told', (
    tester,
  ) async {
    await askAndLeave(tester);
    await tester.tap(find.text('Ask for a person'));
    await tester.pump();
    expect(room.sends, 1);

    room.server.completeError(Exception('offline'));
    await tester.pumpAndSettle();
    expect(
      find.text('Your message to the support team was not sent'),
      findsOneWidget,
    );
    await tester.tap(find.text('Ask for a person'));
    await tester.pump();
    expect(room.sends, 2);
    await tester.pumpAndSettle(const Duration(seconds: 1));
  });

  testWidgets('once left, one that arrives needs no message', (tester) async {
    await askAndLeave(tester);
    room.server.complete(r'$sent');
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
