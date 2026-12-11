import 'package:flutter/material.dart';

import 'package:dropdown_button2/dropdown_button2.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/pangea/common/widgets/dropdown_search_bar.dart';

/// #8973 — the dropdown's search field takes focus once the menu has finished
/// opening, after dropdown_button2's own delayed focus request on its button,
/// so nothing takes focus away from the field after the web engine has
/// focused its input.
void main() {
  Future<TextEditingController> pumpDropdown(
    WidgetTester tester, {
    String? value,
  }) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: DropdownButton2<String>(
              value: value,
              items: const [
                'France',
                'Spain',
              ].map((v) => DropdownMenuItem(value: v, child: Text(v))).toList(),
              onChanged: (_) {},
              dropdownSearchData: DropdownSearchData(
                searchController: controller,
                searchInnerWidgetHeight: 50,
                searchInnerWidget: DropdownSearchBar(
                  labelText: 'Search',
                  controller: controller,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return controller;
  }

  bool searchFieldFocused(WidgetTester tester) => tester
      .widget<EditableText>(find.byType(EditableText))
      .focusNode
      .hasPrimaryFocus;

  for (final value in [null, 'Spain']) {
    testWidgets('focuses the search field only after the menu opens '
        '(value: $value)', (tester) async {
      final controller = await pumpDropdown(tester, value: value);

      await tester.tap(find.byType(DropdownButton2<String>));
      await tester.pump();
      // The button's delayed focus request (20 ms) has run, and the menu is
      // still opening: the field has not taken focus yet.
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.byType(EditableText), findsOneWidget);
      expect(searchFieldFocused(tester), isFalse);

      await tester.pumpAndSettle();
      expect(searchFieldFocused(tester), isTrue);

      // Typed text reaches the field without clicking it first.
      tester.testTextInput.enterText('Fra');
      await tester.pump();
      expect(controller.text, 'Fra');
    });
  }

  testWidgets('focuses at once when its route has already opened', (
    tester,
  ) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DropdownSearchBar(labelText: 'Search', controller: controller),
        ),
      ),
    );
    await tester.pump();
    expect(searchFieldFocused(tester), isTrue);
  });
}
