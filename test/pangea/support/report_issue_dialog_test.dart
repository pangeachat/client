import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/features/support/report/report_issue_dialog.dart';
import 'package:fluffychat/l10n/l10n.dart';

void main() {
  final picture = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwAD'
    'hgGAWjR9awAAAABJRU5ErkJggg==',
  );

  late List<(String, Uint8List?)> sent;
  late bool succeeds;

  setUp(() {
    sent = [];
    succeeds = true;
  });

  Future<void> open(
    WidgetTester tester, {
    Uint8List? picture,
    bool pictureFailed = false,
    Size size = const Size(800, 600),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (dialogContext) => ReportIssueDialog(
                picture: picture,
                pictureFailed: pictureFailed,
                onSend: (words, picture) async {
                  sent.add((words, picture));
                  if (succeeds) Navigator.of(dialogContext).pop();
                  return succeeds;
                },
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    // The strings load after the first frame.
    await tester.pumpAndSettle();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  final send = find.text('Send to support');

  testWidgets('sends the words with the picture', (tester) async {
    await open(tester, picture: picture);
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(send);
    expect(sent, isEmpty, reason: 'there are no words yet');

    await tester.enterText(find.byType(TextField), '  The button is stuck ');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sent, [('The button is stuck', picture)]);
    expect(find.byType(ReportIssueDialog), findsNothing);
  });

  testWidgets('a removed picture is not sent', (tester) async {
    await open(tester, picture: picture);
    await tester.tap(find.text('Remove picture'));
    await tester.pump();
    expect(find.byType(Image), findsNothing);
    await tester.enterText(find.byType(TextField), 'Words');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sent, [('Words', null)]);
  });

  testWidgets('closing sends nothing', (tester) async {
    await open(tester, picture: picture);
    await tester.enterText(find.byType(TextField), 'Words');
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(ReportIssueDialog), findsNothing);
    expect(sent, isEmpty);
  });

  testWidgets('a failed send keeps the words', (tester) async {
    succeeds = false;
    await open(tester);
    await tester.enterText(find.byType(TextField), 'Words');
    await tester.pump();
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(find.text('Words'), findsOneWidget);
    await tester.tap(send);
    await tester.pumpAndSettle();
    expect(sent, hasLength(2));
  });

  testWidgets('says so when the picture could not be taken', (tester) async {
    await open(tester, pictureFailed: true);
    expect(find.textContaining('could not take a picture'), findsOneWidget);
  });

  testWidgets('fits the shortest phone, with the send button in view', (
    tester,
  ) async {
    await open(tester, picture: picture, size: const Size(375, 548));
    expect(tester.takeException(), isNull);
    expect(tester.getRect(send).bottom, lessThan(548));
  });

  testWidgets('on an ordinary phone the field shows without scrolling', (
    tester,
  ) async {
    await open(tester, picture: picture, size: const Size(375, 667));
    expect(
      tester.getRect(find.byType(TextField)).bottom,
      lessThan(tester.getRect(send).top),
    );
  });
}
