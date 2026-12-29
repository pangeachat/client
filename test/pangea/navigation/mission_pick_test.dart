import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/navigation/mission_pick.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';

/// Picking a Can-Do from the stars shows at once and reaches the URL a frame
/// later, so the stars don't wait on the whole workspace re-routing. The URL
/// stays the one record of the pick.
void main() {
  late GoRouter router;
  late BuildContext page;

  setUp(MissionPick.reset);

  Future<void> pump(WidgetTester tester, {String at = '/'}) async {
    router = GoRouter(
      initialLocation: at,
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) {
            page = context;
            return ListenableBuilder(
              listenable: MissionPick.listenable,
              builder: (context, _) => Text(
                'shown: ${MissionPick.shown(state.uri)}',
                textDirection: TextDirection.ltr,
              ),
            );
          },
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  }

  String? inUrl() =>
      selectedMissionIdFor(router.routerDelegate.currentConfiguration.uri);

  testWidgets('a pick shows in the next frame, before the URL has it', (
    tester,
  ) async {
    await pump(tester, at: '/?mission=lo-1');
    expect(find.text('shown: lo-1'), findsOneWidget);

    MissionPick.pick(page, 'lo-2');
    await tester.pump();
    expect(find.text('shown: lo-2'), findsOneWidget);
    expect(inUrl(), 'lo-1', reason: 'the URL is written after the frame');

    await tester.pumpAndSettle();
    expect(inUrl(), 'lo-2');
    expect(find.text('shown: lo-2'), findsOneWidget);
  });

  testWidgets('of two quick picks only the last reaches the URL', (
    tester,
  ) async {
    await pump(tester);
    MissionPick.pick(page, 'lo-2');
    MissionPick.pick(page, 'lo-3');
    await tester.pump();
    expect(find.text('shown: lo-3'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(inUrl(), 'lo-3');
  });

  testWidgets('a URL that moves elsewhere wins over a pick on its way', (
    tester,
  ) async {
    await pump(tester, at: '/?mission=lo-1');
    MissionPick.pick(page, 'lo-2');
    router.go('/?mission=lo-9');
    await tester.pumpAndSettle();
    expect(inUrl(), 'lo-9');
    expect(find.text('shown: lo-9'), findsOneWidget);
  });

  testWidgets('a pick made on one course is dropped when the URL moves to '
      'another, though neither names a Can-Do', (tester) async {
    await pump(tester, at: '/?course=one');
    MissionPick.pick(page, 'lo-2');
    router.go('/?course=two');
    await tester.pumpAndSettle();
    expect(inUrl(), isNull);
    expect(find.text('shown: null'), findsOneWidget);
    expect(
      router.routerDelegate.currentConfiguration.uri.queryParameters['course'],
      'two',
    );
  });
}
