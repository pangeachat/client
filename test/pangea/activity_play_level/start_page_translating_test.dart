// ignore_for_file: depend_on_referenced_packages

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/activity_sessions/activity_plan_repo.dart';
import 'package:fluffychat/features/navigation/panel_focus.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/token_params/activity_token.dart';
import 'package:fluffychat/pangea/common/widgets/translating_label.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../fake_pangea_controller.dart';
import 'start_page_harness.dart';

/// Never answers an image. The real cache starts a ten-second cleanup timer
/// once its index is read, on the real clock, so it can start as a test ends.
class _NoImages extends Fake implements BaseCacheManager {
  @override
  Stream<FileResponse> getFileStream(
    String url, {
    String? key,
    Map<String, String>? headers,
    bool? withProgress,
  }) => StreamController<FileResponse>().stream;
}

/// An opened activity whose translation is on its way shows its original text
/// with "Translating…" in place of a spinner, then the translation.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const original = 'Order at a cafe';
  const translated = 'Pedir en una cafetería';
  final harness = StartPageHarness();

  setUpAll(() {
    CachedNetworkImageProvider.defaultCacheManager = _NoImages();
    return harness.setUpAll();
  });
  setUp(() async {
    await harness.setUp();
    MatrixState.pangeaController = FakePangeaController(
      client: harness.client,
      accessToken: 'test-token',
    );
  });
  tearDown(() {
    PanelFocusController.instance.set(null);
    return harness.tearDown();
  });

  for (final wide in [false, true]) {
    testWidgets('the original with the sign, then the translation, '
        '${wide ? 'wide' : 'narrow'}', (tester) async {
      final activityId = 'untranslated-$wide';
      var pending = true;
      final reads = <Uri>[];
      final server = MockClient((request) async {
        if (request.url.path.contains('/activity/')) reads.add(request.url);
        return http.Response(
          jsonEncode({
            'plan': {
              'activity_id': activityId,
              'title': pending ? original : translated,
              'mode': 'Roleplay',
              'l2': 'es',
              'cefr_level': 'A1',
              'user_id': '@teacher:fakeServer.notExisting',
              'roles': [
                {'role_id': 'Waiter', 'name': 'Waiter'},
                {'role_id': 'Customer', 'name': 'Customer'},
              ],
            },
            'l1': 'en',
            'version_id': 'v1',
            'translation_pending': pending,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      await http.runWithClient(() async {
        await harness.openStartPage(tester, activityId, wide: wide);
        expect(find.text(original), findsOneWidget);
        expect(find.byType(TranslatingLabel), findsOneWidget);
        expect(tester.takeException(), isNull);
        expect(
          tester.getSemantics(find.text('Translating…')),
          isSemantics(label: 'Translating…', isLiveRegion: true),
        );
        expect(
          tester.getTopLeft(find.byType(TranslatingLabel)).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(find.text(original)).dy),
        );

        // Behind another panel, here a session of the same activity, it asks
        // nothing.
        PanelFocusController.instance.set(
          ActivityPanelToken(
            ActivityTokenParam(activityId: activityId, roomId: '!session'),
          ).encode(),
        );
        final unfocused = reads.length;
        await tester.pump(const Duration(seconds: 3));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        expect(reads.length, unfocused);
        PanelFocusController.instance.set(null);

        pending = false;
        final before = reads.length;
        await tester.pump(const Duration(seconds: 3));
        for (
          var i = 0;
          i < 20 && find.text(translated).evaluate().isEmpty;
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(reads.length, greaterThan(before));
        expect(find.text(translated), findsOneWidget);
        expect(find.text(original), findsNothing);
        expect(find.byType(TranslatingLabel), findsNothing);
      }, () => server);
      await harness.settle(tester);
      await tester.pumpWidget(const SizedBox());
      ActivityPlanRepo.instance.resetForTesting();
    });
  }
}
