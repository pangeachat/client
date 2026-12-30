import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/courses/add_course_options.dart';

const _assetsInOrder = [
  AddCourseIcon.startAsset,
  AddCourseIcon.codeAsset,
  AddCourseIcon.browseAsset,
];

Widget _app(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      localizationsDelegates: L10n.localizationsDelegates,
      supportedLocales: L10n.supportedLocales,
      home: Scaffold(body: Center(child: child)),
    );

List<String> _renderedAssets(WidgetTester tester) => tester
    .widgetList<AddCourseIcon>(find.byType(AddCourseIcon))
    .map((icon) => icon.asset)
    .toList();

void main() {
  // #9125: both presentations draw the Figma map icons, in the same order as
  // the actions, from assets that are bundled.
  test('every add-course icon asset is bundled', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final asset in _assetsInOrder) {
      final svg = await rootBundle.loadString(asset);
      expect(svg, contains('<svg'), reason: asset);
    }
  });

  testWidgets('empty-state buttons show the map icons at 20px', (tester) async {
    await tester.pumpWidget(
      _app(const SizedBox(width: 360.0, child: AddCourseOptions())),
    );
    await tester.pumpAndSettle();

    expect(_renderedAssets(tester), _assetsInOrder);
    for (final svg in tester.widgetList<SvgPicture>(find.byType(SvgPicture))) {
      expect(svg.width, 20.0);
      expect(svg.height, 20.0);
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets('header icons match IconButton size and colour ($brightness)', (
      tester,
    ) async {
      await tester.pumpWidget(
        _app(const AddCourseHeaderActions(), brightness: brightness),
      );
      await tester.pumpAndSettle();

      expect(_renderedAssets(tester), _assetsInOrder);
      expect(find.byType(IconButton), findsNWidgets(3));

      final iconTheme = IconTheme.of(
        tester.element(find.byType(AddCourseIcon).first),
      );
      for (final svg in tester.widgetList<SvgPicture>(
        find.byType(SvgPicture),
      )) {
        expect(svg.width, iconTheme.size);
        expect(
          svg.colorFilter,
          ColorFilter.mode(iconTheme.color!, BlendMode.srcIn),
        );
      }
    });
  }

  // The Join with code page draws the code icon large and in its own colour,
  // overriding the surrounding IconTheme.
  testWidgets('an explicit size and colour override the IconTheme', (
    tester,
  ) async {
    await tester.pumpWidget(
      _app(
        const IconTheme(
          data: IconThemeData(size: 24.0, color: Colors.red),
          child: AddCourseIcon(
            AddCourseIcon.codeAsset,
            size: 120.0,
            color: Colors.blue,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final svg = tester.widget<SvgPicture>(find.byType(SvgPicture));
    expect(svg.width, 120.0);
    expect(svg.height, 120.0);
    expect(
      svg.colorFilter,
      const ColorFilter.mode(Colors.blue, BlendMode.srcIn),
    );
  });
}
