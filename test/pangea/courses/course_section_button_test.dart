import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/widgets/bold_tonal_button.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_button.dart';
import 'package:fluffychat/routes/chat/chat_details/course_overview/course_section_header.dart';

/// Coverage for #8744: every course-page section's full-page link sits in
/// its header, opposite the title, and every one of them is the same bare
/// expand icon: the header beside it names the section. A screen reader has
/// no such adjacency, so the section has to reach the accessible name
/// instead, or four buttons speak alike.
void main() {
  const width = 360.0;

  /// The button where it actually lives — its section's header — since the
  /// header is what sizes and places it.
  Future<void> pump(
    WidgetTester tester,
    CourseSectionButton button, {
    String title = 'Chats',
    IconData? icon,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: SizedBox(
            width: width,
            // The sections stretch their children, so the header is what has
            // to keep the button hugging its own content.
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CourseSectionHeader(
                  title: title,
                  icon: icon,
                  actions: [button],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // L10n's delegate resolves from a deferred library, so the tree isn't
    // built until localizations finish loading.
    await tester.pumpAndSettle();
  }

  testWidgets('is a bare expand icon, and says which section it opens to a '
      'screen reader', (tester) async {
    final semantics = tester.ensureSemantics();
    await pump(
      tester,
      const CourseSectionButton(section: 'Chats', onPressed: _noop),
      title: 'Chats',
    );

    // No label of its own: the header beside it names the section.
    expect(find.text('See all'), findsNothing);
    expect(find.byIcon(Symbols.open_in_full), findsOneWidget);
    // The accessible name and the tooltip carry the section, or every
    // section's button would speak alike.
    expect(find.byTooltip('See all Chats'), findsOneWidget);
    final node = tester.getSemantics(find.byType(CourseSectionButton));
    expect(node.getSemanticsData().tooltip, 'See all Chats');
    expect(node.getSemanticsData().flagsCollection.isButton, isTrue);
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    semantics.dispose();
  });

  testWidgets('is a quiet icon button with no pill behind it, at the header '
      'glyph size', (tester) async {
    await pump(
      tester,
      const CourseSectionButton(section: 'Chats', onPressed: _noop),
    );

    expect(find.byType(BoldTonalButton), findsNothing);
    expect(find.byType(TextButton), findsNothing);
    expect(find.byType(IconButton), findsOneWidget);
    expect(
      tester.getSize(find.byIcon(Symbols.open_in_full)),
      const Size.square(CourseSectionHeader.iconSize),
    );
    // Still a full-size target for a finger.
    final target = tester.getSize(find.byType(IconButton));
    expect(target.width, greaterThanOrEqualTo(40.0));
    expect(target.height, greaterThanOrEqualTo(40.0));
  });

  testWidgets('sits at the end of its header, opposite the title', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    var taps = 0;
    await pump(
      tester,
      CourseSectionButton(section: 'Chats', onPressed: () => taps++),
    );

    // Same row as the title, not stacked under the section's content, and
    // flush with the section's trailing edge.
    final title = tester.getRect(find.text('Chats'));
    final button = tester.getRect(find.byType(IconButton));
    expect(button.left, greaterThan(title.right));
    expect(button.right, moreOrLessEquals(width, epsilon: 1.0));
    expect(button.center.dy, moreOrLessEquals(title.center.dy, epsilon: 2.0));

    await tester.tap(find.byType(IconButton));
    await tester.pumpAndSettle();
    expect(taps, 1);
  });

  testWidgets('the section glyph leads the header, before the title', (
    tester,
  ) async {
    await pump(
      tester,
      const CourseSectionButton(section: 'Chats', onPressed: _noop),
      icon: Icons.forum_outlined,
    );

    // The glyph stands for the section, so it rides the header rather than
    // any one control in it (#8744).
    expect(
      tester.getTopLeft(find.byIcon(Icons.forum_outlined)).dx,
      lessThan(tester.getTopLeft(find.text('Chats')).dx),
    );
  });

  testWidgets('a long localized header does not overflow its section', (
    tester,
  ) async {
    await pump(
      tester,
      const CourseSectionButton(
        section: 'Vorgeschlagene Aktivitaten',
        onPressed: _noop,
      ),
      title: 'Vorgeschlagene Aktivitaten',
      icon: Icons.assignment_outlined,
    );

    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byType(CourseSectionHeader)).width,
      lessThanOrEqualTo(width),
    );
  });
}

void _noop() {}
