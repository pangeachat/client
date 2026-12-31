import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fluffychat/widgets/open_in_app_bar_inset/open_in_app_bar_inset.dart';

/// Counts how often its state is created, to show the app under the inset is
/// kept when the bar closes.
class _App extends StatefulWidget {
  static int created = 0;

  const _App();

  @override
  State<_App> createState() => _AppState();
}

class _AppState extends State<_App> {
  @override
  void initState() {
    super.initState();
    _App.created++;
  }

  @override
  Widget build(BuildContext context) => const SafeArea(
    child: Align(alignment: Alignment.topLeft, child: Text('top')),
  );
}

void main() {
  const systemInsets = EdgeInsets.only(top: 10, bottom: 20);

  Future<void> pump(WidgetTester tester, ValueNotifier<double> barHeight) =>
      tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: MediaQuery(
            data: const MediaQueryData(
              size: Size(390, 664),
              padding: systemInsets,
              viewPadding: systemInsets,
            ),
            child: OpenInAppBarInset(barHeight: barHeight, child: const _App()),
          ),
        ),
      );

  MediaQueryData mediaUnderInset(WidgetTester tester) =>
      MediaQuery.of(tester.element(find.byType(_App)));

  setUp(() => _App.created = 0);

  testWidgets('the bar adds its height to the top safe area only', (
    tester,
  ) async {
    final barHeight = ValueNotifier<double>(50);
    await pump(tester, barHeight);

    final media = mediaUnderInset(tester);
    expect(media.padding, const EdgeInsets.only(top: 60, bottom: 20));
    expect(media.viewPadding, const EdgeInsets.only(top: 60, bottom: 20));
    expect(media.viewInsets, EdgeInsets.zero);
    expect(media.size, const Size(390, 664));
    expect(tester.getTopLeft(find.text('top')).dy, 60);
  });

  testWidgets('closing the bar gives the height back and keeps the app', (
    tester,
  ) async {
    final barHeight = ValueNotifier<double>(50);
    await pump(tester, barHeight);

    barHeight.value = 0;
    await tester.pump();

    expect(mediaUnderInset(tester).padding, systemInsets);
    expect(mediaUnderInset(tester).viewPadding, systemInsets);
    expect(tester.getTopLeft(find.text('top')).dy, 10);
    expect(_App.created, 1);
  });

  testWidgets('a bar whose text wraps moves the app further down', (
    tester,
  ) async {
    final barHeight = ValueNotifier<double>(50);
    await pump(tester, barHeight);

    barHeight.value = 72;
    await tester.pump();

    expect(tester.getTopLeft(find.text('top')).dy, 82);
  });

  testWidgets('with no bar the app keeps the system insets', (tester) async {
    await pump(tester, ValueNotifier<double>(0));

    expect(mediaUnderInset(tester).padding, systemInsets);
    expect(tester.getTopLeft(find.text('top')).dy, 10);
  });
}
