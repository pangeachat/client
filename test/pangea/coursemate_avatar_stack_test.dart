import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:matrix/matrix.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/chat/activity_sessions/coursemate_avatar_stack_widget.dart';
import 'package:fluffychat/widgets/avatar.dart';
import 'package:fluffychat/widgets/presence_builder.dart';
import 'get_test_client.dart';

/// The coursemates on the Play with others tile (#9916): up to three
/// overlapping avatars, then a +N badge for the rest.
void main() {
  late Client client;
  late Room course;

  const avatarSize = 28.0;
  const names = ['Amy', 'Bob', 'Cat', 'Dan', 'Eve', 'Fay', 'Gus', 'Hal'];

  setUpAll(() async {
    // Avatar reads BotName.byEnvironment, which needs GetStorage
    // (path_provider-backed) and dotenv.
    TestWidgetsFlutterBinding.ensureInitialized();
    final tempDir = await Directory.systemTemp.createTemp('avatar_stack');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('env_override');
    dotenv.testLoad(mergeWith: {'BOT_NAME': '@bot:example.org'});
    // Built on the real clock: a widget test's fake clock never finishes I/O.
    client = await getTestClient();
    course = Room(id: '!course:fakeServer.notExisting', client: client);
  });

  tearDownAll(() async {
    await client.dispose();
  });

  /// [count] coursemates, none with a photo, so each shows the fallback.
  List<User> coursemates(int count) => [
    for (final name in names.take(count))
      User(
        '@${name.toLowerCase()}:fakeServer.notExisting',
        displayName: name,
        membership: Membership.join.name,
        room: course,
      ),
  ];

  Future<void> pumpStack(
    WidgetTester tester,
    List<User> coursemates, {
    double textScale = 1.0,
    double size = avatarSize,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: L10n.localizationsDelegates,
        supportedLocales: L10n.supportedLocales,
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
          child: Scaffold(
            body: Center(
              child: CoursemateAvatarStack(
                coursemates: coursemates,
                avatarSize: size,
                ringColor: Colors.purple,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The badge's circle: the one shaped decoration round its count.
  Finder badge(int hiddenCount) => find.ancestor(
    of: find.text('+$hiddenCount'),
    matching: find.byWidgetPredicate(
      (widget) => widget is Container && widget.decoration is ShapeDecoration,
    ),
  );

  testWidgets('shows three avatars, then a +N badge for the rest', (
    tester,
  ) async {
    await pumpStack(tester, coursemates(8));

    expect(find.byType(Avatar), findsNWidgets(3));
    expect(find.text('+5'), findsOneWidget);
  });

  testWidgets('shows each coursemate when there are three or fewer, with no '
      'badge', (tester) async {
    for (final count in [1, 3]) {
      await pumpStack(tester, coursemates(count));

      expect(find.byType(Avatar), findsNWidgets(count));
      expect(find.textContaining('+'), findsNothing);
    }
  });

  testWidgets('a coursemate without a photo shows their initial', (
    tester,
  ) async {
    await pumpStack(tester, coursemates(2));

    expect(find.text('A'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
  });

  testWidgets('draws nothing without coursemates', (tester) async {
    await pumpStack(tester, const []);

    expect(find.byType(Avatar), findsNothing);
    expect(tester.getSize(find.byType(CoursemateAvatarStack)), Size.zero);
  });

  testWidgets('each circle overlaps the one before it, the badge last', (
    tester,
  ) async {
    await pumpStack(tester, coursemates(4));

    final circles = [
      for (final avatar in find.byType(Avatar).evaluate())
        tester.getRect(find.byWidget(avatar.widget)),
      tester.getRect(badge(1)),
    ];
    for (var i = 1; i < circles.length; i++) {
      expect(circles[i].left, greaterThan(circles[i - 1].left));
      expect(circles[i].left, lessThan(circles[i - 1].right));
    }
  });

  testWidgets('the count shrinks into its circle with large text', (
    tester,
  ) async {
    await pumpStack(tester, coursemates(8), textScale: 3.0);

    final circle = tester.getRect(badge(5));
    final count = tester.getRect(find.text('+5'));
    final paragraph = tester.renderObject<RenderParagraph>(find.text('+5'));
    // Laid out whole, on one line, then scaled down: squeezed into the
    // circle's width instead, it would wrap and spill past the edge.
    expect(
      paragraph.size.width,
      moreOrLessEquals(paragraph.getMaxIntrinsicWidth(double.infinity)),
    );
    expect(circle.size, const Size.square(avatarSize));
    expect(circle.contains(count.topLeft), isTrue);
    expect(circle.contains(count.bottomRight - const Offset(0.1, 0.1)), isTrue);
  });

  testWidgets('an initial stays inside its circle with large text', (
    tester,
  ) async {
    await pumpStack(tester, coursemates(1), textScale: 3.0);

    // The letter's size, its scaled font size; its line box also carries the
    // theme's line height, which is space round the letter.
    final initial = tester.renderObject<RenderParagraph>(find.text('A'));
    final letterSize = initial.textScaler.scale(initial.text.style!.fontSize!);
    expect(letterSize, lessThanOrEqualTo(avatarSize));
  });

  testWidgets('draws no presence dot: it shows who is in the course, not who '
      'is online', (tester) async {
    // At web's size: Avatar draws a presence dot from 32 up.
    await pumpStack(tester, coursemates(2), size: 32.0);

    expect(find.byType(Avatar), findsNWidgets(2));
    expect(find.byType(PresenceBuilder), findsNothing);
  });

  testWidgets('screen readers skip it', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpStack(tester, coursemates(8));

    expect(find.byType(Avatar), findsNWidgets(3));
    expect(find.bySemanticsLabel('Amy'), findsNothing);
    expect(find.bySemanticsLabel('+5'), findsNothing);
    semantics.dispose();
  });
}
