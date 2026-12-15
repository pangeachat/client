import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';
import 'package:go_router/go_router.dart';

import 'package:fluffychat/features/join_codes/space_code_repo.dart';
import 'package:fluffychat/features/navigation/legacy_redirects.dart';
import 'package:fluffychat/features/navigation/route_facts.dart';
import 'package:fluffychat/features/navigation/route_paths.dart';
import 'package:fluffychat/features/student_invitations/pending_claims.dart';
import 'package:fluffychat/features/student_invitations/pending_claims_flow.dart';
import 'package:fluffychat/pangea/common/constants/local.key.dart';
import 'package:fluffychat/pangea/common/utils/p_vguard.dart';

/// The seat invitation link `<app>/<class code>?inv=<id>` (SPEC §4 Student 2,
/// V4): the class code still joins as before, and the invitation id rides
/// the fold into its own ferry entry, so it survives the login bounce into
/// sign-up/sign-in and is confirmed after sign-in.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    final tempDir = await Directory.systemTemp.createTemp('inv_ferry_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (methodCall) async => tempDir.path,
        );
    await GetStorage.init('class_storage');
  });

  setUp(() async {
    await SpaceCodeRepo.clearDestination();
    await SpaceCodeRepo.clearPendingInvitation();
    await SpaceCodeRepo.clearPendingCourseInvitation();
  });

  const code = 'vj3pc8b';
  const inv = 'Q2xhc3NJbnZpdGUtMDAx_-';

  group('join link fold keeps inv', () {
    test('the folded join location carries the invitation id', () {
      final out = LegacyRedirects.resolve(Uri.parse('/$code?inv=$inv'));
      expect(out, PRoutes.joinWithCode(code, invitationId: inv));
      final uri = Uri.parse(out!);
      expect(joinCodeFor(uri), code, reason: 'the class code still joins');
      expect(PRoutes.invitationIdIn(uri), inv);
    });

    test('other link params are still dropped', () {
      final out = LegacyRedirects.resolve(
        Uri.parse('/$code?left=chats&inv=$inv&c=abc'),
      );
      expect(out, PRoutes.joinWithCode(code, invitationId: inv));
    });

    test('a link without inv folds exactly as before', () {
      expect(
        LegacyRedirects.resolve(Uri.parse('/$code')),
        PRoutes.joinWithCode(code),
      );
      expect(PRoutes.joinWithCode(code), isNot(contains('inv=')));
    });

    test('a malformed inv is dropped, never carried', () {
      for (final bad in ['', 'a b', 'x' * 65, '<script>', 'a%2Fb']) {
        final out = LegacyRedirects.resolve(
          Uri.parse('/$code?inv=${Uri.encodeQueryComponent(bad)}'),
        );
        expect(out, PRoutes.joinWithCode(code), reason: bad);
      }
    });
  });

  group('inv survives login bounce', () {
    test('the guard moves inv into its own ferry entry and strips the URL, '
        'so the bounce keeps the join and the invitation both', () async {
      final folded = Uri.parse(PRoutes.joinWithCode(code, invitationId: inv));
      final stripped = await PAuthGaurd.stashInvitation(folded);
      expect(stripped, PRoutes.joinWithCode(code));
      expect(SpaceCodeRepo.pendingInvitation?.invitationId, inv);

      // The bounce caches the stripped location (no id in the stored URL).
      final destination = PAuthGaurd.bounceDestinationFor(Uri.parse(stripped!));
      expect(destination, PRoutes.joinWithCode(code));
      await SpaceCodeRepo.setDestination(destination!);

      // The sign-up/sign-in screens read both after the bounce.
      expect(SpaceCodeRepo.pendingJoinCode, code);
      expect(SpaceCodeRepo.pendingInvitation?.invitationId, inv);
    });

    testWidgets('the `/` guard stashes before anything else, logged in or '
        'out', (tester) async {
      late BuildContext captured;
      late GoRouterState state;
      final router = GoRouter(
        initialLocation: PRoutes.joinWithCode(code, invitationId: inv),
        routes: [
          GoRoute(
            path: '/',
            builder: (context, s) {
              captured = context;
              state = s;
              return const SizedBox.shrink();
            },
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));

      // No Matrix above this context: the guard must answer from the stash
      // alone, before it reads any login state.
      final redirect = await tester.runAsync(
        () async => PAuthGaurd.roomsRedirect(captured, state),
      );
      expect(redirect, PRoutes.joinWithCode(code));
      expect(SpaceCodeRepo.pendingInvitation?.invitationId, inv);
    });

    test('a location without inv is left to the guard as is', () async {
      expect(
        await PAuthGaurd.stashInvitation(Uri.parse(PRoutes.joinWithCode(code))),
        isNull,
      );
      expect(SpaceCodeRepo.pendingInvitation, isNull);
    });

    test(
      'storing an invitation signals the consumer; nothing else does',
      () async {
        var fired = 0;
        void count() => fired++;
        PendingClaimsFlow.pendingSignal.addListener(count);
        addTearDown(
          () => PendingClaimsFlow.pendingSignal.removeListener(count),
        );

        await PAuthGaurd.stashInvitation(Uri.parse(PRoutes.joinWithCode(code)));
        await PAuthGaurd.stashInvitation(Uri.parse('/?inv=not%20an%20id'));
        expect(fired, 0, reason: 'no invitation was stored');

        // `/?inv=<id>` strips back to `/`, so no navigation follows it.
        expect(await PAuthGaurd.stashInvitation(Uri.parse('/?inv=$inv')), '/');
        expect(fired, 1);
        expect(SpaceCodeRepo.pendingInvitation?.invitationId, inv);
      },
    );

    test(
      'an encoded inv key is stripped and stored like a plain one',
      () async {
        // Uri normalizes `%69nv` to `inv` in the raw query, so stripping the
        // key and reading the id agree on it.
        final stripped = await PAuthGaurd.stashInvitation(
          Uri.parse('/?%69nv=$inv&left=chats'),
        );
        expect(stripped, '/?left=chats');
        expect(SpaceCodeRepo.pendingInvitation?.invitationId, inv);
      },
    );

    test('a different invitation replaces the stored one', () async {
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
      const other = 'b3RoZXJJbnZpdGF0aW9u';
      await PAuthGaurd.stashInvitation(
        Uri.parse(PRoutes.joinWithCode(code, invitationId: other)),
      );
      expect(SpaceCodeRepo.pendingInvitation?.invitationId, other);
    });

    test('clearing one invitation by id keeps a newer one', () async {
      const other = 'b3RoZXJJbnZpdGF0aW9u';
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(other));

      await SpaceCodeRepo.clearPendingInvitationIf(inv);
      expect(SpaceCodeRepo.pendingInvitation?.invitationId, other);

      await SpaceCodeRepo.clearPendingInvitationIf(other);
      expect(SpaceCodeRepo.pendingInvitation, isNull);
    });

    test('a stale invitation entry reads as absent', () async {
      await SpaceCodeRepo.setPendingInvitation(const PendingInvitation(inv));
      final storage = GetStorage('class_storage');
      await storage.write(
        PLocalKey.cachedInvitationAt,
        DateTime.now()
            .subtract(SpaceCodeRepo.cacheTTL + const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      );
      expect(SpaceCodeRepo.pendingInvitation, isNull);
    });
  });

  /// A teacher's claim link, `<app>/<claim code>?cinv=<id>`: the code claims
  /// the course, and the id only feeds the signed-out screens (.github#1101).
  group('a claim link', () {
    const course = '3f2b8c1e-7f1c-4a58-9d1e-0c4d1c9e2a11';

    /// What the router and the `/` guard do with [link] for a signed-out
    /// visitor: fold it, stash its id, keep the rest as the destination.
    Future<void> openSignedOut(String link) async {
      final folded = Uri.parse(
        LegacyRedirects.resolve(Uri.parse(link)) ?? link,
      );
      final kept = await PAuthGaurd.stashInvitation(folded) ?? '$folded';
      await PAuthGaurd.preserveDestination(Uri.parse(kept));
    }

    test('its id waits with its code, out of the kept destination', () async {
      await openSignedOut('/$code?cinv=$course');

      expect(SpaceCodeRepo.destination, PRoutes.joinWithCode(code));
      expect(SpaceCodeRepo.pendingCourseInvitation?.invitationId, course);
      expect(SpaceCodeRepo.pendingCourseInvitation?.claimCode, code);
      expect(SpaceCodeRepo.arrivedInvitation?.invitationId, course);
    });

    test('its id leaves the address of the page that opened the app', () async {
      // Read before the router folds the link, as stashInvitationAtStart does.
      final location = await PAuthGaurd.stashInvitation(
        Uri.parse('https://app.pangea.chat/$code?cinv=$course'),
      );
      expect(location, '/$code');

      await openSignedOut(location!);
      expect(SpaceCodeRepo.pendingCourseInvitation?.invitationId, course);
    });

    test('nothing opens it after sign-in as a student invitation', () async {
      var signalled = false;
      void signal() => signalled = true;
      PendingClaimsFlow.pendingSignal.addListener(signal);
      addTearDown(() => PendingClaimsFlow.pendingSignal.removeListener(signal));

      await openSignedOut('/$code?cinv=$course');

      expect(signalled, isFalse);
      expect(PendingClaimsFlow.hasPendingClaim, isFalse);
      expect(SpaceCodeRepo.seatInvitationWaiting, isFalse);
    });

    test('the last link opened is the one the screens show', () async {
      await openSignedOut('/$code?cinv=$course');
      await openSignedOut('/k7m2qa9?inv=$inv');
      expect(SpaceCodeRepo.pendingCourseInvitation, isNull);
      expect(SpaceCodeRepo.arrivedInvitation?.invitationId, inv);

      await openSignedOut('/$code?cinv=$course');
      expect(SpaceCodeRepo.arrivedInvitation?.invitationId, course);
    });

    test('a malformed id, or one with no code, is dropped', () async {
      await openSignedOut('/$code?cinv=${Uri.encodeQueryComponent('a b')}');
      expect(SpaceCodeRepo.destination, PRoutes.joinWithCode(code));
      expect(SpaceCodeRepo.pendingCourseInvitation, isNull);

      expect(
        await PAuthGaurd.stashInvitation(Uri.parse('/?cinv=$course')),
        '/',
      );
      expect(SpaceCodeRepo.pendingCourseInvitation, isNull);
    });

    // With its code, the stored id is the whole link.
    String? stored() =>
        GetStorage('class_storage').read(PLocalKey.cachedCourseInvitation);

    test(
      'a signed-in landing clears it, with a destination or without',
      () async {
        await openSignedOut('/$code?cinv=$course');
        expect(stored(), isNotNull);
        expect(
          await PAuthGaurd.consumeCachedDestination(Uri.parse('/')),
          PRoutes.joinWithCode(code),
        );
        expect(stored(), isNull);

        // Opened while signed in: its id is stored, and no destination is kept.
        final kept = await PAuthGaurd.stashInvitation(
          Uri.parse(PRoutes.joinWithCode(code, courseInvitationId: course)),
        );
        expect(stored(), isNotNull);
        await PAuthGaurd.consumeCachedDestination(Uri.parse(kept!));
        expect(stored(), isNull);
      },
    );

    test('a stale one is cleared, though its destination went first', () async {
      await openSignedOut('/$code?cinv=$course');
      await SpaceCodeRepo.clearDestination();
      await GetStorage('class_storage').write(
        PLocalKey.cachedCourseInvitationAt,
        DateTime.now()
            .subtract(SpaceCodeRepo.cacheTTL + const Duration(minutes: 1))
            .millisecondsSinceEpoch,
      );
      expect(SpaceCodeRepo.arrivedInvitation, isNull);
      expect(stored(), isNull);
    });

    test('once the course is gone it is cleared by its id', () async {
      await openSignedOut('/$code?cinv=$course');
      await SpaceCodeRepo.clearPendingInvitationIf(course);
      expect(SpaceCodeRepo.arrivedInvitation, isNull);
      expect(SpaceCodeRepo.pendingJoinCode, code, reason: 'the code stays');
    });
  });
}
