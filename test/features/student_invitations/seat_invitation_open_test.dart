import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sentry_flutter/sentry_flutter.dart' show SentryLevel;

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/student_invitations/invitation_notice.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/features/student_invitations/pending_claims_flow.dart';
import 'package:fluffychat/features/student_invitations/student_invitation_api.dart';
import 'package:fluffychat/l10n/l10n.dart';
import 'package:fluffychat/pangea/common/network/pangea_http_exception.dart';
import 'package:fluffychat/pangea/common/utils/error_handler.dart';
import 'package:fluffychat/routes/courses/private/course_code_page.dart';
import '../../pangea/sentry_capture_harness.dart';

/// Spec amendment 2026-10-10 §1: no checkbox anywhere. After sign-in the
/// app opens the stored invitation (`POST …/student_invitations/{id}/open`,
/// body `{}`) at most once, and no email or Matrix id is put in a request
/// URL.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const inv = 'Q2xhc3NJbnZpdGUtMDAx_-';
  const homeserver = 'https://matrix.example.org';
  const prefix = '/_synapse/client/pangea/v1';
  const token = 'syt_student';

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('seat_open');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
    dotenv.testLoad(
      mergeWith: {
        'CHOREO_API': 'https://choreo.example.org',
        'SYNAPSE_URL': homeserver,
      },
    );
    await lookupL10n(const Locale('en'));
  });

  late List<http.Request> sent;
  late Map<String, http.Response Function(http.Request)> routes;
  late List<ClaimNotice> notices;
  late MockClient module;
  late bool? consentAnswer;
  late List<String?> askedAbout;
  late List<String> left;

  http.Response json(int status, Object body) => http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );

  setUp(() async {
    sent = [];
    notices = [];
    consentAnswer = null;
    askedAbout = [];
    left = [];
    routes = {
      'POST $prefix/student_invitations/$inv/open': (_) => json(200, {
        'result': 'claimed',
        'invitation_id': inv,
        'room_id': '!c:example.org',
      }),
    };
    await SpaceCodeRepo.clearPendingInvitation();
    module = MockClient((request) async {
      sent.add(request);
      final path = request.url.path;
      if (path.endsWith('/open')) {
        // The open takes a moment, so a test can look while it is in flight.
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      final handler = routes['${request.method} $path'];
      return handler == null
          ? json(404, {'errcode': 'M_NOT_FOUND'})
          : handler(request);
    });
  });

  StudentInvitationApi api() => StudentInvitationApi(
    httpClient: module,
    homeserver: Uri.parse(homeserver),
  );

  PendingClaimsFlow flow() => PendingClaimsFlow(
    api: api(),
    accessToken: token,
    notify: notices.add,
    askConsent: (roomId) async {
      askedAbout.add(roomId);
      return consentAnswer;
    },
    leaveCourse: (roomId) async => left.add(roomId),
  );

  Iterable<http.Request> calls(String path) =>
      sent.where((r) => r.url.path == '$prefix/$path');

  group('open on sign-in, at most once', () {
    test('the stored invitation is opened once with an empty body, then '
        'the entry is gone', () async {
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));

      expect(await flow().consumeInvitation(), isTrue);
      expect(await flow().consumeInvitation(), isTrue, reason: 'none left');

      final open = calls('student_invitations/$inv/open').single;
      expect(open.method, 'POST');
      expect(jsonDecode(open.body), <String, Object?>{});
      expect(open.headers['authorization'], 'Bearer $token');
      expect(SpaceCodeRepo.pendingInvitation, isNull);
      expect(notices.single.kind, ClaimNoticeKind.claimed);
    });

    for (final (body, kind) in [
      ({'result': 'pending'}, ClaimNoticeKind.pendingApproval),
      ({'result': 'pending_approval'}, ClaimNoticeKind.pendingApproval),
      ({'result': 'denied'}, ClaimNoticeKind.denied),
    ]) {
      test('"${body['result']}" is reported as $kind', () async {
        await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
        routes['POST $prefix/student_invitations/$inv/open'] = (_) =>
            json(200, {...body, 'invitation_id': inv, 'room_id': '!c'});

        await flow().consumeInvitation();

        expect(notices.single.kind, kind);
      });
    }

    // Rough edge #1 (hand test 2026-10-28): a student whose invitation went
    // to a teacher for approval was offered "Claim your trial" in
    // onboarding. The open's answer is kept so onboarding can wait instead.
    test('an open that waits for approval is remembered; a claim or a '
        'refusal clears it', () async {
      for (final (result, waiting) in [
        ('pending', true),
        ('claimed', false),
        ('pending_approval', true),
        ('denied', false),
      ]) {
        await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
        routes['POST $prefix/student_invitations/$inv/open'] = (_) => json(
          200,
          {'result': result, 'invitation_id': inv, 'room_id': '!c'},
        );

        await flow().consumeInvitation();

        expect(SpaceCodeRepo.seatApprovalPending, waiting, reason: result);
      }
    });

    test('the invitation counts as unsettled while its open is in flight, '
        'and stays so if the open fails without an answer', () async {
      await SpaceCodeRepo.setSeatApprovalPending(false);
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
      routes['POST $prefix/student_invitations/$inv/open'] = (_) =>
          json(500, {'errcode': 'M_UNKNOWN'});

      final opening = flow().consumeInvitation();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(SpaceCodeRepo.pendingInvitation, isNull);
      expect(SpaceCodeRepo.seatInvitationWaiting, isTrue);
      await opening;

      expect(SpaceCodeRepo.seatInvitationWaiting, isTrue);
    });

    test('a gone invitation is reported plainly and not retried', () async {
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
      routes.remove('POST $prefix/student_invitations/$inv/open');

      await flow().consumeInvitation();
      await flow().consumeInvitation();

      expect(calls('student_invitations/$inv/open'), hasLength(1));
      expect(notices.single.kind, ClaimNoticeKind.notLive);
    });
  });

  // An existing account invited to a Protected course is asked before the
  // course manages it (managed-accounts.instructions.md, client#9997).
  group('a Protected course asks an existing account first', () {
    setUp(() async {
      await SpaceCodeRepo.setSeatApprovalPending(false);
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
      routes['POST $prefix/student_invitations/$inv/open'] = (request) =>
          jsonDecode(request.body)['consent'] == true
          ? json(200, {
              'result': 'claimed',
              'invitation_id': inv,
              'room_id': '!c',
            })
          : json(200, {
              'result': 'needs_consent',
              'invitation_id': inv,
              'room_id': '!c',
            });
    });

    test('accepting opens it again with consent and claims', () async {
      consentAnswer = true;

      expect(await flow().consumeInvitation(), isTrue);

      expect(askedAbout, ['!c']);
      final opens = calls('student_invitations/$inv/open').toList();
      expect(opens.map((r) => jsonDecode(r.body)), [
        <String, Object?>{},
        {'consent': true},
      ]);
      expect(notices.single.kind, ClaimNoticeKind.claimed);
      expect(left, isEmpty);
      expect(SpaceCodeRepo.seatApprovalPending, isFalse);
    });

    test('accepting with another address waits for approval', () async {
      consentAnswer = true;
      routes['POST $prefix/student_invitations/$inv/open'] = (request) =>
          json(200, {
            'result': jsonDecode(request.body)['consent'] == true
                ? 'pending'
                : 'needs_consent',
            'invitation_id': inv,
            'room_id': '!c',
          });

      await flow().consumeInvitation();

      expect(notices.single.kind, ClaimNoticeKind.pendingApproval);
      expect(SpaceCodeRepo.seatApprovalPending, isTrue);
    });

    test('declining leaves the course, shows no failure and does not hold '
        'back the trial', () async {
      consentAnswer = false;

      expect(
        await flow().consumeInvitation(),
        isFalse,
        reason: 'the link must not join by code after a decline',
      );

      expect(calls('student_invitations/$inv/open'), hasLength(1));
      expect(left, ['!c']);
      expect(notices, isEmpty);
      expect(SpaceCodeRepo.seatApprovalPending, isFalse);
    });

    test('closing the question without an answer joins nothing', () async {
      consentAnswer = null;

      expect(await flow().consumeInvitation(), isFalse);

      expect(calls('student_invitations/$inv/open'), hasLength(1));
      expect(left, isEmpty);
      expect(notices, isEmpty);
      expect(SpaceCodeRepo.seatApprovalPending, isFalse);
    });

    test('the invitation stays stored while the question is open, so a '
        'reload asks again', () async {
      PendingInvitation? storedWhileAsked;
      final asking = PendingClaimsFlow(
        api: api(),
        accessToken: token,
        notify: notices.add,
        askConsent: (_) async {
          storedWhileAsked = SpaceCodeRepo.pendingInvitation;
          return false;
        },
        leaveCourse: (roomId) async => left.add(roomId),
      );

      await asking.consumeInvitation();

      expect(storedWhileAsked?.invitationId, inv);
      expect(SpaceCodeRepo.pendingInvitation, isNull);
    });

    test(
      'a question that fails to show never lets the code join run',
      () async {
        final failing = PendingClaimsFlow(
          api: api(),
          accessToken: token,
          notify: notices.add,
          askConsent: (_) async => throw StateError('no dialog'),
          leaveCourse: (roomId) async => left.add(roomId),
        );

        expect(await failing.consumeInvitation(), isFalse);
        expect(notices.single.kind, ClaimNoticeKind.failed);
        expect(SpaceCodeRepo.pendingInvitation, isNull);
      },
    );

    group('a class link opens its invitation before the code join', () {
      test('a decline or no answer stops the code join', () async {
        for (final answer in [false, null]) {
          await SpaceCodeRepo.setPendingInvitation(
            const PendingInvitation(inv),
          );
          consentAnswer = answer;

          final mayJoin = await CourseCodePage.mayJoinByCode(
            inbound: true,
            openInvitation: flow().consumeInvitation,
          );

          expect(mayJoin, isFalse, reason: '$answer');
        }
      });

      test('accepting lets the code join run after the claim', () async {
        consentAnswer = true;

        final mayJoin = await CourseCodePage.mayJoinByCode(
          inbound: true,
          openInvitation: flow().consumeInvitation,
        );

        expect(mayJoin, isTrue);
        expect(calls('student_invitations/$inv/open'), hasLength(2));
      });

      test('a typed code, or a link with no invitation, joins without '
          'opening anything', () async {
        var opened = 0;
        Future<bool> open() async {
          opened++;
          return false;
        }

        expect(
          await CourseCodePage.mayJoinByCode(
            inbound: false,
            openInvitation: open,
          ),
          isTrue,
        );
        await SpaceCodeRepo.clearPendingInvitation();
        expect(
          await CourseCodePage.mayJoinByCode(
            inbound: true,
            openInvitation: open,
          ),
          isTrue,
        );
        expect(opened, 0);
      });
    });

    test('asked again after consenting is a failure', () async {
      consentAnswer = true;
      routes['POST $prefix/student_invitations/$inv/open'] = (_) => json(200, {
        'result': 'needs_consent',
        'invitation_id': inv,
        'room_id': '!c',
      });

      expect(await flow().consumeInvitation(), isTrue);

      expect(calls('student_invitations/$inv/open'), hasLength(2));
      expect(notices.single.kind, ClaimNoticeKind.failed);
    });
  });

  test('the signed-out hint goes to the homeserver when SYNAPSE_URL is a bare '
      'host, as it is in the deployed app', () {
    addTearDown(
      () => dotenv.testLoad(
        mergeWith: {
          'CHOREO_API': 'https://choreo.example.org',
          'SYNAPSE_URL': homeserver,
        },
      ),
    );
    dotenv.testLoad(mergeWith: {'SYNAPSE_URL': 'matrix.example.org'});

    expect(
      StudentInvitationApi.signedOut().homeserver,
      Uri.parse('https://matrix.example.org'),
    );
  });

  test('a claim link reads its hint with its code in the body', () async {
    routes['POST $prefix/course_invitations/hint'] = (_) => json(200, {
      'course_name': 'Spanish 101',
      'invited_email': 'ana@school.edu',
    });

    final hint = await api().hint(
      const PendingInvitation(inv, claimCode: 'abc2def'),
    );

    expect(hint.courseName, 'Spanish 101');
    expect(hint.invitedEmail, 'ana@school.edu');
    expect(sent.single.url.query, isEmpty);
    expect(jsonDecode(sent.single.body), {
      'invitation_id': inv,
      'access_code': 'abc2def',
    });
  });

  // #10105: the welcome screen, the sign-up page's card and its form each show
  // the hint, and the claim hint is rate-limited per network address.
  test('a hint is asked for once, and again after an ask failed', () async {
    var status = 500;
    routes['GET $prefix/student_invitations/hint'] = (_) => json(status, {
      'course_name': 'Spanish 101',
      'invited_email': 'ana@school.edu',
    });
    final lookUp = api();

    await expectLater(
      lookUp.hint(const PendingInvitation(inv)),
      throwsA(isA<PangeaHttpException>()),
    );
    status = 200;
    final first = await lookUp.hint(const PendingInvitation(inv));
    final again = await lookUp.hint(const PendingInvitation(inv));

    expect(again, same(first));
    expect(sent, hasLength(2));
  });

  test('asks made at the same time share one request', () async {
    routes['GET $prefix/student_invitations/hint'] = (_) => json(200, {
      'course_name': 'Spanish 101',
      'invited_email': 'ana@school.edu',
    });
    final lookUp = api();

    final first = lookUp.hint(const PendingInvitation(inv));
    final second = lookUp.hint(const PendingInvitation(inv));
    expect(second, same(first));
    await first;

    expect(sent, hasLength(1));
  });

  // A withdrawn or used invitation soon shows as gone.
  test(
    'a hint is asked for again once its answer is no longer fresh',
    () async {
      routes['GET $prefix/student_invitations/hint'] = (_) => json(200, {
        'course_name': 'Spanish 101',
        'invited_email': 'ana@school.edu',
      });
      final lookUp = StudentInvitationApi(
        httpClient: module,
        homeserver: Uri.parse(homeserver),
        hintFreshFor: Duration.zero,
      );

      final first = await lookUp.hint(const PendingInvitation(inv));
      final again = await lookUp.hint(const PendingInvitation(inv));

      expect(again, isNot(same(first)));
      expect(sent, hasLength(2));
    },
  );

  test('the signed-out pages share one look-up', () {
    expect(
      StudentInvitationApi.signedOut(),
      same(StudentInvitationApi.signedOut()),
    );
  });

  test('no email or Matrix id is ever put in a request URL', () async {
    routes['GET $prefix/student_invitations/hint'] = (_) => json(200, {
      'course_name': 'Spanish 101',
      'invited_email': 'ana@school.edu',
    });
    await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));

    await api().hint(const PendingInvitation(inv));
    await flow().consumeInvitation();

    expect(sent, hasLength(2));
    for (final request in sent) {
      expect(request.url.toString(), isNot(contains('@')));
      expect(request.url.toString(), isNot(contains('%40')));
    }
  });

  test('no failure names the invitation, whose id opens it', () async {
    for (final answer in <http.Response Function(http.Request)>[
      (request) => throw http.ClientException('Failed to fetch', request.url),
      (_) => json(500, {'errcode': 'M_UNKNOWN'}),
      (_) => http.Response('<!DOCTYPE html><!-- $inv -->', 200),
      (_) => json(200, {'result': inv}),
    ]) {
      routes['POST $prefix/student_invitations/$inv/open'] = answer;

      await expectLater(
        api().open(accessToken: token, invitationId: inv),
        throwsA(predicate((e) => !'$e'.contains(inv), 'names no invitation')),
      );
    }
  });

  Widget host(Widget child) => MaterialApp(
    localizationsDelegates: L10n.localizationsDelegates,
    supportedLocales: L10n.supportedLocales,
    home: Scaffold(body: SingleChildScrollView(child: child)),
  );

  group('a failed look-up', () {
    late SentryEventCounter sentry;

    setUp(() async {
      sentry = SentryEventCounter();
      await sentry.init();
      ErrorHandler.resetReportedOnceKeysForTest();
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
    });
    tearDown(() => sentry.close());

    Future<void> showCard(WidgetTester tester) async {
      await tester.pumpWidget(
        host(
          InvitationNotice(
            key: UniqueKey(),
            pending: const PendingInvitation(inv),
            api: api(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);
    }

    testWidgets('keeps the card and is reported as an error', (tester) async {
      // What the app's own web address answers: its page, with a 200.
      routes['GET $prefix/student_invitations/hint'] = (_) =>
          http.Response('<!DOCTYPE html>', 200);
      await showCard(tester);

      expect(sentry.levels, [SentryLevel.error]);
      expect(find.text('Join your course'), findsOneWidget);
      expect(SpaceCodeRepo.pendingInvitation?.invitationId, inv);
    });

    testWidgets('for lack of a connection is one warning, however often the '
        'card is shown', (tester) async {
      routes['GET $prefix/student_invitations/hint'] = (request) =>
          throw http.ClientException('Failed to fetch', request.url);
      await showCard(tester);
      await showCard(tester);

      expect(calls('student_invitations/hint'), hasLength(2));
      expect(sentry.levels, [SentryLevel.warning]);
      expect(find.text('Join your course'), findsOneWidget);
    });

    testWidgets('for too many requests is a warning', (tester) async {
      routes['GET $prefix/student_invitations/hint'] = (_) =>
          json(429, {'errcode': 'M_LIMIT_EXCEEDED'});
      await showCard(tester);

      expect(sentry.levels, [SentryLevel.warning]);
    });

    // The welcome screen stays under the sign-up and login pages, so its card
    // and theirs can wait on the same look-up.
    testWidgets('is reported once, however many cards wait on it', (
      tester,
    ) async {
      final answer = Completer<http.Response>();
      var asked = 0;
      final shared = StudentInvitationApi(
        httpClient: MockClient((_) {
          asked++;
          return answer.future;
        }),
        homeserver: Uri.parse(homeserver),
      );
      const pending = PendingInvitation(inv);
      await tester.pumpWidget(
        host(
          Column(
            children: [
              InvitationNotice(pending: pending, api: shared),
              InvitationNotice(pending: pending, api: shared),
            ],
          ),
        ),
      );
      answer.complete(json(500, {'errcode': 'M_UNKNOWN'}));
      await tester.pumpAndSettle();
      await tester.runAsync(pumpEventQueue);

      expect(asked, 1);
      expect(sentry.events, 1);
      expect(find.text('Join your course'), findsNWidgets(2));
    });

    testWidgets('for a withdrawn invitation is not reported', (tester) async {
      await showCard(tester);

      expect(sentry.events, 0);
      expect(find.text('Join your course'), findsNothing);
      expect(SpaceCodeRepo.pendingInvitation, isNull);
    });
  });

  group('no checkbox is rendered anywhere', () {
    testWidgets('the sign-up/sign-in invitation card', (tester) async {
      routes['GET $prefix/student_invitations/hint'] = (_) => json(200, {
        'course_name': 'Spanish 101',
        'invited_email': 'ana@school.edu',
      });
      const pending = PendingInvitation(inv);
      await SpaceCodeRepo.setPendingInvitation(pending);
      await tester.pumpWidget(
        host(InvitationNotice(pending: pending, api: api())),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('Spanish 101'), findsWidgets);
      // True with or without a seat: a course may have none (hand test
      // 2026-10-28), so the line promises only the class.
      expect(
        find.text('Use ana@school.edu so your class finds you.'),
        findsOneWidget,
      );
      expect(find.textContaining('seat'), findsNothing);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(
        sent.where((r) => r.method == 'POST'),
        isEmpty,
        reason: 'nothing is opened before sign-in',
      );
    });

    testWidgets('a late "not found" for one invitation keeps a newer one', (
      tester,
    ) async {
      const newer = 'TmV3ZXJJbnZpdGUtMDAy';
      final answer = Completer<http.Response>();
      final slowHint = StudentInvitationApi(
        httpClient: MockClient((_) => answer.future),
        homeserver: Uri.parse(homeserver),
      );
      const pending = PendingInvitation(inv);
      await SpaceCodeRepo.setPendingInvitation(pending);
      await tester.pumpWidget(
        host(InvitationNotice(pending: pending, api: slowHint)),
      );

      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(newer));
      answer.complete(json(404, {'errcode': 'M_NOT_FOUND'}));
      await tester.pumpAndSettle();

      expect(SpaceCodeRepo.pendingInvitation?.invitationId, newer);
    });
  });
}
