import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' hide Profile;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:fluffychat/config/themes.dart';
import 'package:fluffychat/features/activity_sessions/activity_media_enum.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_model.dart';
import 'package:fluffychat/features/activity_sessions/activity_plan_request.dart';
import 'package:fluffychat/features/join_codes/knocked_rooms_extension.dart';
import 'package:fluffychat/features/join_codes/space_code_controller.dart';
import 'package:fluffychat/features/navigation/panel_token.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/token_params/settings_token.dart';
import 'package:fluffychat/features/navigation/workspace_nav.dart';
import 'package:fluffychat/features/protected_courses/course_chats_notice_repo.dart';
import 'package:fluffychat/features/protected_courses/protected_course_status_store.dart';
import 'package:fluffychat/features/protected_courses/protected_courses_extension.dart';
import 'package:fluffychat/features/protected_courses/protected_refusal.dart';
import 'package:fluffychat/features/protected_courses/room_controls.dart';
import 'package:fluffychat/features/support/composer_draft_offers.dart';
import 'package:fluffychat/features/support/support_client_extension.dart';
import 'package:fluffychat/features/tutorials/tutorial_enum.dart';
import 'package:fluffychat/features/tutorials/tutorial_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_overlay_controller.dart';
import 'package:fluffychat/features/tutorials/tutorial_seen_backfill.dart';
import 'package:fluffychat/features/tutorials/tutorial_sequences.dart';
import 'package:fluffychat/features/tutorials/tutorial_step_model.dart';
import 'package:fluffychat/features/tutorials/tutorial_target_ids.dart';
import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/config/environment.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/pangea/common/utils/open_dialogs.dart';
import 'package:fluffychat/pangea/common/widgets/roving_focus_group.dart';
import 'package:fluffychat/pangea/extensions/pangea_room_extension.dart';
import 'package:fluffychat/routes/chat/calls/call_panel.dart';
import 'package:fluffychat/routes/chat/chat_details/chat_context_menu_action.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details.dart';
import 'package:fluffychat/routes/chat/chat_details/space_details_content.dart';
import 'package:fluffychat/routes/chat/events/constants/pangea_event_types.dart';
import 'package:fluffychat/routes/chat_list/activity_template_chat_list_item.dart';
import 'package:fluffychat/routes/chat_list/chat_list.dart';
import 'package:fluffychat/routes/chat_list/extended_space_rooms_chunk.dart';
import 'package:fluffychat/routes/settings/protected_courses/managed_by_page.dart';
import 'package:fluffychat/routes/settings/protected_courses/managed_by_tiles.dart';
import 'package:fluffychat/routes/settings/protected_courses/protected_course_prompt.dart';
import 'package:fluffychat/routes/settings/settings_learning/language_level_type_enum.dart';
import 'package:fluffychat/routes/settings/settings_security/settings_security.dart';
import 'package:fluffychat/utils/localized_exception_extension.dart';
import 'package:fluffychat/widgets/adaptive_dialogs/adaptive_dialog_action.dart';
import 'package:fluffychat/widgets/matrix.dart';
import 'package:fluffychat/widgets/navi_rail_item.dart';
import 'package:fluffychat/widgets/navigation_rail.dart';
import '../../pangea/fake_matrix.dart';
import '../../pangea/get_test_client.dart';

/// The student side of Protected courses (managed-accounts.instructions.md):
/// the notice that a course now manages the account, the graduation news, "Managed by", and the
/// refusal sentence where a refusal surfaces.

class _LoadedUserController implements UserController {
  @override
  Completer<void> initCompleter = Completer<void>()..complete();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ClientMatrixState extends MatrixState {
  _ClientMatrixState(this._client);

  final Client _client;

  @override
  Client get client => _client;
}

class _TestPangeaController implements PangeaController {
  _TestPangeaController(Client client)
    : matrixState = _ClientMatrixState(client);

  @override
  final MatrixState matrixState;

  @override
  final _LoadedUserController userController = _LoadedUserController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// The learner's tutorial progress, which a test can change mid-run.
class _Progress extends TutorialProgressSource {
  final Set<TutorialEnum> seen;
  _Progress(this.seen);

  @override
  bool isEnabled(TutorialEnum tutorial) => !seen.contains(tutorial);

  @override
  int resumeStep(TutorialEnum tutorial) => 0;

  @override
  void saveProgress(TutorialEnum tutorial, int stepIndex) {}
}

/// The Synapse module's course_management routes; everything else goes to
/// the SDK's fake server.
class _Server extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  Map<String, Object?> mine = {};
  int mineReads = 0;

  /// When set, a `/mine` read answers with what it read on arrival only once
  /// this completes.
  Completer<void>? holdMine;

  /// When set, a class-code join is refused with this control.
  String? refuseCode;

  /// When set, the refusal says whose teacher refused.
  String? refuseCodeBy;
  final List<(String, Object?)> posts = [];

  /// When set, every room join is refused with this control.
  String? refuseJoins;

  /// When set, `protected_seen` fails with a server error.
  bool failSeen = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    const prefix = '/_synapse/client/pangea/v1/course_management/';
    final path = request.url.path;
    final refusal = refuseJoins;
    if (refusal != null && path.contains('/join')) {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'errcode': 'M_FORBIDDEN',
              'error': 'Invites have been disabled on this server',
              'org.pangea.control': refusal,
            }),
          ),
        ),
        403,
        headers: {'content-type': 'application/json'},
      );
    }
    final codeRefusal = refuseCode;
    if (codeRefusal != null && path.endsWith('/knock_with_code')) {
      return http.StreamedResponse(
        Stream.value(
          utf8.encode(
            jsonEncode({
              'errcode': 'M_FORBIDDEN',
              'error': 'Not allowed by the course that manages this account',
              'org.pangea.control': codeRefusal,
              if (refuseCodeBy != null) 'org.pangea.control_by': refuseCodeBy,
            }),
          ),
        ),
        403,
        headers: {'content-type': 'application/json'},
      );
    }
    if (!path.startsWith(prefix)) return _matrix.send(request);
    if (path.endsWith('/mine')) mineReads++;
    final route = path.substring(prefix.length);
    final Object body = route == 'mine' ? mine : <String, Object?>{};
    final hold = holdMine;
    if (route == 'mine' && hold != null) await hold.future;
    if (request.method == 'POST') {
      posts.add((route, jsonDecode((request as http.Request).body)));
    }
    final failed = route == 'protected_seen' && failSeen;
    return http.StreamedResponse(
      Stream.value(
        utf8.encode(jsonEncode(failed ? {'errcode': 'M_UNKNOWN'} : body)),
      ),
      failed ? 500 : 200,
      headers: {'content-type': 'application/json'},
    );
  }
}

MatrixException _refusal(String control, {String? by}) =>
    MatrixException.fromJson({
      'errcode': 'M_FORBIDDEN',
      'error': 'Invites have been disabled on this server',
      'org.pangea.control': control,
      'org.pangea.control_by': ?by,
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const course = '!spanish:fakeServer.notExisting';
  const adminCourse = '!french:fakeServer.notExisting';
  final appTutorials = MatrixState.tutorialOverlayController;

  late Client client;
  late _Server server;
  late SharedPreferences store;
  late _Progress progress;
  late TutorialOverlayController tutorials;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('protected_courses');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    // Opened here, on the real clock: a box first opened inside a test's fake
    // clock never finishes opening, and every later test would wait on it.
    await GetStorage.init('protected_courses');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    await lookupL10n(const Locale('en'));
    databaseFactory = databaseFactoryFfi;
  });

  void addCourse(String roomId, String name) {
    final room = Room(id: roomId, client: client, membership: Membership.join);
    room.setState(
      Event(
        type: EventTypes.RoomName,
        content: {'name': name},
        stateKey: '',
        senderId: '@teacher:fakeServer.notExisting',
        eventId: '\$name$roomId',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    room.setState(
      Event(
        type: EventTypes.RoomCreate,
        content: {'type': 'm.space'},
        stateKey: '',
        senderId: '@teacher:fakeServer.notExisting',
        eventId: '\$create$roomId',
        originServerTs: DateTime.now(),
        room: room,
      ),
    );
    client.rooms.add(room);
  }

  setUp(() async {
    ProtectedCourseStatusStore.instance.clear();
    // A test's tree is torn down with dialogs still open, which never pop.
    OpenDialogs.instance.reset();
    progress = _Progress({TutorialEnum.welcome, TutorialEnum.worldMap});
    tutorials = TutorialOverlayController(progress: progress);
    MatrixState.tutorialOverlayController = tutorials;
    server = _Server();
    client = await getTestClient(httpClient: server);
    MatrixState.pangeaController = _TestPangeaController(client);
    await TutorialSeenBackfill.instance.ensureResolved();
    addCourse(course, 'Spanish 2');
    addCourse(adminCourse, 'French 1');
  });

  tearDown(() async {
    MatrixState.tutorialOverlayController = appTutorials;
    await client.dispose();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
    }
    await tester.pump();
  }

  Future<void> open(
    WidgetTester tester,
    Widget child, {
    List<NavigatorObserver> observers = const [],
  }) async {
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp(
          navigatorObservers: observers,
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: child),
        ),
      ),
    );
    await settle(tester);
  }

  /// [open] under a router, for what reads or sets the workspace URL.
  Future<GoRouter> openRouted(WidgetTester tester, Widget child) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => Scaffold(body: child),
        ),
      ],
    );
    await tester.pumpWidget(
      TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          routerConfig: router,
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
        ),
      ),
    );
    await settle(tester);
    return router;
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.tap(find.text(text));
    await settle(tester);
  }

  const managed = 'Spanish 2 now manages your account';
  const madeProtected = {
    'courses': [
      {'room_id': course, 'admin': false},
    ],
    'made_protected': [
      {'room_id': course, 'protected_by': '@teacher:fakeServer.notExisting'},
    ],
  };
  const graduated = 'You graduated from Spanish 2';

  group('ProtectedCoursePrompt', () {
    testWidgets('says who manages the account now, and offers no choice', (
      tester,
    ) async {
      server.mine = madeProtected;
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(managed), findsOneWidget);
      expect(
        find.textContaining(
          'teacher made it a Protected course. Its teachers decide what you '
          'can do outside the course, and only they can graduate you.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('also managed by'), findsNothing);
      expect(find.byType(AdaptiveDialogAction), findsOneWidget);

      await tap(tester, 'Got it!');
      expect(find.text(managed), findsNothing);
      expect(server.posts.single.$1, 'protected_seen');
      expect(server.posts.single.$2, {'room_id': course});
    });

    testWidgets('stays until the student says they have read it', (
      tester,
    ) async {
      server.mine = madeProtected;
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(managed), findsOneWidget);

      // Tapping outside it, and the system back, leave it open.
      await tester.tapAt(const Offset(2, 2));
      await settle(tester);
      expect(find.text(managed), findsOneWidget);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.text(managed), findsOneWidget);
      expect(server.posts, isEmpty);
    });

    testWidgets('names the course that managed the account before', (
      tester,
    ) async {
      server.mine = {
        ...madeProtected,
        'courses': [
          {'room_id': course, 'admin': false},
          {'room_id': adminCourse, 'admin': false},
        ],
      };
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(managed), findsOneWidget);
      expect(
        find.textContaining(
          'Your account is also managed by French 1. Where their settings '
          'differ, the stricter one applies.',
        ),
        findsOneWidget,
      );
    });

    testWidgets('a read the server cannot record is shown as a failure', (
      tester,
    ) async {
      server.mine = madeProtected;
      server.failSeen = true;
      await open(tester, const ProtectedCoursePrompt());
      await tap(tester, 'Got it!');
      expect(server.posts.single.$1, 'protected_seen');
      expect(find.text(managed), findsNothing);
      // The loading dialog's error.
      expect(find.bySubtype<AlertDialog>(), findsOneWidget);
    });

    /// The course becomes Protected in a sync, before the server manages anyone.
    void becomesProtected() {
      final room = client.getRoomById(course)!;
      final event = MatrixEvent(
        type: PangeaEventTypes.courseManagement,
        content: {'protected': true},
        stateKey: '',
        senderId: '@teacher:fakeServer.notExisting',
        eventId: r'$protected',
        originServerTs: DateTime.now(),
      );
      room.setState(Event.fromMatrixEvent(event, room));
      client.onSync.add(
        SyncUpdate(
          nextBatch: 'n',
          rooms: RoomsUpdate(
            join: {
              course: JoinedRoomUpdate(
                timeline: TimelineUpdate(events: [event]),
              ),
            },
          ),
        ),
      );
    }

    testWidgets(
      'a course made Protected while the app is open is read again until the '
      'server manages the student',
      (tester) async {
        await open(tester, const ProtectedCoursePrompt());
        expect(find.bySubtype<AlertDialog>(), findsNothing);

        becomesProtected();
        // A large course can take longer than the first wait or two.
        for (final wait in const [0, 5, 15]) {
          await tester.pump(Duration(seconds: wait));
          await settle(tester);
          expect(find.text(managed), findsNothing);
        }

        server.mine = madeProtected;
        await tester.pump(const Duration(seconds: 45));
        await settle(tester);
        expect(find.text(managed), findsOneWidget);
      },
    );

    testWidgets(
      'reading again stops when the course never manages the student',
      (tester) async {
        await open(tester, const ProtectedCoursePrompt());
        becomesProtected();
        await settle(tester);
        for (final wait in const [5, 15, 45, 120]) {
          await tester.pump(Duration(seconds: wait));
          await settle(tester);
        }
        // Long after the last wait nothing more is read, and no timer is left
        // for the test to fail on.
        server.mine = madeProtected;
        await tester.pump(const Duration(minutes: 10));
        await settle(tester);
        expect(find.text(managed), findsNothing);
      },
    );

    testWidgets(
      'graduation names the course and what comes next; the next Can-Do marks it seen',
      (tester) async {
        server.mine = {
          'graduations': [
            {'room_id': course, 'graduated_by': '@t:x', 'graduated_at_ms': 1},
          ],
        };
        await open(tester, const ProtectedCoursePrompt());
        // What they keep, what they can now do, and the next steps.
        expect(find.text(graduated), findsOneWidget);
        expect(
          find.text(
            "You keep your level, stars and vocabulary. You can still read "
            "this course's chats.",
          ),
          findsOneWidget,
        );
        expect(
          find.text(
            'You can now join listed courses and change your own settings.',
          ),
          findsOneWidget,
        );

        await tap(tester, 'Go to your next Can-Do');
        expect(find.text(graduated), findsNothing);
        expect(server.posts.single.$1, 'graduation_seen');
        expect(server.posts.single.$2, {'room_id': course});
      },
    );

    testWidgets('closing without reading records nothing', (tester) async {
      server.mine = {
        'graduations': [
          {'room_id': course, 'graduated_by': '@t:x', 'graduated_at_ms': 1},
        ],
        ...madeProtected,
      };
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(graduated), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).last).pop();
      await settle(tester);
      expect(find.text(managed), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).last).pop();
      await settle(tester);
      expect(server.posts, isEmpty);
    });

    testWidgets('a tutorial that starts between dialogs is waited for', (
      tester,
    ) async {
      server.mine = {
        'graduations': [
          {'room_id': course, 'graduated_by': '@t:x', 'graduated_at_ms': 1},
        ],
        ...madeProtected,
      };
      final tour = [TutorialEnum.appTour];
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(graduated), findsOneWidget);

      tutorials.requestSequence(tour);
      await tap(tester, 'Go to your next Can-Do');
      expect(find.text(managed), findsNothing);

      tutorials.releaseSequence(tour);
      await settle(tester);
      expect(find.text(managed), findsOneWidget);
    });

    testWidgets('nothing new shows nothing', (tester) async {
      server.mine = {'courses': [], 'graduations': [], 'made_protected': []};
      await open(tester, const ProtectedCoursePrompt());
      expect(find.bySubtype<AlertDialog>(), findsNothing);
      expect(server.posts, isEmpty);
    });

    testWidgets('waits for the world-map tour, then tells once it ends', (
      tester,
    ) async {
      server.mine = {...madeProtected};
      progress.seen.clear();
      tutorials.requestSequence(TutorialSequences.worldOrientationSequence);
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(managed), findsNothing);

      progress.seen.addAll({TutorialEnum.welcome, TutorialEnum.worldMap});
      tutorials.releaseSequence(TutorialSequences.worldOrientationSequence);
      await settle(tester);
      expect(find.text(managed), findsOneWidget);
    });

    testWidgets('a world-map tour not yet seen but not running does not wait', (
      tester,
    ) async {
      // The tour starts only on the bare map; a student who stays in their
      // course never gets it, and must still be told.
      server.mine = {...madeProtected};
      progress.seen.remove(TutorialEnum.worldMap);
      await open(tester, const ProtectedCoursePrompt());
      expect(tutorials.hasActiveSequence, isFalse);
      expect(find.text(managed), findsOneWidget);

      // The tour coming due while the notice is open does not cover it: the
      // launch is refused under the dialog, which stays readable.
      final under = tester.element(find.byType(ProtectedCoursePrompt));
      tutorials.registerLauncher(TutorialEnum.worldMap, () async {
        tutorials.launchTutorial(
          context: under,
          tutorial: TutorialModel(
            tutorialType: TutorialEnum.worldMap,
            stepsData: List.generate(
              TutorialEnum.worldMap.stepCount,
              (_) => TutorialStepData(canShowNextStep: () => true),
            ),
          ),
          isFocused: true,
        );
      });
      tutorials.requestSequence([TutorialEnum.worldMap]);
      await settle(tester);
      expect(tutorials.state.model.activeTutorial, isNull);
      expect(find.text(managed), findsOneWidget);
      await tap(tester, 'Got it!');
      expect(server.posts.single.$2, {'room_id': course});
    });

    testWidgets('waits for another open dialog, then tells once it closes', (
      tester,
    ) async {
      server.mine = {...madeProtected};
      // Another dialog the app opened on its own, before the notice was ready
      // (the app-download suggestion, say).
      final other = Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback(
            (_) => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Never miss a chat!'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Got it'),
                  ),
                ],
              ),
            ),
          );
          return const SizedBox.shrink();
        },
      );
      await open(
        tester,
        Column(children: [other, const ProtectedCoursePrompt()]),
        observers: [OpenDialogs.instance.observer()],
      );
      expect(find.text('Never miss a chat!'), findsOneWidget);
      expect(find.text(managed), findsNothing);

      await tap(tester, 'Got it');
      expect(find.text('Never miss a chat!'), findsNothing);
      expect(find.text(managed), findsOneWidget);
    });

    testWidgets('waits for a sheet open on a panel\'s own navigator', (
      tester,
    ) async {
      server.mine = {...madeProtected};
      // A panel's nested navigator, where a bottom sheet opens by default
      // (nearest navigator, not the root).
      final panel = SizedBox(
        height: 300,
        child: Navigator(
          observers: [OpenDialogs.instance.observer()],
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => showModalBottomSheet<void>(
                  context: context,
                  builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Close sheet'),
                  ),
                ),
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await open(
        tester,
        Column(children: [panel, const ProtectedCoursePrompt()]),
        observers: [OpenDialogs.instance.observer()],
      );
      expect(find.text('Close sheet'), findsOneWidget);
      expect(find.text(managed), findsNothing);

      await tap(tester, 'Close sheet');
      expect(find.text('Close sheet'), findsNothing);
      expect(find.text(managed), findsOneWidget);
    });

    testWidgets(
      'a navigator torn down with a sheet open does not hold the notice',
      (tester) async {
        server.mine = {...madeProtected};
        final showPanel = ValueNotifier(true);
        final panel = SizedBox(
          height: 300,
          child: Navigator(
            observers: [OpenDialogs.instance.observer()],
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (context) {
                WidgetsBinding.instance.addPostFrameCallback(
                  (_) => showModalBottomSheet<void>(
                    context: context,
                    builder: (context) => const Text('Sheet'),
                  ),
                );
                return const SizedBox.shrink();
              },
            ),
          ),
        );
        await open(
          tester,
          ValueListenableBuilder<bool>(
            valueListenable: showPanel,
            builder: (context, show, _) => Column(
              children: [
                if (show) panel,
                const ProtectedCoursePrompt(key: ValueKey('prompt')),
              ],
            ),
          ),
          observers: [OpenDialogs.instance.observer()],
        );
        expect(find.text('Sheet'), findsOneWidget);
        expect(find.text(managed), findsNothing);

        // The panel closes with its sheet still up: the sheet never pops.
        showPanel.value = false;
        await settle(tester);
        expect(find.text('Sheet'), findsNothing);
        expect(find.text(managed), findsOneWidget);
      },
    );

    testWidgets(
      'a queued tour is waited for, even when the one before it ends at once',
      (tester) async {
        server.mine = {...madeProtected};
        final first = [TutorialEnum.coursePlan];
        final instant = [TutorialEnum.appTour];
        final last = [TutorialEnum.openSessions];
        // A tutorial whose step is already done ends as it launches, which
        // drains the rest of the queue only on the next frame.
        tutorials.registerLauncher(TutorialEnum.appTour, () async {
          tutorials.releaseSequence(instant);
        });
        tutorials.requestSequence(first);
        tutorials.requestSequence(instant);
        tutorials.requestSequence(last);
        await open(tester, const ProtectedCoursePrompt());

        tutorials.releaseSequence(first);
        await settle(tester);
        expect(tutorials.hasActiveSequence, isTrue);
        expect(find.text(managed), findsNothing);

        tutorials.releaseSequence(last);
        await settle(tester);
        expect(find.text(managed), findsOneWidget);
      },
    );
  });

  // Whether students must share analytics to join is set when the course is
  // created and changed in the admin dashboard (admin-dash#652), so the
  // course page's settings list offers no switch for it: not for a regular
  // course, and not for a Protected one, where the server forces it on.
  testWidgets('the course page has no require-analytics row, for a regular '
      'course or a Protected one', (tester) async {
    client
        .getRoomById(adminCourse)!
        .setState(
          Event(
            type: PangeaEventTypes.courseManagement,
            content: {'protected': true},
            stateKey: '',
            senderId: '@teacher:fakeServer.notExisting',
            eventId: '\$management',
            originServerTs: DateTime.now(),
            room: client.getRoomById(adminCourse)!,
          ),
        );
    // Read as not managed by it, so Leave stays and the two lists can be
    // compared (a course that manages the student hides Leave too).
    ProtectedCourseStatusStore.instance.debugSet(
      client.userID!,
      const ProtectedCourseStatus(),
    );
    late List<String> regular, protected;
    await open(
      tester,
      Builder(
        builder: (context) {
          List<String> titles(String roomId) => courseSettingsButtons(
            context,
            SpaceDetailsController(),
            client.getRoomById(roomId)!,
          ).map((b) => b.title).toList();
          regular = titles(course);
          protected = titles(adminCourse);
          return const SizedBox.shrink();
        },
      ),
    );
    const row = 'Require analytics access to join';
    expect(regular, isNot(contains(row)));
    expect(protected, isNot(contains(row)));
    // The rest of the list is there, the same rows for both.
    expect(regular, isNotEmpty);
    expect(protected, regular);
  });

  // admin-dash#584: only the course's highest power level deletes it (the
  // Synapse module refuses anyone else), so a co-teacher beside an owner is
  // not offered Delete.
  testWidgets('Delete in the settings rows needs the highest level', (
    tester,
  ) async {
    await open(tester, const SizedBox.shrink());
    final context = tester.element(find.byType(Scaffold));
    final room = client.getRoomById(adminCourse)!;
    bool deleteEnabled(Map<String, int> users) {
      room.setState(
        Event(
          type: EventTypes.RoomPowerLevels,
          content: {'users': users, 'users_default': 0},
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$levels${users.length}${users.values.join()}',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      return courseSettingsButtons(
        context,
        SpaceDetailsController(),
        room,
      ).singleWhere((b) => b.title == 'Delete').enabled;
    }

    const owner = '@owner:fakeServer.notExisting';
    expect(deleteEnabled({client.userID!: 100, owner: 150}), isFalse);
    expect(deleteEnabled({client.userID!: 150, owner: 100}), isTrue);
    // A course with no owner: its admins share the top level.
    expect(deleteEnabled({client.userID!: 100, owner: 100}), isTrue);
  });

  // A managed student cannot leave the course that manages them, so neither
  // place that offers Leave on a course shows it there
  // (managed-accounts.instructions.md). The student is a member of [course],
  // not its admin.
  group('Leave on a course that manages the student', () {
    setUp(() {
      final room = client.getRoomById(course)!;
      room.setState(
        Event(
          type: PangeaEventTypes.courseManagement,
          content: {'protected': true},
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$management',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
    });

    void managedBy(List<String> courses) => ProtectedCourseStatusStore.instance
        .debugSet(client.userID!, ProtectedCourseStatus(managedBy: courses));

    testWidgets('is not in the settings rows', (tester) async {
      await open(tester, const SizedBox.shrink());
      final context = tester.element(find.byType(Scaffold));
      List<String> titles() => courseSettingsButtons(
        context,
        SpaceDetailsController(),
        client.getRoomById(course)!,
      ).map((b) => b.title).toList();

      managedBy([course]);
      expect(titles(), isNot(contains('Leave')));
      managedBy([]);
      expect(titles(), contains('Leave'));
    });

    testWidgets('is not in the menu', (tester) async {
      await open(tester, const SizedBox.shrink());
      final context = tester.element(find.byType(Scaffold));
      Set<ChatContextAction> actions() =>
          chatContextMenuItems(
                context,
                room: client.getRoomById(course)!,
                source: ChatMenuSource.chatList,
              )
              .whereType<PopupMenuItem<ChatContextAction>>()
              .map((item) => item.value!)
              .toSet();

      managedBy([course]);
      expect(actions(), isNot(contains(ChatContextAction.leave)));
      managedBy([]);
      expect(actions(), contains(ChatContextAction.leave));
    });

    testWidgets('the settings rows follow the status as it arrives', (
      tester,
    ) async {
      await open(
        tester,
        CourseSettingsButtonsBuilder(
          controller: SpaceDetailsController(),
          room: client.getRoomById(course)!,
          builder: (context, buttons) => Column(
            children: [for (final button in buttons) Text(button.title)],
          ),
        ),
      );
      // Not read yet: a Protected course's member is taken to be managed.
      expect(find.text('Leave'), findsNothing);

      managedBy([]);
      await tester.pump();
      expect(find.text('Leave'), findsOneWidget);

      managedBy([course]);
      await tester.pump();
      expect(find.text('Leave'), findsNothing);
    });
  });

  testWidgets('Managed by names each managing course, not one it admins', (
    tester,
  ) async {
    server.mine = {
      'courses': [
        {'room_id': course, 'admin': false},
        {'room_id': adminCourse, 'admin': true},
      ],
    };
    await openRouted(tester, const ManagedByTiles());
    expect(find.text('Managed by Spanish 2'), findsOneWidget);
    expect(find.textContaining('French 1'), findsNothing);
  });

  testWidgets('tapping Managed by opens its settings page, room id intact', (
    tester,
  ) async {
    server.mine = {
      'courses': [
        {'room_id': course, 'admin': false},
      ],
    };
    final router = await openRouted(tester, const ManagedByTiles());
    await tap(tester, 'Managed by Spanish 2');
    final uri = router.routeInformationProvider.value.uri;
    final page = parseOpenPanels(
      uri,
    ).right.whereType<SettingsPagePanelToken>().single;
    expect(page.param?.subpage, 'security/managed');
    // Back returns to Security, not to the Settings menu.
    expect(page.param?.isPushed, isTrue);
    expect(page.param?.poppedParam?.subpage, 'security');
    expect(page.param?.roomId, course);
    expect(WorkspaceNav.openManagedRoomId(uri), course);
  });

  testWidgets('the Managed by page shows the course controls read-only', (
    tester,
  ) async {
    server.mine = {
      'courses': [
        {
          'room_id': course,
          'admin': false,
          'management': {
            'in_course': {'dms': true, 'calls': false, 'other_courses': true},
            'outside': {'dms': false, 'calls': true, 'other_courses': false},
          },
        },
      ],
    };
    await openRouted(
      tester,
      ManagedByPage(roomId: course, closeButton: const CloseButton()),
    );
    expect(find.text('Managed by Spanish 2'), findsOneWidget);
    final switches = tester
        .widgetList<SwitchListTile>(find.byType(SwitchListTile))
        .toList();
    expect(switches.map((s) => s.value), [
      true,
      false,
      true,
      false,
      true,
      false,
    ]);
    expect(switches.every((s) => s.onChanged == null), isTrue);
  });

  testWidgets('the Managed by page for an unknown course does not crash', (
    tester,
  ) async {
    server.mine = {'courses': []};
    await openRouted(
      tester,
      ManagedByPage(
        roomId: '!gone:fakeServer.notExisting',
        closeButton: const CloseButton(),
      ),
    );
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.text('Managed by Course'), findsOneWidget);
  });

  group('Ask to graduate', () {
    const managedByCourse = {
      'courses': [
        {'room_id': course, 'admin': false},
      ],
    };
    const ask = 'Ask to graduate';

    /// The support chat, already there: starting one waits on a sync the
    /// fake homeserver never sends.
    const supportChat = '!support:fakeServer.notExisting';
    void haveSupportChat() {
      client.rooms.add(
        Room(id: supportChat, client: client, membership: Membership.join),
      );
      client.accountData['m.direct'] = BasicEvent(
        type: 'm.direct',
        content: {
          Environment.supportUserId: [supportChat],
        },
      );
    }

    /// Settings open over the support chat, as after opening settings from
    /// the chat's header: what [openRouted] leaves in the address after a tap.
    Future<Uri> askOverOpenChat(WidgetTester tester, Size screen) async {
      tester.view.physicalSize = screen;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      server.mine = managedByCourse;
      haveSupportChat();
      final router = await openRouted(
        tester,
        ManagedByPage(roomId: course, closeButton: const CloseButton()),
      );
      final chatOpen = WorkspaceNav.openRoomById(Uri.parse('/'), supportChat);
      router.go(
        WorkspaceNav.openSettings(
          Uri.parse(chatOpen),
          page: SettingsTokenParam.managedPage,
          roomId: course,
        ),
      );
      await settle(tester);
      await tap(tester, ask);
      ComposerDraftOffers.instance.take(supportChat);
      return router.routeInformationProvider.value.uri;
    }

    testWidgets('opens the support chat with a request naming the course', (
      tester,
    ) async {
      server.mine = managedByCourse;
      haveSupportChat();
      final router = await openRouted(
        tester,
        ManagedByPage(roomId: course, closeButton: const CloseButton()),
      );
      await tap(tester, ask);

      // The panel token carries a home room's id without its server name.
      final opened = parseOpenPanels(
        router.routeInformationProvider.value.uri,
      ).left.whereType<RoomPanelToken>().single.param!.id;
      expect(supportChat, startsWith(opened));
      expect(client.getRoomById(supportChat)?.isSupportDM, isTrue);
      // Left for the student to send: nothing was sent for them.
      expect(
        ComposerDraftOffers.instance.take(supportChat),
        'I would like to graduate from Spanish 2.',
      );
    });

    testWidgets('on a phone, settings close so the open chat shows', (
      tester,
    ) async {
      final panels = parseOpenPanels(
        await askOverOpenChat(tester, const Size(390, 844)),
      );
      expect(panels.left.whereType<RoomPanelToken>(), hasLength(1));
      expect(panels.right, isEmpty);
    });

    testWidgets('on a wide screen, settings stay beside the chat', (
      tester,
    ) async {
      final panels = parseOpenPanels(
        await askOverOpenChat(tester, const Size(1400, 900)),
      );
      expect(panels.left.whereType<RoomPanelToken>(), hasLength(1));
      expect(panels.right.whereType<SettingsPagePanelToken>(), hasLength(1));
    });

    testWidgets('waits for a name: the request has to say which course', (
      tester,
    ) async {
      // A course the student was removed from still manages them, and its
      // preview fails here.
      const left = '!left:fakeServer.notExisting';
      server.mine = {
        'courses': [
          {'room_id': left, 'admin': false},
        ],
      };
      await openRouted(
        tester,
        ManagedByPage(roomId: left, closeButton: const CloseButton()),
      );
      expect(find.text('Managed by Course'), findsOneWidget);
      expect(find.text(ask), findsNothing);
    });

    testWidgets('is not offered by a course that does not manage the account', (
      tester,
    ) async {
      server.mine = {
        'courses': [
          {'room_id': adminCourse, 'admin': true},
        ],
      };
      await openRouted(
        tester,
        ManagedByPage(roomId: adminCourse, closeButton: const CloseButton()),
      );
      expect(find.text(ask), findsNothing);
    });

    testWidgets('is not offered to a student who blocked support', (
      tester,
    ) async {
      server.mine = managedByCourse;
      client.accountData['m.ignored_user_list'] = BasicEvent(
        type: 'm.ignored_user_list',
        content: {
          'ignored_users': {Environment.supportUserId: <String, Object?>{}},
        },
      );
      await openRouted(
        tester,
        ManagedByPage(roomId: course, closeButton: const CloseButton()),
      );
      expect(client.ignoredUsers, contains(Environment.supportUserId));
      expect(find.text(ask), findsNothing);
    });
  });

  test('a refused knock-approved join reaches the caller\'s dialog', () async {
    server.refuseJoins = 'outside.other_courses';
    final room = Room(
      id: '!other:fakeServer.notExisting',
      client: client,
      membership: Membership.invite,
    );
    client.rooms.add(room);
    await expectLater(
      room.joinKnockedRoom(),
      throwsA(
        isA<MatrixException>().having(
          (e) => e.raw['org.pangea.control'],
          'control',
          'outside.other_courses',
        ),
      ),
    );
  });

  testWidgets('a refused class-code join says why, through the real call', (
    tester,
  ) async {
    late BuildContext context;
    await open(
      tester,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    server.refuseCode = 'outside.other_courses';
    final result = (await tester.runAsync(
      () => SpaceCodeController.joinSpaceWithCode(
        'abc1234',
        client: client,
        showLoading: false,
      ),
    ))!;
    expect(result.isError, isTrue);
    expect(
      SpaceCodeController.joinErrorMessage(context, result.asError!.error),
      'Joining other courses is turned off.',
    );
  });

  group('whose teacher refused', () {
    // A student managed by two courses, refused by the other person's.
    setUp(() {
      ProtectedCourseStatusStore.instance.debugSet(
        client.userID!,
        const ProtectedCourseStatus(managedBy: [course]),
      );
    });

    Future<String> joinRefused(WidgetTester tester, String? by) async {
      late BuildContext context;
      await open(
        tester,
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      server
        ..refuseCode = 'outside.dms'
        ..refuseCodeBy = by;
      final result = (await tester.runAsync(
        () => SpaceCodeController.joinSpaceWithCode(
          'abc1234',
          client: client,
          showLoading: false,
        ),
      ))!;
      return SpaceCodeController.joinErrorMessage(
        context,
        result.asError!.error,
      );
    }

    testWidgets('them: the other person\'s teacher, though managed too', (
      tester,
    ) async {
      expect(
        await joinRefused(tester, 'them'),
        "Messages are turned off for this person.",
      );
    });

    testWidgets('you: their own teacher', (tester) async {
      ProtectedCourseStatusStore.instance.debugSet(
        client.userID!,
        const ProtectedCourseStatus(),
      );
      expect(
        await joinRefused(tester, 'you'),
        'Messages outside this course are turned off.',
      );
    });

    testWidgets('not said: their own management decides', (tester) async {
      expect(
        await joinRefused(tester, null),
        'Messages outside this course are turned off.',
      );
    });
  });

  testWidgets('someone no course manages reads the other person\'s teacher', (
    tester,
  ) async {
    late BuildContext context;
    server.mine = {'courses': [], 'graduations': [], 'made_protected': []};
    await open(
      tester,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    await tester.runAsync(
      () => ProtectedCourseStatusStore.instance.refresh(client),
    );
    expect(
      _refusal('outside.dms').toLocalizedString(context),
      "Messages are turned off for this person.",
    );
    expect(
      callFailureLine(
        L10n.of(context),
        _refusal('outside.calls'),
        viewer: client.userID,
      ),
      "Calls are turned off for this person.",
    );
  });

  void syncCourseChangeFor(String roomId) => client.onSync.add(
    SyncUpdate(
      nextBatch: 'next',
      rooms: RoomsUpdate(
        join: {
          roomId: JoinedRoomUpdate(
            timeline: TimelineUpdate(
              events: [
                MatrixEvent(
                  type: 'pangea.course_management',
                  content: const {'protected': true},
                  senderId: '@teacher:fakeServer.notExisting',
                  eventId: '\$management',
                  originServerTs: DateTime.now(),
                  stateKey: '',
                ),
              ],
            ),
          ),
        },
      ),
    ),
  );

  group('live', () {
    void syncCourseChange() => client.onSync.add(
      SyncUpdate(
        nextBatch: 'next',
        rooms: RoomsUpdate(
          join: {
            course: JoinedRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    type: 'pangea.course_management',
                    content: const {'protected': true},
                    senderId: '@teacher:fakeServer.notExisting',
                    eventId: '\$protected',
                    originServerTs: DateTime.now(),
                    stateKey: '',
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );

    testWidgets('a course turning Protected tells without reopening the app', (
      tester,
    ) async {
      server.mine = {'courses': [], 'graduations': [], 'made_protected': []};
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(managed), findsNothing);

      server.mine = {...madeProtected};
      syncCourseChange();
      await settle(tester);
      expect(find.text(managed), findsOneWidget);
    });

    testWidgets('a notice that arrives while a read is out is not lost', (
      tester,
    ) async {
      server.mine = {'courses': [], 'graduations': [], 'made_protected': []};
      await open(tester, const ProtectedCoursePrompt());
      final hold = server.holdMine = Completer<void>();
      syncCourseChange();
      await settle(tester);
      // The course turns Protected while that read is still out.
      server.mine = {...madeProtected};
      syncCourseChange();
      await settle(tester);
      server.holdMine = null;
      hold.complete();
      await settle(tester);
      expect(find.text(managed), findsOneWidget);
    });

    testWidgets('an unrelated sync reads nothing', (tester) async {
      server.mine = {'courses': [], 'graduations': [], 'made_protected': []};
      await open(tester, const ProtectedCoursePrompt());
      final reads = server.mineReads;
      client.onSync.add(SyncUpdate(nextBatch: 'next'));
      await settle(tester);
      expect(server.mineReads, reads);
    });

    testWidgets('Managed by shows a read made before settings opened', (
      tester,
    ) async {
      server.mine = {
        'courses': [
          {'room_id': course, 'admin': false},
        ],
      };
      await tester.runAsync(
        () => ProtectedCourseStatusStore.instance.refresh(client),
      );
      await openRouted(tester, const ManagedByTiles());
      expect(find.text('Managed by Spanish 2'), findsOneWidget);
    });

    testWidgets('a notice read elsewhere while waiting is not shown', (
      tester,
    ) async {
      final tour = [TutorialEnum.appTour];
      tutorials.requestSequence(tour);
      server.mine = {...madeProtected};
      await open(tester, const ProtectedCoursePrompt());
      server.mine = {
        'courses': [
          {'room_id': course, 'admin': false},
        ],
      };
      syncCourseChange();
      await settle(tester);
      tutorials.releaseSequence(tour);
      await settle(tester);
      expect(find.text(managed), findsNothing);
    });

    testWidgets('a graduation seen elsewhere while waiting is not shown', (
      tester,
    ) async {
      final tour = [TutorialEnum.appTour];
      tutorials.requestSequence(tour);
      server.mine = {
        'graduations': [
          {'room_id': course, 'graduated_by': '@t:x', 'graduated_at_ms': 1},
        ],
      };
      await open(tester, const ProtectedCoursePrompt());
      server.mine = {'courses': [], 'graduations': [], 'made_protected': []};
      syncCourseChange();
      await settle(tester);
      tutorials.releaseSequence(tour);
      await settle(tester);
      expect(find.text(graduated), findsNothing);
    });

    testWidgets('Managed by follows the latest read', (tester) async {
      server.mine = {'courses': []};
      await openRouted(tester, const ManagedByTiles());
      expect(find.textContaining('Managed by'), findsNothing);

      server.mine = {
        'courses': [
          {'room_id': course, 'admin': false},
        ],
      };
      await tester.runAsync(
        () => ProtectedCourseStatusStore.instance.refresh(client),
      );
      await settle(tester);
      expect(find.text('Managed by Spanish 2'), findsOneWidget);
    });
  });

  test('a session with others is refused where the controls keep it out', () {
    void plan(String roomId) {
      final room = client.getRoomById(roomId)!;
      room.setState(
        Event(
          type: PangeaEventTypes.coursePlan,
          content: {'uuid': 'plan-$roomId'},
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$plan$roomId',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
    }

    void controls({required bool courseChats, required bool otherCourses}) =>
        ProtectedCourseStatusStore.instance.debugSet(
          client.userID!,
          ProtectedCourseStatus.fromJson({
            'courses': [
              {
                'room_id': course,
                'admin': false,
                'management': {
                  'in_course': {
                    'other_courses': courseChats,
                    'dms': true,
                    'calls': true,
                  },
                  'outside': {
                    'other_courses': otherCourses,
                    'dms': false,
                    'calls': false,
                  },
                },
              },
            ],
          }),
        );

    plan(course);
    // Another course, one that does not manage the account.
    plan(adminCourse);
    final own = client.getRoomById(course)!;
    final other = client.getRoomById(adminCourse)!;

    controls(courseChats: false, otherCourses: false);
    expect(own.sessionRefusal?.control, 'in_course.other_courses');
    expect(other.sessionRefusal?.control, 'outside.other_courses');

    controls(courseChats: true, otherCourses: true);
    expect(own.sessionRefusal, isNull);
    expect(other.sessionRefusal, isNull);
  });

  test(
    'a session with Pangea Bot is refused only in a course it cannot join',
    () {
      void plan(String roomId) {
        final room = client.getRoomById(roomId)!;
        room.setState(
          Event(
            type: PangeaEventTypes.coursePlan,
            content: {'uuid': 'plan-$roomId'},
            stateKey: '',
            senderId: '@teacher:fakeServer.notExisting',
            eventId: '\$plan$roomId',
            originServerTs: DateTime.now(),
            room: room,
          ),
        );
      }

      void controls({required bool courseChats, required bool otherCourses}) =>
          ProtectedCourseStatusStore.instance.debugSet(
            client.userID!,
            ProtectedCourseStatus.fromJson({
              'courses': [
                {
                  'room_id': course,
                  'admin': false,
                  'management': {
                    'in_course': {
                      'other_courses': courseChats,
                      'dms': true,
                      'calls': true,
                    },
                    'outside': {
                      'other_courses': otherCourses,
                      'dms': false,
                      'calls': false,
                    },
                  },
                },
              ],
            }),
          );

      plan(course);
      plan(adminCourse);
      final own = client.getRoomById(course)!;
      final other = client.getRoomById(adminCourse)!;

      // The managing course always lists its own sessions; another course
      // cannot list one while its outside control is off (#612).
      controls(courseChats: false, otherCourses: false);
      expect(own.courseLinkRefusal, isNull);
      expect(other.courseLinkRefusal?.control, 'outside.other_courses');

      controls(courseChats: false, otherCourses: true);
      expect(own.courseLinkRefusal, isNull);
      expect(other.courseLinkRefusal, isNull);
    },
  );

  testWidgets(
    'course chats off: a session shows the refusal, not a Join button',
    (tester) async {
      final room = client.getRoomById(course)!;
      room.setState(
        Event(
          type: PangeaEventTypes.coursePlan,
          content: {'uuid': 'plan-1'},
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$plan',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      ProtectedCourseStatusStore.instance.debugSet(
        client.userID!,
        ProtectedCourseStatus.fromJson({
          'courses': [
            {
              'room_id': course,
              'admin': false,
              'management': {
                'in_course': {
                  'other_courses': false,
                  'dms': true,
                  'calls': true,
                },
                'outside': {
                  'other_courses': false,
                  'dms': false,
                  'calls': false,
                },
              },
            },
          ],
        }),
      );
      final session = ExtendedSpaceRoomsChunk(
        chunk: SpaceRoomsChunk$2(
          guestCanJoin: false,
          numJoinedMembers: 1,
          roomId: '!session:fakeServer.notExisting',
          worldReadable: false,
          childrenState: const [],
        ),
        assignedRoles: const [],
        activity: ActivityPlanModel(
          req: ActivityPlanRequest(
            topic: '',
            mode: '',
            objective: '',
            media: MediaEnum.nan,
            cefrLevel: LanguageLevelTypeEnum.a2,
            languageOfInstructions: 'en',
            targetLanguage: 'es',
            numberOfParticipants: 2,
          ),
          title: 'Order a coffee',
          learningObjective: '',
          instructions: '',
          vocab: const [],
          activityId: 'activity-1',
          roles: const {},
        ),
      );
      await open(
        tester,
        ActivityTemplateChatListItem(
          space: room,
          sessions: [session],
          joinActivity: (_) {},
        ),
      );
      expect(
        find.text('Course chats and sessions are turned off.'),
        findsOneWidget,
      );
      expect(find.widgetWithText(ElevatedButton, 'Join'), findsNothing);
      // The activity image's loader leaves a timer; let it run out.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 10));
    },
  );

  group('course chats turned off', () {
    const notice =
        "Course chats are turned off. They're locked until they are turned on "
        'again or you graduate.';
    const chatA = '!chatA:fakeServer.notExisting';
    const chatB = '!chatB:fakeServer.notExisting';

    Map<String, Object?> controls({required bool courseChats}) => {
      'courses': [
        {'room_id': course, 'admin': false},
      ],
      'controls': {
        'in_course': {'other_courses': courseChats},
      },
    };

    void takenOut(String roomId) => client.onSync.add(
      SyncUpdate(
        nextBatch: 'next',
        rooms: RoomsUpdate(
          leave: {
            roomId: LeftRoomUpdate(
              timeline: TimelineUpdate(
                events: [
                  MatrixEvent(
                    type: EventTypes.RoomMember,
                    content: const {
                      'membership': 'leave',
                      'org.pangea.removed_by': 'in_course.other_courses',
                    },
                    senderId: client.userID!,
                    eventId: '\$leave$roomId',
                    originServerTs: DateTime.now(),
                    stateKey: client.userID,
                  ),
                ],
              ),
            ),
          },
        ),
      ),
    );

    setUp(() async {
      await GetStorage.init('protected_courses');
      await GetStorage('protected_courses').erase();
    });

    testWidgets('told once per turn-off, and again after a turn-on', (
      tester,
    ) async {
      server.mine = controls(courseChats: true);
      await open(tester, const ProtectedCoursePrompt());

      server.mine = controls(courseChats: false);
      takenOut(chatA);
      takenOut(chatB);
      await settle(tester);
      expect(find.text(notice), findsOneWidget);
      await tap(tester, 'Close');
      expect(find.text(notice), findsNothing);

      // Another room of the same turn-off.
      takenOut(chatA);
      await settle(tester);
      expect(find.text(notice), findsNothing);

      // Turned on, then off again.
      server.mine = controls(courseChats: true);
      syncCourseChangeFor(course);
      await settle(tester);
      server.mine = controls(courseChats: false);
      takenOut(chatB);
      await settle(tester);
      expect(find.text(notice), findsOneWidget);
    });

    testWidgets('a turn-off while the app was closed is told on open', (
      tester,
    ) async {
      server.mine = controls(courseChats: false);
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(notice), findsOneWidget);
    });

    testWidgets('not marked told while waiting behind a tutorial', (
      tester,
    ) async {
      final tour = [TutorialEnum.appTour];
      tutorials.requestSequence(tour);
      server.mine = controls(courseChats: false);
      await open(tester, const ProtectedCoursePrompt());
      expect(find.text(notice), findsNothing);
      expect(
        await tester.runAsync(() => CourseChatsNoticeRepo.told(client.userID!)),
        isFalse,
      );
    });

    testWidgets('told once even when several reads queued it', (tester) async {
      final tour = [TutorialEnum.appTour];
      tutorials.requestSequence(tour);
      server.mine = controls(courseChats: false);
      await open(tester, const ProtectedCoursePrompt());
      takenOut(chatA);
      await settle(tester);

      tutorials.releaseSequence(tour);
      await settle(tester);
      expect(find.text(notice), findsOneWidget);
      await tap(tester, 'Close');
      expect(find.text(notice), findsNothing);
    });

    testWidgets('not told when chats are back on before it could open', (
      tester,
    ) async {
      final tour = [TutorialEnum.appTour];
      tutorials.requestSequence(tour);
      server.mine = controls(courseChats: false);
      await open(tester, const ProtectedCoursePrompt());

      server.mine = controls(courseChats: true);
      syncCourseChangeFor(course);
      await settle(tester);
      tutorials.releaseSequence(tour);
      await settle(tester);
      expect(find.text(notice), findsNothing);
      expect(
        await tester.runAsync(() => CourseChatsNoticeRepo.told(client.userID!)),
        isFalse,
      );
    });

    testWidgets('not told again on the next launch', (tester) async {
      server.mine = controls(courseChats: false);
      await open(tester, const ProtectedCoursePrompt());
      takenOut(chatA);
      await settle(tester);
      await tap(tester, 'Close');

      await tester.pumpWidget(const SizedBox());
      await open(tester, const ProtectedCoursePrompt());
      takenOut(chatB);
      await settle(tester);
      expect(find.text(notice), findsNothing);
    });
  });

  testWidgets('a refusal reads as the teacher\'s control where it surfaces', (
    tester,
  ) async {
    late BuildContext context;
    await open(
      tester,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    const courses = 'Joining other courses is turned off.';
    expect(
      SpaceCodeController.joinErrorMessage(
        context,
        _refusal('outside.other_courses'),
      ),
      courses,
    );
    expect(
      _refusal('outside.dms').toLocalizedString(context),
      'Messages outside this course are turned off.',
    );
    expect(
      callFailureLine(L10n.of(context), _refusal('outside.calls')),
      'Calls outside this course are turned off.',
    );
    expect(
      _refusal('unavailable').toLocalizedString(context),
      "This isn't available right now, try again later.",
    );
  });

  testWidgets('Managed by sits under Settings, Security', (tester) async {
    server.mine = {
      'courses': [
        {'room_id': course, 'admin': false},
      ],
    };
    await openRouted(tester, const SettingsSecurity());
    expect(find.text('Managed by Spanish 2'), findsOneWidget);
  });

  testWidgets('Security shows nothing for a student no course manages', (
    tester,
  ) async {
    server.mine = {'courses': []};
    await openRouted(tester, const SettingsSecurity());
    expect(find.textContaining('Managed by'), findsNothing);
  });

  testWidgets(
    'a refusal names the teacher who set the control, from the course state',
    (tester) async {
      final room = client.getRoomById(course)!;
      room.setState(
        Event(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': 'Ms Lee'},
          stateKey: '@lee:fakeServer.notExisting',
          senderId: '@lee:fakeServer.notExisting',
          eventId: '\$lee',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      room.setState(
        Event(
          type: PangeaEventTypes.courseManagement,
          content: {'protected': true},
          stateKey: '',
          senderId: '@lee:fakeServer.notExisting',
          eventId: '\$pl',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      server.mine = {
        'courses': [
          {
            'room_id': course,
            'admin': false,
            'management': {
              'outside': {'dms': false},
            },
          },
        ],
      };
      late BuildContext context;
      await open(
        tester,
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      await tester.runAsync(
        () => ProtectedCourseStatusStore.instance.refresh(client),
      );
      expect(
        _refusal('outside.dms', by: 'you').toLocalizedString(context),
        'Messages outside this course are turned off. Set by Ms Lee.',
      );
    },
  );

  testWidgets('a server in-course refusal names who set the rooms course', (
    tester,
  ) async {
    void setBy(String roomId, String userId, String name) {
      final room = client.getRoomById(roomId)!;
      room.setState(
        Event(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          stateKey: userId,
          senderId: userId,
          eventId: '\$m$userId',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      room.setState(
        Event(
          type: PangeaEventTypes.courseManagement,
          content: {'protected': true},
          stateKey: '',
          senderId: userId,
          eventId: '\$pl$userId',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
    }

    setBy(course, '@lee:fakeServer.notExisting', 'Ms Lee');
    setBy(adminCourse, '@ortiz:fakeServer.notExisting', 'Mr Ortiz');
    Map<String, Object?> managing(String roomId) => {
      'room_id': roomId,
      'admin': false,
      'management': {
        'in_course': {'dms': false},
      },
    };
    server.mine = {
      'courses': [managing(course), managing(adminCourse)],
    };
    late BuildContext context;
    await open(
      tester,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    await tester.runAsync(
      () => ProtectedCourseStatusStore.instance.refresh(client),
    );
    // The server's own M_FORBIDDEN, read with the course that owns the room.
    String say(Set<String> owners) => ProtectedRefusal.fromError(
      _refusal('in_course.dms', by: 'you'),
      courseIds: owners,
    )!.message(L10n.of(context), viewer: client.userID);
    expect(say({course}), 'Messages are turned off. Set by Ms Lee.');
    expect(say({adminCourse}), 'Messages are turned off. Set by Mr Ortiz.');
    // No room context: unnamed rather than the wrong teacher.
    expect(say({}), 'Messages are turned off.');
    // A refusal that does not say it is the viewer's own course's (control_by
    // missing, or the other person's) never names the viewer's teacher.
    for (final by in [null, 'them']) {
      final other = ProtectedRefusal.fromError(
        _refusal('in_course.dms', by: by),
        courseIds: {course},
      )!.message(L10n.of(context), viewer: client.userID);
      expect(other, isNot(contains('Set by')));
    }
  });

  testWidgets('an in-course refusal names only the teacher of its own course', (
    tester,
  ) async {
    void setBy(String roomId, String userId, String name) {
      final room = client.getRoomById(roomId)!;
      room.setState(
        Event(
          type: EventTypes.RoomMember,
          content: {'membership': 'join', 'displayname': name},
          stateKey: userId,
          senderId: userId,
          eventId: '\$m$userId',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
      room.setState(
        Event(
          type: PangeaEventTypes.courseManagement,
          content: {'protected': true},
          stateKey: '',
          senderId: userId,
          eventId: '\$pl$userId',
          originServerTs: DateTime.now(),
          room: room,
        ),
      );
    }

    setBy(course, '@lee:fakeServer.notExisting', 'Ms Lee');
    setBy(adminCourse, '@ortiz:fakeServer.notExisting', 'Mr Ortiz');
    Map<String, Object?> managing(String roomId) => {
      'room_id': roomId,
      'admin': false,
      'management': {
        'in_course': {'dms': false},
      },
    };
    server.mine = {
      'courses': [managing(course), managing(adminCourse)],
    };
    late BuildContext context;
    await open(
      tester,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    await tester.runAsync(
      () => ProtectedCourseStatusStore.instance.refresh(client),
    );
    String say(Set<String> owners) => ProtectedRefusal(
      'in_course.dms',
      controlBy: 'you',
      courseIds: owners,
    ).message(L10n.of(context), viewer: client.userID);
    expect(say({course}), 'Messages are turned off. Set by Ms Lee.');
    expect(say({adminCourse}), 'Messages are turned off. Set by Mr Ortiz.');
    // The course is not known: no teacher is named rather than the wrong one.
    expect(say({}), 'Messages are turned off.');
  });

  testWidgets('a course with no known setter is not named', (tester) async {
    server.mine = {
      'courses': [
        {
          'room_id': course,
          'admin': false,
          'management': {
            'outside': {'dms': false},
          },
        },
      ],
    };
    late BuildContext context;
    await open(
      tester,
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    await tester.runAsync(
      () => ProtectedCourseStatusStore.instance.refresh(client),
    );
    expect(
      _refusal('outside.dms').toLocalizedString(context),
      'Messages outside this course are turned off.',
    );
  });

  // A managed student who cannot join other courses, with two courses: the
  // rail shows the courses and no Courses item, and the app tour's Courses
  // step points at the first (managed-accounts.instructions.md).
  group('The rail with the Courses list hidden', () {
    void manage() => ProtectedCourseStatusStore.instance.debugSet(
      client.userID!,
      ProtectedCourseStatus.fromJson({
        'courses': [
          {'room_id': course, 'admin': false},
        ],
        'controls': {
          'outside': {'other_courses': false},
        },
      }),
    );

    Future<void> openRail(WidgetTester tester) async {
      // Wide enough for the rail: narrower screens use the phone bar.
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await openRouted(
        tester,
        Builder(
          builder: (context) => SpacesNavigationRail(
            state: GoRouterState.of(context),
            activeSpaceId: null,
            naviRailWidth: FluffyThemes.navRailWidth,
            showNavRail: true,
          ),
        ),
      );
    }

    Finder railItem(String toolTip) => find.byWidgetPredicate(
      (w) => w is NaviRailItem && w.toolTip == toolTip,
    );

    bool tourPointsAt(WidgetTester tester, String toolTip) =>
        tester.widget<NaviRailItem>(railItem(toolTip)).tutorialTargetId ==
        TutorialTargetIds.navCourses;

    // #10323: a chat is not left off the Chats item for having a course.
    testWidgets('counts an unread chat of a course on the Chats item', (
      tester,
    ) async {
      const chat = '!courseChat:fakeServer.notExisting';
      client.rooms.add(
        Room(id: chat, client: client, notificationCount: 1)..setState(
          StrippedStateEvent(
            type: EventTypes.SpaceParent,
            content: {
              'via': ['fakeServer.notExisting'],
            },
            stateKey: course,
            senderId: client.userID!,
          ),
        ),
      );
      await openRail(tester);

      expect(client.getRoomById(chat)!.firstSpaceParent?.id, course);
      expect(
        tester
            .widget<NaviRailItem>(railItem('All chats'))
            .unreadRooms
            .map((room) => room.id),
        contains(chat),
      );
    });

    testWidgets('shows the courses and no Courses item', (tester) async {
      manage();
      await openRail(tester);

      expect(railItem('Courses'), findsNothing);
      // No activity in either course: the list orders them by title.
      expect(tourPointsAt(tester, 'French 1'), isTrue);
      expect(tourPointsAt(tester, 'Spanish 2'), isFalse);
    });

    testWidgets('keeps the Courses item while an invitation waits', (
      tester,
    ) async {
      manage();
      final invited = Room(
        id: '!german:fakeServer.notExisting',
        client: client,
        membership: Membership.invite,
      );
      invited.setState(
        Event(
          type: EventTypes.RoomCreate,
          content: {'type': 'm.space'},
          stateKey: '',
          senderId: '@teacher:fakeServer.notExisting',
          eventId: '\$createGerman',
          originServerTs: DateTime.now(),
          room: invited,
        ),
      );
      client.rooms.add(invited);
      await openRail(tester);

      expect(tourPointsAt(tester, 'Courses'), isTrue);
      expect(tourPointsAt(tester, 'French 1'), isFalse);
    });

    testWidgets('follows the status as it arrives', (tester) async {
      await openRail(tester);
      expect(tourPointsAt(tester, 'Courses'), isTrue);
      final courseList = tester.state(find.byType(RovingFocusGroup));

      manage();
      await settle(tester);
      expect(railItem('Courses'), findsNothing);
      expect(tourPointsAt(tester, 'French 1'), isTrue);
      // The courses keep their places, so focus on one is not lost.
      expect(tester.state(find.byType(RovingFocusGroup)), same(courseList));
    });
  });
}
