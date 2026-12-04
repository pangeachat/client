import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:carousel_slider/carousel_slider.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/languages/language_flag_chip.dart';
import 'package:fluffychat/features/user/analytics_profile_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/default_power_level.dart';
import 'package:fluffychat/pangea/common/widgets/bold_tonal_button.dart';
import 'package:fluffychat/pangea/spaces/space_constants.dart';
import 'package:fluffychat/routes/chat/chat_details/participant_card.dart';
import 'package:fluffychat/routes/chat/chat_details/room_details_buttons.dart';
import 'package:fluffychat/routes/chat/chat_details/room_participants_widget.dart';
import 'package:fluffychat/routes/home/login_or_signup_view.dart';
import 'package:fluffychat/routes/world/hex_level_badge.dart';
import 'package:fluffychat/routes/world/world_analytics_bar.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/users/level_ribbon.dart';
import 'audio_players_stub.dart';
import 'fake_pangea_controller.dart';
import 'get_test_client.dart';
import 'navigation/mock_user_cluster_view_model.dart';
import 'settle_participants.dart';

class _TestMatrixState extends MatrixState {
  @override
  // ignore: must_call_super
  void initState() {}
}

class _TestMatrix extends Matrix {
  const _TestMatrix({
    required super.clients,
    required super.store,
    required super.child,
  });

  @override
  MatrixState createState() => _TestMatrixState();
}

class _ActiveLearner extends MockUserClusterViewModel {
  @override
  int get starsEarned => 12;

  @override
  int get numGrammarConstruct => 53;

  @override
  int get numVocabConstructs => 462;
}

/// #9948 — labels that were cut off at large text sizes are whole: each word
/// is on one line, and drawn inside the button, badge or card it belongs to.
void main() {
  /// The normal text size, and about the largest on Android and on iPhone.
  const textSizes = [1.0, 2.0, 3.0];

  setUpAll(() async {
    AudioPlayersStub.install();
    final tempDir = await Directory.systemTemp.createTemp('large_text_labels');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {
        'BOT_NAME': '@bot:example.org',
        'SYNAPSE_URL': 'https://fakeServer.notExisting',
      },
    );
  });

  tearDownAll(AudioPlayersStub.uninstall);

  Widget app(double textSize, Widget home) => MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Builder(
      builder: (context) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textSize)),
        child: home,
      ),
    ),
  );

  /// The test font's glyphs fill their em square, so the box round a word is
  /// its ink. A word that wraps has two boxes, and one cut to "…" has none.
  /// Returns the size the label's letters are drawn at.
  double expectWhole(
    WidgetTester tester,
    Finder label, {
    required Finder inside,
    required double textSize,
  }) {
    final box = tester.getRect(inside).inflate(0.5);
    var letterSize = 0.0;
    expect(label, findsWidgets);
    for (final text in tester.renderObjectList<RenderParagraph>(label)) {
      for (final word in RegExp(r'\S+').allMatches(text.text.toPlainText())) {
        final where = '"${word[0]}" at ${textSize}x';
        final lines = text.getBoxesForSelection(
          TextSelection(baseOffset: word.start, extentOffset: word.end),
        );
        expect(lines, hasLength(1), reason: '$where is split or cut off');
        final ink = MatrixUtils.transformRect(
          text.getTransformTo(null),
          lines.single.toRect(),
        );
        expect(box.intersect(ink), ink, reason: '$where leaves $box');
        letterSize = ink.height;
      }
    }
    return letterSize;
  }

  group('keeps its size, and its text whole:', () {
    final marks = <String, Widget>{
      'phone level badge, 16': HexLevelBadge(level: 16, onTap: () {}),
      'desktop level badge, 16': const LevelRibbon(height: 44.0, level: 16),
      'language badge, ES': const LanguageFlagChip(
        language: null,
        langCode: 'es',
      ),
      'language badge, FIL': const LanguageFlagChip(
        language: null,
        langCode: 'fil',
      ),
      'course page button, New course chat': BoldTonalButton(
        label: 'New course chat',
        onPressed: () {},
      ),
    };
    for (final MapEntry(key: name, value: mark) in marks.entries) {
      testWidgets(name, (tester) async {
        final heights = <double>{};
        for (final textSize in textSizes) {
          await tester.pumpWidget(
            app(textSize, Scaffold(body: Center(child: mark))),
          );
          await tester.pumpAndSettle();
          expectWhole(
            tester,
            find.text(name.split(', ').last),
            inside: find.byWidget(mark),
            textSize: textSize,
          );
          heights.add(tester.getSize(find.byWidget(mark)).height);
        }
        expect(heights, hasLength(1));
      });
    }
  });

  testWidgets('the counts in the phone\'s top bar', (tester) async {
    for (final textSize in textSizes) {
      await tester.pumpWidget(
        app(
          textSize,
          Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: 366.0,
                child: WorldAnalyticsBarInternal(
                  viewModel: _ActiveLearner(),
                  flagBuilder: (_, _, width, height, _) =>
                      SizedBox(width: width, height: height),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final count in ['12', '53', '462']) {
        expectWhole(
          tester,
          find.text(count),
          // The pill's field, which cuts off what doesn't fit in it.
          inside: find
              .ancestor(of: find.text(count), matching: find.byType(Material))
              .first,
          textSize: textSize,
        );
      }
    }
  });

  testWidgets('a labelled button in chat details', (tester) async {
    for (final textSize in textSizes) {
      await tester.pumpWidget(
        app(
          textSize,
          const Scaffold(
            body: SingleChildScrollView(
              child: Center(
                child: SizedBox(
                  width: 195.0,
                  child: RoomDetailsButton(
                    mini: false,
                    height: 84.0,
                    buttonDetails: ButtonDetails(
                      title: 'Notifications on',
                      icon: Icon(Icons.notifications_on_outlined, size: 30.0),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectWhole(
        tester,
        find.text('Notifications on'),
        inside: find.byType(RoomDetailsButton),
        textSize: textSize,
      );
    }
  });

  group('the welcome page', () {
    const windows = {
      'on a phone': Size(390.0, 844.0),
      'in a short, wide window': Size(800.0, 500.0),
    };
    for (final MapEntry(key: name, value: window) in windows.entries) {
      testWidgets(name, (tester) async {
        tester.view.physicalSize = window;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        for (final textSize in [0.85, ...textSizes]) {
          await tester.pumpWidget(app(textSize, const LoginOrSignupView()));
          await tester.pumpAndSettle(const Duration(milliseconds: 100));

          for (final label in ['Get started', 'Login to my account']) {
            final button = find.widgetWithText(ElevatedButton, label);
            expectWhole(
              tester,
              find.text(label),
              inside: button,
              textSize: textSize,
            );
            expect(tester.getSize(button).width, greaterThanOrEqualTo(252.0));
          }
          for (final headline in [
            'Explore, play and learn',
            'Conversation from Day One',
            'Built for connection',
            'AI when you need it',
            'Practice tailored for you',
          ]) {
            // The next slide comes in by itself after eight seconds.
            await tester.pump(const Duration(seconds: 8));
            await tester.pumpAndSettle(const Duration(milliseconds: 100));
            expectWhole(
              tester,
              find.text(headline),
              inside: find.byType(CarouselSlider),
              textSize: textSize,
            );
          }
          // Its autoplay timer may not outlive the test.
          await tester.pumpWidget(const SizedBox());
        }
      });
    }
  });

  testWidgets('a chat\'s member list', (tester) async {
    const userId = '@test:fakeServer.notExisting';
    const newcomerId = '@newcomer:fakeServer.notExisting';
    SharedPreferences.setMockInitialValues({});
    final store = await SharedPreferences.getInstance();
    final client = (await tester.runAsync(getTestClient))!;
    addTearDown(client.dispose);
    MatrixState.pangeaController = FakePangeaController(
      analyticsProfiles: {
        userId: AnalyticsProfileModel(
          baseLanguage: 'en',
          targetLanguage: 'es',
          languageAnalytics: {'es': LanguageAnalyticsProfileEntry(16, 0)},
        ),
      },
    );

    final room = Room(
      id: '!chat:fakeServer.notExisting',
      client: client,
      membership: Membership.join,
    );
    void setState(String type, Map<String, Object?> content, String stateKey) =>
        room.setState(
          Event(
            type: type,
            content: content,
            stateKey: stateKey,
            senderId: userId,
            eventId: '\$$type',
            originServerTs: DateTime.now(),
            room: room,
          ),
        );
    setState(EventTypes.RoomCreate, {}, '');
    setState(EventTypes.RoomPowerLevels, {
      ...RoomDefaults.defaultPowerLevelsContent(),
      'users': {userId: SpaceConstants.powerLevelOfAdmin},
    }, '');
    for (final (id, name) in [(userId, 'Testy'), (newcomerId, 'Robin')]) {
      setState(EventTypes.RoomMember, {
        'membership': 'join',
        'displayname': name,
      }, id);
    }
    cacheMemberPresence(room);

    for (final textSize in [0.85, ...textSizes]) {
      await tester.pumpWidget(
        _TestMatrix(
          clients: [client],
          store: store,
          child: app(
            textSize,
            Scaffold(
              body: Wrap(
                children: [
                  for (final user in room.getParticipants())
                    ParticipantCard(
                      key: ValueKey(user.id),
                      user: user,
                      room: room,
                    ),
                  ParticipantsInviteTile(room: room),
                ],
              ),
            ),
          ),
        ),
      );
      await settle(tester, find.byKey(const ValueKey(userId)));

      for (final label in ['Admin', 'EN', 'ES', '16']) {
        final letterSize = expectWhole(
          tester,
          find.text(label),
          inside: find.byKey(const ValueKey(userId)),
          textSize: textSize,
        );
        // Small text is its own size: nothing has to shrink to fit.
        if (textSize < 1.0) expect(letterSize, closeTo(11.0 * textSize, 0.1));
      }
      // A member with no level yet, and one whose level is still loading, has
      // a card of the same height, so the list doesn't move.
      expect(
        tester.getSize(find.byKey(const ValueKey(newcomerId))).height,
        tester.getSize(find.byKey(const ValueKey(userId))).height,
      );
      expectWhole(
        tester,
        find.text('Invite'),
        inside: find.byType(ParticipantsInviteTile),
        textSize: textSize,
      );
    }
  });
}
