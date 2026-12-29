import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/popup_menu_keyboard_focus.dart';

/// #10333 — a popup menu opened by keyboard has to put focus on an item, and
/// the arrow keys have to move between its items.
///
/// What these tests cannot show is the browser's half: that browser focus
/// lands on the focused item's element and stays there, so the engine sends
/// no later "unfocused" report. Only a browser run shows that.
void main() {
  const marker = PopupMenuKeyboardFocus();

  List<PopupMenuEntry<int>> items({
    required bool withMarker,
    bool firstEnabled = true,
  }) => [
    if (withMarker) marker,
    PopupMenuItem(value: 1, enabled: firstEnabled, child: const Text('One')),
    const PopupMenuItem(value: 2, child: Text('Two')),
    const PopupMenuItem(value: 3, child: Text('Three')),
  ];

  /// The chat header's arrangement: the button sits in a panel's own
  /// navigator and its menu opens on the root one.
  Future<void> pumpButton(
    WidgetTester tester, {
    required bool withMarker,
    bool firstEnabled = true,
    ValueChanged<int>? onSelected,
    bool webShortcuts = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        // On web the framework's default shortcuts give the arrow keys to
        // scrolling, so nothing above the menu moves focus with them.
        shortcuts: webShortcuts
            ? {
                for (final entry in WidgetsApp.defaultShortcuts.entries)
                  if (entry.value is! DirectionalFocusIntent)
                    entry.key: entry.value,
              }
            : null,
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: AppBar(
                actions: [
                  PopupMenuButton<int>(
                    useRootNavigator: true,
                    tooltip: 'Show menu',
                    onSelected: onSelected,
                    itemBuilder: (_) => items(
                      withMarker: withMarker,
                      firstEnabled: firstEnabled,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> openByKeyboard(WidgetTester tester) async {
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(buttonHasFocus(tester), isTrue, reason: 'Tab reached the button');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('One'), findsOneWidget, reason: 'the menu opened');
  }

  testWidgets('focus lands on the first item as the menu opens', (
    tester,
  ) async {
    await pumpButton(tester, withMarker: true);
    await openByKeyboard(tester);

    expect(focusedItem(tester), 'One');
  });

  testWidgets('without it the framework focuses no item', (tester) async {
    // The control: this is the state the browser cannot follow.
    await pumpButton(tester, withMarker: false);
    await openByKeyboard(tester);

    expect(focusedItem(tester), isNull);
  });

  testWidgets('arrows move between items and Enter chooses the focused one', (
    tester,
  ) async {
    int? chosen;
    await pumpButton(
      tester,
      withMarker: true,
      webShortcuts: true,
      onSelected: (v) => chosen = v,
    );
    await openByKeyboard(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedItem(tester), 'Two');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedItem(tester), 'One');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(chosen, 2);
  });

  testWidgets('the arrows wrap at the ends of the menu', (tester) async {
    await pumpButton(tester, withMarker: true, webShortcuts: true);
    await openByKeyboard(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(focusedItem(tester), 'Three');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedItem(tester), 'One');
  });

  testWidgets('without it the arrows do nothing under web shortcuts', (
    tester,
  ) async {
    // The control for the two tests above.
    await pumpButton(tester, withMarker: false, webShortcuts: true);
    await openByKeyboard(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(focusedItem(tester), isNull);
  });

  testWidgets('Escape closes the menu and focus returns to the button', (
    tester,
  ) async {
    await pumpButton(tester, withMarker: true);
    await openByKeyboard(tester);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    expect(find.text('One'), findsNothing);
    expect(buttonHasFocus(tester), isTrue);
  });

  testWidgets('a disabled first item is passed over', (tester) async {
    await pumpButton(tester, withMarker: true, firstEnabled: false);
    await openByKeyboard(tester);

    expect(focusedItem(tester), 'Two');
  });

  testWidgets('it takes no room in the menu', (tester) async {
    await pumpButton(tester, withMarker: false);
    await openByKeyboard(tester);
    final without = tester.getSize(find.byType(SingleChildScrollView));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await pumpButton(tester, withMarker: true);
    await tester.tap(find.byTooltip('Show menu'));
    await tester.pumpAndSettle();

    expect(tester.getSize(find.byType(SingleChildScrollView)), without);
  });

  testWidgets('a menu opened with showMenu focuses its first item too', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showMenu<int>(
                context: context,
                position: RelativeRect.fill,
                items: items(withMarker: true),
              ),
              child: const Text('Row'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Row'));
    await tester.pumpAndSettle();

    expect(focusedItem(tester), 'One');
  });

  test('every popup menu in lib carries it', () {
    // A menu without it opens deaf to the keyboard on web, and nothing else
    // fails: it has to be caught here. Counted per file, so a second menu
    // added beside a covered one is caught too.
    final opensMenu = RegExp(r'\b(PopupMenuButton|showMenu)\s*[<(]');
    // The chat menus take theirs from the shared item list.
    final carriesIt = RegExp(
      r'PopupMenuKeyboardFocus[.(]|chatContextMenuItems\(',
    );
    final missing = <String>[];
    for (final file in Directory('lib').listSync(recursive: true)) {
      if (file is! File || !file.path.endsWith('.dart')) continue;
      final code = file
          .readAsStringSync()
          .split('\n')
          .where((line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      final menus = opensMenu.allMatches(code).length;
      if (menus > carriesIt.allMatches(code).length) missing.add(file.path);
    }
    expect(missing, isEmpty);
  });

  testWidgets('an empty menu stays empty, so its button opens nothing', (
    tester,
  ) async {
    expect(PopupMenuKeyboardFocus.forItems<int>([]), isEmpty);
    expect(
      PopupMenuKeyboardFocus.forItems<int>(items(withMarker: false)).first,
      isA<PopupMenuKeyboardFocus>(),
    );
  });

  testWidgets('Enter held on the button does not choose the first item', (
    tester,
  ) async {
    int? chosen;
    await pumpButton(tester, withMarker: true, onSelected: (v) => chosen = v);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(focusedItem(tester), 'One');

    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(chosen, isNull);
    expect(find.text('One'), findsOneWidget, reason: 'the menu is still open');
  });

  testWidgets('focus reaches an item after the browser unfocus of the open', (
    tester,
  ) async {
    // What the browser run showed: as the menu opens, the button that had
    // browser focus is blocked, the engine reports the view unfocused, and
    // the framework parks focus on the root scope. That report lands before
    // this entry's own post-frame callback, replayed here by registering it
    // first, from the item builder.
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          appBar: AppBar(
            actions: [
              PopupMenuButton<int>(
                tooltip: 'Show menu',
                itemBuilder: (_) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    tester.binding.platformDispatcher.onViewFocusChange!(
                      ViewFocusEvent(
                        viewId: tester.view.viewId,
                        state: ViewFocusState.unfocused,
                        direction: ViewFocusDirection.undefined,
                      ),
                    );
                  });
                  return items(withMarker: true);
                },
              ),
            ],
          ),
        ),
      ),
    );
    await openByKeyboard(tester);

    expect(focusedItem(tester), 'One');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('One'), findsNothing);
  });

  testWidgets('without it a browser unfocus leaves the menu deaf to Escape', (
    tester,
  ) async {
    // The control for the test above, and the reported bug: with no item
    // focused the browser has nothing in the menu to focus, reports the view
    // unfocused, and Escape is lost.
    await pumpButton(tester, withMarker: false);
    await openByKeyboard(tester);
    tester.binding.platformDispatcher.onViewFocusChange!(
      ViewFocusEvent(
        viewId: tester.view.viewId,
        state: ViewFocusState.unfocused,
        direction: ViewFocusDirection.undefined,
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('One'), findsOneWidget, reason: 'the reported bug');
  });
}

bool buttonHasFocus(WidgetTester tester) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return false;
  return find
      .descendant(
        of: find.byType(PopupMenuButton<int>),
        matching: find.byElementPredicate((e) => e == focus),
      )
      .evaluate()
      .isNotEmpty;
}

/// The label of the menu item holding the primary focus, or null when no
/// item holds it.
String? focusedItem(WidgetTester tester) {
  final focus = FocusManager.instance.primaryFocus?.context;
  if (focus == null) return null;
  for (final item in find.byType(PopupMenuItem<int>).evaluate()) {
    var holdsFocus = false;
    item.visitChildElements((child) {
      void visit(Element e) {
        if (e == focus) holdsFocus = true;
        if (!holdsFocus) e.visitChildElements(visit);
      }

      visit(child);
    });
    if (holdsFocus) {
      return tester
          .widget<Text>(
            find.descendant(
              of: find.byElementPredicate((e) => e == item),
              matching: find.byType(Text),
            ),
          )
          .data;
    }
  }
  return null;
}
