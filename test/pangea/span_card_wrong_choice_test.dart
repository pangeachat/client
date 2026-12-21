import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide Profile;

import 'package:fluffychat/features/instructions/instruction_settings.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/constants/model_keys.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/choreographer.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_controller.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/igc_response_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_state_model.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/pangea_match_status_enum.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/span_card.dart';
import 'package:fluffychat/routes/chat/choreographer/igc/writing_asssitance_popup_manager.dart';
import 'package:fluffychat/routes/settings/settings_learning/tool_settings_enum.dart';
import 'package:fluffychat/widgets/matrix.dart';

/// #9423 — a wrong choice never goes into the message.
///
/// A learner tapped a wrong choice a second time to find out why it was wrong,
/// and that tap put it in their message. A wrong choice is now only marked,
/// with its explanation under the choices; only a right one goes in.
///
/// See writing-assistance.instructions.md § Interaction Model.
void main() {
  const typed = 'Yo querer hablar.';
  const youForm = 'That is the "you" form.';
  const theyForm = 'That is the "they" form.';

  late IgcController igc;
  late _FakeUserController user;

  setUpAll(() {
    // Every choice tap speaks, and the speech plugin is not there under test.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('flutter_tts'),
          (call) async => call.method.startsWith('get') ? [] : 1,
        );
  });

  setUp(() {
    user = _FakeUserController();
    MatrixState.pangeaController = _FakePangeaController(user);
    igc = IgcController((_) {}, () {}, composerText: () => typed);
  });

  tearDown(() => igc.dispose());

  /// Opens the card on "querer", with a right choice, an alternative and two
  /// wrong ones. [explained] gives the wrong ones the server's own lines.
  Future<PangeaMatchState> pumpCard(
    WidgetTester tester, {
    bool explained = false,
  }) async {
    igc.loadResponse(
      IGCResponseModel.fromJson({
        'original_input': typed,
        'full_text_correction': null,
        'matches': [
          {
            ModelKey.offset: 3,
            ModelKey.length: 6,
            'choices': [
              {'value': 'quiero', 'type': 'suggestion'},
              {'value': 'quería', 'type': 'alt'},
              {
                'value': 'quieres',
                'type': 'distractor',
                if (explained) 'feedback': youForm,
              },
              {
                'value': 'quieren',
                'type': 'distractor',
                if (explained) 'feedback': theyForm,
              },
            ],
            'type': 'verbConjugation',
          },
        ],
        ModelKey.userL1: 'en',
        ModelKey.userL2: 'es',
      }),
    );
    final match = igc.matches.single;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: SpanCard(
            controller: WritingAssistancePopupManager(
              choreographer: _FakeChoreographer(
                igcController: igc,
                room: _FakeRoom(),
              ),
              onFeedbackSubmitted: (_) async {},
            ),
            maxHeight: 600,
          ),
        ),
      ),
    );
    igc.setMatchToShow(match);
    await tester.pumpAndSettle();
    return match;
  }

  String notQuiteRight(WidgetTester tester) =>
      L10n.of(tester.element(find.byType(SpanCard))).distractorFeedback;

  /// Waits past the pause before a right choice goes in, so one that was
  /// going to land has landed.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  testWidgets('a wrong choice shows why it is wrong and stays out of the '
      'message', (tester) async {
    final match = await pumpCard(tester);
    expect(find.text(notQuiteRight(tester)), findsNothing);

    await tester.tap(find.text('quieres'));
    await settle(tester);

    expect(find.text(notQuiteRight(tester)), findsOneWidget);
    expect(match.updatedMatch.status, PangeaMatchStatusEnum.viewed);
    expect(igc.currentText, typed);
  });

  testWidgets('tapping the wrong choice again, however fast, changes nothing', (
    tester,
  ) async {
    final match = await pumpCard(tester);
    await tester.tap(find.text('quieres'));
    await tester.pump();
    final picked = match.updatedMatch.match.selectedChoice!.timestamp;

    for (var i = 0; i < 5; i++) {
      await tester.tap(find.text('quieres'));
      await tester.pump(const Duration(milliseconds: 50));
    }
    await settle(tester);

    expect(find.text(notQuiteRight(tester)), findsOneWidget);
    expect(match.updatedMatch.match.selectedChoice!.timestamp, picked);
    expect(match.updatedMatch.status, PangeaMatchStatusEnum.viewed);
    expect(igc.currentText, typed);
  });

  testWidgets('another wrong choice swaps in its own explanation', (
    tester,
  ) async {
    await pumpCard(tester, explained: true);

    await tester.tap(find.text('quieres'));
    await settle(tester);
    expect(find.text(youForm), findsOneWidget);

    await tester.tap(find.text('quieren'));
    await settle(tester);
    expect(find.text(theyForm), findsOneWidget);
    expect(find.text(youForm), findsNothing);

    // Back to the first: an earlier wrong pick is not a dead button.
    await tester.tap(find.text('quieres'));
    await settle(tester);
    expect(find.text(youForm), findsOneWidget);
    expect(find.text(theyForm), findsNothing);
    expect(igc.currentText, typed);
  });

  testWidgets('a right choice still goes in, and the wrong try before it '
      'stays on the record', (tester) async {
    final match = await pumpCard(tester);
    await tester.tap(find.text('quieres'));
    await settle(tester);

    await tester.tap(find.text('quiero'));
    await tester.pump();
    expect(find.text(notQuiteRight(tester)), findsNothing);
    await settle(tester);

    expect(match.updatedMatch.status, PangeaMatchStatusEnum.accepted);
    expect(igc.currentText, 'Yo quiero hablar.');
    expect(
      match.updatedMatch.match.choices!
          .where((choice) => choice.selected)
          .map((choice) => choice.value),
      unorderedEquals(['quieres', 'quiero']),
    );
  });

  testWidgets('an alternative is a right choice and goes in', (tester) async {
    final match = await pumpCard(tester);

    await tester.tap(find.text('quería'));
    await settle(tester);

    expect(match.updatedMatch.status, PangeaMatchStatusEnum.accepted);
    expect(igc.currentText, 'Yo quería hablar.');
  });

  // What goes in is the choice selected when the pause ends, so no tap during
  // the pause may change it: not one in the same frame as the right tap,
  // before the choices are disabled, and not one after.
  testWidgets('a wrong tap while a right choice is going in changes nothing', (
    tester,
  ) async {
    final match = await pumpCard(tester);

    await tester.tap(find.text('quiero'));
    await tester.tap(find.text('quieres'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('quieren'));
    await tester.pump();
    expect(find.text(notQuiteRight(tester)), findsNothing);
    expect(match.updatedMatch.match.selectedChoice!.value, 'quiero');
    await settle(tester);

    expect(match.updatedMatch.status, PangeaMatchStatusEnum.accepted);
    expect(igc.currentText, 'Yo quiero hablar.');
  });

  // Listen First selects on a double tap, so a learner who double-taps again
  // to hear the choice must not put it in their message either.
  testWidgets('with Listen First on, a second double tap on a wrong choice '
      'changes nothing', (tester) async {
    user.listenFirst = true;
    final match = await pumpCard(tester);

    Future<void> doubleTap() async {
      await tester.tap(find.text('quieres'));
      await tester.pump(const Duration(milliseconds: 50));
      await tester.tap(find.text('quieres'));
      await settle(tester);
    }

    await doubleTap();
    expect(find.text(notQuiteRight(tester)), findsOneWidget);

    await doubleTap();
    expect(find.text(notQuiteRight(tester)), findsOneWidget);
    expect(match.updatedMatch.status, PangeaMatchStatusEnum.viewed);
    expect(igc.currentText, typed);
  });

  testWidgets('a screen reader hears the explanation as it appears', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpCard(tester, explained: true);

    await tester.tap(find.text('quieres'));
    await settle(tester);

    expect(
      tester.getSemantics(find.text(youForm)),
      isSemantics(label: youForm, isLiveRegion: true),
    );
    semantics.dispose();
  });
}

class _FakePangeaController implements PangeaController {
  _FakePangeaController(this.userController);

  @override
  final UserController userController;

  @override
  final MatrixState matrixState = _FakeMatrixState();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// A choice tap stops whatever audio the app is playing before it speaks.
class _FakeMatrixState implements MatrixState {
  // `State` mixes in Diagnosticable, whose toString takes a named argument
  // that `Object.toString` lacks — the one member noSuchMethod can't cover.
  @override
  String toString({DiagnosticLevel minLevel = DiagnosticLevel.info}) =>
      '_FakeMatrixState';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Choice audio off, so a tap plays nothing; Listen First as the test sets it.
class _FakeUserController implements UserController {
  bool listenFirst = false;

  @override
  final StreamController<Profile> settingsUpdateStream =
      StreamController<Profile>.broadcast();

  @override
  final Completer<void> initCompleter = Completer<void>()..complete();

  @override
  Profile profile = Profile(
    userSettings: UserSettings(),
    instructionSettings: InstructionSettings(instructions: {}),
  );

  @override
  bool isToolEnabled(ToolSetting setting) =>
      setting == ToolSetting.listenFirst && listenFirst;

  @override
  String? get userL2Code => 'es';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeChoreographer implements Choreographer {
  _FakeChoreographer({required this.igcController, required this.room});

  @override
  final IgcController igcController;

  @override
  final Room room;

  @override
  void addListener(VoidCallback listener) {}

  @override
  void removeListener(VoidCallback listener) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeRoom implements Room {
  @override
  String get id => '!span-card:test';

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
