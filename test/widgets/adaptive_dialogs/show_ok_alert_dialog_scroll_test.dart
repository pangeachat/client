import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/show_ok_cancel_alert_dialog.dart';

/// On a phone held sideways a two-paragraph message is taller than the dialog.
/// A notice shown once must be readable to its end by dragging its text.
///
/// It must not be selectable: on the web a browser text box lies over selectable
/// text and takes the drag. A widget test has no browser layer to show that, so
/// the last expectation holds it instead.
void main() {
  const message =
      'Ms. Rivera made it a Protected course. Its teachers decide what you '
      'can do outside the course, and only they can graduate you.\n\n'
      'Your account is also managed by French 1. Where their settings '
      'differ, the stricter one applies.';

  testWidgets(
    'dragging the text of a long message scrolls to its end',
    (tester) async {
      tester.view.physicalSize = const Size(667, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: debugDefaultTargetPlatformOverride),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: const Scaffold(body: SizedBox()),
        ),
      );
      await tester.pumpAndSettle();
      showOkAlertDialog(
        context: tester.element(find.byType(Scaffold)),
        title: 'Spanish 2 now manages your account',
        message: message,
        okLabel: 'Got it!',
        barrierDismissible: false,
        selectable: false,
      );
      await tester.pumpAndSettle();

      final text = find.text(message);
      final button = find.text('Got it!');
      expect(button.hitTestable(), findsOneWidget);

      // The middle of the dialog: the text is under it from the second drag on.
      for (var i = 0; i < 8; i++) {
        await tester.dragFrom(const Offset(333, 150), const Offset(0, -100));
        await tester.pumpAndSettle();
      }

      expect(
        tester.getSize(text).height,
        greaterThan(0),
        reason: 'the message has room',
      );
      expect(
        tester.getRect(text).bottom,
        lessThanOrEqualTo(tester.getRect(button).top),
        reason: 'the last line is above the button',
      );
      expect(button.hitTestable(), findsOneWidget);
      expect(find.byType(EditableText), findsNothing);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );
}
