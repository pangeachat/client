import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:cross_file/cross_file.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/features/moderation/moderation_refusal.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/send_file_dialog.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'get_test_client.dart';

/// An attachment that can't be sent says so (#9943). The dialog closes before
/// the upload starts, so a failure always arrives after it is gone, and the
/// learner may have left the chat by then too.
void main() {
  late L10n l10n;
  late Client client;
  late _UnsentFileRoom room;
  late ValueNotifier<bool> inChat;

  final permissionDenied = MatrixException.fromJson({
    'errcode': 'M_FORBIDDEN',
    'error': 'You are not allowed to send messages here',
  });

  setUpAll(() async {
    l10n = await lookupL10n(const Locale('en'));
  });

  setUp(() async {
    client = await getTestClient();
    room = _UnsentFileRoom(id: '!1234:fakeServer.notExisting', client: client);
    inChat = ValueNotifier(true);
  });

  tearDown(() async {
    inChat.dispose();
    await client.dispose();
  });

  /// Sends an attachment from a chat, then fails the send with [error], or
  /// with none, the way the SDK gives up. [whileSending] runs in between, with
  /// the dialog already closed. Returns the error that reached the app's
  /// uncaught-error handler, which is the one Sentry gets.
  Future<Object?> sendAndFail(
    WidgetTester tester,
    Object? error, {
    Future<void> Function()? whileSending,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: inChat,
            builder: (context, inChat, _) => !inChat
                ? const SizedBox()
                : Builder(
                    builder: (chatContext) => TextButton(
                      onPressed: () => showDialog(
                        context: chatContext,
                        builder: (_) => SendFileDialog(
                          room: room,
                          files: [
                            XFile.fromData(
                              utf8.encode('notes'),
                              mimeType: 'application/pdf',
                            ),
                          ],
                          outerContext: chatContext,
                          threadLastEventId: null,
                          threadRootEventId: null,
                        ),
                      ),
                      child: const Text('attach'),
                    ),
                  ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('attach'));
    await tester.pumpAndSettle();

    Object? uncaught;
    await tester.runAsync(() async {
      await runZonedGuarded(
        () => tester.tap(find.byType(AdaptiveDialogAction).last),
        (e, _) => uncaught = e,
      );
      await room.sendStarted.future;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(SendFileDialog), findsNothing);

      await whileSending?.call();

      room.failure.complete(error);
      await pumpEventQueue();
    });
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    return uncaught;
  }

  testWidgets('a moderation refusal gives its reason', (tester) async {
    final refusal = MatrixException.fromJson({
      'errcode': 'M_FORBIDDEN',
      'error': 'The server sentence',
      ModerationRefusal.ruleField: ModerationRefusal.contactDetails,
    });

    final uncaught = await sendAndFail(tester, refusal);

    expect(find.text(l10n.moderationRefusedContactDetails), findsOneWidget);
    expect(uncaught, same(refusal));
  });

  testWidgets('the error shows after the learner has left the chat', (
    tester,
  ) async {
    final uncaught = await sendAndFail(
      tester,
      permissionDenied,
      whileSending: () async {
        inChat.value = false;
        await tester.pump();
      },
    );

    expect(find.text(l10n.noPermission), findsOneWidget);
    expect(uncaught, same(permissionDenied));
  });

  testWidgets('a send the SDK gives up on without an error still shows one', (
    tester,
  ) async {
    final uncaught = await sendAndFail(tester, null);

    expect(find.text(l10n.oopsSomethingWentWrong), findsOneWidget);
    expect(uncaught, isA<Exception>());
  });

  testWidgets('signing out during the upload keeps the real error', (
    tester,
  ) async {
    final uncaught = await sendAndFail(
      tester,
      permissionDenied,
      whileSending: () => tester.pumpWidget(const SizedBox()),
    );

    expect(uncaught, same(permissionDenied));
  });
}

/// A room where a file send runs until the test completes [failure].
class _UnsentFileRoom extends Room {
  _UnsentFileRoom({required super.id, required super.client});

  final sendStarted = Completer<void>();
  final failure = Completer<Object?>();

  @override
  Future<String?> sendFileEvent(
    MatrixFile file, {
    String? txid,
    Event? inReplyTo,
    String? editEventId,
    int? shrinkImageMaxDimension,
    MatrixImageFile? thumbnail,
    Map<String, dynamic>? extraContent,
    String? threadRootEventId,
    String? threadLastEventId,
    bool displayPendingEvent = true,
  }) async {
    sendStarted.complete();
    final error = await failure.future;
    if (error != null) throw error;
    return null;
  }
}
