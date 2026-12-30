import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/keyboards/keyboard_prompt_local_store.dart';
import 'package:fluffychat/features/keyboards/keyboard_prompt_step.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/keyboard_prompt_banner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('pangea/keyboard_languages');

  const addKeyboardMessage =
      'Add a keyboard for your target language so autocorrect works.';
  const switchKeyboardMessage =
      'Tap the globe icon on your keyboard to switch to your target language.';

  /// [enabledTags] backs getEnabledLanguageTags (the has-a-keyboard check);
  /// [currentInputMode] backs getCurrentInputModeLanguage (the live check
  /// for the switch-keyboard step); pass a future to hold the read open.
  void mockChannel({
    List<String> enabledTags = const [],
    FutureOr<String?> currentInputMode,
  }) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          switch (call.method) {
            case 'getEnabledLanguageTags':
              return enabledTags;
            case 'getCurrentInputModeLanguage':
              return currentInputMode;
            default:
              return null;
          }
        });
  }

  Future<void> drain(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(Duration.zero);
    }
  }

  /// Resolving a step spans several sequential awaits — the localizations
  /// load that mounts the composer, the focus change that starts the
  /// keyboard-settle delay, then after it both store hydrations and the
  /// platform channel — and each needs the fake-async zone's microtask queue
  /// drained again before the next one resumes. One pumpAndSettle does not
  /// get far enough down that chain, so the banner reads as un-rendered
  /// while it is really still mid-resolve. The delay is elapsed only once
  /// the focus change has been delivered, since it counts from there.
  /// Bounded so a genuinely stuck future still fails the test rather than
  /// hanging.
  Future<void> settle(WidgetTester tester) async {
    await drain(tester);
    await tester.pump(KeyboardPromptBanner.keyboardSettleDelay);
    await drain(tester);
    await tester.pumpAndSettle();
  }

  /// Bumped to rebuild the banner's parent without changing anything it is
  /// given — the chat view does this on every frame of the keyboard's inset
  /// animation.
  late ValueNotifier<int> parentRebuilds;

  /// Returns the composer's FocusNode so tests can drive focus loss, and the
  /// language holder so tests can change target language mid-flight.
  Future<(FocusNode, ValueNotifier<String?>)> pumpBanner(
    WidgetTester tester, {
    required String targetLanguageCode,
    required bool hasFocus,
  }) async {
    final focusNode = FocusNode();
    final language = ValueNotifier<String?>(targetLanguageCode);
    parentRebuilds = ValueNotifier<int>(0);
    addTearDown(focusNode.dispose);
    addTearDown(language.dispose);
    addTearDown(parentRebuilds.dispose);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: Scaffold(
          body: Column(
            children: [
              // Rebuilt on language change so didUpdateWidget fires, the way
              // the real ChatInputBar rebuilds the banner from its parent.
              ListenableBuilder(
                listenable: Listenable.merge([language, parentRebuilds]),
                builder: (context, _) => KeyboardPromptBanner(
                  composerFocusNode: focusNode,
                  targetLanguageCode: () => language.value,
                ),
              ),
              // A bare FocusNode never attaches to the focus tree, so
              // requestFocus() below is a no-op without a real focusable
              // consumer — mirrors how the composer's own TextField owns
              // this FocusNode in the real app.
              TextField(focusNode: focusNode),
            ],
          ),
        ),
      ),
    );
    if (hasFocus) focusNode.requestFocus();
    await settle(tester);
    return (focusNode, language);
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await ObservedKeyboardStore.initialize();
    await KeyboardPromptDismissalStore.initialize();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  // The widget-binding invariant check runs before tearDowns do, so a
  // platform override has to be reset inside the test body itself (matches
  // the same pattern in autocorrect_settings_tile_test.dart).
  Future<void> onPlatform(
    TargetPlatform platform,
    Future<void> Function() body,
  ) async {
    debugDefaultTargetPlatformOverride = platform;
    try {
      await body();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  }

  testWidgets('shows nothing before the composer is focused', (tester) async {
    mockChannel();
    await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: false);
    expect(find.text(addKeyboardMessage), findsNothing);
  });

  testWidgets('shows the add-keyboard step when nothing matches', (
    tester,
  ) async {
    mockChannel(enabledTags: ['en-US']);
    await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
    expect(find.text(addKeyboardMessage), findsOneWidget);
  });

  // #8804 — the dialog behind "Add Keyboard" is shared with the autocorrect
  // settings toggle, whose title warns that autocorrect requires the
  // keyboard. From this prompt the learner is already here to add one.
  testWidgets('the add-keyboard action opens the dialog titled for adding', (
    tester,
  ) async {
    mockChannel(enabledTags: ['en-US']);
    await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);

    await tester.tap(find.text('Add Keyboard'));
    await tester.pumpAndSettle();

    expect(find.text('Add your target language keyboard'), findsOneWidget);
    expect(find.textContaining('Warning!'), findsNothing);
    expect(find.text('Autocorrect in your target language'), findsNothing);
  });

  // #8856 — Gboard enables the hinted language itself a moment after it
  // opens, so a read taken at the instant of focus is stale within the
  // second. The step is resolved only once the keyboard has had that chance.
  testWidgets(
    'a keyboard that enables the language as it opens never prompts',
    (tester) async {
      await onPlatform(TargetPlatform.android, () async {
        mockChannel(enabledTags: ['en-US']);
        final (focusNode, _) = await pumpBanner(
          tester,
          targetLanguageCode: 'es',
          hasFocus: false,
        );

        focusNode.requestFocus();
        await drain(tester);
        // Nothing yet: the keyboard is read only once it has settled.
        expect(find.text(addKeyboardMessage), findsNothing);

        // Gboard reacts to the composer's hint inside the settle window.
        mockChannel(enabledTags: ['en-US', 'es-MX']);
        await settle(tester);
        expect(find.text(addKeyboardMessage), findsNothing);
      });
    },
  );

  // #8856 — the chat view rebuilds the banner on every frame of the keyboard's
  // inset animation. A shown step stays put through those; only a dismissal,
  // a fresh focus, a resume, or a change of target language re-resolves it.
  testWidgets('a rebuild does not re-read the keyboard once a step is shown', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.android, () async {
      mockChannel(enabledTags: ['en-US']);
      await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
      expect(find.text(addKeyboardMessage), findsOneWidget);

      // A re-read now would find the keyboard equipped and clear the step.
      mockChannel(enabledTags: ['en-US', 'es-MX']);
      for (var i = 0; i < 5; i++) {
        parentRebuilds.value++;
        await tester.pump();
      }
      await settle(tester);

      expect(find.text(addKeyboardMessage), findsOneWidget);
    });
  });

  testWidgets('shows nothing on Android once the language matches', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.android, () async {
      mockChannel(enabledTags: ['es-MX']);
      await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
      expect(find.text(addKeyboardMessage), findsNothing);
      expect(find.text(switchKeyboardMessage), findsNothing);
    });
  });

  testWidgets(
    'shows the switch-keyboard step on iOS when equipped but unobserved',
    (tester) async {
      await onPlatform(TargetPlatform.iOS, () async {
        mockChannel(enabledTags: ['es-MX']);
        await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
        expect(find.text(switchKeyboardMessage), findsOneWidget);
        // This step polls in the background — unmount so disposal cancels
        // that timer before the test ends.
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );

  testWidgets('never prompts on iOS when the live keyboard already matches', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      mockChannel(enabledTags: ['en-US', 'es-MX'], currentInputMode: 'es-MX');
      // Ends at the moment the step resolves, before any poll tick: the
      // prompt clearing itself on a later tick would not pass this.
      await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);

      expect(find.text(switchKeyboardMessage), findsNothing);
      expect(ObservedKeyboardStore.hasObservedKeyboard('es'), isTrue);
      // No unmount: a poll left running would fail the test as a pending
      // timer.
    });
  });

  // The read is suspended at the platform channel when the learner leaves the
  // composer, so what it reports may be another field's keyboard.
  testWidgets('a live read that outlives composer focus records nothing', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      final liveRead = Completer<String?>();
      mockChannel(enabledTags: ['es-MX'], currentInputMode: liveRead.future);
      final (focusNode, _) = await pumpBanner(
        tester,
        targetLanguageCode: 'es',
        hasFocus: true,
      );
      expect(find.text(switchKeyboardMessage), findsNothing);

      focusNode.unfocus();
      await drain(tester);
      liveRead.complete('es-MX');
      await settle(tester);

      expect(find.text(switchKeyboardMessage), findsNothing);
      expect(ObservedKeyboardStore.hasObservedKeyboard('es'), isFalse);
    });
  });

  testWidgets('shows nothing on iOS once the language has been observed', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      await ObservedKeyboardStore.markObserved('es');
      mockChannel(enabledTags: ['es-MX']);
      await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
      expect(find.text(switchKeyboardMessage), findsNothing);
    });
  });

  testWidgets('dismissing the add-keyboard step hides it and persists', (
    tester,
  ) async {
    mockChannel(enabledTags: ['en-US']);
    await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
    expect(find.text(addKeyboardMessage), findsOneWidget);

    await tester.tap(find.byIcon(Icons.close_outlined));
    await settle(tester);
    expect(find.text(addKeyboardMessage), findsNothing);

    expect(
      KeyboardPromptDismissalStore.isDismissed(
        KeyboardPromptStep.addKeyboard,
        'es',
      ),
      isTrue,
    );
  });

  testWidgets('a dismissed step stays hidden across a fresh mount', (
    tester,
  ) async {
    await KeyboardPromptDismissalStore.dismiss(
      KeyboardPromptStep.addKeyboard,
      'es',
    );
    mockChannel(enabledTags: ['en-US']);
    await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
    expect(find.text(addKeyboardMessage), findsNothing);
  });

  testWidgets(
    'polling the live keyboard mode clears the switch-keyboard step on a match',
    (tester) async {
      await onPlatform(TargetPlatform.iOS, () async {
        mockChannel(enabledTags: ['es-MX'], currentInputMode: 'en-US');
        await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
        expect(find.text(switchKeyboardMessage), findsOneWidget);

        // The learner switches keyboards mid-session; the next poll tick
        // sees it.
        mockChannel(enabledTags: ['es-MX'], currentInputMode: 'es-MX');
        await tester.pump(const Duration(seconds: 2));
        await settle(tester);

        expect(find.text(switchKeyboardMessage), findsNothing);
        expect(ObservedKeyboardStore.hasObservedKeyboard('es'), isTrue);
        // The poll timer is cancelled once it observes a match, so nothing
        // is left pending — unmount to confirm rather than assume.
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );

  testWidgets('a mismatched live keyboard mode does not clear the step', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      mockChannel(enabledTags: ['es-MX'], currentInputMode: 'fr-FR');
      await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
      expect(find.text(switchKeyboardMessage), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await settle(tester);

      expect(find.text(switchKeyboardMessage), findsOneWidget);
      expect(ObservedKeyboardStore.hasObservedKeyboard('es'), isFalse);
      // The poll timer is still running (no match yet) — unmount so
      // disposal cancels it before the test ends.
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });

  // Detection is advisory: a device we cannot read must produce silence. On
  // iOS this is the trap, because "assume equipped" lands on the
  // switch-keyboard step rather than on no prompt at all.
  testWidgets('stays silent on iOS when detection reports nothing usable', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      // No mock handler at all — the plugin call fails and reports no tags.
      await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);
      expect(find.text(addKeyboardMessage), findsNothing);
      expect(find.text(switchKeyboardMessage), findsNothing);
    });
  });

  testWidgets('clears the prompt and stops polling when focus is lost', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      mockChannel(enabledTags: ['es-MX'], currentInputMode: 'en-US');
      final (focusNode, _) = await pumpBanner(
        tester,
        targetLanguageCode: 'es',
        hasFocus: true,
      );
      expect(find.text(switchKeyboardMessage), findsOneWidget);

      focusNode.unfocus();
      await settle(tester);
      expect(find.text(switchKeyboardMessage), findsNothing);

      // Polling stopped with it: a tick that would otherwise observe a match
      // must not run while the composer is unfocused.
      mockChannel(enabledTags: ['es-MX'], currentInputMode: 'es-MX');
      await tester.pump(const Duration(seconds: 2));
      await settle(tester);
      expect(ObservedKeyboardStore.hasObservedKeyboard('es'), isFalse);
    });
  });

  testWidgets('a resume while unfocused does not surface the prompt', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      mockChannel(enabledTags: ['en-US']);
      await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: false);
      expect(find.text(addKeyboardMessage), findsNothing);

      // didChangeAppLifecycleState fires for every resume, focused or not.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await settle(tester);

      expect(find.text(addKeyboardMessage), findsNothing);
    });
  });

  // The banner awaits store hydration before resolving; without that, a
  // cold-start read finds an empty set and re-shows a prompt the learner
  // already dismissed.
  testWidgets('a dismissed prompt does not reappear on a cold start', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'keyboard_prompt_dismissed_steps': ['addKeyboard:es'],
    });
    ObservedKeyboardStore.resetForTesting();
    KeyboardPromptDismissalStore.resetForTesting();

    mockChannel(enabledTags: ['en-US']);
    await pumpBanner(tester, targetLanguageCode: 'es', hasFocus: true);

    expect(find.text(addKeyboardMessage), findsNothing);
  });

  testWidgets('a stale poll cannot clear the step for a new target language', (
    tester,
  ) async {
    await onPlatform(TargetPlatform.iOS, () async {
      // Spanish is equipped-but-unobserved and the live keyboard is English,
      // so the switch step shows and polls.
      mockChannel(enabledTags: ['es-MX', 'fr-FR'], currentInputMode: 'en-US');
      final (_, language) = await pumpBanner(
        tester,
        targetLanguageCode: 'es',
        hasFocus: true,
      );
      expect(find.text(switchKeyboardMessage), findsOneWidget);

      // The next tick's read is held open, so its callback is suspended at
      // the platform-channel await: the state cancelling the timer cannot
      // undo.
      final spanishTick = Completer<String?>();
      mockChannel(
        enabledTags: ['es-MX', 'fr-FR'],
        currentInputMode: spanishTick.future,
      );
      await tester.pump(const Duration(seconds: 2));

      // Switch to French while that callback is parked. Resolving French
      // replaces the poll.
      mockChannel(enabledTags: ['es-MX', 'fr-FR'], currentInputMode: 'en-US');
      language.value = 'fr';
      await settle(tester);
      expect(find.text(switchKeyboardMessage), findsOneWidget);

      // Now the Spanish read reports a match. It must not clear the step that
      // belongs to French.
      spanishTick.complete('es-MX');
      await drain(tester);

      expect(find.text(switchKeyboardMessage), findsOneWidget);
      expect(ObservedKeyboardStore.hasObservedKeyboard('fr'), isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
