import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/routes/onboarding/onboarding_account_line.dart';
import 'package:fluffychat/widgets/matrix.dart';
import '../get_test_client.dart';

class _FakeMatrixState extends MatrixState {
  _FakeMatrixState(this._client);

  final Client _client;

  @override
  // ignore: must_call_super
  void initState() {}

  @override
  Client get client => _client;
}

/// Every page before the app names the account being set up and offers a way
/// out of it, since the teacher dashboard can sign a browser in without the
/// person choosing the account (client#10026). See
/// `onboarding.instructions.md`.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Client withEmail;
  late Client withoutEmail;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    withEmail = await getTestClient();
    withoutEmail = await getTestClient(
      name: 'no_email',
      httpClient: _NoEmailApi(),
    );
  });

  tearDownAll(() async {
    await withEmail.dispose();
    await withoutEmail.dispose();
  });

  Future<L10n> pumpLine(WidgetTester tester, Client client) async {
    await tester.pumpWidget(
      Provider<MatrixState>.value(
        value: _FakeMatrixState(client),
        child: MaterialApp(
          locale: const Locale('en'),
          localizationsDelegates: L10n.localizationsDelegates,
          supportedLocales: L10n.supportedLocales,
          home: Scaffold(body: OnboardingAccountLine(client: client)),
        ),
      ),
    );
    // The localizations load before the line is built.
    await tester.pump(Duration.zero);
    await tester.pump(Duration.zero);
    return L10n.of(tester.element(find.byType(OnboardingAccountLine)));
  }

  /// The fake server's answer needs the real clock; one real wait per test,
  /// since a second `runAsync` in a test body can hang it.
  Future<void> letEmailLoad(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump(const Duration(milliseconds: 10));
    await tester.pump();
  }

  testWidgets('names the account by its email address once read', (
    tester,
  ) async {
    final l10n = await pumpLine(tester, withEmail);
    expect(find.text(l10n.signedInAs('test')), findsOneWidget);

    await letEmailLoad(tester);
    expect(find.text(l10n.signedInAs('monkey@banana.island')), findsOneWidget);

    // A later page names it by its address at once.
    await tester.pumpWidget(const SizedBox());
    await pumpLine(tester, withEmail);
    expect(find.text(l10n.signedInAs('monkey@banana.island')), findsOneWidget);
  });

  testWidgets('names an account with no email address by its username', (
    tester,
  ) async {
    final l10n = await pumpLine(tester, withoutEmail);
    await letEmailLoad(tester);
    expect(find.text(l10n.signedInAs('test')), findsOneWidget);
  });

  testWidgets('Not you? asks to log out', (tester) async {
    final l10n = await pumpLine(tester, withEmail);
    await letEmailLoad(tester);

    await tester.tap(find.widgetWithText(TextButton, l10n.notYou));
    await tester.pumpAndSettle();

    expect(find.text(l10n.areYouSureYouWantToLogout), findsOneWidget);
    await tester.tap(find.text(l10n.cancel));
    await tester.pumpAndSettle();
  });

  testWidgets('closing the question without an answer keeps the account', (
    tester,
  ) async {
    final l10n = await pumpLine(tester, withEmail);
    await letEmailLoad(tester);
    // The page's own route; each dialog over it adds one more.
    expect(find.byType(ModalBarrier), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, l10n.notYou));
    await tester.pumpAndSettle();
    expect(find.text(l10n.areYouSureYouWantToLogout), findsOneWidget);

    // A tap outside the question closes it with no answer.
    await tester.tapAt(const Offset(4, 4));
    await tester.pumpAndSettle();

    expect(find.text(l10n.areYouSureYouWantToLogout), findsNothing);
    // No logging-out dialog followed.
    expect(find.byType(ModalBarrier), findsOneWidget);
    expect(withEmail.isLogged(), isTrue);
  });

  testWidgets('at the largest text on a phone, names the account in full and '
      'keeps Not you? whole', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1.0;
    tester.platformDispatcher.textScaleFactorTestValue = 3.0;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final l10n = await pumpLine(tester, withEmail);
    await letEmailLoad(tester);

    final line = tester.getRect(find.byType(OnboardingAccountLine));
    final button = tester.getRect(find.widgetWithText(TextButton, l10n.notYou));
    expect(line.height, greaterThan(48.0));
    for (final text in [
      find.text(l10n.signedInAs('monkey@banana.island')),
      find.text(l10n.notYou),
    ]) {
      final paragraph = tester.renderObject<RenderParagraph>(text);
      // Laid out as tall as its words need, so none is cut off.
      expect(
        paragraph.size.height,
        greaterThanOrEqualTo(
          paragraph.getMaxIntrinsicHeight(paragraph.size.width) - 0.5,
        ),
      );
      expect(line.contains(tester.getRect(text).center), isTrue);
    }
    expect(button.top, greaterThanOrEqualTo(line.top));
    expect(button.bottom, lessThanOrEqualTo(line.bottom));
  });
}

/// The fake server, for an account with no email address.
class _NoEmailApi extends FakeMatrixApi {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.method == 'GET' &&
        request.url.path.endsWith('/client/v3/account/3pid')) {
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode({'threepids': []}))),
        200,
      );
    }
    return super.send(request);
  }
}
