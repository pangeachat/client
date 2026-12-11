import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:fluffychat/features/activity_sessions/play_level.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/routes/chat/chat.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/start_igc_button.dart';
import 'package:fluffychat/routes/chat/pangea_chat_input_row.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'start_page_harness.dart';

/// The name a level goes by in test names; null is a session with no
/// `play_level` key at all (made before the choice existed).
String levelName(PlayLevel? level) => level?.name ?? 'no play_level';

/// Defines the writing-assistance tests of the real chat of a session, one
/// group per level in [levels]:
/// - the composer's ring (with [ring]): built in an Easy session or one with
///   no key, absent in Medium and Hard;
/// - the one request writing assistance makes (`POST /grammar_v2`), counted
///   at the network, when the learner types and pauses, or (with [send]) when
///   they press the send button. The message must be sent either way.
///
/// A process gets one request through each of the app's shared network repos
/// (writing assistance, tokens) per test file: a second one never completes
/// under flutter_test. So a file that sends a message defines one level, and a
/// typing file puts at most one assisted level first, as the positive
/// control, then the levels that must make no request.
void defineChatAssistanceTests({
  required bool send,
  required List<PlayLevel?> levels,
  bool ring = false,
}) {
  TestWidgetsFlutterBinding.ensureInitialized();

  final h = StartPageHarness();
  setUpAll(h.setUpAll);
  setUp(h.setUp);
  tearDown(h.tearDown);

  /// The bodies of the writing-assistance requests the app made.
  var igcRequests = <Map<String, dynamic>>[];

  Future<T> withNetwork<T>(Future<T> Function() body) => http.runWithClient(
    body,
    () => MockClient((request) async {
      if (request.url.path.endsWith('/grammar_v2')) {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        igcRequests.add(sent);
        // A clean check: nothing to correct.
        return http.Response(
          jsonEncode({
            'original_input': sent['full_text'],
            'full_text_correction': null,
            'matches': <Object>[],
            ModelKey.userL1: 'en',
            ModelKey.userL2: 'es',
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }
      return http.Response('{}', 400);
    }),
  );

  ChatController chatOf(WidgetTester tester) =>
      tester.state<ChatController>(find.byType(ChatPageWithRoom));

  /// Types [text] one keystroke at a time, as a keyboard does.
  void type(WidgetTester tester, String text) {
    final controller = chatOf(tester).choreographer.textController;
    for (final char in text.split('')) {
      controller.text += char;
    }
  }

  /// Runs real async work until [done], with frames in between. The fake
  /// clock moves slower than the real one, so a request's own 10 s time-out
  /// cannot fire before real work has had the time it needs.
  Future<void> until(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300 && !done(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 10));
    }
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    // The profile reads the chat started carry 30 s timeouts.
    await tester.pump(const Duration(seconds: 61));
  }

  for (final level in levels) {
    final name = levelName(level);
    final assisted = level == null || level.writingAssistanceOn;
    // A Hard session is played by call with typing off: a seated learner has
    // no composer at all, so nothing can be typed, sent or checked there.
    final playedByCall = level == PlayLevel.hard;

    group('a session at $name', () {
      setUp(() => igcRequests = []);

      if (ring) {
        testWidgets(
          'the composer ${assisted
              ? 'has'
              : playedByCall
              ? 'has no'
              : 'has a disabled'} ring',
          (tester) async {
            await withNetwork(() async {
              await h.mountSession(tester, level);

              expect(
                find.byType(PangeaChatInputRow),
                playedByCall ? findsNothing : findsOneWidget,
              );
              // Medium turns off what the chat tutorials teach, so its chat
              // hosts none of them.
              expect(
                MatrixState.tutorialOverlayController.hasLauncher(
                  TutorialEnum.writingAssistance,
                ),
                level != PlayLevel.medium,
              );
              // Medium shows the ring disabled; Hard has no composer.
              expect(
                find.byType(StartIGCButton),
                playedByCall ? findsNothing : findsOneWidget,
              );
              if (!assisted && !playedByCall) {
                expect(
                  find.ancestor(
                    of: find.byType(StartIGCButton),
                    matching: find.byType(AbsorbPointer),
                  ),
                  findsWidgets,
                );
              }
              await leave(tester);
            });
          },
        );
      }

      if (!send) {
        testWidgets('a typing pause ${assisted ? 'requests' : 'never requests'}'
            ' assistance', (tester) async {
          await withNetwork(() async {
            await h.mountSession(tester, level);
            final text = 'hola typing $name';

            type(tester, text);
            // Just short of the pause: nothing has been asked yet.
            await tester.pump(const Duration(seconds: 9));
            expect(igcRequests, isEmpty);
            await tester.pump(const Duration(seconds: 3));
            if (assisted) {
              await until(tester, () => igcRequests.isNotEmpty);
              expect(igcRequests, hasLength(1));
              expect(igcRequests.single['full_text'], text);
            } else {
              // The pause came and went; it asked for nothing.
              await tester.pump(const Duration(seconds: 15));
              expect(igcRequests, isEmpty);
            }
            await leave(tester);
          });
        });
      } else if (playedByCall) {
        testWidgets('there is no composer: typing and voice messages are '
            'off', (tester) async {
          await withNetwork(() async {
            await h.mountSession(tester, level);

            expect(find.byType(PangeaChatInputRow), findsNothing);
            expect(find.byIcon(Icons.send_outlined), findsNothing);
            expect(find.byIcon(Icons.mic_none_outlined), findsNothing);
            expect(igcRequests, isEmpty);
            await leave(tester);
          });
        });
      } else {
        testWidgets('the send button sends the message and '
            '${assisted ? 'checks it first' : 'asks for no check'}', (
          tester,
        ) async {
          await withNetwork(() async {
            await h.mountSession(tester, level);
            final text = 'hola sending $name';

            // Set all at once, so the typing pause does not start.
            chatOf(tester).choreographer.textController.text = text;
            await tester.pump();
            // A tap runs in the test binding's own zone, outside the one that
            // carries this test's network, so the button's action is called
            // from here. It is the button's own action: checked first.
            final sendButton = tester.widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.send_outlined),
            );
            expect(sendButton.onPressed, chatOf(tester).onInputBarSubmitted);
            sendButton.onPressed!();
            await until(tester, () => h.api.sentTexts.isNotEmpty);

            expect(h.api.sentTexts, [text]);
            if (assisted) {
              expect(igcRequests, hasLength(1));
              expect(igcRequests.single['full_text'], text);
            } else {
              expect(igcRequests, isEmpty);
            }
            await leave(tester);
          });
        });
      }
    });
  }
}
