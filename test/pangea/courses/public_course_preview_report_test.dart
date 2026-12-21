import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:sentry_flutter/sentry_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/features/user/user_controller.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/controllers/pangea_controller.dart';
import 'package:fluffychat/routes/courses/preview/public_course_preview.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';
import '../sentry_capture_harness.dart';

/// CLIENT-EQP / CLIENT-EQQ: a link to a course that does not exist was
/// reported twice, once as "Room summary not found" and again as "No course
/// plan found in room summary". One state is one report.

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

class _UserController implements UserController {
  @override
  String? get userL1Code => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PangeaController implements PangeaController {
  @override
  final UserController userController = _UserController();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// Answers the room preview with [rooms] (or [status] when it is not 200);
/// everything else goes to the SDK's fake server.
class _Server extends http.BaseClient {
  final http.Client _matrix = FakeMatrixApi();
  Map<String, Object?> rooms = {};
  int status = 200;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/org.pangea/room_preview')) {
      return _matrix.send(request);
    }
    return http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({'rooms': rooms}))),
      status,
      headers: {'content-type': 'application/json'},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences store;
  late SentryEventCounter sentry;
  late _Server server;
  late Client client;

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('course_preview');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(
      mergeWith: {'SYNAPSE_URL': 'https://fakeServer.notExisting'},
    );
    SharedPreferences.setMockInitialValues({});
    store = await SharedPreferences.getInstance();
    MatrixState.pangeaController = _PangeaController();
  });

  setUp(() async {
    sentry = SentryEventCounter();
    await sentry.init();
    server = _Server();
    client = await getTestClient(httpClient: server);
  });

  tearDown(() async {
    await client.dispose();
    await sentry.close();
  });

  Future<void> openPreview(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const PublicCoursePreview(
            roomID: '!nocourse:fakeServer.notExisting',
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      _TestMatrix(
        clients: [client],
        store: store,
        child: MaterialApp.router(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          routerConfig: router,
        ),
      ),
    );
    // The summary request and each report resolve on real turns of the
    // event loop, outside the test's fake clock.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(pumpEventQueue);
    }
  }

  testWidgets('a link to no course is reported once, as a warning', (
    tester,
  ) async {
    await openPreview(tester);

    expect(sentry.levels, [SentryLevel.warning]);
    final controller = tester.state<PublicCoursePreviewController>(
      find.byType(PublicCoursePreview),
    );
    expect(controller.courseNotFound, isTrue);
    expect(controller.hasError, isTrue);
  });

  testWidgets('a failed summary request is reported once, as an error', (
    tester,
  ) async {
    server.status = 500;

    await openPreview(tester);

    expect(sentry.levels, [SentryLevel.error]);
    final controller = tester.state<PublicCoursePreviewController>(
      find.byType(PublicCoursePreview),
    );
    expect(controller.courseNotFound, isFalse);
    expect(controller.hasError, isTrue);
  });
}
