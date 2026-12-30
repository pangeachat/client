import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/bold_tonal_button.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_shortcut.dart';

/// A section's shortcut (invite, create a chat) rides the header beside the
/// expand button as one quiet set: a plain icon at the header's glyph size,
/// named by its tooltip (#8815), with a visible label for a shortcut people
/// missed as an icon (#9492).
void main() {
  Future<void> pump(WidgetTester tester, CourseSectionShortcut shortcut) =>
      tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: Scaffold(body: Center(child: shortcut)),
        ),
      );

  testWidgets('is a plain icon button with no pill behind it, named by its '
      'tooltip, at the header glyph size', (tester) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await pump(
      tester,
      CourseSectionShortcut(
        icon: Icons.person_add_outlined,
        label: 'Invite',
        showLabel: false,
        onPressed: () => taps++,
      ),
    );

    expect(find.byTooltip('Invite'), findsOneWidget);
    expect(find.text('Invite'), findsNothing);
    expect(
      tester.getSize(find.byIcon(Icons.person_add_outlined)),
      const Size.square(CourseSectionHeader.iconSize),
    );
    expect(find.byType(BoldTonalButton), findsNothing);
    final node = tester.getSemantics(find.byType(IconButton));
    expect(node.getSemanticsData().tooltip, 'Invite');
    expect(node.getSemanticsData().flagsCollection.isButton, isTrue);

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(taps, 1);
    semantics.dispose();
  });

  testWidgets('with its label shown, reads its name beside the icon, once', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    var taps = 0;
    await pump(
      tester,
      CourseSectionShortcut(
        icon: Icons.add_comment_outlined,
        label: 'New course chat',
        showLabel: true,
        onPressed: () => taps++,
      ),
    );

    expect(find.byType(BoldTonalButton), findsNothing);
    expect(find.text('New course chat'), findsOneWidget);
    final icon = tester.getRect(find.byIcon(Icons.add_comment_outlined));
    expect(icon.size, const Size.square(CourseSectionHeader.iconSize));
    expect(
      icon.right,
      lessThanOrEqualTo(tester.getRect(find.text('New course chat')).left),
    );

    // The visible label is the name; no tooltip repeats it to a screen
    // reader. And the name is a button a screen reader can press.
    final node = tester.getSemantics(find.bySemanticsLabel('New course chat'));
    expect(node.tooltip, isEmpty);
    expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    tester.semantics.tap(find.semantics.byLabel('New course chat'));
    expect(taps, 1);
    semantics.dispose();
  });
}
