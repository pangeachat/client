import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart' hide Profile;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/languages/language_model.dart';
import 'package:fluffychat/features/languages/language_service.dart';
import 'package:fluffychat/features/languages/p_language_store.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/user/public_profile_model.dart';
import 'package:fluffychat/features/user/user_constants.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/features/user/user_model.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/onboarding/course_provider.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/routes/onboarding/onboarding_client_extension.dart';
import 'package:fluffychat/routes/onboarding/taught_course_answers.dart';
import 'package:fluffychat/routes/onboarding/teacher_language_dialog.dart';
import 'package:fluffychat/routes/onboarding/teacher_language_prompt.dart';
import 'package:fluffychat/routes/onboarding/user_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_learning/p_language_dropdown.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import 'seed_language_store.dart';
import 'taught_course.dart';

/// A teacher let into the app with no language, because its courses don't
/// give one, is asked for it over the app, and can't close the question
/// unanswered (client#10026). Which language its courses give is tested in
/// taught_course_answers_test.dart. See `onboarding.instructions.md`.

/// Skips `initMatrix()`: the prompt only needs a client and a navigator.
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

/// The tutorial backfill reads the signed-in client off this.
class _ClientMatrixState extends MatrixState {
  _ClientMatrixState(this._client);

  final Client _client;

  @override
  Client get client => _client;
}

/// The profile has loaded, with the L2 in [l2] and no public profile.
class _TestUserController implements UserController {
  LanguageModel? l2;

  @override
  LanguageModel? get userL2 => l2;

  @override
  Completer<void> initCompleter = Completer<void>()..complete();

  @override
  Profile get profile => Profile.emptyProfile;

  @override
  final StreamController<PublicProfileModel?> publicProfileStream =
      StreamController<PublicProfileModel?>.broadcast();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TestPangeaController implements PangeaController {
  _TestPangeaController(Client client)
    : matrixState = _ClientMatrixState(client);

  @override
  final MatrixState matrixState;

  @override
  final _TestUserController userController = _TestUserController();

  @override
  final PLanguageStore pLanguageStore = PLanguageStore();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Saves the languages picked into the account, as its sync would bring them
/// back, or fails with [failWith].
class _Answers extends TaughtCourseAnswers {
  _Answers(Client client)
    : super(
        client: client,
        courseProvider: MockCourseProvider(),
        accountUpdater: SavedProfile(),
      );

  LanguageModel? savedBase;
  LanguageModel? savedTarget;
  Object? failWith;

  @override
  Future<void> saveLanguages({
    required LanguageModel base,
    required LanguageModel target,
  }) async {
    final error = failWith;
    if (error != null) throw error;
    savedBase = base;
    savedTarget = target;
    client.accountData[UserConstants.userProfile] = BasicEvent(
      type: UserConstants.userProfile,
      content: {
        UserConstants.userSettings: UserSettings(
          sourceLanguage: base.langCode,
          targetLanguage: target.langCode,
          selfIdentifiedRole: UserType.teacher,
        ).toJson(),
      },
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client client;
  late SharedPreferences store;
  late _Answers answers;
  late final String deviceLanguage;

  /// Two languages the device doesn't speak.
  late final String taught;
  late final String otherTaught;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp(
      'teacher_language_prompt',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    // MatrixState reads the homeserver from the environment on dispose.
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    // The language tiles read their flags through a GetStorage cache.
    await GetStorage.init('svg_cache');
    await seedLanguageStore();
    store = await SharedPreferences.getInstance();
    // Loading a translation is real async work, which a test body's fake
    // clock never runs.
    await lookupL10n(const Locale('en'));
    deviceLanguage = LanguageService.systemLanguage?.langCodeShort ?? 'en';
    final others = ['es', 'de', 'fr'].where((c) => c != deviceLanguage);
    taught = others.first;
    otherTaught = others.last;
  });

  setUp(() async {
    client = await getTestClient();
    MatrixState.pangeaController = _TestPangeaController(client);
    answers = _Answers(client);
    // The backfill is an app-wide singleton keyed by user. Resolving it here,
    // on the real clock, keeps its future out of any one test's fake clock.
    await TutorialSeenBackfill.instance.ensureResolved();
  });

  tearDown(() => client.dispose());

  /// Saves the teacher role and [target] as the account's L2, or no L2.
  void saveLanguage(String? target) =>
      client.accountData[UserConstants.userProfile] = BasicEvent(
        type: UserConstants.userProfile,
        content: {
          UserConstants.userSettings: UserSettings(
            targetLanguage: target,
            selfIdentifiedRole: UserType.teacher,
          ).toJson(),
        },
      );

  /// Opens the app as set-up leaves it, by default for a teacher it let in.
  Future<void> openApp(WidgetTester tester, {bool teacherSetUp = true}) async {
    if (teacherSetUp) client.markTeacherSetUpHere();
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(
            body: TeacherLanguagePrompt(taughtCourseAnswers: (_) => answers),
          ),
        ),
      ),
    );
    // L10n resolves on the fake clock; the tutorial backfill, resolved on real
    // time, hands its result back there. The two clocks take turns. Also lets
    // the account line's email lookup, on the fake server, finish.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
  }

  final dialog = find.byType(TeacherLanguageDialog);
  Finder inDialog(Type type) =>
      find.descendant(of: dialog, matching: find.byType(type));
  Finder menus() => inDialog(PLanguageDropdown);
  Finder button() => inDialog(ElevatedButton);
  bool buttonOn(WidgetTester tester) =>
      tester.widget<ElevatedButton>(button()).onPressed != null;
  void pick(WidgetTester tester, Finder menu, String langCode) => tester
      .widget<PLanguageDropdown>(menu)
      .onChange(PLanguageStore.byLangCode(langCode)!);

  testWidgets('a teacher let in with no language is asked over the app, '
      'starting on its latest course\'s language, and Continue saves it and '
      'the device\'s language', (tester) async {
    saveLanguage(null);
    addCourse(client, id: '!old:x', l2: otherTaught, active: DateTime(2026));
    addCourse(client, id: '!new:x', l2: taught, active: DateTime(2026, 6));
    await openApp(tester);

    expect(dialog, findsOneWidget);
    expect(inDialog(OnboardingAccountLine), findsOneWidget);
    // The device speaks another language, so the language the teacher
    // speaks is not asked.
    expect(menus(), findsOneWidget);
    expect(
      tester.widget<PLanguageDropdown>(menus()).initialLanguage?.langCode,
      taught,
    );
    final l10n = L10n.of(tester.element(dialog));
    expect(
      find.descendant(
        of: button(),
        matching: find.text(
          l10n.continueWithLang(
            PLanguageStore.byLangCode(taught)!.getDisplayName(l10n),
          ),
        ),
      ),
      findsOneWidget,
    );

    await tester.tap(button());
    await tester.pumpAndSettle();

    expect(dialog, findsNothing);
    expect(answers.savedTarget?.langCode, taught);
    expect(answers.savedBase?.langCodeShort, deviceLanguage);
  });

  testWidgets('the account line keeps clear of the dialog\'s top edge', (
    tester,
  ) async {
    saveLanguage(null);
    await openApp(tester);

    final surfaceTop = tester
        .getTopLeft(
          find.descendant(of: dialog, matching: find.byType(Material)).first,
        )
        .dy;
    final lineTop = tester.getTopLeft(inDialog(OnboardingAccountLine)).dy;
    expect(lineTop - surfaceTop, greaterThanOrEqualTo(16.0));
  });

  testWidgets('an account with a language is not asked', (tester) async {
    saveLanguage(taught);
    addCourse(client, id: '!c:x', l2: taught);
    await openApp(tester);
    expect(find.byType(TeacherLanguagePrompt), findsOneWidget);
    expect(dialog, findsNothing);
  });

  testWidgets('an account that set-up did not let in as a teacher is never '
      'asked, though its saved settings show no language yet', (tester) async {
    // Such as a learner back after a long time: the route guards let it in
    // with the L2 of its old-format profile, which reaches its saved settings
    // only once the move to the new format syncs.
    await openApp(tester, teacherSetUp: false);
    expect(find.byType(TeacherLanguagePrompt), findsOneWidget);
    expect(dialog, findsNothing);
  });

  testWidgets('cannot be closed without an answer', (tester) async {
    saveLanguage(null);
    await openApp(tester);
    // The same question stays open, rather than closing and being asked again.
    final asked = tester.state(dialog);
    // Nor does its barrier offer to close it, as a screen reader would say.
    expect(
      tester.widget<ModalBarrier>(find.byType(ModalBarrier).last).dismissible,
      isFalse,
    );

    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();
    expect(tester.state(dialog), same(asked));

    // The system's Back.
    await tester.state<NavigatorState>(find.byType(Navigator)).maybePop();
    await tester.pumpAndSettle();
    expect(tester.state(dialog), same(asked));
  });

  testWidgets('asks again when something other than an answer closes it, '
      'such as the page under it changing', (tester) async {
    saveLanguage(null);
    await openApp(tester);
    final first = tester.state(dialog);

    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();

    expect(dialog, findsOneWidget);
    expect(tester.state(dialog), isNot(same(first)));
  });

  testWidgets('with no course, starts on no language and asks for one', (
    tester,
  ) async {
    saveLanguage(null);
    await openApp(tester);

    expect(menus(), findsOneWidget);
    expect(tester.widget<PLanguageDropdown>(menus()).initialLanguage, isNull);
    final l10n = L10n.of(tester.element(dialog));
    // The menu says what it is for even with nothing picked in it.
    expect(
      find.descendant(of: menus(), matching: find.text(l10n.targetLanguage)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: button(), matching: find.text(l10n.next)),
      findsOneWidget,
    );
    expect(buttonOn(tester), isFalse);

    pick(tester, menus(), taught);
    await tester.pump();
    expect(buttonOn(tester), isTrue);
  });

  testWidgets('asks for the language the teacher speaks when its course '
      'teaches the device\'s, and refuses the same one for both', (
    tester,
  ) async {
    saveLanguage(null);
    addCourse(client, id: '!c:x', l2: deviceLanguage);
    await openApp(tester);

    expect(menus(), findsNWidgets(2));
    expect(
      tester.widget<PLanguageDropdown>(menus().last).initialLanguage,
      null,
    );
    expect(buttonOn(tester), isFalse);

    final l10n = L10n.of(tester.element(dialog));
    pick(tester, menus().last, deviceLanguage);
    await tester.pump();
    expect(find.text(l10n.noIdenticalLanguages), findsOneWidget);
    expect(buttonOn(tester), isFalse);

    pick(tester, menus().last, taught);
    await tester.pump();
    expect(find.text(l10n.noIdenticalLanguages), findsNothing);
    // Once asked, it stays asked, whatever is picked to teach.
    pick(tester, menus().first, otherTaught);
    await tester.pump();
    expect(menus(), findsNWidgets(2));

    await tester.tap(button());
    await tester.pumpAndSettle();
    expect(dialog, findsNothing);
    expect(answers.savedBase?.langCode, taught);
    expect(answers.savedTarget?.langCode, otherTaught);
  });

  testWidgets('a failed save is reported, says so, and can be tried again', (
    tester,
  ) async {
    saveLanguage(null);
    addCourse(client, id: '!c:x', l2: taught);
    answers.failWith = Exception('server unreachable');
    final reports = <String>[];
    final debugPrintBefore = debugPrint;
    debugPrint = (message, {wrapWidth}) {
      if (message?.startsWith('error message:') ?? false) {
        reports.add(message!);
      }
    };
    try {
      await openApp(tester);
      await tester.tap(button());
      await tester.pumpAndSettle();

      final l10n = L10n.of(tester.element(dialog));
      expect(find.text(l10n.oopsSomethingWentWrong), findsOneWidget);
      // A screen reader says it when it appears.
      expect(
        tester.getSemantics(find.text(l10n.oopsSomethingWentWrong)),
        isSemantics(isLiveRegion: true),
      );
      expect(reports, hasLength(1));
      expect(buttonOn(tester), isTrue);

      answers.failWith = null;
      await tester.tap(button());
      await tester.pumpAndSettle();
      expect(dialog, findsNothing);
      expect(answers.savedTarget?.langCode, taught);
    } finally {
      debugPrint = debugPrintBefore;
    }
  });

  testWidgets(
    'a screen reader hears the title as the question\'s name when it opens, '
    'except on iOS, as in AlertDialog',
    (tester) async {
      saveLanguage(null);
      await openApp(tester);

      final l10n = L10n.of(tester.element(dialog));
      final platform = Theme.of(tester.element(dialog)).platform;
      expect(
        tester.getSemantics(find.text(l10n.pickLanguageTeacherStepTitle)),
        isSemantics(
          label: l10n.pickLanguageTeacherStepTitle,
          namesRoute: platform == TargetPlatform.android,
        ),
      );
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  test('the tutorials wait for the language', () {
    const tutorials = TutorialProgressSource();
    final user =
        (MatrixState.pangeaController as _TestPangeaController).userController;

    user.l2 = null;
    expect(tutorials.isEnabled(TutorialEnum.welcome), isFalse);

    user.l2 = PLanguageStore.byLangCode(taught);
    expect(tutorials.isEnabled(TutorialEnum.welcome), isTrue);
  });
}
